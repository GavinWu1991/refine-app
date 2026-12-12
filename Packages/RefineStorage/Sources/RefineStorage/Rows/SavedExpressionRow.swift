import Foundation
import GRDB
import RefineCore

struct SavedExpressionRow: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "saved_expressions"

    var id: String
    var translationRecordID: String?
    var expressionKind: String
    var expressionText: String
    var normalizedText: String
    var meaningOrTranslation: String
    var phonetic: String?
    var usageNote: String?
    var examplesJSON: String?
    var sourceContext: String?
    var sourceAppBundleID: String?
    var sourceAppName: String?
    var lookupCountSnapshot: Int
    var syncState: String
    var createdAt: String
    var updatedAt: String
    var deletedAt: String?
    var ckSystemFields: String?

    enum CodingKeys: String, CodingKey {
        case id
        case translationRecordID = "translation_record_id"
        case expressionKind = "expression_kind"
        case expressionText = "expression_text"
        case normalizedText = "normalized_text"
        case meaningOrTranslation = "meaning_or_translation"
        case phonetic
        case usageNote = "usage_note"
        case examplesJSON = "examples_json"
        case sourceContext = "source_context"
        case sourceAppBundleID = "source_app_bundle_id"
        case sourceAppName = "source_app_name"
        case lookupCountSnapshot = "lookup_count_snapshot"
        case syncState = "sync_state"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
        case ckSystemFields = "ck_system_fields"
    }

    static func fromDomain(_ expression: SavedExpression) -> SavedExpressionRow {
        let jsonString: String?
        if expression.examples.isEmpty {
            jsonString = nil
        } else if let data = try? JSONEncoder().encode(expression.examples) {
            jsonString = String(data: data, encoding: .utf8)
        } else {
            jsonString = nil
        }
        return SavedExpressionRow(
            id: expression.id,
            translationRecordID: expression.translationRecordID,
            expressionKind: expression.kind.rawValue,
            expressionText: expression.expressionText,
            normalizedText: expression.normalizedText,
            meaningOrTranslation: expression.meaningOrTranslation,
            phonetic: expression.phonetic,
            usageNote: expression.usageNote,
            examplesJSON: jsonString,
            sourceContext: expression.sourceContext,
            sourceAppBundleID: expression.sourceAppBundleID,
            sourceAppName: expression.sourceAppName,
            lookupCountSnapshot: expression.lookupCountSnapshot,
            syncState: expression.syncState,
            createdAt: expression.createdAt,
            updatedAt: expression.updatedAt,
            deletedAt: expression.deletedAt,
            ckSystemFields: nil
        )
    }

    func toDomain() -> SavedExpression {
        let decodedExamples: [String]
        if let json = examplesJSON,
           let data = json.data(using: .utf8),
           let items = try? JSONDecoder().decode([String].self, from: data) {
            decodedExamples = items
        } else {
            decodedExamples = []
        }
        let kind = SavedExpressionKind(rawValue: expressionKind) ?? .vocabulary
        return SavedExpression(
            id: id,
            translationRecordID: translationRecordID,
            kind: kind,
            expressionText: expressionText,
            normalizedText: normalizedText,
            meaningOrTranslation: meaningOrTranslation,
            phonetic: phonetic,
            usageNote: usageNote,
            examples: decodedExamples,
            sourceContext: sourceContext,
            sourceAppBundleID: sourceAppBundleID,
            sourceAppName: sourceAppName,
            lookupCountSnapshot: lookupCountSnapshot,
            syncState: syncState,
            createdAt: createdAt,
            updatedAt: updatedAt,
            deletedAt: deletedAt
        )
    }
}
