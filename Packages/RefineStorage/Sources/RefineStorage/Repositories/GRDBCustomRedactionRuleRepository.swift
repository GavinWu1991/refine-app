import Foundation
import GRDB
import RefineCore

public final class GRDBCustomRedactionRuleRepository: CustomRedactionRuleRepository, Sendable {
    private let pool: DatabasePool

    public init(pool: DatabasePool) {
        self.pool = pool
    }

    public func listActive() async throws -> [CustomRedactionRule] {
        try await pool.read { db in
            let rows = try CustomRedactionRuleRow.fetchAll(
                db,
                sql: """
                    SELECT id, pattern, match_mode, case_insensitive, whole_word,
                           semantic_tag, redact_in_history, is_enabled, note,
                           created_at, updated_at, deleted_at
                    FROM custom_redaction_rules
                    WHERE deleted_at IS NULL
                    ORDER BY created_at DESC
                    """
            )
            return rows.map { $0.toDomain() }
        }
    }

    public func upsert(_ rule: CustomRedactionRule) async throws {
        let row = CustomRedactionRuleRow(rule: rule)
        try await pool.write { db in
            try row.save(db)
        }
    }

    public func insertBatch(_ rules: [CustomRedactionRule]) async throws {
        guard !rules.isEmpty else { return }
        let rows = rules.map(CustomRedactionRuleRow.init(rule:))
        try await pool.write { db in
            for row in rows {
                try row.save(db)
            }
        }
    }

    public func softDelete(id: String, at timestamp: String) async throws {
        let normalizedID = id.lowercased()
        try await pool.write { db in
            try db.execute(
                sql: """
                    UPDATE custom_redaction_rules
                    SET deleted_at = ?, updated_at = ?
                    WHERE id = ? AND deleted_at IS NULL
                    """,
                arguments: [timestamp, timestamp, normalizedID]
            )
        }
    }

    public func restoreDeleted(id: String, at timestamp: String) async throws {
        let normalizedID = id.lowercased()
        try await pool.write { db in
            try db.execute(
                sql: """
                    UPDATE custom_redaction_rules
                    SET deleted_at = NULL, updated_at = ?
                    WHERE id = ?
                    """,
                arguments: [timestamp, normalizedID]
            )
        }
    }
}
