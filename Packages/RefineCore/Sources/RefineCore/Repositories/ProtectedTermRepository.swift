import Foundation

public protocol ProtectedTermRepository: Sendable {
    func listActive() async throws -> [ProtectedTerm]
    func listAll() async throws -> [ProtectedTerm]
    func upsertManual(term: String, at timestamp: String) async throws -> ProtectedTerm
    func recordRejection(term: String, at timestamp: String) async throws -> ProtectedTerm
    func setEnabled(id: String, enabled: Bool, at timestamp: String) async throws
    func softDelete(id: String, at timestamp: String) async throws
}
