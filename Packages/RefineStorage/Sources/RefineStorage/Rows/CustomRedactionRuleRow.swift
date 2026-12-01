import Foundation
import GRDB
import RefineCore

struct CustomRedactionRuleRow: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "custom_redaction_rules"

    var id: String
    var pattern: String
    var matchMode: String
    var caseInsensitive: Bool
    var wholeWord: Bool
    var semanticTag: String
    var redactInHistory: Bool
    var isEnabled: Bool
    var note: String?
    var createdAt: String
    var updatedAt: String
    var deletedAt: String?

    enum CodingKeys: String, CodingKey {
        case id
        case pattern
        case matchMode = "match_mode"
        case caseInsensitive = "case_insensitive"
        case wholeWord = "whole_word"
        case semanticTag = "semantic_tag"
        case redactInHistory = "redact_in_history"
        case isEnabled = "is_enabled"
        case note
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
    }

    init(rule: CustomRedactionRule) {
        self.id = rule.id.lowercased()
        self.pattern = rule.pattern
        self.matchMode = rule.matchMode.rawValue
        self.caseInsensitive = rule.caseInsensitive
        self.wholeWord = rule.wholeWord
        self.semanticTag = rule.semanticTag.rawValue
        self.redactInHistory = rule.redactInHistory
        self.isEnabled = rule.isEnabled
        self.note = rule.note
        self.createdAt = rule.createdAt
        self.updatedAt = rule.updatedAt
        self.deletedAt = rule.deletedAt
    }

    func toDomain() -> CustomRedactionRule {
        CustomRedactionRule(
            id: id,
            pattern: pattern,
            matchMode: CustomRedactionMatchMode(rawValue: matchMode) ?? .literal,
            caseInsensitive: caseInsensitive,
            wholeWord: wholeWord,
            semanticTag: CustomRedactionTag(rawValue: semanticTag) ?? .term,
            redactInHistory: redactInHistory,
            isEnabled: isEnabled,
            note: note,
            createdAt: createdAt,
            updatedAt: updatedAt,
            deletedAt: deletedAt
        )
    }
}
