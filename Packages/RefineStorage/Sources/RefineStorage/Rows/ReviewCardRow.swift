import Foundation
import GRDB
import RefineCore

struct ReviewCardRow: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "review_cards"

    var id: String
    var sourceKind: String
    var sourceID: String
    var cardType: String
    var promptPayloadJSON: String
    var fsrsState: String
    var stability: Double
    var difficulty: Double
    var reps: Int
    var lapses: Int
    var dueAt: String
    var lastReviewedAt: String?
    var syncState: String
    var createdAt: String
    var updatedAt: String
    var deletedAt: String?
    var ckSystemFields: String?

    enum CodingKeys: String, CodingKey {
        case id
        case sourceKind = "source_kind"
        case sourceID = "source_id"
        case cardType = "card_type"
        case promptPayloadJSON = "prompt_payload_json"
        case fsrsState = "fsrs_state"
        case stability
        case difficulty
        case reps
        case lapses
        case dueAt = "due_at"
        case lastReviewedAt = "last_reviewed_at"
        case syncState = "sync_state"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
        case ckSystemFields = "ck_system_fields"
    }

    static func fromDomain(_ card: ReviewCard) -> ReviewCardRow {
        let payloadJSON: String
        if let data = try? JSONEncoder().encode(card.promptPayload),
           let text = String(data: data, encoding: .utf8) {
            payloadJSON = text
        } else {
            payloadJSON = "{}"
        }
        return ReviewCardRow(
            id: card.id,
            sourceKind: card.sourceKind.rawValue,
            sourceID: card.sourceID,
            cardType: card.cardType.rawValue,
            promptPayloadJSON: payloadJSON,
            fsrsState: card.fsrsState.rawValue,
            stability: card.stability,
            difficulty: card.difficulty,
            reps: card.reps,
            lapses: card.lapses,
            dueAt: card.dueAt,
            lastReviewedAt: card.lastReviewedAt,
            syncState: card.syncState,
            createdAt: card.createdAt,
            updatedAt: card.updatedAt,
            deletedAt: card.deletedAt,
            ckSystemFields: nil
        )
    }

    func toDomain() -> ReviewCard? {
        guard let kind = ReviewSourceKind(rawValue: sourceKind),
              let type = ReviewCardType(rawValue: cardType),
              let data = promptPayloadJSON.data(using: .utf8),
              let payload = try? JSONDecoder().decode(ReviewPromptPayload.self, from: data)
        else {
            return nil
        }
        let state = ReviewFSRSState(rawValue: fsrsState) ?? .new
        return ReviewCard(
            id: id,
            sourceKind: kind,
            sourceID: sourceID,
            cardType: type,
            promptPayload: payload,
            fsrsState: state,
            stability: stability,
            difficulty: difficulty,
            reps: reps,
            lapses: lapses,
            dueAt: dueAt,
            lastReviewedAt: lastReviewedAt,
            syncState: syncState,
            createdAt: createdAt,
            updatedAt: updatedAt,
            deletedAt: deletedAt
        )
    }
}
