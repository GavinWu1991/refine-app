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
    var onDismiss: () -> Void = {}
    /// Called with the card index (0 for Casual, 1 for Technical, 2 for Formal).
    var onAdopt: (Int) -> Void = { _ in }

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
    /// - Parameters:
    ///   - isDown: `true` for key-down, `false` for key-up.
    ///   - hasCommand: Command is held.
    ///   - hasOtherModifiers: Shift, Option, or Control is held.
    fileprivate func handleKey(keyCode: Int64, isDown: Bool, hasCommand: Bool, hasOtherModifiers: Bool) -> Bool {
        guard isActive, panel?.isVisible == true, !menuIsTracking else { return false }

        if !isDown {
            return swallowedKeyUps.remove(keyCode) != nil
        }
        if keyCode == Int64(Self.escapeKeyCode), !hasCommand, !hasOtherModifiers {
            swallowedKeyUps.insert(keyCode)
            onDismiss()
            return true
        }
        if hasCommand, !hasOtherModifiers, let index = Self.toneKeyCodes.firstIndex(of: keyCode) {
            // A key-down for a key we already swallowed is auto-repeat: swallow it, adopt only once.
            let isRepeat = swallowedKeyUps.contains(keyCode)
            swallowedKeyUps.insert(keyCode)
            if !isRepeat {
                onAdopt(index)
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
                    hasOtherModifiers: !flags.isDisjoint(with: [.shift, .option, .control])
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
    /// ANSI key codes for 1, 2, 3, in card order.
    private static let toneKeyCodes: [Int64] = [18, 19, 20]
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
    let hasOther = !flags.isDisjoint(with: [.maskShift, .maskAlternate, .maskControl])
    let isDown = type == .keyDown
    let consumed = MainActor.assumeIsolated { () -> Bool in
        PanelDismissMonitor.from(bits: monitorBits)?.handleKey(
            keyCode: keyCode,
            isDown: isDown,
            hasCommand: hasCommand,
            hasOtherModifiers: hasOther
        ) ?? false
    }
    return consumed ? nil : Unmanaged.passUnretained(event)
}
