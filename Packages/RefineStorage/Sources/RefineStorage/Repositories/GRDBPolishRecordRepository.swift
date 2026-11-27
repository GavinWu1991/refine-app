import Foundation
import GRDB
import RefineCore

public final class GRDBPolishRecordRepository: PolishRecordRepository, Sendable {
    private let pool: DatabasePool

    public init(pool: DatabasePool) {
        self.pool = pool
    }

    public func insert(_ record: PolishRecord) async throws {
        let row = PolishRecordRow.fromDomain(record)
        try await pool.write { db in
            try row.insert(db)
        }
    }

    public func insertAdopted(_ record: PolishRecord, at timestamp: String) async throws -> PolishRecord {
        var stored = record
        stored.adoptionState = AdoptionState.adopted
        stored.adoptedAt = timestamp
        stored.extractionState = ExtractionState.running
        stored.createdAt = timestamp
        stored.updatedAt = timestamp
        stored.deletedAt = nil
        let row = PolishRecordRow.fromDomain(stored)
        try await pool.write { db in
            try row.insert(db)
        }
        return stored
    }

    public func record(id: String) async throws -> PolishRecord? {
        try await pool.read { db in
            guard let row = try PolishRecordRow.fetchOne(db, key: id), row.deletedAt == nil else {
                return nil
            }
            return row.toDomain()
        }
    }

    public func recent(limit: Int) async throws -> [PolishRecord] {
        try await pool.read { db in
            try PolishRecordRow
                .filter(Column("deleted_at") == nil)
                .order(Column("created_at").desc)
                .limit(limit)
                .fetchAll(db)
                .map { $0.toDomain() }
        }
    }

    public func search(_ query: String, limit: Int) async throws -> [PolishRecord] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return try await recent(limit: limit)
        }
        let match = "\"" + trimmed.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        return try await pool.read { db in
            try PolishRecordRow.fetchAll(db, sql: """
                SELECT p.*
                FROM polish_records_fts
                JOIN polish_records AS p ON p.rowid = polish_records_fts.rowid
                WHERE polish_records_fts MATCH ? AND p.deleted_at IS NULL
                ORDER BY rank
                LIMIT ?
                """, arguments: [match, limit])
                .map { $0.toDomain() }
        }
    }

    public func softDelete(id: String, at timestamp: String) async throws {
        try await pool.write { db in
            guard var row = try PolishRecordRow.fetchOne(db, key: id), row.deletedAt == nil else { return }
            row.deletedAt = timestamp
            row.updatedAt = timestamp
            try row.update(db)
        }
    }

    public func markAdopted(id: String, at timestamp: String) async throws -> Bool {
        try await pool.write { db in
            guard var row = try PolishRecordRow.fetchOne(db, key: id), row.deletedAt == nil else {
                return false
            }
            let started = row.extractionState == ExtractionState.notStarted
            row.adoptionState = AdoptionState.adopted
            row.adoptedAt = timestamp
            row.updatedAt = timestamp
            if started {
                row.extractionState = ExtractionState.running
            }
            try row.update(db)
            return started
        }
    }

    public func markExtraction(id: String, state: String, at timestamp: String) async throws {
        try await pool.write { db in
            guard var row = try PolishRecordRow.fetchOne(db, key: id), row.deletedAt == nil else { return }
            row.extractionState = state
            row.updatedAt = timestamp
            try row.update(db)
        }
    }

    public func failStaleExtractions(olderThan timestamp: String, at now: String) async throws {
        try await pool.write { db in
            try db.execute(
                sql: """
                UPDATE polish_records
                SET extraction_state = ?, updated_at = ?
                WHERE extraction_state = ? AND deleted_at IS NULL AND updated_at < ?
                """,
                arguments: [ExtractionState.failed, now, ExtractionState.running, timestamp]
            )
        }
    }
}

public final class GRDBKnowledgePointRepository: KnowledgePointRepository, Sendable {
    private let pool: DatabasePool

    public init(pool: DatabasePool) {
        self.pool = pool
    }

    public func insert(_ points: [KnowledgePoint]) async throws {
        let rows = points.map(KnowledgePointRow.fromDomain)
        try await pool.write { db in
            for row in rows {
                try row.insert(db)
            }
        }
    }

    public func points(recordID: String) async throws -> [KnowledgePoint] {
        try await pool.read { db in
            try KnowledgePointRow
                .filter(Column("polish_record_id") == recordID && Column("deleted_at") == nil)
                .order(Column("created_at").asc)
                .fetchAll(db)
                .map { $0.toDomain() }
        }
    }
}
