import Foundation
import RefineCore

struct UserDefaultsProviderPreferences: Sendable {
    func baseURL(for provider: ProviderPresetID) -> String {
        UserDefaults.standard.string(forKey: key("baseURL", provider))
            ?? provider.defaultBaseURL.absoluteString
    }

    func model(for provider: ProviderPresetID) -> String {
        UserDefaults.standard.string(forKey: key("model", provider)) ?? provider.defaultModel
    }

    func hasStoredBaseURL(for provider: ProviderPresetID) -> Bool {
        UserDefaults.standard.object(forKey: key("baseURL", provider)) != nil
    }

    func hasStoredModel(for provider: ProviderPresetID) -> Bool {
        UserDefaults.standard.object(forKey: key("model", provider)) != nil
    }

    func save(baseURL: String, model: String, provider: ProviderPresetID) {
        UserDefaults.standard.set(baseURL, forKey: key("baseURL", provider))
        UserDefaults.standard.set(model, forKey: key("model", provider))
        PolishResultCache.shared.invalidateAll()
    }

    func connectivityStatus(for provider: ProviderPresetID) -> ConnectivityStatus {
        let raw = UserDefaults.standard.string(forKey: key("connectivity", provider))
        return raw.flatMap(ConnectivityStatus.init(rawValue:)) ?? .notChecked
    }

    func saveConnectivity(_ status: ConnectivityStatus, at timestamp: String, provider: ProviderPresetID) {
        UserDefaults.standard.set(status.rawValue, forKey: key("connectivity", provider))
        UserDefaults.standard.set(timestamp, forKey: key("connectivityAt", provider))
    }

    func connectivityCheckedAt(for provider: ProviderPresetID) -> String? {
        UserDefaults.standard.string(forKey: key("connectivityAt", provider))
    }

    func allowUnauthenticatedRemote(for provider: ProviderPresetID) -> Bool {
        UserDefaults.standard.bool(forKey: key("allowUnauthenticatedRemote", provider))
    }

    func saveAllowUnauthenticatedRemote(_ allowed: Bool, for provider: ProviderPresetID) {
        UserDefaults.standard.set(allowed, forKey: key("allowUnauthenticatedRemote", provider))
    }

    func discoveredModels(for provider: ProviderPresetID) -> [String] {
        UserDefaults.standard.stringArray(forKey: key("discoveredModels", provider)) ?? []
    }

    func saveDiscoveredModels(_ models: [String], for provider: ProviderPresetID) {
        UserDefaults.standard.set(models, forKey: key("discoveredModels", provider))
    }

    func structuredOutputMode(for provider: ProviderPresetID) -> StructuredOutputMode {
        if let raw = UserDefaults.standard.string(forKey: key("structuredOutputMode", provider)),
           let mode = StructuredOutputMode(rawValue: raw) {
            return mode
        }
        return ProviderCatalog.preset(for: provider)?.structuredOutputMode ?? .auto
    }

    func hasCustomStructuredOutputMode(for provider: ProviderPresetID) -> Bool {
        guard let raw = UserDefaults.standard.string(forKey: key("structuredOutputMode", provider)) else {
            return false
        }
        return StructuredOutputMode(rawValue: raw) != nil
    }

    func saveStructuredOutputMode(_ mode: StructuredOutputMode?, for provider: ProviderPresetID) {
        if let mode {
            UserDefaults.standard.set(mode.rawValue, forKey: key("structuredOutputMode", provider))
        } else {
            UserDefaults.standard.removeObject(forKey: key("structuredOutputMode", provider))
        }
    }

    /// The provider the user picked as default in settings. Not a secret; never written to the Keychain.
    func preferredProvider() -> ProviderPresetID? {
        UserDefaults.standard.string(forKey: "refine.preferredProvider")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .flatMap { $0.isEmpty ? nil : ProviderPresetID(rawValue: $0) }
    }

    func savePreferredProvider(_ provider: ProviderPresetID?) {
        if let provider {
            UserDefaults.standard.set(provider.rawValue, forKey: "refine.preferredProvider")
        } else {
            UserDefaults.standard.removeObject(forKey: "refine.preferredProvider")
        }
        PolishResultCache.shared.invalidateAll()
    }

    func clearConnectivity(for provider: ProviderPresetID) {
        UserDefaults.standard.removeObject(forKey: key("connectivity", provider))
        UserDefaults.standard.removeObject(forKey: key("connectivityAt", provider))
    }

    func routingPolicy() -> ModelRoutingPolicy {
        let isHybrid = UserDefaults.standard.bool(forKey: "refine.routing.isHybridEnabled")
        let fastProvider = preferredProvider()
        let fastOverride = UserDefaults.standard.string(forKey: "refine.routing.fastModelOverride")?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let slowMode = UserDefaults.standard.string(forKey: "refine.routing.slowMode") ?? "followFastLoop"
        let slowRoute: SlowLoopRoute
        switch slowMode {
        case "disabled":
            slowRoute = .disabled
        case "custom":
            if let raw = UserDefaults.standard.string(forKey: "refine.routing.slowProviderID")?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !raw.isEmpty {
                let slowOverride = UserDefaults.standard.string(forKey: "refine.routing.slowModelOverride")?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                slowRoute = .custom(
                    providerID: ProviderPresetID(rawValue: raw),
                    model: (slowOverride?.isEmpty ?? true) ? nil : slowOverride
                )
            } else {
                slowRoute = .followFastLoop
            }
        default:
            slowRoute = .followFastLoop
        }
        let syntaxMode = UserDefaults.standard.string(forKey: "refine.routing.syntaxFixMode") ?? "followFast"
        let syntaxRoute: SyntaxFixRoute
        if syntaxMode == "custom",
           let raw = UserDefaults.standard.string(forKey: "refine.routing.syntaxFixProviderID")?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty,
           let model = UserDefaults.standard.string(forKey: "refine.routing.syntaxFixModel")?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !model.isEmpty {
            syntaxRoute = .custom(providerID: ProviderPresetID(rawValue: raw), model: model)
        } else {
            syntaxRoute = .followFast
        }
        let translationMode = UserDefaults.standard.string(forKey: "refine.routing.translation.mode") ?? "followFast"
        let translationRoute: TranslationRoute
        if translationMode == "custom",
           let raw = UserDefaults.standard.string(forKey: "refine.routing.translation.provider")?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty,
           let model = UserDefaults.standard.string(forKey: "refine.routing.translation.model")?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !model.isEmpty {
            translationRoute = .custom(providerID: ProviderPresetID(rawValue: raw), model: model)
        } else {
            translationRoute = .followFast
        }
        return ModelRoutingPolicy(
            isHybridEnabled: isHybrid,
            fastProviderID: fastProvider,
            fastModelOverride: (fastOverride?.isEmpty ?? true) ? nil : fastOverride,
            slowLoopRoute: slowRoute,
            syntaxFixRoute: syntaxRoute,
            translationRoute: translationRoute
        )
    }

    func saveRoutingPolicy(_ policy: ModelRoutingPolicy) {
        UserDefaults.standard.set(policy.isHybridEnabled, forKey: "refine.routing.isHybridEnabled")
        PolishResultCache.shared.invalidateAll()
        savePreferredProvider(policy.fastProviderID)
        let fastOverride = policy.fastModelOverride?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if fastOverride.isEmpty {
            UserDefaults.standard.removeObject(forKey: "refine.routing.fastModelOverride")
        } else {
            UserDefaults.standard.set(fastOverride, forKey: "refine.routing.fastModelOverride")
        }
        switch policy.slowLoopRoute {
        case .followFastLoop:
            UserDefaults.standard.set("followFastLoop", forKey: "refine.routing.slowMode")
            UserDefaults.standard.removeObject(forKey: "refine.routing.slowProviderID")
            UserDefaults.standard.removeObject(forKey: "refine.routing.slowModelOverride")
        case .disabled:
            UserDefaults.standard.set("disabled", forKey: "refine.routing.slowMode")
            UserDefaults.standard.removeObject(forKey: "refine.routing.slowProviderID")
            UserDefaults.standard.removeObject(forKey: "refine.routing.slowModelOverride")
        case .custom(let providerID, let model):
            UserDefaults.standard.set("custom", forKey: "refine.routing.slowMode")
            UserDefaults.standard.set(providerID.rawValue, forKey: "refine.routing.slowProviderID")
            let trimmed = model?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if trimmed.isEmpty {
                UserDefaults.standard.removeObject(forKey: "refine.routing.slowModelOverride")
            } else {
                UserDefaults.standard.set(trimmed, forKey: "refine.routing.slowModelOverride")
            }
        }
        switch policy.syntaxFixRoute {
        case .followFast:
            UserDefaults.standard.set("followFast", forKey: "refine.routing.syntaxFixMode")
            UserDefaults.standard.removeObject(forKey: "refine.routing.syntaxFixProviderID")
            UserDefaults.standard.removeObject(forKey: "refine.routing.syntaxFixModel")
        case .custom(let providerID, let model):
            let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                UserDefaults.standard.set("followFast", forKey: "refine.routing.syntaxFixMode")
                UserDefaults.standard.removeObject(forKey: "refine.routing.syntaxFixProviderID")
                UserDefaults.standard.removeObject(forKey: "refine.routing.syntaxFixModel")
            } else {
                UserDefaults.standard.set("custom", forKey: "refine.routing.syntaxFixMode")
                UserDefaults.standard.set(providerID.rawValue, forKey: "refine.routing.syntaxFixProviderID")
                UserDefaults.standard.set(trimmed, forKey: "refine.routing.syntaxFixModel")
            }
        }
        switch policy.translationRoute {
        case .followFast:
            UserDefaults.standard.set("followFast", forKey: "refine.routing.translation.mode")
            UserDefaults.standard.removeObject(forKey: "refine.routing.translation.provider")
            UserDefaults.standard.removeObject(forKey: "refine.routing.translation.model")
        case .custom(let providerID, let model):
            let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                UserDefaults.standard.set("followFast", forKey: "refine.routing.translation.mode")
                UserDefaults.standard.removeObject(forKey: "refine.routing.translation.provider")
                UserDefaults.standard.removeObject(forKey: "refine.routing.translation.model")
            } else {
                UserDefaults.standard.set("custom", forKey: "refine.routing.translation.mode")
                UserDefaults.standard.set(providerID.rawValue, forKey: "refine.routing.translation.provider")
                UserDefaults.standard.set(trimmed, forKey: "refine.routing.translation.model")
            }
        }
    }

    private func key(_ name: String, _ provider: ProviderPresetID) -> String {
        "refine.\(name).\(provider.rawValue)"
    }
}

struct LiveCredentials: ModelCredentialProviding {
    var keys: any APIKeyStore
    var preferences: UserDefaultsProviderPreferences

    func credentials(for provider: ProviderPresetID) throws -> LLMCredentials? {
        let base = preferences.baseURL(for: provider)
        guard let baseURL = EndpointPolicy.validateURL(base) else { return nil }
        let model = preferences.model(for: provider).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else { return nil }

        let storedKey = try keys.load(provider: provider)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let category = ProviderCatalog.preset(for: provider)?.category ?? .custom
        let allowRemoteEmpty = preferences.allowUnauthenticatedRemote(for: provider)

        if storedKey.isEmpty,
           !EndpointPolicy.allowsEmptyAPIKey(
               category: category,
               url: baseURL,
               allowUnauthenticatedRemote: allowRemoteEmpty
           ) {
            return nil
        }

        return LLMCredentials(
            provider: provider,
            apiKey: storedKey,
            baseURL: baseURL,
            model: model,
            structuredOutputMode: preferences.structuredOutputMode(for: provider)
        )
    }
}

/// Adapts the Keychain and UserDefaults into the provider snapshot the panel uses for selection.
struct LiveProviderSnapshot: ProviderSnapshotProviding {
    var keys: any APIKeyStore
    var preferences: UserDefaultsProviderPreferences

    func providerStates() -> [ProviderState] {
        ProviderCatalog.allPresets.map { preset in
            let provider = preset.id
            let stored = try? keys.load(provider: provider)
            let hasKey = stored.map { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? false
            let baseURL = EndpointPolicy.validateURL(preferences.baseURL(for: provider))
            let allowsEmptyKey = baseURL.map {
                EndpointPolicy.allowsEmptyAPIKey(
                    category: preset.category,
                    url: $0,
                    allowUnauthenticatedRemote: preferences.allowUnauthenticatedRemote(for: provider)
                )
            } ?? false
            let hasModelName = !preferences.model(for: provider)
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .isEmpty
            return ProviderState(
                provider: provider,
                category: preset.category,
                hasKey: hasKey,
                allowsEmptyKey: allowsEmptyKey,
                hasModelName: hasModelName,
                status: preferences.connectivityStatus(for: provider),
                checkedAt: preferences.connectivityCheckedAt(for: provider)
            )
        }
    }

    func preferredProvider() -> ProviderPresetID? {
        preferences.preferredProvider()
    }
}
