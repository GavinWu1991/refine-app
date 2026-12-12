import Foundation

/// What the panel needs to know about one provider to pick it. Holds no secret.
public struct ProviderState: Sendable, Equatable {
    public var provider: ProviderPresetID
    public var category: ProviderCategory
    public var hasKey: Bool
    public var allowsEmptyKey: Bool
    public var hasModelName: Bool
    public var status: ConnectivityStatus
    /// ISO-8601 UTC timestamp of the last connectivity check, if any.
    public var checkedAt: String?

    public var providerID: ProviderPresetID { provider }

    public var isUsable: Bool {
        (hasKey || allowsEmptyKey) && hasModelName && status == .accepted
    }

    public init(
        provider: ProviderPresetID,
        category: ProviderCategory? = nil,
        hasKey: Bool,
        allowsEmptyKey: Bool = false,
        hasModelName: Bool,
        status: ConnectivityStatus,
        checkedAt: String?
    ) {
        self.provider = provider
        self.category = category ?? ProviderCatalog.preset(for: provider)?.category ?? .custom
        self.hasKey = hasKey
        self.allowsEmptyKey = allowsEmptyKey
        self.hasModelName = hasModelName
        self.status = status
        self.checkedAt = checkedAt
    }
}

/// Reads provider states and the user's preferred provider. Implemented in `RefineMacApp` over the
/// Keychain and UserDefaults; the panel model only sees this protocol.
public protocol ProviderSnapshotProviding: Sendable {
    func providerStates() -> [ProviderState]
    func preferredProvider() -> ProviderPresetID?
}

public enum ProviderSelection {
    /// The provider a new polish session should use, or `nil` when none is usable.
    ///
    /// 1. The preferred provider, if usable (`hasKey || allowsEmptyKey`, non-blank model, `accepted`).
    /// 2. Otherwise the usable provider with the most recent `checkedAt`.
    /// 3. Otherwise `nil`.
    public static func choose(preferred: ProviderPresetID?, states: [ProviderState]) -> ProviderPresetID? {
        if let preferred,
           let state = states.first(where: { $0.provider == preferred }),
           state.isUsable {
            return preferred
        }
        return states
            .filter(\.isUsable)
            .max { ($0.checkedAt ?? "") < ($1.checkedAt ?? "") }?
            .provider
    }

    public static func resolveFast(
        policy: ModelRoutingPolicy,
        states: [ProviderState]
    ) -> ResolvedRouteTarget? {
        guard let providerID = choose(preferred: policy.fastProviderID, states: states) else {
            return nil
        }
        let trimmedOverride = policy.fastModelOverride?.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveOverride: String? = (policy.isHybridEnabled
            && policy.fastProviderID == providerID
            && !(trimmedOverride?.isEmpty ?? true))
            ? trimmedOverride
            : nil
        return ResolvedRouteTarget(providerID: providerID, modelOverride: effectiveOverride)
    }

    public static func isSlowLoopDisabled(policy: ModelRoutingPolicy) -> Bool {
        policy.isHybridEnabled && policy.slowLoopRoute == .disabled
    }

    public static func resolveSyntaxFix(
        policy: ModelRoutingPolicy,
        states: [ProviderState]
    ) -> SyntaxFixResolution {
        switch policy.syntaxFixRoute {
        case .followFast:
            if let target = resolveFast(policy: policy, states: states) {
                return .ready(target)
            }
            return .noProvider
        case .custom(let providerID, let model):
            let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  let state = states.first(where: { $0.provider == providerID }),
                  state.isUsable
            else {
                return .unavailable
            }
            return .ready(ResolvedRouteTarget(providerID: providerID, modelOverride: trimmed))
        }
    }

    public static func resolveTranslation(
        policy: ModelRoutingPolicy,
        fastTarget: ResolvedRouteTarget?,
        states: [ProviderState]
    ) -> TranslationResolution {
        switch policy.translationRoute {
        case .followFast:
            if let fastTarget {
                return .ready(fastTarget)
            }
            return .noProvider
        case .custom(let providerID, let model):
            let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  let state = states.first(where: { $0.provider == providerID }),
                  state.isUsable
            else {
                return .unavailable
            }
            return .ready(ResolvedRouteTarget(providerID: providerID, modelOverride: trimmed))
        }
    }

    public static func resolveSlow(
        policy: ModelRoutingPolicy,
        fastTarget: ResolvedRouteTarget?,
        states: [ProviderState]
    ) -> ResolvedRouteTarget? {
        guard policy.isHybridEnabled else {
            return fastTarget
        }
        switch policy.slowLoopRoute {
        case .followFastLoop:
            return fastTarget
        case .disabled:
            return nil
        case .custom(let providerID, let model):
            guard let state = states.first(where: { $0.provider == providerID }),
                  state.isUsable
            else {
                return nil
            }
            let trimmed = model?.trimmingCharacters(in: .whitespacesAndNewlines)
            return ResolvedRouteTarget(
                providerID: providerID,
                modelOverride: (trimmed?.isEmpty ?? true) ? nil : trimmed
            )
        }
    }

    /// Resolves the non-streaming model route for low-frequency User Voice Profile synthesis.
    /// Prefers an explicit custom slow-loop model when hybrid routing is enabled; otherwise falls
    /// back to `fastTarget` even if per-adoption Slow Loop extraction is disabled.
    public static func resolveVoiceSynthesis(
        policy: ModelRoutingPolicy,
        fastTarget: ResolvedRouteTarget?,
        states: [ProviderState]
    ) -> ResolvedRouteTarget? {
        if policy.isHybridEnabled, case .custom(let providerID, let model) = policy.slowLoopRoute {
            guard let state = states.first(where: { $0.provider == providerID }),
                  state.isUsable
            else {
                return nil
            }
            let trimmed = model?.trimmingCharacters(in: .whitespacesAndNewlines)
            return ResolvedRouteTarget(
                providerID: providerID,
                modelOverride: (trimmed?.isEmpty ?? true) ? nil : trimmed
            )
        }
        return fastTarget
    }
}
