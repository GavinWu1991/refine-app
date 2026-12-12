import Foundation

public protocol TranslationRecordRepository: Sendable {
    func insert(_ record: TranslationRecord) async throws
    func recent(limit: Int) async throws -> [TranslationRecord]
    func search(_ query: String, limit: Int) async throws -> [TranslationRecord]
    func softDelete(id: String, at timestamp: String) async throws
    func restore(id: String, at timestamp: String) async throws
    func hidden(limit: Int) async throws -> [TranslationRecord]
    func lookupCount(forNormalizedQuery normalizedQuery: String) async throws -> Int
    func lookupCounts(forNormalizedQueries queries: [String]) async throws -> [String: Int]
    func highFrequencySignals(minCount: Int, limit: Int) async throws -> [HighFrequencyLookupSignal]
}
