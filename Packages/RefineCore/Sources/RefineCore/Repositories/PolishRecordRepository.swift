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

public struct KnowledgePointAssignmentUpdate: Sendable, Equatable {
    public var pointID: String
    public var canonicalKey: String
    public var assignmentSource: String

    public init(pointID: String, canonicalKey: String, assignmentSource: String) {
        self.pointID = pointID
        self.canonicalKey = canonicalKey
        self.assignmentSource = assignmentSource
    }
}

public struct KnowledgePointConceptAssignment: Sendable, Equatable {
    public var pointID: String
    public var conceptID: String
    public var canonicalKey: String
    public var source: String

    public init(pointID: String, conceptID: String, canonicalKey: String, source: String) {
        self.pointID = pointID
        self.conceptID = conceptID
        self.canonicalKey = canonicalKey
        self.source = source
    }
}

public protocol KnowledgeConceptRepository: Sendable {
    func allActiveConcepts() async throws -> [KnowledgeConcept]
    func recallCandidateConcepts(forQueryText text: String, limit: Int) async throws -> [KnowledgeConcept]
    func upsertConcept(_ concept: KnowledgeConcept) async throws
    func applyConsolidationBatch(
        conceptsToUpsert: [KnowledgeConcept],
        assignments: [KnowledgePointConceptAssignment],
        at timestamp: String
    ) async throws
    func mergeConcepts(
        sourceConceptID: String,
        into targetConceptID: String,
        at timestamp: String
    ) async throws -> Bool
    func detachPointToNewConcept(
        pointID: String,
        newConcept: KnowledgeConcept,
        at timestamp: String
    ) async throws -> Bool
    func updateConceptMetadata(
        conceptID: String,
        title: String,
        titleZh: String?,
        ruleSummary: String?,
        ruleSummaryZh: String?,
        isPinned: Bool,
        at timestamp: String
    ) async throws -> Bool
}

public protocol KnowledgePointRepository: Sendable {
    func insert(_ points: [KnowledgePoint]) async throws
    func points(recordID: String) async throws -> [KnowledgePoint]
    func archivePoints() async throws -> [KnowledgePoint]
    func hidePoint(id: String, at timestamp: String) async throws -> Bool
    func restorePoint(id: String, at timestamp: String) async throws -> Bool
    func userHiddenPoints() async throws -> [KnowledgePoint]
    func updatePointCanonicalFields(updates: [KnowledgePointAssignmentUpdate], at timestamp: String) async throws
    func ungroupedOrSingletonPoints(includeAll: Bool) async throws -> [KnowledgePoint]
    func fetchKnowledgeArchiveEntries() async throws -> [KnowledgeArchiveEntry]
}

public extension KnowledgePointRepository {
    func updatePointCanonicalFields(updates: [KnowledgePointAssignmentUpdate], at timestamp: String) async throws {}
    func ungroupedOrSingletonPoints(includeAll: Bool) async throws -> [KnowledgePoint] {
        let all = try await archivePoints().filter { $0.assignmentSource != "user_manual" }
        if includeAll {
            return all
        }
        return all.filter { $0.conceptID == nil }
    }

    func fetchKnowledgeArchiveEntries() async throws -> [KnowledgeArchiveEntry] {
        []
    }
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

    func searchPage(
        filter: HistorySearchFilter,
        now: Date = Date(),
        calendar: Calendar = .current,
        after cursor: PolishRecordPageCursor? = nil,
        limit: Int
    ) async throws -> PolishRecordPage {
        let safeLimit = max(1, limit)
        let fetched = try await search(filter: filter, now: now, calendar: calendar, limit: 1000)
        let filtered: [PolishRecord]
        if let cursor {
            filtered = fetched.filter { record in
                let ts = record.adoptedAt ?? record.createdAt
                if ts != cursor.sortTimestamp { return ts < cursor.sortTimestamp }
                return record.id < cursor.id
            }
        } else {
            filtered = fetched
        }
        let slice = Array(filtered.prefix(safeLimit + 1))
        let hasMore = slice.count > safeLimit
        let items = hasMore ? Array(slice.dropLast()) : slice
        let nextCursor = hasMore ? items.last.map {
            PolishRecordPageCursor(sortTimestamp: $0.adoptedAt ?? $0.createdAt, id: $0.id)
        } : nil
        return PolishRecordPage(items: items, nextCursor: nextCursor, hasMore: hasMore)
    }
}
