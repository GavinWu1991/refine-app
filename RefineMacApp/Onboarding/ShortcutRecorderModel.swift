import AppKit
import RefineCore
import RefineMacSystem

enum GlobalShortcutSlot {
    case polish
    case syntaxFix
    case translate
}

@MainActor
@Observable
final class ShortcutRecorderModel {
    let slot: GlobalShortcutSlot
    private(set) var display: String
    private(set) var isRecording = false
    private(set) var message: String?
    private var monitor: Any?

    init(slot: GlobalShortcutSlot = .polish) {
        self.slot = slot
        switch slot {
        case .polish:
            display = GlobalShortcutStore.current.display
        case .syntaxFix:
            display = GlobalShortcutStore.syntaxFix?.display ?? "未设置"
        case .translate:
            display = GlobalShortcutStore.translate?.display ?? "已停用"
        }
    }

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

    var isTranslateEnabled: Bool {
        GlobalShortcutStore.translate != nil
    }

    func disableTranslate() {
        guard slot == .translate else { return }
        GlobalShortcutStore.disableTranslate()
        HotkeyManager.reregister()
        display = "已停用"
        message = nil
        stop()
    }

    func resetTranslateToDefault() {
        guard slot == .translate else { return }
        let candidate = GlobalShortcut.translateDefault
        if GlobalShortcutStore.sameBinding(candidate, GlobalShortcutStore.current) {
            message = "默认组合 ⇧⌘T 已被唤起润色占用，请手动录制其他快捷键。"
            return
        }
        if let syntax = GlobalShortcutStore.syntaxFix, GlobalShortcutStore.sameBinding(candidate, syntax) {
            message = "默认组合 ⇧⌘T 已被语法纠错占用，请手动录制其他快捷键。"
            return
        }
        GlobalShortcutStore.resetTranslateToDefault()
        HotkeyManager.reregister()
        display = candidate.display
        message = nil
        stop()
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
        switch slot {
        case .syntaxFix where GlobalShortcutStore.sameBinding(shortcut, GlobalShortcutStore.current):
            message = "这个组合已经用于唤起润色，请另选一个。"
            return true
        case .syntaxFix where GlobalShortcutStore.conflictsWithTranslate(shortcut):
            message = "这个组合已经用于划词翻译，请另选一个。"
            return true
        case .translate where GlobalShortcutStore.sameBinding(shortcut, GlobalShortcutStore.current):
            message = "这个组合已经用于唤起润色，请另选一个。"
            return true
        case .translate:
            if let syntax = GlobalShortcutStore.syntaxFix, GlobalShortcutStore.sameBinding(shortcut, syntax) {
                message = "这个组合已经用于语法纠错，请另选一个。"
                return true
            }
            GlobalShortcutStore.saveTranslate(shortcut)
        case .polish:
            if let syntax = GlobalShortcutStore.syntaxFix, GlobalShortcutStore.sameBinding(shortcut, syntax) {
                message = "这个组合已经用于语法纠错，请另选一个。"
                return true
            }
            if GlobalShortcutStore.conflictsWithTranslate(shortcut) {
                message = "这个组合已经用于划词翻译，请另选一个。"
                return true
            }
            GlobalShortcutStore.save(shortcut)
        case .syntaxFix:
            GlobalShortcutStore.saveSyntaxFix(shortcut)
        }
        HotkeyManager.reregister()
        display = shortcut.display
        message = nil
        stop()
        return true
    }

    private static let modifierKeyCodes: Set<UInt16> = [54, 55, 56, 58, 59, 60, 61, 62]
}
