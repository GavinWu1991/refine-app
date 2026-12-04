import Foundation

public enum TaskModelChoice: Sendable, Equatable {
    /// Polish keeps the model already saved for that provider. Clears a polish override.
    case useSavedModel
    /// The caller already resolved a recommendation. Core does not invent a model name.
    case followRecommendation
    case followPolish
    case custom(providerID: ProviderPresetID, model: String)
    case disabled
}

public struct TaskRouteProjection: Sendable, Equatable {
    public var polish: TaskModelChoice
    public var extraction: TaskModelChoice
    public var syntaxFix: TaskModelChoice

    public init(policy: ModelRoutingPolicy) {
        let fastOverride = policy.fastModelOverride?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !fastOverride.isEmpty, let providerID = policy.fastProviderID {
            polish = .custom(providerID: providerID, model: fastOverride)
        } else {
            polish = .useSavedModel
        }

        if !policy.isHybridEnabled {
            extraction = .followPolish
        } else {
            switch policy.slowLoopRoute {
            case .followFastLoop:
                extraction = .followPolish
            case .disabled:
                extraction = .disabled
            case .custom(let providerID, let model):
                extraction = .custom(
                    providerID: providerID,
                    model: model?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                )
            }
        }

        switch policy.syntaxFixRoute {
        case .followFast:
            syntaxFix = .followPolish
        case .custom(let providerID, let model):
            syntaxFix = .custom(providerID: providerID, model: model)
        }
    }

    public func policy(basedOn existing: ModelRoutingPolicy) -> ModelRoutingPolicy {
        var next = existing
        let polishOverride = Self.polishOverride(from: polish, onto: &next)

        switch extraction {
        case .followPolish, .followRecommendation, .useSavedModel:
            next.slowLoopRoute = .followFastLoop
        case .disabled:
            next.slowLoopRoute = .disabled
        case .custom(let providerID, let model):
            let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
            next.slowLoopRoute = .custom(providerID: providerID, model: trimmed.isEmpty ? nil : trimmed)
        }

        switch syntaxFix {
        case .followPolish, .followRecommendation, .useSavedModel, .disabled:
            next.syntaxFixRoute = .followFast
        case .custom(let providerID, let model):
            let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                next.syntaxFixRoute = .followFast
            } else {
                next.syntaxFixRoute = .custom(providerID: providerID, model: trimmed)
            }
        }

        let extractionFollowsPolish: Bool
        switch extraction {
        case .followPolish, .followRecommendation, .useSavedModel:
            extractionFollowsPolish = true
        case .disabled, .custom:
            extractionFollowsPolish = false
        }
        if extractionFollowsPolish && polishOverride == nil {
            next.isHybridEnabled = false
            next.slowLoopRoute = .followFastLoop
        } else {
            next.isHybridEnabled = true
        }
        next.fastModelOverride = polishOverride
        return next
    }

    private static func polishOverride(
        from choice: TaskModelChoice,
        onto policy: inout ModelRoutingPolicy
    ) -> String? {
        switch choice {
        case .useSavedModel, .followRecommendation, .followPolish, .disabled:
            return nil
        case .custom(let providerID, let model):
            policy.fastProviderID = providerID
            let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
    }
}
