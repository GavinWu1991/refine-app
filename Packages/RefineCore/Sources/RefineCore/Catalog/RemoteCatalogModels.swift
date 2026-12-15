import Foundation

public struct RemoteModelEntry: Codable, Sendable, Equatable {
    public let id: String
    public let contextWindow: Int?
    public let supportsStreaming: Bool
    public let structuredOutputTier: String?
    public let deprecated: Bool
    public let replacementModelID: String?

    public init(
        id: String,
        contextWindow: Int? = nil,
        supportsStreaming: Bool = true,
        structuredOutputTier: String? = nil,
        deprecated: Bool = false,
        replacementModelID: String? = nil
    ) {
        self.id = id
        self.contextWindow = contextWindow
        self.supportsStreaming = supportsStreaming
        self.structuredOutputTier = structuredOutputTier
        self.deprecated = deprecated
        self.replacementModelID = replacementModelID
    }
}

public struct RemoteProviderModels: Codable, Sendable, Equatable {
    public let providerID: String
    public let recommendedFastModel: String?
    public let recommendedSlowModel: String?
    public let models: [RemoteModelEntry]

    public init(
        providerID: String,
        recommendedFastModel: String?,
        recommendedSlowModel: String?,
        models: [RemoteModelEntry]
    ) {
        self.providerID = providerID
        self.recommendedFastModel = recommendedFastModel
        self.recommendedSlowModel = recommendedSlowModel
        self.models = models
    }
}

public struct RemoteModelCatalog: Codable, Sendable, Equatable {
    public let schemaVersion: Int
    public let catalogVersion: String
    public let generatedAt: String
    public let providers: [RemoteProviderModels]

    public init(
        schemaVersion: Int = 1,
        catalogVersion: String,
        generatedAt: String,
        providers: [RemoteProviderModels]
    ) {
        self.schemaVersion = schemaVersion
        self.catalogVersion = catalogVersion
        self.generatedAt = generatedAt
        self.providers = providers
    }
}

public enum RecommendationDiffKind: Sendable, Equatable {
    case newFastRecommendation(modelID: String)
    case deprecatedCurrentModel(replacement: String?)
}

public struct ModelRecommendationDiff: Sendable, Equatable {
    public let providerID: ProviderPresetID
    public let currentModel: String
    public let kind: RecommendationDiffKind
    public let catalogVersion: String

    public var dismissKey: String {
        "\(providerID.rawValue)::\(catalogVersion)"
    }

    public init(
        providerID: ProviderPresetID,
        currentModel: String,
        kind: RecommendationDiffKind,
        catalogVersion: String
    ) {
        self.providerID = providerID
        self.currentModel = currentModel
        self.kind = kind
        self.catalogVersion = catalogVersion
    }
}

public struct RemoteModelPriceEntry: Codable, Sendable, Equatable {
    public let providerID: String?
    public let modelPattern: String
    public let currency: PricingCurrency
    public let inputPer1M: Double
    public let outputPer1M: Double
    public let cachedInputPer1M: Double?
    public let reasoningPer1M: Double?

    public init(
        providerID: String? = nil,
        modelPattern: String,
        currency: PricingCurrency,
        inputPer1M: Double,
        outputPer1M: Double,
        cachedInputPer1M: Double? = nil,
        reasoningPer1M: Double? = nil
    ) {
        self.providerID = providerID
        self.modelPattern = modelPattern
        self.currency = currency
        self.inputPer1M = inputPer1M
        self.outputPer1M = outputPer1M
        self.cachedInputPer1M = cachedInputPer1M
        self.reasoningPer1M = reasoningPer1M
    }
}

public struct RemotePricingCatalog: Codable, Sendable, Equatable {
    public let schemaVersion: Int
    public let catalogVersion: String
    public let generatedAt: String
    public let entries: [RemoteModelPriceEntry]

    public init(
        schemaVersion: Int = 1,
        catalogVersion: String,
        generatedAt: String,
        entries: [RemoteModelPriceEntry]
    ) {
        self.schemaVersion = schemaVersion
        self.catalogVersion = catalogVersion
        self.generatedAt = generatedAt
        self.entries = entries
    }
}

public enum ModelRecommendationComparator {
    public static func compare(
        providerID: ProviderPresetID,
        currentModel: String,
        catalog: RemoteModelCatalog,
        dismissedKeys: Set<String> = []
    ) -> ModelRecommendationDiff? {
        let trimmedCurrent = currentModel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedCurrent.isEmpty,
              let providerBlock = catalog.providers.first(where: { $0.providerID == providerID.rawValue })
        else {
            return nil
        }

        let candidateKey = "\(providerID.rawValue)::\(catalog.catalogVersion)"
        guard !dismissedKeys.contains(candidateKey) else {
            return nil
        }

        // 1. Deprecation warning takes precedence over general recommendation.
        if let entry = providerBlock.models.first(where: {
            $0.id.caseInsensitiveCompare(trimmedCurrent) == .orderedSame
        }), entry.deprecated {
            let replacement = entry.replacementModelID ?? providerBlock.recommendedFastModel
            return ModelRecommendationDiff(
                providerID: providerID,
                currentModel: trimmedCurrent,
                kind: .deprecatedCurrentModel(replacement: replacement),
                catalogVersion: catalog.catalogVersion
            )
        }

        // 2. Newer Fast Loop recommended model differs from current model.
        if let recommended = providerBlock.recommendedFastModel?.trimmingCharacters(in: .whitespacesAndNewlines),
           !recommended.isEmpty,
           recommended.caseInsensitiveCompare(trimmedCurrent) != .orderedSame
        {
            return ModelRecommendationDiff(
                providerID: providerID,
                currentModel: trimmedCurrent,
                kind: .newFastRecommendation(modelID: recommended),
                catalogVersion: catalog.catalogVersion
            )
        }

        return nil
    }
}
