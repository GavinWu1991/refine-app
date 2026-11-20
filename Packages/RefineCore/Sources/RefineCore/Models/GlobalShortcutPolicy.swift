import Foundation

public enum GlobalShortcutPolicy {
    public static func allows(hasPrimaryKey: Bool, hasCommand: Bool, hasControl: Bool) -> Bool {
        hasPrimaryKey && (hasCommand || hasControl)
    }
}
