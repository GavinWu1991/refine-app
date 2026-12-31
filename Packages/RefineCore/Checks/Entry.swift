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
        fastLoopPromptsAreVersionThreeAndSlowLoopObligations()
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
        slowLoopValidatorCapAndIntegerConfidence()
        await slowLoopClientAttemptCountsAndSchema()
        await extractKnowledgeUnconfiguredAndClaimRejection()
        knowledgeArchiveFoldingAndClusters()
        candidateAnchorPlacementRules()
        diffDisplayModeFiltering()
        candidatePreferencesDefaultsAndPerAppMemory()
        capturedSelectionFieldFrameSemantics()
        guideStatusFormattingAndRules()
        runRedactionChecks()
        await runMultiProviderChecks()
        await runStructuredOutputCompatChecks()
        await runCustomPolishStylesChecks()
        await runUserVoiceProfileChecks()
        await runUsageTelemetryChecks()
        runBoundaryRepairChecks()
        runHistoryBilingualChecks()
        runSyntaxFixChecks()
        await runFastLoopLatencyChecks()
        await runPolishAccelerationChecks()
        await runRemoteUpdatesCatalogPricingChecks()
        runSmartModelRoutingChecks()
        runSceneToneAndSkipChecks()
        await runConsolidationChecks()
        runInstantTranslationChecks()
        runTranslationVaultChecks()
        runWeaknessArchiveAndMicroLearningChecks()
        runReadWriteFSRSReviewChecks()
        await runMultiCustomProvidersChecks()
        runOnboardingWizardChecks()
        runHotkeyLifecycleChecks()
        runRichTextChecks()
        runPerfOptimizationChecks()
        runWritingCoachAndVocabSRSChecks()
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

private func fastLoopPromptsAreVersionThreeAndSlowLoopObligations() {
    expect(FastLoopPrompts.version == "fast-loop-v8", "prompt version v8")
    expect(FastLoopPrompts.system.contains("{{SECRET_API_KEY_1}}"), "system protects redaction placeholders")
    expect(FastLoopPrompts.system.contains("Tone register"), "system has tone register")
    for tone in ["casual:", "technical:", "formal:"] {
        expect(FastLoopPrompts.system.contains(tone), "system mentions \(tone)")
    }
    for token in ["snake_case", "camelCase", "PascalCase", "SCREAMING_SNAKE_CASE", "backticks",
                  "PROJ-123", "!482", "#482", "MR!482", "URLs", "email addresses", "@mentions"] {
        expect(FastLoopPrompts.system.contains(token), "fast loop system mentions \(token)")
    }
    for surface in ["Slack", "Teams", "Jira", "GitLab", "browsers"] {
        expect(FastLoopPrompts.system.contains(surface), "fast loop system mentions \(surface)")
    }

    expect(SlowLoopSchema.version == "2", "slow loop schema version is 2")
    let schema = SlowLoopSchema.schemaObject()
    let props = schema["properties"] as? [String: Any]
    let kp = props?["knowledge_points"] as? [String: Any]
    let items = kp?["items"] as? [String: Any]
    let itemProps = items?["properties"] as? [String: Any]
    let kindEnum = (itemProps?["kind"] as? [String: Any])?["enum"] as? [String]
    expect(kindEnum == ["term", "phrasing", "tone", "glossary"], "slow loop schema has exactly 4 kinds")
    expect(SlowLoopSchema.systemWithInlineSchema.contains(SlowLoopSchema.system), "inline schema includes shared system prompt")
    expect(SlowLoopSchema.system.contains("Do not invent facts"), "slow loop forbids inventing facts")
    expect(SlowLoopSchema.system.contains("phrasing or glossary"), "slow loop routes grammar/expression fixes to phrasing or glossary")
    expect(SlowLoopSchema.system.contains("preferred_text") && SlowLoopSchema.system.contains("reuse the same phrasing"), "slow loop asks for stable preferred_text")
    expect(SlowLoopSchema.system.contains("reusable rule"), "slow loop asks for reusable rule rationale")
}

private func state(
    _ provider: ModelProvider,
    key: Bool = true,
    model: Bool = true,
    _ status: ConnectivityStatus,
    at: String?
) -> ProviderState {
    ProviderState(provider: provider, hasKey: key, hasModelName: model, status: status, checkedAt: at)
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
    expect(
        ProviderSelection.choose(preferred: .openai, states: [
            state(.openai, key: true, model: false, .accepted, at: "2026-11-03T00:00:00Z"),
        ]) == nil,
        "accepted with blank model name is not chosen"
    )
    expect(
        ProviderSelection.choose(preferred: .openai, states: [
            state(.openai, key: true, model: false, .accepted, at: "2026-11-03T00:00:00Z"),
            state(.anthropic, key: true, model: true, .accepted, at: "2026-11-02T00:00:00Z"),
        ]) == .anthropic,
        "blank model name falls back to usable provider"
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

private func slowLoopValidatorCapAndIntegerConfidence() {
    var items: [String] = []
    for i in 1...9 {
        let conf = i == 1 ? "1" : (i == 2 ? "0" : "0.75")
        items.append("""
        {"kind":"term","title":"Title \(i)","source_span":"","preferred_text":"Pref \(i)","rationale":"  ","confidence":\(conf)}
        """)
    }
    let json = Data("""
    {"schema_version":"1","knowledge_points":[\(items.joined(separator: ","))]}
    """.utf8)
    do {
        let points = try SlowLoopValidator.validate(jsonData: json)
        expect(points.count == 8, "9 valid items capped at 8")
        expect(points[0].title == "Title 1" && points[0].confidence == 1.0, "integer confidence 1 retained")
        expect(points[1].title == "Title 2" && points[1].confidence == 0.0, "integer confidence 0 retained")
        expect(points[7].title == "Title 8", "first 8 retained in order")
        expect(points[0].sourceSpan == nil && points[0].rationale == nil, "blank span/rationale become nil")
    } catch {
        expect(false, "valid 9 items threw \(error)")
    }

    let boolJSON = Data("""
    {"schema_version":"1","knowledge_points":[{"kind":"term","title":"T","source_span":"","preferred_text":"P","rationale":"","confidence":true}]}
    """.utf8)
    do {
        _ = try SlowLoopValidator.validate(jsonData: boolJSON)
        expect(false, "boolean confidence should be filtered out")
    } catch let error as SlowLoopValidationError {
        expect(error == .emptyAfterFilter, "boolean confidence causes emptyAfterFilter")
    } catch {
        expect(false, "unexpected error \(error)")
    }
}

private enum SlowLoopStubReply: Sendable {
    case http(status: Int, body: String)
    case error(URLError.Code)
}

private final class SlowLoopStubState: @unchecked Sendable {
    private let lock = NSLock()
    private var replies: [SlowLoopStubReply] = []
    private var capturedBodies: [String] = []
    private var count = 0

    func configure(_ newReplies: [SlowLoopStubReply]) {
        lock.lock()
        defer { lock.unlock() }
        replies = newReplies
        capturedBodies = []
        count = 0
    }

    func next(body: String) -> SlowLoopStubReply {
        lock.lock()
        defer { lock.unlock() }
        count += 1
        capturedBodies.append(body)
        if replies.isEmpty {
            return .http(status: 500, body: "{}")
        }
        return replies.removeFirst()
    }

    var requestCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    var bodies: [String] {
        lock.lock()
        defer { lock.unlock() }
        return capturedBodies
    }
}

private final class SlowLoopStubProtocol: URLProtocol {
    static let state = SlowLoopStubState()

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == "slowloop.test"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        let bodyData: Data
        if let direct = request.httpBody {
            bodyData = direct
        } else if let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = Data()
            var chunk = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let read = stream.read(&chunk, maxLength: chunk.count)
                if read <= 0 { break }
                buffer.append(chunk, count: read)
            }
            bodyData = buffer
        } else {
            bodyData = Data()
        }
        let bodyString = String(data: bodyData, encoding: .utf8) ?? ""
        let reply = Self.state.next(body: bodyString)
        switch reply {
        case .error(let code):
            client?.urlProtocol(self, didFailWithError: URLError(code))
        case .http(let status, let body):
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: status,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}
}

private func makeSlowLoopSession() -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [SlowLoopStubProtocol.self]
    return URLSession(configuration: config)
}

private func openAIReply(content: String, finishReason: String = "stop", refusalJSON: String = "null") -> String {
    let escaped = String(data: try! JSONSerialization.data(withJSONObject: [content]), encoding: .utf8)!
    let quotedContent = String(escaped.dropFirst().dropLast())
    return #"{"choices":[{"index":0,"message":{"role":"assistant","content":\#(quotedContent),"refusal":\#(refusalJSON)},"finish_reason":"\#(finishReason)"}]}"#
}

private func anthropicReply(content: String, stopReason: String = "end_turn") -> String {
    let escaped = String(data: try! JSONSerialization.data(withJSONObject: [content]), encoding: .utf8)!
    let quotedContent = String(escaped.dropFirst().dropLast())
    return #"{"content":[{"type":"text","text":\#(quotedContent)}],"stop_reason":"\#(stopReason)"}"#
}

private func slowLoopClientAttemptCountsAndSchema() async {
    let session = makeSlowLoopSession()
    let client = SlowLoopClient(session: session)
    let openAICreds = LLMCredentials(
        provider: .openai,
        apiKey: "test-key",
        baseURL: URL(string: "https://slowloop.test/v1")!,
        model: "gpt-test"
    )
    let anthropicCreds = LLMCredentials(
        provider: .anthropic,
        apiKey: "test-key",
        baseURL: URL(string: "https://slowloop.test")!,
        model: "claude-test"
    )
    let validPayload = #"{"schema_version":"1","knowledge_points":[{"kind":"phrasing","title":"Greeting","source_span":"hi","preferred_text":"Hello","rationale":"Formal","confidence":1}]}"#

    // 1. OpenAI: refusal null / empty is NOT refusal, succeeds in 1 request, request body has schema & no json_object
    SlowLoopStubProtocol.state.configure([
        .http(status: 200, body: openAIReply(content: validPayload, refusalJSON: "null")),
    ])
    do {
        let points = try await client.extract(source: "hi", polished: "Hello", credentials: openAICreds)
        expect(points.count == 1 && points[0].confidence == 1.0, "openai null refusal succeeds")
        expect(SlowLoopStubProtocol.state.requestCount == 1, "openai success takes 1 request")
        let reqBody = SlowLoopStubProtocol.state.bodies.first ?? ""
        expect(reqBody.contains("schema_version"), "openai request contains schema_version")
        for kind in ["term", "phrasing", "tone", "glossary"] {
            expect(reqBody.contains(kind), "openai request contains kind \(kind)")
        }
        expect(!reqBody.contains("json_object"), "openai request has no json_object")
    } catch {
        expect(false, "openai null refusal threw \(error)")
    }

    SlowLoopStubProtocol.state.configure([
        .http(status: 200, body: openAIReply(content: validPayload, refusalJSON: #""""#)),
    ])
    do {
        let points = try await client.extract(source: "hi", polished: "Hello", credentials: openAICreds)
        expect(points.count == 1, "openai empty refusal succeeds")
    } catch {
        expect(false, "openai empty refusal threw \(error)")
    }

    // 2. Continuously invalid body -> request count == 2
    SlowLoopStubProtocol.state.configure([
        .http(status: 200, body: openAIReply(content: "not json")),
        .http(status: 200, body: openAIReply(content: "still not json")),
        .http(status: 200, body: openAIReply(content: validPayload)),
    ])
    do {
        _ = try await client.extract(source: "hi", polished: "Hello", credentials: openAICreds)
        expect(false, "two invalid replies should throw")
    } catch {
        expect(SlowLoopStubProtocol.state.requestCount == 2, "invalid body stops at 2 requests")
    }

    // 3. HTTP 400 -> request count == 1
    SlowLoopStubProtocol.state.configure([
        .http(status: 400, body: #"{"error":{"message":"bad schema"}}"#),
        .http(status: 200, body: openAIReply(content: validPayload)),
    ])
    do {
        _ = try await client.extract(source: "hi", polished: "Hello", credentials: openAICreds)
        expect(false, "HTTP 400 should throw")
    } catch let error as LLMError {
        expect(error == .schemaRejected, "HTTP 400 is schemaRejected")
        expect(SlowLoopStubProtocol.state.requestCount == 1, "HTTP 400 stops at 1 request")
    } catch {
        expect(false, "HTTP 400 unexpected error \(error)")
    }

    // 4. Non-empty refusal (OpenAI & Anthropic) -> request count == 1
    SlowLoopStubProtocol.state.configure([
        .http(status: 200, body: openAIReply(content: "", refusalJSON: #""cannot help""#)),
        .http(status: 200, body: openAIReply(content: validPayload)),
    ])
    do {
        _ = try await client.extract(source: "hi", polished: "Hello", credentials: openAICreds)
        expect(false, "openai refusal should throw")
    } catch let error as LLMError {
        expect(error == .refused, "openai refusal error")
        expect(SlowLoopStubProtocol.state.requestCount == 1, "openai refusal stops at 1 request")
    } catch {
        expect(false, "openai refusal unexpected error \(error)")
    }

    SlowLoopStubProtocol.state.configure([
        .http(status: 200, body: anthropicReply(content: "", stopReason: "refusal")),
        .http(status: 200, body: anthropicReply(content: validPayload)),
    ])
    do {
        _ = try await client.extract(source: "hi", polished: "Hello", credentials: anthropicCreds)
        expect(false, "anthropic refusal should throw")
    } catch let error as LLMError {
        expect(error == .refused, "anthropic refusal error")
        expect(SlowLoopStubProtocol.state.requestCount == 1, "anthropic refusal stops at 1 request")
        let reqBody = SlowLoopStubProtocol.state.bodies.first ?? ""
        expect(reqBody.contains("schema_version") && !reqBody.contains("json_object"), "anthropic request schema check")
    } catch {
        expect(false, "anthropic refusal unexpected error \(error)")
    }

    // 5. Timeout -> request count == 1
    SlowLoopStubProtocol.state.configure([
        .error(.timedOut),
        .http(status: 200, body: openAIReply(content: validPayload)),
    ])
    do {
        _ = try await client.extract(source: "hi", polished: "Hello", credentials: openAICreds)
        expect(false, "timeout should throw")
    } catch {
        expect(SlowLoopStubProtocol.state.requestCount == 1, "timeout stops at 1 request")
    }

    // 6. First truncated, second valid -> request count == 2, points from second
    let secondPayload = #"{"schema_version":"1","knowledge_points":[{"kind":"term","title":"Second","source_span":"","preferred_text":"API","rationale":"","confidence":0.9}]}"#
    SlowLoopStubProtocol.state.configure([
        .http(status: 200, body: openAIReply(content: validPayload, finishReason: "length")),
        .http(status: 200, body: openAIReply(content: secondPayload, finishReason: "stop")),
    ])
    do {
        let points = try await client.extract(source: "hi", polished: "Hello", credentials: openAICreds)
        expect(SlowLoopStubProtocol.state.requestCount == 2, "truncated triggers repair")
        expect(points.count == 1 && points[0].title == "Second", "points come from second attempt")
    } catch {
        expect(false, "truncated + valid threw \(error)")
    }
}

private actor FakeRecordRepository: PolishRecordRepository {
    var rows: [String: PolishRecord] = [:]
    var pointsByRecord: [String: [KnowledgePoint]] = [:]
    var allowClaim = true

    func setAllowClaim(_ value: Bool) {
        allowClaim = value
    }

    func insert(_ record: PolishRecord) async throws {
        rows[record.id] = record
    }

    func insertAdopted(_ record: PolishRecord, at timestamp: String) async throws -> PolishRecord {
        var r = record
        r.adoptionState = AdoptionState.adopted
        r.adoptedAt = timestamp
        r.extractionState = ExtractionState.running
        rows[r.id] = r
        return r
    }

    func record(id: String) async throws -> PolishRecord? {
        rows[id]
    }

    func recent(limit: Int) async throws -> [PolishRecord] { [] }
    func search(_ query: String, limit: Int) async throws -> [PolishRecord] { [] }
    func softDelete(id: String, at timestamp: String) async throws {}
    func hideRecord(id: String, at timestamp: String) async throws -> Bool { false }
    func restoreRecord(id: String, at timestamp: String) async throws -> Bool { false }
    func userHiddenRecords() async throws -> [PolishRecord] { [] }
    func markAdopted(id: String, at timestamp: String) async throws -> Bool { false }
    func markExtraction(id: String, state: String, at timestamp: String) async throws {}
    func failStaleExtractions(olderThan timestamp: String, at now: String) async throws {}

    func completeExtraction(id: String, points: [KnowledgePoint], at timestamp: String) async throws -> Bool {
        guard var row = rows[id], row.extractionState == ExtractionState.running else { return false }
        row.extractionState = ExtractionState.succeeded
        row.extractionError = nil
        row.updatedAt = timestamp
        rows[id] = row
        pointsByRecord[id] = points
        return true
    }

    func failExtraction(id: String, error: ExtractionFailure, at timestamp: String) async throws -> Bool {
        guard var row = rows[id], row.extractionState == ExtractionState.running else { return false }
        row.extractionState = ExtractionState.failed
        row.extractionError = error.rawValue
        row.updatedAt = timestamp
        rows[id] = row
        return true
    }

    func claimRetry(id: String, at timestamp: String) async throws -> Bool {
        guard allowClaim, var row = rows[id], row.extractionState == ExtractionState.failed else { return false }
        row.extractionState = ExtractionState.running
        row.extractionError = nil
        row.updatedAt = timestamp
        rows[id] = row
        return true
    }
}

private func extractKnowledgeUnconfiguredAndClaimRejection() async {
    let session = makeSlowLoopSession()
    let client = SlowLoopClient(session: session)
    let repo = FakeRecordRepository()

    // 1. Missing credentials -> 0 HTTP requests, row becomes failed/unconfigured, source text preserved
    let rec1 = PolishRecord(
        id: UUID().uuidString.lowercased(),
        sourceText: "original text",
        polishedText: "Polished text.",
        sourceAppBundleID: nil,
        sourceAppName: nil,
        tone: "casual",
        targetLocale: nil,
        provider: "openai",
        model: "gpt-orig",
        promptVersion: FastLoopPrompts.version,
        adoptionState: AdoptionState.adopted,
        adoptedAt: "2026-11-28T10:00:00Z",
        extractionState: ExtractionState.running,
        extractionError: nil,
        createdAt: "2026-11-28T10:00:00Z",
        updatedAt: "2026-11-28T10:00:00Z",
        deletedAt: nil
    )
    try? await repo.insert(rec1)
    SlowLoopStubProtocol.state.configure([])
    let unconfiguredExtractor = ExtractKnowledge(records: repo, client: client, loadCredentials: { nil })
    await unconfiguredExtractor.execute(record: rec1)
    expect(SlowLoopStubProtocol.state.requestCount == 0, "unconfigured makes 0 HTTP requests")
    let updated1 = try? await repo.record(id: rec1.id)
    expect(updated1?.extractionState == ExtractionState.failed, "unconfigured marks failed")
    expect(updated1?.extractionError == ExtractionFailure.unconfigured.rawValue, "unconfigured error code")
    expect(updated1?.sourceText == "original text" && updated1?.polishedText == "Polished text.", "texts preserved")

    // 2. claimRetry returning false -> 0 HTTP requests
    await repo.setAllowClaim(false)
    SlowLoopStubProtocol.state.configure([])
    let configuredExtractor = ExtractKnowledge(records: repo, client: client, loadCredentials: {
        LLMCredentials(
            provider: .openai,
            apiKey: "test-key",
            baseURL: URL(string: "https://slowloop.test/v1")!,
            model: "gpt-test"
        )
    })
    let claimed = await configuredExtractor.retry(record: updated1!)
    expect(!claimed, "retry returns false when claim fails")
    expect(SlowLoopStubProtocol.state.requestCount == 0, "failed claim makes 0 HTTP requests")
}

private func makeArchivePoint(
    id: String,
    recordID: String?,
    kind: String,
    preferred: String,
    sourceSpan: String? = nil,
    rationale: String? = nil,
    confidence: Double? = 0.8,
    createdAt: String
) -> KnowledgePoint {
    KnowledgePoint(
        id: id,
        polishRecordID: recordID,
        kind: kind,
        title: "Title",
        sourceSpan: sourceSpan,
        preferredText: preferred,
        rationale: rationale,
        confidence: confidence,
        schemaVersion: "1",
        extractorProvider: "openai",
        extractorModel: "gpt-test",
        createdAt: createdAt,
        updatedAt: createdAt,
        deletedAt: nil
    )
}

private func knowledgeArchiveFoldingAndClusters() {
    let r1 = "rec-1"
    let r2 = "rec-2"
    let r3 = "rec-3"
    let r4 = "rec-4"

    let pR3UseWe = makeArchivePoint(
        id: "p-r3-1", recordID: r3, kind: "phrasing", preferred: "Use We",
        sourceSpan: "our side", rationale: "Lower confidence newer", confidence: 0.7,
        createdAt: "2026-11-28T10:06:00Z"
    )
    let pR2UseWeNewer = makeArchivePoint(
        id: "p-r2-2", recordID: r2, kind: "phrasing", preferred: "  use   we ",
        sourceSpan: "the team", rationale: "Prefer active we in updates.", confidence: 0.9,
        createdAt: "2026-11-28T10:05:00Z"
    )
    let pR2UseWeOlder = makeArchivePoint(
        id: "p-r2-1", recordID: r2, kind: "phrasing", preferred: "use we",
        sourceSpan: nil, rationale: "Same confidence older", confidence: 0.9,
        createdAt: "2026-11-28T10:04:00Z"
    )
    let pR1UseWe = makeArchivePoint(
        id: "p-r1-1", recordID: r1, kind: "phrasing", preferred: "use we",
        sourceSpan: "use our team", rationale: "Even older", confidence: 0.6,
        createdAt: "2026-11-28T10:03:00Z"
    )
    let pR3Glossary = makeArchivePoint(
        id: "p-r3-2", recordID: r3, kind: "glossary", preferred: "use we",
        sourceSpan: "our side", rationale: nil, confidence: 0.8,
        createdAt: "2026-11-28T10:02:00Z"
    )
    let pR4ShipIt = makeArchivePoint(
        id: "p-r4-1", recordID: r4, kind: "phrasing", preferred: "ship it",
        sourceSpan: "release this", rationale: "   ", confidence: 0.8,
        createdAt: "2026-11-28T10:01:00Z"
    )
    let pBlank = makeArchivePoint(
        id: "p-blank", recordID: r4, kind: "phrasing", preferred: "  \n\t ",
        sourceSpan: "x", rationale: "should be ignored", confidence: 0.9,
        createdAt: "2026-11-28T10:07:00Z"
    )

    let archive = KnowledgeArchive.build(from: [
        pR1UseWe, pR4ShipIt, pR3Glossary, pR2UseWeOlder, pR3UseWe, pR2UseWeNewer, pBlank,
    ])

    expect(archive.clusters.count == 3, "story 1 scenario 2 has 3 clusters")
    let top = archive.clusters[0]
    expect(top.kind == "phrasing" && top.foldKey == "use we", "top cluster is phrasing use we")
    expect(top.displayPreferred == "Use We", "displayPreferred comes from latest member")
    expect(top.frequency == 3, "frequency counts distinct records (3)")
    expect(top.pointCount == 4, "pointCount counts all members (4)")
    expect(top.rationale == "Prefer active we in updates.", "rationale picks highest confidence then newest")
    expect(
        top.members.map(\.id) == [pR3UseWe.id, pR2UseWeNewer.id, pR2UseWeOlder.id, pR1UseWe.id],
        "members sorted newest to oldest"
    )

    let defaultExamples = top.examples()
    expect(
        defaultExamples.shown.map(\.id) == [pR3UseWe.id, pR2UseWeNewer.id, pR2UseWeOlder.id],
        "default examples are latest 3"
    )
    expect(defaultExamples.remainingCount == 1, "remaining count is 1")

    let highlightedExamples = top.examples(highlighting: pR1UseWe.id)
    expect(
        highlightedExamples.shown.map(\.id) == [pR3UseWe.id, pR2UseWeNewer.id, pR1UseWe.id],
        "highlighted older point replaces oldest of top 3"
    )
    expect(highlightedExamples.remainingCount == 1, "highlighted remaining count stays 1")

    let glossaryUseWe = archive.cluster(id: KnowledgeClusterID(kind: "glossary", foldKey: "use we"))
    expect(glossaryUseWe?.frequency == 1 && glossaryUseWe?.rationale == nil, "glossary use we freq 1 and nil rationale")

    let shipIt = archive.cluster(id: KnowledgeClusterID(kind: "phrasing", foldKey: "ship it"))
    expect(shipIt?.frequency == 1 && shipIt?.rationale == nil, "ship it freq 1 and blank rationale becomes nil")

    let phrasingSummary = archive.summaries.first { $0.kind == "phrasing" }
    expect(
        phrasingSummary?.pointCount == 5 && phrasingSummary?.recordCount == 4 && phrasingSummary?.clusterCount == 2,
        "phrasing summary is 5 points, 4 records, 2 clusters"
    )

    let filtered = archive.filtered(by: "glossary")
    expect(filtered.count == 1 && filtered[0].kind == "glossary", "filter narrows cluster list")
    expect(archive.summaries.first { $0.kind == "phrasing" }?.pointCount == 5, "filtering does not change summaries")

    // Punctuation difference normalizes into the same cluster (027 KnowledgeNormalizer)
    let pPeriod = makeArchivePoint(
        id: "p-period", recordID: r4, kind: "phrasing", preferred: "use we.",
        createdAt: "2026-11-28T10:08:00Z"
    )
    let withPeriod = KnowledgeArchive.build(from: [pR3UseWe, pPeriod])
    expect(withPeriod.clusters.count == 1, "use we and use we. normalize into the same cluster")
}

private func candidateAnchorPlacementRules() {
    let primaryHeight = 900.0
    let visible = CandidateRect(x: 0, y: 0, width: 1440, height: 875)

    // Room above: selection at AX y=400, h=20 -> AppKit bottom=480, top=500 -> aboveY=509
    let midSelection = SelectionFrame(x: 200, y: 400, width: 120, height: 20)
    let above = CandidateAnchor.place(
        anchor: .selection(midSelection),
        panelWidth: 400,
        panelHeight: 112,
        primaryScreenHeight: primaryHeight,
        visibleFrame: visible
    )
    expect(!above.flippedBelow, "enough room above does not flip")
    expect(above.x == 200 && above.y == 509, "selection places 9pt above anchor")

    // Zero-height caret is a valid selection anchor
    let caret = SelectionFrame(x: 300, y: 400, width: 0, height: 0)
    let caretPlaced = CandidateAnchor.place(
        anchor: .selection(caret),
        panelWidth: 400,
        panelHeight: 112,
        primaryScreenHeight: primaryHeight,
        visibleFrame: visible
    )
    expect(!caretPlaced.flippedBelow && caretPlaced.x == 300 && caretPlaced.y == 509, "zero-height caret places above")

    // Near top edge: AX y=60, h=20 -> AppKit top=840, bottom=820; aboveY=849, +112=961 > 875 -> flip below
    // belowY = 820 - 9 - 112 = 699
    let topSelection = SelectionFrame(x: 1300, y: 60, width: 100, height: 20)
    let flipped = CandidateAnchor.place(
        anchor: .selection(topSelection),
        panelWidth: 400,
        panelHeight: 112,
        primaryScreenHeight: primaryHeight,
        visibleFrame: visible
    )
    expect(flipped.flippedBelow, "top edge flips below")
    expect(flipped.y == 699, "flipped places 9pt below anchor")
    expect(flipped.x == 1040, "horizontal position clamps inside visibleFrame")

    // Field fallback uses same above/flip rule
    let field = SelectionFrame(x: 100, y: 500, width: 300, height: 30)
    let fieldPlaced = CandidateAnchor.place(
        anchor: .field(field),
        panelWidth: 400,
        panelHeight: 112,
        primaryScreenHeight: primaryHeight,
        visibleFrame: visible
    )
    expect(!fieldPlaced.flippedBelow && fieldPlaced.x == 100 && fieldPlaced.y == 409, "field places 9pt above")

    // Pointer branch places 8pt above cursor when room allows, flipping below near top edge and clamping
    let pointerMid = CandidateAnchor.place(
        anchor: .pointer(x: 500, y: 500),
        panelWidth: 400,
        panelHeight: 112,
        primaryScreenHeight: primaryHeight,
        visibleFrame: visible
    )
    expect(!pointerMid.flippedBelow && pointerMid.x == 500 && pointerMid.y == 508, "pointer places 8pt above cursor")

    let pointerTop = CandidateAnchor.place(
        anchor: .pointer(x: 1350, y: 840),
        panelWidth: 400,
        panelHeight: 112,
        primaryScreenHeight: primaryHeight,
        visibleFrame: visible
    )
    expect(pointerTop.flippedBelow && pointerTop.x == 1040 && pointerTop.y == 720, "pointer flips below near top edge and clamps")

    // Resolution priority: selection > field > pointer
    expect(
        CandidateAnchorKind.resolve(selectionFrame: midSelection, fieldFrame: field, pointerX: 1, pointerY: 2)
            == .selection(midSelection),
        "selection wins over field"
    )
    expect(
        CandidateAnchorKind.resolve(selectionFrame: nil, fieldFrame: field, pointerX: 1, pointerY: 2)
            == .field(field),
        "field wins over pointer"
    )
    expect(
        CandidateAnchorKind.resolve(selectionFrame: nil, fieldFrame: nil, pointerX: 1, pointerY: 2)
            == .pointer(x: 1, y: 2),
        "pointer when no rect"
    )
}

private func diffDisplayModeFiltering() {
    let diff = WordDiff(changes: [
        .equal("Please"),
        .equal(" "),
        .delete("pls"),
        .insert("review"),
        .equal(" "),
        .move("today"),
    ])

    let full = DiffDisplayMode.full.apply(to: diff)
    expect(full == diff, "full mode returns diff unchanged")

    let insertsOnly = DiffDisplayMode.insertsOnly.apply(to: diff)
    expect(
        insertsOnly.changes == [.equal("Please"), .equal(" "), .insert("review"), .equal(" "), .equal("today")],
        "insertsOnly drops deletes and turns moves into equal"
    )

    let clean = DiffDisplayMode.clean.apply(to: diff)
    expect(
        clean.changes == [.equal("Please"), .equal(" "), .equal("review"), .equal(" "), .equal("today")],
        "clean drops deletes and converts remaining to equal"
    )
    expect(clean.isUnchanged, "clean result has only equal tokens")
    expect(DiffDisplayMode.full.next == .insertsOnly && DiffDisplayMode.insertsOnly.next == .clean && DiffDisplayMode.clean.next == .full, "diff mode cycles")
}

private func candidatePreferencesDefaultsAndPerAppMemory() {
    let defaults = CandidatePreferences.default
    expect(defaults.defaultTone == .technical, "default tone is technical")
    expect(defaults.diffMode == .full, "default diffMode is full")
    expect(defaults.returnCopies == true, "default returnCopies is true")
    expect(defaults.rememberPerApp == false, "default rememberPerApp is false")
    expect(defaults.toneByBundleID.isEmpty, "default toneByBundleID is empty")

    // Missing keys and bad values fall back; bad per-app entry dropped
    let badJSON = Data("""
    {
        "defaultTone": "bogus",
        "diffMode": "",
        "toneByBundleID": {
            "com.tinyspeck.slackmacgap": "casual",
            "com.bad.app": "unknown",
            "   ": "formal"
        }
    }
    """.utf8)
    let decoded = try? JSONDecoder().decode(CandidatePreferences.self, from: badJSON)
    expect(decoded != nil, "bad raw values still decode")
    expect(decoded?.defaultTone == .technical, "bad defaultTone falls back")
    expect(decoded?.diffMode == .full, "empty diffMode falls back")
    expect(decoded?.returnCopies == true, "missing returnCopies falls back")
    expect(decoded?.rememberPerApp == false, "missing rememberPerApp falls back")
    expect(decoded?.toneByBundleID == ["com.tinyspeck.slackmacgap": .casual], "only valid app entry kept")

    // When rememberPerApp is false, tone(for:) ignores table and remembering is a no-op
    var prefs = decoded!
    expect(prefs.tone(for: "com.tinyspeck.slackmacgap") == .technical, "disabled rememberPerApp ignores table")
    let unchanged = prefs.remembering(.formal, in: "com.apple.mail")
    expect(unchanged.toneByBundleID == prefs.toneByBundleID, "disabled rememberPerApp does not write")

    // Enable rememberPerApp
    prefs.rememberPerApp = true
    expect(prefs.tone(for: "com.tinyspeck.slackmacgap") == .casual, "enabled rememberPerApp reads table")
    expect(prefs.tone(for: "com.unknown.app") == .technical, "unknown app falls back to defaultTone")
    expect(prefs.tone(for: nil) == .technical && prefs.tone(for: "  ") == .technical, "empty bundleID falls back")

    // Remembering with empty bundleID does not write
    let afterEmpty = prefs.remembering(.formal, in: "")
    let afterNil = prefs.remembering(.formal, in: nil)
    expect(afterEmpty.toneByBundleID == prefs.toneByBundleID && afterNil.toneByBundleID == prefs.toneByBundleID, "empty bundleID does not write")

    // Remembering valid bundleID writes and preserves existing
    let updated = prefs.remembering(.formal, in: "com.apple.mail")
    expect(updated.tone(for: "com.apple.mail") == .formal, "remembered formal for mail")
    expect(updated.tone(for: "com.tinyspeck.slackmacgap") == .casual, "preserved slack entry")

    // Turning off rememberPerApp does not erase table
    var disabledAgain = updated
    disabledAgain.rememberPerApp = false
    expect(disabledAgain.tone(for: "com.apple.mail") == .technical, "turning off ignores table")
    expect(disabledAgain.toneByBundleID["com.apple.mail"] == .formal, "turning off does not erase table")
}

private func capturedSelectionFieldFrameSemantics() {
    let field = SelectionFrame(x: 10, y: 20, width: 300, height: 40)
    let withField = CapturePresentation.make(
        rawText: "hello",
        route: .direct,
        bundleIdentifier: "com.example",
        appName: "Example",
        frame: nil,
        fieldFrame: field
    )
    expect(withField.frame == nil && withField.fieldFrame == field && !withField.isDraft, "fieldFrame preserved")
    expect(CapturedSelection.emptyDraft.fieldFrame == nil, "emptyDraft has nil fieldFrame")
}

private func guideStatusFormattingAndRules() {
    expect(GuideStatus.summary(providerName: "OpenAI", modelName: "") == nil, "empty model name yields nil summary")
    expect(GuideStatus.summary(providerName: "OpenAI", modelName: "  \n\t ") == nil, "whitespace model name yields nil summary")
    let summary = GuideStatus.summary(providerName: "OpenAI", modelName: " gpt-4o-mini ")
    expect(summary == "OpenAI · gpt-4o-mini", "summary formats provider and trimmed model")

    expect(GuideStatus.menuModelLine(activeSummary: nil) == "模型配置未完成", "incomplete menu line")
    expect(GuideStatus.menuModelLine(activeSummary: summary) == "当前模型：OpenAI · gpt-4o-mini", "complete menu line")

    expect(GuideStatus.settingsStatus(activeSummary: nil) == "模型配置未完成", "incomplete settings line")
    expect(GuideStatus.settingsStatus(activeSummary: summary) == "当前生效：OpenAI · gpt-4o-mini", "complete settings line")

    expect(GuideStatus.menuAccessibilityLine(accessibilityGranted: false) == "辅助功能未授权", "untrusted accessibility line")
    expect(GuideStatus.menuAccessibilityLine(accessibilityGranted: true) == nil, "trusted accessibility omits line")

    expect(
        GuideStatus.menuLines(activeSummary: nil, accessibilityGranted: false)
            == ["模型配置未完成", "辅助功能未授权"],
        "incomplete and untrusted menu lines"
    )
    expect(
        GuideStatus.menuLines(activeSummary: summary, accessibilityGranted: true)
            == ["当前模型：OpenAI · gpt-4o-mini"],
        "complete and trusted menu lines omit granted badge"
    )
    expect(
        GuideStatus.menuLines(activeSummary: summary, accessibilityGranted: false, launchError: "数据库打开失败")
            == ["数据库打开失败"],
        "launchError exclusively occupies menu"
    )
    expect(
        GuideStatus.unauthorizedShortcutNotice
            == "需要辅助功能权限才能读取其他应用里的选中文字。可以先在草稿里输入，或前往系统设置开启权限。",
        "unauthorized shortcut notice matches contract"
    )
}

private func runWeaknessArchiveAndMicroLearningChecks() {
    patternKeyNormalizerRules()
    slowLoopSchemaV2AndLegacyCompatibility()
    weaknessOverviewRankingTrendAndApps()
    weaknessPatternClusteringAndUnclassified()
    diffAnnotationMatcherAnchoring()
    voicePositiveSamplesExcludeErrorCategories()
}

private func patternKeyNormalizerRules() {
    expect(PatternKeyNormalizer.normalize("  Discuss_Without About  ") == "discuss-without-about", "pattern key folds spaces and underscores")
    expect(PatternKeyNormalizer.normalize("--On__Not--In--") == "on-not-in", "pattern key collapses hyphens")
    expect(PatternKeyNormalizer.normalize("   ") == "", "blank pattern key becomes empty")
}

private func slowLoopSchemaV2AndLegacyCompatibility() {
    let schema = SlowLoopSchema.schemaObject()
    let versionEnum = (((schema["properties"] as? [String: Any])?["schema_version"] as? [String: Any])?["enum"] as? [String])
    expect(versionEnum == ["2"], "wire schema emits version 2")
    expect(SlowLoopSchema.systemWithInlineSchema.contains("\"schema_version\": \"2\""), "inline schema uses version 2")
    expect(SlowLoopSchema.system.contains("discuss-without-about"), "system prompt lists recommended pattern keys")

    let v2 = Data("""
    {"schema_version":"2","knowledge_points":[{
      "kind":"phrasing","title":"Discuss","title_zh":"讨论","source_span":"discuss about",
      "preferred_text":"discuss","preferred_zh":"讨论","rationale":"No about","rationale_zh":"discuss 后不加 about",
      "canonical_pattern":"discuss","canonical_rule_zh":"discuss 搭配","matched_concept_id":"",
      "error_category":"preposition","pattern_key":"Discuss Without About","pattern_title":"discuss 后不加 about",
      "micro_tip":"discuss + 宾语","confidence":0.91
    }]}
    """.utf8)
    do {
        let points = try SlowLoopValidator.validate(jsonData: v2, sourceText: "Please discuss about the timeline.")
        expect(points.count == 1, "v2 payload accepted")
        expect(points[0].errorCategory == "preposition", "v2 keeps error category")
        expect(points[0].patternKey == "Discuss Without About", "validator keeps raw pattern key")
        expect(points[0].microTip == "discuss + 宾语", "v2 keeps micro tip")
    } catch {
        expect(false, "v2 payload threw \(error)")
    }

    let legacy = Data(#"{"schema_version":"1","knowledge_points":[{"kind":"phrasing","title":"Greeting","source_span":"hi","preferred_text":"Hello","rationale":"Formal","confidence":1}]}"#.utf8)
    do {
        let points = try SlowLoopValidator.validate(jsonData: legacy)
        expect(points.count == 1 && points[0].errorCategory == nil, "legacy v1 still parses without v2 keys")
    } catch {
        expect(false, "legacy v1 threw \(error)")
    }

    let emptyCategory = Data("""
    {"schema_version":"2","knowledge_points":[{
      "kind":"term","title":"SLO","title_zh":"SLO","source_span":"SLO",
      "preferred_text":"SLO","preferred_zh":"","rationale":"Keep abbreviation","rationale_zh":"保留团队缩写",
      "canonical_pattern":"SLO","canonical_rule_zh":"","matched_concept_id":"",
      "error_category":"","pattern_key":"","pattern_title":"","micro_tip":"","confidence":0.8
    }]}
    """.utf8)
    do {
        let points = try SlowLoopValidator.validate(jsonData: emptyCategory)
        expect(points.count == 1 && points[0].errorCategory == nil, "empty error category stays a positive preference")
    } catch {
        expect(false, "empty category threw \(error)")
    }

    let unknown = Data("""
    {"schema_version":"2","knowledge_points":[{
      "kind":"phrasing","title":"Bad","title_zh":"坏","source_span":"x",
      "preferred_text":"y","preferred_zh":"","rationale":"","rationale_zh":"",
      "canonical_pattern":"y","canonical_rule_zh":"","matched_concept_id":"",
      "error_category":"not_a_category","pattern_key":"x","pattern_title":"x","micro_tip":"","confidence":0.8
    }]}
    """.utf8)
    do {
        _ = try SlowLoopValidator.validate(jsonData: unknown)
        expect(false, "unknown category should drop the item")
    } catch let error as SlowLoopValidationError {
        expect(error == .emptyAfterFilter, "unknown category drops item")
    } catch {
        expect(false, "unknown category unexpected \(error)")
    }

    let missingV2 = Data("""
    {"schema_version":"2","knowledge_points":[{
      "kind":"phrasing","title":"Missing","title_zh":"缺","source_span":"x",
      "preferred_text":"y","preferred_zh":"","rationale":"","rationale_zh":"",
      "canonical_pattern":"y","canonical_rule_zh":"","matched_concept_id":"","confidence":0.8
    }]}
    """.utf8)
    do {
        _ = try SlowLoopValidator.validate(jsonData: missingV2)
        expect(false, "v2 missing required keys should drop")
    } catch let error as SlowLoopValidationError {
        expect(error == .emptyAfterFilter, "v2 missing keys drop item")
    } catch {
        expect(false, "missing v2 keys unexpected \(error)")
    }

    var items: [String] = []
    for i in 1...9 {
        items.append("""
        {"kind":"term","title":"Title \(i)","title_zh":"标题","source_span":"","preferred_text":"Pref \(i)","preferred_zh":"","rationale":"","rationale_zh":"","canonical_pattern":"Pref \(i)","canonical_rule_zh":"","matched_concept_id":"","error_category":"","pattern_key":"","pattern_title":"","micro_tip":"","confidence":0.8}
        """)
    }
    let capped = Data("{\"schema_version\":\"2\",\"knowledge_points\":[\(items.joined(separator: ","))]}".utf8)
    do {
        let points = try SlowLoopValidator.validate(jsonData: capped)
        expect(points.count == 8, "v2 still caps at 8 points")
    } catch {
        expect(false, "v2 cap threw \(error)")
    }

    let mismatch = Data("""
    {"schema_version":"2","knowledge_points":[{
      "kind":"phrasing","title":"Span","title_zh":"片段","source_span":"not-in-source",
      "preferred_text":"discuss","preferred_zh":"","rationale":"","rationale_zh":"说明",
      "canonical_pattern":"discuss","canonical_rule_zh":"","matched_concept_id":"",
      "error_category":"preposition","pattern_key":"discuss-without-about","pattern_title":"discuss","micro_tip":"","confidence":0.7
    }]}
    """.utf8)
    do {
        let points = try SlowLoopValidator.validate(jsonData: mismatch, sourceText: "Please discuss about the timeline.")
        expect(points.count == 1 && points[0].sourceSpan == "not-in-source", "source span mismatch still saves")
    } catch {
        expect(false, "mismatch span threw \(error)")
    }
}

private func makeWeaknessPoint(
    id: String,
    recordID: String,
    category: String?,
    patternKey: String?,
    preferred: String,
    sourceSpan: String?,
    createdAt: String,
    title: String = "Title"
) -> KnowledgePoint {
    KnowledgePoint(
        id: id,
        polishRecordID: recordID,
        kind: "phrasing",
        title: title,
        sourceSpan: sourceSpan,
        preferredText: preferred,
        rationale: "rule",
        rationaleZh: "中文说明",
        confidence: 0.9,
        schemaVersion: "2",
        extractorProvider: "openai",
        extractorModel: "m",
        createdAt: createdAt,
        updatedAt: createdAt,
        deletedAt: nil,
        errorCategory: category,
        patternKey: patternKey,
        patternTitle: patternKey,
        microTip: "tip"
    )
}

private func makeWeaknessEntry(
    point: KnowledgePoint,
    app: String?,
    at: String,
    source: String = "Please discuss about the timeline."
) -> KnowledgeArchiveEntry {
    KnowledgeArchiveEntry(
        point: point,
        sourceText: source,
        polishedText: "Please discuss the timeline.",
        sourceAppBundleID: app == nil ? nil : "com.example.\(app!)",
        sourceAppName: app,
        recordCreatedAt: at,
        adoptedAt: at
    )
}

private func weaknessOverviewRankingTrendAndApps() {
    let now = Timestamp.date(from: "2026-12-12T12:00:00Z")!
    let entries = [
        makeWeaknessEntry(point: makeWeaknessPoint(id: "p1", recordID: "r1", category: "preposition", patternKey: "discuss-without-about", preferred: "discuss", sourceSpan: "discuss about", createdAt: "2026-12-11T10:00:00Z"), app: "Slack", at: "2026-12-11T10:00:00Z"),
        makeWeaknessEntry(point: makeWeaknessPoint(id: "p2", recordID: "r2", category: "preposition", patternKey: "discuss-without-about", preferred: "discuss", sourceSpan: "discuss about", createdAt: "2026-12-10T10:00:00Z"), app: "Slack", at: "2026-12-10T10:00:00Z"),
        makeWeaknessEntry(point: makeWeaknessPoint(id: "p3", recordID: "r3", category: "preposition", patternKey: "on-not-in-weekday", preferred: "on Monday", sourceSpan: "in Monday", createdAt: "2026-12-02T10:00:00Z"), app: "GitLab", at: "2026-12-02T10:00:00Z"),
        makeWeaknessEntry(point: makeWeaknessPoint(id: "p4", recordID: "r4", category: "article_determiner", patternKey: "missing-article", preferred: "the API", sourceSpan: "API", createdAt: "2026-12-11T11:00:00Z"), app: nil, at: "2026-12-11T11:00:00Z"),
        makeWeaknessEntry(point: makeWeaknessPoint(id: "p5", recordID: "r5", category: "verb_tense", patternKey: "there-are-not-there-have", preferred: "there are", sourceSpan: "there have", createdAt: "2026-11-20T10:00:00Z"), app: "Mail", at: "2026-11-20T10:00:00Z"),
        makeWeaknessEntry(point: makeWeaknessPoint(id: "legacy", recordID: "r6", category: nil, patternKey: nil, preferred: "thanks", sourceSpan: "thank you", createdAt: "2026-12-11T09:00:00Z"), app: "Mail", at: "2026-12-11T09:00:00Z"),
    ]
    let archive = WeaknessArchive.build(from: entries, now: now)
    expect(archive.overview.count == 7, "overview always lists 7 categories")
    expect(archive.overview[0].category == .preposition && archive.overview[0].hitCount == 3, "preposition ranks first")
    expect(archive.overview[0].isTopHighlight && archive.overview[1].isTopHighlight, "top categories highlighted")
    expect(archive.overview[0].trend == .recentHigh, "recent rise shows recentHigh")
    expect(archive.overview.first(where: { $0.category == .verbTense })?.trend == .hidden, "fewer than 3 hits in 14 days hides trend")
    expect(archive.overview.first(where: { $0.category == .articleDeterminer })?.appShares.first?.appName == "未知应用", "empty app name maps to 未知应用")
    expect(archive.unclassified.map(\.point.id) == ["legacy"], "nil category stays unclassified")
    expect(!archive.overview.contains(where: { $0.hitCount == 1 && $0.category == .toneRegister && archive.unclassified.isEmpty }), "unclassified does not inflate ranking")

    let equalTrendEntries = [
        makeWeaknessEntry(point: makeWeaknessPoint(id: "e1", recordID: "er1", category: "tone_register", patternKey: "soften", preferred: "could you", sourceSpan: "you must", createdAt: "2026-12-11T10:00:00Z"), app: "Slack", at: "2026-12-11T10:00:00Z"),
        makeWeaknessEntry(point: makeWeaknessPoint(id: "e2", recordID: "er2", category: "tone_register", patternKey: "soften", preferred: "could you", sourceSpan: "you must", createdAt: "2026-12-03T10:00:00Z"), app: "Slack", at: "2026-12-03T10:00:00Z"),
        makeWeaknessEntry(point: makeWeaknessPoint(id: "e3", recordID: "er3", category: "tone_register", patternKey: "soften", preferred: "could you", sourceSpan: "you must", createdAt: "2026-12-04T10:00:00Z"), app: "Slack", at: "2026-12-04T10:00:00Z"),
        makeWeaknessEntry(point: makeWeaknessPoint(id: "e4", recordID: "er4", category: "tone_register", patternKey: "soften", preferred: "could you", sourceSpan: "you must", createdAt: "2026-12-10T10:00:00Z"), app: "Slack", at: "2026-12-10T10:00:00Z"),
    ]
    let equalArchive = WeaknessArchive.build(from: equalTrendEntries, now: now)
    expect(equalArchive.overview.first(where: { $0.category == .toneRegister })?.trend == .hidden, "equal recent/previous hides trend badge")
}

private func weaknessPatternClusteringAndUnclassified() {
    let now = Date()
    let entries = [
        makeWeaknessEntry(point: makeWeaknessPoint(id: "c1", recordID: "cr1", category: "preposition", patternKey: "discuss-without-about", preferred: "discuss", sourceSpan: "discuss about", createdAt: "2026-12-11T10:00:00Z"), app: "Slack", at: "2026-12-11T10:00:00Z", source: "Please discuss about the timeline."),
        makeWeaknessEntry(point: makeWeaknessPoint(id: "c2", recordID: "cr2", category: "preposition", patternKey: "Discuss_Without About", preferred: "discuss", sourceSpan: "discuss about the plan", createdAt: "2026-12-10T10:00:00Z"), app: "Slack", at: "2026-12-10T10:00:00Z", source: "We should discuss about the plan."),
        makeWeaknessEntry(point: makeWeaknessPoint(id: "c3", recordID: "cr3", category: "preposition", patternKey: "on-not-in-weekday", preferred: "on Monday", sourceSpan: "in Monday", createdAt: "2026-12-09T10:00:00Z"), app: "GitLab", at: "2026-12-09T10:00:00Z", source: "Ship in Monday."),
        makeWeaknessEntry(point: makeWeaknessPoint(id: "c4", recordID: "cr4", category: "preposition", patternKey: nil, preferred: "discuss", sourceSpan: "discuss about it", createdAt: "2026-12-08T10:00:00Z"), app: "Mail", at: "2026-12-08T10:00:00Z", source: "Let us discuss about it."),
        makeWeaknessEntry(point: makeWeaknessPoint(id: "c5", recordID: "cr5", category: "article_determiner", patternKey: "discuss-without-about", preferred: "the API", sourceSpan: "API", createdAt: "2026-12-07T10:00:00Z"), app: "Mail", at: "2026-12-07T10:00:00Z", source: "Call API."),
        makeWeaknessEntry(point: makeWeaknessPoint(id: "legacy2", recordID: "cr6", category: nil, patternKey: nil, preferred: "thanks", sourceSpan: nil, createdAt: "2026-12-06T10:00:00Z"), app: "Mail", at: "2026-12-06T10:00:00Z"),
    ]
    let archive = WeaknessArchive.build(from: entries, now: now)
    let prep = archive.clusters(for: .preposition)
    expect(prep.contains(where: { $0.clusterKey == "discuss-without-about" && $0.hitCount >= 2 }), "same pattern clusters across sentences")
    expect(prep.contains(where: { $0.clusterKey == "on-not-in-weekday" && $0.hitCount == 1 }), "different pattern stays separate")
    let fallback = prep.first(where: { $0.examples.contains(where: { $0.point.id == "c4" }) })
    expect(fallback != nil && fallback?.clusterKey != "on-not-in-weekday", "empty pattern key falls back without joining unrelated cluster")
    expect(archive.clusters(for: .articleDeterminer).allSatisfy { $0.clusterKey != "on-not-in-weekday" }, "clusters do not merge across categories")
    expect(archive.unclassified.count == 1, "legacy point excluded from clusters")
    expect(archive.overview.first(where: { $0.category == .preposition })?.hitCount == 4, "unclassified excluded from 7-category ranking")
}

private func diffAnnotationMatcherAnchoring() {
    let original = "Please discuss about the timeline."
    let polished = "Please discuss the timeline."
    let diff = WordDiffEngine.diff(original: original, polished: polished)
    let anchored = makeWeaknessPoint(id: "a1", recordID: "ar1", category: "preposition", patternKey: "discuss-without-about", preferred: "discuss", sourceSpan: "Discuss About", createdAt: "2026-12-12T10:00:00Z")
    let unmatched = makeWeaknessPoint(id: "a2", recordID: "ar1", category: "preposition", patternKey: "x", preferred: "timeline", sourceSpan: "missing-span", createdAt: "2026-12-12T10:00:00Z")
    let annotations = DiffAnnotationMatcher.match(original: original, polished: polished, diff: diff, points: [anchored, unmatched])
    expect(annotations.map(\.knowledgePointID) == ["a1", "a2"], "matcher preserves input order")
    expect(annotations[0].anchored, "case-insensitive source span anchors to a change")
    expect(!annotations[1].anchored, "unmatched span stays unanchored")
}

private func voicePositiveSamplesExcludeErrorCategories() {
    let positive = makeWeaknessPoint(id: "v1", recordID: "vr1", category: nil, patternKey: nil, preferred: "SLO", sourceSpan: "SLO", createdAt: "2026-12-12T10:00:00Z")
    var term = positive
    term.kind = "term"
    let error = makeWeaknessPoint(id: "v2", recordID: "vr2", category: "preposition", patternKey: "discuss-without-about", preferred: "discuss", sourceSpan: "discuss about", createdAt: "2026-12-12T10:00:00Z")
    var errorTerm = error
    errorTerm.kind = "term"
    expect(VoiceKnowledgeEligibility.isEligiblePositiveSample(term), "empty-category term remains eligible")
    expect(!VoiceKnowledgeEligibility.isEligiblePositiveSample(errorTerm), "error-category term is excluded")
}

private func runReadWriteFSRSReviewChecks() {
    reviewPreferenceDefaultsAndDecode()
    diagnosisOverlapRecallAndFalsePositive()
    diagnosisUnusedExpressionsAndNormalization()
    diagnosisPortraitInsufficientSamples()
    microPracticeFactoryFixtures()
    reviewSchedulerOrderingReplayAndTwoGrade()
    reviewQueueDailyCapTruncation()
    reviewAssistSchemaParsing()
}

private func reviewPreferenceDefaultsAndDecode() {
    let defaults = CandidatePreferences.default
    expect(defaults.reviewDailyCap == 8, "default daily cap is 8")
    expect(defaults.reviewRatingMode == .four, "default rating mode is four")
    expect(defaults.showReviewDueBadge == false, "due badge stays off by default")
    expect(CandidatePreferences.clampedReviewDailyCap(3) == 5, "cap clamps below 5")
    expect(CandidatePreferences.clampedReviewDailyCap(12) == 10, "cap clamps above 10")
    let decoded = try? JSONDecoder().decode(CandidatePreferences.self, from: Data("{}".utf8))
    expect(decoded?.reviewDailyCap == 8, "missing cap falls back to 8")
    expect(decoded?.reviewRatingMode == .four, "missing rating mode falls back to four")
    expect(decoded?.showReviewDueBadge == false, "missing badge flag falls back to false")
    expect(UsageLoopType.reviewAssist.rawValue == "review_assist", "review assist loop type stores review_assist")
    expect(UsageLoopType.reviewAssist.title == "复盘辅助", "review assist title is 复盘辅助")
}

private func diagnosisOverlapRecallAndFalsePositive() {
    let now = Date(timeIntervalSince1970: 1_781_222_400)
    let hit = ReadWriteDiagnosis.build(
        from: ReadWriteDiagnosisInputs(
            lookupSignals: [
                HighFrequencyLookupSignal(normalizedQuery: "mitigate", lookupCount: 2, lastSeenAt: "2026-12-12T10:00:00Z", sampleContexts: ["mitigate"]),
            ],
            knowledgeEntries: [
                makeReviewEntry(id: "kp-hit", span: "Mitigate the risk", preferred: "mitigate the risk", category: "collocation_idiom", source: "We should mitigate the risk."),
            ]
        ),
        now: now
    )
    expect(hit.stubbornBlindSpots.map(\.normalizedQuery) == ["mitigate"], "lookup overlap recalls stubborn blind spot")

    let miss = ReadWriteDiagnosis.build(
        from: ReadWriteDiagnosisInputs(
            lookupSignals: [
                HighFrequencyLookupSignal(normalizedQuery: "cache", lookupCount: 2, lastSeenAt: "2026-12-12T10:00:00Z"),
            ],
            knowledgeEntries: [
                makeReviewEntry(id: "kp-miss", span: "discuss about", preferred: "discuss", category: "preposition", source: "Please discuss about it."),
            ]
        ),
        now: now
    )
    expect(miss.stubbornBlindSpots.isEmpty, "unrelated lookup does not become a stubborn blind spot")

    let longQuery = String(repeating: "a", count: 61)
    let long = ReadWriteDiagnosis.build(
        from: ReadWriteDiagnosisInputs(
            lookupSignals: [
                HighFrequencyLookupSignal(normalizedQuery: longQuery, lookupCount: 3, lastSeenAt: "2026-12-12T10:00:00Z"),
            ],
            knowledgeEntries: [
                makeReviewEntry(id: "kp-long", span: longQuery, preferred: longQuery, category: "sentence_structure", source: longQuery),
            ]
        ),
        now: now
    )
    expect(long.stubbornBlindSpots.isEmpty, "long queries stay out of stubborn overlap")

    let empty = ReadWriteDiagnosis.build(
        from: ReadWriteDiagnosisInputs(
            lookupSignals: [
                HighFrequencyLookupSignal(normalizedQuery: "   ", lookupCount: 4, lastSeenAt: "2026-12-12T10:00:00Z"),
            ],
            knowledgeEntries: [
                makeReviewEntry(id: "kp-empty", span: "mitigate", preferred: "mitigate", category: "collocation_idiom", source: "mitigate"),
            ]
        ),
        now: now
    )
    expect(empty.stubbornBlindSpots.isEmpty, "empty normalized query is skipped")
}

private func diagnosisUnusedExpressionsAndNormalization() {
    let unused = SavedExpression(
        id: "expr-unused",
        kind: .collocation,
        expressionText: "Backpressure",
        normalizedText: "backpressure",
        meaningOrTranslation: "背压",
        sourceAppName: "GitLab",
        createdAt: "2026-12-12T10:00:00Z",
        updatedAt: "2026-12-12T10:00:00Z"
    )
    let used = SavedExpression(
        id: "expr-used",
        kind: .vocabulary,
        expressionText: "idempotent",
        normalizedText: "idempotent",
        meaningOrTranslation: "幂等",
        createdAt: "2026-12-12T10:00:00Z",
        updatedAt: "2026-12-12T10:00:00Z"
    )
    let diagnosis = ReadWriteDiagnosis.build(
        from: ReadWriteDiagnosisInputs(
            savedExpressions: [unused, used],
            polishRecords: [
                makeReviewPolish(id: "pr-used", source: "Please keep Idempotent retries."),
            ]
        ),
        now: Date()
    )
    expect(diagnosis.unusedExpressions.map(\.id) == ["expr-unused"], "unused expression ignores case and keeps unmatched items")
}

private func diagnosisPortraitInsufficientSamples() {
    let translations = (0..<2).map { index in
        makeReviewTranslation(id: "tr-s\(index)", query: "tone", app: "Slack")
    } + (0..<3).map { index in
        makeReviewTranslation(id: "tr-g\(index)", query: "rebase", app: "GitLab")
    }
    let entries = (0..<2).map { index in
        makeReviewEntry(id: "kp-s\(index)", span: "thanks", preferred: "thanks", category: "tone_register", source: "thanks", app: "Slack")
    } + (0..<3).map { index in
        makeReviewEntry(id: "kp-g\(index)", span: "API", preferred: "API", category: "tech_terminology", source: "Call API.", app: "GitLab")
    }
    let diagnosis = ReadWriteDiagnosis.build(
        from: ReadWriteDiagnosisInputs(translationRecords: translations, knowledgeEntries: entries),
        now: Date()
    )
    let slack = diagnosis.appPortraits.first { $0.appName == "Slack" }
    let gitlab = diagnosis.appPortraits.first { $0.appName == "GitLab" }
    expect(slack?.readingInsufficient == true && slack?.topLookupQueries.isEmpty == true, "slack reading side stays insufficient below 3")
    expect(slack?.writingInsufficient == true && slack?.topErrorCategories.isEmpty == true, "slack writing side stays insufficient below 3")
    expect(gitlab?.readingInsufficient == false && gitlab?.topLookupQueries.contains("rebase") == true, "gitlab reading ranking appears at 3 samples")
    expect(gitlab?.writingInsufficient == false && gitlab?.topErrorCategories.contains(.techTerminology) == true, "gitlab writing ranking appears at 3 samples")

    let unknown = ReadWriteDiagnosis.build(
        from: ReadWriteDiagnosisInputs(
            translationRecords: [makeReviewTranslation(id: "tr-u", query: "foo", app: "  ")]
        ),
        now: Date()
    )
    expect(unknown.appPortraits.first?.appName == "未知应用", "empty app name becomes 未知应用")
}

private func microPracticeFactoryFixtures() {
    let cloze = MicroPracticeFactory.makeCloze(
        sentence: "Please mitigate the rollout risk.",
        target: "mitigate",
        hintZh: "降低风险"
    )
    expect(cloze.status == .ready && cloze.promptText.contains("______") && cloze.answerText == "mitigate", "cloze blanks the target in the original sentence")

    let missing = MicroPracticeFactory.makeCloze(sentence: "Ship on Monday.", target: "mitigate", hintZh: "降低风险")
    expect(missing.status == .unavailable, "cloze without a stable blank becomes unavailable")

    let entry = makeReviewEntry(
        id: "kp-spot",
        span: "discuss about",
        preferred: "discuss",
        category: "preposition",
        source: "Please discuss about the timeline.",
        polished: "Please discuss the timeline.",
        rationaleZh: "discuss 后不加 about"
    )
    let spot = MicroPracticeFactory.makeSpotFix(from: entry)
    expect(spot.promptText == "Please discuss about the timeline.", "spot-fix prompt is the original sentence")
    expect(spot.answerText == "Please discuss the timeline." && spot.contrastText == "Please discuss the timeline.", "spot-fix answer is the polished sentence")
    expect(spot.rationaleZh == "discuss 后不加 about", "spot-fix keeps the existing rationale")

    let expression = SavedExpression(
        id: "expr-recall",
        kind: .sentence,
        expressionText: "Happy to jump on a quick call.",
        normalizedText: "happy to jump on a quick call.",
        meaningOrTranslation: "方便的话可以快速通个电话",
        sourceContext: "Slack thread",
        sourceAppName: "Slack",
        createdAt: "2026-12-12T10:00:00Z",
        updatedAt: "2026-12-12T10:00:00Z"
    )
    let recall = MicroPracticeFactory.makeActiveRecall(from: expression)
    expect(recall.promptText == "方便的话可以快速通个电话", "active recall prompt is the Chinese intent")
    expect(recall.answerText == "Happy to jump on a quick call.", "active recall answer is the saved sentence")
    expect(recall.hintZh.contains("Slack"), "active recall hint keeps the source scene")

    let payload = ReviewPromptPayload(
        cardType: .cloze,
        promptText: "Please ______ the rollout risk.",
        hintZh: "降低风险",
        answerText: "mitigate"
    )
    let card = ReviewCard(
        id: "card-frozen",
        sourceKind: .savedExpression,
        sourceID: "expr-recall",
        cardType: .cloze,
        promptPayload: payload,
        dueAt: "2026-12-12T10:00:00Z",
        createdAt: "2026-12-12T10:00:00Z",
        updatedAt: "2026-12-12T10:00:00Z"
    )
    let replay = MicroPracticeFactory.make(from: card)
    expect(replay.promptText == payload.promptText && replay.answerText == payload.answerText, "review card replay uses the frozen payload")
}

private func reviewSchedulerOrderingReplayAndTwoGrade() {
    let reviewedAt = Timestamp.date(from: "2026-12-12T00:00:00Z") ?? Date()
    let base = ReviewCard(
        id: "card-review",
        sourceKind: .savedExpression,
        sourceID: "expr-1",
        cardType: .activeRecall,
        promptPayload: ReviewPromptPayload(cardType: .activeRecall, promptText: "意图", hintZh: "场景", answerText: "answer"),
        fsrsState: .review,
        stability: 4,
        difficulty: 5,
        reps: 3,
        lapses: 0,
        dueAt: "2026-12-12T00:00:00Z",
        lastReviewedAt: "2026-12-10T00:00:00Z",
        createdAt: "2026-12-01T00:00:00Z",
        updatedAt: "2026-12-10T00:00:00Z"
    )
    let again = try! ReviewScheduler.apply(card: base, rating: .again, reviewedAt: reviewedAt, durationMs: 1200, ratingMode: .four)
    let good = try! ReviewScheduler.apply(card: base, rating: .good, reviewedAt: reviewedAt, durationMs: 1200, ratingMode: .four)
    let easy = try! ReviewScheduler.apply(card: base, rating: .easy, reviewedAt: reviewedAt, durationMs: 1200, ratingMode: .four)
    expect(again.card.dueAt < good.card.dueAt, "review-state again is due earlier than good")
    expect(easy.card.dueAt > good.card.dueAt, "review-state easy is due later than good")
    expect(again.card.reps == 4 && again.card.lapses == 1, "valid rating increments reps and again increments lapses")

    let replay = try! ReviewScheduler.apply(card: base, rating: .good, reviewedAt: reviewedAt, durationMs: 1200, ratingMode: .four)
    expect(replay.card.dueAt == good.card.dueAt, "identical inputs replay the same due time")
    expect(replay.card.stability == good.card.stability && replay.card.difficulty == good.card.difficulty, "identical inputs replay the same FSRS numbers")

    do {
        _ = try ReviewScheduler.apply(card: base, rating: .hard, reviewedAt: reviewedAt, durationMs: nil, ratingMode: .two)
        expect(false, "two-grade mode should reject hard")
    } catch ReviewSchedulerError.ratingNotAllowed {
        expect(true, "two-grade mode rejects hard")
    } catch {
        expect(false, "two-grade rejection uses ratingNotAllowed")
    }
}

private func reviewQueueDailyCapTruncation() {
    let cards = (0..<7).map { index in
        ReviewCard(
            id: "due-\(index)",
            sourceKind: .savedExpression,
            sourceID: "expr-\(index)",
            cardType: .cloze,
            promptPayload: ReviewPromptPayload(cardType: .cloze, promptText: "p", hintZh: "h", answerText: "a"),
            dueAt: "2026-12-12T0\(index):00:00Z",
            createdAt: "2026-12-12T00:00:00Z",
            updatedAt: "2026-12-12T00:00:00Z"
        )
    }
    let snapshot = ReviewQueueBuilder.snapshot(dueCards: Array(cards.prefix(5)), dueCount: 7, dailyCap: 5)
    expect(snapshot.recommended.count == 5, "daily cap keeps only 5 recommended cards")
    expect(snapshot.overflowCount == 2, "overflow counts remaining due cards")
    expect(snapshot.dueCount == 7, "due count stays untruncated")
}

private func reviewAssistSchemaParsing() {
    let weekly = try? ReviewAssistSchema.parseWeeklyNote(from: Data("""
    {"summary_zh":"本周先把收藏表达写进草稿。","focus_items":["mitigate 仍会写错"]}
    """.utf8))
    expect(weekly?.summaryZh.contains("草稿") == true && weekly?.focusItems.count == 1, "weekly note parser accepts summary and focus items")

    let distractors = try? ReviewAssistSchema.parseDistractors(
        from: Data("""
        {"distractors":["mitigating","mitigation of","in mitigate"]}
        """.utf8),
        answer: "mitigate"
    )
    expect(distractors?.count == 3, "distractor parser requires exactly 3 unique options")

    let comment = try? ReviewAssistSchema.parseComment(from: Data("""
    {"comment_zh":"意思清楚，搭配还可以更自然。"}
    """.utf8))
    expect(comment?.isEmpty == false, "comment parser requires non-empty Chinese comment")
}

private func makeReviewEntry(
    id: String,
    span: String,
    preferred: String,
    category: String,
    source: String,
    polished: String = "polished",
    app: String = "Slack",
    rationaleZh: String? = nil
) -> KnowledgeArchiveEntry {
    KnowledgeArchiveEntry(
        point: KnowledgePoint(
            id: id,
            polishRecordID: "pr-\(id)",
            kind: "phrasing",
            title: preferred,
            sourceSpan: span,
            preferredText: preferred,
            rationale: rationaleZh,
            rationaleZh: rationaleZh,
            confidence: 0.9,
            schemaVersion: "2",
            extractorProvider: "openai",
            extractorModel: "gpt-test",
            createdAt: "2026-12-12T10:00:00Z",
            updatedAt: "2026-12-12T10:00:00Z",
            deletedAt: nil,
            errorCategory: category,
            patternTitle: preferred
        ),
        sourceText: source,
        polishedText: polished,
        sourceAppBundleID: "com.example.\(app)",
        sourceAppName: app,
        recordCreatedAt: "2026-12-12T10:00:00Z",
        adoptedAt: "2026-12-12T10:00:00Z"
    )
}

private func makeReviewPolish(id: String, source: String) -> PolishRecord {
    PolishRecord(
        id: id,
        sourceText: source,
        polishedText: source,
        sourceAppBundleID: "com.example.app",
        sourceAppName: "Mail",
        tone: "technical",
        targetLocale: nil,
        provider: "openai",
        model: "gpt-test",
        promptVersion: "3",
        adoptionState: AdoptionState.adopted,
        adoptedAt: "2026-12-12T10:00:00Z",
        extractionState: ExtractionState.succeeded,
        createdAt: "2026-12-12T10:00:00Z",
        updatedAt: "2026-12-12T10:00:00Z",
        deletedAt: nil
    )
}

private func makeReviewTranslation(id: String, query: String, app: String) -> TranslationRecord {
    TranslationRecord(
        id: id,
        queryText: query,
        normalizedQuery: QueryNormalizer.normalize(query),
        inputMode: .wordOrPhrase,
        targetLocale: "zh-Hans",
        translatedText: query,
        sourceAppName: app,
        createdAt: "2026-12-12T10:00:00Z",
        updatedAt: "2026-12-12T10:00:00Z"
    )
}
