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

    public static let empty = CompiledCustomRules(
        entries: [],
        invalidRuleIDs: [],
        disabledDomainPatterns: [],
        disabledLiteralRegexes: []
    )

    let entries: [Entry]
    public let invalidRuleIDs: Set<String>
    let disabledDomainPatterns: Set<String>
    let disabledLiteralRegexes: [NSRegularExpression]

    public var activeCount: Int { entries.count }

    private init(
        entries: [Entry],
        invalidRuleIDs: Set<String>,
        disabledDomainPatterns: Set<String>,
        disabledLiteralRegexes: [NSRegularExpression]
    ) {
        self.entries = entries
        self.invalidRuleIDs = invalidRuleIDs
        self.disabledDomainPatterns = disabledDomainPatterns
        self.disabledLiteralRegexes = disabledLiteralRegexes
    }

    public func excludedRanges(in text: String) -> [Range<String.Index>] {
        guard !text.isEmpty, !disabledLiteralRegexes.isEmpty else { return [] }
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        var ranges: [Range<String.Index>] = []
        for regex in disabledLiteralRegexes {
            for match in regex.matches(in: text, options: [], range: nsRange) {
                if match.range.length > 0, let range = Range(match.range, in: text) {
                    ranges.append(range)
                }
            }
        }
        return ranges
    }

    public func isHostExcluded(_ host: String) -> Bool {
        let normalized = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty, !disabledDomainPatterns.isEmpty else { return false }
        for pattern in disabledDomainPatterns {
            if normalized == pattern || normalized.hasSuffix(".\(pattern)") {
                return true
            }
        }
        return false
    }

    /// Compiles all enabled, non-deleted rules. Broken or unsafe regex rules are isolated into `invalidRuleIDs`
    /// without failing compilation of the remaining rules.
    public static func compile(_ rules: [CustomRedactionRule]) -> CompiledCustomRules {
        var compiled: [Entry] = []
        var invalid: Set<String> = []
        var disabledDomains: Set<String> = []
        var disabledLiterals: [NSRegularExpression] = []

        for rule in rules {
            guard rule.deletedAt == nil else { continue }
            let trimmed = rule.pattern.trimmingCharacters(in: .whitespacesAndNewlines)
            if !rule.isEnabled {
                if rule.matchMode == .literal, !trimmed.isEmpty {
                    var normalized = trimmed.lowercased()
                    if normalized.hasPrefix("*.") {
                        normalized.removeFirst(2)
                    }
                    while normalized.hasSuffix("/") {
                        normalized.removeLast()
                    }
                    if normalized.contains(".") || normalized == "localhost" {
                        disabledDomains.insert(normalized)
                    }
                    let escaped = NSRegularExpression.escapedPattern(for: trimmed)
                    let pattern = (rule.wholeWord && !CustomRedactionRule.containsCJK(trimmed))
                        ? "(?<![A-Za-z0-9_])\(escaped)(?![A-Za-z0-9_])"
                        : escaped
                    let opts: NSRegularExpression.Options = rule.caseInsensitive ? [.caseInsensitive] : []
                    if let regex = try? NSRegularExpression(pattern: pattern, options: opts) {
                        disabledLiterals.append(regex)
                    }
                }
                continue
            }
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

            let priority = rule.semanticTag == .secret ? 400 : 350
            compiled.append(Entry(
                ruleID: rule.id,
                semanticTag: rule.semanticTag,
                redactInHistory: rule.redactInHistory || rule.semanticTag == .secret,
                priority: priority,
                regex: regex
            ))
        }

        return CompiledCustomRules(
            entries: compiled,
            invalidRuleIDs: invalid,
            disabledDomainPatterns: disabledDomains,
            disabledLiteralRegexes: disabledLiterals
        )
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
