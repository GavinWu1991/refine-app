import Foundation
import GRDB
import RefineCore

public final class GRDBPolishStyleRepository: PolishStyleRepository, Sendable {
    private let pool: DatabasePool

    public init(pool: DatabasePool) {
        self.pool = pool
    }

    public func fetchActiveCustomStyles() async throws -> [PolishStyle] {
        try await pool.read { db in
            try PolishStyleRow
                .filter(Column("deleted_at") == nil)
                .order(Column("created_at").asc, Column("id").asc)
                .fetchAll(db)
                .map { $0.toDomain() }
        }
    }

    public func fetchOrderEntries() async throws -> [StyleOrderEntry] {
        try await pool.read { db in
            try PolishStyleOrderRow
                .filter(Column("deleted_at") == nil)
                .order(Column("sort_rank").asc, Column("id").asc)
                .fetchAll(db)
                .map { $0.toDomain() }
        }
    }

    public func upsertCustomStyle(_ style: PolishStyle, quotaPolicy: StyleQuotaPolicy) async throws -> PolishStyle {
        var normalized = try StyleValidator.validateCustom(style)
        normalized.deletedAt = nil
        let candidate = normalized

        return try await pool.write { db in
            var stored = candidate
            let existing = try PolishStyleRow.fetchOne(db, key: stored.id)
            let isCreatingNew = existing == nil || existing?.deletedAt != nil

            if isCreatingNew {
                let activeCount = try PolishStyleRow
                    .filter(Column("deleted_at") == nil)
                    .fetchCount(db)
                guard quotaPolicy.canCreateCustomStyle(activeCustomCount: activeCount) else {
                    throw StyleValidationError.quotaExceeded(
                        current: activeCount,
                        limit: quotaPolicy.maxCustomStyles
                    )
                }
            } else if let existing {
                stored.createdAt = existing.createdAt
            }

            let row = PolishStyleRow.fromDomain(stored)
            try row.save(db)

            if isCreatingNew {
                let existingOrder = try PolishStyleOrderRow.fetchOne(db, key: stored.id)
                if existingOrder == nil || existingOrder?.deletedAt != nil {
                    let maxRank = try Double.fetchOne(
                        db,
                        sql: "SELECT MAX(sort_rank) FROM polish_style_order WHERE deleted_at IS NULL"
                    ) ?? 0
                    let nextRank = max(Double(PolishStyle.builtIns.count) * 1000.0, maxRank) + 1000.0
                    let orderRow = PolishStyleOrderRow(
                        id: stored.id,
                        sortRank: nextRank,
                        updatedAt: stored.updatedAt,
                        deletedAt: nil
                    )
                    try orderRow.save(db)
                }
            }

            return stored
        }
    }

    public func softDeleteCustomStyle(id: String, at timestamp: String) async throws {
        let normalizedID = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if PolishStyleID.isBuiltin(normalizedID) {
            throw StyleValidationError.cannotDeleteBuiltin
        }

        try await pool.write { db in
            try db.execute(
                sql: """
                UPDATE polish_styles
                SET deleted_at = ?, updated_at = ?
                WHERE id = ? AND deleted_at IS NULL
                """,
                arguments: [timestamp, timestamp, normalizedID]
            )
            try db.execute(
                sql: """
                UPDATE polish_style_order
                SET deleted_at = ?, updated_at = ?
                WHERE id = ? AND deleted_at IS NULL
                """,
                arguments: [timestamp, timestamp, normalizedID]
            )
        }
    }

    public func saveOrder(_ orderedStyleIDs: [String], at timestamp: String) async throws {
        var seen = Set<String>()
        var deduplicated: [String] = []
        for id in orderedStyleIDs {
            if seen.insert(id).inserted {
                deduplicated.append(id)
            }
        }

        let finalOrder = deduplicated
        try await pool.write { db in
            for (index, styleID) in finalOrder.enumerated() {
                let row = PolishStyleOrderRow(
                    id: styleID,
                    sortRank: Double((index + 1) * 1000),
                    updatedAt: timestamp,
                    deletedAt: nil
                )
                try row.save(db)
            }
        }
    }
}
