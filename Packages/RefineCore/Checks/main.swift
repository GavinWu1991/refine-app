import Foundation
import RefineCore

@main
enum RefineCoreChecks {
    static func main() async {
        identicalTextIsAllEqual()
        emptyDiffProducesNoChanges()
        protectedTokensStayWhole()
        applyingDifferenceRebuildsPolishedTokens()
        emptyKnowledgeArrayIsSuccess()
        invalidKnowledgeItemsFailValidation()
        openAIDeltaAndDone()
        capturePreviewKeepsShortText()
        capturePreviewTruncatesLongText()
        blankCaptureBecomesDraft()
        shortcutPolicyAcceptsCommandOrControl()
        shortcutPolicyRejectsOptionOnly()
        keyMaskHidesLongSecrets()
        keyMaskHidesShortSecrets()
        connectivityClassifiesHTTPStatus()
        fastLoopPromptsAreVersionTwo()
        providerSelectionCombinations()
        polishFailureClassification()
        await sessionRunnerMapsTonesIndependently()
        protectedSpanKindsAreWhole()
        plainWordsAreNotProtected()
        missingSpansCountOccurrences()
        tokenizationRoundTrips()
        diffIsDeterministicAndNeverEmpty()
        fixedDiffSamplesRebuildPolishedText()
        await streamCancellationStopsNetwork()
        replacementPlanRoutes()
        replacementFramingKeepsWhitespace()
        clipboardRestoreTruthTable()
        await cancelledSessionEmitsNoFailure()
        adoptionRequiresCompletedCard()
        sseTruncationIsNotAnError()
        staleAttemptEventsAreDropped()
        promptToneDiffersOnlyInToneLine()
        failureDescriptionOmitsRawBody()
        inStreamErrorIsAFailure()
        print("RefineCore checks passed")
    }
}

func expect(_ condition: Bool, _ message: String) {
    if !condition {
        fputs("FAIL \(message)\n", stderr)
        exit(1)
    }
}

private func identicalTextIsAllEqual() {
    let diff = WordDiffEngine.diff(original: "hello world", polished: "hello world")
    expect(diff.changes == [.equal("hello"), .equal(" "), .equal("world")], "identical diff")
}

private func emptyDiffProducesNoChanges() {
    expect(WordDiffEngine.diff(original: "", polished: "").changes.isEmpty, "empty diff")
}

private func protectedTokensStayWhole() {
    let tokens = WordDiffEngine.tokenize("use user_id in PROJ-123 and !482")
    expect(tokens.contains("user_id"), "snake_case token")
    expect(tokens.contains("PROJ-123"), "jira token")
    expect(tokens.contains("!482"), "merge request token")
}

private func applyingDifferenceRebuildsPolishedTokens() {
    let original = "hello world"
    let polished = "hello there"
    let originalTokens = WordDiffEngine.tokenize(original)
    let polishedTokens = WordDiffEngine.tokenize(polished)
    let difference = polishedTokens.difference(from: originalTokens).inferringMoves()
    expect(originalTokens.applying(difference) == polishedTokens, "collection difference applies")
    let rendered = WordDiffEngine.diff(original: original, polished: polished)
        .changes
        .filter {
            switch $0 {
            case .delete: false
            default: true
            }
        }
        .map(\.text)
        .joined()
    expect(rendered == polished, "rendered polished text")
}

private func emptyKnowledgeArrayIsSuccess() {
    let json = Data(#"{"schema_version":"1","knowledge_points":[]}"#.utf8)
    do {
        let points = try SlowLoopValidator.validate(jsonData: json)
        expect(points.isEmpty, "empty knowledge list")
    } catch {
        expect(false, "empty knowledge list threw \(error)")
    }
}

private func invalidKnowledgeItemsFailValidation() {
    let json = Data(#"{"schema_version":"1","knowledge_points":[{"kind":"nope","title":"","source_span":"","preferred_text":"","rationale":"","confidence":2}]}"#.utf8)
    do {
        _ = try SlowLoopValidator.validate(jsonData: json)
        expect(false, "invalid items should fail")
    } catch let error as SlowLoopValidationError {
        expect(error == .emptyAfterFilter, "expected emptyAfterFilter")
    } catch {
        expect(false, "unexpected error \(error)")
    }
}

private func capturePreviewKeepsShortText() {
    let selection = CapturePresentation.make(
        rawText: "hello",
        route: .direct,
        bundleIdentifier: nil,
        appName: nil,
        frame: nil
    )
    expect(selection.text == "hello", "short text kept")
    expect(!selection.isPartialPreview && !selection.isDraft && selection.route == .direct, "short text is complete")
}

private func capturePreviewTruncatesLongText() {
    let selection = CapturePresentation.make(
        rawText: String(repeating: "a", count: 20_001),
        route: .clipboard,
        bundleIdentifier: nil,
        appName: nil,
        frame: nil
    )
    expect(selection.isPartialPreview, "long text is partial")
    expect(selection.text.count == CapturePresentation.previewLength, "preview length")
    expect(selection.route == .clipboard && !selection.isDraft, "partial keeps route")
}

private func blankCaptureBecomesDraft() {
    let selection = CapturePresentation.make(
        rawText: " \n\t",
        route: .direct,
        bundleIdentifier: "com.example",
        appName: "Example",
        frame: nil
    )
    expect(selection.isDraft && selection.route == .unavailable && selection.text.isEmpty, "blank is draft")
    expect(!selection.isPartialPreview, "blank is not partial")
}

private func shortcutPolicyAcceptsCommandOrControl() {
    expect(
        GlobalShortcutPolicy.allows(hasPrimaryKey: true, hasCommand: true, hasControl: false),
        "command shortcut"
    )
    expect(
        GlobalShortcutPolicy.allows(hasPrimaryKey: true, hasCommand: false, hasControl: true),
        "control shortcut"
    )
}

private func shortcutPolicyRejectsOptionOnly() {
    expect(
        !GlobalShortcutPolicy.allows(hasPrimaryKey: true, hasCommand: false, hasControl: false),
        "option or shift-option"
    )
    expect(
        !GlobalShortcutPolicy.allows(hasPrimaryKey: false, hasCommand: true, hasControl: false),
        "modifiers without a key"
    )
}

private func keyMaskHidesLongSecrets() {
    let masked = KeyMask.display("sk-12345678")
    expect(masked.hasSuffix("5678"), "long key suffix")
    expect(masked.count == 11, "long key length")
    expect(!masked.contains("sk-"), "long key prefix hidden")
}

private func keyMaskHidesShortSecrets() {
    let masked = KeyMask.display("short")
    expect(masked == "•••••", "short key dots")
    expect(!masked.contains("s") && !masked.contains("h"), "short key has no original characters")
}

private func connectivityClassifiesHTTPStatus() {
    expect(ConnectivityStatus.classify(httpStatus: 200) == .accepted, "200 accepted")
    expect(ConnectivityStatus.classify(httpStatus: 204) == .accepted, "204 accepted")
    expect(ConnectivityStatus.classify(httpStatus: 401) == .rejected, "401 rejected")
    expect(ConnectivityStatus.classify(httpStatus: 403) == .rejected, "403 rejected")
    expect(ConnectivityStatus.classify(httpStatus: nil) == .unreachable, "timeout unreachable")
    expect(ConnectivityStatus.classify(httpStatus: 404) == .unreachable, "404 unreachable")
}

private func openAIDeltaAndDone() {
    let line = #"data: {"choices":[{"index":0,"delta":{"content":"Hi"},"finish_reason":null}]}"#
    expect(OpenAISSE.consume(line) == .delta("Hi"), "openai delta")
    expect(OpenAISSE.consume("data: [DONE]") == .done, "openai done")
}

private func fastLoopPromptsAreVersionTwo() {
    expect(FastLoopPrompts.version == "fast-loop-v2", "prompt version v2")
    expect(FastLoopPrompts.system.contains("Tone register"), "system has tone register")
    for tone in ["casual:", "technical:", "formal:"] {
        expect(FastLoopPrompts.system.contains(tone), "system mentions \(tone)")
    }
}

private func state(_ provider: ModelProvider, key: Bool = true, _ status: ConnectivityStatus, at: String?) -> ProviderState {
    ProviderState(provider: provider, hasKey: key, status: status, checkedAt: at)
}

private func providerSelectionCombinations() {
    expect(ProviderSelection.choose(preferred: nil, states: []) == nil, "no states")
    expect(
        ProviderSelection.choose(preferred: .openai, states: [
            state(.openai, .accepted, at: "2026-11-01T00:00:00Z"),
            state(.anthropic, .accepted, at: "2026-11-02T00:00:00Z"),
        ]) == .openai,
        "preferred accepted wins over newer"
    )
    expect(
        ProviderSelection.choose(preferred: .openai, states: [
            state(.openai, key: false, .accepted, at: "2026-11-01T00:00:00Z"),
            state(.anthropic, .accepted, at: "2026-11-02T00:00:00Z"),
        ]) == .anthropic,
        "preferred without key falls back"
    )
    expect(
        ProviderSelection.choose(preferred: .openai, states: [
            state(.openai, .rejected, at: "2026-11-03T00:00:00Z"),
            state(.anthropic, .accepted, at: "2026-11-02T00:00:00Z"),
        ]) == .anthropic,
        "preferred rejected falls back"
    )
    expect(
        ProviderSelection.choose(preferred: nil, states: [
            state(.openai, .accepted, at: "2026-11-01T00:00:00Z"),
            state(.anthropic, .accepted, at: "2026-11-02T00:00:00Z"),
        ]) == .anthropic,
        "most recent accepted without preference"
    )
    expect(
        ProviderSelection.choose(preferred: .openai, states: [
            state(.openai, .unreachable, at: nil),
            state(.anthropic, .notChecked, at: nil),
        ]) == nil,
        "nothing accepted is nil"
    )
}

private func polishFailureClassification() {
    expect(PolishFailure.classify(httpStatus: 401, body: "") == .authRejected, "401 auth")
    expect(PolishFailure.classify(httpStatus: 403, body: "") == .authRejected, "403 auth")
    expect(PolishFailure.classify(httpStatus: 402, body: "") == .quotaExhausted, "402 quota")
    expect(
        PolishFailure.classify(httpStatus: 429, body: #"{"error":{"code":"insufficient_quota"}}"#) == .quotaExhausted,
        "429 insufficient quota"
    )
    expect(PolishFailure.classify(httpStatus: 429, body: "") == .rateLimited, "429 rate")
    expect(PolishFailure.classify(httpStatus: 503, body: "") == .serverError, "503 server")
    expect(
        PolishFailure.classify(httpStatus: 400, body: #"{"error":{"message":"bad model"}}"#) == .provider(message: "bad model"),
        "400 provider message"
    )
    expect(PolishFailure.classify(error: URLError(.timedOut)) == .timedOut, "timeout")
    expect(PolishFailure.classify(error: URLError(.notConnectedToInternet)) == .network, "offline")
    expect(PolishFailure.isCancellation(CancellationError()), "cancellation error")
    expect(PolishFailure.isCancellation(URLError(.cancelled)), "url cancelled")
    expect(!PolishFailure.isCancellation(URLError(.timedOut)), "timeout is not cancellation")
}

/// Emits a different script per tone so one check covers success, no-delta, and auth failure.
private struct ScriptedClient: PolishStreaming {
    func stream(_ request: PolishRequest) -> AsyncThrowingStream<PolishChunk, Error> {
        AsyncThrowingStream { continuation in
            switch request.tone {
            case .casual:
                continuation.yield(.delta("Hi "))
                continuation.yield(.delta("there"))
                continuation.yield(.finished(truncated: false))
            case .technical:
                continuation.yield(.finished(truncated: false))
            case .formal:
                continuation.finish(throwing: PolishFailure.authRejected)
                return
            }
            continuation.finish()
        }
    }
}

private func sessionRunnerMapsTonesIndependently() async {
    let credentials = LLMCredentials(
        provider: .openai,
        apiKey: "test-key",
        baseURL: URL(string: "https://example.com/v1")!,
        model: "test-model"
    )
    let sessionID = UUID()
    let stream = PolishSessionRunner().run(
        sessionID: sessionID,
        client: ScriptedClient(),
        sourceText: "hi",
        credentials: credentials,
        tones: TonePreset.allCases,
        attempts: [:]
    )
    var cards: [TonePreset: ToneCard] = [:]
    for tone in TonePreset.allCases {
        cards[tone] = ToneCard(tone: tone)
    }
    for await event in stream {
        expect(event.sessionID == sessionID, "event carries session id")
        cards[event.tone]?.apply(event)
    }
    expect(cards[.casual]?.status == .completed, "casual completes")
    expect(cards[.casual]?.text == "Hi there", "casual streamed text")
    expect(cards[.technical]?.status == .failed(.emptyOrMalformed), "no delta is failure")
    expect(cards[.formal]?.status == .failed(.authRejected), "auth failure only affects its tone")
}

private func kindOf(_ text: String) -> ProtectedSpan.Kind? {
    let spans = ProtectedSpanLexer.spans(in: text)
    return spans.count == 1 && spans[0].text == text ? spans[0].kind : nil
}

private func protectedSpanKindsAreWhole() {
    expect(kindOf("`git rebase -i`") == .backtickCode, "backtick code")
    expect(kindOf("https://example.com/a?b=c") == .url, "url")
    expect(kindOf("alice.chen@example.com") == .email, "email")
    expect(kindOf("PROJ-123") == .jiraKey, "jira key")
    expect(kindOf("!482") == .gitlabMergeRequest, "gitlab mr")
    expect(kindOf("MR!482") == .prefixedMergeRequest, "prefixed mr")
    expect(kindOf("#482") == .githubNumber, "github number")
    expect(kindOf("@alice") == .mention, "mention")
    expect(kindOf("API_TIMEOUT") == .screamingSnake, "screaming snake")
    expect(kindOf("user_id") == .snakeCase, "snake case")
    expect(kindOf("getUserName") == .camelOrPascal, "camel case")
    expect(kindOf("iPhone") == .camelOrPascal, "lower camel with capital")

    // Sentence-ending period after an email stays separate so the email is still recognized.
    let sentenceSpans = ProtectedSpanLexer.spans(in: "Please contact alice.chen@example.com.")
    expect(sentenceSpans.count == 1 && sentenceSpans[0].kind == .email && sentenceSpans[0].text == "alice.chen@example.com", "email before period")
    expect(kindOf("bad@host.1") == nil && kindOf("a@b.c") == nil, "email requires alphabetic TLD of length >= 2")
}

private func plainWordsAreNotProtected() {
    for word in ["hello", "Hello", "World", "meeting", "tomorrow"] {
        expect(ProtectedSpanLexer.spans(in: word).isEmpty, "plain word \(word) is not protected")
    }
    expect(ProtectedSpanLexer.spans(in: "please review the draft").isEmpty, "plain sentence")
}

private func missingSpansCountOccurrences() {
    let source = "use user_id and user_id, ping @alice"
    let polished = "use user_id and ping @alice"
    let missing = ProtectedSpanLexer.missing(source: source, polished: polished).map(\.text)
    expect(missing == ["user_id"], "second user_id is missing")

    expect(ProtectedSpanLexer.missing(source: source, polished: source).isEmpty, "identical keeps all")
    expect(
        ProtectedSpanLexer.missing(source: "see PROJ-123", polished: "see proj-123").map(\.text) == ["PROJ-123"],
        "case change counts as missing"
    )
    expect(
        ProtectedSpanLexer.missing(source: "use user_id", polished: "use user_ids").map(\.text) == ["user_id"],
        "pluralized identifier counts as missing"
    )
    expect(
        ProtectedSpanLexer.missing(source: "see PROJ-12", polished: "see PROJ-123").map(\.text) == ["PROJ-12"],
        "mutated ticket suffix counts as missing"
    )
    expect(
        ProtectedSpanLexer.missing(source: "use user_id and ping @alice", polished: "use user_id. Please ping @alice.").isEmpty,
        "trailing punctuation still counts as kept"
    )
    expect(
        ProtectedSpanLexer.missing(source: "请使用 user_id", polished: "请用user_id处理").isEmpty,
        "CJK adjacent to identifier still counts as kept"
    )
}

private func tokenizationRoundTrips() {
    let samples = [
        "", " ", "hello", "a\n\nb", "中文 与 English 混排", "emoji 🙂 text", "`code` and https://x.io/y?z",
        "  leading and trailing  ", "!@#$%^&*()", "PROJ-1 MR!2 #3 @4 user_id getUserName",
    ]
    for sample in samples {
        let rebuilt = ProtectedSpanLexer.tokens(in: sample).map { String(sample[$0.range]) }.joined()
        expect(rebuilt == sample, "tokens rebuild \(sample.debugDescription)")
    }
}

private func diffIsDeterministicAndNeverEmpty() {
    let original = "Please ship `user_id` fix to PROJ-42 today."
    let polished = "Could you ship the `user_id` fix for PROJ-42 today?"
    let first = WordDiffEngine.diff(original: original, polished: polished)
    for _ in 0..<100 {
        expect(WordDiffEngine.diff(original: original, polished: polished) == first, "repeat diff is stable")
    }
    let emptyVsText = WordDiffEngine.diff(original: "", polished: "hello")
    expect(emptyVsText.changes.allSatisfy { !$0.text.isEmpty }, "no empty change tokens")
    expect(WordDiffEngine.diff(original: "hello", polished: "").changes.allSatisfy { !$0.text.isEmpty }, "no empty deletes")
    expect(WordDiffEngine.diff(original: "same text", polished: "same text").isUnchanged, "identical is unchanged")
    expect(!WordDiffEngine.diff(original: "a b", polished: "a c").isUnchanged, "edited is changed")
}

private func fixedDiffSamplesRebuildPolishedText() {
    let pairs: [(String, String)] = [
        ("hello world", "hello there"),
        ("Please ship `user_id` fix to PROJ-42.", "Could you ship the `user_id` fix for PROJ-42?"),
        ("ping @alice about !482", "Ping @alice about MR!482"),
        ("see https://example.com/doc now", "see https://example.com/doc right now"),
        ("write to alice.chen@example.com", "email alice.chen@example.com"),
        ("fix #482 before standup", "please fix #482 before the standup"),
        ("the API_TIMEOUT is too low", "the API_TIMEOUT value is too low"),
        ("getUserName returns null", "getUserName returns nothing"),
        ("中文 和 English", "中文和English"),
        ("line one\n\nline two", "line one\nline two"),
        ("same", "same"),
        ("punctuation!!!", "punctuation."),
        ("alpha beta gamma", "gamma beta alpha"),
        ("", "new text"),
        ("old text", ""),
        ("emoji 🙂 here", "emoji 🙂 there"),
        ("  spaced  out  ", "spaced out"),
        ("PROJ-1 and PROJ-2", "PROJ-2 and PROJ-1"),
        ("one two three four", "one three"),
        ("ship it now", "Ship it now."),
        ("a b c d e f", "a c e"),
        ("use snake_case_name", "use snake_case_name"),
        ("CamelCase here", "Camel case here"),
        ("https://a.io and https://b.io", "https://b.io and https://a.io"),
        ("keep `x`", "keep `y`"),
        ("I think we should go", "We should go"),
        ("tab\tseparated", "tab separated"),
        ("mixed 中英 words", "mixed 中英 terms"),
        ("MR!1 MR!2", "MR!2"),
        ("@a @b @c", "@a @c"),
    ]
    expect(pairs.count == 30, "30 fixed samples")
    for (original, polished) in pairs {
        let originalTokens = WordDiffEngine.tokenize(original)
        let polishedTokens = WordDiffEngine.tokenize(polished)
        let difference = polishedTokens.difference(from: originalTokens).inferringMoves()
        expect(
            originalTokens.applying(difference) == polishedTokens,
            "collection difference applies for \(original.debugDescription)"
        )

        let diff = WordDiffEngine.diff(original: original, polished: polished)
        let rebuiltPolished = diff.changes
            .filter {
                if case .delete = $0 { false } else { true }
            }
            .map(\.text)
            .joined()
        expect(rebuiltPolished == polished, "polished side rebuilds for \(original.debugDescription)")

        let hasMove = diff.changes.contains {
            if case .move = $0 { true } else { false }
        }
        if !hasMove {
            let rebuiltOriginal = diff.changes
                .filter {
                    switch $0 {
                    case .equal, .delete: true
                    case .insert, .move: false
                    }
                }
                .map(\.text)
                .joined()
            expect(rebuiltOriginal == original, "original side rebuilds for \(original.debugDescription)")
        }

        // Protected spans must appear whole inside a single WordChange, never split across adjacent items.
        let changeTexts = Set(diff.changes.map(\.text))
        for span in ProtectedSpanLexer.spans(in: original) + ProtectedSpanLexer.spans(in: polished) {
            expect(changeTexts.contains(span.text), "protected span \(span.text) stays whole")
        }

        let selfDiff = WordDiffEngine.diff(original: original, polished: original)
        expect(selfDiff.isUnchanged && selfDiff.changes.map(\.text).joined() == original, "identical pair is all equal")
    }
}

private func replacementPlanRoutes() {
    for bundle in ["com.google.Chrome", "com.microsoft.teams2", "com.microsoft.teams",
                   "com.microsoft.edgemac", "com.microsoft.edgemac.Beta",
                   "com.tinyspeck.slackmacgap", "com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92"] {
        expect(ReplacementPlan.strategy(bundleID: bundle, route: .direct) == .pasteFirst, "\(bundle) pastes first")
    }
    for bundle in ["com.apple.TextEdit", "com.apple.Notes"] {
        expect(ReplacementPlan.strategy(bundleID: bundle, route: .direct) == .axThenPaste, "\(bundle) uses AX first")
    }
    expect(ReplacementPlan.strategy(bundleID: "com.apple.TextEdit", route: .clipboard) == .pasteFirst, "clipboard route pastes")
    expect(ReplacementPlan.strategy(bundleID: nil, route: .direct) == .axThenPaste, "unknown app uses AX first")
}

private func replacementFramingKeepsWhitespace() {
    expect(ReplacementPlan.framed(original: "hello", polished: "Hi there.") == "Hi there.", "no edges")
    expect(ReplacementPlan.framed(original: "  hello  ", polished: "Hi there.") == "  Hi there.  ", "spaces kept")
    expect(ReplacementPlan.framed(original: "hello\n", polished: "Hi there.\n\n") == "Hi there.\n", "trailing newline kept")
    expect(ReplacementPlan.framed(original: "\n\nhello", polished: "  Hi.  ") == "\n\nHi.", "leading newlines kept")
    expect(ReplacementPlan.framed(original: "a", polished: "line one\nline two") == "line one\nline two", "inner newlines kept")
    expect(ReplacementPlan.framed(original: "   ", polished: "x") == "x", "whitespace-only original")
}

private func clipboardRestoreTruthTable() {
    expect(ClipboardRestorePolicy.shouldRestore(expectedChangeCount: 7, currentChangeCount: 7), "unchanged restores")
    expect(!ClipboardRestorePolicy.shouldRestore(expectedChangeCount: 7, currentChangeCount: 8), "newer copy is kept")
    expect(!ClipboardRestorePolicy.shouldRestore(expectedChangeCount: 7, currentChangeCount: 6), "older count is kept")
}

/// Yields one delta, then waits until cancelled.
private struct StallingClient: PolishStreaming {
    func stream(_ request: PolishRequest) -> AsyncThrowingStream<PolishChunk, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                continuation.yield(.delta("A"))
                do {
                    try await Task.sleep(for: .seconds(30))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: CancellationError())
                }
            }
            continuation.onTermination = { @Sendable _ in
                task.cancel()
            }
        }
    }
}

private func cancelledSessionEmitsNoFailure() async {
    let credentials = LLMCredentials(
        provider: .openai,
        apiKey: "test-key",
        baseURL: URL(string: "https://example.com/v1")!,
        model: "test-model"
    )
    let stream = PolishSessionRunner().run(
        sessionID: UUID(),
        client: StallingClient(),
        sourceText: "hi",
        credentials: credentials,
        tones: TonePreset.allCases,
        attempts: [:]
    )
    let consumer = Task { () -> [PolishSessionEvent] in
        var events: [PolishSessionEvent] = []
        for await event in stream {
            events.append(event)
        }
        return events
    }
    try? await Task.sleep(for: .milliseconds(150))
    consumer.cancel()
    let events = await consumer.value
    let failures = events.filter {
        if case .failed = $0.kind { true } else { false }
    }
    expect(failures.isEmpty, "cancelled session emits no failure")
    expect(!events.contains { if case .finished = $0.kind { true } else { false } }, "cancelled session finishes nothing")
}

private func adoptionRequiresCompletedCard() {
    let sessionID = UUID()
    func card(_ tone: TonePreset, _ kind: PolishSessionEvent.Kind, attempt: Int = 1) -> ToneCard {
        var card = ToneCard(tone: tone)
        card.apply(PolishSessionEvent(sessionID: sessionID, tone: tone, attempt: attempt, kind: kind))
        return card
    }
    var completed = ToneCard(tone: .casual)
    completed.apply(PolishSessionEvent(sessionID: sessionID, tone: .casual, attempt: 1, kind: .delta("Hi")))
    completed.apply(PolishSessionEvent(sessionID: sessionID, tone: .casual, attempt: 1, kind: .finished(truncated: false)))
    expect(completed.isAdoptable, "completed card is adoptable")

    var truncated = ToneCard(tone: .technical)
    truncated.apply(PolishSessionEvent(sessionID: sessionID, tone: .technical, attempt: 1, kind: .delta("Hi")))
    truncated.apply(PolishSessionEvent(sessionID: sessionID, tone: .technical, attempt: 1, kind: .finished(truncated: true)))
    expect(truncated.isAdoptable && truncated.truncated, "truncated card is adoptable")

    expect(!ToneCard(tone: .formal).isAdoptable, "queued card is not adoptable")
    expect(!card(.formal, .started).isAdoptable, "streaming card is not adoptable")
    expect(!card(.formal, .failed(.network)).isAdoptable, "failed card is not adoptable")
    expect(!card(.formal, .finished(truncated: false)).isAdoptable, "empty card is not adoptable")
    var cancelled = ToneCard(tone: .casual)
    cancelled.cancel()
    expect(!cancelled.isAdoptable, "cancelled card is not adoptable")
}

private func sseTruncationIsNotAnError() {
    let openAI = #"data: {"choices":[{"index":0,"delta":{},"finish_reason":"length"}]}"#
    expect(OpenAISSE.consume(openAI) == .truncated, "openai length is truncation")
    var parser = AnthropicSSEParser()
    _ = parser.consume("event: message_delta")
    let anthropic = parser.consume(#"data: {"type":"message_delta","delta":{"stop_reason":"max_tokens"}}"#)
    expect(anthropic == .truncated, "anthropic max_tokens is truncation")
    var typelessParser = AnthropicSSEParser()
    let anthropicByType = typelessParser.consume(#"data: {"type":"message_delta","delta":{"stop_reason":"max_tokens"}}"#)
    expect(anthropicByType == .truncated, "anthropic max_tokens works by type without event header")
}

private func staleAttemptEventsAreDropped() {
    let sessionID = UUID()
    var card = ToneCard(tone: .formal)
    card.apply(PolishSessionEvent(sessionID: sessionID, tone: .formal, attempt: 1, kind: .failed(.network)))
    card.restart(attempt: 2)
    let staleApplied = card.apply(PolishSessionEvent(sessionID: sessionID, tone: .formal, attempt: 1, kind: .delta("old")))
    expect(!staleApplied && card.text.isEmpty, "old attempt is dropped")
    let freshApplied = card.apply(PolishSessionEvent(sessionID: sessionID, tone: .formal, attempt: 2, kind: .delta("new")))
    expect(freshApplied && card.text == "new", "current attempt is applied")
    let otherTone = card.apply(PolishSessionEvent(sessionID: sessionID, tone: .casual, attempt: 2, kind: .delta("x")))
    expect(!otherTone, "other tone is dropped")
}

private func promptToneDiffersOnlyInToneLine() {
    expect(
        FastLoopPrompts.system.contains("Do not translate, pluralize, or reformat those spans."),
        "system keeps the protected-span sentence"
    )
    let lines: [TonePreset: [String]] = Dictionary(uniqueKeysWithValues: TonePreset.allCases.map { tone in
        (tone, FastLoopPrompts.userMessage(source: "same draft", tone: tone, targetLocale: nil).components(separatedBy: "\n"))
    })
    let nonTone = TonePreset.allCases.map { tone in lines[tone]!.filter { !$0.hasPrefix("Tone:") } }
    expect(nonTone.allSatisfy { $0 == nonTone[0] }, "user messages differ only in the Tone line")
    expect(
        Set(TonePreset.allCases.map { lines[$0]!.first { $0.hasPrefix("Tone:") } ?? "" }).count == 3,
        "each tone has its own Tone line"
    )
    expect(
        FastLoopPrompts.userMessage(source: "x", tone: .casual, targetLocale: nil).contains("\nTarget language: keep\n"),
        "target language defaults to keep"
    )
}

private func failureDescriptionOmitsRawBody() {
    let failure = PolishFailure.classify(httpStatus: 418, body: "sk-SECRET-123 raw response body")
    expect(failure == .provider(message: "请求被拒绝（HTTP 418）。"), "raw body is not used as the message")
    expect(!"\(failure)".contains("SECRET"), "description has no secret")
    expect(
        !"\(PolishFailure.classify(httpStatus: 401, body: "sk-SECRET-123"))".contains("SECRET"),
        "auth failure description has no body"
    )
}

private func inStreamErrorIsAFailure() {
    let line = #"data: {"error":{"message":"quota gone"}}"#
    expect(OpenAISSE.consume(line) == .failure("quota gone"), "openai in-stream error")
}
