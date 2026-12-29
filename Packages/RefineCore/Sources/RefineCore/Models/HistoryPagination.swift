import Foundation

/// Stable descending cursor for `polish_records` timeline pagination.
public struct PolishRecordPageCursor: Sendable, Equatable, Hashable, Codable {
    public let sortTimestamp: String
    public let id: String

    public init(sortTimestamp: String, id: String) {
        self.sortTimestamp = sortTimestamp
        self.id = id
    }
}

/// One cursor-paginated slice of `polish_records`.
public struct PolishRecordPage: Sendable, Equatable {
    public let items: [PolishRecord]
    public let nextCursor: PolishRecordPageCursor?
    public let hasMore: Bool

    public init(
        items: [PolishRecord],
        nextCursor: PolishRecordPageCursor?,
        hasMore: Bool
    ) {
        self.items = items
        self.nextCursor = nextCursor
        self.hasMore = hasMore
    }

    public static let empty = PolishRecordPage(items: [], nextCursor: nil, hasMore: false)
}

/// Stable descending cursor for `llm_usage_events` batched export pagination.
public struct UsageEventPageCursor: Sendable, Equatable, Hashable, Codable {
    public let createdAt: String
    public let id: String

    public init(createdAt: String, id: String) {
        self.createdAt = createdAt
        self.id = id
    }
}

/// One cursor-paginated batch of `llm_usage_events`.
public struct UsageEventPage: Sendable, Equatable {
    public let items: [LLMUsageEvent]
    public let nextCursor: UsageEventPageCursor?
    public let hasMore: Bool

    public init(
        items: [LLMUsageEvent],
        nextCursor: UsageEventPageCursor?,
        hasMore: Bool
    ) {
        self.items = items
        self.nextCursor = nextCursor
        self.hasMore = hasMore
    }

    public static let empty = UsageEventPage(items: [], nextCursor: nil, hasMore: false)
}
