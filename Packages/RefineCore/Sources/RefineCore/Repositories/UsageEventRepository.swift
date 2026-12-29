import Foundation

public protocol UsageEventRepository: Sendable {
    func insert(_ event: LLMUsageEvent) async throws
    func attachPolishRecord(eventID: String, polishRecordID: String, at timestamp: String) async throws
    func fetchEvents(since: String?, until: String?, includeDeleted: Bool) async throws -> [LLMUsageEvent]
    func fetchByPolishRecordID(_ polishRecordID: String) async throws -> [LLMUsageEvent]
    func softDelete(id: String, at timestamp: String) async throws
}

public extension UsageEventRepository {
    func fetchEvents(since: String? = nil, until: String? = nil) async throws -> [LLMUsageEvent] {
        try await fetchEvents(since: since, until: until, includeDeleted: false)
    }

    /// SQL-level aggregation pushdown entry; default fallback bucketizes `fetchEvents` for test mocks.
    func fetchAggregatedBuckets(
        since: String? = nil,
        until: String? = nil
    ) async throws -> [UsageAggregateBucket] {
        let events = try await fetchEvents(since: since, until: until, includeDeleted: false)
        return UsageAggregateBucket.bucketize(events)
    }

    /// Cursor-paginated event fetch for batched streaming exports.
    func fetchEventsPage(
        since: String? = nil,
        until: String? = nil,
        after cursor: UsageEventPageCursor? = nil,
        limit: Int = 500
    ) async throws -> UsageEventPage {
        let safeLimit = max(1, limit)
        let events = try await fetchEvents(since: since, until: until, includeDeleted: false)
            .sorted { lhs, rhs in
                if lhs.createdAt != rhs.createdAt { return lhs.createdAt > rhs.createdAt }
                return lhs.id > rhs.id
            }
        let afterCursor: [LLMUsageEvent]
        if let cursor {
            afterCursor = events.filter { event in
                if event.createdAt != cursor.createdAt { return event.createdAt < cursor.createdAt }
                return event.id < cursor.id
            }
        } else {
            afterCursor = events
        }
        let slice = Array(afterCursor.prefix(safeLimit + 1))
        let hasMore = slice.count > safeLimit
        let items = hasMore ? Array(slice.dropLast()) : slice
        let nextCursor = hasMore ? items.last.map {
            UsageEventPageCursor(createdAt: $0.createdAt, id: $0.id)
        } : nil
        return UsageEventPage(items: items, nextCursor: nextCursor, hasMore: hasMore)
    }
}
