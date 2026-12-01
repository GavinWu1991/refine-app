import Foundation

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

    public init(
        isHybridEnabled: Bool = false,
        fastProviderID: ProviderPresetID? = nil,
        fastModelOverride: String? = nil,
        slowLoopRoute: SlowLoopRoute = .followFastLoop
    ) {
        self.isHybridEnabled = isHybridEnabled
        self.fastProviderID = fastProviderID
        self.fastModelOverride = fastModelOverride
        self.slowLoopRoute = slowLoopRoute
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
