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
