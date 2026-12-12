import Foundation

public enum KnowledgeNormalizer {
    private static let edgeTrimCharacters = CharacterSet.whitespacesAndNewlines
        .union(.punctuationCharacters)
        .union(CharacterSet(charactersIn: "\"'“”‘’`~"))

    private static let trailingIntensifiers: [String] = [
        "so very much",
        "very much indeed",
        "so much",
        "very much",
        "a lot",
        "very",
        "really",
        "quite",
        "indeed",
        "actually",
        "just",
    ]

    private static let leadingModifiers: [String] = [
        "just ",
        "really ",
        "actually ",
        "basically ",
        "simply ",
    ]

    /// Expressions where trailing prepositions/particles change grammar & meaning
    /// (e.g., `thanks to` = "due to" must never collapse into `thanks`).
    private static let protectedPrepositionalPhrases: Set<String> = [
        "thanks to",
        "due to",
        "because of",
        "according to",
        "in spite of",
        "instead of",
        "regardless of",
        "look forward to",
        "looking forward to",
        "used to",
        "in order to",
        "so as to",
        "as well as",
        "prior to",
    ]

    /// Normalizes a single text fragment for canonical key comparison.
    public static func normalizeFragment(_ raw: String) -> String {
        let trimmed = raw
            .trimmingCharacters(in: edgeTrimCharacters)
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .lowercased()
        guard !trimmed.isEmpty else { return "" }

        if protectedPrepositionalPhrases.contains(trimmed) {
            return trimmed
        }
        for phrase in protectedPrepositionalPhrases where trimmed.hasPrefix(phrase + " ") {
            return phrase
        }

        var current = trimmed
        for prefix in leadingModifiers where current.hasPrefix(prefix) {
            let candidate = String(current.dropFirst(prefix.count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !candidate.isEmpty {
                current = candidate
            }
        }

        var changed = true
        while changed {
            changed = false
            for suffix in trailingIntensifiers {
                let marker = " " + suffix
                if current.hasSuffix(marker) {
                    let candidate = String(current.dropLast(marker.count))
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !candidate.isEmpty && !protectedPrepositionalPhrases.contains(candidate) {
                        current = candidate
                        changed = true
                        break
                    }
                }
            }
        }

        return current
    }

    /// Computes a deterministic canonical grouping key from a rewrite pair.
    public static func canonicalKey(sourceSpan: String?, preferredText: String) -> String {
        let preferredCore = normalizeFragment(preferredText)
        guard !preferredCore.isEmpty else { return "" }

        if let sourceSpan, !sourceSpan.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let sourceCore = normalizeFragment(sourceSpan)
            if !sourceCore.isEmpty && sourceCore != preferredCore {
                // Keep prepositional phrases distinct from standalone gratitude/expressions.
                if protectedPrepositionalPhrases.contains(preferredCore) {
                    return preferredCore
                }
                if sourceCore == "thank you" && preferredCore == "thanks" {
                    return "thanks"
                }
            }
        }
        return preferredCore
    }

    /// Groups `phrasing` and `tone` together when their canonical keys match,
    /// while keeping `term` and `glossary` isolated.
    public static func normalizedKindGroup(for kind: String) -> String {
        let lower = kind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch lower {
        case "phrasing", "tone":
            return "expression"
        default:
            return lower
        }
    }

    public static func tokenize(_ text: String) -> Set<String> {
        let parts = normalizeFragment(text)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        return Set(parts)
    }

    public static func tokenOverlapScore(_ lhs: String, _ rhs: String) -> Double {
        let left = tokenize(lhs)
        let right = tokenize(rhs)
        guard !left.isEmpty, !right.isEmpty else { return 0 }
        let intersection = left.intersection(right).count
        if intersection == 0 { return 0 }
        return Double(intersection) / Double(left.union(right).count)
    }
}
