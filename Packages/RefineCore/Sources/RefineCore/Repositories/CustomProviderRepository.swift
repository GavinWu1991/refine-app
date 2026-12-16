import Foundation

public protocol CustomProviderRepository: Sendable {
    func fetchAllActive() throws -> [CustomProviderDefinition]
    func fetch(providerID: ProviderPresetID) throws -> CustomProviderDefinition?
    func upsert(_ definition: CustomProviderDefinition) throws
    func softDelete(id: String, deletedAt: String) throws
}
