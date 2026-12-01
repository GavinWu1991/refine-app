import Foundation

public protocol CustomRedactionRuleRepository: Sendable {
    func listActive() async throws -> [CustomRedactionRule]
    func upsert(_ rule: CustomRedactionRule) async throws
    func insertBatch(_ rules: [CustomRedactionRule]) async throws
    func softDelete(id: String, at timestamp: String) async throws
    func restoreDeleted(id: String, at timestamp: String) async throws
}
