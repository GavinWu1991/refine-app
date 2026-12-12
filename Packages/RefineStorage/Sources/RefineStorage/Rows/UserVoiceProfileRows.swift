import Foundation
import GRDB
import RefineCore

struct UserVoiceProfileRow: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "user_voice_profiles"

    var id: String
    var summaryText: String
    var isEnabled: Bool
    var lastSynthesizedRecordCount: Int
    var lastSynthesizedAt: String?
    var synthesizerProvider: String?
    var synthesizerModel: String?
    var schemaVersion: String
    var createdAt: String
    var updatedAt: String
    var deletedAt: String?
    var ckSystemFields: String?

    enum CodingKeys: String, CodingKey {
        case id
        case summaryText = "summary_text"
        case isEnabled = "is_enabled"
        case lastSynthesizedRecordCount = "last_synthesized_record_count"
        case lastSynthesizedAt = "last_synthesized_at"
        case synthesizerProvider = "synthesizer_provider"
        case synthesizerModel = "synthesizer_model"
        case schemaVersion = "schema_version"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
        case ckSystemFields = "ck_system_fields"
    }

    func toDomain() -> UserVoiceProfile {
        UserVoiceProfile(
            id: id,
            summaryText: summaryText,
            isEnabled: isEnabled,
            lastSynthesizedRecordCount: lastSynthesizedRecordCount,
            lastSynthesizedAt: lastSynthesizedAt,
            synthesizerProvider: synthesizerProvider,
            synthesizerModel: synthesizerModel,
            schemaVersion: schemaVersion,
            createdAt: createdAt,
            updatedAt: updatedAt,
            deletedAt: deletedAt
        )
    }

    static func fromDomain(_ profile: UserVoiceProfile) -> UserVoiceProfileRow {
        UserVoiceProfileRow(
            id: profile.id,
            summaryText: profile.summaryText,
            isEnabled: profile.isEnabled,
            lastSynthesizedRecordCount: profile.lastSynthesizedRecordCount,
            lastSynthesizedAt: profile.lastSynthesizedAt,
            synthesizerProvider: profile.synthesizerProvider,
            synthesizerModel: profile.synthesizerModel,
            schemaVersion: profile.schemaVersion,
            createdAt: profile.createdAt,
            updatedAt: profile.updatedAt,
            deletedAt: profile.deletedAt,
            ckSystemFields: nil
        )
    }
}

struct UserVoiceTraitRow: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "user_voice_traits"

    var id: String
    var profileID: String
    var category: String
    var traitKey: String
    var title: String
    var guidance: String
    var evidenceCount: Int
    var confidence: Double?
    var sourceOrigin: String
    var state: String
    var createdAt: String
    var updatedAt: String
    var deletedAt: String?
    var ckSystemFields: String?
    var canonicalTopic: String?
    var mergedIntoTraitID: String?
    var consolidationSource: String?

    enum CodingKeys: String, CodingKey {
        case id
        case profileID = "profile_id"
        case category
        case traitKey = "trait_key"
        case title
        case guidance
        case evidenceCount = "evidence_count"
        case confidence
        case sourceOrigin = "source_origin"
        case state
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
        case ckSystemFields = "ck_system_fields"
        case canonicalTopic = "canonical_topic"
        case mergedIntoTraitID = "merged_into_trait_id"
        case consolidationSource = "consolidation_source"
    }

    func toDomain() -> UserVoiceTrait? {
        guard let parsedCategory = VoiceTraitCategory(rawValue: category) else {
            return nil
        }
        let parsedOrigin = VoiceTraitSourceOrigin(rawValue: sourceOrigin) ?? .synthesized
        let parsedState = VoiceTraitState(rawValue: state) ?? .active
        return UserVoiceTrait(
            id: id,
            profileID: profileID,
            category: parsedCategory,
            traitKey: traitKey,
            title: title,
            guidance: guidance,
            evidenceCount: evidenceCount,
            confidence: confidence,
            sourceOrigin: parsedOrigin,
            state: parsedState,
            createdAt: createdAt,
            updatedAt: updatedAt,
            deletedAt: deletedAt,
            canonicalTopic: canonicalTopic,
            mergedIntoTraitID: mergedIntoTraitID,
            consolidationSource: consolidationSource
        )
    }

    static func fromDomain(_ trait: UserVoiceTrait) -> UserVoiceTraitRow {
        UserVoiceTraitRow(
            id: trait.id,
            profileID: trait.profileID,
            category: trait.category.rawValue,
            traitKey: trait.traitKey,
            title: trait.title,
            guidance: trait.guidance,
            evidenceCount: trait.evidenceCount,
            confidence: trait.confidence,
            sourceOrigin: trait.sourceOrigin.rawValue,
            state: trait.state.rawValue,
            createdAt: trait.createdAt,
            updatedAt: trait.updatedAt,
            deletedAt: trait.deletedAt,
            ckSystemFields: nil,
            canonicalTopic: trait.canonicalTopic,
            mergedIntoTraitID: trait.mergedIntoTraitID,
            consolidationSource: trait.consolidationSource
        )
    }
}
