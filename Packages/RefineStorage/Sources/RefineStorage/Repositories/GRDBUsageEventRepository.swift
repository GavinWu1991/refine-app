import Foundation
import GRDB
import RefineCore

public final class GRDBUsageEventRepository: UsageEventRepository, Sendable {
    private let pool: DatabasePool

    public init(pool: DatabasePool) {
        self.pool = pool
    }

    public func insert(_ event: LLMUsageEvent) async throws {
        let row = LLMUsageEventRow.fromDomain(event)
        try await pool.write { db in
            try row.insert(db)
        }
    }

    public func attachPolishRecord(eventID: String, polishRecordID: String, at timestamp: String) async throws {
        try await pool.write { db in
            try db.execute(
                sql: """
                    UPDATE llm_usage_events
                    SET polish_record_id = ?, updated_at = ?
                    WHERE id = ? AND deleted_at IS NULL
                    """,
                arguments: [polishRecordID, timestamp, eventID]
            )
        }
    }

    public func fetchEvents(since: String?, until: String?, includeDeleted: Bool) async throws -> [LLMUsageEvent] {
        try await pool.read { db in
            var request = LLMUsageEventRow.all()
            if !includeDeleted {
                request = request.filter(Column("deleted_at") == nil)
            }
            if let since {
                request = request.filter(Column("created_at") >= since)
            }
            if let until {
                request = request.filter(Column("created_at") <= until)
            }
            return try request
                .order(Column("created_at").desc)
                .fetchAll(db)
                .map { $0.toDomain() }
        }
    }

    public func fetchByPolishRecordID(_ polishRecordID: String) async throws -> [LLMUsageEvent] {
        try await pool.read { db in
            try LLMUsageEventRow
                .filter(Column("polish_record_id") == polishRecordID)
                .filter(Column("deleted_at") == nil)
                .order(Column("created_at").asc)
                .fetchAll(db)
                .map { $0.toDomain() }
        }
    }

    public func softDelete(id: String, at timestamp: String) async throws {
        try await pool.write { db in
            try db.execute(
                sql: """
                    UPDATE llm_usage_events
                    SET deleted_at = ?, updated_at = ?
                    WHERE id = ? AND deleted_at IS NULL
                    """,
                arguments: [timestamp, timestamp, id]
            )
        }
    }
}
