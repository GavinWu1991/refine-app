import Foundation

public enum LocalDiffReasonClassifier {
    private static let fillerWords: Set<String> = [
        "just", "actually", "basically", "really", "very", "quite", "rather",
        "simply", "literally", "definitely", "certainly", "perhaps", "maybe",
        "obviously", "clearly", "kind of", "sort of", "in order to", "so as to",
        "due to the fact that", "at this point in time", "for the purpose of",
    ]

    private static let articles: Set<String> = ["a", "an", "the"]

    private static let prepositions: Set<String> = [
        "in", "on", "at", "to", "for", "with", "by", "from", "of", "about",
        "into", "onto", "upon", "over", "under", "through", "between", "among",
        "against", "during", "within", "without", "toward", "towards",
    ]

    private static let politenessMarkers: Set<String> = [
        "please", "could", "would", "kindly", "appreciate", "thank", "thanks",
        "mind", "might", "may", "sorry", "excuse",
    ]

    public static func classify(original: String, polished: String) -> DiffReasonBadge? {
        let origTrimmed = original.trimmingCharacters(in: .whitespacesAndNewlines)
        let polTrimmed = polished.trimmingCharacters(in: .whitespacesAndNewlines)
        let origLower = origTrimmed.lowercased()
        let polLower = polTrimmed.lowercased()

        if origLower == polLower && origTrimmed != polTrimmed {
            return DiffReasonBadge(category: .punctuationOrCase)
        }
        if isPunctuationOnly(origTrimmed) && isPunctuationOnly(polTrimmed) {
            return DiffReasonBadge(category: .punctuationOrCase)
        }

        if !origLower.isEmpty && polLower.isEmpty {
            if fillerWords.contains(origLower) {
                return DiffReasonBadge(category: .fillerRemoval)
            }
            if articles.contains(origLower) {
                return DiffReasonBadge(category: .articleFix)
            }
            if prepositions.contains(origLower) {
                return DiffReasonBadge(category: .prepositionFix)
            }
            if isPunctuationOnly(origTrimmed) {
                return DiffReasonBadge(category: .punctuationOrCase)
            }
            return DiffReasonBadge(category: .clarityOrConcise, labelZh: "精简冗余")
        }

        if origLower.isEmpty && !polLower.isEmpty {
            if articles.contains(polLower) {
                return DiffReasonBadge(category: .articleFix)
            }
            if prepositions.contains(polLower) {
                return DiffReasonBadge(category: .prepositionFix)
            }
            if containsPolitenessMarker(polLower) {
                return DiffReasonBadge(category: .politenessTone)
            }
            if isPunctuationOnly(polTrimmed) {
                return DiffReasonBadge(category: .punctuationOrCase)
            }
        }

        if articles.contains(origLower) && articles.contains(polLower) {
            return DiffReasonBadge(category: .articleFix)
        }
        if prepositions.contains(origLower) && prepositions.contains(polLower) {
            return DiffReasonBadge(category: .prepositionFix)
        }
        if containsPolitenessMarker(polLower) && !containsPolitenessMarker(origLower) {
            return DiffReasonBadge(category: .politenessTone)
        }
        if fillerWords.contains(origLower) && !polLower.isEmpty {
            return DiffReasonBadge(category: .clarityOrConcise)
        }
        if looksLikeInflectionOrTenseChange(origLower, polLower) {
            return DiffReasonBadge(category: .tenseOrAgreement)
        }
        if !origLower.isEmpty && !polLower.isEmpty {
            return DiffReasonBadge(category: .vocabularyUpgrade)
        }
        return nil
    }

    private static func isPunctuationOnly(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        return text.unicodeScalars.allSatisfy { CharacterSet.punctuationCharacters.contains($0) }
    }

    private static func containsPolitenessMarker(_ lower: String) -> Bool {
        let words = lower.split { !$0.isLetter }.map(String.init)
        return words.contains { politenessMarkers.contains($0) }
    }

    private static func looksLikeInflectionOrTenseChange(_ lhs: String, _ rhs: String) -> Bool {
        guard lhs != rhs, lhs.count >= 3, rhs.count >= 3 else { return false }
        let pairs = [
            ("is", "are"), ("was", "were"), ("has", "have"), ("do", "does"),
            ("did", "done"), ("go", "went"), ("see", "saw"), ("make", "made"),
            ("take", "took"), ("write", "wrote"), ("written", "wrote"),
        ]
        if pairs.contains(where: { ($0.0 == lhs && $0.1 == rhs) || ($0.1 == lhs && $0.0 == rhs) }) {
            return true
        }
        let stemPrefix = lhs.commonPrefix(with: rhs)
        guard stemPrefix.count >= 3 else { return false }
        let lhsSuffix = String(lhs.dropFirst(stemPrefix.count))
        let rhsSuffix = String(rhs.dropFirst(stemPrefix.count))
        let inflectionSuffixes: Set<String> = ["", "s", "es", "ed", "d", "ing", "en", "ies", "y", "ied"]
        return inflectionSuffixes.contains(lhsSuffix) && inflectionSuffixes.contains(rhsSuffix)
    }
}

public enum DiffHunkBuilder {
    public static func buildHunks(from diff: WordDiff) -> [DiffHunk] {
        var hunks: [DiffHunk] = []
        var index = 0
        let changes = diff.changes

        while index < changes.count {
            switch changes[index] {
            case .equal(let text):
                hunks.append(
                    DiffHunk(
                        id: "hunk-\(hunks.count)",
                        originalText: text,
                        polishedText: text,
                        decision: .accepted,
                        reasonBadge: nil,
                        isInteractive: false
                    )
                )
                index += 1

            case .move(let text):
                hunks.append(
                    DiffHunk(
                        id: "hunk-\(hunks.count)",
                        originalText: text,
                        polishedText: text,
                        decision: .accepted,
                        reasonBadge: nil,
                        isInteractive: false
                    )
                )
                index += 1

            case .delete, .insert:
                var originalParts: [String] = []
                var polishedParts: [String] = []

                while index < changes.count {
                    switch changes[index] {
                    case .delete(let text):
                        originalParts.append(text)
                        index += 1
                    case .insert(let text):
                        polishedParts.append(text)
                        index += 1
                    case .equal(let text):
                        // Absorb a single whitespace separator inside a multi-word replacement phrase
                        // when followed immediately by another delete/insert.
                        if isWhitespaceOnly(text),
                           index + 1 < changes.count,
                           isEditChange(changes[index + 1]) {
                            originalParts.append(text)
                            polishedParts.append(text)
                            index += 1
                        } else {
                            break
                        }
                        continue
                    case .move:
                        break
                    }
                    if index < changes.count, case .equal(let text) = changes[index] {
                        if !(isWhitespaceOnly(text) && index + 1 < changes.count && isEditChange(changes[index + 1])) {
                            break
                        }
                    } else if index < changes.count, case .move = changes[index] {
                        break
                    }
                }

                let orig = originalParts.joined()
                let pol = polishedParts.joined()
                let badge = LocalDiffReasonClassifier.classify(original: orig, polished: pol)
                hunks.append(
                    DiffHunk(
                        id: "hunk-\(hunks.count)",
                        originalText: orig,
                        polishedText: pol,
                        decision: .accepted,
                        reasonBadge: badge,
                        isInteractive: true
                    )
                )
            }
        }
        return hunks
    }

    private static func isWhitespaceOnly(_ text: String) -> Bool {
        !text.isEmpty && text.allSatisfy { $0.isWhitespace }
    }

    private static func isEditChange(_ change: WordChange) -> Bool {
        switch change {
        case .delete, .insert: true
        case .equal, .move: false
        }
    }
}

public enum HunkRecomposer {
    public static func recompose(hunks: [DiffHunk]) -> String {
        var output = ""
        for hunk in hunks {
            let segment = hunk.effectiveText
            if segment.isEmpty { continue }
            if output.hasSuffix(" ") && segment.hasPrefix(" ") {
                output.append(String(segment.dropFirst()))
            } else {
                output.append(segment)
            }
        }
        return output
    }

    public static func isAllRejected(hunks: [DiffHunk]) -> Bool {
        let interactive = hunks.filter(\.isInteractive)
        guard !interactive.isEmpty else { return false }
        return interactive.allSatisfy { $0.decision == .rejected }
    }
}
