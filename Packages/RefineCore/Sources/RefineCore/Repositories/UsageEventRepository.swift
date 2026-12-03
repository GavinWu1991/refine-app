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
}
