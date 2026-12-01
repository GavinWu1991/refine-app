import Foundation

/// What the panel needs to know about one provider to pick it. Holds no secret.
public struct ProviderState: Sendable, Equatable {
    public var provider: ModelProvider
    public var hasKey: Bool
    public var hasModelName: Bool
    public var status: ConnectivityStatus
    /// ISO-8601 UTC timestamp of the last connectivity check, if any.
    public var checkedAt: String?

    public init(
        provider: ModelProvider,
        hasKey: Bool,
        hasModelName: Bool,
        status: ConnectivityStatus,
        checkedAt: String?
    ) {
        self.provider = provider
        self.hasKey = hasKey
        self.hasModelName = hasModelName
        self.status = status
        self.checkedAt = checkedAt
    }
}

/// Reads provider states and the user's preferred provider. Implemented in `RefineMacApp` over the
/// Keychain and UserDefaults; the panel model only sees this protocol.
public protocol ProviderSnapshotProviding: Sendable {
    func providerStates() -> [ProviderState]
    func preferredProvider() -> ModelProvider?
}

public enum ProviderSelection {
    /// The provider a new polish session should use, or `nil` when none is usable.
    ///
    /// 1. The preferred provider, if it has a key, a non-blank model name, and its last check was `accepted`.
    /// 2. Otherwise the usable provider with the most recent `checkedAt`.
    /// 3. Otherwise `nil`.
    public static func choose(preferred: ModelProvider?, states: [ProviderState]) -> ModelProvider? {
        func isUsable(_ state: ProviderState) -> Bool {
            state.hasKey && state.hasModelName && state.status == .accepted
        }
        if let preferred, let state = states.first(where: { $0.provider == preferred }), isUsable(state) {
            return preferred
        }
        return states
            .filter(isUsable)
            .max { ($0.checkedAt ?? "") < ($1.checkedAt ?? "") }?
            .provider
    }
}
