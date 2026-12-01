import Foundation

public protocol PolishStyleRepository: Sendable {
    func fetchActiveCustomStyles() async throws -> [PolishStyle]
    func fetchOrderEntries() async throws -> [StyleOrderEntry]
    func upsertCustomStyle(_ style: PolishStyle, quotaPolicy: StyleQuotaPolicy) async throws -> PolishStyle
    func softDeleteCustomStyle(id: String, at timestamp: String) async throws
    func saveOrder(_ orderedStyleIDs: [String], at timestamp: String) async throws
}
