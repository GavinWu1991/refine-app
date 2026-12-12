import Foundation
import GRDB
import RefineCore

public final class GRDBTranslationRecordRepository: TranslationRecordRepository, Sendable {
    private let pool: DatabasePool

    public init(pool: DatabasePool) {
        self.pool = pool
    }

    public func insert(_ record: TranslationRecord) async throws {
        let row = TranslationRecordRow.fromDomain(record)
        try await pool.write { db in
            try row.insert(db)
        }
    }

    public func recent(limit: Int) async throws -> [TranslationRecord] {
        try await pool.read { db in
            try TranslationRecordRow
                .filter(Column("deleted_at") == nil)
                .order(Column("created_at").desc)
                .limit(limit)
                .fetchAll(db)
                .map { $0.toDomain() }
        }
    }

    public func search(_ query: String, limit: Int) async throws -> [TranslationRecord] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return try await recent(limit: limit)
        }
        let tokens = trimmed
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
        guard !tokens.isEmpty else { return [] }
        let match = tokens
            .map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
            .joined(separator: " AND ")
        do {
            let ftsResults = try await pool.read { db in
                try TranslationRecordRow.fetchAll(db, sql: """
                    SELECT t.*
                    FROM translation_records_fts
                    JOIN translation_records AS t ON t.rowid = translation_records_fts.rowid
                    WHERE translation_records_fts MATCH ?
                      AND t.deleted_at IS NULL
                    ORDER BY t.created_at DESC
                    LIMIT ?
                    """, arguments: [match, limit])
                    .map { $0.toDomain() }
            }
            if !ftsResults.isEmpty {
                return ftsResults
            }
        } catch {
            // Fall through to LIKE fallback on malformed FTS syntax.
        }
        let pattern = "%" + trimmed + "%"
        return try await pool.read { db in
            try TranslationRecordRow.fetchAll(db, sql: """
                SELECT *
                FROM translation_records
                WHERE deleted_at IS NULL
                  AND (query_text LIKE ? OR translated_text LIKE ?)
                ORDER BY created_at DESC
                LIMIT ?
                """, arguments: [pattern, pattern, limit])
                .map { $0.toDomain() }
        }
    }

    public func softDelete(id: String, at timestamp: String) async throws {
        try await pool.write { db in
            try db.execute(
                sql: "UPDATE translation_records SET deleted_at = ?, updated_at = ? WHERE id = ? AND deleted_at IS NULL",
                arguments: [timestamp, timestamp, id]
            )
        }
    }

    public func restore(id: String, at timestamp: String) async throws {
        try await pool.write { db in
            try db.execute(
                sql: "UPDATE translation_records SET deleted_at = NULL, updated_at = ? WHERE id = ?",
                arguments: [timestamp, id]
            )
        }
    }

    public func hidden(limit: Int) async throws -> [TranslationRecord] {
        try await pool.read { db in
            try TranslationRecordRow
                .filter(Column("deleted_at") != nil)
                .order(Column("deleted_at").desc)
                .limit(limit)
                .fetchAll(db)
                .map { $0.toDomain() }
        }
    }

    public func lookupCount(forNormalizedQuery normalizedQuery: String) async throws -> Int {
        let key = normalizedQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return 0 }
        return try await pool.read { db in
            try Int.fetchOne(db, sql: """
                SELECT COUNT(*)
                FROM translation_records
                WHERE deleted_at IS NULL
                  AND normalized_query = ?
                  AND (input_mode = ? OR length(query_text) <= ?)
                """, arguments: [key, TranslationInputKind.wordOrPhrase.rawValue, QueryNormalizer.blindSpotMaxCharacterLength]) ?? 0
        }
    }

    public func lookupCounts(forNormalizedQueries queries: [String]) async throws -> [String: Int] {
        let cleaned = Array(Set(queries.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }))
        guard !cleaned.isEmpty else { return [:] }
        return try await pool.read { db in
            let placeholders = Array(repeating: "?", count: cleaned.count).joined(separator: ",")
            var rawArgs: [DatabaseValueConvertible] = [
                TranslationInputKind.wordOrPhrase.rawValue,
                QueryNormalizer.blindSpotMaxCharacterLength,
            ]
            rawArgs.append(contentsOf: cleaned)
            let rows = try Row.fetchAll(db, sql: """
                SELECT normalized_query, COUNT(*) AS cnt
                FROM translation_records
                WHERE deleted_at IS NULL
                  AND (input_mode = ? OR length(query_text) <= ?)
                  AND normalized_query IN (\(placeholders))
                GROUP BY normalized_query
                """, arguments: StatementArguments(rawArgs))
            var result: [String: Int] = [:]
            for row in rows {
                let key: String = row["normalized_query"]
                let count: Int = row["cnt"]
                result[key] = count
            }
            return result
        }
    }

    public func highFrequencySignals(minCount: Int, limit: Int) async throws -> [HighFrequencyLookupSignal] {
        let threshold = max(1, minCount)
        return try await pool.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT normalized_query, COUNT(*) AS cnt, MAX(created_at) AS last_seen_at
                FROM translation_records
                WHERE deleted_at IS NULL
                  AND normalized_query != ''
                  AND (input_mode = ? OR length(query_text) <= ?)
                GROUP BY normalized_query
                HAVING COUNT(*) >= ?
                ORDER BY cnt DESC, last_seen_at DESC
                LIMIT ?
                """, arguments: [
                    TranslationInputKind.wordOrPhrase.rawValue,
                    QueryNormalizer.blindSpotMaxCharacterLength,
                    threshold,
                    limit,
                ])

            var signals: [HighFrequencyLookupSignal] = []
            for row in rows {
                let normalized: String = row["normalized_query"]
                let count: Int = row["cnt"]
                let lastSeenAt: String = row["last_seen_at"]
                let samples = try String.fetchAll(db, sql: """
                    SELECT DISTINCT query_text
                    FROM translation_records
                    WHERE deleted_at IS NULL AND normalized_query = ?
                    ORDER BY created_at DESC
                    LIMIT 3
                    """, arguments: [normalized])
                signals.append(HighFrequencyLookupSignal(
                    normalizedQuery: normalized,
                    lookupCount: count,
                    lastSeenAt: lastSeenAt,
                    sampleContexts: samples
                ))
            }
            return signals
        }
    }
}
