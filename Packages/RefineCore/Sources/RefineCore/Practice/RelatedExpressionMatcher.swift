import Foundation

public enum RelatedExpressionMatcher {
    public static func findRelated(
        for target: SavedExpression,
        in pool: [SavedExpression],
        limit: Int = 5
    ) -> [SavedExpression] {
        let targetStems = stems(in: target.expressionText)
        let targetBundle = target.sourceAppBundleID?.trimmingCharacters(in: .whitespacesAndNewlines)

        let scored: [(expression: SavedExpression, score: Int)] = pool.compactMap { candidate in
            guard candidate.id != target.id, candidate.deletedAt == nil else { return nil }
            var score = 0
            let candidateStems = stems(in: candidate.expressionText)
            let sharedStemCount = targetStems.intersection(candidateStems).count
            if sharedStemCount > 0 {
                score += sharedStemCount * 10
            }
            if let targetBundle, !targetBundle.isEmpty, candidate.sourceAppBundleID == targetBundle {
                score += 3
            }
            guard score > 0 else { return nil }
            return (candidate, score)
        }

        return scored
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.expression.createdAt > rhs.expression.createdAt
            }
            .prefix(max(1, limit))
            .map(\.expression)
    }

    private static func stems(in text: String) -> Set<String> {
        let stopWords: Set<String> = ["the", "a", "an", "to", "of", "in", "on", "for", "with", "and", "or", "be", "is", "are"]
        let words = text.lowercased().split { !$0.isLetter }.map(String.init)
        var result = Set<String>()
        for word in words where word.count >= 4 && !stopWords.contains(word) {
            result.insert(String(word.prefix(5)))
        }
        return result
    }
}
