import AppKit
import Carbon.HIToolbox
import Foundation

public enum HotkeyManager {
    public static func onPolish(_ handler: @escaping @Sendable () -> Void) {
        HotkeyCenter.shared.setPolishHandler(handler)
    }

    public static func onSyntaxFix(_ handler: @escaping @Sendable () -> Void) {
        HotkeyCenter.shared.setSyntaxHandler(handler)
    }

    public static func onTranslate(_ handler: @escaping @Sendable () -> Void) {
        HotkeyCenter.shared.setTranslateHandler(handler)
    }

    public static func reregister() {
        HotkeyCenter.shared.reregister()
    }
}

private final class HotkeyCenter: @unchecked Sendable {
    static let shared = HotkeyCenter()

    private let lock = NSLock()
    private var polishHandler: (@Sendable () -> Void)?
    private var syntaxHandler: (@Sendable () -> Void)?
    private var translateHandler: (@Sendable () -> Void)?
    private var polishHotKey: EventHotKeyRef?
    private var syntaxHotKey: EventHotKeyRef?
    private var translateHotKey: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?
    private var globalKeyUp: Any?
    private var localKeyUp: Any?
    private var pressedID: UInt32?
    private let signature: OSType = 0x5246_4E45
    private let polishID: UInt32 = 1
    private let syntaxID: UInt32 = 2
    private let translateID: UInt32 = 3

    func setPolishHandler(_ handler: @escaping @Sendable () -> Void) {
        lock.lock()
        polishHandler = handler
        lock.unlock()
        installHandlerIfNeeded()
        installKeyUpMonitors()
        registerPolishShortcutIfNeeded()
    }

    func setSyntaxHandler(_ handler: @escaping @Sendable () -> Void) {
        lock.lock()
        syntaxHandler = handler
        lock.unlock()
        installHandlerIfNeeded()
        installKeyUpMonitors()
        registerSyntaxShortcutIfNeeded()
    }

    func setTranslateHandler(_ handler: @escaping @Sendable () -> Void) {
        lock.lock()
        translateHandler = handler
        lock.unlock()
        installHandlerIfNeeded()
        installKeyUpMonitors()
        registerTranslateShortcutIfNeeded()
    }

    func reregister() {
        lock.lock()
        let polish = polishHotKey
        let syntax = syntaxHotKey
        let translate = translateHotKey
        polishHotKey = nil
        syntaxHotKey = nil
        translateHotKey = nil
        pressedID = nil
        lock.unlock()
        if let polish { UnregisterEventHotKey(polish) }
        if let syntax { UnregisterEventHotKey(syntax) }
        if let translate { UnregisterEventHotKey(translate) }
        registerPolishShortcutIfNeeded()
        registerSyntaxShortcutIfNeeded()
        registerTranslateShortcutIfNeeded()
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

    private func registerPolishShortcutIfNeeded() {
        lock.lock()
        let already = polishHotKey != nil
        lock.unlock()
        guard !already else { return }
        let shortcut = GlobalShortcutStore.current
        var registered: EventHotKeyRef?
        let status = RegisterEventHotKey(
            shortcut.keyCode,
            shortcut.modifiers,
            EventHotKeyID(signature: signature, id: polishID),
            GetEventDispatcherTarget(),
            0,
            &registered
        )
        guard status == noErr, let registered else { return }
        lock.lock()
        polishHotKey = registered
        lock.unlock()
    }

    private func registerSyntaxShortcutIfNeeded() {
        lock.lock()
        let already = syntaxHotKey != nil
        lock.unlock()
        guard !already, let shortcut = GlobalShortcutStore.syntaxFix else { return }
        var registered: EventHotKeyRef?
        let status = RegisterEventHotKey(
            shortcut.keyCode,
            shortcut.modifiers,
            EventHotKeyID(signature: signature, id: syntaxID),
            GetEventDispatcherTarget(),
            0,
            &registered
        )
        guard status == noErr, let registered else { return }
        lock.lock()
        syntaxHotKey = registered
        lock.unlock()
    }

    private func registerTranslateShortcutIfNeeded() {
        lock.lock()
        let already = translateHotKey != nil
        lock.unlock()
        guard !already, let shortcut = GlobalShortcutStore.translate else { return }
        var registered: EventHotKeyRef?
        let status = RegisterEventHotKey(
            shortcut.keyCode,
            shortcut.modifiers,
            EventHotKeyID(signature: signature, id: translateID),
            GetEventDispatcherTarget(),
            0,
            &registered
        )
        guard status == noErr, let registered else { return }
        lock.lock()
        translateHotKey = registered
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
            pressedID = hotKeyID.id
            lock.unlock()
            return noErr
        }
        fireIfPressed(hotKeyID.id)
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
        lock.lock()
        let pressed = pressedID
        lock.unlock()
        guard let pressed else { return }
        let code = UInt32(event.keyCode)
        switch pressed {
        case polishID where code == GlobalShortcutStore.current.keyCode:
            fireIfPressed(polishID)
        case syntaxID where code == GlobalShortcutStore.syntaxFix?.keyCode:
            fireIfPressed(syntaxID)
        case translateID where code == GlobalShortcutStore.translate?.keyCode:
            fireIfPressed(translateID)
        default:
            break
        }
    }

    private func fireIfPressed(_ id: UInt32) {
        lock.lock()
        guard pressedID == id else {
            lock.unlock()
            return
        }
        pressedID = nil
        let handler: (@Sendable () -> Void)?
        switch id {
        case syntaxID: handler = syntaxHandler
        case translateID: handler = translateHandler
        default: handler = polishHandler
        }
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
