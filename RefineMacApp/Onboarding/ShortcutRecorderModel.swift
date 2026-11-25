import AppKit
import RefineCore
import RefineMacSystem

@MainActor
@Observable
final class ShortcutRecorderModel {
    private(set) var display = GlobalShortcutStore.current.display
    private(set) var isRecording = false
    private(set) var message: String?
    private var monitor: Any?

    func begin() {
        guard !isRecording else {
            stop()
            return
        }
        isRecording = true
        message = nil
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let keyCode = event.keyCode
            let flags = event.modifierFlags
            let glyph = event.charactersIgnoringModifiers ?? ""
            let handled = MainActor.assumeIsolated {
                self?.consume(keyCode: keyCode, flags: flags, glyph: glyph) ?? false
            }
            return handled ? nil : event
        }
    }

    func stop() {
        isRecording = false
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }

    private func consume(keyCode: UInt16, flags: NSEvent.ModifierFlags, glyph: String) -> Bool {
        guard isRecording else { return false }
        if keyCode == 53 {
            stop()
            return true
        }
        if Self.modifierKeyCodes.contains(keyCode) { return true }
        let deviceFlags = flags.intersection(.deviceIndependentFlagsMask)
        let allowed = GlobalShortcutPolicy.allows(
            hasPrimaryKey: true,
            hasCommand: deviceFlags.contains(.command),
            hasControl: deviceFlags.contains(.control)
        )
        guard allowed, let shortcut = GlobalShortcutStore.make(keyCode: keyCode, flags: flags, glyph: glyph) else {
            message = "需要带上 Command 或 Control。"
            return true
        }
        GlobalShortcutStore.save(shortcut)
        HotkeyManager.reregister()
        display = shortcut.display
        message = nil
        stop()
        return true
    }

    private static let modifierKeyCodes: Set<UInt16> = [54, 55, 56, 58, 59, 60, 61, 62]
}
