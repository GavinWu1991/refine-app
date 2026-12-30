import Foundation
import RefineCore
import RefineMacSystem

enum PanelMode: String, Sendable, Equatable, CaseIterable {
    case polish
    case translate
}

enum TranslationPhase: Equatable {
    case idle
    case streaming
    case completed
    case oversized
    case failed(String)
}

enum RichPreviewDisplayMode: String, Sendable, Equatable, CaseIterable {
    case formatted
    case diff

    var title: String {
        switch self {
        case .formatted: return "排版预览"
        case .diff: return "词级 Diff"
        }
    }
}

struct RichPolishSessionState {
    var originalDocument: RichDocumentIR
    var assetContextID: String
    var previewMode: RichPreviewDisplayMode = .formatted
    var integrityResultByStyleID: [String: RichIntegrityResult] = [:]
    var editableDocumentByStyleID: [String: RichDocumentIR] = [:]
    var isInlineEditing: Bool = false
    var pendingAttachmentDeleteID: String?
    var zoomedAttachmentID: String?
    var redactedOriginalDocument: RichDocumentIR?
    var redactionMap: SessionRedactionMap = .empty
    var encodedOutboundMarkup: String?
}

/// What the panel is showing right now, apart from the per-style tab sessions.
enum PanelPhase: Equatable {
    /// Nothing started yet (draft mode, or a draft waiting for the user to press 润色).
    case idle
    /// A polish session is active (streaming or holding cached results).
    case running
    /// No provider has a usable key, so no session can start.
    case noProvider
    /// The captured selection was truncated; it must not be polished as if it were the whole text.
    case partialPreview
}

struct TabUsageReadout: Equatable {
    var durationMs: Int
    var ttftMs: Int?
    var totalTokens: Int
    var isEstimated: Bool

    var formattedText: String {
        let durationText = durationMs < 1000
            ? "\(durationMs)ms"
            : String(format: "%.2fs", Double(durationMs) / 1000.0)
        var parts: [String] = [durationText]
        if let ttftMs {
            parts.append("首字 \(ttftMs)ms")
        }
        let tokenPrefix = isEstimated ? "~" : ""
        parts.append("\(tokenPrefix)\(totalTokens) tok")
        return parts.joined(separator: " · ")
    }
}

private struct ActiveTabTelemetry {
    let eventID: String
    let requestID: String
    let idempotencyKey: String
    let styleID: String
    let attempt: Int
    let credentials: LLMCredentials
    let promptText: String
    let startedAt: Date
    var firstDeltaAt: Date?
    var receivedText: String = ""
    var reportedUsage: LLMTokenUsage?
}

@MainActor
@Observable
final class PolishPanelModel {
    /// The text shown in the editor and sent for polishing. In draft mode the user types here.
    var sourceText = ""
    private var polishDisplayMode: RedactionDisplayMode {
        privacyPreferenceStore.preferences.polishTextDisplay
    }

    var redactionShieldIsOn: Bool {
        privacyPreferenceStore.preferences.isEnabled
    }

    var redactionShieldHelp: String {
        guard redactionShieldIsOn else {
            return PanelChromeCopy.shieldOff
        }
        let count = sessionRedaction?.totalRedactedCount ?? 0
        if count == 0 {
            return PanelChromeCopy.shieldOnClear
        }
        return PanelChromeCopy.shieldOnHits(count)
    }
    private(set) var phase: PanelPhase = .idle
    private(set) var panelMode: PanelMode = .polish
    private(set) var translationPhase: TranslationPhase = .idle
    private(set) var translationResult: TranslationResult?
    private(set) var translationInputKind: TranslationInputKind = .wordOrPhrase
    private(set) var translationDirection: TranslationDirection = .toChinese
    private(set) var translationUsageReadout: TabUsageReadout?
    private(set) var translationItemCopiedID: String?
    private(set) var translationLookupCount: Int = 0
    private(set) var isTranslationMeaningSaved = false
    private(set) var savedTranslationItemIDs: Set<String> = []
    private var lastSavedTranslationRecordID: String?
    private var lastTranslationCredentials: LLMCredentials?
    private var translationTask: Task<Void, Never>?
    private var translationToken: UUID?
    private(set) var coordinator = StyleSessionCoordinatorState()
    private(set) var openingChoice: OpeningStyleChoice?
    private var forceRewriteStyleID: String?
    private var skipGates: [String: SkipStreamGate] = [:]
    private var skipEligibleStyleIDs: Set<String> = []
    private var promptVersionByStyleID: [String: String] = [:]
    private(set) var diffMode: DiffDisplayMode = CandidatePreferences.default.diffMode
    private(set) var anchor: CandidateAnchorKind = .pointer(x: 0, y: 0)
    private(set) var isExpanded = false
    private(set) var provider: ModelProvider?
    private(set) var origin: PolishSessionOrigin = .selection
    private(set) var message: String?
    /// Shown when a grammar check found nothing to change. The primary action stays disabled.
    private(set) var syntaxFixCleanNotice = false
    private var syntaxFixSummaries: [String: SyntaxFixSummary] = [:]
    private var credentialsByStyleID: [String: LLMCredentials] = [:]
    private(set) var appName: String?
    private(set) var bundleID: String?
    private(set) var isDraft = true
    private(set) var isPartialPreview = false
    private(set) var accessibilityTrusted = AccessibilityPermission.isTrusted()
    /// Current session ID. Events for any other session are dropped.
    private(set) var sessionID: UUID?

    private let preferenceStore: CandidatePreferenceStore
    private let privacyPreferenceStore: PrivacyPreferenceStore
    private let compiledCustomRules: @MainActor () -> CompiledCustomRules
    private let externalPIIDetector: @Sendable (String, RedactionPreferences) -> [ExternalRedactionSpan]
    private let styleCatalogProvider: @MainActor () -> ResolvedStyleCatalog
    private let voiceProfileSummaryProvider: @MainActor () -> String?
    private let redactionEngine = RedactionEngine()

    /// Active in-memory redaction state for the current session; destroyed immediately on cancel/dismiss/adopt.
    private(set) var sessionRedaction: RedactionResult?
    private(set) var richSession: RichPolishSessionState?
    private var streamingDisplayBuffers: [String: RedactionStreamDisplayBuffer] = [:]
    private var streamingDisplay: [String: RedactionDisplayText] = [:]
    private(set) var missingPlaceholdersByStyleID: [String: [String]] = [:]

    private var activeTelemetryByStyleID: [String: ActiveTabTelemetry] = [:]
    private(set) var tabUsageReadouts: [String: TabUsageReadout] = [:]
    private var usageEventIDsByStyleID: [String: String] = [:]
    private var didRecordKeycapHintThisSession = false
    private(set) var lastReplacementFailure: ReplacementFailure?

    var selectedTabUsageReadoutText: String? {
        tabUsageReadouts[selectedStyleID]?.formattedText
    }

    var orderedStyles: [PolishStyle] {
        coordinator.catalog.orderedStyles
    }

    var quickStyles: [PolishStyle] {
        coordinator.catalog.quickStyles
    }

    var quickLimit: Int {
        coordinator.catalog.policy.quickCandidateLimit
    }

    var visibleStyles: [PolishStyle] {
        coordinator.visibleStyles
    }

    var selectedStyleID: String {
        coordinator.selectedStyleID
    }

    var selectedTab: StyleTabSession {
        coordinator.selectedTab
    }

    var tabStatuses: [String: StyleTabStatus] {
        coordinator.tabsByStyleID.mapValues(\.status)
    }

    var hasRedactions: Bool {
        sessionRedaction?.hasRedactions ?? false
    }

    var totalRedactedCount: Int {
        sessionRedaction?.totalRedactedCount ?? 0
    }

    var redactionCategoryCounts: [RedactionCategorySummary] {
        sessionRedaction?.categoryCounts ?? []
    }

    var sourceDisplay: RedactionDisplayText {
        guard let redaction = sessionRedaction, redaction.hasRedactions else {
            return RedactionDisplayText(text: sourceText, markUTF16Ranges: [])
        }
        return redactionEngine.displayText(
            from: redaction.redactedText,
            using: redaction.map,
            mode: polishDisplayMode
        )
    }

    var maskedSourcePreview: String {
        sourceDisplay.text
    }

    func candidateDisplay(for tab: StyleTabSession) -> RedactionDisplayText {
        if tab.status == .skipped {
            return sourceDisplay
        }
        guard let redaction = sessionRedaction, redaction.hasRedactions else {
            return RedactionDisplayText(text: tab.text, markUTF16Ranges: [])
        }
        if tab.status == .streaming {
            return streamingDisplay[tab.id] ?? .empty
        }
        return redactionEngine.displayText(from: tab.text, using: redaction.map, mode: polishDisplayMode)
    }

    func displayText(for tab: StyleTabSession) -> String {
        candidateDisplay(for: tab).text
    }

    func missingPlaceholders(for styleID: String) -> [String] {
        missingPlaceholdersByStyleID[styleID] ?? []
    }

    var hasMissingPlaceholdersForSelectedStyle: Bool {
        !missingPlaceholders(for: selectedStyleID).isEmpty
    }

    var preferences: CandidatePreferences {
        preferenceStore.preferences
    }

    var hasNonEmptyDraft: Bool {
        origin == .draft && !sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func warmupTranslationBaseURL() -> URL? {
        let policy = routingPolicyProvider()
        let states = providers.providerStates()
        let fast = ProviderSelection.resolveFast(policy: policy, states: states)
        switch ProviderSelection.resolveTranslation(policy: policy, fastTarget: fast, states: states) {
        case .ready(let target):
            return (try? credentials.credentials(for: target.providerID, modelOverride: target.modelOverride))?.baseURL
        case .unavailable, .noProvider:
            return nil
        }
    }

    /// Base URL for a connection warmup, or nil when this entry has no usable provider.
    func warmupBaseURL(preferSyntaxFix: Bool) -> URL? {
        let policy = routingPolicyProvider()
        let states = providers.providerStates()
        let target: ResolvedRouteTarget?
        if preferSyntaxFix {
            switch ProviderSelection.resolveSyntaxFix(policy: policy, states: states) {
            case .ready(let ready):
                target = ready
            case .unavailable, .noProvider:
                return nil
            }
        } else {
            target = ProviderSelection.resolveFast(policy: policy, states: states)
        }
        guard let target,
              let ready = try? credentials.credentials(
                  for: target.providerID,
                  modelOverride: target.modelOverride
              )
        else {
            return nil
        }
        return ready.baseURL
    }

    var primaryActionCopies: Bool {
        origin == .draft ? true : preferences.returnCopies
    }

    var selectedSyntaxFixSummary: SyntaxFixSummary? {
        guard selectedStyleID == PolishStyleID.syntaxFix else { return nil }
        return syntaxFixSummaries[selectedStyleID]
    }

    var recommendationBadgeText: String? {
        guard let openingChoice, openingChoice.showsRecommendation, selectedStyleID == openingChoice.styleID else {
            return nil
        }
        let captured = appName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let app: String
        if let captured, !captured.isEmpty {
            app = captured
        } else if let scene = openingChoice.sceneDisplayName?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !scene.isEmpty {
            app = scene
        } else {
            app = "这个应用"
        }
        let styleName = coordinator.catalog.style(for: openingChoice.styleID)?.name ?? "推荐"
        return "\(app) · 推荐 \(styleName)"
    }

    var compactStatusSummary: CompactStatusSummary {
        CompactStatusSummaryBuilder.build(
            recommendationBadgeText: recommendationBadgeText,
            isSyntaxFix: selectedStyleID == PolishStyleID.syntaxFix,
            richLockedBadgeText: richLockedBadgeText,
            redactionCount: hasRedactions ? totalRedactedCount : 0
        )
    }

    var shouldShowCompactKeycapHint: Bool {
        !isExpanded
            && panelMode == .polish
            && phase == .running
            && OnboardingKeycapHintPolicy.shouldShow(preferences: preferenceStore.preferences)
    }

    func recordCompactKeycapHintShownIfNeeded() {
        guard !didRecordKeycapHintThisSession, shouldShowCompactKeycapHint else { return }
        didRecordKeycapHintThisSession = true
        preferenceStore.update { prefs in
            prefs = OnboardingKeycapHintPolicy.recordingShown(preferences: prefs)
        }
    }

    func dismissCompactKeycapHint() {
        didRecordKeycapHintThisSession = true
        preferenceStore.update { prefs in
            prefs = OnboardingKeycapHintPolicy.dismissing(preferences: prefs)
        }
    }

    var activeErrorRecovery: PanelErrorRecovery? {
        if phase == .noProvider {
            return PanelErrorRecoveryResolver.resolveNoProvider()
        }
        if let lastReplacementFailure {
            return PanelErrorRecoveryResolver.resolveReplacementFailure(lastReplacementFailure)
        }
        if case .failed(let failure) = selectedTab.status {
            return PanelErrorRecoveryResolver.resolve(
                polishFailure: failure,
                fallbackTarget: availableFallbackTarget()
            )
        }
        return nil
    }

    private func availableFallbackTarget() -> FallbackModelTarget? {
        let currentID = activeCredentials?.provider
        let states = providers.providerStates()
        let candidates = states.filter { state in
            state.isUsable
                && state.provider != currentID
                && (try? credentials.credentials(for: state.provider, modelOverride: nil)) != nil
        }
        if let local = candidates.first(where: { $0.category == .local }) {
            return FallbackModelTarget(providerID: local.provider.rawValue, displayName: local.provider.displayName)
        }
        if let first = candidates.first {
            return FallbackModelTarget(providerID: first.provider.rawValue, displayName: first.provider.displayName)
        }
        return nil
    }

    func retrySelectedStyle() {
        lastReplacementFailure = nil
        message = nil
        retry(selectedStyleID)
    }

    func switchToFallbackModelAndRetry(providerID: String) {
        let presetID = ProviderPresetID(rawValue: providerID)
        guard let fallbackCreds = try? credentials.credentials(for: presetID, modelOverride: nil) else {
            message = "备用模型当前不可用，请检查模型设置。"
            return
        }
        lastReplacementFailure = nil
        message = nil
        activeCredentials = fallbackCreds
        provider = fallbackCreds.provider
        retry(selectedStyleID)
    }

    func copySelectedResultKeepingPanelOpen() {
        let rawBody = selectedTab.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawBody.isEmpty else { return }
        let finalText: String
        if let redaction = sessionRedaction, redaction.hasRedactions {
            switch redactionEngine.restore(rawBody, using: redaction.map) {
            case .restored(let restored):
                finalText = restored
            case .incompletePlaceholders:
                finalText = redactionEngine.maskedDisplayText(from: rawBody, using: redaction.map)
            }
        } else {
            finalText = rawBody
        }
        copyText(finalText)
        lastReplacementFailure = nil
        message = "✓ 已复制结果（面板保留打开）"
    }

    var hidesPrimaryAdopt: Bool {
        if selectedTab.status == .skipped { return true }
        guard selectedStyleID == PolishStyleID.syntaxFix else { return false }
        if syntaxFixCleanNotice { return true }
        if let summary = syntaxFixSummaries[selectedStyleID], !summary.hasChanges { return true }
        return false
    }

    static let syntaxFixCleanMessage = "✓ 未发现语法或拼写错误"
    static let syntaxFixHeavyEditMessage = "改动较多，建议核对"

    var primaryActionTitle: String {
        primaryActionCopies ? "复制" : "替换"
    }

    var secondaryActionTitle: String {
        primaryActionCopies ? "替换" : "复制"
    }

    /// Set by `PanelController`; runs after a successful adoption & DB write so the panel closes
    /// and shows the micro toast before slow-loop extraction starts.
    var onAdoptedDismiss: @MainActor (MicroToastMessage, CandidateAnchorKind) -> Void = { _, _ in }

    /// Set by `PanelController`; called when `isExpanded` toggles so the single panel resizes in place.
    var onLayoutChanged: @MainActor (Bool) -> Void = { _ in }

    /// Set by `PanelController`; called when compact body text changes so the panel resizes dynamically.
    var onCompactContentChanged: @MainActor (String, Bool) -> Void = { _, _ in }

    private let records: any PolishRecordRepository
    private let usageEvents: (any UsageEventRepository)?
    private let translationRecords: (any TranslationRecordRepository)?
    private let savedExpressions: (any SavedExpressionRepository)?
    private let credentials: any ModelCredentialProviding
    private let providers: any ProviderSnapshotProviding
    private let routingPolicyProvider: @Sendable () -> ModelRoutingPolicy
    private let slowCredentialsProvider: @Sendable () -> LLMCredentials?
    private let runner = PolishSessionRunner()
    private let replacer: any TextReplacing
    private let clientFactory: @Sendable (ProviderProtocol) -> any PolishStreaming
    private let clearAnchor: @MainActor () -> Void
    private let copyText: @MainActor (String) -> Void
    private let onAdopted: @MainActor (PolishRecord, LLMCredentials) -> Void

    /// Credentials used by the current session, reused by single-tab retries, lazy tabs, and adoption records.
    private var activeCredentials: LLMCredentials?
    /// Frozen source text for the active session, so edits to `sourceText` mid-stream do not skew diffs or retries.
    private var sessionSourceText = ""
    private var styleStreamTasks: [String: (token: UUID, task: Task<Void, Never>)] = [:]
    private var pendingEvents: [StyleSessionEvent] = []
    /// Styles that have already painted a non-whitespace delta in the current attempt.
    private var hasShownVisibleText: Set<String> = []
    private var flushTask: Task<Void, Never>?
    private var preflightTask: Task<Void, Never>?
    private var adoptTask: Task<Void, Never>?
    private var activeAdoptToken: UUID?

    /// The selection exactly as captured. Used to frame the replacement and to detect changes.
    private var capturedText = ""
    private var anchorID: String?
    private var captureRoute: CaptureRoute = .unavailable

    init(
        records: any PolishRecordRepository,
        usageEvents: (any UsageEventRepository)? = nil,
        translationRecords: (any TranslationRecordRepository)? = nil,
        savedExpressions: (any SavedExpressionRepository)? = nil,
        credentials: any ModelCredentialProviding,
        providers: any ProviderSnapshotProviding,
        replacer: any TextReplacing,
        preferenceStore: CandidatePreferenceStore = CandidatePreferenceStore(),
        privacyPreferenceStore: PrivacyPreferenceStore = PrivacyPreferenceStore(),
        styleCatalogProvider: @escaping @MainActor () -> ResolvedStyleCatalog = { .defaultCatalog },
        voiceProfileSummaryProvider: @escaping @MainActor () -> String? = { nil },
        routingPolicyProvider: @escaping @Sendable () -> ModelRoutingPolicy = { ModelRoutingPolicy() },
        slowCredentialsProvider: @escaping @Sendable () -> LLMCredentials? = { nil },
        compiledCustomRules: @escaping @MainActor () -> CompiledCustomRules = { .empty },
        externalPIIDetector: @escaping @Sendable (String, RedactionPreferences) -> [ExternalRedactionSpan] = { _, _ in [] },
        clientFactory: @escaping @Sendable (ProviderProtocol) -> any PolishStreaming = { ParallelChunkedPolishClient(base: AnthropicClient.make(wireProtocol: $0)) },
        clearAnchor: @escaping @MainActor () -> Void = { CaptureAnchorStore.shared.clear() },
        copyText: @escaping @MainActor (String) -> Void,
        onAdopted: @escaping @MainActor (PolishRecord, LLMCredentials) -> Void
    ) {
        self.records = records
        self.usageEvents = usageEvents
        self.translationRecords = translationRecords
        self.savedExpressions = savedExpressions
        self.credentials = credentials
        self.providers = providers
        self.replacer = replacer
        self.preferenceStore = preferenceStore
        self.privacyPreferenceStore = privacyPreferenceStore
        self.styleCatalogProvider = styleCatalogProvider
        self.voiceProfileSummaryProvider = voiceProfileSummaryProvider
        self.routingPolicyProvider = routingPolicyProvider
        self.slowCredentialsProvider = slowCredentialsProvider
        self.compiledCustomRules = compiledCustomRules
        self.externalPIIDetector = externalPIIDetector
        self.clientFactory = clientFactory
        self.clearAnchor = clearAnchor
        self.copyText = copyText
        self.onAdopted = onAdopted
    }

    /// Loads a fresh capture. A selection starts its session immediately for the resolved quick style only;
    /// a draft opens expanded and waits for explicit trigger without sending requests on Tab switches.
    func apply(
        _ selection: CapturedSelection,
        pointerLocation: (Double, Double) = (0, 0),
        preferSyntaxFix: Bool = false
    ) {
        cancelSession()
        cancelTranslation()
        clearRichSession()
        panelMode = .polish
        adoptTask?.cancel()
        adoptTask = nil
        activeAdoptToken = nil
        syntaxFixCleanNotice = false
        syntaxFixSummaries = [:]
        credentialsByStyleID = [:]

        var catalog = styleCatalogProvider()
        if preferSyntaxFix || preferences.pinSyntaxFixFirst {
            catalog = catalog.insertingSyntaxFixFirst()
        }
        let nextOrigin: PolishSessionOrigin = selection.isDraft ? .draft : .selection
        let nextExpanded = selection.isDraft
        let opening = preferences.openingStyle(
            bundleID: selection.bundleIdentifier,
            quickCandidateIDs: catalog.quickStyleIDs
        )
        openingChoice = preferSyntaxFix ? nil : opening
        let preferredStyleID = preferSyntaxFix ? PolishStyleID.syntaxFix : opening.styleID

        sourceText = selection.text
        sessionSourceText = selection.text
        capturedText = selection.text
        anchorID = selection.anchorID
        captureRoute = selection.route
        origin = nextOrigin
        appName = selection.appName
        bundleID = selection.bundleIdentifier
        isDraft = selection.isDraft
        isPartialPreview = selection.isPartialPreview
        diffMode = preferences.diffMode
        isExpanded = nextExpanded
        anchor = CandidateAnchorKind.resolve(
            selectionFrame: selection.frame,
            fieldFrame: selection.fieldFrame,
            pointerX: pointerLocation.0,
            pointerY: pointerLocation.1
        )
        coordinator.configure(
            origin: nextOrigin,
            isExpanded: nextExpanded,
            catalog: catalog,
            preferredStyleID: preferredStyleID,
            sourceText: selection.text
        )
        if let richDoc = selection.richDocument {
            richSession = RichPolishSessionState(
                originalDocument: richDoc,
                assetContextID: selection.richAssetContextID ?? "",
                previewMode: diffMode == .clean ? .formatted : .diff
            )
        }
        provider = nil
        message = nil
        lastReplacementFailure = nil
        didRecordKeycapHintThisSession = false
        phase = .idle

        if let richDoc = selection.richDocument, !richDoc.hasPolishableText {
            phase = .idle
            message = "选区仅包含图片或附件，没有可润色的文字。"
        } else if preferSyntaxFix && selection.isWhitespaceOnly {
            phase = .running
            syntaxFixCleanNotice = true
            message = Self.syntaxFixCleanMessage
        } else if selection.isPartialPreview {
            phase = .partialPreview
            message = "选区过长，请缩短后再试（这里只显示开头，不是全文）。"
        } else if selection.isDraft {
            message = nil
        } else {
            startSession()
        }
        refreshAccessibility()
    }

    func refreshAccessibility() {
        accessibilityTrusted = AccessibilityPermission.isTrusted()
    }

    /// Starts one session for `selectedStyleID` only. All other tabs remain `.idle`.
    func startSession() {
        let forcedStyleID = forceRewriteStyleID
        cancelSession()
        forceRewriteStyleID = forcedStyleID
        if isPartialPreview {
            phase = .partialPreview
            message = "选区过长，不能当作全文润色。"
            return
        }
        let source = sourceText
        guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            if coordinator.selectedStyleID == PolishStyleID.syntaxFix {
                syntaxFixCleanNotice = true
                phase = .running
                message = Self.syntaxFixCleanMessage
            } else if origin == .selection {
                message = "没有可润色的文本。"
            }
            return
        }
        let openingStyle = coordinator.tabsByStyleID[coordinator.selectedStyleID]?.style
        let skipEnabled = preferences.enableSkipDetection && openingStyle?.id != PolishStyleID.syntaxFix
        if let reason = SkipPrecheck.evaluate(
            source: source,
            targetLocale: openingStyle?.targetLocale,
            forceRewrite: forceRewriteStyleID == coordinator.selectedStyleID,
            enabled: skipEnabled
        ) {
            presentLocalSkip(source: source, reason: reason)
            return
        }
        let policy = routingPolicyProvider()
        let states = providers.providerStates()
        let openingSyntaxFix = coordinator.selectedStyleID == PolishStyleID.syntaxFix
        let fastTarget = ProviderSelection.resolveFast(policy: policy, states: states)
        let openingTarget: ResolvedRouteTarget?
        if openingSyntaxFix {
            switch ProviderSelection.resolveSyntaxFix(policy: policy, states: states) {
            case .ready(let target):
                openingTarget = target
            case .unavailable:
                message = "语法纠错所选模型当前不可用。"
                return
            case .noProvider:
                phase = .noProvider
                message = nil
                return
            }
        } else {
            openingTarget = fastTarget
        }
        guard let openingTarget,
              let ready = try? credentials.credentials(
                  for: openingTarget.providerID,
                  modelOverride: openingTarget.modelOverride
              )
        else {
            if openingSyntaxFix {
                message = "语法纠错所选模型当前不可用。"
            } else {
                phase = .noProvider
                message = nil
            }
            return
        }

        let id = UUID()
        preflightTask?.cancel()
        preflightTask = nil
        sessionID = id
        sessionSourceText = source
        let isFastLoopLocalLoopback = EndpointPolicy.isLoopbackHost(ready.baseURL)
        let privacyPrefs = privacyPreferenceStore.preferences
        let compiled = compiledCustomRules()
        streamingDisplayBuffers = [:]
        streamingDisplay = [:]
        missingPlaceholdersByStyleID = [:]
        tabUsageReadouts = [:]
        usageEventIDsByStyleID = [:]
        credentialsByStyleID = [:]
        provider = openingTarget.providerID
        activeCredentials = ready
        phase = .running
        message = nil

        let targetStyleID: String
        if origin == .draft {
            targetStyleID = coordinator.triggerDraftPolish(sessionID: id, sourceText: source)
        } else {
            targetStyleID = coordinator.startSelectionSession(sessionID: id, sourceText: source)
        }

        if var rich = richSession {
            sessionRedaction = nil
            let docToSend: RichDocumentIR
            if !isFastLoopLocalLoopback && privacyPrefs.isEnabled {
                let redacted = RichRedactionBridge.redact(
                    rich.originalDocument,
                    engine: redactionEngine,
                    preferences: privacyPrefs,
                    customRules: compiled
                )
                rich.redactedOriginalDocument = redacted.document
                rich.redactionMap = redacted.map
                docToSend = redacted.document
            } else {
                rich.redactedOriginalDocument = nil
                rich.redactionMap = .empty
                docToSend = rich.originalDocument
            }
            let markup = RichMarkupCodec.encode(docToSend)
            rich.encodedOutboundMarkup = markup
            richSession = rich
            startStream(
                for: targetStyleID,
                sessionID: id,
                source: markup,
                credentials: ready
            )
            return
        }

        if isFastLoopLocalLoopback || !privacyPrefs.isEnabled {
            sessionRedaction = nil
            startStream(
                for: targetStyleID,
                sessionID: id,
                source: source,
                credentials: ready
            )
        } else if privacyPrefs.enableSystemNER || privacyPrefs.enableLocalPIIModel {
            sessionRedaction = nil
            let detector = externalPIIDetector
            let engine = redactionEngine
            preflightTask = Task { [weak self] in
                let redaction = await Task.detached(priority: .userInitiated) {
                    let external = detector(source, privacyPrefs)
                    return engine.redact(
                        source,
                        preferences: privacyPrefs,
                        customRules: compiled,
                        externalSpans: external
                    )
                }.value
                guard !Task.isCancelled, let self, self.sessionID == id else { return }
                self.sessionRedaction = redaction
                self.preflightTask = nil
                self.startStream(
                    for: targetStyleID,
                    sessionID: id,
                    source: redaction.redactedText,
                    credentials: ready
                )
            }
        } else {
            let redaction = redactionEngine.redact(
                source,
                preferences: privacyPrefs,
                customRules: compiled
            )
            sessionRedaction = redaction
            startStream(
                for: targetStyleID,
                sessionID: id,
                source: redaction.redactedText,
                credentials: ready
            )
        }
    }

    private func startStream(
        for styleID: String,
        sessionID id: UUID,
        source: String,
        credentials fallbackCredentials: LLMCredentials
    ) {
        guard let tab = coordinator.tabsByStyleID[styleID] else { return }
        hasShownVisibleText.remove(styleID)
        syntaxFixSummaries.removeValue(forKey: styleID)
        if selectedStyleID == styleID {
            syntaxFixCleanNotice = false
        }
        guard let ready = credentialsForStyle(styleID, fallback: fallbackCredentials) else {
            let attempt = tab.attempt
            _ = coordinator.apply(
                StyleSessionEvent(
                    sessionID: id,
                    styleID: styleID,
                    attempt: attempt,
                    kind: .failed(.provider(message: message ?? "语法纠错所选模型当前不可用。"))
                )
            )
            return
        }
        let attempt = tab.attempt
        styleStreamTasks[styleID]?.task.cancel()
        if let map = sessionRedaction?.map, !map.isEmpty {
            streamingDisplayBuffers[styleID] = RedactionStreamDisplayBuffer(map: map, mode: polishDisplayMode)
        } else {
            streamingDisplayBuffers.removeValue(forKey: styleID)
        }
        streamingDisplay[styleID] = .empty
        missingPlaceholdersByStyleID.removeValue(forKey: styleID)
        tabUsageReadouts.removeValue(forKey: styleID)
        usageEventIDsByStyleID.removeValue(forKey: styleID)
        let isRich = richSession != nil
        let outboundSource = isRich ? (richSession?.encodedOutboundMarkup ?? source) : (sessionRedaction?.redactedText ?? source)
        let voiceProfileSummary = styleID == PolishStyleID.syntaxFix ? nil : voiceProfileSummaryProvider()
        let allowsSkip = allowsSkip(for: tab.style)
        if allowsSkip {
            skipGates[styleID] = SkipStreamGate()
            skipEligibleStyleIDs.insert(styleID)
        } else {
            skipGates.removeValue(forKey: styleID)
            skipEligibleStyleIDs.remove(styleID)
        }
        let composedPrompt = TabPromptComposer.compose(
            style: tab.style,
            source: outboundSource,
            targetLocaleOverride: nil,
            voiceProfileSummary: voiceProfileSummary,
            allowsSkip: allowsSkip,
            richTextMode: isRich
        )
        promptVersionByStyleID[styleID] = StylePromptComposer.promptVersion(allowsSkip: allowsSkip)
        activeTelemetryByStyleID[styleID] = ActiveTabTelemetry(
            eventID: UUID().uuidString.lowercased(),
            requestID: UUID().uuidString.lowercased(),
            idempotencyKey: UUID().uuidString.lowercased(),
            styleID: styleID,
            attempt: attempt,
            credentials: ready,
            promptText: composedPrompt.systemPrompt + "\n" + composedPrompt.userMessage,
            startedAt: Date()
        )
        let accelerationMode: PolishAccelerationMode = styleID == PolishStyleID.syntaxFix ? .syntaxFix : .polish
        let stream = runner.runStyle(
            sessionID: id,
            client: clientFactory(ready.wireProtocol),
            sourceText: outboundSource,
            voiceProfileSummary: voiceProfileSummary,
            allowsSkip: allowsSkip,
            richTextMode: isRich,
            accelerationMode: accelerationMode,
            credentials: ready,
            style: tab.style,
            attempt: attempt
        )
        let token = UUID()
        styleStreamTasks[styleID] = (token: token, task: consume(stream, styleID: styleID, token: token))
    }

    /// Re-runs one failed or empty tab with a new attempt number. Other tabs remain untouched.
    func retry(_ styleID: String) {
        guard let id = sessionID,
              let ready = activeCredentials,
              let targetID = coordinator.retry(styleID)
        else { return }
        startStream(for: targetID, sessionID: id, source: sessionSourceText, credentials: ready)
    }

    func isStreamActive(for styleID: String) -> Bool {
        styleStreamTasks[styleID] != nil
    }

    func selectStyle(atVisibleIndex index: Int) {
        guard let styleID = coordinator.shortcutStyleID(at: index) else { return }
        selectStyle(styleID)
    }

    /// Switches `selectedStyleID`. Cancels any active streaming on other tabs (discarding half-finished output),
    /// reuses cached `.completed` tabs with 0 requests, and lazily starts `.idle`/`.cancelled` tabs when allowed.
    func selectStyle(_ targetID: String) {
        forceRewriteStyleID = nil
        let decision = coordinator.selectStyle(targetID)
        message = nil
        syntaxFixCleanNotice = false

        for cancelledID in decision.cancelStyleIDs {
            cancelTaskAndClearBuffers(for: cancelledID)
        }

        guard phase == .running,
              let id = sessionID,
              let ready = activeCredentials
        else {
            notifyCompactSizeIfNeeded()
            return
        }

        if let startID = decision.startStyleID {
            startStream(for: startID, sessionID: id, source: sessionSourceText, credentials: ready)
        }
        refreshSyntaxFixNotice()
        notifyCompactSizeIfNeeded()
    }

    func cycleStyle(backward: Bool = false) {
        guard let nextID = coordinator.nextStyleID(backward: backward) else { return }
        selectStyle(nextID)
    }

    func cycleDiffMode() {
        if origin == .draft && !selectedTab.isAdoptable {
            return
        }
        diffMode = diffMode.next
        if richSession != nil {
            richSession?.previewMode = diffMode == .clean ? .formatted : .diff
            if diffMode != .clean {
                richSession?.isInlineEditing = false
            }
        }
        notifyCompactSizeIfNeeded()
    }

    /// Expanding to full Tab layout inherits the active tab state and fires ZERO requests for other tabs.
    func toggleExpanded() {
        if !isExpanded {
            coordinator.expand()
            isExpanded = true
            onLayoutChanged(true)
        } else {
            let preferredQuick = preferences.resolvedQuickStyleID(
                for: bundleID,
                quickCandidateIDs: quickStyles.map(\.id)
            )
            let decision = coordinator.collapse(preferredQuickID: preferredQuick)
            for cancelledID in decision.cancelStyleIDs {
                cancelTaskAndClearBuffers(for: cancelledID)
            }
            isExpanded = false
            onLayoutChanged(false)
            if phase == .running,
               let id = sessionID,
               let ready = activeCredentials,
               let startID = decision.startStyleID {
                startStream(for: startID, sessionID: id, source: sessionSourceText, credentials: ready)
            }
            notifyCompactSizeIfNeeded()
        }
    }

    /// Called whenever `sourceText` changes in draft mode. Invalidates all cached tabs immediately.
    func handleDraftSourceTextChanged() {
        guard origin == .draft else { return }
        let cancelledIDs = coordinator.draftSourceTextDidChange(sourceText)
        guard !cancelledIDs.isEmpty || phase == .running || sessionID != nil else { return }

        for id in styleStreamTasks.keys {
            finalizeCancelledTelemetry(for: id)
            styleStreamTasks[id]?.task.cancel()
        }
        styleStreamTasks.removeAll()
        tabUsageReadouts.removeAll()
        usageEventIDsByStyleID.removeAll()
        flushTask?.cancel()
        flushTask = nil
        pendingEvents = []
        hasShownVisibleText.removeAll()
        sessionID = nil
        activeCredentials = nil
        clearRedactionSession()
        sessionSourceText = sourceText
        if phase == .running {
            phase = .idle
        }
        message = nil
    }

    func handleDraftCommandReturn() {
        guard origin == .draft else { return }
        guard !sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if panelMode == .translate {
            startTranslation(from: sourceText, overrideKind: nil)
            return
        }
        if phase == .running && coordinator.hasTriggeredDraftPolish && sessionSourceText == sourceText {
            if selectedTab.isAdoptable {
                adopt(selectedStyleID, copyOnly: true)
            } else if selectedTab.status == .idle || selectedTab.status == .cancelled {
                if let id = sessionID, let ready = activeCredentials {
                    let triggeredID = coordinator.triggerDraftPolish(sessionID: id, sourceText: sessionSourceText)
                    startStream(for: triggeredID, sessionID: id, source: sessionSourceText, credentials: ready)
                } else {
                    startSession()
                }
            } else {
                message = Self.blockedMessage(for: selectedTab.status)
            }
        } else {
            startSession()
        }
    }

    func forceRewriteSelected() {
        guard selectedStyleID != PolishStyleID.syntaxFix else { return }
        forceRewriteStyleID = selectedStyleID
        startSession()
    }

    func performPrimaryAction() {
        if panelMode == .translate {
            copyTranslationMeaning()
            return
        }
        adopt(selectedStyleID, copyOnly: primaryActionCopies)
    }

    func performSecondaryAction() {
        if panelMode == .translate {
            copyTranslationMeaning()
            return
        }
        guard origin == .selection else { return }
        adopt(selectedStyleID, copyOnly: !preferences.returnCopies)
    }

    func copySelectedRedacted() {
        adopt(selectedStyleID, copyOnly: true, copyRedacted: true)
    }

    /// Adopts the specified style tab.
    func adopt(_ styleID: String, copyOnly: Bool = false, copyRedacted: Bool = false) {
        guard adoptTask == nil else { return }
        guard let tab = coordinator.tabsByStyleID[styleID] else { return }
        guard tab.isAdoptable else {
            if tab.status == .skipped { return }
            message = Self.blockedMessage(for: tab.status)
            return
        }
        guard !hidesPrimaryAdopt else { return }
        let rawBody = tab.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawBody.isEmpty else {
            message = "这一版没有可采纳的文字。"
            return
        }
        guard let ready = credentialsByStyleID[styleID] ?? activeCredentials else {
            message = "这一版已经不能采纳，请重新获取。"
            return
        }
        let chosen = ready.provider

        if let rich = richSession {
            let integrity = rich.integrityResultByStyleID[styleID]
            let editableDoc = rich.editableDocumentByStyleID[styleID] ?? integrity?.document
            if !copyOnly, let integrity, !integrity.isValid {
                message = "非文本内容完整性校验未通过，已阻止覆盖原富文本。请手工修正或选择「仅复制纯文本」。"
                return
            }
            if !copyOnly, editableDoc == nil {
                message = "富文本结果尚未校验完成，请稍候或选择「仅复制纯文本」。"
                return
            }
        }

        let redaction = sessionRedaction
        let finalUserText: String
        if let redaction, redaction.hasRedactions {
            if copyRedacted {
                finalUserText = redactionEngine.maskedDisplayText(from: rawBody, using: redaction.map)
            } else {
                switch redactionEngine.restore(rawBody, using: redaction.map) {
                case .restored(let restored):
                    finalUserText = restored
                case .incompletePlaceholders(let missing, _):
                    missingPlaceholdersByStyleID[styleID] = missing
                    message = "部分脱敏标记未完整保留，已阻止自动还原。可选择「以脱敏形式复制」或重试。"
                    return
                }
            }
        } else {
            finalUserText = rawBody
        }

        let routingPolicy = routingPolicyProvider()
        let isSlowDisabled = ProviderSelection.isSlowLoopDisabled(policy: routingPolicy)
        let slowCredentials = isSlowDisabled ? nil : slowCredentialsProvider()
        let slowIsLocalLoopback = slowCredentials.map { EndpointPolicy.isLoopbackHost($0.baseURL) } ?? false
        let privacyPrefs = privacyPreferenceStore.preferences
        let compiled = compiledCustomRules()

        let historySourceText: String
        let historyPolishedText: String
        let slowLoopSourceText: String
        let slowLoopPolishedText: String

        if let redaction, redaction.hasRedactions {
            historySourceText = redactionEngine.historySafeText(from: redaction.redactedText, using: redaction.map, preferences: privacyPrefs)
            historyPolishedText = redactionEngine.historySafeText(from: rawBody, using: redaction.map, preferences: privacyPrefs)
            slowLoopSourceText = redaction.redactedText
            slowLoopPolishedText = rawBody
        } else if privacyPrefs.isEnabled {
            historySourceText = redactionEngine.maskHighRiskForHistory(sessionSourceText, customRules: compiled)
            historyPolishedText = redactionEngine.maskHighRiskForHistory(finalUserText, customRules: compiled)
            if !isSlowDisabled && !slowIsLocalLoopback {
                slowLoopSourceText = redactionEngine.redact(
                    sessionSourceText,
                    preferences: privacyPrefs,
                    customRules: compiled
                ).redactedText
                slowLoopPolishedText = redactionEngine.redact(
                    finalUserText,
                    preferences: privacyPrefs,
                    customRules: compiled
                ).redactedText
            } else {
                slowLoopSourceText = sessionSourceText
                slowLoopPolishedText = finalUserText
            }
        } else if privacyPrefs.protectSecretsInHistoryWhenDisabled {
            historySourceText = redactionEngine.maskHighRiskForHistory(sessionSourceText, customRules: compiled)
            historyPolishedText = redactionEngine.maskHighRiskForHistory(finalUserText, customRules: compiled)
            if !isSlowDisabled && !slowIsLocalLoopback {
                slowLoopSourceText = historySourceText
                slowLoopPolishedText = historyPolishedText
            } else {
                slowLoopSourceText = sessionSourceText
                slowLoopPolishedText = finalUserText
            }
        } else {
            historySourceText = sessionSourceText
            historyPolishedText = finalUserText
            slowLoopSourceText = sessionSourceText
            slowLoopPolishedText = finalUserText
        }

        let replaceInSource = !copyOnly && !copyRedacted && origin == .selection
        let original = capturedText
        let anchorID = self.anchorID
        let route = captureRoute
        let bundle = bundleID
        let appName = appName
        let currentAnchor = self.anchor
        let adoptedStyle = tab.style
        let framedText = ReplacementPlan.framed(
            original: original,
            polished: finalUserText,
            bundleIdentifier: bundle
        )
        let token = UUID()
        activeAdoptToken = token
        message = nil

        let richAssetContextID = richSession?.assetContextID
        let richFinalDoc: RichDocumentIR? = richSession.flatMap { rich in
            rich.editableDocumentByStyleID[styleID] ?? rich.integrityResultByStyleID[styleID]?.document
        }
        let richPayload: RichPasteboardPayload? = (!copyOnly && richFinalDoc != nil)
            ? RichPasteboardCodec.encodeToPasteboardPayload(
                document: richFinalDoc!,
                context: richAssetContextID.flatMap { RichAssetStore.shared.context(id: $0) }
            )
            : nil
        let effectiveHistorySource = richSession?.originalDocument.plainTextSummary ?? historySourceText
        let effectiveHistoryPolished = richFinalDoc?.plainTextSummary ?? historyPolishedText
        let richPlainCopyText = richFinalDoc?.plainTextSummary ?? finalUserText

        adoptTask = Task { [weak self, replacer, copyText, records, onAdopted] in
            let result: AdoptionResult
            if let richPayload {
                if replaceInSource {
                    let outcome = await replacer.replaceRichSelection(
                        payload: richPayload,
                        originalPlainText: effectiveHistorySource,
                        anchorID: anchorID,
                        bundleIdentifier: bundle,
                        route: route
                    )
                    switch outcome {
                    case .replaced:
                        result = .done(toast: .replaced, recordedText: effectiveHistoryPolished, accessibilityDenied: false)
                    case .fallbackCopied:
                        result = .done(toast: .richCopiedReplaceFallback, recordedText: effectiveHistoryPolished, accessibilityDenied: false)
                    case .failed(let failure):
                        PasteboardGuard.copyRichToClipboard(payload: richPayload)
                        result = .done(
                            toast: .richCopiedReplaceFallback,
                            recordedText: effectiveHistoryPolished,
                            accessibilityDenied: failure == .accessibilityDenied
                        )
                    }
                } else {
                    await MainActor.run { PasteboardGuard.copyRichToClipboard(payload: richPayload) }
                    result = .done(toast: .copied, recordedText: effectiveHistoryPolished, accessibilityDenied: false)
                }
            } else if replaceInSource {
                let outcome = await replacer.replaceSelection(
                    text: framedText,
                    original: original,
                    anchorID: anchorID,
                    bundleIdentifier: bundle,
                    route: route
                )
                switch outcome {
                case .replaced:
                    result = .done(toast: .replaced, recordedText: effectiveHistoryPolished, accessibilityDenied: false)
                case .unconfirmed:
                    result = .unconfirmed
                case .failed(let failure):
                    copyText(richPlainCopyText)
                    result = .done(
                        toast: .copiedReplaceFallback,
                        recordedText: effectiveHistoryPolished,
                        accessibilityDenied: failure == .accessibilityDenied
                    )
                }
            } else {
                copyText(richPlainCopyText)
                result = .done(toast: .copied, recordedText: effectiveHistoryPolished, accessibilityDenied: false)
            }

            guard let self else { return }
            self.clearRichSession()
            defer {
                if self.activeAdoptToken == token {
                    self.adoptTask = nil
                    self.activeAdoptToken = nil
                }
            }
            guard !Task.isCancelled, self.activeAdoptToken == token else { return }
            guard case .done(let toast, let recordedText, let accessibilityDenied) = result else {
                self.report(result)
                return
            }
            if accessibilityDenied {
                self.refreshAccessibility()
            }

            var draft = PolishRecord.pendingDraft(
                sourceText: effectiveHistorySource,
                polishedText: recordedText,
                style: adoptedStyle,
                targetLocale: nil,
                provider: chosen,
                model: ready.model,
                sourceAppBundleID: bundle,
                sourceAppName: appName
            )
            if adoptedStyle.id == PolishStyleID.syntaxFix {
                draft.tone = "syntax_fix"
                draft.promptVersion = SyntaxFixPrompts.version
                draft.styleNameSnapshot = PolishStyle.syntaxFix.name
            } else if let version = self.promptVersionByStyleID[adoptedStyle.id] {
                draft.promptVersion = version
            }
            do {
                let adopted = try await AdoptPolish(records: records).execute(
                    draft,
                    startExtraction: !isSlowDisabled
                )
                guard !Task.isCancelled, self.activeAdoptToken == token else { return }
                if let usageEventID = self.usageEventIDsByStyleID[adoptedStyle.id],
                   let usageEvents = self.usageEvents {
                    try? await usageEvents.attachPolishRecord(
                        eventID: usageEventID,
                        polishRecordID: adopted.id,
                        at: Timestamp.string()
                    )
                }
                self.preferenceStore.update { prefs in
                    prefs = prefs.recordingHabitAdopt(
                        styleID: adoptedStyle.id,
                        in: bundle,
                        displayName: appName,
                        quickCandidateIDs: self.coordinator.catalog.quickStyleIDs
                    )
                }
                self.preferenceStore.remember(styleID: adoptedStyle.id, in: bundle)
                self.clearRedactionSession()
                self.clearAnchor()
                self.onAdoptedDismiss(toast, currentAnchor)
                var slowLoopRecord = adopted
                slowLoopRecord.sourceText = slowLoopSourceText
                slowLoopRecord.polishedText = slowLoopPolishedText
                onAdopted(slowLoopRecord, ready)
            } catch is CancellationError {
                return
            } catch {
                self.message = userMessage(for: error)
            }
        }
    }

    /// Stops the session and any adoption, clears the capture anchor and large text/diff buffers, and emits nothing.
    /// Called by Esc, the close button, and a new capture. Output is discarded, not written back.
    /// Detached Slow Loop tasks already submitted to `LearningCoordinator` keep their own value copies.
    func cancelAndDismiss() {
        adoptTask?.cancel()
        adoptTask = nil
        activeAdoptToken = nil
        cancelSession()
        cancelTranslation()
        clearRichSession()
        clearAnchor()
        sourceText = ""
        sessionSourceText = ""
        capturedText = ""
        tabUsageReadouts.removeAll()
        message = nil
        phase = .idle
    }

    // MARK: - Instant Selection Translation

    func applyForTranslation(
        _ selection: CapturedSelection,
        pointerLocation: (Double, Double) = (0, 0)
    ) {
        cancelSession()
        cancelTranslation()
        adoptTask?.cancel()
        adoptTask = nil
        activeAdoptToken = nil

        panelMode = .translate
        let nextOrigin: PolishSessionOrigin = selection.isDraft ? .draft : .selection
        sourceText = selection.text
        sessionSourceText = selection.text
        capturedText = selection.text
        anchorID = selection.anchorID
        captureRoute = selection.route
        origin = nextOrigin
        appName = selection.appName
        bundleID = selection.bundleIdentifier
        isDraft = selection.isDraft
        isPartialPreview = selection.isPartialPreview
        isExpanded = true
        anchor = CandidateAnchorKind.resolve(
            selectionFrame: selection.frame,
            fieldFrame: selection.fieldFrame,
            pointerX: pointerLocation.0,
            pointerY: pointerLocation.1
        )
        message = nil

        if selection.isDraft || selection.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            translationPhase = .idle
            translationResult = nil
            return
        }

        if TranslationInputClassifier.isOversized(selection.text) {
            translationInputKind = .sentenceOrParagraph
            translationDirection = TranslationInputClassifier.detectDirection(selection.text)
            translationResult = TranslationResult(
                sourceText: selection.text,
                inputKind: .sentenceOrParagraph,
                direction: translationDirection
            )
            translationPhase = .oversized
            return
        }

        startTranslation(from: selection.text, overrideKind: nil)
    }

    func switchPanelMode(_ target: PanelMode) {
        guard target != panelMode else { return }
        if target == .translate {
            cancelSession()
            panelMode = .translate
            isExpanded = true
            let trimmed = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                translationPhase = .idle
                translationResult = nil
            } else if TranslationInputClassifier.isOversized(sourceText) {
                translationPhase = .oversized
            } else {
                startTranslation(from: sourceText, overrideKind: nil)
            }
        } else {
            cancelTranslation()
            panelMode = .polish
            let trimmed = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                phase = .idle
            } else {
                startSession()
            }
        }
    }

    func toggleTranslationInputKind() {
        guard panelMode == .translate else { return }
        let nextKind: TranslationInputKind = translationInputKind == .wordOrPhrase
            ? .sentenceOrParagraph
            : .wordOrPhrase
        let text = sessionSourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? sourceText
            : sessionSourceText
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        startTranslation(from: text, overrideKind: nextKind)
    }

    func translateOversizedPrefix() {
        guard panelMode == .translate else { return }
        let prefix = String(sourceText.prefix(TranslationInputClassifier.oversizedCharacterThreshold))
        startTranslation(from: prefix, overrideKind: .sentenceOrParagraph)
    }

    func copyTranslationMeaning() {
        let raw = translationResult?.meaningText.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !raw.isEmpty else { return }
        let restored = restoreDisplayText(raw)
        copyText(restored)
        cancelTranslation()
        clearAnchor()
        onAdoptedDismiss(
            .copied,
            anchor
        )
    }

    func copyTranslationItem(_ item: TranslationExpressionItem) {
        let restored = restoreDisplayText(item.expression)
        copyText(restored)
        translationItemCopiedID = item.id
    }

    private func restoreDisplayText(_ text: String) -> String {
        guard let redaction = sessionRedaction, redaction.hasRedactions else { return text }
        switch redactionEngine.restore(text, using: redaction.map) {
        case .restored(let restored): return restored
        case .incompletePlaceholders(_, let partial): return partial
        }
    }

    func cancelTranslation() {
        translationTask?.cancel()
        translationTask = nil
        translationToken = nil
        translationPhase = .idle
        translationResult = nil
        translationUsageReadout = nil
        translationItemCopiedID = nil
        translationLookupCount = 0
        isTranslationMeaningSaved = false
        savedTranslationItemIDs = []
        lastSavedTranslationRecordID = nil
        lastTranslationCredentials = nil
    }

    func saveTranslationMeaningToVault() {
        guard let result = translationResult,
              let savedExpressions
        else { return }
        let meaning = result.meaningText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !meaning.isEmpty else { return }

        let rawSource = result.sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = QueryNormalizer.normalize(rawSource)
        let effectiveNormalized = normalized.isEmpty ? rawSource.lowercased() : normalized
        let kind: SavedExpressionKind = result.inputKind == .wordOrPhrase ? .vocabulary : .sentence
        let now = Timestamp.string()
        let expression = SavedExpression(
            translationRecordID: lastSavedTranslationRecordID,
            kind: kind,
            expressionText: rawSource,
            normalizedText: effectiveNormalized,
            meaningOrTranslation: meaning,
            examples: result.items.compactMap(\.example),
            sourceContext: rawSource,
            sourceAppBundleID: bundleID,
            sourceAppName: appName,
            lookupCountSnapshot: max(1, translationLookupCount),
            createdAt: now,
            updatedAt: now
        )
        isTranslationMeaningSaved = true
        Task {
            _ = try? await savedExpressions.saveOrUpdate(expression)
        }
    }

    func saveTranslationItemToVault(_ item: TranslationExpressionItem) {
        guard let savedExpressions else { return }
        let exprText = item.expression.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !exprText.isEmpty else { return }

        let normalized = QueryNormalizer.normalize(exprText)
        let effectiveNormalized = normalized.isEmpty ? exprText.lowercased() : normalized
        let kind: SavedExpressionKind = translationInputKind == .wordOrPhrase ? .collocation : .highlightPattern
        let now = Timestamp.string()
        let expression = SavedExpression(
            translationRecordID: lastSavedTranslationRecordID,
            kind: kind,
            expressionText: exprText,
            normalizedText: effectiveNormalized,
            meaningOrTranslation: item.explanation,
            examples: item.example.map { [$0] } ?? [],
            sourceContext: translationResult?.sourceText,
            sourceAppBundleID: bundleID,
            sourceAppName: appName,
            lookupCountSnapshot: 1,
            createdAt: now,
            updatedAt: now
        )
        savedTranslationItemIDs.insert(item.id)
        Task {
            _ = try? await savedExpressions.saveOrUpdate(expression)
        }
    }

    private func startTranslation(from rawText: String, overrideKind: TranslationInputKind?) {
        cancelTranslation()
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            translationPhase = .idle
            translationResult = nil
            return
        }

        sessionSourceText = rawText
        let kind = overrideKind ?? TranslationInputClassifier.classifyKind(trimmed)
        let direction = TranslationInputClassifier.detectDirection(trimmed)
        translationInputKind = kind
        translationDirection = direction
        translationItemCopiedID = nil

        let policy = routingPolicyProvider()
        let states = providers.providerStates()
        let fastTarget = ProviderSelection.resolveFast(policy: policy, states: states)
        let resolution = ProviderSelection.resolveTranslation(
            policy: policy,
            fastTarget: fastTarget,
            states: states
        )

        let target: ResolvedRouteTarget
        switch resolution {
        case .ready(let ready):
            target = ready
        case .unavailable:
            translationPhase = .failed("「划词即时翻译」专用模型当前不可用，请在模型设置中检查连接或重置为跟随主模型。")
            return
        case .noProvider:
            translationPhase = .failed("尚未配置可用的模型连接，请先在设置中完成配置。")
            return
        }

        guard let readyCredentials = try? credentials.credentials(
            for: target.providerID,
            modelOverride: target.modelOverride
        ) else {
            translationPhase = .failed("无法读取所选模型的凭据，请检查模型设置。")
            return
        }

        let prefs = privacyPreferenceStore.preferences
        let rules = compiledCustomRules()
        let externalSpans = prefs.isEnabled ? externalPIIDetector(rawText, prefs) : []
        let redaction = redactionEngine.redact(
            rawText,
            preferences: prefs,
            customRules: rules,
            externalSpans: externalSpans
        )
        sessionRedaction = redaction

        let outboundText = redaction.hasRedactions ? redaction.redactedText : rawText
        let composed = TranslationPrompts.compose(
            text: outboundText,
            kind: kind,
            direction: direction,
            sourceAppName: appName
        )

        let token = UUID()
        translationToken = token
        translationPhase = .streaming
        lastTranslationCredentials = readyCredentials
        translationResult = TranslationResult(
            sourceText: rawText,
            inputKind: kind,
            direction: direction
        )

        let normalizedQuery = QueryNormalizer.normalize(rawText)
        let blindSpotEligible = QueryNormalizer.isEligibleForBlindSpot(text: rawText, inputKind: kind)
        let translationRepo = translationRecords
        let savedRepo = savedExpressions
        let currentSourceAppBundleID = bundleID
        let currentSourceAppName = appName
        let shouldAutoSaveHistory = preferences.autoSaveTranslationHistory

        if blindSpotEligible, !normalizedQuery.isEmpty, let translationRepo {
            Task { [weak self] in
                let count = (try? await translationRepo.lookupCount(forNormalizedQuery: normalizedQuery)) ?? 0
                await MainActor.run {
                    guard let self, self.translationToken == token else { return }
                    self.translationLookupCount = count
                }
            }
        }

        let streamClient = clientFactory(readyCredentials.wireProtocol)
        let request = PolishRequest(
            sourceText: outboundText,
            style: PolishStyle.builtIn(for: .technical),
            targetLocale: nil,
            accelerationMode: .translation,
            systemPromptOverride: composed.systemPrompt,
            userMessageOverride: composed.userMessage,
            credentials: readyCredentials
        )
        let usageRepo = usageEvents
        let startedAt = Date()

        translationTask = Task { [weak self] in
            var parser = TranslationStreamParser()
            var firstDeltaAt: Date?
            var reportedUsage: LLMTokenUsage?
            var rawReceived = ""

            do {
                for try await chunk in streamClient.stream(request) {
                    try Task.checkCancellation()
                    guard let self, self.translationToken == token else { return }
                    switch chunk {
                    case .delta(let delta):
                        if firstDeltaAt == nil && !delta.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            firstDeltaAt = Date()
                        }
                        rawReceived.append(delta)
                        parser.append(delta)
                        let visibleMeaning: String
                        if redaction.hasRedactions {
                            visibleMeaning = parser.meaningText.isEmpty ? "" : self.restoreDisplayText(parser.meaningText)
                        } else {
                            visibleMeaning = parser.meaningText
                        }
                        self.translationResult = TranslationResult(
                            sourceText: rawText,
                            inputKind: kind,
                            direction: direction,
                            meaningText: visibleMeaning,
                            items: parser.items,
                            usedUnstructuredFallback: false,
                            isComplete: false
                        )
                    case .usage(let usage):
                        reportedUsage = usage
                    case .finished:
                        break
                    }
                }

                try Task.checkCancellation()
                guard let self, self.translationToken == token else { return }
                let finished = parser.finish()
                let restoredMeaning = self.restoreDisplayText(finished.meaningText)
                let restoredItems = finished.items.map { item in
                    TranslationExpressionItem(
                        id: item.id,
                        expression: self.restoreDisplayText(item.expression),
                        explanation: self.restoreDisplayText(item.explanation),
                        example: item.example.map { self.restoreDisplayText($0) }
                    )
                }

                self.translationResult = TranslationResult(
                    sourceText: rawText,
                    inputKind: kind,
                    direction: direction,
                    meaningText: restoredMeaning,
                    items: restoredItems,
                    usedUnstructuredFallback: finished.usedUnstructuredFallback,
                    isComplete: true
                )
                self.translationPhase = .completed

                let elapsedMs = max(0, Int(Date().timeIntervalSince(startedAt) * 1000))
                let ttftMs = firstDeltaAt.map { max(0, Int($0.timeIntervalSince(startedAt) * 1000)) }
                let finalUsage = reportedUsage ?? TokenEstimator.estimateUsage(
                    promptText: composed.systemPrompt + "\n" + composed.userMessage,
                    completionText: rawReceived
                )
                self.translationUsageReadout = TabUsageReadout(
                    durationMs: elapsedMs,
                    ttftMs: ttftMs,
                    totalTokens: finalUsage.totalTokens,
                    isEstimated: finalUsage.source == .estimated
                )

                let trimmedMeaning = restoredMeaning.trimmingCharacters(in: .whitespacesAndNewlines)
                let savedRecordID: String? = (shouldAutoSaveHistory && !trimmedMeaning.isEmpty && translationRepo != nil)
                    ? UUID().uuidString.lowercased()
                    : nil

                try? await usageRepo?.insert(LLMUsageEvent(
                    polishRecordID: savedRecordID,
                    loopType: .translation,
                    provider: readyCredentials.provider.rawValue,
                    model: readyCredentials.model,
                    outcome: .succeeded,
                    ttftMs: ttftMs,
                    durationMs: elapsedMs,
                    usage: finalUsage,
                    createdAt: Timestamp.string()
                ))

                let meaningKind: SavedExpressionKind = kind == .wordOrPhrase ? .vocabulary : .sentence
                if let savedRepo, !normalizedQuery.isEmpty {
                    let alreadySaved = (try? await savedRepo.isSaved(normalizedText: normalizedQuery, kind: meaningKind)) ?? false
                    await MainActor.run {
                        guard self.translationToken == token else { return }
                        self.isTranslationMeaningSaved = alreadySaved
                    }
                }

                if let savedRecordID, let translationRepo {
                    let now = Timestamp.string()
                    let record = TranslationRecord(
                        id: savedRecordID,
                        queryText: rawText,
                        normalizedQuery: normalizedQuery,
                        inputMode: kind,
                        sourceLocale: direction == .toChinese ? "en" : "zh-Hans",
                        targetLocale: direction == .toChinese ? "zh-Hans" : "en",
                        translatedText: trimmedMeaning,
                        structuredItems: restoredItems,
                        sourceAppBundleID: currentSourceAppBundleID,
                        sourceAppName: currentSourceAppName,
                        provider: readyCredentials.provider.rawValue,
                        model: readyCredentials.model,
                        promptVersion: "translation-v1",
                        createdAt: now,
                        updatedAt: now
                    )
                    try? await translationRepo.insert(record)
                    let updatedCount = blindSpotEligible && !normalizedQuery.isEmpty
                        ? ((try? await translationRepo.lookupCount(forNormalizedQuery: normalizedQuery)) ?? 0)
                        : 0
                    await MainActor.run {
                        guard self.translationToken == token else { return }
                        self.lastSavedTranslationRecordID = record.id
                        if updatedCount > 0 {
                            self.translationLookupCount = updatedCount
                        }
                    }
                }
            } catch {
                if PolishFailure.isCancellation(error) || Task.isCancelled {
                    return
                }
                guard let self, self.translationToken == token else { return }
                let elapsedMs = max(0, Int(Date().timeIntervalSince(startedAt) * 1000))
                try? await usageRepo?.insert(LLMUsageEvent(
                    polishRecordID: nil,
                    loopType: .translation,
                    provider: readyCredentials.provider.rawValue,
                    model: readyCredentials.model,
                    outcome: .failed,
                    durationMs: elapsedMs,
                    usage: TokenEstimator.estimateUsage(promptText: composed.userMessage, completionText: rawReceived),
                    createdAt: Timestamp.string()
                ))
                let desc = userMessage(for: error)
                self.translationPhase = .failed(desc)
            }
        }
    }

    private func cancelSession() {
        for styleID in styleStreamTasks.keys {
            finalizeCancelledTelemetry(for: styleID)
        }
        styleStreamTasks.values.forEach { $0.task.cancel() }
        styleStreamTasks.removeAll()
        skipGates.removeAll()
        skipEligibleStyleIDs.removeAll()
        promptVersionByStyleID.removeAll()
        forceRewriteStyleID = nil
        flushTask?.cancel()
        flushTask = nil
        pendingEvents = []
        hasShownVisibleText.removeAll()
        sessionID = nil
        activeCredentials = nil
        credentialsByStyleID = [:]
        clearRedactionSession()
        coordinator.cancelAll()
    }

    private func cancelTaskAndClearBuffers(for styleID: String) {
        finalizeCancelledTelemetry(for: styleID)
        styleStreamTasks.removeValue(forKey: styleID)?.task.cancel()
        hasShownVisibleText.remove(styleID)
        streamingDisplayBuffers.removeValue(forKey: styleID)
        streamingDisplay.removeValue(forKey: styleID)
        missingPlaceholdersByStyleID.removeValue(forKey: styleID)
    }

    private func clearRedactionSession() {
        preflightTask?.cancel()
        preflightTask = nil
        sessionRedaction = nil
        streamingDisplayBuffers = [:]
        streamingDisplay = [:]
        missingPlaceholdersByStyleID = [:]
    }

    private func report(_ result: AdoptionResult) {
        switch result {
        case .done:
            break
        case .unconfirmed:
            lastReplacementFailure = .selectionChanged
            message = "无法确认文字是否已经写入，原文可能已变化。可以改用「仅复制结果」。"
        }
    }

    private static func blockedMessage(for status: StyleTabStatus) -> String {
        switch status {
        case .idle: "这一版尚未生成，点击「润色」开始。"
        case .streaming: "这一版还在生成。"
        case .failed: "这一版没有生成成功，可以先重试。"
        case .empty: "这一版没有结果。"
        case .cancelled: "这一版已取消。"
        case .skipped: ""
        case .completed: ""
        }
    }

    private func consume(_ stream: AsyncStream<StyleSessionEvent>, styleID: String, token: UUID) -> Task<Void, Never> {
        Task { [weak self] in
            for await event in stream {
                self?.receive(event)
            }
            if let self, self.styleStreamTasks[styleID]?.token == token {
                self.styleStreamTasks.removeValue(forKey: styleID)
            }
        }
    }

    /// Queues an event. The first visible characters paint immediately; later bursts wait at most one frame.
    private func receive(_ event: StyleSessionEvent) {
        guard event.sessionID == sessionID else { return }
        recordTelemetrySignal(for: event)
        guard let displayEvent = displayEvent(from: event) else { return }
        pendingEvents.append(displayEvent)
        if shouldFlushImmediately(event) {
            flushTask?.cancel()
            flushTask = nil
            flush()
            return
        }
        guard flushTask == nil else { return }
        flushTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(16))
            } catch {
                return
            }
            self?.flush()
        }
    }

    /// Holds a possible skip sentinel before the first character reaches the panel.
    private func displayEvent(from event: StyleSessionEvent) -> StyleSessionEvent? {
        if case .finished = event.kind, var gate = skipGates.removeValue(forKey: event.styleID) {
            if gate.finish() == .modelApproved {
                coordinator.markSkipped(styleID: event.styleID, reason: .modelApproved)
                phase = .running
                message = nil
                if event.styleID == selectedStyleID {
                    notifyCompactSizeIfNeeded()
                }
                return nil
            }
            return event
        }
        guard case .delta(let piece) = event.kind, var gate = skipGates[event.styleID] else {
            return event
        }
        switch gate.append(piece) {
        case .hold:
            skipGates[event.styleID] = gate
            return nil
        case .reveal(let text):
            skipGates.removeValue(forKey: event.styleID)
            return StyleSessionEvent(
                sessionID: event.sessionID,
                styleID: event.styleID,
                attempt: event.attempt,
                kind: .delta(text)
            )
        }
    }

    private func shouldFlushImmediately(_ event: StyleSessionEvent) -> Bool {
        switch event.kind {
        case .finished, .failed:
            return true
        case .delta(let piece):
            return !hasShownVisibleText.contains(event.styleID) && piece.contains { !$0.isWhitespace }
        case .started, .usage:
            return false
        }
    }

    private func recordTelemetrySignal(for event: StyleSessionEvent) {
        guard var active = activeTelemetryByStyleID[event.styleID],
              active.attempt == event.attempt
        else { return }

        switch event.kind {
        case .started:
            break
        case .delta(let piece):
            if active.firstDeltaAt == nil, !piece.isEmpty {
                active.firstDeltaAt = Date()
            }
            active.receivedText += piece
            activeTelemetryByStyleID[event.styleID] = active
        case .usage(let usage):
            active.reportedUsage = usage
            activeTelemetryByStyleID[event.styleID] = active
        case .finished(let truncated):
            activeTelemetryByStyleID.removeValue(forKey: event.styleID)
            if event.isCacheHit {
                return
            }
            let outcome: UsageOutcome = truncated ? .truncated : .succeeded
            persistTelemetry(active, outcome: outcome, recordReadout: true)
        case .failed:
            activeTelemetryByStyleID.removeValue(forKey: event.styleID)
            persistTelemetry(active, outcome: .failed, recordReadout: false)
        }
    }

    private func finalizeCancelledTelemetry(for styleID: String) {
        guard let active = activeTelemetryByStyleID.removeValue(forKey: styleID) else { return }
        persistTelemetry(active, outcome: .cancelled, recordReadout: false)
    }

    private func persistTelemetry(_ active: ActiveTabTelemetry, outcome: UsageOutcome, recordReadout: Bool) {
        let now = Date()
        let durationMs = max(0, Int(now.timeIntervalSince(active.startedAt) * 1000))
        let ttftMs = active.firstDeltaAt.map { max(0, Int($0.timeIntervalSince(active.startedAt) * 1000)) }
        let usage = active.reportedUsage ?? TokenEstimator.estimateUsage(
            promptText: active.promptText,
            completionText: active.receivedText
        )
        let event = LLMUsageEvent(
            id: active.eventID,
            requestID: active.requestID,
            serverRequestID: nil,
            polishRecordID: nil,
            loopType: active.styleID == PolishStyleID.syntaxFix ? .syntaxFix : .fast,
            provider: active.credentials.provider.rawValue,
            model: active.credentials.model,
            styleID: active.styleID,
            outcome: outcome,
            ttftMs: ttftMs,
            durationMs: durationMs,
            usage: usage,
            billingMode: BillingMode.resolve(for: active.credentials.provider),
            idempotencyKey: active.idempotencyKey,
            createdAt: Timestamp.string(for: now)
        )
        if recordReadout {
            usageEventIDsByStyleID[active.styleID] = active.eventID
            tabUsageReadouts[active.styleID] = TabUsageReadout(
                durationMs: durationMs,
                ttftMs: ttftMs,
                totalTokens: usage.totalTokens,
                isEstimated: usage.source == .estimated
            )
        }
        guard let usageEvents else { return }
        Task.detached(priority: .utility) {
            try? await usageEvents.insert(event)
        }
    }

    private func flush() {
        flushTask = nil
        let batch = pendingEvents
        pendingEvents = []
        for event in batch {
            let wasCompleted = coordinator.tabsByStyleID[event.styleID]?.status == .completed
            guard coordinator.apply(event) else { continue }
            switch event.kind {
            case .delta(let piece):
                if piece.contains(where: { !$0.isWhitespace }) {
                    hasShownVisibleText.insert(event.styleID)
                }
                if var buffer = streamingDisplayBuffers[event.styleID] {
                    let emitted = buffer.append(piece)
                    streamingDisplayBuffers[event.styleID] = buffer
                    var current = streamingDisplay[event.styleID] ?? .empty
                    current.append(emitted)
                    streamingDisplay[event.styleID] = current
                }
            case .finished:
                if var buffer = streamingDisplayBuffers[event.styleID] {
                    let tail = buffer.finish()
                    streamingDisplayBuffers[event.styleID] = buffer
                    var current = streamingDisplay[event.styleID] ?? .empty
                    current.append(tail)
                    streamingDisplay[event.styleID] = current
                }
            case .started, .usage, .failed:
                break
            }
            if !wasCompleted, coordinator.tabsByStyleID[event.styleID]?.status == .completed {
                analyze(styleID: event.styleID)
                verifyRichCompletion(for: event.styleID)
                if event.styleID == selectedStyleID {
                    recordCompactKeycapHintShownIfNeeded()
                }
            }
        }
        notifyCompactSizeIfNeeded()
    }

    private func notifyCompactSizeIfNeeded() {
        guard !isExpanded else { return }
        let tab = selectedTab
        let visible = candidateDisplay(for: tab).text
        let displayText: String
        if richSession != nil {
            let filtered = RichDiffEngine.apply(diffMode, to: activeRichDiffSegments)
            if !filtered.isEmpty {
                displayText = filtered.map { segment -> String in
                    switch segment {
                    case let .wordChange(change): return change.text
                    case let .lockedAttachment(anchor): return anchor.previewLabel
                    }
                }.joined()
            } else {
                displayText = activeRichDocument?.plainTextSummary ?? (visible.isEmpty ? (message ?? "") : visible)
            }
        } else if tab.status == .completed, let diff = tab.diff {
            let rendered = diffMode.apply(to: diff).changes.map(\.text).joined()
            displayText = rendered.isEmpty ? visible : rendered
        } else if !visible.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            displayText = visible
        } else if !sourceDisplay.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            displayText = sourceDisplay.text
        } else {
            displayText = message ?? ""
        }
        let hasHeavyEdit = selectedSyntaxFixSummary?.heavyEdit == true
        let hasExtra = syntaxFixCleanNotice
            || hasHeavyEdit
            || richSession != nil
            || tab.status == .skipped
            || (message != nil && !(message?.isEmpty ?? true))
            || !tab.missingSpans.isEmpty
        onCompactContentChanged(displayText, hasExtra)
    }

    /// Computes the word diff and missing protected spans for a completed tab, off the main actor.
    private func analyze(styleID: String) {
        if richSession != nil { return }
        guard let tab = coordinator.tabsByStyleID[styleID] else { return }
        let sid = sessionID
        let redaction = sessionRedaction
        let displayMode = polishDisplayMode
        let rawSource = redaction?.redactedText ?? sessionSourceText
        let polished = substituteForceRewriteSentinel(tab.text, styleID: styleID, source: rawSource)
        let attempt = tab.attempt
        let engine = redactionEngine
        Task { [weak self] in
            let analysis = await Task.detached(priority: .utility) {
                let repairedPolished = PostPolishBoundaryRepair.repair(original: rawSource, polished: polished)
                let diffSource: String
                let diffPolished: String
                let missingPlaceholders: [String]
                if let redaction, redaction.hasRedactions {
                    diffSource = engine.displayText(from: redaction.redactedText, using: redaction.map, mode: displayMode).text
                    diffPolished = engine.displayText(from: repairedPolished, using: redaction.map, mode: displayMode).text
                    if case .incompletePlaceholders(let missing, _) = engine.restore(repairedPolished, using: redaction.map) {
                        missingPlaceholders = missing
                    } else {
                        missingPlaceholders = []
                    }
                } else {
                    diffSource = rawSource
                    diffPolished = repairedPolished
                    missingPlaceholders = []
                }
                let diff = WordDiffEngine.diff(original: diffSource, polished: diffPolished)
                let summary = styleID == PolishStyleID.syntaxFix
                    ? SyntaxFixSummary.make(original: diffSource, corrected: diffPolished)
                    : nil
                let missing = ProtectedSpanLexer.missing(source: rawSource, polished: repairedPolished)
                    .filter { $0.kind != .redactionPlaceholder }
                return (repairedPolished, diff, summary, missing, missingPlaceholders)
            }.value
            self?.applyAnalysis(
                sessionID: sid,
                styleID: styleID,
                attempt: attempt,
                polished: polished,
                repairedPolished: analysis.0,
                diff: analysis.1,
                missing: analysis.3,
                missingPlaceholders: analysis.4,
                syntaxFixSummary: analysis.2
            )
        }
    }

    private func applyAnalysis(
        sessionID sid: UUID?,
        styleID: String,
        attempt: Int,
        polished: String,
        repairedPolished: String,
        diff: WordDiff,
        missing: [ProtectedSpan],
        missingPlaceholders: [String],
        syntaxFixSummary: SyntaxFixSummary?
    ) {
        guard sid != nil, sid == sessionID else { return }
        coordinator.updateAnalysis(
            sessionID: sid,
            styleID: styleID,
            attempt: attempt,
            polished: polished,
            repairedPolished: repairedPolished,
            diff: diff,
            missing: missing
        )
        if skipEligibleStyleIDs.contains(styleID), diff.isUnchanged, styleID != PolishStyleID.syntaxFix {
            coordinator.markSkipped(styleID: styleID, reason: .noSubstantiveDiff)
            if styleID == selectedStyleID {
                notifyCompactSizeIfNeeded()
            }
            return
        }
        if coordinator.tabsByStyleID[styleID]?.status == .completed {
            missingPlaceholdersByStyleID[styleID] = missingPlaceholders
            if let syntaxFixSummary {
                syntaxFixSummaries[styleID] = syntaxFixSummary
            }
            refreshSyntaxFixNotice()
            if styleID == selectedStyleID {
                notifyCompactSizeIfNeeded()
            }
        }
    }

    private func substituteForceRewriteSentinel(_ text: String, styleID: String, source: String) -> String {
        guard forceRewriteStyleID == styleID, text == SkipStreamGate.sentinel else { return text }
        return source
    }

    private func presentLocalSkip(source: String, reason: PolishSkipReason) {
        let id = UUID()
        sessionID = id
        phase = .running
        message = nil
        if origin == .selection {
            _ = coordinator.startSelectionSession(sessionID: id, sourceText: source)
        } else {
            _ = coordinator.triggerDraftPolish(sessionID: id, sourceText: source)
        }
        coordinator.markSkipped(styleID: coordinator.selectedStyleID, reason: reason)
        notifyCompactSizeIfNeeded()
    }

    private func allowsSkip(for style: PolishStyle) -> Bool {
        guard preferences.enableSkipDetection, style.id != PolishStyleID.syntaxFix else { return false }
        guard forceRewriteStyleID != style.id else { return false }
        let locale = style.targetLocale?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        return locale.isEmpty || locale == "keep"
    }

    private func credentialsForStyle(_ styleID: String, fallback: LLMCredentials) -> LLMCredentials? {
        if let cached = credentialsByStyleID[styleID] {
            return cached
        }
        if styleID != PolishStyleID.syntaxFix {
            let policy = routingPolicyProvider()
            let states = providers.providerStates()
            if let target = ProviderSelection.resolveFast(policy: policy, states: states),
               let resolved = try? credentials.credentials(
                   for: target.providerID,
                   modelOverride: target.modelOverride
               ) {
                credentialsByStyleID[styleID] = resolved
                return resolved
            }
            credentialsByStyleID[styleID] = fallback
            return fallback
        }
        switch ProviderSelection.resolveSyntaxFix(
            policy: routingPolicyProvider(),
            states: providers.providerStates()
        ) {
        case .ready(let target):
            guard let resolved = try? credentials.credentials(
                for: target.providerID,
                modelOverride: target.modelOverride
            ) else {
                message = "语法纠错所选模型当前不可用。"
                return nil
            }
            credentialsByStyleID[styleID] = resolved
            activeCredentials = resolved
            provider = resolved.provider
            return resolved
        case .unavailable:
            message = "语法纠错所选模型当前不可用。"
            return nil
        case .noProvider:
            phase = .noProvider
            message = nil
            return nil
        }
    }

    private func refreshSyntaxFixNotice() {
        guard selectedStyleID == PolishStyleID.syntaxFix,
              let summary = syntaxFixSummaries[selectedStyleID]
        else { return }
        syntaxFixCleanNotice = !summary.hasChanges
        if syntaxFixCleanNotice {
            message = Self.syntaxFixCleanMessage
        }
    }

    private static func client(for wireProtocol: ProviderProtocol) -> any PolishStreaming {
        ParallelChunkedPolishClient(base: AnthropicClient.make(wireProtocol: wireProtocol))
    }

    // MARK: - Rich Text Session Helpers

    var isRichSession: Bool {
        richSession != nil
    }

    var richLockedBadgeText: String? {
        guard let doc = richSession?.originalDocument else { return nil }
        let attCount = doc.attachmentCount
        let linkCount = doc.linkCount
        if attCount > 0 && linkCount > 0 {
            return "含 \(attCount) 个附件 · \(linkCount) 个链接已锁定"
        } else if attCount > 0 {
            return "含 \(attCount) 个附件已锁定"
        } else if linkCount > 0 {
            return "含 \(linkCount) 个链接已锁定"
        }
        return "富文本排版"
    }

    var activeRichIntegrityResult: RichIntegrityResult? {
        richSession?.integrityResultByStyleID[selectedStyleID]
    }

    var activeRichDocument: RichDocumentIR? {
        guard let rich = richSession else { return nil }
        return rich.editableDocumentByStyleID[selectedStyleID]
            ?? rich.integrityResultByStyleID[selectedStyleID]?.document
    }

    var activeRichDiffSegments: [RichDiffSegment] {
        guard let rich = richSession,
              let polished = activeRichDocument
        else { return [] }
        return RichDiffEngine.diff(original: rich.originalDocument, polished: polished)
    }

    func richAttachmentThumbnailData(for anchorID: String) -> Data? {
        guard let contextID = richSession?.assetContextID,
              let payload = RichAssetStore.shared.context(id: contextID)?.attachments[anchorID]
        else { return nil }
        return payload.thumbnailData ?? payload.rawData
    }

    func richAttachmentFullData(for anchorID: String) -> Data? {
        guard let contextID = richSession?.assetContextID,
              let payload = RichAssetStore.shared.context(id: contextID)?.attachments[anchorID]
        else { return nil }
        return payload.rawData ?? payload.thumbnailData
    }

    func setRichPreviewMode(_ mode: RichPreviewDisplayMode) {
        richSession?.previewMode = mode
        if mode == .diff && diffMode == .clean {
            diffMode = .full
        }
    }

    func setRichInlineEditing(_ editing: Bool) {
        richSession?.isInlineEditing = editing
    }

    func updateRichInlineBlockText(blockIndex: Int, newText: String) {
        guard var rich = richSession,
              var doc = rich.editableDocumentByStyleID[selectedStyleID]
                  ?? rich.integrityResultByStyleID[selectedStyleID]?.document,
              blockIndex >= 0,
              blockIndex < doc.blocks.count
        else { return }

        let oldSpans = doc.blocks[blockIndex].spans
        let preservedNonText = oldSpans.filter {
            switch $0 {
            case .attachment, .link: return true
            case .text: return false
            }
        }
        var updatedSpans: [RichSpan] = []
        if !newText.isEmpty {
            updatedSpans.append(.text(newText, styles: []))
        }
        updatedSpans.append(contentsOf: preservedNonText)
        doc.blocks[blockIndex].spans = updatedSpans
        rich.editableDocumentByStyleID[selectedStyleID] = doc
        richSession = rich
    }

    func requestDeleteRichAttachment(_ anchorID: String) {
        richSession?.pendingAttachmentDeleteID = anchorID
    }

    func confirmDeleteRichAttachment() {
        guard var rich = richSession,
              let targetID = rich.pendingAttachmentDeleteID,
              let currentDoc = rich.editableDocumentByStyleID[selectedStyleID]
                  ?? rich.integrityResultByStyleID[selectedStyleID]?.document
        else {
            richSession?.pendingAttachmentDeleteID = nil
            return
        }
        rich.editableDocumentByStyleID[selectedStyleID] = currentDoc.removingAttachment(id: targetID)
        rich.pendingAttachmentDeleteID = nil
        richSession = rich
    }

    func cancelDeleteRichAttachment() {
        richSession?.pendingAttachmentDeleteID = nil
    }

    func openRichAttachmentZoom(_ anchorID: String) {
        richSession?.zoomedAttachmentID = anchorID
    }

    func closeRichAttachmentZoom() {
        richSession?.zoomedAttachmentID = nil
    }

    private func clearRichSession() {
        if let contextID = richSession?.assetContextID, !contextID.isEmpty {
            RichAssetStore.shared.remove(id: contextID)
        }
        richSession = nil
    }

    private func verifyRichCompletion(for styleID: String) {
        guard var rich = richSession,
              let tab = coordinator.tabsByStyleID[styleID],
              tab.status == .completed
        else { return }

        let rawMarkup = tab.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let originalForVerify = rich.redactedOriginalDocument ?? rich.originalDocument
        var result = RichIntegrityVerifier.verify(original: originalForVerify, candidateMarkup: rawMarkup)

        if case let .valid(verifiedDoc) = result, !rich.redactionMap.isEmpty {
            switch RichRedactionBridge.restore(verifiedDoc, engine: redactionEngine, using: rich.redactionMap) {
            case let .restored(restoredDoc):
                result = .valid(restoredDoc)
            case let .incompletePlaceholders(missing, _):
                result = .invalid(missing.map { .missingProtectedSpan(span: $0) })
            }
        }

        rich.integrityResultByStyleID[styleID] = result
        if case let .valid(doc) = result {
            rich.editableDocumentByStyleID[styleID] = doc
        } else if !result.isValid {
            message = "部分图片、附件或链接锚点未完整保留，已阻止覆盖原富文本。"
        }
        richSession = rich
    }
}

/// Outcome of adopting one tab, before the record is written.
private enum AdoptionResult {
    case done(toast: MicroToastMessage, recordedText: String, accessibilityDenied: Bool)
    case unconfirmed
}
