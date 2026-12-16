import Foundation
import GRDB
import RefineCore

public enum CustomProviderStorageError: Error, Sendable, Equatable {
    case emptyDisplayName
    case invalidBaseURL(String)
}

public final class GRDBCustomProviderRepository: CustomProviderRepository, Sendable {
    private let pool: DatabasePool

    public init(pool: DatabasePool) {
        self.pool = pool
    }

    public func fetchAllActive() throws -> [CustomProviderDefinition] {
        try pool.read { db in
            let rows = try CustomProviderRow
                .filter(Column("deleted_at") == nil)
                .order(Column("sort_order").asc, Column("created_at").asc)
                .fetchAll(db)
            return rows.map { $0.toDomain() }
        }
    }

    public func fetch(providerID: ProviderPresetID) throws -> CustomProviderDefinition? {
        try pool.read { db in
            let row = try CustomProviderRow
                .filter(Column("provider_id") == providerID.rawValue && Column("deleted_at") == nil)
                .order(Column("updated_at").desc)
                .fetchOne(db)
            return row?.toDomain()
        }
    }

    public func upsert(_ definition: CustomProviderDefinition) throws {
        let trimmedName = definition.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw CustomProviderStorageError.emptyDisplayName
        }
        guard EndpointPolicy.validateURL(definition.baseURLString) != nil else {
            throw CustomProviderStorageError.invalidBaseURL(definition.baseURLString)
        }
        let validatedHeaders = try ExtraHeaderValidator.validate(definition.extraHeaders)

        var normalized = definition
        normalized.displayName = trimmedName
        normalized.baseURLString = definition.baseURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        normalized.defaultModel = definition.defaultModel.trimmingCharacters(in: .whitespacesAndNewlines)
        normalized.extraHeaders = validatedHeaders

        try pool.write { db in
            let existingCK = try String.fetchOne(
                db,
                sql: "SELECT ck_system_fields FROM custom_providers WHERE id = ?",
                arguments: [normalized.id]
            )
            let row = try CustomProviderRow(from: normalized, ckSystemFields: existingCK)
            try row.save(db)
        }
    }

    public func softDelete(id: String, deletedAt: String) throws {
        try pool.write { db in
            try db.execute(
                sql: """
                UPDATE custom_providers
                SET deleted_at = ?, updated_at = ?
                WHERE id = ? AND deleted_at IS NULL
                """,
                arguments: [deletedAt, deletedAt, id]
            )
        }
    }
}
