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
        try await insertAdopted(record, at: timestamp, startExtraction: true)
    }

    public func insertAdopted(
        _ record: PolishRecord,
        at timestamp: String,
        startExtraction: Bool
    ) async throws -> PolishRecord {
        var stored = record
        stored.adoptionState = AdoptionState.adopted
        stored.adoptedAt = timestamp
        stored.extractionState = startExtraction ? ExtractionState.running : ExtractionState.notStarted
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
            return try await pool.read { db in
                try PolishRecordRow.fetchAll(db, sql: """
                    SELECT *
                    FROM polish_records
                    WHERE deleted_at IS NULL AND adoption_state = ?
                    ORDER BY adopted_at DESC
                    LIMIT ?
                    """, arguments: [AdoptionState.adopted, limit])
                    .map { $0.toDomain() }
            }
        }
        let tokens = trimmed
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
        guard !tokens.isEmpty else { return [] }
        let match = tokens
            .map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
            .joined(separator: " AND ")
        do {
            return try await pool.read { db in
                try PolishRecordRow.fetchAll(db, sql: """
                    SELECT p.*
                    FROM polish_records_fts
                    JOIN polish_records AS p ON p.rowid = polish_records_fts.rowid
                    WHERE polish_records_fts MATCH ?
                      AND p.deleted_at IS NULL
                      AND p.adoption_state = ?
                    ORDER BY rank
                    LIMIT ?
                    """, arguments: [match, AdoptionState.adopted, limit])
                    .map { $0.toDomain() }
            }
        } catch let error as DatabaseError where error.resultCode == .SQLITE_ERROR {
            return []
        }
    }

    public func softDelete(id: String, at timestamp: String) async throws {
        _ = try await hideRecord(id: id, at: timestamp)
    }

    public func hideRecord(id: String, at timestamp: String) async throws -> Bool {
        try await pool.write { db in
            try db.execute(
                sql: """
                UPDATE polish_records
                SET deleted_at = ?, updated_at = ?, deletion_cause = ?
                WHERE id = ? AND deleted_at IS NULL
                """,
                arguments: [timestamp, timestamp, DeletionCause.user, id]
            )
            return db.changesCount == 1
        }
    }

    public func restoreRecord(id: String, at timestamp: String) async throws -> Bool {
        try await pool.write { db in
            try db.execute(
                sql: """
                UPDATE polish_records
                SET deleted_at = NULL, deletion_cause = NULL, updated_at = ?
                WHERE id = ? AND deletion_cause = ?
                """,
                arguments: [timestamp, id, DeletionCause.user]
            )
            return db.changesCount == 1
        }
    }

    public func userHiddenRecords() async throws -> [PolishRecord] {
        try await pool.read { db in
            try PolishRecordRow
                .filter(Column("deletion_cause") == DeletionCause.user)
                .order(Column("deleted_at").desc)
                .fetchAll(db)
                .map { $0.toDomain() }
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

    public func completeExtraction(id: String, points: [KnowledgePoint], at timestamp: String) async throws -> Bool {
        try await pool.write { db in
            try db.execute(
                sql: """
                UPDATE polish_records
                SET extraction_state = ?, extraction_error = NULL, updated_at = ?
                WHERE id = ? AND deleted_at IS NULL AND extraction_state = ?
                """,
                arguments: [ExtractionState.succeeded, timestamp, id, ExtractionState.running]
            )
            guard db.changesCount == 1 else {
                return false
            }
            try db.execute(
                sql: """
                UPDATE knowledge_points
                SET deleted_at = ?, updated_at = ?, deletion_cause = ?
                WHERE polish_record_id = ? AND deleted_at IS NULL
                """,
                arguments: [timestamp, timestamp, DeletionCause.replaced, id]
            )
            for point in points {
                var clean = point
                clean.deletedAt = nil
                clean.deletionCause = nil
                try KnowledgePointRow.fromDomain(clean).insert(db)
            }
            return true
        }
    }

    public func failExtraction(id: String, error: ExtractionFailure, at timestamp: String) async throws -> Bool {
        try await pool.write { db in
            try db.execute(
                sql: """
                UPDATE polish_records
                SET extraction_state = ?, extraction_error = ?, updated_at = ?
                WHERE id = ? AND deleted_at IS NULL AND extraction_state = ?
                """,
                arguments: [ExtractionState.failed, error.rawValue, timestamp, id, ExtractionState.running]
            )
            return db.changesCount == 1
        }
    }

    public func claimRetry(id: String, at timestamp: String) async throws -> Bool {
        try await pool.write { db in
            try db.execute(
                sql: """
                UPDATE polish_records
                SET extraction_state = ?, extraction_error = NULL, updated_at = ?
                WHERE id = ? AND deleted_at IS NULL AND extraction_state = ?
                """,
                arguments: [ExtractionState.running, timestamp, id, ExtractionState.failed]
            )
            return db.changesCount == 1
        }
    }

    public func failStaleExtractions(olderThan timestamp: String, at now: String) async throws {
        try await pool.write { db in
            try db.execute(
                sql: """
                UPDATE polish_records
                SET extraction_state = ?, extraction_error = ?, updated_at = ?
                WHERE extraction_state = ? AND deleted_at IS NULL AND updated_at < ?
                """,
                arguments: [
                    ExtractionState.failed,
                    ExtractionFailure.interrupted.rawValue,
                    now,
                    ExtractionState.running,
                    timestamp,
                ]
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

    public func archivePoints() async throws -> [KnowledgePoint] {
        try await pool.read { db in
            try KnowledgePointRow.fetchAll(db, sql: """
                SELECT kp.*
                FROM knowledge_points AS kp
                JOIN polish_records AS pr ON kp.polish_record_id = pr.id
                WHERE kp.deleted_at IS NULL
                  AND pr.deleted_at IS NULL
                  AND pr.adoption_state = ?
                  AND pr.extraction_state = ?
                """, arguments: [AdoptionState.adopted, ExtractionState.succeeded])
                .map { $0.toDomain() }
        }
    }

    public func hidePoint(id: String, at timestamp: String) async throws -> Bool {
        try await pool.write { db in
            try db.execute(
                sql: """
                UPDATE knowledge_points
                SET deleted_at = ?, updated_at = ?, deletion_cause = ?
                WHERE id = ? AND deleted_at IS NULL
                """,
                arguments: [timestamp, timestamp, DeletionCause.user, id]
            )
            return db.changesCount == 1
        }
    }

    public func restorePoint(id: String, at timestamp: String) async throws -> Bool {
        try await pool.write { db in
            try db.execute(
                sql: """
                UPDATE knowledge_points
                SET deleted_at = NULL, deletion_cause = NULL, updated_at = ?
                WHERE id = ? AND deletion_cause = ?
                """,
                arguments: [timestamp, id, DeletionCause.user]
            )
            return db.changesCount == 1
        }
    }

    public func userHiddenPoints() async throws -> [KnowledgePoint] {
        try await pool.read { db in
            try KnowledgePointRow
                .filter(Column("deletion_cause") == DeletionCause.user)
                .order(Column("deleted_at").desc)
                .fetchAll(db)
                .map { $0.toDomain() }
        }
    }
}
