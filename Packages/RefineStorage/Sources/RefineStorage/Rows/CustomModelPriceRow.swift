import Foundation
import GRDB
import RefineCore

struct CustomModelPriceRow: Codable, FetchableRecord, PersistableRecord, TableRecord {
    static let databaseTableName = "custom_model_prices"

    var id: String
    var providerID: String
    var modelPattern: String
    var currency: String
    var inputPer1M: Double
    var outputPer1M: Double
    var cachedInputPer1M: Double?
    var reasoningPer1M: Double?
    var createdAt: String
    var updatedAt: String
    var deletedAt: String?
    var ckSystemFields: String?

    enum CodingKeys: String, CodingKey {
        case id
        case providerID = "provider_id"
        case modelPattern = "model_pattern"
        case currency
        case inputPer1M = "input_per_1m"
        case outputPer1M = "output_per_1m"
        case cachedInputPer1M = "cached_input_per_1m"
        case reasoningPer1M = "reasoning_per_1m"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
        case ckSystemFields = "ck_system_fields"
    }

    init(from domain: CustomModelPrice, ckSystemFields: String? = nil) {
        self.id = domain.id
        self.providerID = domain.providerID
        self.modelPattern = domain.modelPattern
        self.currency = domain.currency.rawValue
        self.inputPer1M = domain.inputPer1M
        self.outputPer1M = domain.outputPer1M
        self.cachedInputPer1M = domain.cachedInputPer1M
        self.reasoningPer1M = domain.reasoningPer1M
        self.createdAt = domain.createdAt
        self.updatedAt = domain.updatedAt
        self.deletedAt = domain.deletedAt
        self.ckSystemFields = ckSystemFields
    }

    func toDomain() -> CustomModelPrice {
        CustomModelPrice(
            id: id,
            providerID: providerID,
            modelPattern: modelPattern,
            currency: PricingCurrency(rawValue: currency) ?? .usd,
            inputPer1M: inputPer1M,
            outputPer1M: outputPer1M,
            cachedInputPer1M: cachedInputPer1M,
            reasoningPer1M: reasoningPer1M,
            createdAt: createdAt,
            updatedAt: updatedAt,
            deletedAt: deletedAt
        )
    }
}
