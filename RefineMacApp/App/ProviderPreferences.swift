import Foundation
import RefineCore

struct UserDefaultsProviderPreferences: Sendable {
    func baseURL(for provider: ModelProvider) -> String {
        UserDefaults.standard.string(forKey: key("baseURL", provider))
            ?? provider.defaultBaseURL.absoluteString
    }

    func model(for provider: ModelProvider) -> String {
        UserDefaults.standard.string(forKey: key("model", provider)) ?? provider.defaultModel
    }

    func save(baseURL: String, model: String, provider: ModelProvider) {
        UserDefaults.standard.set(baseURL, forKey: key("baseURL", provider))
        UserDefaults.standard.set(model, forKey: key("model", provider))
    }

    func connectivityStatus(for provider: ModelProvider) -> ConnectivityStatus {
        let raw = UserDefaults.standard.string(forKey: key("connectivity", provider))
        return raw.flatMap(ConnectivityStatus.init(rawValue:)) ?? .notChecked
    }

    func saveConnectivity(_ status: ConnectivityStatus, at timestamp: String, provider: ModelProvider) {
        UserDefaults.standard.set(status.rawValue, forKey: key("connectivity", provider))
        UserDefaults.standard.set(timestamp, forKey: key("connectivityAt", provider))
    }

    func connectivityCheckedAt(for provider: ModelProvider) -> String? {
        UserDefaults.standard.string(forKey: key("connectivityAt", provider))
    }

    /// The provider the user picked as default in settings. Not a secret; never written to the Keychain.
    func preferredProvider() -> ModelProvider? {
        UserDefaults.standard.string(forKey: "refine.preferredProvider").flatMap(ModelProvider.init(rawValue:))
    }

    func savePreferredProvider(_ provider: ModelProvider?) {
        if let provider {
            UserDefaults.standard.set(provider.rawValue, forKey: "refine.preferredProvider")
        } else {
            UserDefaults.standard.removeObject(forKey: "refine.preferredProvider")
        }
    }

    func clearConnectivity(for provider: ModelProvider) {
        UserDefaults.standard.removeObject(forKey: key("connectivity", provider))
        UserDefaults.standard.removeObject(forKey: key("connectivityAt", provider))
    }

    private func key(_ name: String, _ provider: ModelProvider) -> String {
        "refine.\(name).\(provider.rawValue)"
    }
}

struct LiveCredentials: ModelCredentialProviding {
    var keys: any APIKeyStore
    var preferences: UserDefaultsProviderPreferences

    func credentials(for provider: ModelProvider) throws -> LLMCredentials? {
        guard let apiKey = try keys.load(provider: provider)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !apiKey.isEmpty
        else { return nil }
        let base = preferences.baseURL(for: provider)
        let model = preferences.model(for: provider).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let baseURL = URL(string: base), !model.isEmpty else { return nil }
        return LLMCredentials(provider: provider, apiKey: apiKey, baseURL: baseURL, model: model)
    }
}

/// Adapts the Keychain and UserDefaults into the provider snapshot the panel uses for selection.
struct LiveProviderSnapshot: ProviderSnapshotProviding {
    var keys: any APIKeyStore
    var preferences: UserDefaultsProviderPreferences

    func providerStates() -> [ProviderState] {
        ModelProvider.allCases.map { provider in
            let stored = try? keys.load(provider: provider)
            let hasKey = stored.map { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? false
            let hasModelName = !preferences.model(for: provider)
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .isEmpty
            return ProviderState(
                provider: provider,
                hasKey: hasKey,
                hasModelName: hasModelName,
                status: preferences.connectivityStatus(for: provider),
                checkedAt: preferences.connectivityCheckedAt(for: provider)
            )
        }
    }

    func preferredProvider() -> ModelProvider? {
        preferences.preferredProvider()
    }
}
