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

    public func fetchAggregatedBuckets(
        since: String?,
        until: String?
    ) async throws -> [UsageAggregateBucket] {
        try await pool.read { db in
            var clauses: [String] = ["deleted_at IS NULL"]
            var args: [DatabaseValueConvertible?] = []
            if let since {
                clauses.append("created_at >= ?")
                args.append(since)
            }
            if let until {
                clauses.append("created_at <= ?")
                args.append(until)
            }
            let sql = """
                SELECT
                    provider,
                    model,
                    loop_type,
                    style_id,
                    billing_mode,
                    CASE WHEN polish_record_id IS NOT NULL AND polish_record_id != '' THEN 1 ELSE 0 END AS has_polish_record,
                    COUNT(*) AS event_count,
                    SUM(prompt_tokens) AS sum_prompt_tokens,
                    SUM(completion_tokens) AS sum_completion_tokens,
                    SUM(MIN(MAX(COALESCE(cached_tokens, 0), 0), MAX(prompt_tokens, 0))) AS sum_clamped_cached_tokens,
                    SUM(MAX(COALESCE(reasoning_tokens, 0), 0)) AS sum_reasoning_tokens,
                    SUM(MIN(MAX(COALESCE(reasoning_tokens, 0), 0), MAX(completion_tokens, 0))) AS sum_clamped_reasoning_tokens,
                    SUM(total_tokens) AS sum_total_tokens,
                    COALESCE(SUM(CASE WHEN ttft_ms IS NOT NULL THEN MAX(ttft_ms, 0) ELSE 0 END), 0) AS sum_ttft_ms,
                    COUNT(ttft_ms) AS count_ttft_ms,
                    SUM(MAX(duration_ms, 0)) AS sum_duration_ms
                FROM llm_usage_events
                WHERE \(clauses.joined(separator: " AND "))
                GROUP BY provider, model, loop_type, style_id, billing_mode, has_polish_record
                """
            let rows = try Row.fetchAll(db, sql: sql, arguments: StatementArguments(args))
            return rows.map { row in
                let provider: String = row["provider"] ?? ""
                let model: String = row["model"] ?? ""
                let loopRaw: String = row["loop_type"] ?? UsageLoopType.fast.rawValue
                let loopType = UsageLoopType(rawValue: loopRaw) ?? .fast
                let styleID: String? = row["style_id"]
                let billingRaw: String = row["billing_mode"] ?? BillingMode.byok.rawValue
                let billingMode = BillingMode(rawValue: billingRaw) ?? .byok
                let hasRecordInt: Int = row["has_polish_record"] ?? 0
                return UsageAggregateBucket(
                    provider: provider,
                    model: model,
                    loopType: loopType,
                    styleID: styleID,
                    billingMode: billingMode,
                    hasPolishRecord: hasRecordInt != 0,
                    eventCount: row["event_count"] ?? 0,
                    sumPromptTokens: row["sum_prompt_tokens"] ?? 0,
                    sumCompletionTokens: row["sum_completion_tokens"] ?? 0,
                    sumClampedCachedTokens: row["sum_clamped_cached_tokens"] ?? 0,
                    sumReasoningTokens: row["sum_reasoning_tokens"] ?? 0,
                    sumClampedReasoningTokens: row["sum_clamped_reasoning_tokens"] ?? 0,
                    sumTotalTokens: row["sum_total_tokens"] ?? 0,
                    sumTTFTMs: row["sum_ttft_ms"] ?? 0,
                    countTTFTMs: row["count_ttft_ms"] ?? 0,
                    sumDurationMs: row["sum_duration_ms"] ?? 0
                )
            }
        }
    }

    public func fetchEventsPage(
        since: String?,
        until: String?,
        after cursor: UsageEventPageCursor?,
        limit: Int
    ) async throws -> UsageEventPage {
        let safeLimit = max(1, limit)
        return try await pool.read { db in
            var clauses: [String] = ["deleted_at IS NULL"]
            var args: [DatabaseValueConvertible?] = []
            if let since {
                clauses.append("created_at >= ?")
                args.append(since)
            }
            if let until {
                clauses.append("created_at <= ?")
                args.append(until)
            }
            if let cursor {
                clauses.append("(created_at < ? OR (created_at = ? AND id < ?))")
                args.append(cursor.createdAt)
                args.append(cursor.createdAt)
                args.append(cursor.id)
            }
            args.append(safeLimit + 1)
            let sql = """
                SELECT \(LLMUsageEventRow.domainSelectColumns)
                FROM llm_usage_events
                WHERE \(clauses.joined(separator: " AND "))
                ORDER BY created_at DESC, id DESC
                LIMIT ?
                """
            let fetched = try LLMUsageEventRow.fetchDomainEvents(db, sql: sql, arguments: StatementArguments(args))
            let hasMore = fetched.count > safeLimit
            let items = hasMore ? Array(fetched.dropLast()) : fetched
            let nextCursor = hasMore ? items.last.map {
                UsageEventPageCursor(createdAt: $0.createdAt, id: $0.id)
            } : nil
            return UsageEventPage(items: items, nextCursor: nextCursor, hasMore: hasMore)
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
