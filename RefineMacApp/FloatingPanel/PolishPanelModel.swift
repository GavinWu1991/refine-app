import Foundation
import RefineCore
import RefineMacSystem

/// What the panel is showing right now, apart from the per-tone cards.
enum PanelPhase: Equatable {
    /// Nothing started yet (draft mode, or a draft waiting for the user to press 润色).
    case idle
    /// A polish session is streaming (or has finished) for the three tones.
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
    private(set) var cards: [ToneCard] = TonePreset.allCases.map { ToneCard(tone: $0) }
    private(set) var selectedTone: TonePreset = CandidatePreferences.default.defaultTone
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
    private let redactionEngine = RedactionEngine()

    /// Active in-memory redaction state for the current session; destroyed immediately on cancel/dismiss/adopt.
    private(set) var sessionRedaction: RedactionResult?
    private var streamingDisplayBuffers: [TonePreset: RedactionStreamDisplayBuffer] = [:]
    private(set) var maskedStreamingText: [TonePreset: String] = [:]
    private(set) var missingPlaceholdersByTone: [TonePreset: [String]] = [:]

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

    func displayText(for card: ToneCard) -> String {
        guard let redaction = sessionRedaction, redaction.hasRedactions else {
            return card.text
        }
        if card.status == .streaming {
            return maskedStreamingText[card.tone] ?? ""
        }
        return redactionEngine.maskedDisplayText(from: card.text, using: redaction.map)
    }

    func missingPlaceholders(for tone: TonePreset) -> [String] {
        missingPlaceholdersByTone[tone] ?? []
    }

    var hasMissingPlaceholdersForSelectedTone: Bool {
        !missingPlaceholders(for: selectedTone).isEmpty
    }

    var preferences: CandidatePreferences {
        preferenceStore.preferences
    }

    var selectedCard: ToneCard {
        cards.first { $0.tone == selectedTone } ?? ToneCard(tone: selectedTone)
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

    /// Credentials used by the current session, reused by single-card retries and adoption records.
    private var activeCredentials: LLMCredentials?
    /// Frozen source text for the active session, so edits to `sourceText` mid-stream do not skew diffs or retries.
    private var sessionSourceText = ""
    private var toneStreamTasks: [TonePreset: Task<Void, Never>] = [:]
    private var pendingEvents: [PolishSessionEvent] = []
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
        self.routingPolicyProvider = routingPolicyProvider
        self.slowCredentialsProvider = slowCredentialsProvider
        self.compiledCustomRules = compiledCustomRules
        self.copyText = copyText
        self.onAdopted = onAdopted
    }

    /// Loads a fresh capture. A selection starts its session immediately for `selectedTone` only;
    /// a draft waits for the user and opens expanded.
    func apply(_ selection: CapturedSelection, pointerLocation: (Double, Double) = (0, 0)) {
        cancelSession()
        adoptTask?.cancel()
        adoptTask = nil
        activeAdoptToken = nil

        sourceText = selection.text
        sessionSourceText = selection.text
        capturedText = selection.text
        anchorID = selection.anchorID
        captureRoute = selection.route
        origin = selection.isDraft ? .draft : .selection
        appName = selection.appName
        bundleID = selection.bundleIdentifier
        isDraft = selection.isDraft
        isPartialPreview = selection.isPartialPreview
        selectedTone = preferences.tone(for: selection.bundleIdentifier)
        diffMode = preferences.diffMode
        isExpanded = selection.isDraft
        anchor = CandidateAnchorKind.resolve(
            selectionFrame: selection.frame,
            fieldFrame: selection.fieldFrame,
            pointerX: pointerLocation.0,
            pointerY: pointerLocation.1
        )
        cards = TonePreset.allCases.map { ToneCard(tone: $0) }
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

    /// Starts one session for `selectedTone` only with the chosen provider.
    /// The other two tone slots remain unstarted (`.queued`).
    /// A draft that is empty or only whitespace starts nothing and shows nothing.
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
        missingPlaceholdersByTone = [:]
        provider = fastTarget.providerID
        activeCredentials = ready
        phase = .running
        message = nil
        cards = TonePreset.allCases.map { ToneCard(tone: $0) }

        startStream(
            for: selectedTone,
            sessionID: id,
            source: outboundSource,
            provider: fastTarget.providerID,
            credentials: ready
        )
    }

    private func startStream(
        for tone: TonePreset,
        sessionID id: UUID,
        source: String,
        provider chosen: ModelProvider,
        credentials ready: LLMCredentials
    ) {
        guard let index = cards.firstIndex(where: { $0.tone == tone }) else { return }
        let attempt = cards[index].attempt
        toneStreamTasks[tone]?.cancel()
        if let map = sessionRedaction?.map, !map.isEmpty {
            streamingDisplayBuffers[tone] = RedactionStreamDisplayBuffer(map: map)
        } else {
            streamingDisplayBuffers.removeValue(forKey: tone)
        }
        maskedStreamingText[tone] = ""
        missingPlaceholdersByTone.removeValue(forKey: tone)
        let outboundSource = sessionRedaction?.redactedText ?? source
        let stream = runner.run(
            sessionID: id,
            client: Self.client(for: ready.wireProtocol),
            sourceText: outboundSource,
            credentials: ready,
            tones: [tone],
            attempts: [tone: attempt]
        )
        toneStreamTasks[tone] = consume(stream, tone: tone)
    }

    /// Re-runs one failed or empty card with a new attempt number. Other cards are untouched.
    func retry(_ tone: TonePreset) {
        guard let id = sessionID,
              let chosen = provider,
              let ready = activeCredentials,
              let index = cards.firstIndex(where: { $0.tone == tone }),
              isRetryable(cards[index].status)
        else { return }

        let next = cards[index].attempt + 1
        cards[index].restart(attempt: next)
        startStream(for: tone, sessionID: id, source: sessionSourceText, provider: chosen, credentials: ready)
    }

    func isStreamActive(for tone: TonePreset) -> Bool {
        toneStreamTasks[tone] != nil
    }

    /// Switches `selectedTone`. If the target tone is already completed in this session, shows it
    /// immediately with no network request. Otherwise cancels other in-flight streaming tones
    /// (discarding their partial output), bumps attempt, and starts only the target tone.
    func selectTone(_ tone: TonePreset) {
        selectedTone = tone
        message = nil

        guard phase == .running,
              let id = sessionID,
              let chosen = provider,
              let ready = activeCredentials,
              let targetIndex = cards.firstIndex(where: { $0.tone == tone })
        else { return }

        if cards[targetIndex].status == .completed {
            notifyCompactSizeIfNeeded()
            return
        }

        // Cancel other non-completed streaming tones when switching in compact mode (or anytime switching).
        if !isExpanded {
            for otherTone in TonePreset.allCases where otherTone != tone {
                if let task = toneStreamTasks.removeValue(forKey: otherTone) {
                    task.cancel()
                    if let otherIndex = cards.firstIndex(where: { $0.tone == otherTone }),
                       cards[otherIndex].status != .completed {
                        let nextAttempt = cards[otherIndex].attempt + 1
                        cards[otherIndex].restart(attempt: nextAttempt)
                    }
                }
            }
        }

        // If target is already streaming, keep it running.
        if toneStreamTasks[tone] != nil {
            return
        }

        let nextAttempt = cards[targetIndex].attempt + 1
        cards[targetIndex].restart(attempt: nextAttempt)
        startStream(for: tone, sessionID: id, source: sessionSourceText, provider: chosen, credentials: ready)
        notifyCompactSizeIfNeeded()
    }

    func cycleDiffMode() {
        if origin == .draft && !selectedCard.isAdoptable {
            return
        }
        diffMode = diffMode.next
        notifyCompactSizeIfNeeded()
    }

    func toggleExpanded() {
        isExpanded.toggle()
        onLayoutChanged(isExpanded)

        guard isExpanded,
              phase == .running,
              let id = sessionID,
              let chosen = provider,
              let ready = activeCredentials
        else { return }

        // Start any unstarted tone slots without re-running completed or already-streaming tones.
        for index in cards.indices {
            let tone = cards[index].tone
            if cards[index].status == .queued && toneStreamTasks[tone] == nil {
                let nextAttempt = cards[index].attempt + 1
                cards[index].restart(attempt: nextAttempt)
                startStream(for: tone, sessionID: id, source: sessionSourceText, provider: chosen, credentials: ready)
            }
        }
    }

    func cycleTone(backward: Bool = false) {
        let all = TonePreset.allCases
        guard let currentIndex = all.firstIndex(of: selectedTone) else { return }
        let nextIndex = (currentIndex + (backward ? all.count - 1 : 1)) % all.count
        selectTone(all[nextIndex])
    }

    func performPrimaryAction() {
        adopt(selectedTone, copyOnly: primaryActionCopies)
    }

    func performSecondaryAction() {
        guard origin == .selection else { return }
        adopt(selectedTone, copyOnly: !preferences.returnCopies)
    }

    func handleDraftCommandReturn() {
        guard origin == .draft else { return }
        guard !sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if phase == .running && sessionSourceText == sourceText {
            if selectedCard.isAdoptable {
                adopt(selectedTone, copyOnly: true)
            } else {
                message = Self.blockedMessage(for: selectedCard.status)
            }
        } else {
            startSession()
        }
    }

    func copySelectedRedacted() {
        adopt(selectedTone, copyOnly: true, copyRedacted: true)
    }

    /// Adopts one card.
    ///
    /// Copy writes trimmed plain text to the clipboard. Replace uses `ReplacementPlan.framed`.
    /// A failed replacement falls back to copying and records the adoption; `unconfirmed` keeps the panel open.
    func adopt(_ tone: TonePreset, copyOnly: Bool = false, copyRedacted: Bool = false) {
        guard adoptTask == nil else { return }
        guard let card = cards.first(where: { $0.tone == tone }) else { return }
        guard card.isAdoptable else {
            message = Self.blockedMessage(for: card.status)
            return
        }
        let rawBody = card.text.trimmingCharacters(in: .whitespacesAndNewlines)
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
                    missingPlaceholdersByTone[tone] = missing
                    message = "部分脱敏标记未完整保留，已阻止自动还原。可选择「以脱敏形式复制」或重试。"
                    return
                }
            }
        } else {
            finalUserText = rawBody
        }

        // Compute history-safe text (always masks high-risk secrets & redactInHistory custom rules when enabled)
        // and Slow Loop text (enforces cloud outbound redaction whenever Slow Loop targets a non-loopback endpoint).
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
                tone: tone,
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
                self.preferenceStore.remember(tone, in: bundle)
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
        toneStreamTasks.values.forEach { $0.cancel() }
        toneStreamTasks.removeAll()
        flushTask?.cancel()
        flushTask = nil
        pendingEvents = []
        sessionID = nil
        activeCredentials = nil
        clearRedactionSession()
        for index in cards.indices {
            cards[index].cancel()
        }
    }

    private func clearRedactionSession() {
        sessionRedaction = nil
        streamingDisplayBuffers = [:]
        maskedStreamingText = [:]
        missingPlaceholdersByTone = [:]
    }

    private func report(_ result: AdoptionResult) {
        switch result {
        case .done:
            break
        case .unconfirmed:
            message = "无法确认文字是否已经写入，原文可能已变化。可以改用「复制」。"
        }
    }

    private func isRetryable(_ status: ToneCardStatus) -> Bool {
        switch status {
        case .failed, .empty: true
        default: false
        }
    }

    private static func blockedMessage(for status: ToneCardStatus) -> String {
        switch status {
        case .queued, .streaming: "这一版还在生成。"
        case .failed: "这一版没有生成成功，可以先重试。"
        case .empty: "这一版没有结果。"
        case .cancelled: "这一版已取消。"
        case .completed: ""
        }
    }

    private func consume(_ stream: AsyncStream<PolishSessionEvent>, tone: TonePreset) -> Task<Void, Never> {
        Task { [weak self] in
            for await event in stream {
                self?.receive(event)
            }
            self?.toneStreamTasks.removeValue(forKey: tone)
        }
    }

    /// Queues an event and flushes at most every 33 ms, so token bursts do not re-render per token.
    private func receive(_ event: PolishSessionEvent) {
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
            guard let index = cards.firstIndex(where: { $0.tone == event.tone }) else { continue }
            let wasCompleted = cards[index].status == .completed
            cards[index].apply(event)
            switch event.kind {
            case .delta(let piece):
                if var buffer = streamingDisplayBuffers[event.tone] {
                    let emitted = buffer.append(piece)
                    streamingDisplayBuffers[event.tone] = buffer
                    maskedStreamingText[event.tone, default: ""].append(emitted)
                }
            case .finished:
                if var buffer = streamingDisplayBuffers[event.tone] {
                    let tail = buffer.finish()
                    streamingDisplayBuffers[event.tone] = buffer
                    maskedStreamingText[event.tone, default: ""].append(tail)
                }
            case .started, .failed:
                break
            }
            if !wasCompleted, cards[index].status == .completed {
                analyze(index)
            }
        }
        notifyCompactSizeIfNeeded()
    }

    private func notifyCompactSizeIfNeeded() {
        guard !isExpanded else { return }
        let card = selectedCard
        let displayText: String
        if card.status == .completed, let diff = card.diff {
            let rendered = diffMode.apply(to: diff).changes.map(\.text).joined()
            displayText = rendered.isEmpty ? card.text : rendered
        } else if !card.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            displayText = card.text
        } else if !sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            displayText = sourceText
        } else {
            displayText = message ?? ""
        }
        let hasExtra = (message != nil && !(message?.isEmpty ?? true)) || !card.missingSpans.isEmpty
        onCompactContentChanged(displayText, hasExtra)
    }

    /// Computes the word diff and missing protected spans for a completed card, off the main actor.
    /// The result is applied only if the same session, attempt, and text are still current.
    private func analyze(_ index: Int) {
        let card = cards[index]
        let sid = sessionID
        let redaction = sessionRedaction
        let rawSource = redaction?.redactedText ?? sessionSourceText
        let polished = card.text
        let attempt = card.attempt
        let tone = card.tone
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
                    tone: tone,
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
        tone: TonePreset,
        attempt: Int,
        polished: String,
        diff: WordDiff,
        missing: [ProtectedSpan],
        missingPlaceholders: [String]
    ) {
        guard sid != nil, sid == sessionID,
              let index = cards.firstIndex(where: { $0.tone == tone }),
              cards[index].status == .completed,
              cards[index].attempt == attempt,
              cards[index].text == polished
        else { return }
        cards[index].diff = diff
        cards[index].missingSpans = missing
        missingPlaceholdersByTone[tone] = missingPlaceholders
        if tone == selectedTone {
            notifyCompactSizeIfNeeded()
        }
    }

    private static func client(for wireProtocol: ProviderProtocol) -> any PolishStreaming {
        AnthropicClient.make(wireProtocol: wireProtocol)
    }
}

/// Outcome of adopting one card, before the record is written.
private enum AdoptionResult {
    case done(toast: MicroToastMessage, recordedText: String, accessibilityDenied: Bool)
    case unconfirmed
}
