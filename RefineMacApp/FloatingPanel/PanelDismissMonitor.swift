import AppKit
import CoreGraphics

/// Handles the panel's keys while it is visible: Esc dismisses it, and Cmd+1/2/3 adopt a card.
///
/// Selection mode may not be key, so SwiftUI `onKeyPress` does not always see these keys. A session
/// event tap uses the same Accessibility permission as text capture. It swallows only the keys it
/// handles, so the source app never sees Esc or Cmd+1/2/3 while the panel is up. Mouse events are not
/// touched, so buttons and resizing keep working.
@MainActor
final class PanelDismissMonitor: NSObject {
    var isDraftSession: () -> Bool = { false }
    var maxStyleShortcutCount: () -> Int = { 3 }
    var onDismiss: () -> Void = {}
    /// Called with the tone index (0 for Casual, 1 for Technical, 2 for Formal).
    var onSelectTone: (Int) -> Void = { _ in }
    var onCycleTone: (_ backward: Bool) -> Void = { _ in }
    var onPrimaryAction: () -> Void = {}
    var onSecondaryAction: () -> Void = {}
    var onDraftCommandReturn: () -> Void = {}
    var onCycleDiffMode: () -> Void = {}
    var onToggleExpand: () -> Void = {}
    var onForceRewrite: () -> Void = {}

    private weak var panel: FloatingPanel?
    private var isActive = false
    private var menuIsTracking = false
    private var didRegisterNotifications = false
    private var escTap: CFMachPort?
    private var escRunLoopSource: CFRunLoopSource?
    private var localMonitor: Any?
    /// Key codes whose key-down we consumed. Their key-up is consumed too, so no app sees half a key.
    private var swallowedKeyUps = Set<Int64>()

    init(panel: FloatingPanel) {
        self.panel = panel
        super.init()
    }

    func setEnabled(_ enabled: Bool) {
        if enabled {
            installIfNeeded()
        }
        isActive = enabled
        if !enabled {
            swallowedKeyUps.removeAll()
        }
        guard let escTap else { return }
        CGEvent.tapEnable(tap: escTap, enable: enabled)
    }

    fileprivate static func from(bits: UInt) -> PanelDismissMonitor? {
        guard let pointer = UnsafeMutableRawPointer(bitPattern: bits) else { return nil }
        return Unmanaged<PanelDismissMonitor>.fromOpaque(pointer).takeUnretainedValue()
    }

    fileprivate func reenableTapIfNeeded() {
        guard isActive, let escTap else { return }
        CGEvent.tapEnable(tap: escTap, enable: true)
    }

    /// Decides whether a key event is ours. Returns `true` to swallow it.
    fileprivate func handleKey(
        keyCode: Int64,
        isDown: Bool,
        hasCommand: Bool,
        hasShift: Bool,
        hasOptionOrControl: Bool
    ) -> Bool {
        guard isActive, panel?.isVisible == true, !menuIsTracking else { return false }

        if !isDown {
            return swallowedKeyUps.remove(keyCode) != nil
        }

        // Esc always cancels and dismisses (both selection and draft).
        if keyCode == Int64(Self.escapeKeyCode), !hasCommand, !hasShift, !hasOptionOrControl {
            swallowedKeyUps.insert(keyCode)
            onDismiss()
            return true
        }

        let isDraft = isDraftSession()

        // Return (36) and Numpad Enter (76)
        if keyCode == Int64(Self.returnKeyCode) || keyCode == Int64(Self.keypadEnterKeyCode) {
            if isDraft {
                if hasCommand, !hasShift, !hasOptionOrControl {
                    let isRepeat = swallowedKeyUps.contains(keyCode)
                    swallowedKeyUps.insert(keyCode)
                    if !isRepeat {
                        onDraftCommandReturn()
                    }
                    return true
                }
                return false
            } else {
                if !hasCommand, !hasOptionOrControl {
                    let isRepeat = swallowedKeyUps.contains(keyCode)
                    swallowedKeyUps.insert(keyCode)
                    if !isRepeat {
                        if hasShift {
                            onSecondaryAction()
                        } else {
                            onPrimaryAction()
                        }
                    }
                    return true
                }
                return false
            }
        }

        // Tab / Shift+Tab cycles tone in selection sessions only (never intercepted in draft).
        if keyCode == Int64(Self.tabKeyCode), !isDraft, !hasCommand, !hasOptionOrControl {
            let isRepeat = swallowedKeyUps.contains(keyCode)
            swallowedKeyUps.insert(keyCode)
            if !isRepeat {
                onCycleTone(hasShift)
            }
            return true
        }

        // Cmd+D cycles diff display mode; Cmd+E toggles expanded/compact view.
        if hasCommand, !hasShift, !hasOptionOrControl {
            if keyCode == Int64(Self.diffKeyCode) {
                let isRepeat = swallowedKeyUps.contains(keyCode)
                swallowedKeyUps.insert(keyCode)
                if !isRepeat {
                    onCycleDiffMode()
                }
                return true
            }
            if keyCode == Int64(Self.expandKeyCode) {
                let isRepeat = swallowedKeyUps.contains(keyCode)
                swallowedKeyUps.insert(keyCode)
                if !isRepeat {
                    onToggleExpand()
                }
                return true
            }
            if keyCode == Int64(Self.forceRewriteKeyCode) {
                let isRepeat = swallowedKeyUps.contains(keyCode)
                swallowedKeyUps.insert(keyCode)
                if !isRepeat {
                    onForceRewrite()
                }
                return true
            }
        }

        // Cmd+1..8 selects style tab within active slot limit (never adopts).
        if hasCommand, !hasShift, !hasOptionOrControl,
           let index = Self.styleKeyCodes.firstIndex(of: keyCode),
           index < maxStyleShortcutCount() {
            let isRepeat = swallowedKeyUps.contains(keyCode)
            swallowedKeyUps.insert(keyCode)
            if !isRepeat {
                onSelectTone(index)
            }
            return true
        }
        return false
    }

    private func installIfNeeded() {
        if !didRegisterNotifications {
            didRegisterNotifications = true
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(menuBeganTracking),
                name: NSMenu.didBeginTrackingNotification,
                object: nil
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(menuEndedTracking),
                name: NSMenu.didEndTrackingNotification,
                object: nil
            )
        }
        // Retry creating the event tap if Accessibility permission was granted after an earlier attempt.
        if escTap == nil {
            installEscapeTap()
        }
        if escTap != nil {
            if let localMonitor {
                NSEvent.removeMonitor(localMonitor)
                self.localMonitor = nil
            }
        } else if localMonitor == nil {
            installLocalMonitor()
        }
    }

    private func installEscapeTap() {
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue) | CGEventMask(1 << CGEventType.keyUp.rawValue)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: panelDismissKeyTap,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return }
        escTap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        escRunLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: false)
    }

    /// Fallback when the event tap cannot be created: handles the same keys when the panel is key.
    private func installLocalMonitor() {
        guard escTap == nil else { return }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            let keyCode = Int64(event.keyCode)
            let isDown = event.type == .keyDown
            let flags = event.modifierFlags
            let handled = MainActor.assumeIsolated {
                self?.handleKey(
                    keyCode: keyCode,
                    isDown: isDown,
                    hasCommand: flags.contains(.command),
                    hasShift: flags.contains(.shift),
                    hasOptionOrControl: !flags.isDisjoint(with: [.option, .control])
                ) ?? false
            }
            return handled ? nil : event
        }
    }

    @objc
    private func menuBeganTracking(_ notification: Notification) {
        menuIsTracking = true
    }

    @objc
    private func menuEndedTracking(_ notification: Notification) {
        menuIsTracking = false
    }

    private static let escapeKeyCode: UInt16 = 53
    private static let returnKeyCode: UInt16 = 36
    private static let keypadEnterKeyCode: UInt16 = 76
    private static let tabKeyCode: UInt16 = 48
    private static let diffKeyCode: UInt16 = 2
    private static let expandKeyCode: UInt16 = 14
    private static let forceRewriteKeyCode: UInt16 = 15
    /// ANSI key codes for 1 through 8 in slot order.
    private static let styleKeyCodes: [Int64] = [18, 19, 20, 21, 23, 22, 26, 28]
}

private func panelDismissKeyTap(
    _: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    if !Thread.isMainThread {
        return Unmanaged.passUnretained(event)
    }
    let monitorBits = UInt(bitPattern: userInfo)
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        MainActor.assumeIsolated {
            PanelDismissMonitor.from(bits: monitorBits)?.reenableTapIfNeeded()
        }
        return nil
    }
    guard type == .keyDown || type == .keyUp else { return Unmanaged.passUnretained(event) }
    let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
    let flags = event.flags
    let hasCommand = flags.contains(.maskCommand)
    let hasShift = flags.contains(.maskShift)
    let hasOptionOrControl = !flags.isDisjoint(with: [.maskAlternate, .maskControl])
    let isDown = type == .keyDown
    let consumed = MainActor.assumeIsolated { () -> Bool in
        PanelDismissMonitor.from(bits: monitorBits)?.handleKey(
            keyCode: keyCode,
            isDown: isDown,
            hasCommand: hasCommand,
            hasShift: hasShift,
            hasOptionOrControl: hasOptionOrControl
        ) ?? false
    }
    return consumed ? nil : Unmanaged.passUnretained(event)
}
