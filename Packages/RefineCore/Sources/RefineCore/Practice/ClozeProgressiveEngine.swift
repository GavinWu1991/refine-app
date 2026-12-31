import Foundation

public enum ClozeProgressiveEngine {
    public static func makeItem(from expression: SavedExpression) -> MicroPracticeItem {
        let sentence = firstNonEmpty(expression.sourceContext, expression.examples.first, expression.expressionText) ?? ""
        let target = expression.expressionText.trimmingCharacters(in: .whitespacesAndNewlines)
        let intent = firstNonEmpty(expression.meaningOrTranslation, expression.usageNote) ?? "根据语境补全被挖空的表达。"

        if let range = matchTargetRange(target: target, in: sentence) {
            let blanked = sentence.replacingCharacters(in: range, with: "______")
            let answer = String(sentence[range])
            return MicroPracticeItem(
                cardType: .cloze,
                status: .ready,
                promptText: blanked,
                hintZh: intent,
                answerText: answer
            )
        }

        return MicroPracticeFactory.makeActiveRecall(from: expression)
    }

    public static func hintText(
        answer: String,
        level: ClozeRevealLevel,
        revealedLetterCount: Int,
        intentZh: String
    ) -> String {
        let cleanAnswer = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanIntent = intentZh.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = cleanAnswer.split(separator: " ").map(String.init)
        let wordCountHint = words.count > 1 ? "（\(words.count) 个词）" : "（1 个词）"

        switch level {
        case .level0IntentOnly:
            return "\(cleanIntent) \(wordCountHint)"

        case .level1ProgressiveClues:
            let lettersToShow = max(1, revealedLetterCount)
            let maskedWords = words.map { word -> String in
                guard word.count > 1 else { return word }
                let shown = min(lettersToShow, max(1, word.count - 1))
                let prefix = String(word.prefix(shown))
                let blanks = String(repeating: "_", count: max(1, word.count - shown))
                return prefix + blanks
            }
            return "\(cleanIntent) · 提示：\(maskedWords.joined(separator: " "))"

        case .level2FullAnswer:
            return "\(cleanIntent) · 答案：\(cleanAnswer)"
        }
    }

    private static func matchTargetRange(target: String, in sentence: String) -> Range<String.Index>? {
        let trimmedSentence = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedSentence.isEmpty, !target.isEmpty else { return nil }

        if let exact = sentence.range(of: target, options: [.caseInsensitive, .diacriticInsensitive]) {
            return exact
        }

        // Fallback to common English inflection stem matching for single words.
        let targetWords = target.split(separator: " ").map(String.init)
        guard targetWords.count == 1, let single = targetWords.first, single.count >= 4 else {
            return nil
        }
        let stem = String(single.lowercased().prefix(max(4, single.count - 2)))
        let pattern = "\\b\(NSRegularExpression.escapedPattern(for: stem))[a-zA-Z]*\\b"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: sentence, range: NSRange(sentence.startIndex..<sentence.endIndex, in: sentence)),
              let swiftRange = Range(match.range, in: sentence)
        else {
            return nil
        }
        return swiftRange
    }

    private static func firstNonEmpty(_ values: String?...) -> String? {
        for value in values {
            if let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
                return trimmed
            }
        }
        return nil
    }
}
