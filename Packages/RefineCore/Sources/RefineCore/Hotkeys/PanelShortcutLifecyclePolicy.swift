import Foundation

public struct PanelModifierMask: OptionSet, Hashable, Sendable {
    public let rawValue: UInt32

    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    public static let command = PanelModifierMask(rawValue: 1 << 0)
    public static let shift = PanelModifierMask(rawValue: 1 << 1)
    public static let option = PanelModifierMask(rawValue: 1 << 2)
    public static let control = PanelModifierMask(rawValue: 1 << 3)
}

public enum PanelShortcutAction: Hashable, Sendable {
    case dismiss
    case primaryAction
    case secondaryAction
    case draftCommandReturn
    case cycleTone(backward: Bool)
    case cycleDiffMode
    case toggleExpand
    case forceRewrite
    case selectStyle(index: Int)
}

public struct PanelHotkeyBinding: Hashable, Sendable {
    public let id: UInt32
    public let keyCode: UInt32
    public let modifiers: PanelModifierMask
    public let action: PanelShortcutAction

    public init(id: UInt32, keyCode: UInt32, modifiers: PanelModifierMask, action: PanelShortcutAction) {
        self.id = id
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.action = action
    }
}

public enum PanelShortcutScope: Hashable, Sendable {
    case inactive
    case localDraft
    case selectionCarbonHotkeys
    case selectionEphemeralTap
}

public enum PanelShortcutLifecyclePolicy {
    public static let escapeKeyCode: UInt32 = 53
    public static let returnKeyCode: UInt32 = 36
    public static let keypadEnterKeyCode: UInt32 = 76
    public static let tabKeyCode: UInt32 = 48
    public static let diffKeyCode: UInt32 = 2
    public static let expandKeyCode: UInt32 = 14
    public static let forceRewriteKeyCode: UInt32 = 15
    /// ANSI key codes for 1 through 8 in slot order.
    public static let styleKeyCodes: [UInt32] = [18, 19, 20, 21, 23, 22, 26, 28]

    public static func resolveScope(
        isEnabled: Bool,
        isPanelVisible: Bool,
        isMenuTracking: Bool,
        isDraftSession: Bool,
        preferCarbonHotkeys: Bool,
        carbonRegistrationSucceeded: Bool
    ) -> PanelShortcutScope {
        guard isEnabled, isPanelVisible, !isMenuTracking else {
            return .inactive
        }
        if isDraftSession {
            return .localDraft
        }
        if preferCarbonHotkeys && carbonRegistrationSucceeded {
            return .selectionCarbonHotkeys
        }
        return .selectionEphemeralTap
    }

    public static func bindings(
        isDraftSession: Bool,
        maxStyleShortcutCount: Int
    ) -> [PanelHotkeyBinding] {
        var result: [PanelHotkeyBinding] = []
        var nextID: UInt32 = 1

        func append(_ keyCode: UInt32, _ modifiers: PanelModifierMask, _ action: PanelShortcutAction) {
            result.append(PanelHotkeyBinding(id: nextID, keyCode: keyCode, modifiers: modifiers, action: action))
            nextID += 1
        }

        append(escapeKeyCode, [], .dismiss)

        if isDraftSession {
            append(returnKeyCode, [.command], .draftCommandReturn)
            append(keypadEnterKeyCode, [.command], .draftCommandReturn)
        } else {
            append(returnKeyCode, [], .primaryAction)
            append(keypadEnterKeyCode, [], .primaryAction)
            append(returnKeyCode, [.shift], .secondaryAction)
            append(keypadEnterKeyCode, [.shift], .secondaryAction)
            append(tabKeyCode, [], .cycleTone(backward: false))
            append(tabKeyCode, [.shift], .cycleTone(backward: true))
        }

        append(diffKeyCode, [.command], .cycleDiffMode)
        append(expandKeyCode, [.command], .toggleExpand)
        append(forceRewriteKeyCode, [.command], .forceRewrite)

        let styleCount = min(max(0, maxStyleShortcutCount), styleKeyCodes.count)
        for index in 0..<styleCount {
            append(styleKeyCodes[index], [.command], .selectStyle(index: index))
        }

        return result
    }
}
