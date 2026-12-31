import Foundation
import GRDB
import RefineCore

public final class GRDBReviewCardRepository: ReviewCardRepository, Sendable {
    private let pool: DatabasePool

    public init(pool: DatabasePool) {
        self.pool = pool
    }

    public func enqueue(
        sourceKind: ReviewSourceKind,
        sourceID: String,
        cardType: ReviewCardType,
        payload: ReviewPromptPayload,
        at timestamp: String
    ) async throws -> ReviewEnqueueResult {
        guard payload.isComplete else {
            throw ReviewCardRepositoryError.invalidPayload
        }
        return try await pool.write { db in
            guard try Self.sourceIsAvailable(db, sourceKind: sourceKind, sourceID: sourceID) else {
                throw ReviewCardRepositoryError.sourceUnavailable
            }
            if let active = try Self.fetchActiveCard(db, sourceKind: sourceKind, sourceID: sourceID) {
                return ReviewEnqueueResult(card: active, alreadyEnrolled: true)
            }
            if var removed = try Self.fetchLatestRemovedCard(db, sourceKind: sourceKind, sourceID: sourceID) {
                removed.deletedAt = nil
                removed.updatedAt = timestamp
                try ReviewCardRow.fromDomain(removed).update(db)
                return ReviewEnqueueResult(card: removed, alreadyEnrolled: false)
            }
            let card = ReviewCard(
                sourceKind: sourceKind,
                sourceID: sourceID,
                cardType: cardType,
                promptPayload: payload,
                dueAt: timestamp,
                createdAt: timestamp,
                updatedAt: timestamp
            )
            try ReviewCardRow.fromDomain(card).insert(db)
            return ReviewEnqueueResult(card: card, alreadyEnrolled: false)
        }
    }

    public func removeFromPlan(cardID: String, at timestamp: String) async throws -> Bool {
        try await pool.write { db in
            try db.execute(
                sql: """
                    UPDATE review_cards
                    SET deleted_at = ?, updated_at = ?
                    WHERE id = ? AND deleted_at IS NULL
                    """,
                arguments: [timestamp, timestamp, cardID]
            )
            return db.changesCount > 0
        }
    }

    public func card(id: String) async throws -> ReviewCard? {
        try await pool.read { db in
            try ReviewCardRow.fetchOne(db, key: id)?.toDomain()
        }
    }

    public func activeCard(sourceKind: ReviewSourceKind, sourceID: String) async throws -> ReviewCard? {
        try await pool.read { db in
            try Self.fetchActiveCard(db, sourceKind: sourceKind, sourceID: sourceID)
        }
    }

    public func dueCards(now: String, limit: Int) async throws -> [ReviewCard] {
        let capped = max(0, limit)
        return try await pool.read { db in
            try Self.fetchDueCards(db, now: now, limit: capped)
        }
    }

    public func dueCount(now: String) async throws -> Int {
        try await pool.read { db in
            try Self.fetchDueCards(db, now: now, limit: nil).count
        }
    }

    public func logs(cardID: String) async throws -> [ReviewLog] {
        try await pool.read { db in
            try ReviewLogRow
                .filter(Column("card_id") == cardID && Column("deleted_at") == nil)
                .order(Column("reviewed_at").asc)
                .fetchAll(db)
                .compactMap { $0.toDomain() }
        }
    }

    public func commitReview(_ result: ReviewScheduleResult) async throws {
        try await pool.write { db in
            guard let existing = try ReviewCardRow.fetchOne(db, key: result.card.id),
                  existing.deletedAt == nil
            else {
                throw ReviewCardRepositoryError.cardNotFound
            }
            try ReviewCardRow.fromDomain(result.card).update(db)
            try ReviewLogRow.fromDomain(result.log).insert(db)
        }
    }

    public func allActiveCards() async throws -> [ReviewCard] {
        try await pool.read { db in
            try ReviewCardRow
                .filter(Column("deleted_at") == nil)
                .order(Column("due_at").asc)
                .fetchAll(db)
                .compactMap { $0.toDomain() }
        }
    }

    public func recentLogs(since timestamp: String) async throws -> [ReviewLog] {
        try await pool.read { db in
            try ReviewLogRow
                .filter(Column("deleted_at") == nil && Column("reviewed_at") >= timestamp)
                .order(Column("reviewed_at").asc)
                .fetchAll(db)
                .compactMap { $0.toDomain() }
        }
    }

    public func updatePayload(cardID: String, payload: ReviewPromptPayload, at timestamp: String) async throws {
        try await pool.write { db in
            guard var card = try ReviewCardRow.fetchOne(db, key: cardID)?.toDomain(),
                  card.deletedAt == nil
            else {
                throw ReviewCardRepositoryError.cardNotFound
            }
            card.promptPayload = payload
            card.updatedAt = timestamp
            try ReviewCardRow.fromDomain(card).update(db)
        }
    }

    private static func fetchActiveCard(
        _ db: Database,
        sourceKind: ReviewSourceKind,
        sourceID: String
    ) throws -> ReviewCard? {
        try ReviewCardRow.fetchOne(
            db,
            sql: """
                SELECT *
                FROM review_cards
                WHERE source_kind = ? AND source_id = ? AND deleted_at IS NULL
                ORDER BY created_at DESC
                LIMIT 1
                """,
            arguments: [sourceKind.rawValue, sourceID]
        )?.toDomain()
    }

    private static func fetchLatestRemovedCard(
        _ db: Database,
        sourceKind: ReviewSourceKind,
        sourceID: String
    ) throws -> ReviewCard? {
        try ReviewCardRow.fetchOne(
            db,
            sql: """
                SELECT *
                FROM review_cards
                WHERE source_kind = ? AND source_id = ? AND deleted_at IS NOT NULL
                ORDER BY deleted_at DESC, updated_at DESC
                LIMIT 1
                """,
            arguments: [sourceKind.rawValue, sourceID]
        )?.toDomain()
    }

    private static func fetchDueCards(_ db: Database, now: String, limit: Int?) throws -> [ReviewCard] {
        var sql = """
            SELECT c.*
            FROM review_cards AS c
            WHERE c.deleted_at IS NULL
              AND c.due_at <= ?
              AND (
                (c.source_kind = 'saved_expression' AND EXISTS (
                    SELECT 1 FROM saved_expressions s
                    WHERE s.id = c.source_id AND s.deleted_at IS NULL
                ))
                OR (c.source_kind = 'polish_record' AND EXISTS (
                    SELECT 1 FROM polish_records p
                    WHERE p.id = c.source_id AND p.deleted_at IS NULL
                ))
                OR (c.source_kind = 'knowledge_point' AND EXISTS (
                    SELECT 1
                    FROM knowledge_points kp
                    JOIN polish_records pr ON pr.id = kp.polish_record_id
                    WHERE kp.id = c.source_id
                      AND kp.deleted_at IS NULL
                      AND pr.deleted_at IS NULL
                ))
              )
            ORDER BY c.due_at ASC, c.created_at ASC
            """
        var arguments: [DatabaseValueConvertible] = [now]
        if let limit {
            sql += " LIMIT ?"
            arguments.append(limit)
        }
        return try ReviewCardRow.fetchAll(db, sql: sql, arguments: StatementArguments(arguments))
            .compactMap { $0.toDomain() }
    }

    private static func sourceIsAvailable(
        _ db: Database,
        sourceKind: ReviewSourceKind,
        sourceID: String
    ) throws -> Bool {
        switch sourceKind {
        case .savedExpression:
            return try Int.fetchOne(
                db,
                sql: "SELECT COUNT(*) FROM saved_expressions WHERE id = ? AND deleted_at IS NULL",
                arguments: [sourceID]
            ) ?? 0 > 0
        case .polishRecord:
            return try Int.fetchOne(
                db,
                sql: "SELECT COUNT(*) FROM polish_records WHERE id = ? AND deleted_at IS NULL",
                arguments: [sourceID]
            ) ?? 0 > 0
        case .knowledgePoint:
            return try Int.fetchOne(
                db,
                sql: """
                    SELECT COUNT(*)
                    FROM knowledge_points kp
                    JOIN polish_records pr ON pr.id = kp.polish_record_id
                    WHERE kp.id = ?
                      AND kp.deleted_at IS NULL
                      AND pr.deleted_at IS NULL
                    """,
                arguments: [sourceID]
            ) ?? 0 > 0
        }
    }
}
