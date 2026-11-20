import Foundation

public enum KeyMask {
    public static func display(_ key: String) -> String {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.count >= 8 {
            let hidden = trimmed.count - 4
            return String(repeating: "•", count: hidden) + trimmed.suffix(4)
        }
        return String(repeating: "•", count: trimmed.count)
    }
}
