import AppKit
import Carbon.HIToolbox
import Foundation

public struct GlobalShortcut: Codable, Equatable, Sendable {
    public var keyCode: UInt32
    public var modifiers: UInt32
    public var display: String

    public static let refineDefault = GlobalShortcut(
        keyCode: UInt32(kVK_ANSI_R),
        modifiers: UInt32(cmdKey | shiftKey),
        display: "⇧⌘R"
    )

    public static let translateDefault = GlobalShortcut(
        keyCode: UInt32(kVK_ANSI_T),
        modifiers: UInt32(cmdKey | shiftKey),
        display: "⇧⌘T"
    )

    public var hasCommand: Bool { modifiers & UInt32(cmdKey) != 0 }
    public var hasControl: Bool { modifiers & UInt32(controlKey) != 0 }
}

public enum GlobalShortcutStore {
    private static let storageKey = "refine.shortcut.refinePolish"
    private static let syntaxFixKey = "refine.shortcut.syntaxFix"
    private static let translateKey = "refine.shortcut.translate"
    private static let translateDisabledKey = "refine.shortcut.translate.disabled"

    public static var isTranslateDisabled: Bool {
        UserDefaults.standard.bool(forKey: translateDisabledKey)
    }

    public static var translate: GlobalShortcut? {
        if isTranslateDisabled {
            return nil
        }
        guard let data = UserDefaults.standard.data(forKey: translateKey),
              let shortcut = try? JSONDecoder().decode(GlobalShortcut.self, from: data),
              shortcut.hasCommand || shortcut.hasControl
        else { return .translateDefault }
        return shortcut
    }

    public static func saveTranslate(_ shortcut: GlobalShortcut) {
        UserDefaults.standard.set(false, forKey: translateDisabledKey)
        guard let data = try? JSONEncoder().encode(shortcut) else { return }
        UserDefaults.standard.set(data, forKey: translateKey)
    }

    public static func disableTranslate() {
        UserDefaults.standard.set(true, forKey: translateDisabledKey)
    }

    public static func resetTranslateToDefault() {
        UserDefaults.standard.set(false, forKey: translateDisabledKey)
        UserDefaults.standard.removeObject(forKey: translateKey)
    }

    public static func conflictsWithTranslate(_ shortcut: GlobalShortcut) -> Bool {
        guard let active = translate else { return false }
        return sameBinding(active, shortcut)
    }

    /// Bound grammar-correction shortcut, or `nil` when the user has not set one.
    public static var syntaxFix: GlobalShortcut? {
        guard let data = UserDefaults.standard.data(forKey: syntaxFixKey),
              let shortcut = try? JSONDecoder().decode(GlobalShortcut.self, from: data),
              shortcut.hasCommand || shortcut.hasControl
        else { return nil }
        return shortcut
    }

    public static func saveSyntaxFix(_ shortcut: GlobalShortcut) {
        guard let data = try? JSONEncoder().encode(shortcut) else { return }
        UserDefaults.standard.set(data, forKey: syntaxFixKey)
    }

    public static func sameBinding(_ lhs: GlobalShortcut, _ rhs: GlobalShortcut) -> Bool {
        lhs.keyCode == rhs.keyCode && lhs.modifiers == rhs.modifiers
    }

    public static var current: GlobalShortcut {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let shortcut = try? JSONDecoder().decode(GlobalShortcut.self, from: data),
              shortcut.hasCommand || shortcut.hasControl
        else { return .refineDefault }
        return shortcut
    }

    public static func save(_ shortcut: GlobalShortcut) {
        guard let data = try? JSONEncoder().encode(shortcut) else { return }
        UserDefaults.standard.set(data, forKey: storageKey)
    }

    public static func make(keyCode: UInt16, flags: NSEvent.ModifierFlags, glyph: String) -> GlobalShortcut? {
        let deviceFlags = flags.intersection(.deviceIndependentFlagsMask)
        guard deviceFlags.contains(.command) || deviceFlags.contains(.control) else { return nil }
        var carbon: UInt32 = 0
        if deviceFlags.contains(.command) { carbon |= UInt32(cmdKey) }
        if deviceFlags.contains(.shift) { carbon |= UInt32(shiftKey) }
        if deviceFlags.contains(.option) { carbon |= UInt32(optionKey) }
        if deviceFlags.contains(.control) { carbon |= UInt32(controlKey) }
        var symbols = ""
        if deviceFlags.contains(.control) { symbols += "⌃" }
        if deviceFlags.contains(.option) { symbols += "⌥" }
        if deviceFlags.contains(.shift) { symbols += "⇧" }
        if deviceFlags.contains(.command) { symbols += "⌘" }
        let letter = glyph.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return GlobalShortcut(
            keyCode: UInt32(keyCode),
            modifiers: carbon,
            display: symbols + (letter.isEmpty ? "?" : letter)
        )
    }
}
