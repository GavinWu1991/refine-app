import Foundation

public struct CustomProviderDefinition: Sendable, Codable, Equatable, Identifiable {
    public var id: String
    public var providerID: ProviderPresetID
    public var displayName: String
    public var wireProtocol: ProviderProtocol
    public var baseURLString: String
    public var defaultModel: String
    public var requiresAPIKey: Bool
    public var structuredOutputMode: StructuredOutputMode
    public var extraHeaders: [String: String]
    public var isEnabled: Bool
    public var sortOrder: Int
    public var createdAt: String
    public var updatedAt: String
    public var deletedAt: String?

    public init(
        id: String,
        providerID: ProviderPresetID,
        displayName: String,
        wireProtocol: ProviderProtocol,
        baseURLString: String,
        defaultModel: String,
        requiresAPIKey: Bool,
        structuredOutputMode: StructuredOutputMode,
        extraHeaders: [String: String] = [:],
        isEnabled: Bool = true,
        sortOrder: Int = 0,
        createdAt: String,
        updatedAt: String,
        deletedAt: String? = nil
    ) {
        self.id = id
        self.providerID = providerID
        self.displayName = displayName
        self.wireProtocol = wireProtocol
        self.baseURLString = baseURLString
        self.defaultModel = defaultModel
        self.requiresAPIKey = requiresAPIKey
        self.structuredOutputMode = structuredOutputMode
        self.extraHeaders = extraHeaders
        self.isEnabled = isEnabled
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
    }

    public static func makeNew(
        displayName: String,
        wireProtocol: ProviderProtocol,
        baseURLString: String,
        defaultModel: String,
        requiresAPIKey: Bool,
        structuredOutputMode: StructuredOutputMode = .auto,
        extraHeaders: [String: String] = [:],
        isEnabled: Bool = true,
        sortOrder: Int = 0,
        now: String = Timestamp.string()
    ) -> CustomProviderDefinition {
        let uuid = UUID().uuidString.lowercased()
        return CustomProviderDefinition(
            id: uuid,
            providerID: ProviderPresetID(rawValue: "custom_\(uuid)"),
            displayName: displayName,
            wireProtocol: wireProtocol,
            baseURLString: baseURLString,
            defaultModel: defaultModel,
            requiresAPIKey: requiresAPIKey,
            structuredOutputMode: structuredOutputMode,
            extraHeaders: extraHeaders,
            isEnabled: isEnabled,
            sortOrder: sortOrder,
            createdAt: now,
            updatedAt: now,
            deletedAt: nil
        )
    }
}

public struct ProviderDescriptor: Sendable, Equatable, Identifiable {
    public let id: ProviderPresetID
    public let displayName: String
    public let category: ProviderCategory
    public let wireProtocol: ProviderProtocol
    public let isCustom: Bool
    public let isEnabled: Bool
    public let sortOrder: Int
    public let requiresAPIKey: Bool
    public let defaultBaseURL: URL
    public let defaultModel: String
    public let structuredOutputMode: StructuredOutputMode

    public init(
        id: ProviderPresetID,
        displayName: String,
        category: ProviderCategory,
        wireProtocol: ProviderProtocol,
        isCustom: Bool,
        isEnabled: Bool,
        sortOrder: Int,
        requiresAPIKey: Bool,
        defaultBaseURL: URL,
        defaultModel: String,
        structuredOutputMode: StructuredOutputMode
    ) {
        self.id = id
        self.displayName = displayName
        self.category = category
        self.wireProtocol = wireProtocol
        self.isCustom = isCustom
        self.isEnabled = isEnabled
        self.sortOrder = sortOrder
        self.requiresAPIKey = requiresAPIKey
        self.defaultBaseURL = defaultBaseURL
        self.defaultModel = defaultModel
        self.structuredOutputMode = structuredOutputMode
    }
}

public struct ProviderRegistrySnapshot: Sendable, Equatable {
    public let allDescriptors: [ProviderDescriptor]

    public init(allDescriptors: [ProviderDescriptor]) {
        self.allDescriptors = allDescriptors.sorted { lhs, rhs in
            if lhs.sortOrder != rhs.sortOrder {
                return lhs.sortOrder < rhs.sortOrder
            }
            return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
        }
    }

    public var enabledDescriptors: [ProviderDescriptor] {
        allDescriptors.filter(\.isEnabled)
    }

    public func descriptor(for id: ProviderPresetID) -> ProviderDescriptor? {
        allDescriptors.first { $0.id == id }
    }
}
