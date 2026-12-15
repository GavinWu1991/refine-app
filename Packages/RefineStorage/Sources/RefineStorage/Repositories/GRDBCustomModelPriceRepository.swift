import Foundation
import GRDB
import RefineCore

public final class GRDBCustomModelPriceRepository: CustomModelPriceRepository, Sendable {
    private let pool: DatabasePool

    public init(pool: DatabasePool) {
        self.pool = pool
    }

    public func fetchActive() async throws -> [CustomModelPrice] {
        try await pool.read { db in
            let rows = try CustomModelPriceRow
                .filter(Column("deleted_at") == nil)
                .order(Column("updated_at").desc)
                .fetchAll(db)
            return rows.map { $0.toDomain() }
        }
    }

    public func upsert(_ price: CustomModelPrice) async throws {
        try await pool.write { db in
            let existingCK = try String.fetchOne(
                db,
                sql: "SELECT ck_system_fields FROM custom_model_prices WHERE id = ?",
                arguments: [price.id]
            )
            let row = CustomModelPriceRow(from: price, ckSystemFields: existingCK)
            try row.save(db)
        }
    }

    public func softDelete(id: String, at timestamp: String) async throws {
        try await pool.write { db in
            try db.execute(
                sql: """
                UPDATE custom_model_prices
                SET deleted_at = ?, updated_at = ?
                WHERE id = ? AND deleted_at IS NULL
                """,
                arguments: [timestamp, timestamp, id]
            )
        }
    }
}
