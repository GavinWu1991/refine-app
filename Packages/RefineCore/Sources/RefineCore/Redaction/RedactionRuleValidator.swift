import Foundation

public enum RedactionRuleValidator {
    public static let maxRegexLength = 512

    private static let englishStopwords: Set<String> = [
        "the", "is", "to", "in", "of", "and", "for", "on", "at", "by", "or", "as", "an", "it", "be", "we", "you", "are"
    ]

    /// Detects common catastrophic backtracking patterns such as `(a+)+`, `(.*)*`, `([a-z]+){2,}`.
    private static let nestedQuantifierRegex = try! NSRegularExpression(
        pattern: #"\((?:[^()\\]|\\.)*[+*](?:[^()\\]|\\.)*\)\s*(?:[+*]|\{\d*,?\d*\})"#,
        options: []
    )

    public static func validate(
        draft: CustomRedactionRuleDraft,
        existingRules: [CustomRedactionRule],
        editingRuleID: String? = nil
    ) -> RedactionRuleValidationResult {
        let trimmed = draft.pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        var errors: [RedactionRuleValidationIssue] = []
        var warnings: [RedactionRuleValidationIssue] = []
        var duplicateID: String?

        if trimmed.isEmpty {
            errors.append(RedactionRuleValidationIssue(
                kind: .emptyPattern,
                message: "匹配内容不能为空。"
            ))
            return RedactionRuleValidationResult(errors: errors, warnings: warnings, duplicateRuleID: nil)
        }

        // Duplicate check among active rules with equivalent mode & case sensitivity.
        let activeRules = existingRules.filter { $0.deletedAt == nil && $0.id != editingRuleID?.lowercased() }
        if let existing = activeRules.first(where: { isEquivalent(draftPattern: trimmed, mode: draft.matchMode, caseInsensitive: draft.caseInsensitive, existing: $0) }) {
            duplicateID = existing.id
            warnings.append(RedactionRuleValidationIssue(
                kind: .duplicate,
                message: "词库中已存在相同规则，建议直接编辑已有条目。"
            ))
        }

        switch draft.matchMode {
        case .literal:
            let lower = trimmed.lowercased()
            let isShortASCII = trimmed.count <= 2 && trimmed.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
            if isShortASCII || englishStopwords.contains(lower) {
                let advice = draft.wholeWord
                    ? "该词极短或属于高频英文停用词，可能造成大面积误替换，请确认是否仍要保存。"
                    : "该词极短或属于高频英文停用词，建议开启「整词匹配」并确认是否仍要保存。"
                warnings.append(RedactionRuleValidationIssue(
                    kind: .shortOrStopword,
                    message: advice
                ))
            }

        case .regex:
            if trimmed.count > maxRegexLength {
                errors.append(RedactionRuleValidationIssue(
                    kind: .regexTooLong,
                    message: "正则表达式超过 \(maxRegexLength) 字符上限，请简化规则。"
                ))
            }

            if hasCatastrophicBacktracking(trimmed) {
                errors.append(RedactionRuleValidationIssue(
                    kind: .catastrophicBacktracking,
                    message: "检测到嵌套量词（如 (a+)+），存在回溯卡顿风险，请简化正则。"
                ))
            }

            var options: NSRegularExpression.Options = []
            if draft.caseInsensitive {
                options.insert(.caseInsensitive)
            }
            do {
                let regex = try NSRegularExpression(pattern: trimmed, options: options)
                if let match = regex.firstMatch(in: "", options: [], range: NSRange(location: 0, length: 0)),
                   match.range.length == 0 {
                    errors.append(RedactionRuleValidationIssue(
                        kind: .emptyMatchRegex,
                        message: "该正则可匹配空字符串（如 .* 或 a*），会导致异常替换，已阻止保存。"
                    ))
                }
            } catch {
                errors.append(RedactionRuleValidationIssue(
                    kind: .invalidRegex,
                    message: "正则表达式语法无效：\(error.localizedDescription)"
                ))
            }
        }

        return RedactionRuleValidationResult(
            errors: errors,
            warnings: warnings,
            duplicateRuleID: duplicateID
        )
    }

    static func isRegexSafeToCompile(_ pattern: String) -> Bool {
        guard !pattern.isEmpty, pattern.count <= maxRegexLength else { return false }
        return !hasCatastrophicBacktracking(pattern)
    }

    static func hasCatastrophicBacktracking(_ pattern: String) -> Bool {
        let range = NSRange(pattern.startIndex..<pattern.endIndex, in: pattern)
        return nestedQuantifierRegex.firstMatch(in: pattern, options: [], range: range) != nil
    }

    static func isEquivalent(
        draftPattern: String,
        mode: CustomRedactionMatchMode,
        caseInsensitive: Bool,
        existing: CustomRedactionRule
    ) -> Bool {
        guard existing.matchMode == mode else { return false }
        let existingTrimmed = existing.pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        if caseInsensitive || existing.caseInsensitive {
            return draftPattern.lowercased() == existingTrimmed.lowercased()
        }
        return draftPattern == existingTrimmed
    }
}
