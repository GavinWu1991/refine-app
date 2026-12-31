import Foundation
import GRDB
import RefineCore

struct ProtectedTermRow: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "protected_terms"

    var id: String
    var term: String
    var normalizedTerm: String
    var sourceKind: String
    var isEnabled: Bool
    var rejectionCount: Int
    var createdAt: String
    var updatedAt: String
    var deletedAt: String?

    enum CodingKeys: String, CodingKey {
        case id
        case term
        case normalizedTerm = "normalized_term"
        case sourceKind = "source_kind"
        case isEnabled = "is_enabled"
        case rejectionCount = "rejection_count"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
    }

    static func fromDomain(_ model: ProtectedTerm) -> ProtectedTermRow {
        ProtectedTermRow(
            id: model.id,
            term: model.term,
            normalizedTerm: model.normalizedTerm,
            sourceKind: model.sourceKind.rawValue,
            isEnabled: model.isEnabled,
            rejectionCount: model.rejectionCount,
            createdAt: model.createdAt,
            updatedAt: model.updatedAt,
            deletedAt: model.deletedAt
        )
    }

    func toDomain() -> ProtectedTerm {
        ProtectedTerm(
            id: id,
            term: term,
            normalizedTerm: normalizedTerm,
            sourceKind: ProtectedTermSourceKind(rawValue: sourceKind) ?? .manual,
            isEnabled: isEnabled,
            rejectionCount: rejectionCount,
            createdAt: createdAt,
            updatedAt: updatedAt,
            deletedAt: deletedAt
        )
    }
}

struct HunkFeedbackEventRow: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "hunk_feedback_events"

    var id: String
    var polishRecordID: String?
    var sourceSpan: String
    var suggestedSpan: String
    var decision: String
    var reasonCategory: String?
    var sourceAppBundleID: String?
    var createdAt: String
    var updatedAt: String
    var deletedAt: String?

    enum CodingKeys: String, CodingKey {
        case id
        case polishRecordID = "polish_record_id"
        case sourceSpan = "source_span"
        case suggestedSpan = "suggested_span"
        case decision
        case reasonCategory = "reason_category"
        case sourceAppBundleID = "source_app_bundle_id"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
    }

    static func fromDomain(_ model: HunkFeedbackEvent) -> HunkFeedbackEventRow {
        HunkFeedbackEventRow(
            id: model.id,
            polishRecordID: model.polishRecordID,
            sourceSpan: model.sourceSpan,
            suggestedSpan: model.suggestedSpan,
            decision: model.decision.rawValue,
            reasonCategory: model.reasonCategory?.rawValue,
            sourceAppBundleID: model.sourceAppBundleID,
            createdAt: model.createdAt,
            updatedAt: model.updatedAt,
            deletedAt: model.deletedAt
        )
    }

    func toDomain() -> HunkFeedbackEvent {
        HunkFeedbackEvent(
            id: id,
            polishRecordID: polishRecordID,
            sourceSpan: sourceSpan,
            suggestedSpan: suggestedSpan,
            decision: HunkFeedbackDecision(rawValue: decision) ?? .rejected,
            reasonCategory: reasonCategory.flatMap { DiffReasonCategory(rawValue: $0) },
            sourceAppBundleID: sourceAppBundleID,
            createdAt: createdAt,
            updatedAt: updatedAt,
            deletedAt: deletedAt
        )
    }
}

struct FamiliarityOverrideRow: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "familiarity_overrides"

    var id: String
    var targetKind: String
    var targetID: String
    var familiarityLevel: String
    var createdAt: String
    var updatedAt: String
    var deletedAt: String?

    enum CodingKeys: String, CodingKey {
        case id
        case targetKind = "target_kind"
        case targetID = "target_id"
        case familiarityLevel = "familiarity_level"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
    }
}
