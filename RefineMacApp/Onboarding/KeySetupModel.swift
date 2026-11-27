import Foundation
import RefineCore
import RefineMacSystem

struct EndpointPreset: Identifiable, Sendable, Equatable {
    var id: String { name }
    var name: String
    var baseURL: String
    var model: String

    static func presets(for provider: ModelProvider) -> [EndpointPreset] {
        switch provider {
        case .openai:
            [
                EndpointPreset(name: "OpenAI 官方", baseURL: "https://api.openai.com/v1", model: "gpt-4o-mini"),
                EndpointPreset(name: "DeepSeek", baseURL: "https://api.deepseek.com/v1", model: "deepseek-chat"),
                EndpointPreset(name: "OpenRouter", baseURL: "https://openrouter.ai/api/v1", model: "openai/gpt-4o-mini"),
                EndpointPreset(name: "本地 Ollama", baseURL: "http://localhost:11434/v1", model: "llama3.2"),
            ]
        case .anthropic:
            [
                EndpointPreset(name: "Anthropic 官方", baseURL: "https://api.anthropic.com", model: "claude-sonnet-4-5"),
            ]
        }
    }
}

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
    private(set) var lastCheckedAt: String?
    private(set) var isChecking = false
    private(set) var message: String?
    /// Providers that currently have a key in the Keychain. Used to limit the default-provider picker.
    private(set) var keyedProviders: Set<ModelProvider> = []
    private(set) var providerStates: [ProviderState] = []
    private(set) var preferredProvider: ModelProvider?
    private(set) var accessibilityTrusted = AccessibilityPermission.isTrusted()
    var onCredentialsChanged: () -> Void = {}

    private let store: any APIKeyStore
    private let preferences: UserDefaultsProviderPreferences
    private let probe = ConnectivityProbe()
    let shortcuts = ShortcutRecorderModel()

    init(store: any APIKeyStore, preferences: UserDefaultsProviderPreferences) {
        self.store = store
        self.preferences = preferences
        self.preferredProvider = preferences.preferredProvider()
        refreshProviderStates()
        loadFields()
    }

    var activeProvider: ModelProvider? {
        ProviderSelection.choose(preferred: preferredProvider, states: providerStates)
    }

    var activeModelSummary: String? {
        guard let active = activeProvider else { return nil }
        let model = preferences.model(for: active).trimmingCharacters(in: .whitespacesAndNewlines)
        return model.isEmpty ? active.displayName : "\(active.displayName) · \(model)"
    }

    var presets: [EndpointPreset] {
        EndpointPreset.presets(for: provider)
    }

    var hasUnsavedEndpointEdits: Bool {
        let trimmedBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedModel = modelName.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedKey = draftKey.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmedKey.isEmpty
            || trimmedBase != preferences.baseURL(for: provider)
            || trimmedModel != preferences.model(for: provider)
    }

    func state(for target: ModelProvider) -> ProviderState {
        providerStates.first { $0.provider == target } ?? ProviderState(
            provider: target,
            hasKey: false,
            status: .notChecked,
            checkedAt: nil
        )
    }

    func statusLabel(for target: ModelProvider) -> String {
        let state = state(for: target)
        return Self.statusText(hasKey: state.hasKey, status: state.status)
    }

    var statusText: String {
        Self.statusText(hasKey: hasStoredKey, status: status)
    }

    /// Picks the default provider used by new polish sessions. `nil` means automatic.
    func setPreferredProvider(_ provider: ModelProvider?) {
        preferences.savePreferredProvider(provider)
        preferredProvider = provider
        onCredentialsChanged()
    }

    func selectProvider(_ next: ModelProvider) {
        guard provider != next else { return }
        provider = next
        loadFields()
    }

    func applyPreset(_ preset: EndpointPreset) {
        baseURL = preset.baseURL
        modelName = preset.model
        message = "已填入「\(preset.name)」预设，请点击「保存并检查」生效。"
    }

    func resetDefaults() {
        baseURL = provider.defaultBaseURL.absoluteString
        modelName = provider.defaultModel
        message = "已恢复 \(provider.displayName) 默认地址与模型，请点击「保存并检查」生效。"
    }

    func refreshSystemState() {
        accessibilityTrusted = AccessibilityPermission.isTrusted()
        refreshProviderStates()
    }

    func loadFields() {
        baseURL = preferences.baseURL(for: provider)
        modelName = preferences.model(for: provider)
        draftKey = ""
        status = preferences.connectivityStatus(for: provider)
        lastCheckedAt = preferences.connectivityCheckedAt(for: provider)
        do {
            if let key = try store.load(provider: provider)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !key.isEmpty {
                hasStoredKey = true
                maskedKey = KeyMask.display(key)
            } else {
                clearLocalKey(clearStoredConnectivity: false)
            }
            message = nil
        } catch {
            clearLocalKey(clearStoredConnectivity: false)
            message = userMessage(for: error)
        }
    }

    func save() async {
        guard !isChecking else { return }
        let targetProvider = provider
        guard let validated = validateEndpoint() else { return }

        let enteredKey = draftKey.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let effectiveKey: String
            if !enteredKey.isEmpty {
                try store.save(key: enteredKey, provider: targetProvider)
                effectiveKey = enteredKey
            } else if let existing = try store.load(provider: targetProvider)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
                !existing.isEmpty {
                effectiveKey = existing
            } else {
                message = "请输入 API Key（本地 Ollama 可填入任意占位符如 ollama）。"
                return
            }

            baseURL = validated.baseURLString
            modelName = validated.model
            preferences.save(baseURL: validated.baseURLString, model: validated.model, provider: targetProvider)
            preferences.saveConnectivity(.notChecked, at: Timestamp.string(), provider: targetProvider)
            refreshProviderStates()
            draftKey = ""
            hasStoredKey = true
            maskedKey = KeyMask.display(effectiveKey)
            status = .notChecked
            lastCheckedAt = preferences.connectivityCheckedAt(for: targetProvider)
            message = "配置已保存，正在检查连通性…"
            onCredentialsChanged()

            await runProbe(
                provider: targetProvider,
                apiKey: effectiveKey,
                baseURL: validated.url,
                model: validated.model
            )
        } catch {
            message = userMessage(for: error)
        }
    }

    func recheck() async {
        guard !isChecking else { return }
        let targetProvider = provider
        guard let validated = validateEndpoint() else { return }

        do {
            guard let key = try store.load(provider: targetProvider)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !key.isEmpty
            else {
                clearLocalKey(clearStoredConnectivity: true)
                refreshProviderStates()
                message = "尚未配置 API Key。"
                onCredentialsChanged()
                return
            }
            baseURL = validated.baseURLString
            modelName = validated.model
            preferences.save(baseURL: validated.baseURLString, model: validated.model, provider: targetProvider)
            message = "正在检查连通性…"
            await runProbe(
                provider: targetProvider,
                apiKey: key,
                baseURL: validated.url,
                model: validated.model
            )
        } catch {
            message = userMessage(for: error)
        }
    }

    func deleteKey() {
        guard !isChecking else { return }
        let targetProvider = provider
        do {
            try store.delete(provider: targetProvider)
            clearLocalKey(clearStoredConnectivity: true)
            refreshProviderStates()
            if preferredProvider == targetProvider {
                preferences.savePreferredProvider(nil)
                preferredProvider = nil
            }
            message = "已从登录钥匙串删除 \(targetProvider.displayName) 的密钥。"
            onCredentialsChanged()
        } catch {
            message = userMessage(for: error)
        }
    }

    private func validateEndpoint() -> (baseURLString: String, url: URL, model: String)? {
        let trimmedBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmedBase),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host,
              !host.isEmpty,
              let url = components.url
        else {
            message = "Base URL 格式无效，请填写以 http:// 或 https:// 开头的地址。"
            return nil
        }

        let trimmedModel = modelName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedModel.isEmpty else {
            message = "请填写模型 ID（例如 \(provider.defaultModel)）。"
            return nil
        }
        return (trimmedBase, url, trimmedModel)
    }

    private func runProbe(
        provider targetProvider: ModelProvider,
        apiKey: String,
        baseURL: URL,
        model: String
    ) async {
        isChecking = true
        defer { isChecking = false }

        let credentials = LLMCredentials(
            provider: targetProvider,
            apiKey: apiKey,
            baseURL: baseURL,
            model: model
        )
        let result = await probe.check(credentials)
        let checkedAt = Timestamp.string()
        preferences.saveConnectivity(result, at: checkedAt, provider: targetProvider)
        refreshProviderStates()
        if provider == targetProvider {
            status = result
            lastCheckedAt = checkedAt
            message = Self.probeFeedback(for: result, provider: targetProvider, model: model)
        }
        onCredentialsChanged()
    }

    private func refreshProviderStates() {
        var keyed: Set<ModelProvider> = []
        var states: [ProviderState] = []
        for item in ModelProvider.allCases {
            let stored = try? store.load(provider: item)
            let hasKey = stored.map { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? false
            if hasKey {
                keyed.insert(item)
            }
            states.append(ProviderState(
                provider: item,
                hasKey: hasKey,
                status: preferences.connectivityStatus(for: item),
                checkedAt: preferences.connectivityCheckedAt(for: item)
            ))
        }
        keyedProviders = keyed
        providerStates = states
        if let preferred = preferredProvider, !keyed.contains(preferred) {
            preferences.savePreferredProvider(nil)
            preferredProvider = nil
        }
    }

    private func clearLocalKey(clearStoredConnectivity: Bool) {
        if clearStoredConnectivity {
            preferences.clearConnectivity(for: provider)
        }
        hasStoredKey = false
        maskedKey = ""
        status = .notChecked
        lastCheckedAt = nil
        draftKey = ""
    }

    private static func statusText(hasKey: Bool, status: ConnectivityStatus) -> String {
        if !hasKey { return "尚未配置" }
        switch status {
        case .notChecked: return "尚未检查"
        case .accepted: return "已连通"
        case .rejected: return "被拒绝"
        case .unreachable: return "联系不上"
        }
    }

    private static func probeFeedback(
        for status: ConnectivityStatus,
        provider: ModelProvider,
        model: String
    ) -> String {
        switch status {
        case .accepted:
            return "\(provider.displayName)（\(model)）连通成功，已可用于润色。"
        case .rejected:
            return "认证被拒绝（HTTP 401/403），请检查 API Key 权限或账户状态。"
        case .unreachable:
            return "无法连接到该 Base URL，请检查网络、代理或端点地址。"
        case .notChecked:
            return "尚未检查连通性。"
        }
    }
}
