import AppKit
import Foundation
import RefineCore
import RefineMacSystem
import RefineStorage

@MainActor
@Observable
final class AppBootstrap {
    private(set) var history: HistoryModel?
    private(set) var keys: KeySetupModel?
    private(set) var providerRegistry: ProviderRegistryModel?
    private(set) var panel: PanelController?
    private(set) var customRedactionLibrary: CustomRedactionLibraryModel?
    private(set) var styleLibrary: StyleLibraryModel?
    private(set) var voiceProfile: VoiceProfileModel?
    let candidatePreferences = CandidatePreferenceStore()
    let privacyPreferences = PrivacyPreferenceStore()
    let updateCoordinator = UpdateCoordinator()
    let remoteCatalog = RemoteCatalogModel()
    private(set) var launchError: String?
    private(set) var setupComplete = false
    private(set) var activeModelSummary: String?
    private(set) var lastCompletedPolishResult: String?
    private var settingsWindow: SettingsWindowController?
    private var historyWindow: HistoryWindowController?
    private var onboardingWindow: OnboardingWindowController?
    private var didDismissOnboardingThisSession = false
    private var didStart = false
    private var databaseManager: DatabaseManager?
    private var idleMaintenanceTask: Task<Void, Never>?
    private var reviewBadgePauseTask: Task<Void, Never>?
    weak var statusBar: StatusBarController?

    func refreshReviewBadge() {
        statusBar?.refreshReviewBadge()
    }

    @discardableResult
    func copyLastPolishResult() -> Bool {
        guard let text = lastCompletedPolishResult?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty
        else {
            return false
        }
        PasteboardClipboard().copy(text)
        return true
    }

    func pauseReviewBadgeOneHour() {
        candidatePreferences.update { prefs in
            prefs = ReviewBadgePausePolicy.pauseOneHour(preferences: prefs)
        }
        refreshReviewBadge()
        scheduleReviewBadgePauseRefreshIfNeeded()
    }

    func pauseReviewBadgeUntilTomorrow() {
        candidatePreferences.update { prefs in
            prefs = ReviewBadgePausePolicy.pauseUntilTomorrow(preferences: prefs)
        }
        refreshReviewBadge()
        scheduleReviewBadgePauseRefreshIfNeeded()
    }

    func resumeReviewBadge() {
        reviewBadgePauseTask?.cancel()
        reviewBadgePauseTask = nil
        candidatePreferences.update { prefs in
            prefs = ReviewBadgePausePolicy.resumed(preferences: prefs)
        }
        refreshReviewBadge()
    }

    func scheduleReviewBadgePauseRefreshIfNeeded() {
        reviewBadgePauseTask?.cancel()
        reviewBadgePauseTask = nil
        let now = Date()
        guard let until = ReviewBadgePausePolicy.pausedUntilDate(
            from: candidatePreferences.preferences,
            now: now
        ) else {
            candidatePreferences.update { prefs in
                prefs = ReviewBadgePausePolicy.clearIfExpired(preferences: prefs, now: now)
            }
            refreshReviewBadge()
            return
        }
        let delaySeconds = max(1, until.timeIntervalSince(now))
        reviewBadgePauseTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .seconds(delaySeconds))
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.candidatePreferences.update { prefs in
                prefs = ReviewBadgePausePolicy.clearIfExpired(preferences: prefs)
            }
            self.refreshReviewBadge()
        }
    }

    func start() {
        guard !didStart else { return }
        didStart = true
        do {
            let database = try DatabaseManager.live()
            self.databaseManager = database
            let records = GRDBPolishRecordRepository(pool: database.pool)
            let knowledge = GRDBKnowledgePointRepository(pool: database.pool)
            let conceptRepo = GRDBKnowledgeConceptRepository(pool: database.pool)
            let customRulesRepo = GRDBCustomRedactionRuleRepository(pool: database.pool)
            let customStylesRepo = GRDBPolishStyleRepository(pool: database.pool)
            let voiceProfileRepo = GRDBUserVoiceProfileRepository(pool: database.pool)
            let usageEventsRepo = GRDBUsageEventRepository(pool: database.pool)
            let translationRecordsRepo = GRDBTranslationRecordRepository(pool: database.pool)
            let savedExpressionsRepo = GRDBSavedExpressionRepository(pool: database.pool)
            let diagnosisRepo = GRDBReadWriteDiagnosisRepository(pool: database.pool)
            let reviewCardsRepo = GRDBReviewCardRepository(pool: database.pool)
            let customPricesRepo = GRDBCustomModelPriceRepository(pool: database.pool)
            let customProvidersRepo = GRDBCustomProviderRepository(pool: database.pool)
            let redactionLibrary = CustomRedactionLibraryModel(
                repository: customRulesRepo,
                privacyPreferences: privacyPreferences
            )
            self.customRedactionLibrary = redactionLibrary
            let keys = KeychainService()
            let preferences = UserDefaultsProviderPreferences()
            let registry = ProviderRegistryModel(
                repository: customProvidersRepo,
                keys: keys,
                preferences: preferences
            )
            self.providerRegistry = registry
            let capabilityCache = UserDefaultsStructuredOutputCapabilityCache()
            let credentials = LiveCredentials(keys: keys, preferences: preferences, customProviders: customProvidersRepo)
            let loadFastLoopCredentials: @Sendable () -> LLMCredentials? = {
                let snapshot = LiveProviderSnapshot(keys: keys, preferences: preferences, customProviders: customProvidersRepo)
                let states = snapshot.providerStates()
                let policy = preferences.routingPolicy()
                guard let fast = ProviderSelection.resolveFast(policy: policy, states: states) else {
                    return nil
                }
                return try? credentials.credentials(for: fast.providerID, modelOverride: fast.modelOverride)
            }
            let styles = StyleLibraryModel(
                repository: customStylesRepo,
                quotaPolicy: .localDefault,
                fastCredentialsProvider: loadFastLoopCredentials
            )
            self.styleLibrary = styles
            let loadSlowLoopCredentials: @Sendable () -> LLMCredentials? = {
                let snapshot = LiveProviderSnapshot(keys: keys, preferences: preferences, customProviders: customProvidersRepo)
                let states = snapshot.providerStates()
                let policy = preferences.routingPolicy()
                if ProviderSelection.isSlowLoopDisabled(policy: policy) {
                    return nil
                }
                let fast = ProviderSelection.resolveFast(policy: policy, states: states)
                guard let slow = ProviderSelection.resolveSlow(
                    policy: policy,
                    fastTarget: fast,
                    states: states
                ) else {
                    return nil
                }
                return try? credentials.credentials(for: slow.providerID, modelOverride: slow.modelOverride)
            }
            let resolveVoiceTarget: @Sendable () -> ResolvedRouteTarget? = {
                let snapshot = LiveProviderSnapshot(keys: keys, preferences: preferences, customProviders: customProvidersRepo)
                let states = snapshot.providerStates()
                let policy = preferences.routingPolicy()
                let fast = ProviderSelection.resolveFast(policy: policy, states: states)
                return ProviderSelection.resolveVoiceSynthesis(policy: policy, fastTarget: fast, states: states)
            }
            let loadVoiceSynthesisCredentials: @Sendable () -> VoiceSynthesisCredentials? = {
                guard let target = resolveVoiceTarget(),
                      let resolvedCredentials = try? credentials.credentials(
                        for: target.providerID,
                        modelOverride: target.modelOverride
                      )
                else {
                    return nil
                }
                let isLocal = ProviderCatalog.preset(for: target.providerID)?.category == .local
                return VoiceSynthesisCredentials(credentials: resolvedCredentials, isLocalLightweight: isLocal)
            }
            let voiceSynthesizer = SynthesizeUserVoiceProfile(
                repository: voiceProfileRepo,
                client: VoiceProfileSynthesizerClient(capabilityCache: capabilityCache),
                loadCredentials: loadVoiceSynthesisCredentials
            )
            let voiceConsolidator = ConsolidateVoiceTraits(
                repository: voiceProfileRepo,
                client: VoiceProfileSynthesizerClient(capabilityCache: capabilityCache),
                synthesizer: voiceSynthesizer,
                usageEvents: usageEventsRepo,
                loadCredentials: loadVoiceSynthesisCredentials
            )
            let voiceProfile = VoiceProfileModel(
                repository: voiceProfileRepo,
                synthesizer: voiceSynthesizer,
                consolidator: voiceConsolidator,
                privacyPreferences: privacyPreferences,
                compiledCustomRules: { [weak redactionLibrary] in
                    redactionLibrary?.compiledRules ?? .empty
                },
                isLocalModelActiveProvider: {
                    guard let target = resolveVoiceTarget() else { return false }
                    return ProviderCatalog.preset(for: target.providerID)?.category == .local
                }
            )
            self.voiceProfile = voiceProfile
            let extractor = ExtractKnowledge(
                records: records,
                client: SlowLoopClient(capabilityCache: capabilityCache),
                usageEvents: usageEventsRepo,
                concepts: conceptRepo,
                loadCredentials: loadSlowLoopCredentials
            )
            let archiveConsolidator = ConsolidateKnowledgeArchive(
                records: records,
                points: knowledge,
                concepts: conceptRepo,
                client: KnowledgeConsolidationClient(capabilityCache: capabilityCache),
                extractKnowledge: extractor,
                usageEvents: usageEventsRepo,
                loadCredentials: loadSlowLoopCredentials,
                isSlowLoopDisabled: {
                    ProviderSelection.isSlowLoopDisabled(policy: preferences.routingPolicy())
                }
            )
            let learning = LearningCoordinator(
                extract: extractor,
                records: records,
                onStateChanged: { [weak self] in
                    self?.history?.reload()
                    self?.keys?.refreshCapabilityStatus()
                }
            )
            let staleCutoff = Timestamp.string(for: Date().addingTimeInterval(-600))
            let startupTask = Task {
                try? await records.failStaleExtractions(olderThan: staleCutoff, at: Timestamp.string())
                await NoOpSyncEngine().start()
            }
            history = HistoryModel(
                repository: records,
                knowledge: knowledge,
                concepts: conceptRepo,
                consolidator: archiveConsolidator,
                usageEvents: usageEventsRepo,
                translationRecords: translationRecordsRepo,
                savedExpressions: savedExpressionsRepo,
                diagnosisRepository: diagnosisRepo,
                reviewCards: reviewCardsRepo,
                customPrices: customPricesRepo,
                remotePricingProvider: { [weak self] in
                    self?.remoteCatalog.pricingCatalog
                },
                candidatePreferences: candidatePreferences,
                reviewAssistClient: ReviewAssistClient(
                    capabilityCache: capabilityCache,
                    usageEvents: usageEventsRepo
                ),
                loadReviewAssistCredentials: loadSlowLoopCredentials,
                redactionPreferencesProvider: { [weak self] in
                    self?.privacyPreferences.preferences ?? .default
                },
                customRulesProvider: { [weak redactionLibrary] in
                    redactionLibrary?.compiledRules ?? .empty
                },
                styleNamesProvider: { [weak styles] in
                    let all = styles?.catalog.orderedStyles ?? ResolvedStyleCatalog.defaultCatalog.orderedStyles
                    return Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0.name) })
                },
                prepareBeforeFirstLoad: {
                    await startupTask.value
                },
                onRetryExtraction: { record, onFinished in
                    learning.retry(record: record, onFinished: onFinished)
                },
                onReextractBilingual: { record, onFinished in
                    learning.reextractBilingual(record: record, onFinished: onFinished)
                }
            )
            let keyModel = KeySetupModel(
                store: keys,
                preferences: preferences,
                capabilityCache: capabilityCache,
                registry: registry,
                customProviders: customProvidersRepo
            )
            registry.onRegistryChanged = { [weak keyModel, weak self] in
                keyModel?.syncFromRegistry()
                self?.refreshSetupState()
            }
            keyModel.onCredentialsChanged = { [weak self] in
                self?.refreshSetupState()
            }
            self.keys = keyModel
            refreshSetupState()
            panel = PanelController(
                model: PolishPanelModel(
                    records: records,
                    usageEvents: usageEventsRepo,
                    translationRecords: translationRecordsRepo,
                    savedExpressions: savedExpressionsRepo,
                    credentials: credentials,
                    providers: LiveProviderSnapshot(keys: keys, preferences: preferences, customProviders: customProvidersRepo),
                    replacer: TextReplacementService(),
                    preferenceStore: candidatePreferences,
                    privacyPreferenceStore: privacyPreferences,
                    styleCatalogProvider: { [weak styles] in
                        styles?.catalog ?? .defaultCatalog
                    },
                    voiceProfileSummaryProvider: { [weak voiceProfile] in
                        voiceProfile?.effectiveSummaryForFastLoop
                    },
                    routingPolicyProvider: {
                        preferences.routingPolicy()
                    },
                    slowCredentialsProvider: loadSlowLoopCredentials,
                    compiledCustomRules: { [weak redactionLibrary] in
                        redactionLibrary?.compiledRules ?? .empty
                    },
                    externalPIIDetector: { text, prefs in
                        OnDevicePIIRecognizer().detect(in: text, preferences: prefs)
                    },
                    copyText: { text in
                        PasteboardClipboard().copy(text)
                    },
                    onAdopted: { [weak self] record, _ in
                        if let polished = record.polishedText,
                           !polished.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            self?.lastCompletedPolishResult = polished
                        }
                        self?.history?.reload()
                        self?.voiceProfile?.onPolishAdopted()
                        if record.extractionState == ExtractionState.running {
                            learning.start(record: record)
                        }
                    }
                ),
                onOpenSettings: { [weak self] in self?.openSettings() }
            )
            let panel = panel
            HotkeyManager.onPolish {
                Task { @MainActor in
                    await panel?.recapture()
                }
            }
            HotkeyManager.onSyntaxFix {
                Task { @MainActor in
                    await panel?.recapture(preferSyntaxFix: true)
                }
            }
            HotkeyManager.onTranslate {
                Task { @MainActor in
                    await panel?.recaptureForTranslation()
                }
            }
            // Defer non-critical reloads and network checks until after first launch frame settles.
            Task(priority: .utility) { @MainActor [weak self] in
                await Task.yield()
                guard let self else { return }
                self.customRedactionLibrary?.reload()
                self.styleLibrary?.reload()
                self.voiceProfile?.reload()
                self.history?.refreshReviewDueCount()
                self.scheduleReviewBadgePauseRefreshIfNeeded()
                self.updateCoordinator.scheduleBackgroundChecks()
                await self.remoteCatalog.refresh(manual: false)
            }
        } catch {
            launchError = userMessage(for: error)
        }
    }

    /// Brings up the single-instance History & Review Archive window.
    func openHistory(section: HistorySection? = nil) {
        cancelIdleMaintenance()
        if let section {
            history?.section = section
        }
        if historyWindow == nil {
            historyWindow = HistoryWindowController(bootstrap: self)
        }
        historyWindow?.show()
    }

    /// Brings up the Settings window (where LLM providers, endpoints, models, and API keys live).
    func openSettings(tab: SettingsTab? = nil, highlightItemID: String? = nil) {
        cancelIdleMaintenance()
        if settingsWindow == nil {
            settingsWindow = SettingsWindowController(bootstrap: self)
        }
        settingsWindow?.show(tab: tab, highlightItemID: highlightItemID)
    }

    /// Called when the app has no normal visible windows; runs a gentle passive WAL checkpoint after 30 s idle.
    func notifyEnteredIdleWindowState() {
        idleMaintenanceTask?.cancel()
        guard let database = databaseManager else { return }
        idleMaintenanceTask = Task.detached(priority: .utility) {
            do {
                try await Task.sleep(for: .seconds(30))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            _ = await database.checkpointPassive()
        }
    }

    func cancelIdleMaintenance() {
        idleMaintenanceTask?.cancel()
        idleMaintenanceTask = nil
    }

    func presentOnboardingIfNeededOnLaunch() {
        refreshSetupState()
        let readiness = OnboardingReadiness(
            accessibilityGranted: AccessibilityPermission.isTrusted(),
            modelConfigured: setupComplete,
            completedPreviously: UserDefaults.standard.bool(forKey: OnboardingWizardModel.completedDefaultsKey)
        )
        let decision = OnboardingWizardPolicy.evaluateLaunch(readiness)
        if decision.shouldMarkCompletedSilently {
            UserDefaults.standard.set(true, forKey: OnboardingWizardModel.completedDefaultsKey)
            return
        }
        guard decision.shouldAutoPresent, !didDismissOnboardingThisSession else { return }
        openOnboardingWizard(manual: false, initialStep: decision.initialStep)
    }

    func openOnboardingWizard(manual: Bool, initialStep: OnboardingStep? = nil) {
        if manual {
            didDismissOnboardingThisSession = false
        }
        let step: OnboardingStep = {
            if let initialStep { return initialStep }
            let decision = OnboardingWizardPolicy.evaluateLaunch(
                OnboardingReadiness(
                    accessibilityGranted: AccessibilityPermission.isTrusted(),
                    modelConfigured: setupComplete,
                    completedPreviously: false
                )
            )
            return decision.initialStep
        }()

        let wizardModel = OnboardingWizardModel(
            initialStep: step,
            keys: KeychainService(),
            preferences: UserDefaultsProviderPreferences(),
            onOpenAdvancedSettings: { [weak self] in
                self?.openSettings(tab: .models)
            },
            onCredentialsSaved: { [weak self] in
                self?.keys?.syncFromRegistry()
                self?.refreshSetupState()
            },
            onCompleted: { [weak self] in
                self?.refreshSetupState()
            },
            onDismiss: { [weak self] in
                self?.didDismissOnboardingThisSession = true
                let controller = self?.onboardingWindow
                self?.onboardingWindow = nil
                controller?.close()
            }
        )
        let controller = OnboardingWindowController(model: wizardModel)
        onboardingWindow = controller
        controller.show()
    }

    func openPrivacySettings(openLibrary: Bool = false, prefillPattern: String? = nil) {
        if settingsWindow == nil {
            settingsWindow = SettingsWindowController(bootstrap: self)
        }
        settingsWindow?.show(tab: .privacy)
        if openLibrary {
            customRedactionLibrary?.openLibrary(prefillPattern: prefillPattern)
        }
    }

    func refreshSetupState() {
        let preferences = UserDefaultsProviderPreferences()
        let store = KeychainService()
        let snapshot = LiveProviderSnapshot(keys: store, preferences: preferences)
        let states = snapshot.providerStates()
        let policy = preferences.routingPolicy()
        guard let fast = ProviderSelection.resolveFast(policy: policy, states: states) else {
            activeModelSummary = nil
            setupComplete = false
            return
        }
        let fastModel = fast.modelOverride ?? preferences.model(for: fast.providerID)
        guard let baseSummary = GuideStatus.summary(
            providerName: fast.providerID.displayName,
            modelName: fastModel
        ) else {
            activeModelSummary = nil
            setupComplete = false
            return
        }
        if !policy.isHybridEnabled {
            activeModelSummary = baseSummary
        } else if ProviderSelection.isSlowLoopDisabled(policy: policy) {
            activeModelSummary = "\(baseSummary)（提炼已关闭）"
        } else if case .custom = policy.slowLoopRoute {
            if let slow = ProviderSelection.resolveSlow(policy: policy, fastTarget: fast, states: states) {
                activeModelSummary = "\(baseSummary) / 提炼：\(slow.providerID.displayName)"
            } else {
                activeModelSummary = "\(baseSummary)（提炼未就绪）"
            }
        } else {
            activeModelSummary = baseSummary
        }
        setupComplete = true
    }
}

@MainActor
final class LearningCoordinator {
    private let extract: ExtractKnowledge
    private let records: any PolishRecordRepository
    private let onStateChanged: @MainActor @Sendable () -> Void

    init(
        extract: ExtractKnowledge,
        records: any PolishRecordRepository,
        onStateChanged: @escaping @MainActor @Sendable () -> Void
    ) {
        self.extract = extract
        self.records = records
        self.onStateChanged = onStateChanged
    }

    func start(record: PolishRecord) {
        let extract = extract
        let onStateChanged = onStateChanged
        Task.detached(priority: .utility) {
            await extract.execute(record: record)
            await MainActor.run {
                onStateChanged()
            }
        }
    }

    func retry(record: PolishRecord, onFinished: @escaping @MainActor @Sendable () -> Void) {
        let extract = extract
        let records = records
        let onStateChanged = onStateChanged
        Task.detached(priority: .utility) {
            let claimed = (try? await records.claimRetry(id: record.id, at: Timestamp.string())) ?? false
            guard claimed else {
                await MainActor.run {
                    onStateChanged()
                    onFinished()
                }
                return
            }
            await MainActor.run {
                onStateChanged()
            }
            await extract.execute(record: record)
            await MainActor.run {
                onStateChanged()
                onFinished()
            }
        }
    }

    func reextractBilingual(
        record: PolishRecord,
        onFinished: @escaping @MainActor @Sendable (ExtractionFailure?) -> Void
    ) {
        let extract = extract
        let onStateChanged = onStateChanged
        Task.detached(priority: .utility) {
            let failure = await extract.reextractBilingual(record: record)
            await MainActor.run {
                if failure == nil {
                    onStateChanged()
                }
                onFinished(failure)
            }
        }
    }
}
