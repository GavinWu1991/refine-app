import AppKit
import CoreGraphics

/// Hides the nonactivating polish panel when Esc is pressed.
///
/// Selection mode may not be key, so SwiftUI `onKeyPress` does not always see Esc.
/// A session event tap uses the same Accessibility permission as text capture and
/// swallows only Esc. Mouse events stay with the panel so buttons and resizing work.
@MainActor
final class PanelDismissMonitor: NSObject {
    var onDismiss: () -> Void = {}

    private weak var panel: FloatingPanel?
    private var isActive = false
    private var menuIsTracking = false
    private var didInstall = false
    private var escTap: CFMachPort?
    private var escRunLoopSource: CFRunLoopSource?
    private var localMonitor: Any?

    init(panel: FloatingPanel) {
        self.panel = panel
        super.init()
    }

    func setEnabled(_ enabled: Bool) {
        if enabled {
            installIfNeeded()
        }
        isActive = enabled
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

    fileprivate func shouldDismissEscape(keyCode: Int64, flagBits: UInt64) -> Bool {
        guard isActive, panel?.isVisible == true, !menuIsTracking else { return false }
        guard keyCode == Int64(Self.escapeKeyCode) else { return false }
        let flags = CGEventFlags(rawValue: flagBits)
        guard flags.isDisjoint(with: Self.blockingCGFlags) else { return false }
        onDismiss()
        return true
    }

    private func installIfNeeded() {
        guard !didInstall else { return }
        didInstall = true
        installEscapeTap()
        installEscapeMonitorIfNeeded()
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

    private func installEscapeTap() {
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: panelDismissEscapeTap,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return }
        escTap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        escRunLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: false)
    }

    private func installEscapeMonitorIfNeeded() {
        guard escTap == nil else { return }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let keyCode = event.keyCode
            let flags = event.modifierFlags
            let handled = MainActor.assumeIsolated {
                self?.consumeEscape(keyCode: keyCode, flags: flags) ?? false
            }
            return handled ? nil : event
        }
    }

    private func consumeEscape(keyCode: UInt16, flags: NSEvent.ModifierFlags) -> Bool {
        guard isActive, panel?.isVisible == true, !menuIsTracking else { return false }
        guard keyCode == Self.escapeKeyCode, flags.isDisjoint(with: Self.blockingModifiers) else { return false }
        onDismiss()
        return true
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
    private static let blockingModifiers: NSEvent.ModifierFlags = [.command, .shift, .option, .control]
    private static let blockingCGFlags: CGEventFlags = [.maskCommand, .maskShift, .maskAlternate, .maskControl]
}

private func panelDismissEscapeTap(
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
    guard type == .keyDown else { return Unmanaged.passUnretained(event) }
    let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
    let flagBits = event.flags.rawValue
    let dismiss = MainActor.assumeIsolated { () -> Bool in
        PanelDismissMonitor.from(bits: monitorBits)?.shouldDismissEscape(keyCode: keyCode, flagBits: flagBits) ?? false
    }
    return dismiss ? nil : Unmanaged.passUnretained(event)
}
