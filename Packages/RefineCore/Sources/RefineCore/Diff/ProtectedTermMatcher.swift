import Foundation

public enum ProtectedTermMatcher {
    /// Filters active glossary terms that actually appear in `source` so prompts stay concise.
    public static func matchingTerms(in source: String, from terms: [ProtectedTerm]) -> [String] {
        guard !source.isEmpty else { return [] }
        var seen = Set<String>()
        var matched: [String] = []
        for entry in terms where entry.isEnabled && entry.deletedAt == nil {
            let trimmed = entry.term.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let key = trimmed.lowercased()
            guard !seen.contains(key) else { continue }
            if containsTerm(trimmed, in: source) {
                seen.insert(key)
                matched.append(trimmed)
            }
        }
        return matched
    }

    /// Returns any protected glossary terms that were present in `original` but dropped/altered in `polished`.
    public static func missingTerms(original: String, polished: String, terms: [String]) -> [String] {
        terms.filter { term in
            containsTerm(term, in: original) && !containsTerm(term, in: polished)
        }
    }

    private static func containsTerm(_ term: String, in text: String) -> Bool {
        var searchStart = text.startIndex
        while let range = text.range(of: term, options: [.literal], range: searchStart..<text.endIndex) {
            let leftOK: Bool = {
                guard range.lowerBound > text.startIndex else { return true }
                let prev = text[text.index(before: range.lowerBound)]
                return !(prev.isASCII && (prev.isLetter || prev.isNumber || prev == "_"))
            }()
            let rightOK: Bool = {
                guard range.upperBound < text.endIndex else { return true }
                let next = text[range.upperBound]
                return !(next.isASCII && (next.isLetter || next.isNumber || next == "_"))
            }()
            if leftOK && rightOK {
                return true
            }
            searchStart = range.upperBound
        }
        return false
    }
}
