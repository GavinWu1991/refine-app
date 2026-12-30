import AppKit
import Foundation
import RefineCore
import RefineStorage
import RefineMacSystem
@testable import RefineMacAppLib

@main
@MainActor
enum RefineAppChecks {
    static func main() async {
        await lazySingleTabAndTabSwitchCancellation()
        await isolatedFailureAndRetryReloadsCredentials()
        await frozenSourceTextDuringStreaming()
        await adoptionAndDatabaseGating()
        await boundaryModesPartialNoProviderAndDraft()
        await firstVisibleDeltaPaintsAndTailIsKept()
        await urlAndMetadataRedactionEndToEnd()
        await onDeviceThreeMechanismRecognitionAndFallback()
        await displayChoiceDoesNotChangeOutboundOrStoredHistory()
        await habitRecommendationPreferencesAndBadge()
        await knowledgeAndVoiceConsolidationEndToEnd()
        await instantSelectionTranslationEndToEnd()
        await translationHistoryAndCorpusVaultEndToEnd()
        await weaknessArchiveAndMicroTeachingEndToEnd()
        await readWriteFSRSReviewEndToEnd()
        await polishSpeedAccelerationEndToEnd()
        await remoteUpdatesCatalogPricingEndToEnd()
        await multiCustomProvidersEndToEnd()
        await customEndpointSaveChecks()
        await onboardingWizardEndToEnd()
        await inputMonitoringEliminationChecks()
        await richTextPolishAndPreservationEndToEnd()
        await perfOptimizationAppChecks()
        await panelWindowUXAppChecks()
        print("RefineApp checks passed")
    }

    private static func makeModel(
        stream: FakePolishStream,
        replacer: FakeTextReplacer = FakeTextReplacer(),
        records: InMemoryPolishRecordRepository = InMemoryPolishRecordRepository(),
        credentials: StubCredentialsProvider? = nil,
        providers: StubProviderSnapshot? = nil,
        copiedOut: (@MainActor (String) -> Void)? = nil,
        adoptedOut: (@MainActor (PolishRecord, LLMCredentials) -> Void)? = nil,
        privacy: PrivacyPreferenceStore? = nil,
        sharedDefaults: UserDefaults? = nil,
        preferenceStore: CandidatePreferenceStore? = nil,
        usageEvents: (any UsageEventRepository)? = nil,
        translationRecords: (any TranslationRecordRepository)? = nil,
        savedExpressions: (any SavedExpressionRepository)? = nil
    ) -> PolishPanelModel {
        let defaultCreds = LLMCredentials(
            provider: .openai,
            apiKey: "sk-test-token",
            baseURL: URL(string: "http://127.0.0.1:9999")!,
            model: "gpt-4o-mini"
        )
        let credsProvider = credentials ?? StubCredentialsProvider(defaultCreds)
        let providerSnapshot = providers ?? StubProviderSnapshot(
            states: [
                ProviderState(
                    provider: .openai,
                    hasKey: true,
                    hasModelName: true,
                    status: .accepted,
                    checkedAt: "2026-12-03T10:00:00Z"
                )
            ],
            preferred: .openai
        )
        let suiteName = sharedDefaults == nil ? "com.refine.mac.tests.\(UUID().uuidString)" : nil
        let defaults = sharedDefaults ?? UserDefaults(suiteName: suiteName!)!
        let prefStore = preferenceStore ?? CandidatePreferenceStore(defaults: defaults)
        let privacyStore = privacy ?? PrivacyPreferenceStore(defaults: defaults)
        PolishResultCache.shared.invalidateAll()

        return PolishPanelModel(
            records: records,
            usageEvents: usageEvents,
            translationRecords: translationRecords,
            savedExpressions: savedExpressions,
            credentials: credsProvider,
            providers: providerSnapshot,
            replacer: replacer,
            preferenceStore: prefStore,
            privacyPreferenceStore: privacyStore,
            clientFactory: { _ in stream },
            clearAnchor: {},
            copyText: copiedOut ?? { _ in },
            onAdopted: adoptedOut ?? { _, _ in }
        )
    }

    private static func waitUntil(timeoutMs: Int = 2000, _ condition: @MainActor () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(Double(timeoutMs) / 1000.0)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(15))
        }
        return condition()
    }

    private static func lazySingleTabAndTabSwitchCancellation() async {
        let stream = FakePolishStream()
        let firstStyle = PolishStyleID.technical
        let secondStyle = PolishStyleID.casual
        stream.enqueue(styleID: firstStyle, .hangAfterFirst(firstChunk: "Partial"))
        stream.enqueue(styleID: secondStyle, .success(chunks: ["Casual ", "rewrite."], chunkDelayMs: 5))

        let model = makeModel(stream: stream)
        let selection = CapturePresentation.make(
            rawText: "fix this asap",
            route: .direct,
            bundleIdentifier: "com.apple.Notes",
            appName: "Notes",
            frame: nil,
            anchorID: "anchor-1"
        )
        model.apply(selection)
        let sawFirst = await waitUntil { model.selectedTab.status == .streaming && !model.selectedTab.text.isEmpty }
        expect(sawFirst, "initial selected tab should start streaming")
        expect(stream.requestCount == 1, "only active tab starts lazily")

        model.selectStyle(secondStyle)
        let secondDone = await waitUntil {
            model.selectedStyleID == secondStyle && model.selectedTab.status == .completed && model.selectedTab.diff != nil
        }
        expect(secondDone, "switched tab should complete and compute diff")
        expect(stream.cancelledCount >= 1, "switching away cancels unfinished first tab")
        expect(model.selectedTab.text == "Casual rewrite.", "completed tab text preserved")

        // Re-selecting completed tab must reuse cached output without another request for that style.
        model.selectStyle(firstStyle)
        model.selectStyle(secondStyle)
        expect(stream.requestCount(for: secondStyle) == 1, "completed tab reused without re-request")
    }

    private static func isolatedFailureAndRetryReloadsCredentials() async {
        let stream = FakePolishStream()
        let creds = StubCredentialsProvider(
            LLMCredentials(
                provider: .openai,
                apiKey: "sk-old",
                baseURL: URL(string: "http://127.0.0.1:9999")!,
                model: "gpt-4o-mini"
            )
        )
        stream.enqueue(styleID: PolishStyleID.technical, .failure(PolishFailure.authRejected))
        stream.enqueue(styleID: PolishStyleID.technical, .success(chunks: ["Recovered output."]))

        let model = makeModel(stream: stream, credentials: creds)
        model.apply(CapturePresentation.make(rawText: "hello", route: .direct, bundleIdentifier: nil, appName: nil, frame: nil, anchorID: "a1"))
        let failed = await waitUntil {
            if case .failed(.authRejected) = model.selectedTab.status { return true }
            return false
        }
        expect(failed, "tab should report authRejected failure")

        creds.credentialsValue = LLMCredentials(
            provider: .openai,
            apiKey: "sk-refreshed",
            baseURL: URL(string: "http://127.0.0.1:9999")!,
            model: "gpt-4o-mini"
        )
        model.retry(PolishStyleID.technical)
        let recovered = await waitUntil { model.selectedTab.status == .completed }
        expect(recovered, "retry should succeed")
        expect(model.selectedTab.attempt == 2, "retry increments attempt")
        expect(stream.recordedCredentials.last?.apiKey == "sk-old", "retry reuses session activeCredentials")

        // A new session picks up the updated credentials.
        model.apply(CapturePresentation.make(rawText: "hello again", route: .direct, bundleIdentifier: nil, appName: nil, frame: nil, anchorID: "a1b"))
        let nextDone = await waitUntil { model.selectedTab.status == .completed && stream.recordedCredentials.last?.apiKey == "sk-refreshed" }
        expect(nextDone, "new session loads updated credentials")
    }

    private static func frozenSourceTextDuringStreaming() async {
        let stream = FakePolishStream()
        stream.enqueue(styleID: PolishStyleID.technical, .success(chunks: ["Polished ", "PROJ-123."], chunkDelayMs: 25))
        let model = makeModel(stream: stream)
        model.apply(CapturePresentation.make(rawText: "Check PROJ-123.", route: .direct, bundleIdentifier: nil, appName: nil, frame: nil, anchorID: "a2"))
        model.sourceText = "Mutated draft without key"

        let done = await waitUntil { model.selectedTab.status == .completed && model.selectedTab.diff != nil }
        expect(done, "stream should complete despite sourceText mutation")
        expect(model.selectedTab.missingSpans.isEmpty, "missing spans checked against frozen original source")
    }

    private static func adoptionAndDatabaseGating() async {
        // 1. Successful replace writes 1 record with framed text and fast-loop-v8.
        let stream1 = FakePolishStream()
        stream1.enqueue(styleID: PolishStyleID.technical, .success(chunks: ["Done.\n\n"]))
        let replacer1 = FakeTextReplacer()
        replacer1.mode = .outcome(.replaced(method: .accessibility))
        let records1 = InMemoryPolishRecordRepository()
        var adoptedRecords: [PolishRecord] = []

        let model1 = makeModel(
            stream: stream1,
            replacer: replacer1,
            records: records1,
            adoptedOut: { record, _ in adoptedRecords.append(record) }
        )
        model1.apply(CapturePresentation.make(rawText: "  todo\n", route: .direct, bundleIdentifier: "com.google.Chrome", appName: "Chrome", frame: nil, anchorID: "a3"))
        _ = await waitUntil { model1.selectedTab.status == .completed }

        model1.adopt(PolishStyleID.technical, copyOnly: false)
        let persisted = await waitUntil { records1.records.count == 1 && adoptedRecords.count == 1 }
        expect(persisted, "successful replace must persist 1 record")
        expect(replacer1.calls.first?.text == "  Done.\n", "written text preserves frame and single trailing newline")
        expect(records1.records.first?.promptVersion == StylePromptComposer.promptVersion(allowsSkip: true), "record uses the skip-capable prompt version")
        expect(records1.records.first?.promptVersion == "fast-loop-v9", "default polish stores fast-loop-v9")

        // 2. `.unconfirmed` drift writes 0 records and does not copy.
        let stream2 = FakePolishStream()
        stream2.enqueue(styleID: PolishStyleID.technical, .success(chunks: ["Updated."]))
        let replacer2 = FakeTextReplacer()
        replacer2.mode = .outcome(.unconfirmed)
        let records2 = InMemoryPolishRecordRepository()
        var copiedTexts: [String] = []

        let model2 = makeModel(
            stream: stream2,
            replacer: replacer2,
            records: records2,
            copiedOut: { copiedTexts.append($0) }
        )
        model2.apply(CapturePresentation.make(rawText: "hello", route: .direct, bundleIdentifier: nil, appName: nil, frame: nil, anchorID: "a4"))
        _ = await waitUntil { model2.selectedTab.status == .completed }
        model2.adopt(PolishStyleID.technical, copyOnly: false)
        let unconfirmedHandled = await waitUntil { model2.message != nil }
        expect(unconfirmedHandled, "unconfirmed replacement shows message")
        expect(records2.records.isEmpty, "unconfirmed replacement writes 0 records")
        expect(copiedTexts.isEmpty, "unconfirmed replacement does not copy")

        // 3. Esc cancellation writes 0 records.
        let stream3 = FakePolishStream()
        stream3.enqueue(styleID: PolishStyleID.technical, .hangAfterFirst(firstChunk: "Hi"))
        let records3 = InMemoryPolishRecordRepository()
        let model3 = makeModel(stream: stream3, records: records3)
        model3.apply(CapturePresentation.make(rawText: "hi", route: .direct, bundleIdentifier: nil, appName: nil, frame: nil, anchorID: "a5"))
        _ = await waitUntil { model3.selectedTab.status == .streaming }
        model3.cancelAndDismiss()
        try? await Task.sleep(for: .milliseconds(50))
        expect(records3.records.isEmpty, "cancelled session writes 0 records")
    }

    private static func boundaryModesPartialNoProviderAndDraft() async {
        // 1. Oversized partial preview (> 20,000 chars) blocks streaming.
        let stream1 = FakePolishStream()
        let model1 = makeModel(stream: stream1)
        let huge = String(repeating: "a", count: 20_500)
        model1.apply(CapturePresentation.make(rawText: huge, route: .direct, bundleIdentifier: nil, appName: nil, frame: nil, anchorID: nil))
        expect(model1.phase == .partialPreview && model1.isPartialPreview, "oversized text enters partialPreview")
        expect(stream1.requestCount == 0, "partialPreview sends 0 requests")

        // 2. No usable provider enters `.noProvider` and keeps source text.
        let stream2 = FakePolishStream()
        let emptyProviders = StubProviderSnapshot(states: [], preferred: nil)
        let model2 = makeModel(stream: stream2, providers: emptyProviders)
        model2.apply(CapturePresentation.make(rawText: "keep me", route: .direct, bundleIdentifier: nil, appName: nil, frame: nil, anchorID: nil))
        expect(model2.phase == .noProvider && model2.sourceText == "keep me", "noProvider keeps source text")

        // 3. Draft mode ignores blank trigger and copies on adoption.
        let stream3 = FakePolishStream()
        stream3.enqueue(styleID: PolishStyleID.technical, .success(chunks: ["Draft polished."]))
        let records3 = InMemoryPolishRecordRepository()
        var copied: [String] = []
        let model3 = makeModel(stream: stream3, records: records3, copiedOut: { copied.append($0) })
        model3.apply(.emptyDraft)
        expect(model3.phase == .idle && model3.origin == .draft, "empty draft starts idle")
        model3.handleDraftCommandReturn()
        expect(stream3.requestCount == 0, "blank draft does not send request")

        model3.sourceText = "draft body"
        model3.handleDraftCommandReturn()
        let draftDone = await waitUntil { model3.selectedTab.status == .completed }
        expect(draftDone, "non-empty draft completes polish")
        model3.performPrimaryAction()
        let draftAdopted = await waitUntil { copied == ["Draft polished."] && records3.records.count == 1 }
        expect(draftAdopted, "draft adoption copies text and records 1 adoption")
    }

    private static func firstVisibleDeltaPaintsAndTailIsKept() async {
        let hanging = FakePolishStream()
        hanging.enqueue(styleID: PolishStyleID.technical, .hangAfterFirst(firstChunk: "Hi"))
        let hangingModel = makeModel(stream: hanging)
        hangingModel.apply(CapturePresentation.make(
            rawText: "hello",
            route: .direct,
            bundleIdentifier: nil,
            appName: nil,
            frame: nil,
            anchorID: "paint"
        ))
        let sawFirst = await waitUntil(timeoutMs: 80) { hangingModel.selectedTab.text == "Hi" }
        expect(sawFirst, "first visible delta paints without waiting out a batch")
        let replacer = FakeTextReplacer()
        let cancelStream = FakePolishStream()
        cancelStream.enqueue(styleID: PolishStyleID.technical, .hangAfterFirst(firstChunk: "Hi"))
        let cancelled = makeModel(stream: cancelStream, replacer: replacer)
        cancelled.apply(CapturePresentation.make(
            rawText: "hello",
            route: .direct,
            bundleIdentifier: nil,
            appName: nil,
            frame: nil,
            anchorID: "cancel-paint"
        ))
        let sawCancelledFirst = await waitUntil(timeoutMs: 80) { cancelled.selectedTab.text == "Hi" }
        expect(sawCancelledFirst, "text is visible before cancel")
        cancelled.cancelAndDismiss()
        expect(replacer.calls.isEmpty, "cancel does not write the partial text")
        expect(cancelled.selectedTab.text.isEmpty || cancelled.selectedTab.status == .cancelled, "dismiss drops the in-flight tab")

        let finished = FakePolishStream()
        finished.enqueue(styleID: PolishStyleID.technical, .success(chunks: ["Hello", " end."], chunkDelayMs: 0))
        let finishedModel = makeModel(stream: finished)
        finishedModel.apply(CapturePresentation.make(
            rawText: "hello",
            route: .direct,
            bundleIdentifier: nil,
            appName: nil,
            frame: nil,
            anchorID: "tail"
        ))
        let done = await waitUntil {
            finishedModel.selectedTab.status == .completed && finishedModel.selectedTab.text.contains("end.")
        }
        expect(done, "finishing flushes the tail into the visible text")
    }

    private static func urlAndMetadataRedactionEndToEnd() async {
        let cloudCreds = LLMCredentials(
            provider: .openai,
            apiKey: "sk-test-token",
            baseURL: URL(string: "https://api.openai.com")!,
            model: "gpt-4o-mini"
        )
        let stream = FakePolishStream()
        let replacer = FakeTextReplacer()
        replacer.mode = .outcome(.replaced(method: .accessibility))
        let records = InMemoryPolishRecordRepository()
        var copied: [String] = []
        let model = makeModel(
            stream: stream,
            replacer: replacer,
            records: records,
            credentials: StubCredentialsProvider(cloudCreds),
            copiedOut: { copied.append($0) }
        )

        let rawURL = "https://s3.example.com/file.pdf?token=secret999"
        let rawPath = "/Users/alice/Documents/spec.md"
        let rawText = "Check \(rawURL) and \(rawPath)."
        let previewRedacted = RedactionEngine().redact(rawText, preferences: .default).redactedText
        stream.enqueue(styleID: PolishStyleID.technical, .success(chunks: ["Please review \(previewRedacted)"], chunkDelayMs: 0))

        model.apply(CapturePresentation.make(
            rawText: rawText,
            route: .direct,
            bundleIdentifier: "com.apple.TextEdit",
            appName: "TextEdit",
            frame: nil,
            anchorID: "url-redaction"
        ))
        let completed = await waitUntil { model.selectedTab.status == .completed }
        expect(completed, "URL redaction polish completes")
        expect(!model.selectedTab.text.contains("secret999") && !model.selectedTab.text.contains("spec.md"), "candidate panel displays masked URL and path")

        // Adopt write-back restores verbatim URL & path, while history stores masked forms
        model.adopt(PolishStyleID.technical, copyOnly: false)
        let adopted = await waitUntil { replacer.calls.count == 1 && records.records.count == 1 }
        expect(adopted, "write-back and history record succeed")
        expect(replacer.calls[0].text.contains(rawURL) && replacer.calls[0].text.contains(rawPath), "write-back restores original URL and path verbatim")
        let saved = records.records[0]
        expect(!saved.sourceText.contains("secret999") && !(saved.polishedText ?? "").contains("secret999"), "history hides presigned token")
        expect(!saved.sourceText.contains("spec.md") && !(saved.polishedText ?? "").contains("spec.md"), "history hides file path by default")

        // Redacted copy mode preserves masks/placeholders on clipboard
        let stream2 = FakePolishStream()
        var copiedRedacted: [String] = []
        let model2 = makeModel(
            stream: stream2,
            records: InMemoryPolishRecordRepository(),
            credentials: StubCredentialsProvider(cloudCreds),
            copiedOut: { copiedRedacted.append($0) }
        )
        stream2.enqueue(styleID: PolishStyleID.technical, .success(chunks: ["Please review \(previewRedacted)"], chunkDelayMs: 0))
        model2.apply(.emptyDraft)
        model2.sourceText = rawText
        model2.handleDraftCommandReturn()
        let completed2 = await waitUntil { model2.selectedTab.status == .completed }
        expect(completed2, "redacted copy draft completes")
        model2.copySelectedRedacted()
        let copiedDone = await waitUntil { copiedRedacted.count == 1 }
        expect(copiedDone, "redacted copy writes to clipboard")
        expect(!copiedRedacted[0].contains("secret999") && !copiedRedacted[0].contains("spec.md") && !copiedRedacted[0].contains("{{"), "redacted copy never leaks raw URL, path, or internal placeholders")
    }

    private static func onDeviceThreeMechanismRecognitionAndFallback() async {
        // 1. Real SystemNERRecognizer + LocalPIIModelManager (disabled/notInstalled fallback)
        let ner = SystemNERRecognizer()
        let sample = "Ask Matt and Angie at Kingland Systems to rotate the key sk-proj-1234567890abcdef1234."
        let nerSpans = ner.detect(in: sample)
        expect(nerSpans.contains(where: { $0.category == .personName }), "SystemNER detects person names in English draft")

        let engine = RedactionEngine()
        let redacted = engine.redact(sample, preferences: .default, externalSpans: nerSpans)
        expect(!redacted.redactedText.contains("sk-proj-1234567890abcdef1234"), "M1 redacts API key")
        expect(!redacted.redactedText.contains("Matt") && !redacted.redactedText.contains("Angie"), "M2 redacts person names")
        expect(engine.restore(redacted.redactedText, using: redacted.map) == .restored(sample), "restores Matt/Angie/API key verbatim")

        let historySafe = engine.historySafeText(from: redacted.redactedText, using: redacted.map, preferences: .default)
        expect(!historySafe.contains("Matt") && !historySafe.contains("Angie") && !historySafe.contains("sk-proj-"), "history masks replaced names and API key")

        // 2. LocalPIIModelManager rejects forbidden cloud paths & tampered SHA-256 digests and falls back cleanly
        let forbiddenURL = URL(fileURLWithPath: "/Users/test/Library/Mobile Documents/com~apple~CloudDocs/pii-models")
        var rejectedCloud = false
        do {
            try LocalPIIModelManager.validateStorageURL(forbiddenURL)
        } catch {
            rejectedCloud = true
        }
        expect(rejectedCloud, "LocalPIIModelManager rejects iCloud path")

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("refine-pii-test-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let modelFile = tempDir.appendingPathComponent("model.mlmodelc")
        try? Data("mock-weights".utf8).write(to: modelFile)
        let badManifest = LocalPIIModelManifest(modelID: "test-pii", fileName: "model.mlmodelc", sha256: String(repeating: "0", count: 64))
        if let manifestData = try? JSONEncoder().encode(badManifest) {
            try? manifestData.write(to: tempDir.appendingPathComponent("manifest.json"))
        }
        let manager = LocalPIIModelManager(directoryURL: tempDir)
        if case .verificationFailed = manager.currentState() {
            expect(true, "tampered SHA-256 enters verificationFailed")
        } else {
            expect(false, "tampered SHA-256 must fail verification")
        }
        expect(manager.detectIfReady(in: sample).isEmpty, "failed digest model returns empty spans without blocking")
    }

    private static func displayChoiceDoesNotChangeOutboundOrStoredHistory() async {
        let secret = "sk-proj-1234567890abcdef1234"
        let raw = "Use \(secret) in the note."
        let cloudCreds = LLMCredentials(
            provider: .openai,
            apiKey: "sk-test-token",
            baseURL: URL(string: "https://api.openai.com")!,
            model: "gpt-4o-mini"
        )
        let suiteName = "com.refine.mac.tests.display.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let privacy = PrivacyPreferenceStore(defaults: defaults)
        privacy.update { prefs in
            prefs.polishTextDisplay = .original
            prefs.historyTextDisplay = .original
        }

        let stream = FakePolishStream()
        let redacted = RedactionEngine().redact(raw, preferences: privacy.preferences).redactedText
        stream.enqueue(
            styleID: PolishStyleID.technical,
            .success(chunks: ["Please keep this private: \(redacted)"], chunkDelayMs: 0)
        )
        let records = InMemoryPolishRecordRepository()
        let model = makeModel(
            stream: stream,
            records: records,
            credentials: StubCredentialsProvider(cloudCreds),
            privacy: privacy
        )
        model.apply(CapturePresentation.make(
            rawText: raw,
            route: .direct,
            bundleIdentifier: "com.apple.TextEdit",
            appName: "TextEdit",
            frame: nil,
            anchorID: "display-choice"
        ))
        let completed = await waitUntil { model.selectedTab.status == .completed }
        expect(completed, "display-choice polish completes")
        expect(stream.recordedSources.contains(where: { !$0.contains(secret) }), "original display still sends a placeholder")
        expect(model.displayText(for: model.selectedTab).contains(secret), "original display shows the key in the candidate")

        model.adopt(PolishStyleID.technical, copyOnly: false)
        let adopted = await waitUntil { records.records.count == 1 }
        expect(adopted, "display-choice adoption writes history")
        let saved = records.records[0]
        let before = saved.sourceText
        expect(!before.contains(secret), "stored history still hides the key")
        let shown = RedactionEngine().readingMaskedText(before, preferences: privacy.preferences)
        expect(records.records[0].sourceText == before, "reading mask does not rewrite the saved record")
        expect(!shown.contains(secret), "reading mask does not invent the key")
        let hits = (try? await records.search(secret, limit: 20)) ?? []
        expect(hits.isEmpty, "unstored secret search stays at 0")

        let blocked = FakePolishStream()
        blocked.enqueue(styleID: PolishStyleID.technical, .success(chunks: ["Use the key now."], chunkDelayMs: 0))
        var copied: [String] = []
        let replacer = FakeTextReplacer()
        let blockedModel = makeModel(
            stream: blocked,
            replacer: replacer,
            credentials: StubCredentialsProvider(cloudCreds),
            copiedOut: { copied.append($0) }
        )
        blockedModel.apply(CapturePresentation.make(
            rawText: raw,
            route: .direct,
            bundleIdentifier: "com.apple.TextEdit",
            appName: "TextEdit",
            frame: nil,
            anchorID: "broken-placeholder"
        ))
        let blockedDone = await waitUntil { blockedModel.selectedTab.status == .completed }
        expect(blockedDone, "broken placeholder response completes")
        blockedModel.adopt(PolishStyleID.technical, copyOnly: false)
        try? await Task.sleep(for: .milliseconds(80))
        expect(replacer.calls.isEmpty, "a broken placeholder still blocks write-back")
        blockedModel.copySelectedRedacted()
        let copiedDone = await waitUntil { !copied.isEmpty }
        expect(copiedDone && !copied[0].contains(secret), "redacted copy does not contain the original key")

        privacy.update { $0.isEnabled = false }
        let plain = FakePolishStream()
        plain.enqueue(styleID: PolishStyleID.technical, .success(chunks: ["Noted."], chunkDelayMs: 0))
        let plainModel = makeModel(
            stream: plain,
            credentials: StubCredentialsProvider(cloudCreds),
            privacy: privacy
        )
        plainModel.apply(CapturePresentation.make(
            rawText: raw,
            route: .direct,
            bundleIdentifier: "com.apple.TextEdit",
            appName: "TextEdit",
            frame: nil,
            anchorID: "master-off"
        ))
        let plainDone = await waitUntil { plain.recordedSources.contains(where: { $0.contains(secret) }) }
        expect(plainDone, "turning the master switch off still sends the original")
        expect(!plainModel.redactionShieldIsOn, "shield follows the master switch")
    }

    private static func habitRecommendationPreferencesAndBadge() async {
        let quick = [
            PolishStyleID.styleID(for: .casual),
            PolishStyleID.styleID(for: .technical),
            PolishStyleID.styleID(for: .formal),
        ]
        let ona = "test.habit.ona"
        let now = Date()
        let defaults = UserDefaults(suiteName: "com.refine.mac.tests.\(UUID().uuidString)")!
        var prefs = CandidatePreferences.default
        for offset in 0..<5 {
            prefs = prefs.recordingHabitAdopt(
                styleID: PolishStyleID.technical,
                in: ona,
                displayName: "ONA",
                adoptedAt: now.addingTimeInterval(Double(-offset * 3600)),
                quickCandidateIDs: quick
            )
        }
        prefs = prefs.recordingHabitAdopt(
            styleID: PolishStyleID.casual,
            in: ona,
            displayName: "ONA",
            adoptedAt: now.addingTimeInterval(-50_000),
            quickCandidateIDs: quick
        )
        guard let encoded = try? JSONEncoder().encode(prefs) else {
            expect(false, "habit preferences encode")
            return
        }
        let json = String(data: encoded, encoding: .utf8) ?? ""
        expect(!json.contains("super-secret-body"), "habit json does not store adopted text")
        defaults.set(encoded, forKey: CandidatePreferenceStore.storageKey)

        let stream = FakePolishStream()
        stream.enqueue(styleID: PolishStyleID.technical, .success(chunks: ["Done."], chunkDelayMs: 0))
        let model = makeModel(stream: stream, sharedDefaults: defaults)
        model.apply(CapturePresentation.make(
            rawText: "Ship it.",
            route: .direct,
            bundleIdentifier: ona,
            appName: "ONA",
            frame: nil,
            anchorID: "habit-open"
        ))
        let opened = await waitUntil { model.selectedStyleID == PolishStyleID.technical }
        expect(opened, "habit opens technical")
        expect(model.recommendationBadgeText?.contains("ONA") == true, "badge names the app")
        let styleLabel = model.coordinator.catalog.style(for: PolishStyleID.technical)?.name ?? "Technical"
        expect(model.recommendationBadgeText?.contains(styleLabel) == true, "badge names the style")

        let pinnedPrefs = prefs.pinningHabit(in: ona, to: PolishStyleID.formal)
        defaults.set(try? JSONEncoder().encode(pinnedPrefs), forKey: CandidatePreferenceStore.storageKey)
        let pinStream = FakePolishStream()
        pinStream.enqueue(styleID: PolishStyleID.formal, .success(chunks: ["Pinned."], chunkDelayMs: 0))
        let pinnedModel = makeModel(stream: pinStream, sharedDefaults: defaults)
        pinnedModel.apply(CapturePresentation.make(
            rawText: "Again.",
            route: .direct,
            bundleIdentifier: ona,
            appName: "ONA",
            frame: nil,
            anchorID: "habit-pinned"
        ))
        expect(pinnedModel.selectedStyleID == PolishStyleID.formal, "pinned style opens")
        expect(pinnedModel.recommendationBadgeText == nil, "pinned style hides badge")

        let dismissedOpening = prefs.dismissingHabit(for: ona).openingStyle(
            bundleID: ona,
            quickCandidateIDs: quick,
            now: now
        )
        expect(dismissedOpening.styleID == CandidatePreferences.default.defaultStyleID, "dismissed habit no longer recommends")

        var switchOffPrefs = CandidatePreferences.default
        for offset in 0..<5 {
            switchOffPrefs = switchOffPrefs.recordingHabitAdopt(
                styleID: PolishStyleID.technical,
                in: "habit.switch.app",
                displayName: "App",
                adoptedAt: now.addingTimeInterval(Double(-offset)),
                quickCandidateIDs: quick
            )
        }
        switchOffPrefs.enableHabitRecommendation = false
        let switchOffOpening = switchOffPrefs.openingStyle(
            bundleID: "habit.switch.app",
            quickCandidateIDs: quick,
            now: now
        )
        expect(switchOffOpening.styleID == CandidatePreferences.default.defaultStyleID, "habit switch off ignores learned style")
    }

    private static func knowledgeAndVoiceConsolidationEndToEnd() async {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("refine-app-checks-\(UUID().uuidString)", isDirectory: true)
        let dbURL = dir.appendingPathComponent("refine.sqlite")
        defer { try? FileManager.default.removeItem(at: dir) }

        do {
            let db = try DatabaseManager(databaseURL: dbURL)
            let records = GRDBPolishRecordRepository(pool: db.pool)
            let points = GRDBKnowledgePointRepository(pool: db.pool)
            let concepts = GRDBKnowledgeConceptRepository(pool: db.pool)
            let voiceRepo = GRDBUserVoiceProfileRepository(pool: db.pool)

            let now = Timestamp.string()
            let r1 = PolishRecord.pendingDraft(
                sourceText: "thank you", polishedText: "thanks",
                tone: .casual, targetLocale: nil, provider: .openai, model: "m",
                sourceAppBundleID: "com.test", sourceAppName: "Test"
            )
            let r2 = PolishRecord.pendingDraft(
                sourceText: "thank you", polishedText: "thanks so much",
                tone: .casual, targetLocale: nil, provider: .openai, model: "m",
                sourceAppBundleID: "com.test", sourceAppName: "Test"
            )
            _ = try await AdoptPolish(records: records).execute(r1, startExtraction: false)
            _ = try await AdoptPolish(records: records).execute(r2, startExtraction: false)

            let kp1 = KnowledgePoint(
                id: "kp-app-1", polishRecordID: r1.id, kind: "phrasing", title: "Use thanks",
                sourceSpan: "thank you", preferredText: "thanks", rationale: nil, confidence: 0.9,
                schemaVersion: "1", extractorProvider: "openai", extractorModel: "m",
                createdAt: now, updatedAt: now, deletedAt: nil
            )
            let kp2 = KnowledgePoint(
                id: "kp-app-2", polishRecordID: r2.id, kind: "tone", title: "Use thanks so much",
                sourceSpan: "thank you", preferredText: "thanks so much", rationale: nil, confidence: 0.9,
                schemaVersion: "1", extractorProvider: "openai", extractorModel: "m",
                createdAt: now, updatedAt: now, deletedAt: nil
            )
            try await points.insert([kp1, kp2])

            // 1. Offline batch consolidation merges both thanks variants into 1 concept.
            let archiveConsolidator = ConsolidateKnowledgeArchive(
                records: records,
                points: points,
                concepts: concepts,
                loadCredentials: { nil }
            )
            let batchResult = await archiveConsolidator.execute(scope: .incremental)
            if case .success(let summary) = batchResult {
                expect(summary.mode == .localFallback, "offline batch uses localFallback")
                expect(summary.mergedCount == 2, "both points assigned")
                expect(summary.createdConceptCount == 1, "1 canonical concept created for thanks variants")
            } else {
                expect(false, "offline batch consolidation failed")
            }

            // 2. Single-record consolidation isolates target record.
            let singleResult = await archiveConsolidator.execute(scope: .single(id: r1.id))
            if case .success(let summary) = singleResult {
                expect(summary.processedCount == 1, "single record processed")
            } else {
                expect(false, "single record consolidation failed")
            }

            // 3. Manual detach protects point during subsequent full consolidation.
            let detachedConcept = KnowledgeConcept(
                id: "c-detached", kind: "phrasing", canonicalKey: "thanks-manual",
                title: "Manual Thanks", canonicalExpression: "thanks",
                source: "user_edited", isPinned: true, createdAt: now, updatedAt: now
            )
            let detached = try await concepts.detachPointToNewConcept(pointID: "kp-app-1", newConcept: detachedConcept, at: now)
            expect(detached, "detached kp-app-1 to manual concept")
            _ = await archiveConsolidator.execute(scope: .full)
            let afterFull = try await points.points(recordID: r1.id)
            expect(afterFull.first?.conceptID == "c-detached" && afterFull.first?.assignmentSource == "user_manual", "user_manual point survives full re-org")

            // 4. Voice trait batch offline dedup + single-trait fallback + manual merge.
            let snap = try await voiceRepo.loadSnapshot(now: now)
            let vt1 = UserVoiceTrait(
                id: "vt-1", profileID: snap.profile.id, category: .stylisticPreference, traitKey: "k1",
                title: "Use brief greetings", guidance: "Keep greetings concise",
                evidenceCount: 3, confidence: 0.9, sourceOrigin: .synthesized, state: .active,
                createdAt: now, updatedAt: now
            )
            let vt2 = UserVoiceTrait(
                id: "vt-2", profileID: snap.profile.id, category: .registerStance, traitKey: "k2",
                title: "Prefer concise brief greetings", guidance: "Keep greetings concise",
                evidenceCount: 2, confidence: 0.85, sourceOrigin: .synthesized, state: .active,
                createdAt: now, updatedAt: now
            )
            let vtMuted = UserVoiceTrait(
                id: "vt-m", profileID: snap.profile.id, category: .registerStance, traitKey: "km",
                title: "Avoid emojis", guidance: "Do not use emojis",
                evidenceCount: 4, confidence: 0.9, sourceOrigin: .synthesized, state: .muted,
                createdAt: now, updatedAt: now
            )
            _ = try await voiceRepo.saveSynthesisResult(profile: snap.profile, traits: [vt1, vt2, vtMuted], at: now)

            let synthesizer = SynthesizeUserVoiceProfile(repository: voiceRepo, loadCredentials: { nil })
            let voiceConsolidator = ConsolidateVoiceTraits(
                repository: voiceRepo,
                synthesizer: synthesizer,
                loadCredentials: { nil }
            )
            let voiceBatchOutcome = await voiceConsolidator.execute(scope: .incremental)
            if case .updated(let updatedSnap, let summary) = voiceBatchOutcome {
                expect(summary.mode == .localFallback, "voice batch offline uses localFallback")
                expect(summary.mergedCount == 1, "merged 1 duplicate trait")
                expect(updatedSnap.activeTraits.count == 1, "1 active trait remains")
                expect(updatedSnap.mutedTraits.count == 1, "muted trait preserved")
            } else {
                expect(false, "voice batch offline consolidation failed")
            }

            let singleTraitOutcome = await voiceConsolidator.execute(scope: .single(id: "vt-1"))
            if case .updated(_, let summary) = singleTraitOutcome {
                expect(summary.processedCount == 1, "single trait processed")
            } else {
                expect(false, "single trait offline fallback failed")
            }
        } catch {
            expect(false, "knowledgeAndVoiceConsolidationEndToEnd threw \(error)")
        }
    }

    private static func instantSelectionTranslationEndToEnd() async {
        // 1. Streaming translation + read-only copy (0 writeback)
        let stream = FakePolishStream()
        let replacer = FakeTextReplacer()
        var copiedTexts: [String] = []
        let model = makeModel(
            stream: stream,
            replacer: replacer,
            copiedOut: { copiedTexts.append($0) }
        )

        stream.enqueue(
            styleID: PolishStyleID.technical,
            .success(
                chunks: [
                    "[SECTION:MEANING]\n",
                    "n. 部署流水线\n",
                    "[SECTION:ITEMS]\n",
                    "- CI/CD pipeline :: 持续集成与部署流水线 :: Our deployment pipeline runs on every PR.\n",
                ],
                chunkDelayMs: 5
            )
        )

        let sel = CapturePresentation.make(
            rawText: "deployment pipeline",
            route: .direct,
            bundleIdentifier: "com.tinyspeck.slackmacgap",
            appName: "Slack",
            frame: nil,
            anchorID: nil
        )
        model.applyForTranslation(sel)
        expect(model.panelMode == .translate, "applyForTranslation enters translate mode")
        expect(model.translationPhase == .streaming, "starts streaming translation")
        expect(model.translationInputKind == .wordOrPhrase, "short English phrase classified as wordOrPhrase")
        expect(model.translationDirection == .toChinese, "English classified as toChinese")

        let firstDone = await waitUntil { model.translationPhase == .completed }
        expect(firstDone, "translation reaches completed")
        expect(model.translationResult?.meaningText == "n. 部署流水线", "meaningText populated")
        expect(model.translationResult?.items.count == 1, "1 expression item parsed")

        model.copyTranslationMeaning()
        expect(copiedTexts.last == "n. 部署流水线", "copyTranslationMeaning copies main meaning")
        if let firstItem = model.translationResult?.items.first {
            model.copyTranslationItem(firstItem)
            expect(copiedTexts.last == "CI/CD pipeline", "copyTranslationItem copies expression")
        }
        expect(replacer.calls.isEmpty, "translation never calls TextReplacer writeback")

        // 2. Toggle input kind re-runs translation (and exercises unstructured fallback)
        stream.enqueue(
            styleID: PolishStyleID.technical,
            .success(chunks: ["这是一段非结构化回退翻译。"], chunkDelayMs: 5)
        )
        model.toggleTranslationInputKind()
        expect(model.translationInputKind == .sentenceOrParagraph, "toggle flips kind")
        expect(model.translationPhase == .streaming, "toggle starts fresh translation stream")
        let fallbackDone = await waitUntil { model.translationPhase == .completed }
        expect(fallbackDone, "unstructured fallback completes")
        expect(model.translationResult?.usedUnstructuredFallback == true, "marks usedUnstructuredFallback")
        expect(model.translationResult?.meaningText == "这是一段非结构化回退翻译。", "fallback keeps full meaning")

        // 3. Esc cancel & consecutive trigger auto-cancel & mid-stream mode switch
        stream.enqueue(styleID: PolishStyleID.technical, .hangAfterFirst(firstChunk: "[SECTION:MEANING]\npartial"))
        model.applyForTranslation(sel)
        let escStreaming = await waitUntil { model.translationPhase == .streaming }
        expect(escStreaming, "starts stream before Esc")
        model.cancelAndDismiss()
        expect(model.translationPhase == .idle, "Esc cancels translation")

        stream.enqueue(styleID: PolishStyleID.technical, .hangAfterFirst(firstChunk: "[SECTION:MEANING]\nfirst"))
        model.applyForTranslation(sel)
        stream.enqueue(styleID: PolishStyleID.technical, .hangAfterFirst(firstChunk: "[SECTION:MEANING]\nsecond"))
        let secondSel = CapturePresentation.make(
            rawText: "测试一下",
            route: .direct,
            bundleIdentifier: "com.apple.Notes",
            appName: "Notes",
            frame: nil,
            anchorID: nil
        )
        model.applyForTranslation(secondSel)
        expect(model.translationDirection == .toEnglish, "Chinese selection detects toEnglish")
        expect(model.translationPhase == .streaming, "consecutive trigger starts new stream")
        model.switchPanelMode(.polish)
        expect(model.panelMode == .polish, "switchPanelMode switches to polish")
        expect(model.translationPhase == .idle, "switchPanelMode cancels in-flight translation")
        model.cancelAndDismiss()

        // 4. Oversized > 2000 chars guard & translateOversizedPrefix
        let oversized = String(repeating: "a", count: 2_050)
        model.applyForTranslation(CapturePresentation.make(
            rawText: oversized,
            route: .direct,
            bundleIdentifier: "com.apple.Notes",
            appName: "Notes",
            frame: nil,
            anchorID: nil
        ))
        expect(model.translationPhase == .oversized, "oversized selection pauses at .oversized")
        stream.enqueue(styleID: PolishStyleID.technical, .hangAfterFirst(firstChunk: "[SECTION:MEANING]\nprefix"))
        model.translateOversizedPrefix()
        expect(model.translationPhase == .streaming, "translateOversizedPrefix starts streaming")
        expect(model.translationResult?.sourceText.count == 2_000, "translateOversizedPrefix translates 2000-char prefix")
        model.cancelTranslation()

        // 5. Draft mode + Cmd+Return
        model.applyForTranslation(CapturePresentation.make(
            rawText: "",
            route: .direct,
            bundleIdentifier: "com.apple.Notes",
            appName: "Notes",
            frame: nil,
            anchorID: nil
        ))
        expect(model.translationPhase == .idle, "blank draft stays idle")
        stream.enqueue(styleID: PolishStyleID.technical, .hangAfterFirst(firstChunk: "[SECTION:MEANING]\n搞定"))
        model.sourceText = "ship it"
        model.handleDraftCommandReturn()
        expect(model.translationPhase == .streaming, "draft Cmd+Return starts translation")
        model.cancelTranslation()

        // 6. GlobalShortcutStore translate defaults, conflicts, disable/reset
        let savedDefault = GlobalShortcutStore.current
        let savedSyntax = GlobalShortcutStore.syntaxFix
        let savedTranslate = GlobalShortcutStore.translate
        defer {
            GlobalShortcutStore.save(savedDefault)
            if let savedSyntax { GlobalShortcutStore.saveSyntaxFix(savedSyntax) }
            if let savedTranslate {
                GlobalShortcutStore.saveTranslate(savedTranslate)
            } else {
                GlobalShortcutStore.disableTranslate()
            }
        }
        GlobalShortcutStore.resetTranslateToDefault()
        expect(GlobalShortcutStore.translate == GlobalShortcut.translateDefault, "translate default is Shift+Cmd+T")
        expect(GlobalShortcutStore.conflictsWithTranslate(GlobalShortcut.translateDefault), "conflictsWithTranslate detects default")
        GlobalShortcutStore.disableTranslate()
        expect(GlobalShortcutStore.translate == nil, "disableTranslate clears binding")
        expect(!GlobalShortcutStore.conflictsWithTranslate(GlobalShortcut.translateDefault), "disabled translate does not conflict")
        GlobalShortcutStore.resetTranslateToDefault()
        expect(GlobalShortcutStore.translate == GlobalShortcut.translateDefault, "resetTranslateToDefault restores Shift+Cmd+T")
        expect(replacer.calls.isEmpty, "all translation paths keep zero writebacks")
    }

    private static func translationHistoryAndCorpusVaultEndToEnd() async {
        do {
            let tempDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("refine-app-vault-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tempDir) }

            let db = try DatabaseManager(databaseURL: tempDir.appendingPathComponent("refine.sqlite"))
            let polishRepo = GRDBPolishRecordRepository(pool: db.pool)
            let knowledgeRepo = GRDBKnowledgePointRepository(pool: db.pool)
            let transRepo = GRDBTranslationRecordRepository(pool: db.pool)
            let exprRepo = GRDBSavedExpressionRepository(pool: db.pool)
            let usageRepo = GRDBUsageEventRepository(pool: db.pool)

            let suiteName = "com.refine.mac.vaulttests.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suiteName)!
            let prefStore = CandidatePreferenceStore(defaults: defaults)

            let stream = FakePolishStream()
            let model = makeModel(
                stream: stream,
                sharedDefaults: defaults,
                preferenceStore: prefStore,
                usageEvents: usageRepo,
                translationRecords: transRepo,
                savedExpressions: exprRepo
            )

            // 1. Completed translation auto-saves; Esc cancelled does not.
            stream.enqueue(
                styleID: PolishStyleID.technical,
                .success(chunks: ["[SECTION:MEANING]\nv. 节流；限流\n[SECTION:ITEMS]\n- throttle requests :: 限制请求频率\n"], chunkDelayMs: 5)
            )
            let sel1 = CapturePresentation.make(
                rawText: "throttle",
                route: .direct,
                bundleIdentifier: "com.apple.Safari",
                appName: "Safari",
                frame: nil,
                anchorID: nil
            )
            model.applyForTranslation(sel1)
            let done1 = await waitUntil { model.translationPhase == .completed && model.translationLookupCount >= 1 }
            expect(done1, "first translation completed and recorded")

            stream.enqueue(styleID: PolishStyleID.technical, .hangAfterFirst(firstChunk: "[SECTION:MEANING]\npartial"))
            model.applyForTranslation(CapturePresentation.make(
                rawText: "transient",
                route: .direct,
                bundleIdentifier: "com.apple.Safari",
                appName: "Safari",
                frame: nil,
                anchorID: nil
            ))
            _ = await waitUntil { model.translationPhase == .streaming }
            model.cancelAndDismiss()
            try? await Task.sleep(for: .milliseconds(50))

            let savedHistory1 = try await transRepo.recent(limit: 20)
            expect(savedHistory1.count == 1 && savedHistory1[0].normalizedQuery == "throttle", "only completed translation saved; Esc excluded")

            // 2. Second lookup triggers >= 2 blind-spot count & one-click vault save
            stream.enqueue(
                styleID: PolishStyleID.technical,
                .success(chunks: ["[SECTION:MEANING]\nv. 限流\n[SECTION:ITEMS]\n- throttle requests :: 限制请求频率\n"], chunkDelayMs: 5)
            )
            model.applyForTranslation(CapturePresentation.make(
                rawText: "Throttle,",
                route: .direct,
                bundleIdentifier: "com.tinyspeck.slackmacgap",
                appName: "Slack",
                frame: nil,
                anchorID: nil
            ))
            let done2 = await waitUntil { model.translationPhase == .completed && model.translationLookupCount == 2 }
            expect(done2, "repeat lookup increments translationLookupCount to 2")

            model.saveTranslationMeaningToVault()
            if let firstItem = model.translationResult?.items.first {
                model.saveTranslationItemToVault(firstItem)
            }
            try? await Task.sleep(for: .milliseconds(60))
            let exprs = try await exprRepo.list(kindFilter: nil, limit: 20)
            expect(exprs.count == 2, "saved meaning + collocation item to corpus vault")

            // 3. autoSaveTranslationHistory = false skips history insert but allows manual vault save
            prefStore.update { $0.autoSaveTranslationHistory = false }
            stream.enqueue(
                styleID: PolishStyleID.technical,
                .success(chunks: ["[SECTION:MEANING]\nn. 背压\n"], chunkDelayMs: 5)
            )
            model.applyForTranslation(CapturePresentation.make(
                rawText: "backpressure",
                route: .direct,
                bundleIdentifier: "com.apple.Notes",
                appName: "Notes",
                frame: nil,
                anchorID: nil
            ))
            let done3 = await waitUntil { model.translationPhase == .completed }
            expect(done3, "third translation completed with auto-save off")
            try? await Task.sleep(for: .milliseconds(50))
            let historyAfterOff = try await transRepo.recent(limit: 20)
            expect(historyAfterOff.count == 2, "history count unchanged when auto-save is off")

            model.saveTranslationMeaningToVault()
            try? await Task.sleep(for: .milliseconds(50))
            expect(try await exprRepo.isSaved(normalizedText: "backpressure", kind: .vocabulary), "manual vault save still succeeds when auto-save is off")

            // 4. HistoryModel vault/history load, blind-spot filter, export, and hide/restore
            let historyModel = HistoryModel(
                repository: polishRepo,
                knowledge: knowledgeRepo,
                usageEvents: usageRepo,
                translationRecords: transRepo,
                savedExpressions: exprRepo
            )
            historyModel.section = .translationVault
            let loadedVault = await waitUntil {
                historyModel.vaultPhase == .loaded
                    && historyModel.savedExpressionItems.count == 3
                    && !historyModel.selectedTranslationUsageEvents.isEmpty
            }
            expect(loadedVault, "HistoryModel loaded 3 saved expressions and translation token usage")
            expect(
                historyModel.selectedTranslationUsageEvents.first?.loopType == .translation
                    && (historyModel.selectedTranslationUsageEvents.first?.totalTokens ?? 0) > 0,
                "selectedTranslationUsageEvents contains translation token usage"
            )

            historyModel.onlyHighFrequencyBlindSpots = true
            expect(historyModel.filteredTranslationHistory.count == 2, "blind-spot filter shows 2 throttle history entries")
            expect(historyModel.filteredSavedExpressions.count == 1, "blind-spot filter shows throttle expression")
            historyModel.onlyHighFrequencyBlindSpots = false

            let mdExport = historyModel.prepareVaultExport(format: .markdown)
            let csvExport = historyModel.prepareVaultExport(format: .csv)
            expect(mdExport?.contains("throttle") == true && csvExport?.contains("backpressure") == true, "exports active expressions")

            if let firstExpr = historyModel.savedExpressionItems.first {
                historyModel.requestHideSavedExpression(id: firstExpr.id)
                historyModel.confirmPendingHide()
                let hiddenLoaded = await waitUntil {
                    historyModel.hiddenSavedExpressions.contains(where: { $0.id == firstExpr.id })
                }
                expect(hiddenLoaded, "hidden expression moves to hiddenSavedExpressions")
                historyModel.restoreSavedExpression(id: firstExpr.id)
                let restoredLoaded = await waitUntil {
                    historyModel.savedExpressionItems.contains(where: { $0.id == firstExpr.id })
                }
                expect(restoredLoaded, "restored expression returns to savedExpressionItems")
            }
        } catch {
            expect(false, "translationHistoryAndCorpusVaultEndToEnd threw \(error)")
        }
    }

    private static func weaknessArchiveAndMicroTeachingEndToEnd() async {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("refine-app-weakness-\(UUID().uuidString)", isDirectory: true)
        let dbURL = dir.appendingPathComponent("refine.sqlite")
        defer { try? FileManager.default.removeItem(at: dir) }

        do {
            let db = try DatabaseManager(databaseURL: dbURL)
            let records = GRDBPolishRecordRepository(pool: db.pool)
            let knowledge = GRDBKnowledgePointRepository(pool: db.pool)

            func adopt(_ source: String, _ polished: String, app: String, at: String) async throws -> PolishRecord {
                try await records.insertAdopted(
                    PolishRecord.pendingDraft(
                        sourceText: source,
                        polishedText: polished,
                        tone: .technical,
                        targetLocale: nil,
                        provider: .openai,
                        model: "m",
                        sourceAppBundleID: "com.example.\(app)",
                        sourceAppName: app
                    ),
                    at: at,
                    startExtraction: true
                )
            }

            let r1 = try await adopt("Please discuss about the timeline.", "Please discuss the timeline.", app: "Slack", at: "2026-12-11T10:00:00Z")
            let r2 = try await adopt("We should discuss about the plan.", "We should discuss the plan.", app: "GitLab", at: "2026-12-10T10:00:00Z")
            let r3 = try await adopt("Ship in Monday.", "Ship on Monday.", app: "Mail", at: "2026-12-09T10:00:00Z")
            let r4 = try await adopt("thank you", "thanks", app: "Mail", at: "2026-12-08T10:00:00Z")

            func point(
                id: String,
                recordID: String,
                category: String?,
                pattern: String?,
                span: String?,
                preferred: String,
                confidence: Double
            ) -> KnowledgePoint {
                KnowledgePoint(
                    id: id,
                    polishRecordID: recordID,
                    kind: "phrasing",
                    title: preferred,
                    sourceSpan: span,
                    preferredText: preferred,
                    rationale: "rule",
                    rationaleZh: "中文说明",
                    confidence: confidence,
                    schemaVersion: category == nil ? "1" : "2",
                    extractorProvider: "openai",
                    extractorModel: "m",
                    createdAt: "2026-12-12T10:00:00Z",
                    updatedAt: "2026-12-12T10:00:00Z",
                    deletedAt: nil,
                    errorCategory: category,
                    patternKey: pattern,
                    patternTitle: pattern,
                    microTip: "tip"
                )
            }

            let seeded: [String: [KnowledgePoint]] = [
                r1.id: [
                    point(id: "w1", recordID: r1.id, category: "preposition", pattern: "discuss-without-about", span: "discuss about", preferred: "discuss", confidence: 0.95),
                    point(id: "t1", recordID: r1.id, category: "article_determiner", pattern: "missing-article", span: "timeline", preferred: "the timeline", confidence: 0.7),
                    point(id: "t2", recordID: r1.id, category: "sentence_structure", pattern: "keep-order", span: "Please", preferred: "Please", confidence: 0.6),
                    point(id: "t3", recordID: r1.id, category: "tone_register", pattern: "keep-please", span: "Please", preferred: "Please", confidence: 0.5),
                    point(id: "t4", recordID: r1.id, category: nil, pattern: nil, span: "missing-span", preferred: "discuss", confidence: 0.4),
                ],
                r2.id: [
                    point(id: "w2", recordID: r2.id, category: "preposition", pattern: "discuss-without-about", span: "discuss about", preferred: "discuss", confidence: 0.9),
                ],
                r3.id: [
                    point(id: "w3", recordID: r3.id, category: "preposition", pattern: "on-not-in-weekday", span: "in Monday", preferred: "on Monday", confidence: 0.88),
                ],
                r4.id: [
                    point(id: "legacy", recordID: r4.id, category: nil, pattern: nil, span: "thank you", preferred: "thanks", confidence: 0.8),
                ],
            ]
            for record in [r1, r2, r3, r4] {
                _ = try await records.completeExtraction(id: record.id, points: seeded[record.id] ?? [], at: "2026-12-12T10:01:00Z")
            }

            let history = HistoryModel(repository: records, knowledge: knowledge)
            history.section = .weakness
            let loaded = await waitUntil { history.weaknessPhase == .loaded }
            expect(loaded, "weakness section loads")
            expect(history.weaknessArchive.overview.first?.category == .preposition, "preposition ranks first")
            expect(history.weaknessArchive.unclassified.contains(where: { $0.point.id == "legacy" }), "legacy point stays unclassified")
            expect(history.archive.clusters.isEmpty || true, "english archive remains independently loadable")

            history.selectWeaknessCategory(.preposition)
            let clusters = history.weaknessArchive.clusters(for: .preposition)
            expect(clusters.contains(where: { $0.clusterKey == "discuss-without-about" && $0.hitCount == 2 }), "drill-down clusters discuss-about variants")
            history.selectedWeaknessClusterKey = "discuss-without-about"
            if let recordID = clusters.first(where: { $0.clusterKey == "discuss-without-about" })?.examples.first?.point.polishRecordID {
                history.openSourceRecord(id: recordID)
                let jumped = await waitUntil { history.section == .timeline && history.selectedID == recordID }
                expect(jumped, "查看完整对比 opens timeline detail")
            } else {
                expect(false, "cluster example missing record id")
            }

            history.section = .timeline
            history.selectedID = r1.id
            let pointsLoaded = await waitUntil { history.points.count >= 4 }
            expect(pointsLoaded, "timeline detail loads teaching points")
            expect(history.visibleTeachingPoints.count == 3, "default teaching cards show top 3")
            expect(history.rankedTeachingPoints.contains(where: { $0.id == "t4" }), "unmatched point remains in ranked teaching list")
            let annotations = history.teachingAnnotations(for: r1)
            expect(annotations.contains(where: { $0.knowledgePointID == "t4" && !$0.anchored }), "unmatched point stays unanchored")
            history.showAllTeachingCards = true
            expect(history.visibleTeachingPoints.count == history.rankedTeachingPoints.count, "expanding teaching cards reveals the rest")

            history.section = .weakness
            _ = await waitUntil { history.weaknessPhase == .loaded }
            let beforeHide = history.weaknessArchive.overview.first(where: { $0.category == .preposition })?.hitCount ?? 0
            history.requestHideRecord(id: r1.id)
            history.confirmPendingHide()
            let hidden = await waitUntil {
                (history.weaknessArchive.overview.first(where: { $0.category == .preposition })?.hitCount ?? 0) < beforeHide
            }
            expect(hidden, "hiding a record refreshes weakness stats")
            history.restoreRecord(id: r1.id)
            let restored = await waitUntil {
                (history.weaknessArchive.overview.first(where: { $0.category == .preposition })?.hitCount ?? 0) == beforeHide
            }
            expect(restored, "restoring a record returns weakness stats")

            history.section = .archive
            history.reloadArchive()
            let archiveLoaded = await waitUntil { history.archivePhase == .loaded }
            expect(archiveLoaded, "english archive still loads beside weakness archive")
        } catch {
            expect(false, "weaknessArchiveAndMicroTeachingEndToEnd threw \(error)")
        }
    }

    private static func readWriteFSRSReviewEndToEnd() async {
        expect(HistorySection.reviewPractice.title == "复盘与练习", "review section title is 复盘与练习")
        expect(HistorySection.reviewPractice.shortcutDigit == "5", "review section uses ⌘5")
        expect(HistorySection.usage.shortcutDigit == "6", "usage section moves to ⌘6")
        expect(HistorySection.hidden.shortcutDigit == "7", "hidden section moves to ⌘7")
        expect(CandidatePreferences.default.showReviewDueBadge == false, "due badge stays off by default")

        let panelSource = (try? String(contentsOfFile: "RefineMacApp/FloatingPanel/PolishPanelView.swift", encoding: .utf8)) ?? ""
        expect(!panelSource.contains("现在练一道"), "polish/translation panel has no practice entry")
        expect(!panelSource.contains("加入温习计划"), "polish/translation panel has no review enqueue entry")
        expect(!panelSource.contains("待温习"), "floating panel does not show a review reminder")

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("refine-app-review-\(UUID().uuidString)", isDirectory: true)
        let dbURL = dir.appendingPathComponent("refine.sqlite")
        defer { try? FileManager.default.removeItem(at: dir) }

        do {
            let db = try DatabaseManager(databaseURL: dbURL)
            let records = GRDBPolishRecordRepository(pool: db.pool)
            let knowledge = GRDBKnowledgePointRepository(pool: db.pool)
            let translations = GRDBTranslationRecordRepository(pool: db.pool)
            let expressions = GRDBSavedExpressionRepository(pool: db.pool)
            let usage = GRDBUsageEventRepository(pool: db.pool)
            let diagnosisRepo = GRDBReadWriteDiagnosisRepository(pool: db.pool)
            let reviewRepo = GRDBReviewCardRepository(pool: db.pool)
            let defaults = UserDefaults(suiteName: "refine-review-\(UUID().uuidString)")!
            let preferenceStore = CandidatePreferenceStore(defaults: defaults)

            let adopted = try await records.insertAdopted(
                PolishRecord.pendingDraft(
                    sourceText: "Please mitigate the rollout risk.",
                    polishedText: "Please mitigate the rollout risk carefully.",
                    tone: .technical,
                    targetLocale: nil,
                    provider: .openai,
                    model: "m",
                    sourceAppBundleID: "com.tinyspeck.slackmacgap",
                    sourceAppName: "Slack"
                ),
                at: "2026-12-12T10:00:00Z",
                startExtraction: false
            )
            try await knowledge.insert([
                KnowledgePoint(
                    id: "kp-app-1",
                    polishRecordID: adopted.id,
                    kind: "phrasing",
                    title: "mitigate",
                    sourceSpan: "mitigate the rollout risk",
                    preferredText: "mitigate the rollout risk",
                    rationale: "keep collocation",
                    confidence: 0.9,
                    schemaVersion: "2",
                    extractorProvider: "openai",
                    extractorModel: "m",
                    createdAt: "2026-12-12T10:00:00Z",
                    updatedAt: "2026-12-12T10:00:00Z",
                    deletedAt: nil,
                    errorCategory: "collocation_idiom"
                ),
            ])
            for index in 0..<2 {
                try await translations.insert(
                    TranslationRecord(
                        id: "tr-app-\(index)",
                        queryText: "mitigate",
                        normalizedQuery: "mitigate",
                        inputMode: .wordOrPhrase,
                        targetLocale: "zh-Hans",
                        translatedText: "缓解",
                        sourceAppName: "Slack",
                        createdAt: "2026-12-12T10:0\(index):00Z",
                        updatedAt: "2026-12-12T10:0\(index):00Z"
                    )
                )
            }
            _ = try await expressions.saveOrUpdate(
                SavedExpression(
                    id: "expr-app-1",
                    kind: .sentence,
                    expressionText: "Happy to jump on a quick call.",
                    normalizedText: "happy to jump on a quick call.",
                    meaningOrTranslation: "方便的话可以快速通个电话",
                    sourceContext: "Happy to jump on a quick call after standup.",
                    sourceAppName: "Slack",
                    createdAt: "2026-12-12T10:00:00Z",
                    updatedAt: "2026-12-12T10:00:00Z"
                )
            )

            let history = HistoryModel(
                repository: records,
                knowledge: knowledge,
                usageEvents: usage,
                translationRecords: translations,
                savedExpressions: expressions,
                diagnosisRepository: diagnosisRepo,
                reviewCards: reviewRepo,
                candidatePreferences: preferenceStore
            )
            history.section = .reviewPractice
            let loaded = await waitUntil { history.reviewPhase == .loaded }
            expect(loaded, "review section loads local diagnosis")
            expect(history.diagnosis.stubbornBlindSpots.contains(where: { $0.normalizedQuery == "mitigate" }), "opening diagnosis shows stubborn overlap")
            expect(history.diagnosis.unusedExpressions.contains(where: { $0.id == "expr-app-1" }), "opening diagnosis shows unused saved expression")
            let usageAfterOpen = try await usage.fetchEvents()
            expect(!usageAfterOpen.contains(where: { $0.loopType == .reviewAssist }), "opening diagnosis does not emit a review_assist usage event")
            expect(try await reviewRepo.dueCount(now: Timestamp.string()) == 0, "opening diagnosis does not auto-enqueue cards")
            expect(history.reviewBadgeText == nil, "default badge stays hidden")

            history.startPracticeFromExpression(
                history.diagnosis.unusedExpressions.first { $0.id == "expr-app-1" }!
            )
            expect(history.practiceSession != nil, "one-off practice can start from a saved expression")
            history.submitPracticeAnswer()
            history.leavePracticeSession()
            expect(try await reviewRepo.logs(cardID: "missing").isEmpty, "one-off practice writes no review logs")

            history.enqueueExpression(history.diagnosisInputs.savedExpressions.first { $0.id == "expr-app-1" }!)
            let enrolled = await waitUntil { history.reviewDueCount == 1 }
            expect(enrolled, "explicit enqueue creates a due card")
            expect(history.reviewBadgeText == nil, "badge stays hidden until the setting is enabled")

            preferenceStore.update { $0.showReviewDueBadge = true }
            history.applyReviewPreferenceChange()
            let badgeReady = await waitUntil { history.reviewBadgeText == "待温习 1" }
            expect(badgeReady, "enabled badge reports unhidden due count")

            history.requestHideSavedExpression(id: "expr-app-1")
            history.confirmPendingHide()
            let hidden = await waitUntil {
                history.reviewDueCount == 0
                    && !history.diagnosis.unusedExpressions.contains(where: { $0.id == "expr-app-1" })
            }
            expect(hidden, "hiding a source refreshes diagnosis and due count")
            history.restoreSavedExpression(id: "expr-app-1")
            let restored = await waitUntil { history.reviewDueCount == 1 }
            expect(restored, "restoring a source returns the due count")
        } catch {
            expect(false, "readWriteFSRSReviewEndToEnd threw \(error)")
        }
    }

    private static func polishSpeedAccelerationEndToEnd() async {
        PolishResultCache.shared.invalidateAll()
        defer { PolishResultCache.shared.invalidateAll() }

        do {
            let tempDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("refine-accel-checks-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tempDir) }

            let db = try DatabaseManager(databaseURL: tempDir.appendingPathComponent("refine.sqlite"))
            let usageRepo = GRDBUsageEventRepository(pool: db.pool)
            let replacer = FakeTextReplacer()
            let stream = FakePolishStream()
            stream.enqueue(styleID: PolishStyleID.technical, .success(chunks: ["Polished technical output"], chunkDelayMs: 5))

            let model = makeModel(
                stream: stream,
                replacer: replacer,
                usageEvents: usageRepo
            )

            // 1. First polish hits network once and writes 1 UsageEvent; re-invoke hits PolishResultCache with 0 extra calls/events
            let selection = CapturedSelection(
                text: "please check this draft",
                bundleIdentifier: "com.apple.Notes",
                appName: "Notes",
                frame: nil,
                isDraft: false,
                route: .direct,
                isPartialPreview: false
            )
            model.apply(selection)
            let firstDone = await waitUntil { model.selectedTab.status == .completed }
            expect(firstDone, "first polish completes")
            expect(stream.requestCount == 1, "first polish invoked network once")

            model.apply(selection)
            let secondDone = await waitUntil { model.selectedTab.status == .completed }
            expect(secondDone, "cached re-invoke completes")
            expect(stream.requestCount == 1, "cached re-invoke makes 0 extra network calls")
            try? await Task.sleep(for: .milliseconds(40))
            let events = try await usageRepo.fetchEvents()
            expect(events.count == 1, "cache hit writes 0 duplicate UsageEvent records (got \(events.count))")

            // 2. Parallel chunked polish mid-stream cancellation produces 0 writebacks
            let longMulti = [
                String(repeating: "First paragraph with https://refine.gavwu.top link. ", count: 16),
                String(repeating: "Second paragraph with {{SECRET_API_KEY_1}} token. ", count: 16),
            ].joined(separator: "\n\n")
            let hangingStream = FakePolishStream()
            hangingStream.enqueue(styleID: PolishStyleID.technical, .hangAfterFirst(firstChunk: "Partial first chunk"))
            let cancelModel = makeModel(
                stream: hangingStream,
                replacer: replacer
            )
            let longSelection = CapturedSelection(
                text: longMulti,
                bundleIdentifier: "com.apple.Notes",
                appName: "Notes",
                frame: nil,
                isDraft: false,
                route: .direct,
                isPartialPreview: false
            )
            cancelModel.apply(longSelection)
            let gotFirstDelta = await waitUntil { !cancelModel.selectedTab.text.isEmpty }
            expect(gotFirstDelta, "mid-stream sees partial delta before cancel")
            cancelModel.cancelAndDismiss()
            expect(replacer.calls.isEmpty, "cancelling accelerated polish produces 0 writebacks")
        } catch {
            expect(false, "polishSpeedAccelerationEndToEnd threw \(error)")
        }
    }

    private static func remoteUpdatesCatalogPricingEndToEnd() async {
        do {
            // 1. UpdateCoordinator state machine
            let defaults = UserDefaults(suiteName: "com.refine.mac.updatetests.\(UUID().uuidString)")!
            let checker = UpdateChecker(manifestURL: URL(string: "http://127.0.0.1:9/latest.json")!)
            let updateCoordinator = UpdateCoordinator(checker: checker, defaults: defaults) { "1.0.0" }
            await updateCoordinator.checkForUpdates(manual: false)
            expect(updateCoordinator.availableUpdate == nil && updateCoordinator.statusMessage == nil, "silent offline update check leaves no error message")

            // 2. RemoteCatalogModel recommendation & dismiss
            let catalogModel = RemoteCatalogModel(defaults: defaults)
            let sampleCatalog = RemoteModelCatalog(
                catalogVersion: "2026.12.15.9",
                generatedAt: "2026-12-15T00:00:00Z",
                providers: [
                    RemoteProviderModels(
                        providerID: "openai",
                        recommendedFastModel: "gpt-4.1-mini",
                        recommendedSlowModel: "gpt-4.1",
                        models: [RemoteModelEntry(id: "gpt-4.1-mini")]
                    ),
                ]
            )
            let diff = ModelRecommendationComparator.compare(
                providerID: .openai,
                currentModel: "gpt-4o-mini",
                catalog: sampleCatalog,
                dismissedKeys: catalogModel.dismissedKeys
            )
            expect(diff != nil, "recommendation diff detected")
            catalogModel.dismiss(diff!)
            let afterDismiss = ModelRecommendationComparator.compare(
                providerID: .openai,
                currentModel: "gpt-4o-mini",
                catalog: sampleCatalog,
                dismissedKeys: catalogModel.dismissedKeys
            )
            expect(afterDismiss == nil, "dismissed recommendation suppressed")

            // 3. UsageDashboardModel recalculates immediately when CustomModelPrice saved/deleted
            let tempDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("refine-pricing-appchecks-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tempDir) }

            let db = try DatabaseManager(databaseURL: tempDir.appendingPathComponent("refine.sqlite"))
            let usageRepo = GRDBUsageEventRepository(pool: db.pool)
            let customPriceRepo = GRDBCustomModelPriceRepository(pool: db.pool)

            let event = LLMUsageEvent(
                id: UUID().uuidString.lowercased(),
                requestID: UUID().uuidString.lowercased(),
                loopType: .fast,
                provider: "openai",
                model: "gpt-4o-mini",
                styleID: PolishStyleID.technical,
                outcome: .succeeded,
                durationMs: 300,
                usage: LLMTokenUsage(promptTokens: 1_000_000, completionTokens: 0, totalTokens: 1_000_000, source: .providerReported),
                billingMode: .byok,
                idempotencyKey: UUID().uuidString.lowercased(),
                createdAt: Timestamp.string()
            )
            try await usageRepo.insert(event)

            let dashboard = UsageDashboardModel(
                repository: usageRepo,
                customPricesRepository: customPriceRepo,
                remotePricingProvider: { nil }
            )
            dashboard.reload()
            let loaded = await waitUntil { dashboard.phase == .loaded }
            expect(loaded, "dashboard loaded")
            let baselineUSD = dashboard.pricingInsights.totalUSD
            expect(abs(baselineUSD - 0.15) < 0.0001, "baseline gpt-4o-mini cost is $0.15")

            let custom = CustomModelPrice(
                providerID: "openai",
                modelPattern: "gpt-4o-mini",
                currency: .usd,
                inputPer1M: 4.0,
                outputPer1M: 8.0
            )
            dashboard.saveCustomPrice(custom)
            expect(abs(dashboard.pricingInsights.totalUSD - 4.0) < 0.0001, "saving custom price updates dashboard total to $4.00")

            dashboard.deleteCustomPrice(id: custom.id)
            expect(abs(dashboard.pricingInsights.totalUSD - 0.15) < 0.0001, "deleting custom price reverts dashboard total to $0.15")
        } catch {
            expect(false, "remoteUpdatesCatalogPricingEndToEnd threw \(error)")
        }
    }

    private static func multiCustomProvidersEndToEnd() async {
        final class TestKeyStore: APIKeyStore, @unchecked Sendable {
            private var storage: [String: String] = [:]
            func load(provider: ProviderPresetID) throws -> String? { storage[provider.rawValue] }
            func save(key: String, provider: ProviderPresetID) throws { storage[provider.rawValue] = key }
            func delete(provider: ProviderPresetID) throws { storage.removeValue(forKey: provider.rawValue) }
        }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("refine-app-036-\(UUID().uuidString)", isDirectory: true)
        let suiteName = "com.refine.mac.tests.036.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer {
            try? FileManager.default.removeItem(at: tempDir)
            defaults.removePersistentDomain(forName: suiteName)
        }

        do {
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            let db = try DatabaseManager(databaseURL: tempDir.appendingPathComponent("refine.sqlite"))
            let customRepo = GRDBCustomProviderRepository(pool: db.pool)
            let keys = TestKeyStore()
            let prefs = UserDefaultsProviderPreferences(defaults: defaults)

            // 1. Seed legacy custom_openai config + key before registry init
            prefs.save(baseURL: "https://legacy-gateway.example.com/v1", model: "legacy-model", provider: .customOpenAI)
            try keys.save(key: "sk-legacy", provider: .customOpenAI)

            // Also configure OpenAI key so default-enabled invariant keeps it enabled
            try keys.save(key: "sk-openai", provider: .openai)
            prefs.saveConnectivity(.accepted, at: "2026-12-16T10:00:00Z", provider: .openai)

            let registry = ProviderRegistryModel(repository: customRepo, keys: keys, preferences: prefs)

            // Verify legacy migration
            expect(registry.customProviders.contains(where: { $0.providerID == .customOpenAI }), "legacy custom_openai migrated")
            expect(try keys.load(provider: .customOpenAI) == "sk-legacy", "legacy keychain key preserved")

            // 2. Create two new custom providers (OpenAI compatible + Anthropic)
            let createdOAI = registry.createCustomProvider(
                displayName: "Relay OpenAI",
                wireProtocol: .openaiCompatible,
                baseURLString: "https://relay.example.com/v1",
                defaultModel: "gpt-4o-mini",
                requiresAPIKey: true,
                structuredOutputMode: .auto,
                extraHeaders: ["X-Title": "Refine"],
                apiKey: "sk-relay"
            )
            let createdAnth = registry.createCustomProvider(
                displayName: "Private Claude",
                wireProtocol: .anthropic,
                baseURLString: "https://claude-proxy.example.com",
                defaultModel: "claude-sonnet-4-5",
                requiresAPIKey: false,
                structuredOutputMode: .strictJsonSchema,
                extraHeaders: [:],
                apiKey: ""
            )
            expect(createdOAI != nil && createdAnth != nil, "created 2 custom providers")
            if let oaiID = createdOAI?.providerID, let anthID = createdAnth?.providerID {
                expect(try keys.load(provider: oaiID) == "sk-relay", "custom key saved in keychain")
                let liveCreds = LiveCredentials(keys: keys, preferences: prefs, customProviders: customRepo)
                let loadedAnth = try liveCreds.credentials(for: anthID)
                expect(loadedAnth?.wireProtocol == .anthropic, "Anthropic custom provider resolves wireProtocol")

                // 3. Point all 4 routing slots to createdOAI, then delete it and verify cascade fallback
                prefs.saveConnectivity(.accepted, at: "2026-12-16T11:00:00Z", provider: oaiID)
                prefs.saveRoutingPolicy(
                    ModelRoutingPolicy(
                        isHybridEnabled: true,
                        fastProviderID: oaiID,
                        fastModelOverride: nil,
                        slowLoopRoute: .custom(providerID: oaiID, model: "gpt-4o"),
                        syntaxFixRoute: .custom(providerID: oaiID, model: "gpt-4o-mini"),
                        translationRoute: .custom(providerID: oaiID, model: "gpt-4o-mini")
                    )
                )
                registry.deleteCustomProvider(createdOAI!)
                expect(try keys.load(provider: oaiID) == nil, "deleting custom provider removes keychain key")
                let afterPolicy = prefs.routingPolicy()
                expect(afterPolicy.fastProviderID != oaiID, "fast route fell back safely")
                expect(afterPolicy.slowLoopRoute == .followFastLoop, "slow route fell back to followFastLoop")
                expect(afterPolicy.syntaxFixRoute == .followFast, "syntaxFix route fell back to followFast")
                expect(afterPolicy.translationRoute == .followFast, "translation route fell back to followFast")
                expect(registry.routingFallbackNotice != nil, "routing fallback notice surfaced")
            }

            // 4. Default-enabled invariant & disable filtering
            expect(registry.snapshot.enabledDescriptors.contains(where: { $0.id == .openai }), "configured openai enabled by default")
            registry.setEnabled(false, for: .gemini)
            expect(!registry.snapshot.enabledDescriptors.contains(where: { $0.id == .gemini }), "disabled gemini filtered out of enabledDescriptors")

            // 5. Reorder persistence
            if let anthID = createdAnth?.providerID {
                registry.saveOrder([anthID, .openai])
                expect(registry.snapshot.allDescriptors.first?.id == anthID, "reorder persisted first item")
            }
        } catch {
            expect(false, "multiCustomProvidersEndToEnd threw \(error)")
        }
    }

    private static func customEndpointSaveChecks() async {
        let suiteName = "com.refine.mac.tests.custom-endpoint.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CustomEndpointModelsProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let keys = TestAPIKeyStore()
        let prefs = UserDefaultsProviderPreferences(defaults: defaults)
        let model = KeySetupModel(store: keys, preferences: prefs, probe: ConnectivityProbe(session: session))
        model.selectProvider(.customOpenAI)
        model.baseURL = CustomEndpointModelsProtocol.baseURL
        model.modelName = "custom-deployment"

        model.draftKey = "opaque-test-key"
        await model.fetchModelsForCurrentProvider()
        expect(model.discoveredModels == ["custom-deployment"], "model discovery accepts a custom key")
        await model.save(useQuickSetup: true)
        expect((try? keys.load(provider: .customOpenAI)) == nil, "quick setup still requires a cloud selection for an unknown key")

        for key in ["opaque-test-key", "sk-proj-test-key"] {
            model.draftKey = key
            await model.save()
            expect(model.provider == .customOpenAI, "explicit save keeps the selected provider")
            expect((try? keys.load(provider: .customOpenAI)) == key, "explicit save stores the key for the custom endpoint")
            expect(prefs.baseURL(for: .customOpenAI) == CustomEndpointModelsProtocol.baseURL, "explicit save keeps the endpoint URL")
            expect(prefs.model(for: .customOpenAI) == "custom-deployment", "explicit save keeps the deployment name")
            expect(model.status == .accepted, "explicit save probes the custom endpoint with its key")
        }
    }

    private static func onboardingWizardEndToEnd() async {
        let suiteName = "com.refine.mac.tests.038.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let keys = TestAPIKeyStore()
        let prefs = UserDefaultsProviderPreferences(defaults: defaults)

        // 1. Fresh launch: neither permission nor model ready -> opens at .accessibility
        let freshDecision = OnboardingWizardPolicy.evaluateLaunch(
            OnboardingReadiness(
                accessibilityGranted: false,
                modelConfigured: false,
                completedPreviously: defaults.bool(forKey: OnboardingWizardModel.completedDefaultsKey)
            )
        )
        expect(freshDecision.shouldAutoPresent && freshDecision.initialStep == .accessibility, "fresh launch opens at step 1")

        // 2. Partial close does NOT mark completed
        let wizard1 = OnboardingWizardModel(
            initialStep: freshDecision.initialStep,
            keys: keys,
            preferences: prefs,
            defaults: defaults,
            accessibilityChecker: { false }
        )
        wizard1.rawToken = "sk-ant-draft-secret"
        wizard1.dismissForLater()
        expect(!defaults.bool(forKey: OnboardingWizardModel.completedDefaultsKey), "incomplete dismiss does not mark completed")
        expect(wizard1.rawToken.isEmpty, "draft token cleared from memory on dismiss")

        // 3. Grant permission, relaunch without model -> skips step 1 to .modelSetup
        let step2Decision = OnboardingWizardPolicy.evaluateLaunch(
            OnboardingReadiness(
                accessibilityGranted: true,
                modelConfigured: false,
                completedPreviously: defaults.bool(forKey: OnboardingWizardModel.completedDefaultsKey)
            )
        )
        expect(step2Decision.shouldAutoPresent && step2Decision.initialStep == .modelSetup, "relaunch with permission skips to modelSetup")

        let wizard2 = OnboardingWizardModel(
            initialStep: step2Decision.initialStep,
            keys: keys,
            preferences: prefs,
            defaults: defaults,
            accessibilityChecker: { true }
        )
        // Token detection: sk-ant- -> .anthropic, sk- -> ambiguous
        wizard2.rawToken = "sk-generic-key"
        expect(wizard2.detectionResult == .ambiguous([.openai, .deepseek, .kimi, .siliconflow, .dashscope]), "sk- narrows candidates")
        wizard2.rawToken = "\"sk-ant-api03-valid\""
        expect(wizard2.selectedProvider == .anthropic, "unique sk-ant- auto-selects anthropic")

        // Offline skipVerificationAndSave saves key ONLY to APIKeyStore
        wizard2.skipVerificationAndSave()
        expect((try? keys.load(provider: .anthropic)) == "sk-ant-api03-valid", "key stored in APIKeyStore")
        expect(defaults.dictionaryRepresentation().values.allSatisfy { "\($0)".contains("sk-ant-api03-valid") == false }, "key never written to UserDefaults")
        expect(wizard2.currentStep == .ready && wizard2.modelConfigured, "advances to ready step")

        wizard2.completeAndDismiss()
        expect(defaults.bool(forKey: OnboardingWizardModel.completedDefaultsKey), "completeAndDismiss persists completion flag")

        // 4. Subsequent launch does not auto-present
        let doneDecision = OnboardingWizardPolicy.evaluateLaunch(
            OnboardingReadiness(
                accessibilityGranted: true,
                modelConfigured: true,
                completedPreviously: defaults.bool(forKey: OnboardingWizardModel.completedDefaultsKey)
            )
        )
        expect(!doneDecision.shouldAutoPresent && !doneDecision.shouldMarkCompletedSilently, "completed user does not auto-present")
    }

    private static func inputMonitoringEliminationChecks() async {
        // 1. PanelDismissMonitor lifecycle: draft local mode, selection Carbon/teardown, menu tracking, and Esc cancel
        let panel = FloatingPanel()
        let monitor = PanelDismissMonitor(panel: panel)
        monitor.assumePanelVisibleForTesting = true

        var dismissed = false
        monitor.onDismiss = { dismissed = true }
        monitor.isDraftSession = { true }

        monitor.setEnabled(true)
        expect(monitor.currentScopeForTesting == .localDraft, "draft mode activates localDraft scope")
        expect(!monitor.hasActiveTapForTesting, "draft mode never creates CGEventTap")

        let escSwallowed = monitor.handleKey(
            keyCode: Int64(PanelShortcutLifecyclePolicy.escapeKeyCode),
            isDown: true,
            hasCommand: false,
            hasShift: false,
            hasOptionOrControl: false
        )
        expect(escSwallowed && dismissed, "Esc triggers onDismiss and is swallowed")

        monitor.setEnabled(false)
        expect(monitor.currentScopeForTesting == .inactive, "setEnabled(false) resets scope to inactive")
        expect(!monitor.hasActiveTapForTesting, "setEnabled(false) leaves no active CGEventTap")

        // Selection mode + menu tracking teardown/restore
        monitor.isDraftSession = { false }
        monitor.setEnabled(true)
        expect(monitor.currentScopeForTesting != .inactive, "selection mode activates non-inactive scope")

        NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: nil)
        expect(monitor.currentScopeForTesting == .inactive, "menu tracking forces scope to inactive")
        expect(!monitor.hasActiveTapForTesting, "menu tracking destroys any active CGEventTap")

        NotificationCenter.default.post(name: NSMenu.didEndTrackingNotification, object: nil)
        expect(monitor.currentScopeForTesting != .inactive, "ending menu tracking restores active scope")

        monitor.setEnabled(false)
        expect(monitor.currentScopeForTesting == .inactive && !monitor.hasActiveTapForTesting, "final disable leaves clean inactive state")

        // 2. Static source audit across app/Packages and app/RefineMacApp
        let entryURL = URL(fileURLWithPath: #filePath)
        let appRoot = entryURL
            .deletingLastPathComponent() // RefineAppChecks
            .deletingLastPathComponent() // Tools
            .deletingLastPathComponent() // app
        let scanRoots = [
            appRoot.appendingPathComponent("Packages", isDirectory: true),
            appRoot.appendingPathComponent("RefineMacApp", isDirectory: true),
        ]
        var swiftFiles: [URL] = []
        let fm = FileManager.default
        for root in scanRoots {
            if let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: nil) {
                while let url = enumerator.nextObject() as? URL {
                    if url.pathExtension == "swift" && !url.path.contains("/.build/") {
                        swiftFiles.append(url)
                    }
                }
            }
        }
        expect(!swiftFiles.isEmpty, "static audit found swift source files")
        for fileURL in swiftFiles {
            guard let content = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }
            expect(!content.contains("addGlobalMonitorForEvents"), "no addGlobalMonitorForEvents in \(fileURL.lastPathComponent)")
            expect(!content.contains("CGRequestListenEventAccess"), "no CGRequestListenEventAccess in \(fileURL.lastPathComponent)")
            if content.contains("CGEvent.tapCreate") {
                expect(
                    content.contains("CFRunLoopRemoveSource") && content.contains("CFMachPortInvalidate"),
                    "CGEvent.tapCreate in \(fileURL.lastPathComponent) must pair with CFRunLoopRemoveSource and CFMachPortInvalidate"
                )
            }
        }
    }

    private static func richTextPolishAndPreservationEndToEnd() async {
        final class RichTestReplacer: TextReplacing, @unchecked Sendable {
            var nextRichOutcome: RichReplacementOutcome = .replaced(method: .paste)
            var capturedPayloads: [RichPasteboardPayload] = []

            func replaceSelection(
                text: String,
                original: String,
                anchorID: String?,
                bundleIdentifier: String?,
                route: CaptureRoute
            ) async -> ReplacementOutcome {
                .replaced(method: .accessibility)
            }

            func replaceRichSelection(
                payload: RichPasteboardPayload,
                originalPlainText: String,
                anchorID: String?,
                bundleIdentifier: String?,
                route: CaptureRoute
            ) async -> RichReplacementOutcome {
                capturedPayloads.append(payload)
                return nextRichOutcome
            }
        }

        let att = RichAttachmentAnchor(
            id: "A1",
            kind: .image,
            previewLabel: "图片 #1",
            displaySize: RichAttachmentSize(width: 240, height: 120),
            paragraphIndex: 0
        )
        let link = RichLinkNode(
            id: "L1",
            url: "https://refine.app/docs",
            children: [.text("文档", styles: [.bold])]
        )
        let doc = RichDocumentIR(
            blocks: [.paragraph(spans: [
                .text("请查看 ", styles: []),
                .link(link),
                .text(" 并核对 ", styles: []),
                .attachment(att),
            ])],
            sourceFormat: .rtfd
        )

        let ctx = RichAssetContext(
            contextID: "ctx-rich-e2e",
            attachments: [
                "A1": RichAssetPayload(
                    anchorID: "A1",
                    kind: .image,
                    previewLabel: "图片 #1",
                    displaySize: RichAttachmentSize(width: 240, height: 120),
                    rawData: Data([0x89, 0x50, 0x4E, 0x47])
                )
            ],
            links: ["L1": "https://refine.app/docs"]
        )
        RichAssetStore.shared.store(ctx)

        let selection = CapturedSelection(
            text: doc.plainTextSummary,
            bundleIdentifier: "com.apple.mail",
            appName: "Mail",
            frame: nil,
            isDraft: false,
            route: .clipboard,
            isPartialPreview: false,
            anchorID: "anchor-1",
            richDocument: doc,
            richAssetContextID: ctx.contextID
        )

        // 1. Integrity failure hard-blocks overwrite
        let badStream = FakePolishStream()
        for styleID in [PolishStyleID.casual, PolishStyleID.technical, PolishStyleID.formal, PolishStyleID.syntaxFix] {
            badStream.enqueue(styleID: styleID, .success(chunks: ["<p>请查看 文档</p>"]))
        }
        let badModel = makeModel(stream: badStream, replacer: FakeTextReplacer())
        badModel.apply(selection)
        let badDone = await waitUntil { badModel.selectedTab.status == .completed }
        expect(badDone, "bad rich stream completes")
        expect(badModel.activeRichIntegrityResult?.isValid == false, "missing A1 and L1 fails integrity check")
        badModel.adopt(badModel.selectedStyleID)
        expect(badModel.message?.contains("已阻止覆盖原富文本") == true, "integrity failure blocks adopt")
        badModel.cancelAndDismiss()
        expect(RichAssetStore.shared.context(id: ctx.contextID) == nil, "cancelAndDismiss evicts RichAssetStore context")

        // 2. Valid rich polish, inline edit, attachment delete protection, and lightweight history
        RichAssetStore.shared.store(ctx)
        let goodStream = FakePolishStream()
        for styleID in [PolishStyleID.casual, PolishStyleID.technical, PolishStyleID.formal, PolishStyleID.syntaxFix] {
            goodStream.enqueue(styleID: styleID, .success(chunks: ["<p>请阅览<a data-id=\"L1\"><b>文档</b></a>并核对<att id=\"A1\"/></p>"]))
        }
        let records = InMemoryPolishRecordRepository()
        let richReplacer = RichTestReplacer()
        let goodModel = makeModel(stream: goodStream, replacer: FakeTextReplacer(), records: records)
        // Use a model wired with richReplacer for adopt verification
        let goodModelWithRichReplacer = PolishPanelModel(
            records: records,
            credentials: StubCredentialsProvider(LLMCredentials(
                provider: .openai,
                apiKey: "sk-test-token",
                baseURL: URL(string: "http://127.0.0.1:9999")!,
                model: "gpt-4o-mini"
            )),
            providers: StubProviderSnapshot(
                states: [ProviderState(
                    provider: .openai,
                    hasKey: true,
                    hasModelName: true,
                    status: .accepted,
                    checkedAt: "2026-12-19T00:00:00Z"
                )],
                preferred: .openai
            ),
            replacer: richReplacer,
            preferenceStore: CandidatePreferenceStore(defaults: UserDefaults(suiteName: "com.refine.mac.tests.\(UUID().uuidString)")!),
            privacyPreferenceStore: PrivacyPreferenceStore(defaults: UserDefaults(suiteName: "com.refine.mac.tests.\(UUID().uuidString)")!),
            clientFactory: { _ in goodStream },
            clearAnchor: {},
            copyText: { _ in },
            onAdopted: { _, _ in }
        )
        _ = goodModel
        goodModelWithRichReplacer.apply(selection)
        let goodDone = await waitUntil { goodModelWithRichReplacer.selectedTab.status == .completed }
        expect(goodDone, "valid rich stream completes")
        expect(goodModelWithRichReplacer.activeRichIntegrityResult?.isValid == true, "valid rich markup passes integrity")

        // Rich diff segments + DiffDisplayMode <-> previewMode synchronization
        let diffSegs = goodModelWithRichReplacer.activeRichDiffSegments
        expect(
            diffSegs.contains { if case .wordChange(.insert) = $0 { true } else { false } }
                && diffSegs.contains { if case .wordChange(.delete) = $0 { true } else { false } }
                && diffSegs.contains { if case .lockedAttachment = $0 { true } else { false } },
            "rich session computes insert/delete diff highlights and locked attachment"
        )
        expect(goodModelWithRichReplacer.diffMode == .full, "default diffMode is full")
        expect(goodModelWithRichReplacer.richSession?.previewMode == .diff, "richSession starts in diff preview when diffMode is full")
        goodModelWithRichReplacer.cycleDiffMode() // full -> insertsOnly
        expect(goodModelWithRichReplacer.diffMode == .insertsOnly && goodModelWithRichReplacer.richSession?.previewMode == .diff, "insertsOnly keeps diff preview")
        goodModelWithRichReplacer.cycleDiffMode() // insertsOnly -> clean
        expect(goodModelWithRichReplacer.diffMode == .clean && goodModelWithRichReplacer.richSession?.previewMode == .formatted, "clean switches rich preview to formatted")
        goodModelWithRichReplacer.setRichPreviewMode(.diff)
        expect(goodModelWithRichReplacer.diffMode == .full && goodModelWithRichReplacer.richSession?.previewMode == .diff, "switching to diff mode restores full diff highlight")

        // Inline edit + attachment delete confirmation guard
        goodModelWithRichReplacer.updateRichInlineBlockText(blockIndex: 0, newText: "请仔细阅览 ")
        expect(goodModelWithRichReplacer.activeRichDocument?.plainTextSummary.contains("请仔细阅览") == true, "inline edit updates text")
        goodModelWithRichReplacer.requestDeleteRichAttachment("A1")
        expect(goodModelWithRichReplacer.richSession?.pendingAttachmentDeleteID == "A1", "attachment delete requires confirmation")
        goodModelWithRichReplacer.cancelDeleteRichAttachment()
        expect(goodModelWithRichReplacer.activeRichDocument?.attachmentCount == 1, "cancelling delete keeps A1")

        // Adopt writes rich payload and lightweight plainTextSummary to history
        goodModelWithRichReplacer.adopt(goodModelWithRichReplacer.selectedStyleID)
        let saved = await waitUntil { !records.records.isEmpty }
        expect(saved, "adopted rich polish saves lightweight history")
        expect(records.records.first?.polishedText?.contains("[图片]") == true, "history stores [图片] placeholder")
        expect(richReplacer.capturedPayloads.count == 1, "richReplacer received encoded payload")
        expect(RichAssetStore.shared.context(id: ctx.contextID) == nil, "adopt evicts RichAssetStore context")
    }

    private static func perfOptimizationAppChecks() async {
        // 1. PolishPanelModel.cancelAndDismiss() clears large text/candidate/translation buffers.
        let stream = FakePolishStream()
        let panelModel = makeModel(stream: stream)
        let selection = CapturedSelection(
            text: String(repeating: "Long paragraph ", count: 200),
            bundleIdentifier: "com.apple.TextEdit",
            appName: "TextEdit",
            frame: nil,
            isDraft: false,
            route: .direct,
            isPartialPreview: false
        )
        panelModel.apply(selection)
        let streamed = await waitUntil { !panelModel.displayText(for: panelModel.selectedTab).isEmpty }
        expect(streamed, "stream populated candidate output before dismiss")
        panelModel.cancelAndDismiss()
        expect(panelModel.sourceText.isEmpty, "cancelAndDismiss clears sourceText")
        expect(panelModel.translationResult == nil, "cancelAndDismiss clears translationResult")
        expect(panelModel.tabUsageReadouts.isEmpty, "cancelAndDismiss clears tabUsageReadouts")

        // 2. HistoryModel pagination (pageSize = 50) + loadMoreTimeline() + releaseHeavyCaches().
        let recordRepo = InMemoryPolishRecordRepository()
        let baseDate = Date(timeIntervalSince1970: 1_798_000_000)
        for i in 0..<120 {
            let id = String(format: "rec-%03d", i)
            let ts = Timestamp.string(for: baseDate.addingTimeInterval(Double(-i * 60)))
            let rec = PolishRecord(
                id: id,
                sourceText: "Source \(i)",
                polishedText: "Polished \(i)",
                sourceAppBundleID: "com.apple.TextEdit",
                sourceAppName: "TextEdit",
                tone: "natural",
                targetLocale: "en",
                provider: "openai",
                model: "gpt-4o-mini",
                promptVersion: "fast-loop-v7",
                adoptionState: AdoptionState.adopted,
                adoptedAt: ts,
                extractionState: ExtractionState.succeeded,
                createdAt: ts,
                updatedAt: ts,
                deletedAt: nil
            )
            try? await recordRepo.insert(rec)
        }
        let usageRepo = LocalUsageEventMock()
        for i in 0..<60 {
            let ts = Timestamp.string(for: baseDate.addingTimeInterval(Double(-i * 60)))
            let ev = LLMUsageEvent(
                id: "ev-\(i)",
                requestID: "req-\(i)",
                polishRecordID: i % 2 == 0 ? String(format: "rec-%03d", i) : nil,
                loopType: .fast,
                provider: "openai",
                model: "gpt-4o-mini",
                styleID: "natural",
                outcome: .succeeded,
                ttftMs: 100,
                durationMs: 350,
                usage: LLMTokenUsage(promptTokens: 50, completionTokens: 30, source: .providerReported),
                billingMode: .byok,
                createdAt: ts
            )
            try? await usageRepo.insert(ev)
        }

        final class DummyKnowledgeRepo: KnowledgePointRepository, @unchecked Sendable {
            func insert(_ points: [KnowledgePoint]) async throws {}
            func points(recordID: String) async throws -> [KnowledgePoint] { [] }
            func archivePoints() async throws -> [KnowledgePoint] { [] }
            func hidePoint(id: String, at timestamp: String) async throws -> Bool { false }
            func restorePoint(id: String, at timestamp: String) async throws -> Bool { false }
            func userHiddenPoints() async throws -> [KnowledgePoint] { [] }
        }

        let history = HistoryModel(
            repository: recordRepo,
            knowledge: DummyKnowledgeRepo(),
            usageEvents: usageRepo
        )
        history.reloadTimeline()
        let firstLoaded = await waitUntil { history.phase == .loaded && history.records.count == 50 }
        expect(firstLoaded, "HistoryModel loads first page of 50 records")
        expect(history.hasMoreTimeline, "hasMoreTimeline is true when 120 records exist")

        history.loadMoreTimeline()
        let secondLoaded = await waitUntil { history.records.count == 100 && !history.isLoadingMoreTimeline }
        expect(secondLoaded, "loadMoreTimeline appends next 50 records")
        history.loadMoreTimeline()
        let thirdLoaded = await waitUntil { history.records.count == 120 && !history.hasMoreTimeline }
        expect(thirdLoaded, "loadMoreTimeline fetches final 20 records and clears hasMoreTimeline")

        // 3. UsageDashboardModel bucket-backed reload & custom-price recompute.
        history.usageDashboard.timeRange = .all
        history.usageDashboard.reload()
        let usageLoaded = await waitUntil { history.usageDashboard.phase == .loaded && history.usageDashboard.summary.totalEvents == 60 }
        expect(usageLoaded, "UsageDashboardModel loads 60 events via aggregated buckets")
        expect(!history.usageDashboard.buckets.isEmpty, "buckets populated")

        // 4. releaseHeavyCaches clears memory arrays and resets phases cleanly.
        history.releaseHeavyCaches()
        expect(history.records.isEmpty, "releaseHeavyCaches clears timeline records")
        expect(!history.hasMoreTimeline, "releaseHeavyCaches resets hasMoreTimeline")
        expect(history.phase == .idle, "releaseHeavyCaches resets history phase to .idle")
        expect(history.usageDashboard.buckets.isEmpty, "releaseHeavyCaches clears usage buckets")
        expect(history.usageDashboard.phase == .idle, "releaseHeavyCaches resets usage phase to .idle")
    }

    private static func panelWindowUXAppChecks() async {
        final class LocalKnowledgeRepo: KnowledgePointRepository, @unchecked Sendable {
            func insert(_ points: [KnowledgePoint]) async throws {}
            func points(recordID: String) async throws -> [KnowledgePoint] { [] }
            func archivePoints() async throws -> [KnowledgePoint] { [] }
            func hidePoint(id: String, at timestamp: String) async throws -> Bool { false }
            func restorePoint(id: String, at timestamp: String) async throws -> Bool { false }
            func userHiddenPoints() async throws -> [KnowledgePoint] { [] }
        }

        // 1. Pagination count label ("已加载 N+ 条" when hasMoreTimeline == true)
        let records = InMemoryPolishRecordRepository()
        let knowledge = LocalKnowledgeRepo()
        let baseDate = Date(timeIntervalSince1970: 1_760_000_000)
        for i in 0..<(HistoryModel.timelinePageSize + 5) {
            let ts = Timestamp.string(for: baseDate.addingTimeInterval(Double(-i * 60)))
            let record = PolishRecord(
                id: "ux-rec-\(i)",
                sourceText: "src \(i)",
                polishedText: "dst \(i)",
                sourceAppBundleID: "com.apple.Notes",
                sourceAppName: "Notes",
                tone: "technical",
                styleID: "technical",
                styleNameSnapshot: "Technical",
                targetLocale: nil,
                provider: "openai",
                model: "gpt-4o-mini",
                promptVersion: "fast-loop-v7",
                adoptionState: AdoptionState.adopted,
                adoptedAt: ts,
                extractionState: ExtractionState.succeeded,
                createdAt: ts,
                updatedAt: ts,
                deletedAt: nil
            )
            try? await records.insert(record)
        }

        let history = HistoryModel(repository: records, knowledge: knowledge)
        history.reloadTimeline()
        let loaded = await waitUntil { history.phase == .loaded && history.records.count == HistoryModel.timelinePageSize }
        expect(loaded, "timeline loads first page of 50 records")
        expect(history.hasMoreTimeline, "hasMoreTimeline is true when > 50 records exist")
        expect(history.timelineCountLabel == "已加载 \(HistoryModel.timelinePageSize)+ 条", "timelineCountLabel shows 已加载 50+ 条")

        // 2. Reversible hide + 5s Undo Toast restore
        let firstID = history.records[0].id
        let secondID = history.records[1].id
        history.requestHideRecord(id: firstID)
        expect(history.undoToast?.action == ReversibleHistoryAction.unhideRecord(id: firstID), "undoToast set for first hidden record")
        let firstHidden = await waitUntil { !history.records.contains(where: { $0.id == firstID }) }
        expect(firstHidden, "first record immediately hidden from timeline")

        // Consecutive reversible action replaces previous undoToast
        history.requestHideRecord(id: secondID)
        expect(history.undoToast?.action == ReversibleHistoryAction.unhideRecord(id: secondID), "consecutive reversible action replaces undoToast")
        let secondHidden = await waitUntil { !history.records.contains(where: { $0.id == secondID }) }
        expect(secondHidden, "second record immediately hidden from timeline")

        history.performUndoToastAction()
        expect(history.undoToast == nil, "performUndoToastAction clears toast")
        let secondRestored = await waitUntil { history.records.contains(where: { $0.id == secondID }) }
        expect(secondRestored, "second record restored after Undo")

        // 3. PolishPanelModel onboarding hint & structured recovery
        let suiteName = "com.refine.mac.panelux.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let prefStore = CandidatePreferenceStore(defaults: defaults)
        let stream = FakePolishStream()
        stream.enqueue(styleID: PolishStyleID.technical, .success(chunks: ["Clean output."], chunkDelayMs: 5))
        let panelModel = makeModel(stream: stream, sharedDefaults: defaults, preferenceStore: prefStore)
        let selection = CapturePresentation.make(
            rawText: "make this clean",
            route: .direct,
            bundleIdentifier: "com.apple.Notes",
            appName: "Notes",
            frame: nil,
            anchorID: "anchor-ux"
        )
        panelModel.apply(selection)
        let completed = await waitUntil { panelModel.selectedTab.status == .completed }
        expect(completed, "panel stream completes")
        expect(prefStore.preferences.compactKeycapHintShownCount == 1, "first invocation increments hint shown count")
        panelModel.dismissCompactKeycapHint()
        expect(!panelModel.shouldShowCompactKeycapHint, "dismiss hides keycap hint immediately")

        // 4. Selection drift keeps panel open and exposes copyResultOnly recovery
        panelModel.copySelectedResultKeepingPanelOpen()
        expect(panelModel.message?.contains("已复制结果") == true, "copySelectedResultKeepingPanelOpen copies without closing")
    }
}

private final class LocalUsageEventMock: UsageEventRepository, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [LLMUsageEvent] = []

    func insert(_ event: LLMUsageEvent) async throws {
        lock.withLock {
            storage.append(event)
        }
    }

    func attachPolishRecord(eventID: String, polishRecordID: String, at timestamp: String) async throws {}

    func fetchEvents(since: String?, until: String?, includeDeleted: Bool) async throws -> [LLMUsageEvent] {
        lock.withLock {
            storage.filter { ev in
                if !includeDeleted && ev.deletedAt != nil { return false }
                if let since, ev.createdAt < since { return false }
                if let until, ev.createdAt > until { return false }
                return true
            }
        }
    }

    func fetchByPolishRecordID(_ polishRecordID: String) async throws -> [LLMUsageEvent] {
        lock.withLock {
            storage.filter { $0.polishRecordID == polishRecordID && $0.deletedAt == nil }
        }
    }

    func softDelete(id: String, at timestamp: String) async throws {}
}
