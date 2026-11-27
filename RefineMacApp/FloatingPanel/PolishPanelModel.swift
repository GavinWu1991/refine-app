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
    private(set) var phase: PanelPhase = .idle
    private(set) var cards: [ToneCard] = TonePreset.allCases.map { ToneCard(tone: $0) }
    private(set) var provider: ModelProvider?
    private(set) var origin: PolishSessionOrigin = .selection
    private(set) var message: String?
    private(set) var appName: String?
    private(set) var isDraft = true
    private(set) var isPartialPreview = false
    private(set) var accessibilityTrusted = AccessibilityPermission.isTrusted()
    /// Current session ID. Events for any other session are dropped.
    private(set) var sessionID: UUID?

    /// Set by `PanelController`; runs after a successful adoption so the panel can close.
    var onFinished: @MainActor () -> Void = {}

    private let records: any PolishRecordRepository
    private let credentials: any ModelCredentialProviding
    private let providers: any ProviderSnapshotProviding
    private let runner = PolishSessionRunner()
    private let replacer: any TextReplacing
    private let copyText: @MainActor (String) -> Void
    private let onAdopted: @MainActor (PolishRecord, LLMCredentials) -> Void

    /// Credentials used by the current session, reused by single-card retries and adoption records.
    private var activeCredentials: LLMCredentials?
    /// Frozen source text for the active session, so edits to `sourceText` mid-stream do not skew diffs or retries.
    private var sessionSourceText = ""
    private var streamTasks: [Task<Void, Never>] = []
    private var pendingEvents: [PolishSessionEvent] = []
    private var flushTask: Task<Void, Never>?
    private var adoptTask: Task<Void, Never>?
    private var activeAdoptToken: UUID?

    /// The selection exactly as captured. Used to frame the replacement and to detect changes.
    private var capturedText = ""
    private var anchorID: String?
    private var captureRoute: CaptureRoute = .unavailable
    private var bundleID: String?

    init(
        records: any PolishRecordRepository,
        credentials: any ModelCredentialProviding,
        providers: any ProviderSnapshotProviding,
        replacer: any TextReplacing,
        copyText: @escaping @MainActor (String) -> Void,
        onAdopted: @escaping @MainActor (PolishRecord, LLMCredentials) -> Void
    ) {
        self.records = records
        self.credentials = credentials
        self.providers = providers
        self.replacer = replacer
        self.copyText = copyText
        self.onAdopted = onAdopted
    }

    /// Loads a fresh capture. A selection starts its session immediately; a draft waits for the user.
    func apply(_ selection: CapturedSelection) {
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
        cards = TonePreset.allCases.map { ToneCard(tone: $0) }
        provider = nil
        message = nil
        phase = .idle

        if selection.isPartialPreview {
            phase = .partialPreview
            message = "选区过长，请缩短后再试（这里只显示开头，不是全文）。"
        } else if selection.isDraft {
            message = "没有选区，可以直接输入草稿。"
        } else {
            startSession()
        }
        refreshAccessibility()
    }

    func refreshAccessibility() {
        accessibilityTrusted = AccessibilityPermission.isTrusted()
    }

    /// Starts one session for all three tones with the chosen provider.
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
        guard let chosen = ProviderSelection.choose(
            preferred: providers.preferredProvider(),
            states: providers.providerStates()
        ), let ready = try? credentials.credentials(for: chosen) else {
            phase = .noProvider
            message = nil
            return
        }

        let id = UUID()
        sessionID = id
        sessionSourceText = source
        provider = chosen
        activeCredentials = ready
        phase = .running
        message = nil
        cards = TonePreset.allCases.map { ToneCard(tone: $0) }

        let stream = runner.run(
            sessionID: id,
            client: Self.client(for: chosen),
            sourceText: source,
            credentials: ready,
            tones: TonePreset.allCases,
            attempts: [:]
        )
        streamTasks = [consume(stream)]
    }

    /// Re-runs one failed or empty card with a new attempt number. Other cards are untouched.
    func retry(_ tone: TonePreset) {
        guard let id = sessionID,
              let chosen = provider,
              let ready = (try? credentials.credentials(for: chosen)) ?? activeCredentials,
              let index = cards.firstIndex(where: { $0.tone == tone }),
              isRetryable(cards[index].status)
        else { return }
        activeCredentials = ready

        let next = cards[index].attempt + 1
        cards[index].restart(attempt: next)
        let stream = runner.run(
            sessionID: id,
            client: Self.client(for: chosen),
            sourceText: sessionSourceText,
            credentials: ready,
            tones: [tone],
            attempts: [tone: next]
        )
        streamTasks.append(consume(stream))
    }

    /// Adopts one card (Cmd+1/2/3 or the card's button).
    ///
    /// Selection mode replaces the captured text in the source app, unless `copyOnly` is set. Draft mode
    /// and `copyOnly` put the text on the clipboard. Only a confirmed replacement or copy is recorded.
    /// An unconfirmed or failed replacement keeps the panel open with a message.
    func adopt(_ tone: TonePreset, copyOnly: Bool = false) {
        guard adoptTask == nil else { return }
        guard let card = cards.first(where: { $0.tone == tone }) else { return }
        guard card.isAdoptable else {
            message = Self.blockedMessage(for: card.status)
            return
        }
        let body = card.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else {
            message = "这一版没有可采纳的文字。"
            return
        }
        guard let chosen = provider, let ready = activeCredentials else {
            message = "这一版已经不能采纳，请重新获取。"
            return
        }

        let replaceInSource = !copyOnly && origin == .selection
        let original = capturedText
        let anchor = anchorID
        let route = captureRoute
        let bundle = bundleID
        let source = sessionSourceText
        let appName = appName
        let finalText = replaceInSource
            ? ReplacementPlan.framed(original: original, polished: body)
            : body
        let token = UUID()
        activeAdoptToken = token
        message = nil

        adoptTask = Task { [weak self, replacer, copyText, records, onAdopted] in
            let result: AdoptionResult
            if replaceInSource {
                let outcome = await replacer.replaceSelection(
                    text: finalText,
                    original: original,
                    anchorID: anchor,
                    bundleIdentifier: bundle,
                    route: route
                )
                switch outcome {
                case .replaced:
                    result = .done
                case .unconfirmed:
                    result = .unconfirmed
                case .failed(let failure):
                    result = .failed(failure)
                }
            } else {
                copyText(finalText)
                result = .done
            }

            guard let self else { return }
            defer {
                if self.activeAdoptToken == token {
                    self.adoptTask = nil
                    self.activeAdoptToken = nil
                }
            }
            guard !Task.isCancelled, self.activeAdoptToken == token else { return }
            guard case .done = result else {
                self.report(result)
                return
            }

            let draft = PolishRecord.pendingDraft(
                sourceText: source,
                polishedText: finalText,
                tone: tone,
                targetLocale: nil,
                provider: chosen,
                model: ready.model,
                sourceAppBundleID: bundle,
                sourceAppName: appName
            )
            do {
                let adopted = try await AdoptPolish(records: records).execute(draft)
                CaptureAnchorStore.shared.clear()
                onAdopted(adopted, ready)
                self.message = replaceInSource ? "已替换。" : "已复制。"
                if !replaceInSource {
                    // Keep the panel up briefly so the user sees the "已复制" confirmation before dismissal.
                    try? await Task.sleep(for: .milliseconds(450))
                    guard !Task.isCancelled, self.activeAdoptToken == token else { return }
                }
                self.onFinished()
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
        streamTasks.forEach { $0.cancel() }
        streamTasks = []
        flushTask?.cancel()
        flushTask = nil
        pendingEvents = []
        sessionID = nil
        activeCredentials = nil
        for index in cards.indices {
            cards[index].cancel()
        }
    }

    private func report(_ result: AdoptionResult) {
        switch result {
        case .done:
            break
        case .unconfirmed:
            message = "无法确认文字是否已经写入，原文可能已变化。可以改用「仅复制」。"
        case .failed(let failure):
            if failure == .accessibilityDenied {
                refreshAccessibility()
            }
            message = replacementMessage(failure)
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

    private func consume(_ stream: AsyncStream<PolishSessionEvent>) -> Task<Void, Never> {
        Task { [weak self] in
            for await event in stream {
                self?.receive(event)
            }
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
            if !wasCompleted, cards[index].status == .completed {
                analyze(index)
            }
        }
    }

    /// Computes the word diff and missing protected spans for a completed card, off the main actor.
    /// The result is applied only if the same session, attempt, and text are still current.
    private func analyze(_ index: Int) {
        let card = cards[index]
        let sid = sessionID
        let source = sessionSourceText
        let polished = card.text
        let attempt = card.attempt
        let tone = card.tone
        Task.detached(priority: .utility) { [weak self] in
            let diff = WordDiffEngine.diff(original: source, polished: polished)
            let missing = ProtectedSpanLexer.missing(source: source, polished: polished)
            await MainActor.run {
                self?.applyAnalysis(
                    sessionID: sid,
                    tone: tone,
                    attempt: attempt,
                    polished: polished,
                    diff: diff,
                    missing: missing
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
        missing: [ProtectedSpan]
    ) {
        guard sid != nil, sid == sessionID,
              let index = cards.firstIndex(where: { $0.tone == tone }),
              cards[index].status == .completed,
              cards[index].attempt == attempt,
              cards[index].text == polished
        else { return }
        cards[index].diff = diff
        cards[index].missingSpans = missing
    }

    private static func client(for provider: ModelProvider) -> any PolishStreaming {
        switch provider {
        case .openai: OpenAICompatibleClient()
        case .anthropic: AnthropicClient()
        }
    }
}

/// Outcome of adopting one card, before the record is written.
private enum AdoptionResult {
    case done
    case unconfirmed
    case failed(ReplacementFailure)
}
