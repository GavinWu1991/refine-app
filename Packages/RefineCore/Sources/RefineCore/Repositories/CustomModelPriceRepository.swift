import Foundation

public protocol CustomModelPriceRepository: Sendable {
    func fetchActive() async throws -> [CustomModelPrice]
    func upsert(_ price: CustomModelPrice) async throws
    func softDelete(id: String, at timestamp: String) async throws
}
