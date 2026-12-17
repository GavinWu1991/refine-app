import AppKit
import Carbon.HIToolbox
import Foundation
import RefineCore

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
    private var triggerMachine = HotkeyTriggerStateMachine()
    private var fallbackWorkItem: DispatchWorkItem?
    private let signature: OSType = 0x5246_4E45
    private let polishID: UInt32 = 1
    private let syntaxID: UInt32 = 2
    private let translateID: UInt32 = 3

    func setPolishHandler(_ handler: @escaping @Sendable () -> Void) {
        lock.lock()
        polishHandler = handler
        lock.unlock()
        installHandlerIfNeeded()
        registerPolishShortcutIfNeeded()
    }

    func setSyntaxHandler(_ handler: @escaping @Sendable () -> Void) {
        lock.lock()
        syntaxHandler = handler
        lock.unlock()
        installHandlerIfNeeded()
        registerSyntaxShortcutIfNeeded()
    }

    func setTranslateHandler(_ handler: @escaping @Sendable () -> Void) {
        lock.lock()
        translateHandler = handler
        lock.unlock()
        installHandlerIfNeeded()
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
        triggerMachine.reset()
        fallbackWorkItem?.cancel()
        fallbackWorkItem = nil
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
            let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
            lock.lock()
            fallbackWorkItem?.cancel()
            let token = triggerMachine.press(id: hotKeyID.id, nowMs: nowMs)
            let workItem = DispatchWorkItem { [weak self] in
                self?.fireFallback(token: token)
            }
            fallbackWorkItem = workItem
            let delayMs = Int(triggerMachine.fallbackDelayMs)
            lock.unlock()
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(delayMs), execute: workItem)
            return noErr
        }
        fireIfReleased(hotKeyID.id)
        return noErr
    }

    private func fireIfReleased(_ id: UInt32) {
        lock.lock()
        guard triggerMachine.release(id: id) else {
            lock.unlock()
            return
        }
        fallbackWorkItem?.cancel()
        fallbackWorkItem = nil
        let handler = handler(for: id)
        lock.unlock()
        handler?()
    }

    private func fireFallback(token: UInt64) {
        lock.lock()
        guard let id = triggerMachine.fallbackTimeout(token: token) else {
            lock.unlock()
            return
        }
        fallbackWorkItem = nil
        let handler = handler(for: id)
        lock.unlock()
        handler?()
    }

    private func handler(for id: UInt32) -> (@Sendable () -> Void)? {
        switch id {
        case syntaxID: syntaxHandler
        case translateID: translateHandler
        default: polishHandler
        }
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
