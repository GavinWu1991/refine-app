import Foundation
import RefineCore

struct UserDefaultsProviderPreferences: Sendable {
    nonisolated(unsafe) private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func baseURL(for provider: ProviderPresetID) -> String {
        defaults.string(forKey: key("baseURL", provider))
            ?? provider.defaultBaseURL.absoluteString
    }

    func model(for provider: ProviderPresetID) -> String {
        defaults.string(forKey: key("model", provider)) ?? provider.defaultModel
    }

    func hasStoredBaseURL(for provider: ProviderPresetID) -> Bool {
        defaults.object(forKey: key("baseURL", provider)) != nil
    }

    func hasStoredModel(for provider: ProviderPresetID) -> Bool {
        defaults.object(forKey: key("model", provider)) != nil
    }

    func save(baseURL: String, model: String, provider: ProviderPresetID) {
        defaults.set(baseURL, forKey: key("baseURL", provider))
        defaults.set(model, forKey: key("model", provider))
        PolishResultCache.shared.invalidateAll()
    }

    func connectivityStatus(for provider: ProviderPresetID) -> ConnectivityStatus {
        let raw = defaults.string(forKey: key("connectivity", provider))
        return raw.flatMap(ConnectivityStatus.init(rawValue:)) ?? .notChecked
    }

    func saveConnectivity(_ status: ConnectivityStatus, at timestamp: String, provider: ProviderPresetID) {
        defaults.set(status.rawValue, forKey: key("connectivity", provider))
        defaults.set(timestamp, forKey: key("connectivityAt", provider))
    }

    func connectivityCheckedAt(for provider: ProviderPresetID) -> String? {
        defaults.string(forKey: key("connectivityAt", provider))
    }

    func allowUnauthenticatedRemote(for provider: ProviderPresetID) -> Bool {
        defaults.bool(forKey: key("allowUnauthenticatedRemote", provider))
    }

    func saveAllowUnauthenticatedRemote(_ allowed: Bool, for provider: ProviderPresetID) {
        defaults.set(allowed, forKey: key("allowUnauthenticatedRemote", provider))
    }

    func discoveredModels(for provider: ProviderPresetID) -> [String] {
        defaults.stringArray(forKey: key("discoveredModels", provider)) ?? []
    }

    func saveDiscoveredModels(_ models: [String], for provider: ProviderPresetID) {
        defaults.set(models, forKey: key("discoveredModels", provider))
    }

    func structuredOutputMode(for provider: ProviderPresetID) -> StructuredOutputMode {
        if let raw = defaults.string(forKey: key("structuredOutputMode", provider)),
           let mode = StructuredOutputMode(rawValue: raw) {
            return mode
        }
        return ProviderCatalog.preset(for: provider)?.structuredOutputMode ?? .auto
    }

    func hasCustomStructuredOutputMode(for provider: ProviderPresetID) -> Bool {
        guard let raw = defaults.string(forKey: key("structuredOutputMode", provider)) else {
            return false
        }
        return StructuredOutputMode(rawValue: raw) != nil
    }

    func saveStructuredOutputMode(_ mode: StructuredOutputMode?, for provider: ProviderPresetID) {
        if let mode {
            defaults.set(mode.rawValue, forKey: key("structuredOutputMode", provider))
        } else {
            defaults.removeObject(forKey: key("structuredOutputMode", provider))
        }
    }

    func isProviderEnabledOverride(for provider: ProviderPresetID) -> Bool? {
        let k = "refine.provider.enabled.\(provider.rawValue)"
        guard defaults.object(forKey: k) != nil else { return nil }
        return defaults.bool(forKey: k)
    }

    func saveProviderEnabled(_ enabled: Bool?, for provider: ProviderPresetID) {
        let k = "refine.provider.enabled.\(provider.rawValue)"
        if let enabled {
            defaults.set(enabled, forKey: k)
        } else {
            defaults.removeObject(forKey: k)
        }
        PolishResultCache.shared.invalidateAll()
    }

    func providerOrder() -> [String] {
        defaults.stringArray(forKey: "refine.provider.order") ?? []
    }

    func saveProviderOrder(_ order: [String]) {
        defaults.set(order, forKey: "refine.provider.order")
    }

    func extraHeaders(for provider: ProviderPresetID) -> [String: String] {
        guard let data = defaults.data(forKey: "refine.extraHeaders.\(provider.rawValue)"),
              let dict = try? JSONDecoder().decode([String: String].self, from: data)
        else {
            return [:]
        }
        return dict
    }

    func saveExtraHeaders(_ headers: [String: String], for provider: ProviderPresetID) throws {
        let validated = try ExtraHeaderValidator.validate(headers)
        let k = "refine.extraHeaders.\(provider.rawValue)"
        if validated.isEmpty {
            defaults.removeObject(forKey: k)
        } else {
            let data = try JSONEncoder().encode(validated)
            defaults.set(data, forKey: k)
        }
        PolishResultCache.shared.invalidateAll()
    }

    func migrateLegacyCustomOpenAIIfNeeded(
        keys: any APIKeyStore,
        customProviders: any CustomProviderRepository
    ) {
        let migrationFlag = "refine.migration.legacyCustomOpenAI.v1"
        guard !defaults.bool(forKey: migrationFlag) else { return }

        if (try? customProviders.fetch(providerID: .customOpenAI)) != nil {
            defaults.set(true, forKey: migrationFlag)
            return
        }

        let policy = routingPolicy()
        let hasLegacyRoute = policy.fastProviderID == .customOpenAI
            || {
                if case .custom(let id, _) = policy.slowLoopRoute { return id == .customOpenAI }
                return false
            }()
            || {
                if case .custom(let id, _) = policy.syntaxFixRoute { return id == .customOpenAI }
                return false
            }()
            || {
                if case .custom(let id, _) = policy.translationRoute { return id == .customOpenAI }
                return false
            }()
        let hasLegacyDefaults = hasStoredBaseURL(for: .customOpenAI)
            || hasStoredModel(for: .customOpenAI)
            || defaults.object(forKey: key("allowUnauthenticatedRemote", .customOpenAI)) != nil
            || hasCustomStructuredOutputMode(for: .customOpenAI)
        let storedKey = (try? keys.load(provider: .customOpenAI))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        guard hasLegacyRoute || hasLegacyDefaults || !storedKey.isEmpty else {
            defaults.set(true, forKey: migrationFlag)
            return
        }

        let legacyBaseURL = baseURL(for: .customOpenAI)
        let resolvedBaseURL = EndpointPolicy.validateURL(legacyBaseURL)?.absoluteString ?? "https://api.openai.com/v1"
        let now = Timestamp.string()
        let migrated = CustomProviderDefinition(
            id: UUID().uuidString.lowercased(),
            providerID: .customOpenAI,
            displayName: "自定义 OpenAI",
            wireProtocol: .openaiCompatible,
            baseURLString: resolvedBaseURL,
            defaultModel: model(for: .customOpenAI),
            requiresAPIKey: !allowUnauthenticatedRemote(for: .customOpenAI),
            structuredOutputMode: structuredOutputMode(for: .customOpenAI),
            extraHeaders: extraHeaders(for: .customOpenAI),
            isEnabled: true,
            sortOrder: 0,
            createdAt: now,
            updatedAt: now,
            deletedAt: nil
        )
        if (try? customProviders.upsert(migrated)) != nil {
            defaults.set(true, forKey: migrationFlag)
        }
    }

    /// The provider the user picked as default in settings. Not a secret; never written to the Keychain.
    func preferredProvider() -> ProviderPresetID? {
        defaults.string(forKey: "refine.preferredProvider")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .flatMap { $0.isEmpty ? nil : ProviderPresetID(rawValue: $0) }
    }

    func savePreferredProvider(_ provider: ProviderPresetID?) {
        if let provider {
            defaults.set(provider.rawValue, forKey: "refine.preferredProvider")
        } else {
            defaults.removeObject(forKey: "refine.preferredProvider")
        }
        PolishResultCache.shared.invalidateAll()
    }

    func clearConnectivity(for provider: ProviderPresetID) {
        defaults.removeObject(forKey: key("connectivity", provider))
        defaults.removeObject(forKey: key("connectivityAt", provider))
    }

    func routingPolicy() -> ModelRoutingPolicy {
        let isHybrid = defaults.bool(forKey: "refine.routing.isHybridEnabled")
        let fastProvider = preferredProvider()
        let fastOverride = defaults.string(forKey: "refine.routing.fastModelOverride")?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let slowMode = defaults.string(forKey: "refine.routing.slowMode") ?? "followFastLoop"
        let slowRoute: SlowLoopRoute
        switch slowMode {
        case "disabled":
            slowRoute = .disabled
        case "custom":
            if let raw = defaults.string(forKey: "refine.routing.slowProviderID")?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !raw.isEmpty {
                let slowOverride = defaults.string(forKey: "refine.routing.slowModelOverride")?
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
        let syntaxMode = defaults.string(forKey: "refine.routing.syntaxFixMode") ?? "followFast"
        let syntaxRoute: SyntaxFixRoute
        if syntaxMode == "custom",
           let raw = defaults.string(forKey: "refine.routing.syntaxFixProviderID")?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty,
           let model = defaults.string(forKey: "refine.routing.syntaxFixModel")?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !model.isEmpty {
            syntaxRoute = .custom(providerID: ProviderPresetID(rawValue: raw), model: model)
        } else {
            syntaxRoute = .followFast
        }
        let translationMode = defaults.string(forKey: "refine.routing.translation.mode") ?? "followFast"
        let translationRoute: TranslationRoute
        if translationMode == "custom",
           let raw = defaults.string(forKey: "refine.routing.translation.provider")?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty,
           let model = defaults.string(forKey: "refine.routing.translation.model")?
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
        defaults.set(policy.isHybridEnabled, forKey: "refine.routing.isHybridEnabled")
        PolishResultCache.shared.invalidateAll()
        savePreferredProvider(policy.fastProviderID)
        let fastOverride = policy.fastModelOverride?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if fastOverride.isEmpty {
            defaults.removeObject(forKey: "refine.routing.fastModelOverride")
        } else {
            defaults.set(fastOverride, forKey: "refine.routing.fastModelOverride")
        }
        switch policy.slowLoopRoute {
        case .followFastLoop:
            defaults.set("followFastLoop", forKey: "refine.routing.slowMode")
            defaults.removeObject(forKey: "refine.routing.slowProviderID")
            defaults.removeObject(forKey: "refine.routing.slowModelOverride")
        case .disabled:
            defaults.set("disabled", forKey: "refine.routing.slowMode")
            defaults.removeObject(forKey: "refine.routing.slowProviderID")
            defaults.removeObject(forKey: "refine.routing.slowModelOverride")
        case .custom(let providerID, let model):
            defaults.set("custom", forKey: "refine.routing.slowMode")
            defaults.set(providerID.rawValue, forKey: "refine.routing.slowProviderID")
            let trimmed = model?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if trimmed.isEmpty {
                defaults.removeObject(forKey: "refine.routing.slowModelOverride")
            } else {
                defaults.set(trimmed, forKey: "refine.routing.slowModelOverride")
            }
        }
        switch policy.syntaxFixRoute {
        case .followFast:
            defaults.set("followFast", forKey: "refine.routing.syntaxFixMode")
            defaults.removeObject(forKey: "refine.routing.syntaxFixProviderID")
            defaults.removeObject(forKey: "refine.routing.syntaxFixModel")
        case .custom(let providerID, let model):
            let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                defaults.set("followFast", forKey: "refine.routing.syntaxFixMode")
                defaults.removeObject(forKey: "refine.routing.syntaxFixProviderID")
                defaults.removeObject(forKey: "refine.routing.syntaxFixModel")
            } else {
                defaults.set("custom", forKey: "refine.routing.syntaxFixMode")
                defaults.set(providerID.rawValue, forKey: "refine.routing.syntaxFixProviderID")
                defaults.set(trimmed, forKey: "refine.routing.syntaxFixModel")
            }
        }
        switch policy.translationRoute {
        case .followFast:
            defaults.set("followFast", forKey: "refine.routing.translation.mode")
            defaults.removeObject(forKey: "refine.routing.translation.provider")
            defaults.removeObject(forKey: "refine.routing.translation.model")
        case .custom(let providerID, let model):
            let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                defaults.set("followFast", forKey: "refine.routing.translation.mode")
                defaults.removeObject(forKey: "refine.routing.translation.provider")
                defaults.removeObject(forKey: "refine.routing.translation.model")
            } else {
                defaults.set("custom", forKey: "refine.routing.translation.mode")
                defaults.set(providerID.rawValue, forKey: "refine.routing.translation.provider")
                defaults.set(trimmed, forKey: "refine.routing.translation.model")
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
    var customProviders: (any CustomProviderRepository)? = nil

    func credentials(for provider: ProviderPresetID) throws -> LLMCredentials? {
        if let custom = try customProviders?.fetch(providerID: provider) {
            guard let baseURL = EndpointPolicy.validateURL(custom.baseURLString) else { return nil }
            let model = custom.defaultModel.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !model.isEmpty else { return nil }
            let storedKey = try keys.load(provider: provider)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if custom.requiresAPIKey && storedKey.isEmpty {
                return nil
            }
            return LLMCredentials(
                provider: provider,
                wireProtocol: custom.wireProtocol,
                apiKey: storedKey,
                baseURL: baseURL,
                model: model,
                structuredOutputMode: custom.structuredOutputMode,
                extraHeaders: custom.extraHeaders
            )
        }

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
            structuredOutputMode: preferences.structuredOutputMode(for: provider),
            extraHeaders: preferences.extraHeaders(for: provider)
        )
    }
}

/// Adapts the Keychain, UserDefaults, and CustomProviderRepository into the provider snapshot the panel uses for selection.
struct LiveProviderSnapshot: ProviderSnapshotProviding {
    var keys: any APIKeyStore
    var preferences: UserDefaultsProviderPreferences
    var customProviders: (any CustomProviderRepository)? = nil

    func providerStates() -> [ProviderState] {
        var result: [ProviderState] = []
        let activeCustom = (try? customProviders?.fetchAllActive()) ?? []
        let customByID = Dictionary(uniqueKeysWithValues: activeCustom.map { ($0.providerID, $0) })

        for preset in ProviderCatalog.allPresets {
            let provider = preset.id
            if provider == .customOpenAI, customByID[.customOpenAI] != nil {
                continue
            }
            if let explicit = preferences.isProviderEnabledOverride(for: provider), !explicit {
                continue
            }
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
            result.append(
                ProviderState(
                    provider: provider,
                    category: preset.category,
                    hasKey: hasKey,
                    allowsEmptyKey: allowsEmptyKey,
                    hasModelName: hasModelName,
                    status: preferences.connectivityStatus(for: provider),
                    checkedAt: preferences.connectivityCheckedAt(for: provider)
                )
            )
        }

        for custom in activeCustom where custom.isEnabled {
            let stored = try? keys.load(provider: custom.providerID)
            let hasKey = stored.map { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? false
            let hasModelName = !custom.defaultModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            result.append(
                ProviderState(
                    provider: custom.providerID,
                    category: .custom,
                    hasKey: hasKey,
                    allowsEmptyKey: !custom.requiresAPIKey,
                    hasModelName: hasModelName,
                    status: preferences.connectivityStatus(for: custom.providerID),
                    checkedAt: preferences.connectivityCheckedAt(for: custom.providerID)
                )
            )
        }

        return result
    }

    func preferredProvider() -> ProviderPresetID? {
        preferences.preferredProvider()
    }
}
