import Foundation

public enum SyntaxFixRoute: Sendable, Equatable {
    /// Use the same provider and model as a normal polish.
    case followFast
    /// Use this pair only. An unusable provider fails the request instead of falling back.
    case custom(providerID: ProviderPresetID, model: String)
}

public enum SyntaxFixResolution: Sendable, Equatable {
    case ready(ResolvedRouteTarget)
    case unavailable
    case noProvider
}

public enum TranslationRoute: Sendable, Equatable {
    /// Use the same provider and model as the primary fast/recommended loop.
    case followFast
    /// Dedicated override for instant selection translation.
    case custom(providerID: ProviderPresetID, model: String)
}

public enum TranslationResolution: Sendable, Equatable {
    case ready(ResolvedRouteTarget)
    case unavailable
    case noProvider
}

public enum SlowLoopRoute: Sendable, Equatable {
    case followFastLoop
    case custom(providerID: ProviderPresetID, model: String?)
    case disabled
}

public struct ModelRoutingPolicy: Sendable, Equatable {
    public var isHybridEnabled: Bool
    public var fastProviderID: ProviderPresetID?
    public var fastModelOverride: String?
    public var slowLoopRoute: SlowLoopRoute
    public var syntaxFixRoute: SyntaxFixRoute
    public var translationRoute: TranslationRoute

    public init(
        isHybridEnabled: Bool = false,
        fastProviderID: ProviderPresetID? = nil,
        fastModelOverride: String? = nil,
        slowLoopRoute: SlowLoopRoute = .followFastLoop,
        syntaxFixRoute: SyntaxFixRoute = .followFast,
        translationRoute: TranslationRoute = .followFast
    ) {
        self.isHybridEnabled = isHybridEnabled
        self.fastProviderID = fastProviderID
        self.fastModelOverride = fastModelOverride
        self.slowLoopRoute = slowLoopRoute
        self.syntaxFixRoute = syntaxFixRoute
        self.translationRoute = translationRoute
    }
}

public struct ResolvedRouteTarget: Sendable, Equatable {
    public var providerID: ProviderPresetID
    public var modelOverride: String?

    public init(providerID: ProviderPresetID, modelOverride: String? = nil) {
        self.providerID = providerID
        self.modelOverride = modelOverride
    }
}
