import Foundation

public struct RedactionImportPreview: Sendable, Equatable {
    public let toInsert: [CustomRedactionRule]
    public let skippedDuplicateCount: Int
    public let skippedInvalidCount: Int
    public let invalidReasons: [String]

    public init(
        toInsert: [CustomRedactionRule],
        skippedDuplicateCount: Int,
        skippedInvalidCount: Int,
        invalidReasons: [String]
    ) {
        self.toInsert = toInsert
        self.skippedDuplicateCount = skippedDuplicateCount
        self.skippedInvalidCount = skippedInvalidCount
        self.invalidReasons = invalidReasons
    }
}

public enum RedactionImportError: Error, Sendable, Equatable {
    case unreadableUTF8
    case invalidJSON(String)
}

public enum RedactionImportExport {
    private struct PortableRule: Codable {
        var pattern: String
        var matchMode: CustomRedactionMatchMode?
        var caseInsensitive: Bool?
        var wholeWord: Bool?
        var semanticTag: CustomRedactionTag?
        var redactInHistory: Bool?
        var isEnabled: Bool?
        var note: String?
    }

    private struct PortableBundle: Codable {
        var version: Int
        var rules: [PortableRule]
    }

    public static func parseBulkLines(
        _ rawText: String,
        semanticTag: CustomRedactionTag,
        caseInsensitive: Bool,
        wholeWord: Bool,
        redactInHistory: Bool,
        existingRules: [CustomRedactionRule]
    ) -> RedactionImportPreview {
        let lines = rawText.components(separatedBy: .newlines)
        var drafts: [CustomRedactionRuleDraft] = []
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            drafts.append(CustomRedactionRuleDraft(
                pattern: trimmed,
                matchMode: .literal,
                caseInsensitive: caseInsensitive,
                wholeWord: wholeWord && !CustomRedactionRule.containsCJK(trimmed),
                semanticTag: semanticTag,
                redactInHistory: redactInHistory || semanticTag == .secret,
                isEnabled: true,
                note: ""
            ))
        }
        return buildPreview(from: drafts, existingRules: existingRules)
    }

    public static func parseImportData(
        _ data: Data,
        fileExtension: String,
        existingRules: [CustomRedactionRule]
    ) throws -> RedactionImportPreview {
        let ext = fileExtension.lowercased()
        if ext == "json" {
            let decoder = JSONDecoder()
            let portableRules: [PortableRule]
            if let bundle = try? decoder.decode(PortableBundle.self, from: data) {
                portableRules = bundle.rules
            } else if let direct = try? decoder.decode([PortableRule].self, from: data) {
                portableRules = direct
            } else {
                throw RedactionImportError.invalidJSON("无法解析 JSON 词库格式。")
            }
            let drafts = portableRules.map { item -> CustomRedactionRuleDraft in
                let mode = item.matchMode ?? .literal
                let tag = item.semanticTag ?? .term
                return CustomRedactionRuleDraft(
                    pattern: item.pattern,
                    matchMode: mode,
                    caseInsensitive: item.caseInsensitive ?? (mode == .literal),
                    wholeWord: item.wholeWord ?? (mode == .literal && !CustomRedactionRule.containsCJK(item.pattern)),
                    semanticTag: tag,
                    redactInHistory: item.redactInHistory ?? (tag == .secret),
                    isEnabled: item.isEnabled ?? true,
                    note: item.note ?? ""
                )
            }
            return buildPreview(from: drafts, existingRules: existingRules)
        }

        guard let text = String(data: data, encoding: .utf8) else {
            throw RedactionImportError.unreadableUTF8
        }

        if ext == "csv" {
            let lines = text.components(separatedBy: .newlines)
            var drafts: [CustomRedactionRuleDraft] = []
            for (index, line) in lines.enumerated() {
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
                let cols = splitCSVRow(trimmed)
                guard let first = cols.first?.trimmingCharacters(in: .whitespacesAndNewlines), !first.isEmpty else { continue }
                if index == 0 && first.lowercased() == "pattern" { continue }
                let tagRaw = cols.count > 1 ? cols[1].trimmingCharacters(in: .whitespacesAndNewlines).lowercased() : ""
                let tag = CustomRedactionTag(rawValue: tagRaw) ?? .term
                let note = cols.count > 2 ? cols[2].trimmingCharacters(in: .whitespacesAndNewlines) : ""
                drafts.append(CustomRedactionRuleDraft(
                    pattern: first,
                    matchMode: .literal,
                    caseInsensitive: true,
                    wholeWord: !CustomRedactionRule.containsCJK(first),
                    semanticTag: tag,
                    redactInHistory: tag == .secret,
                    isEnabled: true,
                    note: note
                ))
            }
            return buildPreview(from: drafts, existingRules: existingRules)
        }

        return parseBulkLines(
            text,
            semanticTag: .term,
            caseInsensitive: true,
            wholeWord: true,
            redactInHistory: false,
            existingRules: existingRules
        )
    }

    public static func exportJSON(
        _ rules: [CustomRedactionRule],
        excludeSecrets: Bool
    ) throws -> Data {
        let filtered = rules.filter { rule in
            guard rule.deletedAt == nil else { return false }
            if excludeSecrets && rule.semanticTag == .secret { return false }
            return true
        }
        let portable = filtered.map {
            PortableRule(
                pattern: $0.pattern,
                matchMode: $0.matchMode,
                caseInsensitive: $0.caseInsensitive,
                wholeWord: $0.wholeWord,
                semanticTag: $0.semanticTag,
                redactInHistory: $0.redactInHistory,
                isEnabled: $0.isEnabled,
                note: $0.note
            )
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(PortableBundle(version: 1, rules: portable))
    }

    public static func exportPlainText(
        _ rules: [CustomRedactionRule],
        excludeSecrets: Bool
    ) -> String {
        let filtered = rules.filter { rule in
            guard rule.deletedAt == nil else { return false }
            if excludeSecrets && rule.semanticTag == .secret { return false }
            return true
        }
        return filtered.map(\.pattern).joined(separator: "\n")
    }

    private static func buildPreview(
        from drafts: [CustomRedactionRuleDraft],
        existingRules: [CustomRedactionRule]
    ) -> RedactionImportPreview {
        var cumulative = existingRules.filter { $0.deletedAt == nil }
        var toInsert: [CustomRedactionRule] = []
        var skippedDuplicate = 0
        var skippedInvalid = 0
        var invalidReasons: [String] = []
        let now = Timestamp.string()

        for draft in drafts {
            let validation = RedactionRuleValidator.validate(draft: draft, existingRules: cumulative)
            if !validation.canSave {
                skippedInvalid += 1
                if let firstError = validation.errors.first {
                    invalidReasons.append(firstError.message)
                }
                continue
            }
            if validation.duplicateRuleID != nil {
                skippedDuplicate += 1
                continue
            }

            let rule = CustomRedactionRule(
                pattern: draft.pattern.trimmingCharacters(in: .whitespacesAndNewlines),
                matchMode: draft.matchMode,
                caseInsensitive: draft.caseInsensitive,
                wholeWord: draft.matchMode == .literal ? draft.wholeWord : false,
                semanticTag: draft.semanticTag,
                redactInHistory: draft.redactInHistory || draft.semanticTag == .secret,
                isEnabled: draft.isEnabled,
                note: draft.note,
                createdAt: now,
                updatedAt: now
            )
            cumulative.append(rule)
            toInsert.append(rule)
        }

        return RedactionImportPreview(
            toInsert: toInsert,
            skippedDuplicateCount: skippedDuplicate,
            skippedInvalidCount: skippedInvalid,
            invalidReasons: invalidReasons
        )
    }

    private static func splitCSVRow(_ row: String) -> [String] {
        var result: [String] = []
        var current = ""
        var inQuotes = false
        for ch in row {
            if ch == "\"" {
                inQuotes.toggle()
            } else if ch == "," && !inQuotes {
                result.append(current)
                current = ""
            } else {
                current.append(ch)
            }
        }
        result.append(current)
        return result
    }
}
