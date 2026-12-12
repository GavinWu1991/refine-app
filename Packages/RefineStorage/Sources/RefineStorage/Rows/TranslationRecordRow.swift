import Foundation
import GRDB
import RefineCore

struct TranslationRecordRow: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "translation_records"

    var id: String
    var queryText: String
    var normalizedQuery: String
    var inputMode: String
    var sourceLocale: String?
    var targetLocale: String
    var translatedText: String
    var structuredPayloadJSON: String?
    var sourceAppBundleID: String?
    var sourceAppName: String?
    var provider: String?
    var model: String?
    var promptVersion: String?
    var syncState: String
    var createdAt: String
    var updatedAt: String
    var deletedAt: String?
    var ckSystemFields: String?

    enum CodingKeys: String, CodingKey {
        case id
        case queryText = "query_text"
        case normalizedQuery = "normalized_query"
        case inputMode = "input_mode"
        case sourceLocale = "source_locale"
        case targetLocale = "target_locale"
        case translatedText = "translated_text"
        case structuredPayloadJSON = "structured_payload_json"
        case sourceAppBundleID = "source_app_bundle_id"
        case sourceAppName = "source_app_name"
        case provider
        case model
        case promptVersion = "prompt_version"
        case syncState = "sync_state"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
        case ckSystemFields = "ck_system_fields"
    }

    static func fromDomain(_ record: TranslationRecord) -> TranslationRecordRow {
        let jsonString: String?
        if record.structuredItems.isEmpty {
            jsonString = nil
        } else if let data = try? JSONEncoder().encode(record.structuredItems) {
            jsonString = String(data: data, encoding: .utf8)
        } else {
            jsonString = nil
        }
        return TranslationRecordRow(
            id: record.id,
            queryText: record.queryText,
            normalizedQuery: record.normalizedQuery,
            inputMode: record.inputMode.rawValue,
            sourceLocale: record.sourceLocale,
            targetLocale: record.targetLocale,
            translatedText: record.translatedText,
            structuredPayloadJSON: jsonString,
            sourceAppBundleID: record.sourceAppBundleID,
            sourceAppName: record.sourceAppName,
            provider: record.provider,
            model: record.model,
            promptVersion: record.promptVersion,
            syncState: record.syncState,
            createdAt: record.createdAt,
            updatedAt: record.updatedAt,
            deletedAt: record.deletedAt,
            ckSystemFields: nil
        )
    }

    func toDomain() -> TranslationRecord {
        let decodedItems: [TranslationExpressionItem]
        if let json = structuredPayloadJSON,
           let data = json.data(using: .utf8),
           let items = try? JSONDecoder().decode([TranslationExpressionItem].self, from: data) {
            decodedItems = items
        } else {
            decodedItems = []
        }
        let mode = TranslationInputKind(rawValue: inputMode) ?? .wordOrPhrase
        return TranslationRecord(
            id: id,
            queryText: queryText,
            normalizedQuery: normalizedQuery,
            inputMode: mode,
            sourceLocale: sourceLocale,
            targetLocale: targetLocale,
            translatedText: translatedText,
            structuredItems: decodedItems,
            sourceAppBundleID: sourceAppBundleID,
            sourceAppName: sourceAppName,
            provider: provider,
            model: model,
            promptVersion: promptVersion,
            syncState: syncState,
            createdAt: createdAt,
            updatedAt: updatedAt,
            deletedAt: deletedAt
        )
    }
}
