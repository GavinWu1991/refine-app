import Foundation
import RefineCore
import RefineMacSystem

enum SlowLoopMode: String, CaseIterable, Identifiable {
    case followFastLoop
    case custom
    case disabled

    var id: String { rawValue }

    var title: String {
        switch self {
        case .followFastLoop: "跟随快速润色"
        case .custom: "指定平台"
        case .disabled: "关闭后台提炼"
        }
    }
}

@MainActor
@Observable
final class KeySetupModel {
    var selectedCategory: ProviderCategory = .cloud
    var provider: ProviderPresetID = .openai
    var baseURL = ""
    var modelName = ""
    var draftKey = ""
    var allowUnauthenticatedRemote = false
    var structuredOutputMode: StructuredOutputMode = .auto

    var isHybridEnabled = false
    var fastProviderID: ProviderPresetID?
    var fastModelOverride = ""
    var slowLoopMode: SlowLoopMode = .followFastLoop
    var slowProviderID: ProviderPresetID?
    var slowModelOverride = ""
    var syntaxFixFollowsFast = true
    var syntaxFixProviderID: ProviderPresetID?
    var syntaxFixModel = ""
    var translationFollowsFast = true
    var translationProviderID: ProviderPresetID?
    var translationModel = ""
    var advancedSettingsExpanded = false
    var confirmedQuickProvider: ProviderPresetID?

    private(set) var hasStoredKey = false
    private(set) var maskedKey = ""
    private(set) var status: ConnectivityStatus = .notChecked
    private(set) var lastCheckedAt: String?
    private(set) var discoveredModels: [String] = []
    private(set) var checkingProvider: ProviderPresetID?
    private(set) var message: String?
    private(set) var messageTone: GlassStatusTone = .neutral
    private(set) var providerStates: [ProviderState] = []
    private(set) var cachedCapability: StructuredOutputCapabilityEntry?
    private(set) var accessibilityTrusted = AccessibilityPermission.isTrusted()
    private(set) var lastLatencyMs: Int?
    var onCredentialsChanged: () -> Void = {}

    private let store: any APIKeyStore
    private let preferences: UserDefaultsProviderPreferences
    private let capabilityCache: any StructuredOutputCapabilityCaching
    let registry: ProviderRegistryModel?
    private let customProviders: (any CustomProviderRepository)?
    private let probe: ConnectivityProbe
    private var probeTask: Task<ConnectivityProbeResult, Never>?
    private var probeToken: UUID?
    let shortcuts = ShortcutRecorderModel(slot: .polish)
    let syntaxFixShortcuts = ShortcutRecorderModel(slot: .syntaxFix)
    let translateShortcuts = ShortcutRecorderModel(slot: .translate)

    var isChecking: Bool {
        checkingProvider != nil
    }

    var isCheckingCurrentProvider: Bool {
        checkingProvider == provider
    }

    init(
        store: any APIKeyStore,
        preferences: UserDefaultsProviderPreferences,
        capabilityCache: any StructuredOutputCapabilityCaching = InMemoryStructuredOutputCapabilityCache(),
        registry: ProviderRegistryModel? = nil,
        customProviders: (any CustomProviderRepository)? = nil,
        probe: ConnectivityProbe = ConnectivityProbe()
    ) {
        self.store = store
        self.preferences = preferences
        self.capabilityCache = capabilityCache
        self.registry = registry
        self.customProviders = customProviders
        self.probe = probe
        loadRoutingFields()
        refreshProviderStates()
        if let activeID = activeFastTarget?.providerID {
            provider = activeID
            selectedCategory = ProviderCatalog.preset(for: activeID)?.category ?? .cloud
        }
        loadFields()
    }

    func syncFromRegistry() {
        loadRoutingFields()
        refreshProviderStates()
        loadFields()
    }

    var currentPreset: ProviderPreset {
        ProviderCatalog.preset(for: provider) ?? ProviderCatalog.allPresets[0]
    }

    var categoryPresets: [ProviderPreset] {
        ProviderCatalog.presets(in: selectedCategory)
    }

    var routingPolicy: ModelRoutingPolicy {
        let slowRoute: SlowLoopRoute
        if !isHybridEnabled {
            slowRoute = .followFastLoop
        } else {
            switch slowLoopMode {
            case .followFastLoop:
                slowRoute = .followFastLoop
            case .disabled:
                slowRoute = .disabled
            case .custom:
                if let slowProviderID {
                    let trimmed = slowModelOverride.trimmingCharacters(in: .whitespacesAndNewlines)
                    slowRoute = .custom(providerID: slowProviderID, model: trimmed.isEmpty ? nil : trimmed)
                } else {
                    slowRoute = .followFastLoop
                }
            }
        }
        let trimmedFast = fastModelOverride.trimmingCharacters(in: .whitespacesAndNewlines)
        let syntaxRoute: SyntaxFixRoute
        if syntaxFixFollowsFast {
            syntaxRoute = .followFast
        } else if let syntaxFixProviderID {
            syntaxRoute = .custom(
                providerID: syntaxFixProviderID,
                model: syntaxFixModel.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        } else {
            syntaxRoute = .followFast
        }
        let translationRoute: TranslationRoute
        if translationFollowsFast {
            translationRoute = .followFast
        } else if let translationProviderID {
            translationRoute = .custom(
                providerID: translationProviderID,
                model: translationModel.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        } else {
            translationRoute = .followFast
        }
        return ModelRoutingPolicy(
            isHybridEnabled: isHybridEnabled,
            fastProviderID: fastProviderID,
            fastModelOverride: trimmedFast.isEmpty ? nil : trimmedFast,
            slowLoopRoute: slowRoute,
            syntaxFixRoute: syntaxRoute,
            translationRoute: translationRoute
        )
    }

    var activeFastTarget: ResolvedRouteTarget? {
        ProviderSelection.resolveFast(policy: routingPolicy, states: providerStates)
    }

    var activeSlowTarget: ResolvedRouteTarget? {
        ProviderSelection.resolveSlow(policy: routingPolicy, fastTarget: activeFastTarget, states: providerStates)
    }

    var isSlowDisabled: Bool {
        ProviderSelection.isSlowLoopDisabled(policy: routingPolicy)
    }

    var activeProvider: ProviderPresetID? {
        activeFastTarget?.providerID
    }

    var activeModelSummary: String? {
        guard let fast = activeFastTarget else { return nil }
        let fastModel = fast.modelOverride ?? preferences.model(for: fast.providerID)
        guard let base = GuideStatus.summary(
            providerName: fast.providerID.displayName,
            modelName: fastModel
        ) else { return nil }
        if !isHybridEnabled {
            return base
        }
        if isSlowDisabled {
            return "\(base)（提炼已关闭）"
        }
        if case .custom = routingPolicy.slowLoopRoute {
            if let slow = activeSlowTarget {
                return "\(base) / 提炼：\(slow.providerID.displayName)"
            }
            return "\(base)（提炼未就绪）"
        }
        return base
    }

    var usableProviders: [ProviderPreset] {
        ProviderCatalog.allPresets.filter { state(for: $0.id).isUsable }
    }

    var selectableRouteProviders: [ProviderPreset] {
        if let registry {
            return registry.snapshot.enabledDescriptors.compactMap { descriptor in
                let s = state(for: descriptor.id)
                guard s.isUsable || s.hasKey || s.allowsEmptyKey else { return nil }
                return ProviderCatalog.preset(for: descriptor.id) ?? ProviderPreset(
                    id: descriptor.id,
                    displayName: descriptor.displayName,
                    category: descriptor.category,
                    wireProtocol: descriptor.wireProtocol,
                    defaultBaseURL: descriptor.defaultBaseURL,
                    recommendedModels: [],
                    structuredOutputMode: descriptor.structuredOutputMode,
                    supportsStreamObfuscationOption: false,
                    requiresAPIKeyByDefault: descriptor.requiresAPIKey,
                    apiKeyHelpURL: nil
                )
            }
        }
        return ProviderCatalog.allPresets.filter {
            let s = state(for: $0.id)
            return s.isUsable || s.hasKey || s.allowsEmptyKey
        }
    }

    func routeOptions(including selected: ProviderPresetID?) -> [ProviderPreset] {
        var list = selectableRouteProviders
        if let selected,
           !list.contains(where: { $0.id == selected }) {
            if let preset = ProviderCatalog.preset(for: selected) {
                list.append(preset)
            } else if let desc = registry?.snapshot.descriptor(for: selected) {
                list.append(
                    ProviderPreset(
                        id: desc.id,
                        displayName: desc.displayName,
                        category: desc.category,
                        wireProtocol: desc.wireProtocol,
                        defaultBaseURL: desc.defaultBaseURL,
                        recommendedModels: [],
                        structuredOutputMode: desc.structuredOutputMode,
                        supportsStreamObfuscationOption: false,
                        requiresAPIKeyByDefault: desc.requiresAPIKey,
                        apiKeyHelpURL: nil
                    )
                )
            }
        }
        return list
    }

    var isCurrentLoopback: Bool {
        EndpointPolicy.validateURL(baseURL).map(EndpointPolicy.isLoopbackHost) ?? false
    }

    var needsNonLoopbackConfirmation: Bool {
        currentPreset.category != .cloud
            && EndpointPolicy.validateURL(baseURL) != nil
            && !isCurrentLoopback
    }

    var canRecheck: Bool {
        !isChecking && (hasStoredKey || currentPreset.category != .cloud)
    }

    var hasUnsavedEndpointEdits: Bool {
        let trimmedBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedModel = modelName.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedKey = draftKey.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmedKey.isEmpty
            || trimmedBase != preferences.baseURL(for: provider)
            || trimmedModel != preferences.model(for: provider)
            || allowUnauthenticatedRemote != preferences.allowUnauthenticatedRemote(for: provider)
    }

    func state(for target: ProviderPresetID) -> ProviderState {
        providerStates.first { $0.provider == target } ?? ProviderState(
            provider: target,
            category: ProviderCatalog.preset(for: target)?.category ?? .custom,
            hasKey: false,
            allowsEmptyKey: false,
            hasModelName: false,
            status: .notChecked,
            checkedAt: nil
        )
    }

    func statusLabel(for target: ProviderPresetID) -> String {
        Self.statusText(for: state(for: target))
    }

    func statusTone(for target: ProviderPresetID) -> GlassStatusTone {
        Self.statusTone(for: state(for: target))
    }

    var statusText: String {
        Self.statusText(for: state(for: provider))
    }

    var currentStatusTone: GlassStatusTone {
        Self.statusTone(for: state(for: provider))
    }

    func roleBadge(for target: ProviderPresetID) -> String? {
        if activeFastTarget?.providerID == target {
            if isHybridEnabled && !isSlowDisabled && activeSlowTarget?.providerID == target {
                return "Fast/Slow"
            }
            return isHybridEnabled ? "Fast" : "生效中"
        }
        if isHybridEnabled && !isSlowDisabled && activeSlowTarget?.providerID == target {
            return "Slow"
        }
        return nil
    }

    func selectCategory(_ category: ProviderCategory) {
        guard selectedCategory != category else { return }
        selectedCategory = category
        let presets = ProviderCatalog.presets(in: category)
        if !presets.contains(where: { $0.id == provider }), let first = presets.first {
            selectProvider(first.id)
        }
    }

    func selectProvider(_ next: ProviderPresetID) {
        guard provider != next else { return }
        provider = next
        if let cat = ProviderCatalog.preset(for: next)?.category {
            selectedCategory = cat
        }
        loadFields()
    }

    var showsStructuredOutputControls: Bool {
        currentPreset.wireProtocol == .openaiCompatible
    }

    var capabilityBadgeText: String {
        if structuredOutputMode != .auto {
            return "显式指定：\(structuredOutputMode.title)"
        }
        switch cachedCapability?.capability {
        case .strictJsonSchema:
            return "已记住：严格结构化"
        case .jsonObjectOnly:
            return "已记住：兼容 JSON"
        case nil:
            return "尚未学习（将自动适配）"
        }
    }

    var capabilityBadgeTone: GlassStatusTone {
        if structuredOutputMode != .auto {
            return .neutral
        }
        switch cachedCapability?.capability {
        case .strictJsonSchema:
            return .positive
        case .jsonObjectOnly:
            return .warning
        case nil:
            return .neutral
        }
    }

    var capabilityDetailText: String {
        switch structuredOutputMode {
        case .auto:
            switch cachedCapability?.capability {
            case .strictJsonSchema:
                return "当前端点与模型已验证支持严格结构化输出。"
            case .jsonObjectOnly:
                return "已记住仅支持兼容 JSON，后台提炼首轮将跳过严格试错并保留修复机会。"
            case nil:
                return "首次后台提炼时将自动探测兼容能力，对「保存并测试」无额外计费。"
            }
        case .strictJsonSchema:
            return "强制使用严格结构化输出，遇到不支持拒绝时不自动降级。"
        case .jsonObject:
            return "首轮直接使用兼容 JSON 模式并附带内联结构说明。"
        }
    }

    func selectModel(_ id: String) {
        modelName = id
        refreshCapabilityStatus()
        setMessage("已选择模型「\(id)」，请点击「保存并测试」应用。", tone: .neutral)
    }

    func resetDefaults() {
        baseURL = currentPreset.defaultBaseURL.absoluteString
        modelName = currentPreset.defaultModel
        allowUnauthenticatedRemote = false
        structuredOutputMode = currentPreset.structuredOutputMode
        preferences.saveStructuredOutputMode(nil, for: provider)
        refreshCapabilityStatus()
        onCredentialsChanged()
        setMessage("已恢复 \(currentPreset.displayName) 默认地址与推荐模型，请点击「保存并测试」生效。", tone: .neutral)
    }

    func setStructuredOutputMode(_ mode: StructuredOutputMode) {
        guard showsStructuredOutputControls else { return }
        structuredOutputMode = mode
        let overrideValue: StructuredOutputMode? = mode == currentPreset.structuredOutputMode ? nil : mode
        preferences.saveStructuredOutputMode(overrideValue, for: provider)
        refreshCapabilityStatus()
        onCredentialsChanged()
    }

    func refreshCapabilityStatus() {
        guard showsStructuredOutputControls,
              let url = EndpointPolicy.validateURL(baseURL.trimmingCharacters(in: .whitespacesAndNewlines))
        else {
            cachedCapability = nil
            return
        }
        let trimmedModel = modelName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedModel.isEmpty else {
            cachedCapability = nil
            return
        }
        cachedCapability = capabilityCache.entry(
            for: StructuredOutputCapabilityKey(baseURL: url, model: trimmedModel),
            now: Date()
        )
    }

    func resetCapabilityCacheForCurrentEndpoint() {
        guard let url = EndpointPolicy.validateURL(baseURL.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            cachedCapability = nil
            return
        }
        let trimmedModel = modelName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedModel.isEmpty else {
            cachedCapability = nil
            return
        }
        capabilityCache.remove(for: StructuredOutputCapabilityKey(baseURL: url, model: trimmedModel))
        refreshCapabilityStatus()
        setMessage("已清除当前端点与模型的能力缓存，下次自动适配将重新评估。", tone: .neutral)
    }

    func setPreferredProvider(_ provider: ProviderPresetID?) {
        fastProviderID = provider
        persistRoutingChanges()
    }

    func setHybridEnabled(_ enabled: Bool) {
        isHybridEnabled = enabled
        if enabled && slowLoopMode == .custom && slowProviderID == nil {
            slowProviderID = usableProviders.first(where: { $0.id != activeFastTarget?.providerID })?.id
                ?? usableProviders.first?.id
        }
        persistRoutingChanges()
    }

    func setFastModelOverride(_ value: String) {
        fastModelOverride = value
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            normalizeHybridForFollow()
        } else {
            isHybridEnabled = true
        }
        persistRoutingChanges()
    }

    func setSlowLoopMode(_ mode: SlowLoopMode) {
        slowLoopMode = mode
        if mode == .custom && slowProviderID == nil {
            slowProviderID = usableProviders.first(where: { $0.id != activeFastTarget?.providerID })?.id
                ?? usableProviders.first?.id
        }
        persistRoutingChanges()
    }

    func setSlowProvider(_ provider: ProviderPresetID?) {
        slowProviderID = provider
        persistRoutingChanges()
    }

    func setSlowModelOverride(_ value: String) {
        slowModelOverride = value
        persistRoutingChanges()
    }

    func setSyntaxFixFollowsFast(_ follows: Bool) {
        syntaxFixFollowsFast = follows
        if !follows && syntaxFixProviderID == nil {
            syntaxFixProviderID = usableProviders.first?.id
        }
        persistRoutingChanges()
    }

    func setSyntaxFixProvider(_ provider: ProviderPresetID?) {
        syntaxFixProviderID = provider
        syntaxFixFollowsFast = false
        persistRoutingChanges()
    }

    func setSyntaxFixModel(_ value: String) {
        syntaxFixModel = value
        syntaxFixFollowsFast = false
        persistRoutingChanges()
    }

    func setTranslationFollowsFast(_ follows: Bool) {
        translationFollowsFast = follows
        if !follows && translationProviderID == nil {
            translationProviderID = usableProviders.first?.id
        }
        persistRoutingChanges()
    }

    func setTranslationProvider(_ provider: ProviderPresetID?) {
        translationProviderID = provider
        translationFollowsFast = false
        persistRoutingChanges()
    }

    func setTranslationModel(_ value: String) {
        translationModel = value
        translationFollowsFast = false
        persistRoutingChanges()
    }

    func refreshSystemState() {
        accessibilityTrusted = AccessibilityPermission.isTrusted()
        refreshProviderStates()
        refreshCapabilityStatus()
    }

    /// Cancels an in-flight connectivity probe when the Settings window closes.
    func cancelPendingCheck() {
        guard isChecking else { return }
        probeTask?.cancel()
        probeTask = nil
        probeToken = nil
        checkingProvider = nil
        status = preferences.connectivityStatus(for: provider)
        lastCheckedAt = preferences.connectivityCheckedAt(for: provider)
        setMessage(nil)
    }

    func loadFields() {
        baseURL = preferences.baseURL(for: provider)
        modelName = preferences.model(for: provider)
        allowUnauthenticatedRemote = preferences.allowUnauthenticatedRemote(for: provider)
        structuredOutputMode = preferences.structuredOutputMode(for: provider)
        discoveredModels = preferences.discoveredModels(for: provider)
        refreshCapabilityStatus()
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
            setMessage(nil)
        } catch {
            clearLocalKey(clearStoredConnectivity: false)
            setMessage(userMessage(for: error), tone: .negative)
        }
    }

    var quickDetection: APIKeyDetectionResult? {
        APIKeyProviderDetector.detect(from: draftKey)
    }

    var quickPreviewProvider: ProviderPresetID? {
        switch quickDetection {
        case .matched(let providerID):
            return providerID
        case .ambiguous(let candidates):
            guard let confirmedQuickProvider, candidates.contains(confirmedQuickProvider) else { return nil }
            return confirmedQuickProvider
        case .unknown:
            guard let confirmedQuickProvider,
                  ProviderCatalog.preset(for: confirmedQuickProvider)?.category == .cloud
            else { return nil }
            return confirmedQuickProvider
        case nil:
            return nil
        }
    }

    var quickDisplayProvider: ProviderPresetID {
        quickPreviewProvider ?? provider
    }

    func displayedPolishModel(for providerID: ProviderPresetID) -> String {
        if preferences.hasStoredModel(for: providerID) {
            return preferences.model(for: providerID)
        }
        return ProviderCatalog.preset(for: providerID)?.polishRecommendationID
            ?? preferences.model(for: providerID)
    }

    var pendingExtractionRecommendation: String? {
        guard quickPreviewProvider != nil else { return nil }
        guard isFactoryRoutingState else { return nil }
        let providerID = quickDisplayProvider
        guard !preferences.hasStoredModel(for: providerID) else { return nil }
        guard let preset = ProviderCatalog.preset(for: providerID) else { return nil }
        let polish = preset.polishRecommendationID ?? ""
        let extraction = preset.extractionRecommendationID ?? polish
        guard !extraction.isEmpty, extraction != polish else { return nil }
        return extraction
    }

    var extractionShowsRecommendation: Bool {
        guard isHybridEnabled, slowLoopMode == .custom, let slowProviderID else { return false }
        let owner = fastProviderID ?? provider
        guard slowProviderID == owner else { return false }
        guard let recommendation = ProviderCatalog.preset(for: owner)?.extractionRecommendationID else { return false }
        return slowModelOverride.trimmingCharacters(in: .whitespacesAndNewlines) == recommendation
    }

    var savedPolishMatchesRecommendation: Bool {
        let providerID = fastProviderID ?? provider
        guard fastModelOverride.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        guard let recommendation = ProviderCatalog.preset(for: providerID)?.polishRecommendationID else { return false }
        return preferences.model(for: providerID) == recommendation
    }

    var polishRouteWarning: String? {
        guard let specified = fastProviderID else { return nil }
        guard !state(for: specified).isUsable else { return nil }
        if let fallback = activeFastTarget?.providerID, fallback != specified {
            return "将改用\(fallback.displayName)"
        }
        return "没有可用平台"
    }

    var extractionRouteWarning: String? {
        guard isHybridEnabled, case .custom(let providerID, _) = routingPolicy.slowLoopRoute else { return nil }
        guard !state(for: providerID).isUsable else { return nil }
        return "提炼已暂停，不影响润色写回"
    }

    var syntaxFixRouteWarning: String? {
        guard case .custom(let providerID, let model) = routingPolicy.syntaxFixRoute else { return nil }
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || !state(for: providerID).isUsable {
            return "这一次语法纠错不可用"
        }
        return nil
    }

    var translationRouteWarning: String? {
        guard case .custom(let providerID, let model) = routingPolicy.translationRoute else { return nil }
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || !state(for: providerID).isUsable {
            return "这一次划词翻译不可用"
        }
        return nil
    }

    var ambiguousQuickProviders: [ProviderPreset] {
        guard case .ambiguous(let ids) = quickDetection else { return [] }
        return ids.compactMap { ProviderCatalog.preset(for: $0) }
    }

    var unknownQuickProviders: [ProviderPreset] {
        guard quickDetection == .unknown else { return [] }
        return ProviderCatalog.presets(in: .cloud)
    }

    func noteDraftKeyChanged() {
        switch quickDetection {
        case .ambiguous(let ids):
            if let confirmed = confirmedQuickProvider, !ids.contains(confirmed) {
                self.confirmedQuickProvider = nil
            }
        case .unknown:
            if let confirmed = confirmedQuickProvider,
               ProviderCatalog.preset(for: confirmed)?.category != .cloud {
                self.confirmedQuickProvider = nil
            }
        default:
            self.confirmedQuickProvider = nil
        }
    }

    func confirmQuickProvider(_ providerID: ProviderPresetID?) {
        confirmedQuickProvider = providerID
    }

    func focusLocalModels() {
        advancedSettingsExpanded = true
        selectProvider(.ollama)
    }

    func useSavedPolishModel() {
        fastModelOverride = ""
        normalizeHybridForFollow()
        persistRoutingChanges()
    }

    func applyPolishRecommendation() {
        let providerID = fastProviderID ?? provider
        guard let preset = ProviderCatalog.preset(for: providerID),
              let recommendation = preset.polishRecommendationID,
              !recommendation.isEmpty
        else { return }
        let base = preferences.hasStoredBaseURL(for: providerID)
            ? preferences.baseURL(for: providerID)
            : preset.defaultBaseURL.absoluteString
        preferences.save(baseURL: base, model: recommendation, provider: providerID)
        if provider == providerID {
            baseURL = base
            modelName = recommendation
        }
        fastProviderID = providerID
        fastModelOverride = ""
        normalizeHybridForFollow()
        persistRoutingChanges()
        setMessage("润色已改用 \(preset.displayName) 的推荐模型。", tone: .neutral)
    }

    func beginCustomPolish() {
        let providerID = fastProviderID ?? provider
        fastProviderID = providerID
        if fastModelOverride.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            fastModelOverride = preferences.model(for: providerID)
        }
        isHybridEnabled = true
        persistRoutingChanges()
    }

    func setExtractionFollowPolish() {
        slowLoopMode = .followFastLoop
        slowProviderID = nil
        slowModelOverride = ""
        isHybridEnabled = !fastModelOverride.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        persistRoutingChanges()
    }

    func setExtractionDisabled() {
        slowLoopMode = .disabled
        slowProviderID = nil
        slowModelOverride = ""
        isHybridEnabled = true
        persistRoutingChanges()
    }

    func applyExtractionRecommendation() {
        let providerID = fastProviderID ?? provider
        guard let preset = ProviderCatalog.preset(for: providerID) else { return }
        let trimmedOverride = fastModelOverride.trimmingCharacters(in: .whitespacesAndNewlines)
        let polishModel = trimmedOverride.isEmpty ? preferences.model(for: providerID) : trimmedOverride
        let extraction = preset.extractionRecommendationID ?? polishModel
        if extraction.isEmpty || extraction == polishModel {
            setExtractionFollowPolish()
            return
        }
        slowLoopMode = .custom
        slowProviderID = providerID
        slowModelOverride = extraction
        isHybridEnabled = true
        persistRoutingChanges()
    }

    func beginCustomExtraction() {
        if slowProviderID == nil {
            slowProviderID = fastProviderID ?? usableProviders.first?.id ?? provider
        }
        if slowModelOverride.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let slowProviderID {
            slowModelOverride = preferences.model(for: slowProviderID)
        }
        slowLoopMode = .custom
        isHybridEnabled = true
        persistRoutingChanges()
    }

    func save(useQuickSetup: Bool = false) async {
        guard !isChecking else { return }
        let enteredKey = draftKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let previousProvider = provider
        let previousPolicy = routingPolicy
        let applyQuickSetupToDraft = useQuickSetup && !enteredKey.isEmpty
        if applyQuickSetupToDraft {
            switch applyQuickSetup(for: enteredKey) {
            case .rejected(let text):
                setMessage(text, tone: .warning)
                return
            case .applied:
                break
            }
        }
        let targetProvider = provider
        let preset = ProviderCatalog.preset(for: targetProvider) ?? currentPreset
        guard let validated = validateEndpoint(preset: preset, allowBlankLocalModel: preset.category == .local) else {
            restoreQuickSetup(provider: previousProvider, policy: previousPolicy, draft: enteredKey)
            return
        }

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
                effectiveKey = ""
            }

            if let error = EndpointPolicy.validateCredentialsRequirement(
                preset: preset,
                url: validated.url,
                effectiveAPIKey: effectiveKey,
                allowUnauthenticatedRemote: allowUnauthenticatedRemote
            ) {
                restoreQuickSetup(provider: previousProvider, policy: previousPolicy, draft: enteredKey)
                reportCredentialValidationError(error, preset: preset)
                return
            }

            baseURL = validated.baseURLString
            modelName = validated.model
            preferences.save(baseURL: validated.baseURLString, model: validated.model, provider: targetProvider)
            preferences.saveAllowUnauthenticatedRemote(allowUnauthenticatedRemote, for: targetProvider)
            if applyQuickSetupToDraft {
                preferences.saveRoutingPolicy(routingPolicy)
            }
            preferences.saveConnectivity(.notChecked, at: Timestamp.string(), provider: targetProvider)
            refreshProviderStates()
            draftKey = ""
            hasStoredKey = !effectiveKey.isEmpty
            maskedKey = effectiveKey.isEmpty ? "" : KeyMask.display(effectiveKey)
            status = .notChecked
            lastCheckedAt = preferences.connectivityCheckedAt(for: targetProvider)
            setMessage("配置已保存，正在测试连通性与模型列表…", tone: .neutral)
            onCredentialsChanged()

            await runProbe(
                provider: targetProvider,
                preset: preset,
                apiKey: effectiveKey,
                baseURL: validated.url,
                model: validated.model
            )
        } catch {
            restoreQuickSetup(provider: previousProvider, policy: previousPolicy, draft: enteredKey)
            setMessage(userMessage(for: error), tone: .negative)
        }
    }

    func recheck() async {
        guard !isChecking else { return }
        let targetProvider = provider
        let preset = ProviderCatalog.preset(for: targetProvider) ?? currentPreset
        guard let validated = validateEndpoint(preset: preset, allowBlankLocalModel: preset.category == .local) else {
            return
        }

        do {
            let effectiveKey = try store.load(provider: targetProvider)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if let error = EndpointPolicy.validateCredentialsRequirement(
                preset: preset,
                url: validated.url,
                effectiveAPIKey: effectiveKey,
                allowUnauthenticatedRemote: allowUnauthenticatedRemote
            ) {
                if error == .missingAPIKey {
                    clearLocalKey(clearStoredConnectivity: true)
                    refreshProviderStates()
                    onCredentialsChanged()
                }
                reportCredentialValidationError(error, preset: preset)
                return
            }

            baseURL = validated.baseURLString
            modelName = validated.model
            preferences.save(baseURL: validated.baseURLString, model: validated.model, provider: targetProvider)
            preferences.saveAllowUnauthenticatedRemote(allowUnauthenticatedRemote, for: targetProvider)
            preferences.saveConnectivity(.notChecked, at: Timestamp.string(), provider: targetProvider)
            refreshProviderStates()
            status = .notChecked
            lastCheckedAt = preferences.connectivityCheckedAt(for: targetProvider)
            setMessage("正在测试连通性与发现模型…", tone: .neutral)
            onCredentialsChanged()

            await runProbe(
                provider: targetProvider,
                preset: preset,
                apiKey: effectiveKey,
                baseURL: validated.url,
                model: validated.model
            )
        } catch {
            setMessage(userMessage(for: error), tone: .negative)
        }
    }

    func deleteKey() {
        guard !isChecking else { return }
        let targetProvider = provider
        do {
            try store.delete(provider: targetProvider)
            clearLocalKey(clearStoredConnectivity: true)
            refreshProviderStates()
            if fastProviderID == targetProvider && !state(for: targetProvider).allowsEmptyKey {
                fastProviderID = nil
            }
            if slowProviderID == targetProvider && !state(for: targetProvider).allowsEmptyKey {
                slowProviderID = nil
            }
            persistRoutingChanges()
            setMessage("已从登录钥匙串删除 \(targetProvider.displayName) 的密钥。", tone: .neutral)
        } catch {
            setMessage(userMessage(for: error), tone: .negative)
        }
    }

    private var isFactoryRoutingState: Bool {
        !isHybridEnabled
            && fastModelOverride.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && slowLoopMode == .followFastLoop
            && syntaxFixFollowsFast
            && translationFollowsFast
    }

    private enum QuickSetupApplication {
        case applied
        case rejected(String)
    }

    private func applyQuickSetup(for enteredKey: String) -> QuickSetupApplication {
        guard let detection = APIKeyProviderDetector.detect(from: enteredKey) else {
            return .applied
        }
        let target: ProviderPresetID
        switch detection {
        case .matched(let providerID):
            target = providerID
        case .ambiguous(let candidates):
            guard let confirmedQuickProvider, candidates.contains(confirmedQuickProvider) else {
                return .rejected("请先选定一个平台，再保存并测试。")
            }
            target = confirmedQuickProvider
        case .unknown:
            guard let confirmedQuickProvider,
                  ProviderCatalog.preset(for: confirmedQuickProvider)?.category == .cloud
            else {
                return .rejected("无法识别这把密钥。请先选择一个云端平台，再保存并测试。")
            }
            target = confirmedQuickProvider
        }

        let preset = ProviderCatalog.preset(for: target) ?? currentPreset
        let hadModel = preferences.hasStoredModel(for: target)
        let hadBase = preferences.hasStoredBaseURL(for: target)
        let factory = isFactoryRoutingState
        provider = target
        selectedCategory = preset.category
        if hadBase {
            baseURL = preferences.baseURL(for: target)
        } else {
            baseURL = preset.defaultBaseURL.absoluteString
        }
        if hadModel {
            modelName = preferences.model(for: target)
        } else if let polish = preset.polishRecommendationID, !polish.isEmpty {
            modelName = polish
        } else {
            modelName = preferences.model(for: target)
        }
        allowUnauthenticatedRemote = preferences.allowUnauthenticatedRemote(for: target)
        structuredOutputMode = preferences.structuredOutputMode(for: target)
        discoveredModels = preferences.discoveredModels(for: target)
        fastProviderID = target
        if factory && !hadModel {
            let polish = modelName.trimmingCharacters(in: .whitespacesAndNewlines)
            let extraction = preset.extractionRecommendationID ?? polish
            if !extraction.isEmpty, extraction != polish {
                isHybridEnabled = true
                slowLoopMode = .custom
                slowProviderID = target
                slowModelOverride = extraction
            }
        }
        return .applied
    }

    private func restoreQuickSetup(provider previous: ProviderPresetID, policy: ModelRoutingPolicy, draft: String) {
        isHybridEnabled = policy.isHybridEnabled
        fastProviderID = policy.fastProviderID
        fastModelOverride = policy.fastModelOverride ?? ""
        switch policy.slowLoopRoute {
        case .followFastLoop:
            slowLoopMode = .followFastLoop
            slowProviderID = nil
            slowModelOverride = ""
        case .disabled:
            slowLoopMode = .disabled
            slowProviderID = nil
            slowModelOverride = ""
        case .custom(let providerID, let model):
            slowLoopMode = .custom
            slowProviderID = providerID
            slowModelOverride = model ?? ""
        }
        switch policy.syntaxFixRoute {
        case .followFast:
            syntaxFixFollowsFast = true
            syntaxFixProviderID = nil
            syntaxFixModel = ""
        case .custom(let providerID, let model):
            syntaxFixFollowsFast = false
            syntaxFixProviderID = providerID
            syntaxFixModel = model
        }
        switch policy.translationRoute {
        case .followFast:
            translationFollowsFast = true
            translationProviderID = nil
            translationModel = ""
        case .custom(let providerID, let model):
            translationFollowsFast = false
            translationProviderID = providerID
            translationModel = model
        }
        if provider != previous {
            provider = previous
            selectedCategory = ProviderCatalog.preset(for: previous)?.category ?? selectedCategory
            baseURL = preferences.baseURL(for: previous)
            modelName = preferences.model(for: previous)
            allowUnauthenticatedRemote = preferences.allowUnauthenticatedRemote(for: previous)
            structuredOutputMode = preferences.structuredOutputMode(for: previous)
            discoveredModels = preferences.discoveredModels(for: previous)
        }
        draftKey = draft
    }

    private func normalizeHybridForFollow() {
        if fastModelOverride.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && slowLoopMode == .followFastLoop {
            isHybridEnabled = false
            slowProviderID = nil
            slowModelOverride = ""
        }
    }

    private func validateEndpoint(
        preset: ProviderPreset,
        allowBlankLocalModel: Bool
    ) -> (baseURLString: String, url: URL, model: String)? {
        let trimmedBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = EndpointPolicy.validateURL(trimmedBase) else {
            setMessage("端点地址格式无效，请填写以 http:// 或 https:// 开头的有效地址。", tone: .warning)
            return nil
        }

        let trimmedModel = modelName.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedModel.isEmpty && !allowBlankLocalModel {
            let example = preset.defaultModel.isEmpty ? "model-id" : preset.defaultModel
            setMessage("请填写或选择模型 ID（例如 \(example)）。", tone: .warning)
            return nil
        }
        return (trimmedBase, url, trimmedModel)
    }

    private func reportCredentialValidationError(
        _ error: EndpointValidationError,
        preset: ProviderPreset
    ) {
        switch error {
        case .invalidURL:
            setMessage("端点地址格式无效，请填写以 http:// 或 https:// 开头的有效地址。", tone: .warning)
        case .missingAPIKey:
            setMessage("请输入 \(preset.displayName) 的 API Key。", tone: .warning)
        case .unauthenticatedRemoteRequiresConfirmation:
            setMessage("当前地址不是本机环回地址，请填写 API Key，或先勾选下方的无密钥访问风险确认。", tone: .warning)
        }
    }

    private func runProbe(
        provider targetProvider: ProviderPresetID,
        preset: ProviderPreset,
        apiKey: String,
        baseURL: URL,
        model: String
    ) async {
        let token = UUID()
        probeToken = token
        checkingProvider = targetProvider

        let credentials = LLMCredentials(
            provider: targetProvider,
            wireProtocol: preset.wireProtocol,
            apiKey: apiKey,
            baseURL: baseURL,
            model: model,
            structuredOutputMode: preferences.structuredOutputMode(for: targetProvider),
            supportsStreamObfuscationOption: preset.supportsStreamObfuscationOption
        )
        let probe = self.probe
        let category = preset.category
        let task = Task {
            await probe.probe(credentials, category: category)
        }
        probeTask = task
        defer {
            if probeToken == token {
                probeTask = nil
                probeToken = nil
                checkingProvider = nil
            }
        }

        let result = await task.value
        guard !Task.isCancelled, probeToken == token else { return }

        if result.modelDiscoverySupported {
            preferences.saveDiscoveredModels(result.discoveredModels, for: targetProvider)
        }

        var effectiveModel = model
        var effectiveStatus = result.status
        if effectiveModel.isEmpty, let firstDiscovered = result.discoveredModels.first {
            effectiveModel = firstDiscovered
            preferences.save(baseURL: baseURL.absoluteString, model: effectiveModel, provider: targetProvider)
            if provider == targetProvider {
                modelName = effectiveModel
            }
        }

        if effectiveStatus == .accepted && effectiveModel.isEmpty {
            effectiveStatus = .notChecked
        }

        let checkedAt = Timestamp.string()
        preferences.saveConnectivity(effectiveStatus, at: checkedAt, provider: targetProvider)
        refreshProviderStates()

        if provider == targetProvider {
            status = effectiveStatus
            lastCheckedAt = checkedAt
            if result.modelDiscoverySupported {
                discoveredModels = result.discoveredModels
            }
            setMessage(
                Self.probeFeedback(
                    result: result,
                    effectiveStatus: effectiveStatus,
                    preset: preset,
                    model: effectiveModel
                ),
                tone: Self.probeTone(for: effectiveStatus)
            )
        }
        onCredentialsChanged()
    }

    private func loadRoutingFields() {
        let policy = preferences.routingPolicy()
        isHybridEnabled = policy.isHybridEnabled
        fastProviderID = policy.fastProviderID
        fastModelOverride = policy.fastModelOverride ?? ""
        switch policy.slowLoopRoute {
        case .followFastLoop:
            slowLoopMode = .followFastLoop
            slowProviderID = nil
            slowModelOverride = ""
        case .disabled:
            slowLoopMode = .disabled
            slowProviderID = nil
            slowModelOverride = ""
        case .custom(let id, let model):
            slowLoopMode = .custom
            slowProviderID = id
            slowModelOverride = model ?? ""
        }
        switch policy.syntaxFixRoute {
        case .followFast:
            syntaxFixFollowsFast = true
            syntaxFixProviderID = nil
            syntaxFixModel = ""
        case .custom(let id, let model):
            syntaxFixFollowsFast = false
            syntaxFixProviderID = id
            syntaxFixModel = model
        }
        switch policy.translationRoute {
        case .followFast:
            translationFollowsFast = true
            translationProviderID = nil
            translationModel = ""
        case .custom(let id, let model):
            translationFollowsFast = false
            translationProviderID = id
            translationModel = model
        }
    }

    private func persistRoutingChanges() {
        preferences.saveRoutingPolicy(routingPolicy)
        onCredentialsChanged()
    }

    private func setMessage(_ text: String?, tone: GlassStatusTone = .neutral) {
        message = text
        messageTone = tone
    }

    private func refreshProviderStates() {
        let snapshot = LiveProviderSnapshot(keys: store, preferences: preferences, customProviders: customProviders)
        providerStates = snapshot.providerStates()
    }

    func fetchModelsForCurrentProvider() async {
        guard let url = EndpointPolicy.validateURL(baseURL) else {
            setMessage("Base URL 无效，仅支持 http:// 或 https:// 地址。", tone: .negative)
            return
        }
        let enteredKey = draftKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveKey = !enteredKey.isEmpty ? enteredKey : ((try? store.load(provider: provider)) ?? "")
        let creds = LLMCredentials(
            provider: provider,
            wireProtocol: currentPreset.wireProtocol,
            apiKey: effectiveKey,
            baseURL: url,
            model: modelName.trimmingCharacters(in: .whitespacesAndNewlines),
            structuredOutputMode: structuredOutputMode,
            extraHeaders: registry?.extraHeaders(for: provider) ?? preferences.extraHeaders(for: provider)
        )
        let models: [String]
        if let registry {
            models = await registry.fetchModels(for: provider, overrideCredentials: creds)
            if let err = registry.lastError {
                setMessage(err, tone: .negative)
                return
            }
        } else {
            switch await probe.fetchModels(creds) {
            case .success(let res):
                models = res.models
                preferences.saveDiscoveredModels(models, for: provider)
            case .failure:
                setMessage("拉取模型列表失败，请检查地址与密钥。", tone: .negative)
                return
            }
        }
        discoveredModels = models
        if modelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let first = models.first {
            modelName = first
        }
        setMessage(models.isEmpty ? "端点未返回可用模型。" : "已拉取 \(models.count) 个可用模型。", tone: models.isEmpty ? .warning : .positive)
    }

    func testConnectionWithLatency() async {
        guard let url = EndpointPolicy.validateURL(baseURL) else {
            setMessage("Base URL 无效，仅支持 http:// 或 https:// 地址。", tone: .negative)
            return
        }
        let trimmedModel = modelName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedModel.isEmpty else {
            setMessage("请先填写模型名称后再测试连接。", tone: .warning)
            return
        }
        let enteredKey = draftKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveKey = !enteredKey.isEmpty ? enteredKey : ((try? store.load(provider: provider)) ?? "")
        let creds = LLMCredentials(
            provider: provider,
            wireProtocol: currentPreset.wireProtocol,
            apiKey: effectiveKey,
            baseURL: url,
            model: trimmedModel,
            structuredOutputMode: structuredOutputMode,
            extraHeaders: registry?.extraHeaders(for: provider) ?? preferences.extraHeaders(for: provider)
        )
        let result: ConnectionTestResult?
        if let registry {
            result = await registry.testConnection(for: provider, overrideCredentials: creds)
        } else {
            result = await probe.testConnection(creds)
        }
        guard let result else { return }
        status = result.status
        lastLatencyMs = result.status == .accepted ? result.latencyMs : nil
        lastCheckedAt = Timestamp.string()
        preferences.saveConnectivity(result.status, at: lastCheckedAt!, provider: provider)
        refreshProviderStates()
        if result.status == .accepted {
            let fallbackSuffix = result.usedMaxCompletionTokensFallback ? "（已自动适配 max_completion_tokens）" : ""
            setMessage("连接成功（延迟 \(result.latencyMs) ms）\(fallbackSuffix)。", tone: .positive)
        } else {
            setMessage(result.errorMessage ?? "连接测试失败。", tone: .negative)
        }
    }

    private func clearLocalKey(clearStoredConnectivity: Bool) {
        if clearStoredConnectivity {
            preferences.clearConnectivity(for: provider)
        }
        hasStoredKey = false
        maskedKey = ""
        if clearStoredConnectivity {
            status = .notChecked
            lastCheckedAt = nil
        }
        draftKey = ""
    }

    private static func probeTone(for status: ConnectivityStatus) -> GlassStatusTone {
        switch status {
        case .accepted: .positive
        case .rejected: .negative
        case .unreachable, .noModelsInstalled: .warning
        case .notChecked: .neutral
        }
    }

    private static func statusText(for state: ProviderState) -> String {
        if !state.hasKey && !state.allowsEmptyKey {
            return "尚未配置"
        }
        switch state.status {
        case .notChecked: return "尚未检查"
        case .accepted: return state.hasModelName ? "已连通" : "待选模型"
        case .noModelsInstalled: return "无可用模型"
        case .rejected: return "被拒绝"
        case .unreachable: return "联系不上"
        }
    }

    private static func statusTone(for state: ProviderState) -> GlassStatusTone {
        guard state.hasKey || state.allowsEmptyKey else { return .neutral }
        switch state.status {
        case .accepted: return state.hasModelName ? .positive : .warning
        case .rejected: return .negative
        case .unreachable, .noModelsInstalled: return .warning
        case .notChecked: return .neutral
        }
    }

    private static func probeFeedback(
        result: ConnectivityProbeResult,
        effectiveStatus: ConnectivityStatus,
        preset: ProviderPreset,
        model: String
    ) -> String {
        if effectiveStatus == .accepted {
            if result.modelDiscoverySupported && !result.discoveredModels.isEmpty {
                return "\(preset.displayName)（\(model)）连通成功，已发现 \(result.discoveredModels.count) 个可用模型。"
            }
            if !result.modelDiscoverySupported {
                return "\(preset.displayName)（\(model)）连通成功。该服务未提供模型列表接口，可直接使用推荐或手填模型。"
            }
            return "\(preset.displayName)（\(model)）连通成功，已可用于润色。"
        }
        switch result.failureKind {
        case .noModelsInstalled:
            return "\(preset.displayName) 本地服务已启动，但尚未检测到已安装模型，请先在本机拉取或加载模型（如 qwen2.5:1.5b）。"
        case .localServiceOffline:
            return "无法连接到本机服务，请确认 \(preset.displayName) 已启动并监听当前端口与地址。"
        case .authRejected:
            return "认证被拒绝（HTTP 401/403），请检查 API Key 权限或账户状态。"
        case .invalidURL:
            return "端点地址格式无效，请检查后重试。"
        case .unreachable:
            return "无法连接到该端点地址，请检查网络、代理或服务状态。"
        case nil:
            if effectiveStatus == .notChecked && model.isEmpty {
                return "服务已连通，但尚未填写模型 ID，请从推荐列表或手动输入模型名。"
            }
            return "尚未检查连通性。"
        }
    }
}
