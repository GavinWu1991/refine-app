import Foundation
import GRDB
import RefineCore

struct ReviewLogRow: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "review_logs"

    var id: String
    var cardID: String
    var rating: String
    var durationMs: Int?
    var reviewedAt: String
    var syncState: String
    var createdAt: String
    var updatedAt: String
    var deletedAt: String?
    var ckSystemFields: String?

    enum CodingKeys: String, CodingKey {
        case id
        case cardID = "card_id"
        case rating
        case durationMs = "duration_ms"
        case reviewedAt = "reviewed_at"
        case syncState = "sync_state"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
        case ckSystemFields = "ck_system_fields"
    }

    static func fromDomain(_ log: ReviewLog) -> ReviewLogRow {
        ReviewLogRow(
            id: log.id,
            cardID: log.cardID,
            rating: log.rating.rawValue,
            durationMs: log.durationMs,
            reviewedAt: log.reviewedAt,
            syncState: log.syncState,
            createdAt: log.createdAt,
            updatedAt: log.updatedAt,
            deletedAt: log.deletedAt,
            ckSystemFields: nil
        )
    }

    func toDomain() -> ReviewLog? {
        guard let parsed = ReviewRating(rawValue: rating) else { return nil }
        return ReviewLog(
            id: id,
            cardID: cardID,
            rating: parsed,
            durationMs: durationMs,
            reviewedAt: reviewedAt,
            syncState: syncState,
            createdAt: createdAt,
            updatedAt: updatedAt,
            deletedAt: deletedAt
        )
    }
}
