import Foundation

public enum TranslationInputClassifier {
    public static let oversizedCharacterThreshold = 2_000

    private static let terminalPunctuation: Set<Character> = [".", "?", "!", "。", "？", "！"]

    public static func isOversized(_ text: String) -> Bool {
        text.count > oversizedCharacterThreshold
    }

    public static func classifyKind(_ text: String) -> TranslationInputKind {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .wordOrPhrase }
        if trimmed.contains("\n") || trimmed.contains("\r") {
            return .sentenceOrParagraph
        }
        if let last = trimmed.last, terminalPunctuation.contains(last) {
            return .sentenceOrParagraph
        }

        let words = trimmed.split(whereSeparator: { $0.isWhitespace })
        let cjkCount = trimmed.unicodeScalars.filter { isCJKScalar($0) }.count
        if cjkCount > 0 && words.count <= 2 {
            return cjkCount <= 6 ? .wordOrPhrase : .sentenceOrParagraph
        }
        return words.count <= 4 ? .wordOrPhrase : .sentenceOrParagraph
    }

    public static func detectDirection(_ text: String) -> TranslationDirection {
        var cjkCount = 0
        var latinCount = 0
        for scalar in text.unicodeScalars {
            if isCJKScalar(scalar) {
                cjkCount += 1
            } else if (0x41...0x5A).contains(scalar.value) || (0x61...0x7A).contains(scalar.value) {
                latinCount += 1
            }
        }
        let total = cjkCount + latinCount
        guard total > 0, cjkCount > 0 else { return .toChinese }
        return Double(cjkCount) / Double(total) >= 0.5 ? .toEnglish : .toChinese
    }

    private static func isCJKScalar(_ scalar: Unicode.Scalar) -> Bool {
        (0x4E00...0x9FFF).contains(scalar.value) || (0x3400...0x4DBF).contains(scalar.value)
    }
}
