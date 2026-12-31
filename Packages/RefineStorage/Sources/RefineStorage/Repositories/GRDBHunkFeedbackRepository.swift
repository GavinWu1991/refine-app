import Foundation
import GRDB
import RefineCore

public final class GRDBHunkFeedbackRepository: HunkFeedbackRepository, Sendable {
    private let pool: DatabasePool

    public init(pool: DatabasePool) {
        self.pool = pool
    }

    public func record(_ events: [HunkFeedbackEvent]) async throws {
        guard !events.isEmpty else { return }
        try await pool.write { db in
            for event in events {
                try HunkFeedbackEventRow.fromDomain(event).insert(db)
            }
        }
    }

    public func recentRejections(limit: Int) async throws -> [HunkFeedbackEvent] {
        let capped = max(1, limit)
        return try await pool.read { db in
            try HunkFeedbackEventRow
                .filter(Column("deleted_at") == nil && Column("decision") == HunkFeedbackDecision.rejected.rawValue)
                .order(Column("created_at").desc)
                .limit(capped)
                .fetchAll(db)
                .map { $0.toDomain() }
        }
    }
}
