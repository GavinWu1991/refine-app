import AppKit
import Carbon.HIToolbox
import Foundation

public enum HotkeyManager {
    public static func onPolish(_ handler: @escaping @Sendable () -> Void) {
        HotkeyCenter.shared.register(handler)
    }

    public static func reregister() {
        HotkeyCenter.shared.reregister()
    }
}

private final class HotkeyCenter: @unchecked Sendable {
    static let shared = HotkeyCenter()

    private let lock = NSLock()
    private var handler: (@Sendable () -> Void)?
    private var hotKey: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?
    private var globalKeyUp: Any?
    private var localKeyUp: Any?
    private var isDown = false
    private let signature: OSType = 0x5246_4E45

    func register(_ handler: @escaping @Sendable () -> Void) {
        lock.lock()
        self.handler = handler
        let alreadyRegistered = hotKey != nil
        lock.unlock()
        guard !alreadyRegistered else { return }
        installHandlerIfNeeded()
        installKeyUpMonitors()
        registerCurrentShortcut()
    }

    func reregister() {
        lock.lock()
        let hotKey = hotKey
        self.hotKey = nil
        lock.unlock()
        if let hotKey {
            UnregisterEventHotKey(hotKey)
        }
        registerCurrentShortcut()
    }

    private func installHandlerIfNeeded() {
        lock.lock()
        let installed = eventHandler != nil
        lock.unlock()
        guard !installed else { return }
        var specs = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        var installedHandler: EventHandlerRef?
        let status = InstallEventHandler(
            GetEventDispatcherTarget(),
            carbonEventHandler,
            specs.count,
            &specs,
            Unmanaged.passUnretained(self).toOpaque(),
            &installedHandler
        )
        guard status == noErr else { return }
        lock.lock()
        eventHandler = installedHandler
        lock.unlock()
    }

    private func registerCurrentShortcut() {
        let shortcut = GlobalShortcutStore.current
        var registered: EventHotKeyRef?
        let status = RegisterEventHotKey(
            shortcut.keyCode,
            shortcut.modifiers,
            EventHotKeyID(signature: signature, id: 1),
            GetEventDispatcherTarget(),
            0,
            &registered
        )
        guard status == noErr, let registered else { return }
        lock.lock()
        hotKey = registered
        lock.unlock()
    }

    fileprivate func handle(_ event: EventRef?) -> OSStatus {
        guard let event else { return OSStatus(eventNotHandledErr) }
        let kind = Int(GetEventKind(event))
        guard kind == kEventHotKeyPressed || kind == kEventHotKeyReleased else {
            return OSStatus(eventNotHandledErr)
        }
        var hotKeyID = EventHotKeyID()
        let status = GetEventParameter(
            event,
            UInt32(kEventParamDirectObject),
            UInt32(typeEventHotKeyID),
            nil,
            MemoryLayout<EventHotKeyID>.size,
            nil,
            &hotKeyID
        )
        guard status == noErr, hotKeyID.signature == signature else {
            return status == noErr ? OSStatus(eventNotHandledErr) : status
        }
        if kind == kEventHotKeyPressed {
            lock.lock()
            isDown = true
            lock.unlock()
            return noErr
        }
        fireIfDown()
        return noErr
    }

    private func installKeyUpMonitors() {
        guard Thread.isMainThread else { return }
        let mask: NSEvent.EventTypeMask = [.keyUp]
        if globalKeyUp == nil {
            globalKeyUp = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
                self?.noteKeyUp(event)
            }
        }
        if localKeyUp == nil {
            localKeyUp = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
                self?.noteKeyUp(event)
                return event
            }
        }
    }

    private func noteKeyUp(_ event: NSEvent) {
        let code = GlobalShortcutStore.current.keyCode
        guard UInt32(event.keyCode) == code else { return }
        fireIfDown()
    }

    private func fireIfDown() {
        lock.lock()
        guard isDown else {
            lock.unlock()
            return
        }
        isDown = false
        let handler = handler
        lock.unlock()
        handler?()
    }
}

nonisolated private func carbonEventHandler(
    _: EventHandlerCallRef?,
    event: EventRef?,
    userData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let userData else { return OSStatus(eventNotHandledErr) }
    let center = Unmanaged<HotkeyCenter>.fromOpaque(userData).takeUnretainedValue()
    return center.handle(event)
}
