import Foundation

public enum DiffAnnotationMatcher {
    public static func match(
        original: String,
        polished: String,
        diff: WordDiff,
        points: [KnowledgePoint]
    ) -> [DiffAnnotation] {
        let originalTokens = tokenRanges(in: original)
        let polishedTokens = tokenRanges(in: polished)
        let changedOriginal = changedTokenIndexes(
            tokens: originalTokens,
            changes: diff.changes,
            side: .original
        )
        let changedPolished = changedTokenIndexes(
            tokens: polishedTokens,
            changes: diff.changes,
            side: .polished
        )

        return points.map { point in
            let span = point.sourceSpan?.trimmingCharacters(in: .whitespacesAndNewlines)
            let preferred = point.preferredText.trimmingCharacters(in: .whitespacesAndNewlines)
            let sourceRange = span.flatMap { findSpan($0, in: original) }
            let preferredRange = preferred.isEmpty ? nil : findSpan(preferred, in: polished)

            var anchored = false
            if let sourceRange, overlapsChange(sourceRange, tokens: originalTokens, changed: changedOriginal) {
                anchored = true
            } else if let preferredRange, overlapsChange(preferredRange, tokens: polishedTokens, changed: changedPolished) {
                anchored = true
            }

            return DiffAnnotation(
                knowledgePointID: point.id,
                anchored: anchored,
                sourceRange: anchored ? sourceRange : sourceRange,
                preferredRange: preferredRange,
                sourceSpan: span?.isEmpty == false ? span : nil,
                preferredText: point.preferredText
            )
        }
    }

    private enum DiffSide {
        case original
        case polished
    }

    private static func findSpan(_ span: String, in text: String) -> Range<String.Index>? {
        let needle = span.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return nil }
        return text.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive])
    }

    private static func tokenRanges(in text: String) -> [(token: String, range: Range<String.Index>)] {
        let tokens = WordDiffEngine.tokenize(text)
        var cursor = text.startIndex
        var result: [(String, Range<String.Index>)] = []
        for token in tokens {
            guard !token.isEmpty else { continue }
            if let found = text[cursor...].range(of: token) {
                result.append((token, found))
                cursor = found.upperBound
            } else if let found = text.range(of: token, range: cursor..<text.endIndex) {
                result.append((token, found))
                cursor = found.upperBound
            }
        }
        return result
    }

    private static func changedTokenIndexes(
        tokens: [(token: String, range: Range<String.Index>)],
        changes: [WordChange],
        side: DiffSide
    ) -> Set<Int> {
        var changed = Set<Int>()
        var tokenIndex = 0
        for change in changes {
            switch (side, change) {
            case (.original, .equal), (.polished, .equal):
                tokenIndex += 1
            case (.original, .delete):
                if tokenIndex < tokens.count { changed.insert(tokenIndex) }
                tokenIndex += 1
            case (.polished, .insert), (.polished, .move):
                if tokenIndex < tokens.count { changed.insert(tokenIndex) }
                tokenIndex += 1
            case (.original, .insert), (.original, .move):
                break
            case (.polished, .delete):
                break
            }
        }
        if side == .original {
            // Moved original tokens are omitted from WordDiff output; treat leftover
            // original tokens that never appeared as `.equal` as changed.
            var equalCursor = 0
            let equalTokens = changes.compactMap { change -> String? in
                if case .equal(let value) = change { return value }
                return nil
            }
            for (index, token) in tokens.enumerated() {
                if equalCursor < equalTokens.count, equalTokens[equalCursor] == token.token {
                    equalCursor += 1
                } else if !changed.contains(index) {
                    changed.insert(index)
                }
            }
        }
        return changed
    }

    private static func overlapsChange(
        _ range: Range<String.Index>,
        tokens: [(token: String, range: Range<String.Index>)],
        changed: Set<Int>
    ) -> Bool {
        for (index, token) in tokens.enumerated() where changed.contains(index) {
            if token.range.overlaps(range) {
                return true
            }
        }
        return false
    }
}
