import Carbon.HIToolbox
import Foundation
import RefineCore

/// Registers and atomically tears down transient Carbon hotkeys while the floating panel is visible.
/// Using Carbon `RegisterEventHotKey` avoids creating a `CGEventTap` or global `NSEvent` monitor.
public final class PanelHotkeyBridge: @unchecked Sendable {
    private let lock = NSLock()
    private let signature: OSType = 0x5246_504E // "RFPN"
    private var eventHandler: EventHandlerRef?
    private var registeredHotKeys: [EventHotKeyRef] = []
    private var actionsByID: [UInt32: PanelShortcutAction] = [:]
    private var actionHandler: (@MainActor (PanelShortcutAction) -> Void)?

    public init() {}

    deinit {
        unregisterAll()
        lock.lock()
        let handler = eventHandler
        eventHandler = nil
        lock.unlock()
        if let handler {
            RemoveEventHandler(handler)
        }
    }

    /// Registers all `bindings` atomically. If any binding fails, rolls back all registered hotkeys and returns `false`.
    public func register(
        bindings: [PanelHotkeyBinding],
        handler: @escaping @MainActor (PanelShortcutAction) -> Void
    ) -> Bool {
        unregisterAll()
        guard installHandlerIfNeeded() else {
            return false
        }

        var refs: [EventHotKeyRef] = []
        var map: [UInt32: PanelShortcutAction] = [:]
        refs.reserveCapacity(bindings.count)

        for binding in bindings {
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(
                binding.keyCode,
                Self.carbonModifiers(from: binding.modifiers),
                EventHotKeyID(signature: signature, id: binding.id),
                GetEventDispatcherTarget(),
                0,
                &ref
            )
            guard status == noErr, let ref else {
                for existing in refs {
                    UnregisterEventHotKey(existing)
                }
                return false
            }
            refs.append(ref)
            map[binding.id] = binding.action
        }

        lock.lock()
        registeredHotKeys = refs
        actionsByID = map
        actionHandler = handler
        lock.unlock()
        return true
    }

    /// Idempotently unregisters all transient panel hotkeys and clears stored callbacks.
    public func unregisterAll() {
        lock.lock()
        let refs = registeredHotKeys
        registeredHotKeys.removeAll()
        actionsByID.removeAll()
        actionHandler = nil
        lock.unlock()

        for ref in refs {
            UnregisterEventHotKey(ref)
        }
    }

    private func installHandlerIfNeeded() -> Bool {
        lock.lock()
        let alreadyInstalled = eventHandler != nil
        lock.unlock()
        if alreadyInstalled { return true }

        var spec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        var installed: EventHandlerRef?
        let status = InstallEventHandler(
            GetEventDispatcherTarget(),
            panelCarbonEventHandler,
            1,
            &spec,
            Unmanaged.passUnretained(self).toOpaque(),
            &installed
        )
        guard status == noErr, let installed else { return false }

        lock.lock()
        if eventHandler == nil {
            eventHandler = installed
            lock.unlock()
        } else {
            lock.unlock()
            RemoveEventHandler(installed)
        }
        return true
    }

    fileprivate func handle(_ event: EventRef?) -> OSStatus {
        guard let event else { return OSStatus(eventNotHandledErr) }
        guard Int(GetEventKind(event)) == kEventHotKeyPressed else {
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

        lock.lock()
        let action = actionsByID[hotKeyID.id]
        let handler = actionHandler
        lock.unlock()

        guard let action, let handler else {
            return OSStatus(eventNotHandledErr)
        }
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                handler(action)
            }
        } else {
            Task { @MainActor in
                handler(action)
            }
        }
        return noErr
    }

    private static func carbonModifiers(from mask: PanelModifierMask) -> UInt32 {
        var modifiers: UInt32 = 0
        if mask.contains(.command) { modifiers |= UInt32(cmdKey) }
        if mask.contains(.shift) { modifiers |= UInt32(shiftKey) }
        if mask.contains(.option) { modifiers |= UInt32(optionKey) }
        if mask.contains(.control) { modifiers |= UInt32(controlKey) }
        return modifiers
    }
}

nonisolated private func panelCarbonEventHandler(
    _: EventHandlerCallRef?,
    event: EventRef?,
    userData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let userData else { return OSStatus(eventNotHandledErr) }
    let bridge = Unmanaged<PanelHotkeyBridge>.fromOpaque(userData).takeUnretainedValue()
    return bridge.handle(event)
}
