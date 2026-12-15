import Foundation
import GRDB
import RefineCore

struct PolishRecordRow: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "polish_records"

    var id: String
    var sourceText: String
    var polishedText: String?
    var sourceAppBundleID: String?
    var sourceAppName: String?
    var tone: String?
    var styleID: String?
    var styleNameSnapshot: String?
    var targetLocale: String?
    var provider: String?
    var model: String?
    var promptVersion: String?
    var adoptionState: String
    var adoptedAt: String?
    var extractionState: String
    var extractionError: String?
    var createdAt: String
    var updatedAt: String
    var deletedAt: String?
    var deletionCause: String?

    enum CodingKeys: String, CodingKey {
        case id
        case sourceText = "source_text"
        case polishedText = "polished_text"
        case sourceAppBundleID = "source_app_bundle_id"
        case sourceAppName = "source_app_name"
        case tone
        case styleID = "style_id"
        case styleNameSnapshot = "style_name_snapshot"
        case targetLocale = "target_locale"
        case provider
        case model
        case promptVersion = "prompt_version"
        case adoptionState = "adoption_state"
        case adoptedAt = "adopted_at"
        case extractionState = "extraction_state"
        case extractionError = "extraction_error"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
        case deletionCause = "deletion_cause"
    }

    func toDomain() -> PolishRecord {
        PolishRecord(
            id: id,
            sourceText: sourceText,
            polishedText: polishedText,
            sourceAppBundleID: sourceAppBundleID,
            sourceAppName: sourceAppName,
            tone: tone,
            styleID: styleID,
            styleNameSnapshot: styleNameSnapshot,
            targetLocale: targetLocale,
            provider: provider,
            model: model,
            promptVersion: promptVersion,
            adoptionState: adoptionState,
            adoptedAt: adoptedAt,
            extractionState: extractionState,
            extractionError: extractionError,
            createdAt: createdAt,
            updatedAt: updatedAt,
            deletedAt: deletedAt,
            deletionCause: deletionCause
        )
    }

    static func fromDomain(_ record: PolishRecord) -> PolishRecordRow {
        PolishRecordRow(
            id: record.id,
            sourceText: record.sourceText,
            polishedText: record.polishedText,
            sourceAppBundleID: record.sourceAppBundleID,
            sourceAppName: record.sourceAppName,
            tone: record.tone,
            styleID: record.styleID,
            styleNameSnapshot: record.styleNameSnapshot,
            targetLocale: record.targetLocale,
            provider: record.provider,
            model: record.model,
            promptVersion: record.promptVersion,
            adoptionState: record.adoptionState,
            adoptedAt: record.adoptedAt,
            extractionState: record.extractionState,
            extractionError: record.extractionError,
            createdAt: record.createdAt,
            updatedAt: record.updatedAt,
            deletedAt: record.deletedAt,
            deletionCause: record.deletionCause
        )
    }
}

struct KnowledgePointRow: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "knowledge_points"

    var id: String
    var polishRecordID: String?
    var kind: String
    var title: String
    var titleZh: String?
    var sourceSpan: String?
    var preferredText: String
    var preferredZh: String?
    var rationale: String?
    var rationaleZh: String?
    var confidence: Double?
    var schemaVersion: String
    var extractorProvider: String?
    var extractorModel: String?
    var createdAt: String
    var updatedAt: String
    var deletedAt: String?
    var deletionCause: String?
    var conceptID: String?
    var canonicalKey: String?
    var assignmentSource: String?
    var errorCategory: String?
    var patternKey: String?
    var patternTitle: String?
    var microTip: String?

    enum CodingKeys: String, CodingKey {
        case id
        case polishRecordID = "polish_record_id"
        case kind
        case title
        case titleZh = "title_zh"
        case sourceSpan = "source_span"
        case preferredText = "preferred_text"
        case preferredZh = "preferred_zh"
        case rationale
        case rationaleZh = "rationale_zh"
        case confidence
        case schemaVersion = "schema_version"
        case extractorProvider = "extractor_provider"
        case extractorModel = "extractor_model"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
        case deletionCause = "deletion_cause"
        case conceptID = "concept_id"
        case canonicalKey = "canonical_key"
        case assignmentSource = "assignment_source"
        case errorCategory = "error_category"
        case patternKey = "pattern_key"
        case patternTitle = "pattern_title"
        case microTip = "micro_tip"
    }

    func toDomain() -> KnowledgePoint {
        KnowledgePoint(
            id: id,
            polishRecordID: polishRecordID,
            kind: kind,
            title: title,
            titleZh: titleZh,
            sourceSpan: sourceSpan,
            preferredText: preferredText,
            preferredZh: preferredZh,
            rationale: rationale,
            rationaleZh: rationaleZh,
            confidence: confidence,
            schemaVersion: schemaVersion,
            extractorProvider: extractorProvider,
            extractorModel: extractorModel,
            createdAt: createdAt,
            updatedAt: updatedAt,
            deletedAt: deletedAt,
            deletionCause: deletionCause,
            conceptID: conceptID,
            canonicalKey: canonicalKey,
            assignmentSource: assignmentSource,
            errorCategory: errorCategory,
            patternKey: patternKey,
            patternTitle: patternTitle,
            microTip: microTip
        )
    }

    static func fromDomain(_ point: KnowledgePoint) -> KnowledgePointRow {
        KnowledgePointRow(
            id: point.id,
            polishRecordID: point.polishRecordID,
            kind: point.kind,
            title: point.title,
            titleZh: point.titleZh,
            sourceSpan: point.sourceSpan,
            preferredText: point.preferredText,
            preferredZh: point.preferredZh,
            rationale: point.rationale,
            rationaleZh: point.rationaleZh,
            confidence: point.confidence,
            schemaVersion: point.schemaVersion,
            extractorProvider: point.extractorProvider,
            extractorModel: point.extractorModel,
            createdAt: point.createdAt,
            updatedAt: point.updatedAt,
            deletedAt: point.deletedAt,
            deletionCause: point.deletionCause,
            conceptID: point.conceptID,
            canonicalKey: point.canonicalKey,
            assignmentSource: point.assignmentSource,
            errorCategory: Self.nilIfBlank(point.errorCategory),
            patternKey: Self.nilIfBlank(point.patternKey),
            patternTitle: Self.nilIfBlank(point.patternTitle),
            microTip: Self.nilIfBlank(point.microTip)
        )
    }

    private static func nilIfBlank(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}
