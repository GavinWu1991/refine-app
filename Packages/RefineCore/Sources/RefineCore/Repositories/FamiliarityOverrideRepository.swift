import Foundation

public protocol FamiliarityOverrideRepository: Sendable {
    func override(targetKind: String, targetID: String) async throws -> FamiliarityLevel?
    func allOverrides(targetKind: String) async throws -> [String: FamiliarityLevel]
    func setOverride(targetKind: String, targetID: String, level: FamiliarityLevel, at timestamp: String) async throws
    func clearOverride(targetKind: String, targetID: String, at timestamp: String) async throws
}
