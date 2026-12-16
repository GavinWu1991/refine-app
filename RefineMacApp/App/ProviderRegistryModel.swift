import Foundation
import RefineCore
import RefineMacSystem

@MainActor
@Observable
final class ProviderRegistryModel {
    private(set) var customProviders: [CustomProviderDefinition] = []
    private(set) var snapshot = ProviderRegistrySnapshot(allDescriptors: [])
    private(set) var latencyByProvider: [ProviderPresetID: Int] = [:]
    private(set) var discoveredModelsByProvider: [ProviderPresetID: [String]] = [:]
    private(set) var isFetchingModelsFor: ProviderPresetID?
    private(set) var isTestingConnectionFor: ProviderPresetID?
    private(set) var lastError: String?
    private(set) var routingFallbackNotice: String?

    var onRegistryChanged: () -> Void = {}

    private let repository: any CustomProviderRepository
    private let keys: any APIKeyStore
    private let preferences: UserDefaultsProviderPreferences
    private let probe: ConnectivityProbe

    init(
        repository: any CustomProviderRepository,
        keys: any APIKeyStore,
        preferences: UserDefaultsProviderPreferences,
        probe: ConnectivityProbe = ConnectivityProbe()
    ) {
        self.repository = repository
        self.keys = keys
        self.preferences = preferences
        self.probe = probe
        reload()
    }

    func reload() {
        preferences.migrateLegacyCustomOpenAIIfNeeded(keys: keys, customProviders: repository)
        let active = (try? repository.fetchAllActive()) ?? []
        customProviders = active
        for item in active {
            let cached = preferences.discoveredModels(for: item.providerID)
            if !cached.isEmpty, discoveredModelsByProvider[item.providerID] == nil {
                discoveredModelsByProvider[item.providerID] = cached
            }
        }
        rebuildSnapshot()
    }

    func clearMessages() {
        lastError = nil
        routingFallbackNotice = nil
    }

    @discardableResult
    func createCustomProvider(
        displayName: String,
        wireProtocol: ProviderProtocol,
        baseURLString: String,
        defaultModel: String,
        requiresAPIKey: Bool,
        structuredOutputMode: StructuredOutputMode,
        extraHeaders: [String: String],
        apiKey: String
    ) -> CustomProviderDefinition? {
        clearMessages()
        do {
            let validatedHeaders = try ExtraHeaderValidator.validate(extraHeaders)
            guard EndpointPolicy.validateURL(baseURLString) != nil else {
                lastError = "Base URL 无效，仅支持 http:// 或 https:// 地址。"
                return nil
            }
            let trimmedName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedName.isEmpty else {
                lastError = "显示名称不能为空。"
                return nil
            }
            let nextOrder = (snapshot.allDescriptors.map(\.sortOrder).max() ?? -1) + 1
            let definition = CustomProviderDefinition.makeNew(
                displayName: trimmedName,
                wireProtocol: wireProtocol,
                baseURLString: baseURLString.trimmingCharacters(in: .whitespacesAndNewlines),
                defaultModel: defaultModel.trimmingCharacters(in: .whitespacesAndNewlines),
                requiresAPIKey: requiresAPIKey,
                structuredOutputMode: structuredOutputMode,
                extraHeaders: validatedHeaders,
                isEnabled: true,
                sortOrder: nextOrder
            )
            let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedKey.isEmpty {
                try keys.save(key: trimmedKey, provider: definition.providerID)
            }
            try repository.upsert(definition)
            var order = preferences.providerOrder()
            if !order.contains(definition.providerID.rawValue) {
                order.append(definition.providerID.rawValue)
                preferences.saveProviderOrder(order)
            }
            reload()
            onRegistryChanged()
            return definition
        } catch {
            lastError = describe(error)
            return nil
        }
    }

    @discardableResult
    func updateCustomProvider(
        _ existing: CustomProviderDefinition,
        displayName: String,
        wireProtocol: ProviderProtocol,
        baseURLString: String,
        defaultModel: String,
        requiresAPIKey: Bool,
        structuredOutputMode: StructuredOutputMode,
        extraHeaders: [String: String],
        apiKey: String?
    ) -> CustomProviderDefinition? {
        clearMessages()
        do {
            let validatedHeaders = try ExtraHeaderValidator.validate(extraHeaders)
            guard EndpointPolicy.validateURL(baseURLString) != nil else {
                lastError = "Base URL 无效，仅支持 http:// 或 https:// 地址。"
                return nil
            }
            let trimmedName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedName.isEmpty else {
                lastError = "显示名称不能为空。"
                return nil
            }
            var updated = existing
            updated.displayName = trimmedName
            updated.wireProtocol = wireProtocol
            updated.baseURLString = baseURLString.trimmingCharacters(in: .whitespacesAndNewlines)
            updated.defaultModel = defaultModel.trimmingCharacters(in: .whitespacesAndNewlines)
            updated.requiresAPIKey = requiresAPIKey
            updated.structuredOutputMode = structuredOutputMode
            updated.extraHeaders = validatedHeaders
            updated.updatedAt = Timestamp.string()

            if let apiKey {
                let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmedKey.isEmpty {
                    try keys.save(key: trimmedKey, provider: updated.providerID)
                }
            }
            try repository.upsert(updated)
            PolishResultCache.shared.invalidateAll()
            reload()
            onRegistryChanged()
            return updated
        } catch {
            lastError = describe(error)
            return nil
        }
    }

    @discardableResult
    func duplicateCustomProvider(_ source: CustomProviderDefinition) -> CustomProviderDefinition? {
        createCustomProvider(
            displayName: "\(source.displayName) 副本",
            wireProtocol: source.wireProtocol,
            baseURLString: source.baseURLString,
            defaultModel: source.defaultModel,
            requiresAPIKey: source.requiresAPIKey,
            structuredOutputMode: source.structuredOutputMode,
            extraHeaders: source.extraHeaders,
            apiKey: ""
        )
    }

    func deleteCustomProvider(_ definition: CustomProviderDefinition) {
        clearMessages()
        do {
            try repository.softDelete(id: definition.id, deletedAt: Timestamp.string())
            try keys.delete(provider: definition.providerID)
            var order = preferences.providerOrder()
            order.removeAll { $0 == definition.providerID.rawValue }
            preferences.saveProviderOrder(order)
            PolishResultCache.shared.invalidateAll()
            reload()
            applyRoutingFallbackIfNeeded(removedProviderID: definition.providerID, actionLabel: "删除")
            onRegistryChanged()
        } catch {
            lastError = describe(error)
        }
    }

    func setEnabled(_ enabled: Bool, for providerID: ProviderPresetID) {
        clearMessages()
        if let custom = customProviders.first(where: { $0.providerID == providerID }) {
            var updated = custom
            updated.isEnabled = enabled
            updated.updatedAt = Timestamp.string()
            do {
                try repository.upsert(updated)
                PolishResultCache.shared.invalidateAll()
                reload()
                if !enabled {
                    applyRoutingFallbackIfNeeded(removedProviderID: providerID, actionLabel: "停用")
                }
                onRegistryChanged()
            } catch {
                lastError = describe(error)
            }
        } else {
            preferences.saveProviderEnabled(enabled, for: providerID)
            reload()
            if !enabled {
                applyRoutingFallbackIfNeeded(removedProviderID: providerID, actionLabel: "停用")
            }
            onRegistryChanged()
        }
    }

    func moveProvider(id: ProviderPresetID, delta: Int) {
        var orderedIDs = snapshot.allDescriptors.map(\.id)
        guard let currentIndex = orderedIDs.firstIndex(of: id) else { return }
        let targetIndex = max(0, min(orderedIDs.count - 1, currentIndex + delta))
        guard targetIndex != currentIndex else { return }
        let moved = orderedIDs.remove(at: currentIndex)
        orderedIDs.insert(moved, at: targetIndex)
        saveOrder(orderedIDs)
    }

    func saveOrder(_ orderedIDs: [ProviderPresetID]) {
        preferences.saveProviderOrder(orderedIDs.map(\.rawValue))
        for (index, id) in orderedIDs.enumerated() {
            if var custom = customProviders.first(where: { $0.providerID == id }) {
                custom.sortOrder = index
                custom.updatedAt = Timestamp.string()
                try? repository.upsert(custom)
            }
        }
        reload()
        onRegistryChanged()
    }

    func extraHeaders(for providerID: ProviderPresetID) -> [String: String] {
        if let custom = customProviders.first(where: { $0.providerID == providerID }) {
            return custom.extraHeaders
        }
        return preferences.extraHeaders(for: providerID)
    }

    func saveExtraHeaders(_ headers: [String: String], for providerID: ProviderPresetID) -> Bool {
        clearMessages()
        do {
            let validated = try ExtraHeaderValidator.validate(headers)
            if var custom = customProviders.first(where: { $0.providerID == providerID }) {
                custom.extraHeaders = validated
                custom.updatedAt = Timestamp.string()
                try repository.upsert(custom)
                PolishResultCache.shared.invalidateAll()
                reload()
            } else {
                try preferences.saveExtraHeaders(validated, for: providerID)
            }
            onRegistryChanged()
            return true
        } catch {
            lastError = describe(error)
            return false
        }
    }

    func fetchModels(for providerID: ProviderPresetID, overrideCredentials: LLMCredentials? = nil) async -> [String] {
        clearMessages()
        isFetchingModelsFor = providerID
        defer { isFetchingModelsFor = nil }

        guard let creds = overrideCredentials ?? resolvedCredentials(for: providerID) else {
            lastError = "请先填写有效的 Base URL 与鉴权信息。"
            return []
        }

        let result = await probe.fetchModels(creds)
        switch result {
        case .success(let discovery):
            discoveredModelsByProvider[providerID] = discovery.models
            preferences.saveDiscoveredModels(discovery.models, for: providerID)
            return discovery.models
        case .failure(let kind):
            lastError = failureMessage(for: kind)
            return []
        }
    }

    func testConnection(for providerID: ProviderPresetID, overrideCredentials: LLMCredentials? = nil) async -> ConnectionTestResult? {
        clearMessages()
        isTestingConnectionFor = providerID
        defer { isTestingConnectionFor = nil }

        guard let creds = overrideCredentials ?? resolvedCredentials(for: providerID) else {
            lastError = "请先填写有效的 Base URL、模型名称与鉴权信息。"
            return nil
        }

        let result = await probe.testConnection(creds)
        preferences.saveConnectivity(result.status, at: Timestamp.string(), provider: providerID)
        if result.status == .accepted {
            latencyByProvider[providerID] = result.latencyMs
        } else {
            lastError = result.errorMessage ?? failureMessage(for: result.failureKind ?? .unreachable)
        }
        onRegistryChanged()
        return result
    }

    private func resolvedCredentials(for providerID: ProviderPresetID) -> LLMCredentials? {
        let live = LiveCredentials(keys: keys, preferences: preferences, customProviders: repository)
        return try? live.credentials(for: providerID)
    }

    private func rebuildSnapshot() {
        let customByID = Dictionary(uniqueKeysWithValues: customProviders.map { ($0.providerID, $0) })
        let policy = preferences.routingPolicy()
        let savedOrder = preferences.providerOrder()
        let orderIndex = Dictionary(uniqueKeysWithValues: savedOrder.enumerated().map { ($0.element, $0.offset) })

        var descriptors: [ProviderDescriptor] = []
        var fallbackOrder = 0

        for preset in ProviderCatalog.allPresets {
            if preset.id == .customOpenAI, customByID[.customOpenAI] != nil {
                continue
            }
            let hasKey = ((try? keys.load(provider: preset.id))?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            let isRouted = isProviderReferencedInPolicy(preset.id, policy: policy)
            let defaultEnabled = hasKey || isRouted || preset.category == .local
            let enabled = preferences.isProviderEnabledOverride(for: preset.id) ?? defaultEnabled
            let baseURL = EndpointPolicy.validateURL(preferences.baseURL(for: preset.id)) ?? preset.defaultBaseURL
            let sortOrder = orderIndex[preset.id.rawValue] ?? (1_000 + fallbackOrder)
            fallbackOrder += 1
            descriptors.append(
                ProviderDescriptor(
                    id: preset.id,
                    displayName: preset.displayName,
                    category: preset.category,
                    wireProtocol: preset.wireProtocol,
                    isCustom: preset.id == .customOpenAI,
                    isEnabled: enabled,
                    sortOrder: sortOrder,
                    requiresAPIKey: preset.requiresAPIKeyByDefault,
                    defaultBaseURL: baseURL,
                    defaultModel: preferences.model(for: preset.id),
                    structuredOutputMode: preferences.structuredOutputMode(for: preset.id)
                )
            )
        }

        for custom in customProviders {
            let baseURL = EndpointPolicy.validateURL(custom.baseURLString) ?? URL(string: "https://api.openai.com/v1")!
            let sortOrder = orderIndex[custom.providerID.rawValue] ?? (2_000 + custom.sortOrder)
            descriptors.append(
                ProviderDescriptor(
                    id: custom.providerID,
                    displayName: custom.displayName,
                    category: .custom,
                    wireProtocol: custom.wireProtocol,
                    isCustom: true,
                    isEnabled: custom.isEnabled,
                    sortOrder: sortOrder,
                    requiresAPIKey: custom.requiresAPIKey,
                    defaultBaseURL: baseURL,
                    defaultModel: custom.defaultModel,
                    structuredOutputMode: custom.structuredOutputMode
                )
            )
        }

        snapshot = ProviderRegistrySnapshot(allDescriptors: descriptors)
    }

    private func isProviderReferencedInPolicy(_ id: ProviderPresetID, policy: ModelRoutingPolicy) -> Bool {
        if policy.fastProviderID == id { return true }
        if case .custom(let slowID, _) = policy.slowLoopRoute, slowID == id { return true }
        if case .custom(let syntaxID, _) = policy.syntaxFixRoute, syntaxID == id { return true }
        if case .custom(let transID, _) = policy.translationRoute, transID == id { return true }
        return false
    }

    private func applyRoutingFallbackIfNeeded(removedProviderID: ProviderPresetID, actionLabel: String) {
        var policy = preferences.routingPolicy()
        var changedSlots: [String] = []

        let liveStates = LiveProviderSnapshot(
            keys: keys,
            preferences: preferences,
            customProviders: repository
        ).providerStates()
        let enabledSet = Set(snapshot.enabledDescriptors.map(\.id))

        if policy.fastProviderID == removedProviderID {
            let fallback = snapshot.enabledDescriptors.first { desc in
                desc.id != removedProviderID &&
                enabledSet.contains(desc.id) &&
                (liveStates.first(where: { $0.provider == desc.id })?.isUsable ?? false)
            }?.id
            policy.fastProviderID = fallback
            changedSlots.append(fallback == nil ? "快速润色（已清空，请重新选择）" : "快速润色（已回退至 \(fallback!.displayName)）")
        }

        if case .custom(let slowID, _) = policy.slowLoopRoute, slowID == removedProviderID {
            policy.slowLoopRoute = .followFastLoop
            changedSlots.append("后台提炼（已回退跟随快速润色）")
        }
        if case .custom(let syntaxID, _) = policy.syntaxFixRoute, syntaxID == removedProviderID {
            policy.syntaxFixRoute = .followFast
            changedSlots.append("快速语法纠错（已回退跟随快速润色）")
        }
        if case .custom(let transID, _) = policy.translationRoute, transID == removedProviderID {
            policy.translationRoute = .followFast
            changedSlots.append("划词翻译（已回退跟随快速润色）")
        }

        if !changedSlots.isEmpty {
            preferences.saveRoutingPolicy(policy)
            routingFallbackNotice = "已\(actionLabel)正在使用的提供商，相关路由已安全更新：\(changedSlots.joined(separator: "、"))。"
        }
    }

    private func describe(_ error: Error) -> String {
        if let headerError = error as? ExtraHeaderValidationError {
            switch headerError {
            case .emptyName:
                return "请求头名称不能为空。"
            case .invalidCharacters(let name):
                return "请求头「\(name)」包含非法空白、冒号或换行符。"
            case .forbiddenAuthHeader(let name):
                return "禁止在自定义请求头中填写敏感鉴权头「\(name)」，请改用专用的 API Key 安全输入框。"
            }
        }
        if let keychainError = error as? KeychainError {
            if let status = keychainError.status {
                return "系统钥匙串读写失败（状态码 \(status)）。"
            }
            return "系统钥匙串数据格式无效。"
        }
        return error.localizedDescription
    }

    private func failureMessage(for kind: ProbeFailureKind) -> String {
        switch kind {
        case .authRejected: "鉴权失败（HTTP 401/403），请检查 API Key。"
        case .localServiceOffline: "本地模型服务未启动或端口不可达。"
        case .noModelsInstalled: "本地服务已连接，但尚未安装任何模型。"
        case .invalidURL: "Base URL 无效。"
        case .unreachable: "网络连接失败或请求超时（15 秒）。"
        }
    }
}
