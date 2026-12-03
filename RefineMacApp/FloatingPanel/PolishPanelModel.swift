import Foundation
import RefineCore
import RefineMacSystem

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

@MainActor
@Observable
final class PolishPanelModel {
    /// The text shown in the editor and sent for polishing. In draft mode the user types here.
    var sourceText = ""
    var isRedactionPopoverPresented = false
    private(set) var phase: PanelPhase = .idle
    private(set) var coordinator = StyleSessionCoordinatorState()
    private(set) var diffMode: DiffDisplayMode = CandidatePreferences.default.diffMode
    private(set) var anchor: CandidateAnchorKind = .pointer(x: 0, y: 0)
    private(set) var isExpanded = false
    private(set) var provider: ModelProvider?
    private(set) var origin: PolishSessionOrigin = .selection
    private(set) var message: String?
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
    private let styleCatalogProvider: @MainActor () -> ResolvedStyleCatalog
    private let voiceProfileSummaryProvider: @MainActor () -> String?
    private let redactionEngine = RedactionEngine()

    /// Active in-memory redaction state for the current session; destroyed immediately on cancel/dismiss/adopt.
    private(set) var sessionRedaction: RedactionResult?
    private var streamingDisplayBuffers: [String: RedactionStreamDisplayBuffer] = [:]
    private(set) var maskedStreamingText: [String: String] = [:]
    private(set) var missingPlaceholdersByStyleID: [String: [String]] = [:]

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

    var maskedSourcePreview: String {
        guard let redaction = sessionRedaction, redaction.hasRedactions else {
            return sourceText
        }
        return redactionEngine.maskedDisplayText(from: redaction.redactedText, using: redaction.map)
    }

    func displayText(for tab: StyleTabSession) -> String {
        guard let redaction = sessionRedaction, redaction.hasRedactions else {
            return tab.text
        }
        if tab.status == .streaming {
            return maskedStreamingText[tab.id] ?? ""
        }
        return redactionEngine.maskedDisplayText(from: tab.text, using: redaction.map)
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

    var primaryActionCopies: Bool {
        origin == .draft ? true : preferences.returnCopies
    }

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
    private let credentials: any ModelCredentialProviding
    private let providers: any ProviderSnapshotProviding
    private let routingPolicyProvider: @Sendable () -> ModelRoutingPolicy
    private let slowCredentialsProvider: @Sendable () -> LLMCredentials?
    private let runner = PolishSessionRunner()
    private let replacer: any TextReplacing
    private let copyText: @MainActor (String) -> Void
    private let onAdopted: @MainActor (PolishRecord, LLMCredentials) -> Void

    /// Credentials used by the current session, reused by single-tab retries, lazy tabs, and adoption records.
    private var activeCredentials: LLMCredentials?
    /// Frozen source text for the active session, so edits to `sourceText` mid-stream do not skew diffs or retries.
    private var sessionSourceText = ""
    private var styleStreamTasks: [String: (token: UUID, task: Task<Void, Never>)] = [:]
    private var pendingEvents: [StyleSessionEvent] = []
    private var flushTask: Task<Void, Never>?
    private var adoptTask: Task<Void, Never>?
    private var activeAdoptToken: UUID?

    /// The selection exactly as captured. Used to frame the replacement and to detect changes.
    private var capturedText = ""
    private var anchorID: String?
    private var captureRoute: CaptureRoute = .unavailable

    init(
        records: any PolishRecordRepository,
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
        copyText: @escaping @MainActor (String) -> Void,
        onAdopted: @escaping @MainActor (PolishRecord, LLMCredentials) -> Void
    ) {
        self.records = records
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
        self.copyText = copyText
        self.onAdopted = onAdopted
    }

    /// Loads a fresh capture. A selection starts its session immediately for the resolved quick style only;
    /// a draft opens expanded and waits for explicit trigger without sending requests on Tab switches.
    func apply(_ selection: CapturedSelection, pointerLocation: (Double, Double) = (0, 0)) {
        cancelSession()
        adoptTask?.cancel()
        adoptTask = nil
        activeAdoptToken = nil

        let catalog = styleCatalogProvider()
        let nextOrigin: PolishSessionOrigin = selection.isDraft ? .draft : .selection
        let nextExpanded = selection.isDraft
        let preferredStyleID = preferences.resolvedQuickStyleID(
            for: selection.bundleIdentifier,
            quickCandidateIDs: catalog.quickStyleIDs
        )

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
        provider = nil
        message = nil
        phase = .idle

        if selection.isPartialPreview {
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
        cancelSession()
        if isPartialPreview {
            phase = .partialPreview
            message = "选区过长，不能当作全文润色。"
            return
        }
        let source = sourceText
        guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            if origin == .selection {
                message = "没有可润色的文本。"
            }
            return
        }
        let policy = routingPolicyProvider()
        guard let fastTarget = ProviderSelection.resolveFast(
            policy: policy,
            states: providers.providerStates()
        ),
              let ready = try? credentials.credentials(
                  for: fastTarget.providerID,
                  modelOverride: fastTarget.modelOverride
              )
        else {
            phase = .noProvider
            message = nil
            return
        }

        let id = UUID()
        sessionID = id
        sessionSourceText = source
        let isFastLoopLocalLoopback = EndpointPolicy.isLoopbackHost(ready.baseURL)
        let outboundSource: String
        if isFastLoopLocalLoopback {
            sessionRedaction = nil
            outboundSource = source
        } else {
            let redaction = redactionEngine.redact(
                source,
                preferences: privacyPreferenceStore.preferences,
                customRules: compiledCustomRules()
            )
            sessionRedaction = redaction
            outboundSource = redaction.redactedText
        }
        streamingDisplayBuffers = [:]
        maskedStreamingText = [:]
        missingPlaceholdersByStyleID = [:]
        provider = fastTarget.providerID
        activeCredentials = ready
        phase = .running
        message = nil

        let targetStyleID: String
        if origin == .draft {
            targetStyleID = coordinator.triggerDraftPolish(sessionID: id, sourceText: source)
        } else {
            targetStyleID = coordinator.startSelectionSession(sessionID: id, sourceText: source)
        }

        startStream(
            for: targetStyleID,
            sessionID: id,
            source: outboundSource,
            credentials: ready
        )
    }

    private func startStream(
        for styleID: String,
        sessionID id: UUID,
        source: String,
        credentials ready: LLMCredentials
    ) {
        guard let tab = coordinator.tabsByStyleID[styleID] else { return }
        let attempt = tab.attempt
        styleStreamTasks[styleID]?.task.cancel()
        if let map = sessionRedaction?.map, !map.isEmpty {
            streamingDisplayBuffers[styleID] = RedactionStreamDisplayBuffer(map: map)
        } else {
            streamingDisplayBuffers.removeValue(forKey: styleID)
        }
        maskedStreamingText[styleID] = ""
        missingPlaceholdersByStyleID.removeValue(forKey: styleID)
        let outboundSource = sessionRedaction?.redactedText ?? source
        let voiceProfileSummary = voiceProfileSummaryProvider()
        let stream = runner.runStyle(
            sessionID: id,
            client: Self.client(for: ready.wireProtocol),
            sourceText: outboundSource,
            voiceProfileSummary: voiceProfileSummary,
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
        let decision = coordinator.selectStyle(targetID)
        message = nil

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
            styleStreamTasks[id]?.task.cancel()
        }
        styleStreamTasks.removeAll()
        flushTask?.cancel()
        flushTask = nil
        pendingEvents = []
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

    func performPrimaryAction() {
        adopt(selectedStyleID, copyOnly: primaryActionCopies)
    }

    func performSecondaryAction() {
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
            message = Self.blockedMessage(for: tab.status)
            return
        }
        let rawBody = tab.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawBody.isEmpty else {
            message = "这一版没有可采纳的文字。"
            return
        }
        guard let chosen = provider, let ready = activeCredentials else {
            message = "这一版已经不能采纳，请重新获取。"
            return
        }

        let redaction = sessionRedaction
        let finalUserText: String
        if let redaction, redaction.hasRedactions {
            if copyRedacted {
                finalUserText = rawBody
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
            historySourceText = redactionEngine.historySafeText(from: redaction.redactedText, using: redaction.map)
            historyPolishedText = redactionEngine.historySafeText(from: rawBody, using: redaction.map)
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
        let framedText = ReplacementPlan.framed(original: original, polished: finalUserText)
        let token = UUID()
        activeAdoptToken = token
        message = nil

        adoptTask = Task { [weak self, replacer, copyText, records, onAdopted] in
            let result: AdoptionResult
            if replaceInSource {
                let outcome = await replacer.replaceSelection(
                    text: framedText,
                    original: original,
                    anchorID: anchorID,
                    bundleIdentifier: bundle,
                    route: route
                )
                switch outcome {
                case .replaced:
                    result = .done(toast: .replaced, recordedText: historyPolishedText, accessibilityDenied: false)
                case .unconfirmed:
                    result = .unconfirmed
                case .failed(let failure):
                    copyText(finalUserText)
                    result = .done(
                        toast: .copiedReplaceFallback,
                        recordedText: historyPolishedText,
                        accessibilityDenied: failure == .accessibilityDenied
                    )
                }
            } else {
                copyText(finalUserText)
                result = .done(toast: .copied, recordedText: historyPolishedText, accessibilityDenied: false)
            }

            guard let self else { return }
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

            let draft = PolishRecord.pendingDraft(
                sourceText: historySourceText,
                polishedText: recordedText,
                style: adoptedStyle,
                targetLocale: nil,
                provider: chosen,
                model: ready.model,
                sourceAppBundleID: bundle,
                sourceAppName: appName
            )
            do {
                let adopted = try await AdoptPolish(records: records).execute(
                    draft,
                    startExtraction: !isSlowDisabled
                )
                guard !Task.isCancelled, self.activeAdoptToken == token else { return }
                self.preferenceStore.remember(styleID: adoptedStyle.id, in: bundle)
                self.clearRedactionSession()
                CaptureAnchorStore.shared.clear()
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

    /// Stops the session and any adoption, clears the capture anchor, and emits nothing.
    /// Called by Esc, the close button, and a new capture. Output is discarded, not written back.
    func cancelAndDismiss() {
        adoptTask?.cancel()
        adoptTask = nil
        activeAdoptToken = nil
        cancelSession()
        CaptureAnchorStore.shared.clear()
    }

    private func cancelSession() {
        styleStreamTasks.values.forEach { $0.task.cancel() }
        styleStreamTasks.removeAll()
        flushTask?.cancel()
        flushTask = nil
        pendingEvents = []
        sessionID = nil
        activeCredentials = nil
        clearRedactionSession()
        coordinator.cancelAll()
    }

    private func cancelTaskAndClearBuffers(for styleID: String) {
        styleStreamTasks.removeValue(forKey: styleID)?.task.cancel()
        streamingDisplayBuffers.removeValue(forKey: styleID)
        maskedStreamingText.removeValue(forKey: styleID)
        missingPlaceholdersByStyleID.removeValue(forKey: styleID)
    }

    private func clearRedactionSession() {
        sessionRedaction = nil
        streamingDisplayBuffers = [:]
        maskedStreamingText = [:]
        missingPlaceholdersByStyleID = [:]
    }

    private func report(_ result: AdoptionResult) {
        switch result {
        case .done:
            break
        case .unconfirmed:
            message = "无法确认文字是否已经写入，原文可能已变化。可以改用「复制」。"
        }
    }

    private static func blockedMessage(for status: StyleTabStatus) -> String {
        switch status {
        case .idle: "这一版尚未生成，点击「润色」开始。"
        case .streaming: "这一版还在生成。"
        case .failed: "这一版没有生成成功，可以先重试。"
        case .empty: "这一版没有结果。"
        case .cancelled: "这一版已取消。"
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

    /// Queues an event and flushes at most every 33 ms, so token bursts do not re-render per token.
    private func receive(_ event: StyleSessionEvent) {
        guard event.sessionID == sessionID else { return }
        pendingEvents.append(event)
        guard flushTask == nil else { return }
        flushTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(33))
            } catch {
                return
            }
            self?.flush()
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
                if var buffer = streamingDisplayBuffers[event.styleID] {
                    let emitted = buffer.append(piece)
                    streamingDisplayBuffers[event.styleID] = buffer
                    maskedStreamingText[event.styleID, default: ""].append(emitted)
                }
            case .finished:
                if var buffer = streamingDisplayBuffers[event.styleID] {
                    let tail = buffer.finish()
                    streamingDisplayBuffers[event.styleID] = buffer
                    maskedStreamingText[event.styleID, default: ""].append(tail)
                }
            case .started, .failed:
                break
            }
            if !wasCompleted, coordinator.tabsByStyleID[event.styleID]?.status == .completed {
                analyze(styleID: event.styleID)
            }
        }
        notifyCompactSizeIfNeeded()
    }

    private func notifyCompactSizeIfNeeded() {
        guard !isExpanded else { return }
        let tab = selectedTab
        let displayText: String
        if tab.status == .completed, let diff = tab.diff {
            let rendered = diffMode.apply(to: diff).changes.map(\.text).joined()
            displayText = rendered.isEmpty ? tab.text : rendered
        } else if !tab.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            displayText = tab.text
        } else if !sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            displayText = sourceText
        } else {
            displayText = message ?? ""
        }
        let hasExtra = (message != nil && !(message?.isEmpty ?? true)) || !tab.missingSpans.isEmpty
        onCompactContentChanged(displayText, hasExtra)
    }

    /// Computes the word diff and missing protected spans for a completed tab, off the main actor.
    private func analyze(styleID: String) {
        guard let tab = coordinator.tabsByStyleID[styleID] else { return }
        let sid = sessionID
        let redaction = sessionRedaction
        let rawSource = redaction?.redactedText ?? sessionSourceText
        let polished = tab.text
        let attempt = tab.attempt
        let engine = redactionEngine
        Task.detached(priority: .utility) { [weak self] in
            let diffSource: String
            let diffPolished: String
            let missingPlaceholders: [String]
            if let redaction, redaction.hasRedactions {
                diffSource = engine.maskedDisplayText(from: redaction.redactedText, using: redaction.map)
                diffPolished = engine.maskedDisplayText(from: polished, using: redaction.map)
                if case .incompletePlaceholders(let missing, _) = engine.restore(polished, using: redaction.map) {
                    missingPlaceholders = missing
                } else {
                    missingPlaceholders = []
                }
            } else {
                diffSource = rawSource
                diffPolished = polished
                missingPlaceholders = []
            }
            let diff = WordDiffEngine.diff(original: diffSource, polished: diffPolished)
            let missing = ProtectedSpanLexer.missing(source: rawSource, polished: polished)
                .filter { $0.kind != .redactionPlaceholder }
            await MainActor.run {
                self?.applyAnalysis(
                    sessionID: sid,
                    styleID: styleID,
                    attempt: attempt,
                    polished: polished,
                    diff: diff,
                    missing: missing,
                    missingPlaceholders: missingPlaceholders
                )
            }
        }
    }

    private func applyAnalysis(
        sessionID sid: UUID?,
        styleID: String,
        attempt: Int,
        polished: String,
        diff: WordDiff,
        missing: [ProtectedSpan],
        missingPlaceholders: [String]
    ) {
        guard sid != nil, sid == sessionID else { return }
        coordinator.updateAnalysis(
            sessionID: sid,
            styleID: styleID,
            attempt: attempt,
            polished: polished,
            diff: diff,
            missing: missing
        )
        if coordinator.tabsByStyleID[styleID]?.status == .completed {
            missingPlaceholdersByStyleID[styleID] = missingPlaceholders
            if styleID == selectedStyleID {
                notifyCompactSizeIfNeeded()
            }
        }
    }

    private static func client(for wireProtocol: ProviderProtocol) -> any PolishStreaming {
        AnthropicClient.make(wireProtocol: wireProtocol)
    }
}

/// Outcome of adopting one tab, before the record is written.
private enum AdoptionResult {
    case done(toast: MicroToastMessage, recordedText: String, accessibilityDenied: Bool)
    case unconfirmed
}
