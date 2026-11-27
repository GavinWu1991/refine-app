import Foundation
import RefineCore

@MainActor
@Observable
final class KeySetupModel {
    var provider: ModelProvider = .openai
    var baseURL = ""
    var modelName = ""
    var draftKey = ""
    private(set) var hasStoredKey = false
    private(set) var maskedKey = ""
    private(set) var status: ConnectivityStatus = .notChecked
    private(set) var message: String?
    /// Providers that currently have a key in the Keychain. Used to limit the default-provider picker.
    private(set) var keyedProviders: Set<ModelProvider> = []
    private(set) var preferredProvider: ModelProvider?
    var onCredentialsChanged: () -> Void = {}

    private let store: any APIKeyStore
    private let preferences: UserDefaultsProviderPreferences
    private let probe = ConnectivityProbe()
    let shortcuts = ShortcutRecorderModel()

    init(store: any APIKeyStore, preferences: UserDefaultsProviderPreferences) {
        self.store = store
        self.preferences = preferences
        self.preferredProvider = preferences.preferredProvider()
        loadFields()
        refreshKeyedProviders()
    }

    /// Picks the default provider used by new polish sessions. `nil` means automatic.
    func setPreferredProvider(_ provider: ModelProvider?) {
        preferences.savePreferredProvider(provider)
        preferredProvider = provider
        onCredentialsChanged()
    }

    private func refreshKeyedProviders() {
        keyedProviders = Set(ModelProvider.allCases.filter { provider in
            let stored = try? store.load(provider: provider)
            return stored.map { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? false
        })
    }

    var statusText: String {
        if !hasStoredKey { return "尚未配置" }
        switch status {
        case .notChecked: return "尚未检查"
        case .accepted: return "已连通"
        case .rejected: return "被拒绝"
        case .unreachable: return "联系不上"
        }
    }

    func loadFields() {
        baseURL = preferences.baseURL(for: provider)
        modelName = preferences.model(for: provider)
        draftKey = ""
        status = preferences.connectivityStatus(for: provider)
        do {
            if let key = try store.load(provider: provider), !key.isEmpty {
                hasStoredKey = true
                maskedKey = KeyMask.display(key)
            } else {
                clearLocalKey()
            }
            message = nil
        } catch {
            clearLocalKey()
            message = userMessage(for: error)
        }
    }

    func save() async {
        let key = draftKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            message = "请输入 API Key。"
            return
        }
        do {
            try store.save(key: key, provider: provider)
            preferences.save(baseURL: baseURL, model: modelName, provider: provider)
            preferences.saveConnectivity(.notChecked, at: Timestamp.string(), provider: provider)
            refreshKeyedProviders()
            draftKey = ""
            hasStoredKey = true
            maskedKey = KeyMask.display(key)
            status = .notChecked
            message = "正在检查连通性…"
            onCredentialsChanged()
            await runProbe(apiKey: key)
        } catch {
            message = userMessage(for: error)
        }
    }

    func recheck() async {
        do {
            guard let key = try store.load(provider: provider)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !key.isEmpty
            else {
                clearLocalKey()
                message = "尚未配置"
                onCredentialsChanged()
                return
            }
            message = "正在检查连通性…"
            await runProbe(apiKey: key)
        } catch {
            message = userMessage(for: error)
        }
    }

    func deleteKey() {
        do {
            try store.delete(provider: provider)
            clearLocalKey()
            refreshKeyedProviders()
            if preferredProvider == provider {
                preferences.savePreferredProvider(nil)
                preferredProvider = nil
            }
            message = "已从登录钥匙串删除。"
            onCredentialsChanged()
        } catch {
            message = userMessage(for: error)
        }
    }

    private func runProbe(apiKey: String) async {
        let base = preferences.baseURL(for: provider)
        let model = preferences.model(for: provider)
        guard let baseURL = URL(string: base), !base.isEmpty else {
            finish(.unreachable)
            return
        }
        let credentials = LLMCredentials(
            provider: provider,
            apiKey: apiKey,
            baseURL: baseURL,
            model: model
        )
        let result = await probe.check(credentials)
        finish(result)
    }

    private func finish(_ result: ConnectivityStatus) {
        status = result
        preferences.saveConnectivity(result, at: Timestamp.string(), provider: provider)
        message = statusText
        onCredentialsChanged()
    }

    private func clearLocalKey() {
        preferences.clearConnectivity(for: provider)
        hasStoredKey = false
        maskedKey = ""
        status = .notChecked
        draftKey = ""
    }
}
