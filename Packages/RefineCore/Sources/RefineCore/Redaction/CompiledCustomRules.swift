import Foundation

/// Pre-compiled, immutable snapshot of enabled custom redaction rules for fast, thread-safe matching.
public struct CompiledCustomRules: Sendable {
    struct Entry: Sendable {
        let ruleID: String
        let semanticTag: CustomRedactionTag
        let redactInHistory: Bool
        let priority: Int
        let regex: NSRegularExpression
    }

    public static let empty = CompiledCustomRules(entries: [], invalidRuleIDs: [])

    let entries: [Entry]
    public let invalidRuleIDs: Set<String>

    public var activeCount: Int { entries.count }

    private init(entries: [Entry], invalidRuleIDs: Set<String>) {
        self.entries = entries
        self.invalidRuleIDs = invalidRuleIDs
    }

    /// Compiles all enabled, non-deleted rules. Broken or unsafe regex rules are isolated into `invalidRuleIDs`
    /// without failing compilation of the remaining rules.
    public static func compile(_ rules: [CustomRedactionRule]) -> CompiledCustomRules {
        var compiled: [Entry] = []
        var invalid: Set<String> = []

        for rule in rules {
            guard rule.deletedAt == nil, rule.isEnabled else { continue }
            let trimmed = rule.pattern.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                invalid.insert(rule.id)
                continue
            }

            let patternString: String
            var options: NSRegularExpression.Options = []
            if rule.caseInsensitive {
                options.insert(.caseInsensitive)
            }

            switch rule.matchMode {
            case .literal:
                let escaped = NSRegularExpression.escapedPattern(for: trimmed)
                if rule.wholeWord && !CustomRedactionRule.containsCJK(trimmed) {
                    patternString = "(?<![A-Za-z0-9_])\(escaped)(?![A-Za-z0-9_])"
                } else {
                    patternString = escaped
                }
            case .regex:
                if !RedactionRuleValidator.isRegexSafeToCompile(trimmed) {
                    invalid.insert(rule.id)
                    continue
                }
                patternString = trimmed
            }

            guard let regex = try? NSRegularExpression(pattern: patternString, options: options) else {
                invalid.insert(rule.id)
                continue
            }

            // Runtime guard against empty-match regexes.
            if rule.matchMode == .regex,
               let emptyMatch = regex.firstMatch(in: "", options: [], range: NSRange(location: 0, length: 0)),
               emptyMatch.range.length == 0 {
                invalid.insert(rule.id)
                continue
            }

            let priority = rule.semanticTag == .secret ? 250 : 100
            compiled.append(Entry(
                ruleID: rule.id,
                semanticTag: rule.semanticTag,
                redactInHistory: rule.redactInHistory || rule.semanticTag == .secret,
                priority: priority,
                regex: regex
            ))
        }

        return CompiledCustomRules(entries: compiled, invalidRuleIDs: invalid)
    }

    func detect(in text: String, highRiskOnly: Bool = false) -> [RawRedactionCandidate] {
        guard !text.isEmpty, !entries.isEmpty else { return [] }
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        var result: [RawRedactionCandidate] = []
        for entry in entries {
            if highRiskOnly && !entry.redactInHistory { continue }
            for match in entry.regex.matches(in: text, options: [], range: nsRange) {
                guard match.range.length > 0, let range = Range(match.range, in: text) else { continue }
                result.append(RawRedactionCandidate(
                    range: range,
                    category: .custom(entry.semanticTag),
                    source: .custom(ruleID: entry.ruleID),
                    priority: entry.priority,
                    isHighRisk: entry.redactInHistory
                ))
            }
        }
        return result
    }
}
