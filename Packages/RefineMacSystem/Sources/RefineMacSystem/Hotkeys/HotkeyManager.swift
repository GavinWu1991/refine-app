import AppKit
import Carbon.HIToolbox
import Foundation

/// Global polish hotkey. Carbon `RegisterEventHotKey` so Command-Shift-R works without
/// Input Monitoring. The KeyboardShortcuts package cannot compile with Command Line Tools:
/// its SwiftUI macros need plugins that are not in that toolchain.
public enum HotkeyManager {
    public static func onPolish(_ handler: @escaping @Sendable () -> Void) {
        HotkeyCenter.shared.registerPolish(handler)
    }
}

private final class HotkeyCenter: @unchecked Sendable {
    static let shared = HotkeyCenter()

    private let lock = NSLock()
    private var handler: (@Sendable () -> Void)?
    private var hotKey: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?
    private let signature: OSType = 0x5246_4E45

    func registerPolish(_ handler: @escaping @Sendable () -> Void) {
        lock.lock()
        self.handler = handler
        let alreadyRegistered = hotKey != nil
        lock.unlock()
        guard !alreadyRegistered else { return }

        var specs = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        var installed: EventHandlerRef?
        let installStatus = InstallEventHandler(
            GetEventDispatcherTarget(),
            carbonEventHandler,
            specs.count,
            &specs,
            Unmanaged.passUnretained(self).toOpaque(),
            &installed
        )
        guard installStatus == noErr else { return }

        var registered: EventHotKeyRef?
        let registerStatus = RegisterEventHotKey(
            UInt32(kVK_ANSI_R),
            UInt32(cmdKey | shiftKey),
            EventHotKeyID(signature: signature, id: 1),
            GetEventDispatcherTarget(),
            0,
            &registered
        )
        guard registerStatus == noErr, let registered else { return }

        lock.lock()
        eventHandler = installed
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
        if kind == kEventHotKeyReleased {
            lock.lock()
            let handler = handler
            lock.unlock()
            handler?()
        }
        return noErr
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
