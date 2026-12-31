import Foundation
import GRDB
import RefineCore

public final class GRDBFamiliarityOverrideRepository: FamiliarityOverrideRepository, Sendable {
    private let pool: DatabasePool

    public init(pool: DatabasePool) {
        self.pool = pool
    }

    public func override(targetKind: String, targetID: String) async throws -> FamiliarityLevel? {
        try await pool.read { db in
            guard let row = try FamiliarityOverrideRow
                .filter(
                    Column("target_kind") == targetKind
                        && Column("target_id") == targetID
                        && Column("deleted_at") == nil
                )
                .order(Column("updated_at").desc)
                .fetchOne(db)
            else {
                return nil
            }
            return FamiliarityLevel(rawValue: row.familiarityLevel)
        }
    }

    public func allOverrides(targetKind: String) async throws -> [String: FamiliarityLevel] {
        try await pool.read { db in
            let rows = try FamiliarityOverrideRow
                .filter(Column("target_kind") == targetKind && Column("deleted_at") == nil)
                .order(Column("updated_at").asc)
                .fetchAll(db)
            var result: [String: FamiliarityLevel] = [:]
            for row in rows {
                if let level = FamiliarityLevel(rawValue: row.familiarityLevel) {
                    result[row.targetID] = level
                }
            }
            return result
        }
    }

    public func setOverride(
        targetKind: String,
        targetID: String,
        level: FamiliarityLevel,
        at timestamp: String
    ) async throws {
        try await pool.write { db in
            if var existing = try FamiliarityOverrideRow
                .filter(
                    Column("target_kind") == targetKind
                        && Column("target_id") == targetID
                        && Column("deleted_at") == nil
                )
                .fetchOne(db) {
                existing.familiarityLevel = level.rawValue
                existing.updatedAt = timestamp
                try existing.update(db)
            } else {
                let row = FamiliarityOverrideRow(
                    id: UUID().uuidString.lowercased(),
                    targetKind: targetKind,
                    targetID: targetID,
                    familiarityLevel: level.rawValue,
                    createdAt: timestamp,
                    updatedAt: timestamp,
                    deletedAt: nil
                )
                try row.insert(db)
            }
        }
    }

    public func clearOverride(targetKind: String, targetID: String, at timestamp: String) async throws {
        try await pool.write { db in
            try db.execute(
                sql: """
                    UPDATE familiarity_overrides
                    SET deleted_at = ?, updated_at = ?
                    WHERE target_kind = ? AND target_id = ? AND deleted_at IS NULL
                    """,
                arguments: [timestamp, timestamp, targetKind, targetID]
            )
        }
    }
}
