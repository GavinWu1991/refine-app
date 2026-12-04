import Foundation

public protocol PolishRecordRepository: Sendable {
    func insert(_ record: PolishRecord) async throws
    /// Inserts one already-adopted polish record in a single write.
    /// The stored row is `adopted`, with extraction `running` (or `not_started` when `startExtraction == false`),
    /// and `adoptedAt` set to `timestamp`.
    func insertAdopted(_ record: PolishRecord, at timestamp: String) async throws -> PolishRecord
    func insertAdopted(_ record: PolishRecord, at timestamp: String, startExtraction: Bool) async throws -> PolishRecord
    func record(id: String) async throws -> PolishRecord?
    func recent(limit: Int) async throws -> [PolishRecord]
    func search(_ query: String, limit: Int) async throws -> [PolishRecord]
    func search(
        filter: HistorySearchFilter,
        now: Date,
        calendar: Calendar,
        limit: Int
    ) async throws -> [PolishRecord]
    func availableFilterFacets() async throws -> HistoryFilterFacets
    func softDelete(id: String, at timestamp: String) async throws
    func hideRecord(id: String, at timestamp: String) async throws -> Bool
    func restoreRecord(id: String, at timestamp: String) async throws -> Bool
    func userHiddenRecords() async throws -> [PolishRecord]
    func markAdopted(id: String, at timestamp: String) async throws -> Bool
    func markExtraction(id: String, state: String, at timestamp: String) async throws
    func completeExtraction(id: String, points: [KnowledgePoint], at timestamp: String) async throws -> Bool
    func replaceExtractedPoints(id: String, points: [KnowledgePoint], at timestamp: String) async throws -> Bool
    func failExtraction(id: String, error: ExtractionFailure, at timestamp: String) async throws -> Bool
    func claimRetry(id: String, at timestamp: String) async throws -> Bool
    func failStaleExtractions(olderThan timestamp: String, at now: String) async throws
}

public protocol KnowledgePointRepository: Sendable {
    func insert(_ points: [KnowledgePoint]) async throws
    func points(recordID: String) async throws -> [KnowledgePoint]
    func archivePoints() async throws -> [KnowledgePoint]
    func hidePoint(id: String, at timestamp: String) async throws -> Bool
    func restorePoint(id: String, at timestamp: String) async throws -> Bool
    func userHiddenPoints() async throws -> [KnowledgePoint]
}

public extension PolishRecordRepository {
    func insertAdopted(
        _ record: PolishRecord,
        at timestamp: String,
        startExtraction: Bool
    ) async throws -> PolishRecord {
        if startExtraction {
            return try await insertAdopted(record, at: timestamp)
        }
        var stored = record
        stored.adoptionState = AdoptionState.adopted
        stored.adoptedAt = timestamp
        stored.extractionState = ExtractionState.notStarted
        stored.createdAt = timestamp
        stored.updatedAt = timestamp
        stored.deletedAt = nil
        try await insert(stored)
        return stored
    }

    func search(
        filter: HistorySearchFilter,
        now: Date = Date(),
        calendar: Calendar = .current,
        limit: Int
    ) async throws -> [PolishRecord] {
        try await search(filter.query, limit: limit)
    }

    func availableFilterFacets() async throws -> HistoryFilterFacets {
        .empty
    }

    func replaceExtractedPoints(
        id: String,
        points: [KnowledgePoint],
        at timestamp: String
    ) async throws -> Bool {
        try await completeExtraction(id: id, points: points, at: timestamp)
    }
}
