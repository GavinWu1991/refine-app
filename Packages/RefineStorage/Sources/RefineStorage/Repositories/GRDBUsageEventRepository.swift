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
            var clauses: [String] = []
            var args: [DatabaseValueConvertible?] = []
            if !includeDeleted {
                clauses.append("deleted_at IS NULL")
            }
            if let since {
                clauses.append("created_at >= ?")
                args.append(since)
            }
            if let until {
                clauses.append("created_at <= ?")
                args.append(until)
            }
            let whereClause = clauses.isEmpty ? "" : " WHERE " + clauses.joined(separator: " AND ")
            let sql = """
                SELECT \(LLMUsageEventRow.domainSelectColumns)
                FROM llm_usage_events\(whereClause)
                ORDER BY created_at DESC
                """
            return try LLMUsageEventRow.fetchDomainEvents(db, sql: sql, arguments: StatementArguments(args))
        }
    }

    public func fetchByPolishRecordID(_ polishRecordID: String) async throws -> [LLMUsageEvent] {
        try await pool.read { db in
            let sql = """
                SELECT \(LLMUsageEventRow.domainSelectColumns)
                FROM llm_usage_events
                WHERE polish_record_id = ? AND deleted_at IS NULL
                ORDER BY created_at ASC
                """
            return try LLMUsageEventRow.fetchDomainEvents(db, sql: sql, arguments: [polishRecordID])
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
