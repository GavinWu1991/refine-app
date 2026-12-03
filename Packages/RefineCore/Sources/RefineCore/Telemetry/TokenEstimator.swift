import Foundation

/// Deterministic Foundation-only token estimator for cancelled streams and endpoints
/// that do not return `usage` metadata.
public enum TokenEstimator {
    public static func estimateTokens(text: String) -> Int {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return 0
        }
        var weightedUnits = 0.0
        for scalar in text.unicodeScalars {
            if isCJKOrFullWidth(scalar) {
                weightedUnits += 0.65
            } else if CharacterSet.whitespacesAndNewlines.contains(scalar) {
                weightedUnits += 0.15
            } else {
                weightedUnits += 0.25
            }
        }
        return max(1, Int(ceil(weightedUnits)))
    }

    public static func estimateUsage(promptText: String, completionText: String) -> LLMTokenUsage {
        let prompt = estimateTokens(text: promptText)
        let completion = estimateTokens(text: completionText)
        return LLMTokenUsage(
            promptTokens: prompt,
            completionTokens: completion,
            totalTokens: prompt + completion,
            cachedTokens: nil,
            reasoningTokens: nil,
            source: .estimated
        )
    }

    private static func isCJKOrFullWidth(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x4E00...0x9FFF,   // CJK Unified Ideographs
             0x3400...0x4DBF,   // CJK Extension A
             0x3000...0x303F,   // CJK Symbols & Punctuation
             0x3040...0x309F,   // Hiragana
             0x30A0...0x30FF,   // Katakana
             0xAC00...0xD7AF,   // Hangul Syllables
             0xFF00...0xFFEF:   // Halfwidth and Fullwidth Forms
            return true
        default:
            return false
        }
    }
}
