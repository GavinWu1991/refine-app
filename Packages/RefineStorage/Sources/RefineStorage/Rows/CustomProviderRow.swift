import Foundation
import GRDB
import RefineCore

struct CustomProviderRow: Codable, FetchableRecord, PersistableRecord, TableRecord {
    static let databaseTableName = "custom_providers"

    var id: String
    var providerID: String
    var displayName: String
    var wireProtocol: String
    var baseURL: String
    var defaultModel: String
    var requiresAPIKey: Int
    var structuredOutputMode: String
    var extraHeadersJSON: String
    var isEnabled: Int
    var sortOrder: Int
    var createdAt: String
    var updatedAt: String
    var deletedAt: String?
    var ckSystemFields: String?

    enum CodingKeys: String, CodingKey {
        case id
        case providerID = "provider_id"
        case displayName = "display_name"
        case wireProtocol = "wire_protocol"
        case baseURL = "base_url"
        case defaultModel = "default_model"
        case requiresAPIKey = "requires_api_key"
        case structuredOutputMode = "structured_output_mode"
        case extraHeadersJSON = "extra_headers_json"
        case isEnabled = "is_enabled"
        case sortOrder = "sort_order"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
        case ckSystemFields = "ck_system_fields"
    }

    init(from domain: CustomProviderDefinition, ckSystemFields: String? = nil) throws {
        self.id = domain.id
        self.providerID = domain.providerID.rawValue
        self.displayName = domain.displayName
        self.wireProtocol = domain.wireProtocol.rawValue
        self.baseURL = domain.baseURLString
        self.defaultModel = domain.defaultModel
        self.requiresAPIKey = domain.requiresAPIKey ? 1 : 0
        self.structuredOutputMode = domain.structuredOutputMode.rawValue
        let headersData = try JSONEncoder().encode(domain.extraHeaders)
        self.extraHeadersJSON = String(data: headersData, encoding: .utf8) ?? "{}"
        self.isEnabled = domain.isEnabled ? 1 : 0
        self.sortOrder = domain.sortOrder
        self.createdAt = domain.createdAt
        self.updatedAt = domain.updatedAt
        self.deletedAt = domain.deletedAt
        self.ckSystemFields = ckSystemFields
    }

    func toDomain() -> CustomProviderDefinition {
        let decodedHeaders: [String: String] = {
            guard let data = extraHeadersJSON.data(using: .utf8),
                  let dict = try? JSONDecoder().decode([String: String].self, from: data)
            else {
                return [:]
            }
            return dict
        }()

        return CustomProviderDefinition(
            id: id,
            providerID: ProviderPresetID(rawValue: providerID),
            displayName: displayName,
            wireProtocol: ProviderProtocol(rawValue: wireProtocol) ?? .openaiCompatible,
            baseURLString: baseURL,
            defaultModel: defaultModel,
            requiresAPIKey: requiresAPIKey != 0,
            structuredOutputMode: StructuredOutputMode(rawValue: structuredOutputMode) ?? .auto,
            extraHeaders: decodedHeaders,
            isEnabled: isEnabled != 0,
            sortOrder: sortOrder,
            createdAt: createdAt,
            updatedAt: updatedAt,
            deletedAt: deletedAt
        )
    }
}
