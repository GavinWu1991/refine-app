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
    private(set) var message: String?

    private let store: any APIKeyStore
    private let preferences: UserDefaultsProviderPreferences

    init(store: any APIKeyStore, preferences: UserDefaultsProviderPreferences) {
        self.store = store
        self.preferences = preferences
        loadFields()
    }

    func loadFields() {
        baseURL = preferences.baseURL(for: provider)
        modelName = preferences.model(for: provider)
        draftKey = ""
        do {
            hasStoredKey = try store.load(provider: provider) != nil
            message = nil
        } catch {
            hasStoredKey = false
            message = userMessage(for: error)
        }
    }

    func save() {
        let key = draftKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            message = "请输入 API Key。"
            return
        }
        do {
            try store.save(key: key, provider: provider)
            preferences.save(baseURL: baseURL, model: modelName, provider: provider)
            draftKey = ""
            hasStoredKey = true
            message = "已写入登录钥匙串。"
        } catch {
            message = userMessage(for: error)
        }
    }

    func deleteKey() {
        do {
            try store.delete(provider: provider)
            hasStoredKey = false
            message = "已从登录钥匙串删除。"
        } catch {
            message = userMessage(for: error)
        }
    }
}
