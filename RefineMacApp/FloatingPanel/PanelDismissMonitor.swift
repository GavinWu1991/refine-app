import AppKit
import CoreGraphics
import RefineCore
import RefineMacSystem

/// Handles the panel's keys while it is visible: Esc dismisses it, and Cmd+1/2/3 adopt a card.
///
/// Draft mode uses only an in-process local monitor. Selection mode prefers transient Carbon hotkeys
/// (`PanelHotkeyBridge`) registered only while the panel is visible, falling back to an on-demand
/// `CGEventTap` that is completely destroyed (`CFRunLoopRemoveSource` + `CFMachPortInvalidate`) on
/// hide, menu tracking, or `deinit` so no persistent input tap lingers when idle.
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

    var preferCarbonHotkeys = true
    var assumePanelVisibleForTesting = false
    private(set) var currentScopeForTesting: PanelShortcutScope = .inactive

    var hasActiveTapForTesting: Bool {
        tapBox.hasActiveTap
    }

    private weak var panel: FloatingPanel?
    private var isActive = false
    private var menuIsTracking = false
    private var didRegisterNotifications = false
    private let hotkeyBridge = PanelHotkeyBridge()
    private let tapBox = TapResourceBox()
    private let localMonitorBox = LocalMonitorBox()
    /// Key codes whose key-down we consumed. Their key-up is consumed too, so no app sees half a key.
    private var swallowedKeyUps = Set<Int64>()

    init(panel: FloatingPanel) {
        self.panel = panel
        super.init()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        hotkeyBridge.unregisterAll()
        tapBox.destroy()
        localMonitorBox.remove()
    }

    func setEnabled(_ enabled: Bool) {
        isActive = enabled
        if enabled {
            registerMenuNotificationsIfNeeded()
            syncInterceptionScope()
        } else {
            teardownInterception()
        }
    }

    fileprivate static func from(bits: UInt) -> PanelDismissMonitor? {
        guard let pointer = UnsafeMutableRawPointer(bitPattern: bits) else { return nil }
        return Unmanaged<PanelDismissMonitor>.fromOpaque(pointer).takeUnretainedValue()
    }

    fileprivate func reenableTapIfNeeded() {
        guard isActive, !menuIsTracking, currentScopeForTesting == .selectionEphemeralTap else { return }
        tapBox.reenable()
    }

    /// Decides whether a key event is ours. Returns `true` to swallow it.
    func handleKey(
        keyCode: Int64,
        isDown: Bool,
        hasCommand: Bool,
        hasShift: Bool,
        hasOptionOrControl: Bool
    ) -> Bool {
        let isVisible = assumePanelVisibleForTesting || (panel?.isVisible == true)
        guard isActive, isVisible, !menuIsTracking else { return false }

        if !isDown {
            return swallowedKeyUps.remove(keyCode) != nil
        }

        // Esc always cancels and dismisses (both selection and draft).
        if keyCode == Int64(PanelShortcutLifecyclePolicy.escapeKeyCode),
           !hasCommand, !hasShift, !hasOptionOrControl {
            swallowedKeyUps.insert(keyCode)
            onDismiss()
            return true
        }

        let isDraft = isDraftSession()

        // Return (36) and Numpad Enter (76)
        if keyCode == Int64(PanelShortcutLifecyclePolicy.returnKeyCode)
            || keyCode == Int64(PanelShortcutLifecyclePolicy.keypadEnterKeyCode) {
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
        if keyCode == Int64(PanelShortcutLifecyclePolicy.tabKeyCode),
           !isDraft, !hasCommand, !hasOptionOrControl {
            let isRepeat = swallowedKeyUps.contains(keyCode)
            swallowedKeyUps.insert(keyCode)
            if !isRepeat {
                onCycleTone(hasShift)
            }
            return true
        }

        // Cmd+D cycles diff display mode; Cmd+E toggles expanded/compact view; Cmd+R forces rewrite.
        if hasCommand, !hasShift, !hasOptionOrControl {
            if keyCode == Int64(PanelShortcutLifecyclePolicy.diffKeyCode) {
                let isRepeat = swallowedKeyUps.contains(keyCode)
                swallowedKeyUps.insert(keyCode)
                if !isRepeat {
                    onCycleDiffMode()
                }
                return true
            }
            if keyCode == Int64(PanelShortcutLifecyclePolicy.expandKeyCode) {
                let isRepeat = swallowedKeyUps.contains(keyCode)
                swallowedKeyUps.insert(keyCode)
                if !isRepeat {
                    onToggleExpand()
                }
                return true
            }
            if keyCode == Int64(PanelShortcutLifecyclePolicy.forceRewriteKeyCode) {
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
           let index = PanelShortcutLifecyclePolicy.styleKeyCodes.firstIndex(of: UInt32(keyCode)),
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

    private func dispatchAction(_ action: PanelShortcutAction) {
        let isVisible = assumePanelVisibleForTesting || (panel?.isVisible == true)
        guard isActive, isVisible, !menuIsTracking else { return }
        switch action {
        case .dismiss:
            onDismiss()
        case .primaryAction:
            onPrimaryAction()
        case .secondaryAction:
            onSecondaryAction()
        case .draftCommandReturn:
            onDraftCommandReturn()
        case .cycleTone(let backward):
            onCycleTone(backward)
        case .cycleDiffMode:
            onCycleDiffMode()
        case .toggleExpand:
            onToggleExpand()
        case .forceRewrite:
            onForceRewrite()
        case .selectStyle(let index):
            onSelectTone(index)
        }
    }

    private func registerMenuNotificationsIfNeeded() {
        guard !didRegisterNotifications else { return }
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

    private func syncInterceptionScope() {
        teardownInterception()
        let isVisible = assumePanelVisibleForTesting || (panel?.isVisible == true)
        let isDraft = isDraftSession()

        let initialScope = PanelShortcutLifecyclePolicy.resolveScope(
            isEnabled: isActive,
            isPanelVisible: isVisible,
            isMenuTracking: menuIsTracking,
            isDraftSession: isDraft,
            preferCarbonHotkeys: preferCarbonHotkeys,
            carbonRegistrationSucceeded: true
        )

        switch initialScope {
        case .inactive:
            currentScopeForTesting = .inactive
        case .localDraft:
            installLocalMonitor()
            currentScopeForTesting = .localDraft
        case .selectionCarbonHotkeys:
            let bindings = PanelShortcutLifecyclePolicy.bindings(
                isDraftSession: false,
                maxStyleShortcutCount: maxStyleShortcutCount()
            )
            let registered = hotkeyBridge.register(bindings: bindings) { [weak self] action in
                self?.dispatchAction(action)
            }
            if registered {
                currentScopeForTesting = .selectionCarbonHotkeys
            } else {
                activateEphemeralTapOrLocalFallback()
            }
        case .selectionEphemeralTap:
            activateEphemeralTapOrLocalFallback()
        }
    }

    private func activateEphemeralTapOrLocalFallback() {
        if installEscapeTap() {
            currentScopeForTesting = .selectionEphemeralTap
        } else {
            installLocalMonitor()
            currentScopeForTesting = .localDraft
        }
    }

    private func teardownInterception() {
        hotkeyBridge.unregisterAll()
        tapBox.destroy()
        localMonitorBox.remove()
        swallowedKeyUps.removeAll()
        currentScopeForTesting = .inactive
    }

    @discardableResult
    private func installEscapeTap() -> Bool {
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue) | CGEventMask(1 << CGEventType.keyUp.rawValue)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: panelDismissKeyTap,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        if let source {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        }
        CGEvent.tapEnable(tap: tap, enable: true)
        tapBox.set(tap: tap, source: source)
        return true
    }

    /// Used for draft mode (where the panel is key) or as fallback when no global tap/hotkey is active.
    private func installLocalMonitor() {
        guard !localMonitorBox.hasMonitor else { return }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp], handler: { [weak self] event in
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
        }) {
            localMonitorBox.set(monitor)
        }
    }

    @objc
    private func menuBeganTracking(_ notification: Notification) {
        menuIsTracking = true
        teardownInterception()
    }

    @objc
    private func menuEndedTracking(_ notification: Notification) {
        menuIsTracking = false
        if isActive {
            syncInterceptionScope()
        }
    }
}

private final class TapResourceBox: @unchecked Sendable {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?

    var hasActiveTap: Bool { tap != nil }

    func set(tap: CFMachPort, source: CFRunLoopSource?) {
        self.tap = tap
        self.source = source
    }

    func reenable() {
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    func destroy() {
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        if let tap {
            CFMachPortInvalidate(tap)
        }
        tap = nil
        source = nil
    }
}

private final class LocalMonitorBox: @unchecked Sendable {
    private var monitor: Any?

    var hasMonitor: Bool { monitor != nil }

    func set(_ monitor: Any) {
        self.monitor = monitor
    }

    func remove() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }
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
