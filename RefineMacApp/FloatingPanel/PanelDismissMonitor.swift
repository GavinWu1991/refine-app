import AppKit
import CoreGraphics

/// Hides the nonactivating polish panel.
///
/// Selection mode never becomes key, so `NSEvent` local monitors and SwiftUI
/// `onKeyPress` never see Esc. A session event tap uses the same Accessibility
/// permission as text capture and can swallow Esc while another app stays focused.
/// Clicks use local and global mouse monitors; mouse monitors do not need Input Monitoring.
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
    private var globalMonitor: Any?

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
        installMouseAndKeyMonitors()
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

    private func installMouseAndKeyMonitors() {
        var mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if escTap == nil {
            mask.insert(.keyDown)
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            let type = event.type
            let keyCode = event.keyCode
            let flags = event.modifierFlags
            let point = NSEvent.mouseLocation
            let handled = MainActor.assumeIsolated {
                self?.consumeAppEvent(type: type, keyCode: keyCode, flags: flags, point: point) ?? false
            }
            if handled, type == .keyDown { return nil }
            return event
        }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            let type = event.type
            let keyCode = event.keyCode
            let flags = event.modifierFlags
            let point = NSEvent.mouseLocation
            MainActor.assumeIsolated {
                _ = self?.consumeAppEvent(type: type, keyCode: keyCode, flags: flags, point: point)
            }
        }
    }

    private func consumeAppEvent(
        type: NSEvent.EventType,
        keyCode: UInt16,
        flags: NSEvent.ModifierFlags,
        point: NSPoint
    ) -> Bool {
        guard isActive, panel?.isVisible == true, !menuIsTracking else { return false }
        if type == .keyDown {
            guard keyCode == Self.escapeKeyCode, flags.isDisjoint(with: Self.blockingModifiers) else { return false }
            onDismiss()
            return true
        }
        guard type == .leftMouseDown || type == .rightMouseDown || type == .otherMouseDown else { return false }
        if clickIsInsidePanelChrome(point) { return false }
        onDismiss()
        return true
    }

    private func clickIsInsidePanelChrome(_ point: NSPoint) -> Bool {
        guard let panel else { return false }
        if panel.frame.contains(point) { return true }
        let number = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0)
        guard number != 0, let window = NSApp.window(withWindowNumber: number) else { return false }
        return window == panel || window.parent == panel || window.sheetParent == panel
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
