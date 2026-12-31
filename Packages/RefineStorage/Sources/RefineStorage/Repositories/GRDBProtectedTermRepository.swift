import Foundation
import GRDB
import RefineCore

public final class GRDBProtectedTermRepository: ProtectedTermRepository, Sendable {
    private let pool: DatabasePool

    public init(pool: DatabasePool) {
        self.pool = pool
    }

    public func listActive() async throws -> [ProtectedTerm] {
        try await pool.read { db in
            try ProtectedTermRow
                .filter(Column("deleted_at") == nil && Column("is_enabled") == true)
                .order(Column("created_at").desc)
                .fetchAll(db)
                .map { $0.toDomain() }
        }
    }

    public func listAll() async throws -> [ProtectedTerm] {
        try await pool.read { db in
            try ProtectedTermRow
                .filter(Column("deleted_at") == nil)
                .order(Column("created_at").desc)
                .fetchAll(db)
                .map { $0.toDomain() }
        }
    }

    public func upsertManual(term: String, at timestamp: String) async throws -> ProtectedTerm {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = trimmed.lowercased()
        return try await pool.write { db in
            if var existing = try ProtectedTermRow
                .filter(Column("normalized_term") == normalized && Column("deleted_at") == nil)
                .fetchOne(db) {
                existing.term = trimmed
                existing.isEnabled = true
                existing.sourceKind = ProtectedTermSourceKind.manual.rawValue
                existing.updatedAt = timestamp
                try existing.update(db)
                return existing.toDomain()
            }
            let model = ProtectedTerm(
                term: trimmed,
                normalizedTerm: normalized,
                sourceKind: .manual,
                isEnabled: true,
                rejectionCount: 0,
                createdAt: timestamp,
                updatedAt: timestamp
            )
            try ProtectedTermRow.fromDomain(model).insert(db)
            return model
        }
    }

    public func recordRejection(term: String, at timestamp: String) async throws -> ProtectedTerm {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = trimmed.lowercased()
        return try await pool.write { db in
            if var existing = try ProtectedTermRow
                .filter(Column("normalized_term") == normalized && Column("deleted_at") == nil)
                .fetchOne(db) {
                existing.rejectionCount += 1
                if existing.rejectionCount >= 2 {
                    existing.isEnabled = true
                }
                existing.updatedAt = timestamp
                try existing.update(db)
                return existing.toDomain()
            }
            // First rejection records counter without immediately forcing protection until >= 2 rejections.
            let model = ProtectedTerm(
                term: trimmed,
                normalizedTerm: normalized,
                sourceKind: .autoRejected,
                isEnabled: false,
                rejectionCount: 1,
                createdAt: timestamp,
                updatedAt: timestamp
            )
            try ProtectedTermRow.fromDomain(model).insert(db)
            return model
        }
    }

    public func setEnabled(id: String, enabled: Bool, at timestamp: String) async throws {
        try await pool.write { db in
            try db.execute(
                sql: """
                    UPDATE protected_terms
                    SET is_enabled = ?, updated_at = ?
                    WHERE id = ? AND deleted_at IS NULL
                    """,
                arguments: [enabled, timestamp, id]
            )
        }
    }

    public func softDelete(id: String, at timestamp: String) async throws {
        try await pool.write { db in
            try db.execute(
                sql: """
                    UPDATE protected_terms
                    SET deleted_at = ?, updated_at = ?
                    WHERE id = ? AND deleted_at IS NULL
                    """,
                arguments: [timestamp, timestamp, id]
            )
        }
    }
}
