import Foundation
import GRDB
import RefineCore

public final class GRDBSavedExpressionRepository: SavedExpressionRepository, Sendable {
    private let pool: DatabasePool

    public init(pool: DatabasePool) {
        self.pool = pool
    }

    @discardableResult
    public func saveOrUpdate(_ expression: SavedExpression) async throws -> SavedExpression {
        try await pool.write { db in
            if let existingRow = try SavedExpressionRow.fetchOne(
                db,
                sql: """
                    SELECT *
                    FROM saved_expressions
                    WHERE normalized_text = ?
                      AND expression_kind = ?
                      AND deleted_at IS NULL
                    LIMIT 1
                    """,
                arguments: [expression.normalizedText, expression.kind.rawValue]
            ) {
                var merged = existingRow.toDomain()
                merged.updatedAt = expression.updatedAt
                merged.lookupCountSnapshot = max(merged.lookupCountSnapshot, expression.lookupCountSnapshot)
                if let ctx = expression.sourceContext?.trimmingCharacters(in: .whitespacesAndNewlines), !ctx.isEmpty {
                    merged.sourceContext = ctx
                }
                if let bundle = expression.sourceAppBundleID?.trimmingCharacters(in: .whitespacesAndNewlines), !bundle.isEmpty {
                    merged.sourceAppBundleID = bundle
                }
                if let appName = expression.sourceAppName?.trimmingCharacters(in: .whitespacesAndNewlines), !appName.isEmpty {
                    merged.sourceAppName = appName
                }
                let incomingMeaning = expression.meaningOrTranslation.trimmingCharacters(in: .whitespacesAndNewlines)
                if !incomingMeaning.isEmpty && incomingMeaning.count >= merged.meaningOrTranslation.count {
                    merged.meaningOrTranslation = incomingMeaning
                }
                if !expression.examples.isEmpty {
                    let combined = Array(NSOrderedSet(array: merged.examples + expression.examples).compactMap { $0 as? String })
                    merged.examples = combined
                }
                let updatedRow = SavedExpressionRow.fromDomain(merged)
                try updatedRow.update(db)
                return merged
            } else {
                let row = SavedExpressionRow.fromDomain(expression)
                try row.insert(db)
                return expression
            }
        }
    }

    public func list(kindFilter: SavedExpressionKind?, limit: Int) async throws -> [SavedExpression] {
        try await pool.read { db in
            var query = SavedExpressionRow.filter(Column("deleted_at") == nil)
            if let kindFilter {
                query = query.filter(Column("expression_kind") == kindFilter.rawValue)
            }
            return try query
                .order(Column("updated_at").desc)
                .limit(limit)
                .fetchAll(db)
                .map { $0.toDomain() }
        }
    }

    public func search(
        _ query: String,
        kindFilter: SavedExpressionKind?,
        limit: Int
    ) async throws -> [SavedExpression] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return try await list(kindFilter: kindFilter, limit: limit)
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
                if let kindFilter {
                    return try SavedExpressionRow.fetchAll(db, sql: """
                        SELECT s.*
                        FROM saved_expressions_fts
                        JOIN saved_expressions AS s ON s.rowid = saved_expressions_fts.rowid
                        WHERE saved_expressions_fts MATCH ?
                          AND s.deleted_at IS NULL
                          AND s.expression_kind = ?
                        ORDER BY s.updated_at DESC
                        LIMIT ?
                        """, arguments: [match, kindFilter.rawValue, limit])
                        .map { $0.toDomain() }
                } else {
                    return try SavedExpressionRow.fetchAll(db, sql: """
                        SELECT s.*
                        FROM saved_expressions_fts
                        JOIN saved_expressions AS s ON s.rowid = saved_expressions_fts.rowid
                        WHERE saved_expressions_fts MATCH ?
                          AND s.deleted_at IS NULL
                        ORDER BY s.updated_at DESC
                        LIMIT ?
                        """, arguments: [match, limit])
                        .map { $0.toDomain() }
                }
            }
            if !ftsResults.isEmpty {
                return ftsResults
            }
        } catch {
            // Fall through to LIKE fallback on malformed FTS syntax.
        }
        let pattern = "%" + trimmed + "%"
        return try await pool.read { db in
            if let kindFilter {
                return try SavedExpressionRow.fetchAll(db, sql: """
                    SELECT *
                    FROM saved_expressions
                    WHERE deleted_at IS NULL
                      AND expression_kind = ?
                      AND (expression_text LIKE ? OR meaning_or_translation LIKE ? OR usage_note LIKE ? OR source_context LIKE ?)
                    ORDER BY updated_at DESC
                    LIMIT ?
                    """, arguments: [kindFilter.rawValue, pattern, pattern, pattern, pattern, limit])
                    .map { $0.toDomain() }
            } else {
                return try SavedExpressionRow.fetchAll(db, sql: """
                    SELECT *
                    FROM saved_expressions
                    WHERE deleted_at IS NULL
                      AND (expression_text LIKE ? OR meaning_or_translation LIKE ? OR usage_note LIKE ? OR source_context LIKE ?)
                    ORDER BY updated_at DESC
                    LIMIT ?
                    """, arguments: [pattern, pattern, pattern, pattern, limit])
                    .map { $0.toDomain() }
            }
        }
    }

    public func isSaved(normalizedText: String, kind: SavedExpressionKind) async throws -> Bool {
        let key = normalizedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return false }
        return try await pool.read { db in
            let count = try Int.fetchOne(db, sql: """
                SELECT COUNT(*)
                FROM saved_expressions
                WHERE normalized_text = ?
                  AND expression_kind = ?
                  AND deleted_at IS NULL
                """, arguments: [key, kind.rawValue]) ?? 0
            return count > 0
        }
    }

    public func softDelete(id: String, at timestamp: String) async throws {
        try await pool.write { db in
            try db.execute(
                sql: "UPDATE saved_expressions SET deleted_at = ?, updated_at = ? WHERE id = ? AND deleted_at IS NULL",
                arguments: [timestamp, timestamp, id]
            )
        }
    }

    public func restore(id: String, at timestamp: String) async throws {
        try await pool.write { db in
            try db.execute(
                sql: "UPDATE saved_expressions SET deleted_at = NULL, updated_at = ? WHERE id = ?",
                arguments: [timestamp, id]
            )
        }
    }

    public func hidden(limit: Int) async throws -> [SavedExpression] {
        try await pool.read { db in
            try SavedExpressionRow
                .filter(Column("deleted_at") != nil)
                .order(Column("deleted_at").desc)
                .limit(limit)
                .fetchAll(db)
                .map { $0.toDomain() }
        }
    }
}
