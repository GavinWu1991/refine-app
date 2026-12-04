import Foundation

/// How much a grammar-only result changed the draft, after trimming both ends.
public struct SyntaxFixSummary: Sendable, Equatable {
    public var hasChanges: Bool
    public var originalWordCount: Int
    public var editRatio: Double
    public var heavyEdit: Bool

    public init(hasChanges: Bool, originalWordCount: Int, editRatio: Double, heavyEdit: Bool) {
        self.hasChanges = hasChanges
        self.originalWordCount = originalWordCount
        self.editRatio = editRatio
        self.heavyEdit = heavyEdit
    }

    /// Trims both ends, then compares words. A replacement counts once, as the larger of the deleted and inserted word counts.
    public static func make(original: String, corrected: String) -> SyntaxFixSummary {
        let trimmedOriginal = original.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedCorrected = corrected.trimmingCharacters(in: .whitespacesAndNewlines)
        let diff = WordDiffEngine.diff(original: trimmedOriginal, polished: trimmedCorrected)
        let originalWordCount = diff.changes.reduce(into: 0) { count, change in
            switch change {
            case .equal(let text), .delete(let text), .move(let text):
                if isWord(text) { count += 1 }
            case .insert:
                break
            }
        }
        var deletedWords = 0
        var insertedWords = 0
        for change in diff.changes {
            switch change {
            case .delete(let text) where isWord(text):
                deletedWords += 1
            case .insert(let text) where isWord(text):
                insertedWords += 1
            default:
                break
            }
        }
        let ratio = originalWordCount == 0
            ? 0
            : Double(max(deletedWords, insertedWords)) / Double(originalWordCount)
        return SyntaxFixSummary(
            hasChanges: !diff.isUnchanged,
            originalWordCount: originalWordCount,
            editRatio: ratio,
            heavyEdit: originalWordCount >= 6 && ratio > 0.35
        )
    }

    private static func isWord(_ token: String) -> Bool {
        token.contains { $0.isLetter || $0.isNumber }
    }
}
