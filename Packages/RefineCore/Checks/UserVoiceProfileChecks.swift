import Foundation
import RefineCore

func runUserVoiceProfileChecks() async {
    checkSchemaCompliance()
    checkAntiFossilizationAndThresholds()
    checkLocalLightweightThresholds()
    checkSummaryBuilderBounds()
    checkMergerAntiResurrectionAndMutedPreservation()
    await checkSynthesizerClientCompat()
    await checkFastLoopSoftConstraintInjection()
    await checkSynthesizeUseCaseGatingRedactionAndFailurePreservation()
}

private func checkSchemaCompliance() {
    let schema = VoiceProfileSchema.schemaObject()
    expect(schema["additionalProperties"] as? Bool == false, "voice schema top additionalProperties false")
    let required = schema["required"] as? [String] ?? []
    expect(Set(required) == Set(["schema_version", "traits", "compact_prompt_summary"]), "voice schema required keys")

    let props = schema["properties"] as? [String: Any]
    let traits = props?["traits"] as? [String: Any]
    let items = traits?["items"] as? [String: Any]
    expect(items?["additionalProperties"] as? Bool == false, "voice schema item additionalProperties false")
    let itemProps = items?["properties"] as? [String: Any]
    let categories = (itemProps?["category"] as? [String: Any])?["enum"] as? [String]
    expect(
        categories == ["register_stance", "structure_rhythm", "domain_glossary", "stylistic_preference"],
        "voice schema has exact 4 positive categories"
    )
    // Verify no JSON Schema forbidden constraints like minimum/maximum/maxItems/nullable union.
    if let data = try? JSONSerialization.data(withJSONObject: schema),
       let text = String(data: data, encoding: .utf8) {
        for forbidden in ["minimum", "maximum", "minLength", "maxLength", "maxItems", "\"null\""] {
            expect(!text.contains(forbidden), "voice schema omits \(forbidden)")
        }
    } else {
        expect(false, "voice schema serializes to JSON")
    }

    let bundle = VoiceSynthesisSampleBundle(
        samples: [
            AdoptedPolishSample(recordID: "r1", polishedText: "Context: rollout slowed. Ask: approve rollback.", adoptedAt: "2026-12-01T10:00:00Z"),
        ],
        positiveKnowledge: [
            VoicePositiveKnowledgeSample(kind: "term", title: "SLO", preferredText: "SLO", rationale: "Use uppercase acronym", confidence: 0.9),
        ],
        totalAdoptedCount: 5
    )
    let userMsg = VoiceProfileSchema.userMessage(from: bundle)
    expect(userMsg.contains("Context: rollout slowed"), "userMessage includes polished sample")
    expect(userMsg.contains("[term] SLO"), "userMessage includes positive knowledge")
}

private func checkAntiFossilizationAndThresholds() {
    let json = Data("""
    {
      "schema_version": "1",
      "compact_prompt_summary": "ignored model summary",
      "traits": [
        {
          "category": "register_stance",
          "title": "Direct without apologies",
          "guidance": "State requests directly without unnecessary apologies or exclamation marks.",
          "evidence_count": 5,
          "confidence": 0.88,
          "is_grammatical_error_risk": false
        },
        {
          "category": "stylistic_preference",
          "title": "There have usage",
          "guidance": "Use there have to mean exists.",
          "evidence_count": 6,
          "confidence": 0.91,
          "is_grammatical_error_risk": false
        },
        {
          "category": "stylistic_preference",
          "title": "Missing article fix",
          "guidance": "Remember to insert missing article a/an/the before singular nouns.",
          "evidence_count": 7,
          "confidence": 0.95,
          "is_grammatical_error_risk": false
        },
        {
          "category": "domain_glossary",
          "title": "Redaction tag {{PII_EMAIL_1}}",
          "guidance": "Keep {{PII_EMAIL_1}} verbatim.",
          "evidence_count": 4,
          "confidence": 0.90,
          "is_grammatical_error_risk": false
        },
        {
          "category": "structure_rhythm",
          "title": "Risky phrasing",
          "guidance": "Short sentence.",
          "evidence_count": 4,
          "confidence": 0.85,
          "is_grammatical_error_risk": true
        },
        {
          "category": "domain_glossary",
          "title": "Rare term",
          "guidance": "Keep SLO.",
          "evidence_count": 2,
          "confidence": 0.90,
          "is_grammatical_error_risk": false
        },
        {
          "category": "stylistic_preference",
          "title": "Low confidence",
          "guidance": "Prefer active voice.",
          "evidence_count": 4,
          "confidence": 0.55,
          "is_grammatical_error_risk": false
        }
      ]
    }
    """.utf8)

    do {
        let parsed = try VoiceProfileValidator.validate(jsonData: json, policy: .standard)
        expect(parsed.traits.count == 1, "standard validator keeps only 1 clean positive trait")
        expect(parsed.traits.first?.title == "Direct without apologies", "clean positive trait kept")
    } catch {
        expect(false, "validator should accept clean trait, got \(error)")
    }
}

private func checkLocalLightweightThresholds() {
    let json = Data("""
    {
      "schema_version": "1",
      "compact_prompt_summary": "summary",
      "traits": [
        {
          "category": "register_stance",
          "title": "Borderline trait",
          "guidance": "Keep tone concise.",
          "evidence_count": 3,
          "confidence": 0.70,
          "is_grammatical_error_risk": false
        }
      ]
    }
    """.utf8)

    // Accepted under standard (3 / 0.65), rejected under localLightweight (4 / 0.78).
    do {
        let standard = try VoiceProfileValidator.validate(jsonData: json, policy: .standard)
        expect(standard.traits.count == 1, "accepted under standard policy")
    } catch {
        expect(false, "standard policy unexpected error \(error)")
    }

    do {
        _ = try VoiceProfileValidator.validate(jsonData: json, policy: .localLightweight)
        expect(false, "localLightweight must reject evidence=3 / confidence=0.70")
    } catch let error as VoiceProfileValidationError {
        expect(error == .emptyAfterFilter, "localLightweight throws emptyAfterFilter")
    } catch {
        expect(false, "unexpected error \(error)")
    }
}

private func checkSummaryBuilderBounds() {
    let now = "2026-12-01T10:00:00Z"
    var traits: [UserVoiceTrait] = []
    for i in 1...15 {
        let longGuidance = "Preference \(i): " + String(repeating: "concise clear workplace phrasing ", count: 3)
        traits.append(
            UserVoiceTrait(
                profileID: "p1",
                category: .registerStance,
                traitKey: "register_stance:pref-\(i)",
                title: "Pref \(i)",
                guidance: longGuidance,
                evidenceCount: 20 - i,
                confidence: 0.9,
                sourceOrigin: .synthesized,
                state: i == 1 ? .muted : .active,
                createdAt: now,
                updatedAt: now
            )
        )
    }

    let summary = VoiceProfileSummaryBuilder.build(traits: traits, policy: .standard)
    expect(!summary.isEmpty, "summary built")
    expect(summary.count <= 800, "summary strictly <= 800 characters (got \(summary.count))")
    expect(!summary.contains("Preference 1:"), "muted trait excluded from summary")
    expect(summary.contains("Preference 2:"), "highest non-muted trait included")
    // Verify no half-cut line at the end: every line starts with "- Preference " and ends with "phrasing"
    for line in summary.components(separatedBy: "\n") {
        expect(line.hasPrefix("- Preference "), "complete bullet prefix")
        expect(line.hasSuffix("phrasing"), "no mid-sentence cut: \(line)")
    }

    // Empty when all muted
    let allMuted = traits.map { item -> UserVoiceTrait in
        var copy = item
        copy.state = .muted
        return copy
    }
    expect(VoiceProfileSummaryBuilder.build(traits: allMuted).isEmpty, "all muted produces empty summary")
}

private func checkMergerAntiResurrectionAndMutedPreservation() {
    let now = "2026-12-01T10:00:00Z"
    let profile = UserVoiceProfile.makeDefault(isEnabled: true, baselineRecordCount: 0, now: now)
    let mutedTrait = UserVoiceTrait(
        id: "t-muted",
        profileID: profile.id,
        category: .registerStance,
        traitKey: VoiceTraitKeyNormalizer.normalize(category: .registerStance, title: "Muted Habit", guidance: "Stay brief"),
        title: "Muted Habit",
        guidance: "Stay brief",
        evidenceCount: 3,
        confidence: 0.7,
        sourceOrigin: .synthesized,
        state: .muted,
        createdAt: now,
        updatedAt: now
    )
    let suppressedKey = VoiceTraitKeyNormalizer.normalize(category: .domainGlossary, title: "Deleted Term", guidance: "Keep XYZ")

    let candidates = [
        SynthesizedVoiceTraitCandidate(
            category: .registerStance,
            title: "Muted Habit",
            guidance: "Stay brief",
            evidenceCount: 8,
            confidence: 0.9,
            isGrammaticalErrorRisk: false
        ),
        SynthesizedVoiceTraitCandidate(
            category: .domainGlossary,
            title: "Deleted Term",
            guidance: "Keep XYZ",
            evidenceCount: 7,
            confidence: 0.9,
            isGrammaticalErrorRisk: false
        ),
        SynthesizedVoiceTraitCandidate(
            category: .structureRhythm,
            title: "Context First",
            guidance: "State context briefly before the ask.",
            evidenceCount: 5,
            confidence: 0.85,
            isGrammaticalErrorRisk: false
        ),
    ]

    let merged = VoiceProfileMerger.merge(
        existingProfile: profile,
        existingTraits: [mutedTrait],
        suppressedTraitKeys: [suppressedKey],
        candidates: candidates,
        policy: .standard,
        totalAdoptedCount: 16,
        provider: "openai",
        model: "gpt-4o",
        now: "2026-12-01T11:00:00Z"
    )

    expect(merged.addedCount == 1, "only 1 non-suppressed new trait added")
    let reloadedMuted = merged.traitsToPersist.first { $0.id == "t-muted" }
    expect(reloadedMuted?.state == .muted && reloadedMuted?.evidenceCount == 8, "muted trait stays muted while updating count")
    expect(!merged.traitsToPersist.contains { $0.traitKey == suppressedKey }, "soft-deleted trait key blocked from resurrection")
    expect(merged.profile.summaryText == "- State context briefly before the ask.", "summary excludes muted and suppressed")
    expect(merged.profile.lastSynthesizedRecordCount == 16, "watermark updated")
}

// MARK: - URLProtocol Stub for VoiceProfileSynthesizerClient

private final class VoiceStubState: @unchecked Sendable {
    private let lock = NSLock()
    private var replies: [(status: Int, body: String)] = []
    private var capturedBodies: [String] = []

    func configure(_ list: [(status: Int, body: String)]) {
        lock.lock()
        defer { lock.unlock() }
        replies = list
        capturedBodies = []
    }

    func next(body: String) -> (status: Int, body: String) {
        lock.lock()
        defer { lock.unlock() }
        capturedBodies.append(body)
        if replies.isEmpty { return (500, "{}") }
        return replies.removeFirst()
    }

    var requestCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return capturedBodies.count
    }

    var bodies: [String] {
        lock.lock()
        defer { lock.unlock() }
        return capturedBodies
    }
}

private final class VoiceStubProtocol: URLProtocol {
    static let state = VoiceStubState()

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == "voiceprofile.test"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let data: Data
        if let body = request.httpBody {
            data = body
        } else if let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var collected = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count > 0 { collected.append(buffer, count: count) } else { break }
            }
            data = collected
        } else {
            data = Data()
        }
        let reply = Self.state.next(body: String(data: data, encoding: .utf8) ?? "")
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private func makeStubSession() -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [VoiceStubProtocol.self]
    return URLSession(configuration: config)
}

private func checkSynthesizerClientCompat() async {
    let session = makeStubSession()
    let cache = InMemoryStructuredOutputCapabilityCache()
    let client = VoiceProfileSynthesizerClient(session: session, capabilityCache: cache)
    let creds = LLMCredentials(
        provider: .customOpenAI,
        wireProtocol: .openaiCompatible,
        apiKey: "test-key",
        baseURL: URL(string: "https://voiceprofile.test/v1")!,
        model: "compat-model",
        structuredOutputMode: .auto
    )
    let bundle = VoiceSynthesisSampleBundle(
        samples: [AdoptedPolishSample(recordID: "1", polishedText: "Context first.", adoptedAt: nil)],
        positiveKnowledge: [],
        totalAdoptedCount: 15
    )

    // Auto mode: 400 unsupported json_schema -> fallback to json_object and cache capability
    let validPayload = #"{"schema_version":"1","compact_prompt_summary":"- Context first","traits":[{"category":"structure_rhythm","title":"Context first","guidance":"State context before ask.","evidence_count":4,"confidence":0.85,"is_grammatical_error_risk":false}]}"#
    let openAIResp = try! JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": validPayload], "finish_reason": "stop"]]])
    VoiceStubProtocol.state.configure([
        (400, #"{"error":{"message":"response_format json_schema is not supported"}}"#),
        (200, String(data: openAIResp, encoding: .utf8)!),
    ])
    do {
        let output = try await client.synthesize(bundle: bundle, credentials: creds, policy: .standard)
        expect(output.traits.count == 1, "synthesizer client fallback succeeded")
        expect(VoiceStubProtocol.state.requestCount == 2, "auto fallback took 2 requests")
        let key = StructuredOutputCapabilityKey(baseURL: creds.baseURL, model: creds.model)
        expect(cache.entry(for: key, now: Date())?.capability == .jsonObjectOnly, "capability cached as jsonObjectOnly")
    } catch {
        expect(false, "synthesizer compat failed \(error)")
    }
}

private func checkFastLoopSoftConstraintInjection() async {
    expect(FastLoopPrompts.version == "fast-loop-v7", "fast-loop-v7 version")

    let style = PolishStyle.builtIn(for: .formal)
    let baseline = StylePromptComposer.compose(style: style, source: "please check proj-1", voiceProfileSummary: nil)
    let blankInjected = StylePromptComposer.compose(style: style, source: "please check proj-1", voiceProfileSummary: "   \n  ")
    expect(baseline == blankInjected, "blank voice summary produces byte-identical prompt")
    expect(!baseline.systemPrompt.contains("User Voice Profile"), "no voice header when disabled or blank")

    let summary = "- Direct, restrained tone without excessive exclamation marks.\n- Keep SLO."
    let withVoice = StylePromptComposer.compose(style: style, source: "please check proj-1", voiceProfileSummary: summary)
    expect(withVoice.systemPrompt.contains("User Voice Profile (Soft Preferences"), "layer 3 header present")
    expect(withVoice.systemPrompt.contains(summary), "voice summary injected")
    let guardRange = withVoice.systemPrompt.range(of: "always take precedence over any style directive below")
    let styleRange = withVoice.systemPrompt.range(of: "Active style directive (\(style.name)):")
    let voiceRange = withVoice.systemPrompt.range(of: "User Voice Profile (Soft Preferences")
    expect(guardRange != nil && styleRange != nil && voiceRange != nil, "all 3 prompt layers present")
    if let guardRange, let styleRange, let voiceRange {
        expect(guardRange.upperBound < styleRange.lowerBound && styleRange.upperBound < voiceRange.lowerBound, "4-layer precedence order preserved")
    }

    // Verify PolishSessionRunner.runStyle forwards voiceProfileSummary and handles cancellation cleanly
    struct EchoClient: PolishStreaming {
        func stream(_ request: PolishRequest) -> AsyncThrowingStream<PolishChunk, Error> {
            AsyncThrowingStream { continuation in
                let composed = StylePromptComposer.compose(
                    style: request.style,
                    source: request.sourceText,
                    targetLocaleOverride: request.targetLocale,
                    voiceProfileSummary: request.voiceProfileSummary
                )
                continuation.yield(.delta(composed.systemPrompt.contains("Keep SLO.") ? "VOICE_ON" : "VOICE_OFF"))
                continuation.yield(.finished(truncated: false))
                continuation.finish()
            }
        }
    }

    let creds = LLMCredentials(
        provider: .openai,
        apiKey: "k",
        baseURL: URL(string: "https://example.com/v1")!,
        model: "gpt-4o-mini"
    )
    var sawVoiceOn = false
    for await event in PolishSessionRunner().runStyle(
        sessionID: UUID(),
        client: EchoClient(),
        sourceText: "draft",
        voiceProfileSummary: summary,
        credentials: creds,
        style: style
    ) {
        if case .delta(let text) = event.kind, text == "VOICE_ON" {
            sawVoiceOn = true
        }
    }
    expect(sawVoiceOn, "runStyle forwarded voiceProfileSummary")
}

// MARK: - US3 Use Case Checks

private actor InMemoryVoiceProfileRepo: UserVoiceProfileRepository {
    var snapshot: VoiceProfileSnapshot
    var bundle: VoiceSynthesisSampleBundle
    private(set) var saveCallCount = 0

    init(snapshot: VoiceProfileSnapshot, bundle: VoiceSynthesisSampleBundle) {
        self.snapshot = snapshot
        self.bundle = bundle
    }

    func loadSnapshot(now: String) async throws -> VoiceProfileSnapshot { snapshot }

    func setEnabled(_ isEnabled: Bool, at timestamp: String) async throws -> VoiceProfileSnapshot {
        snapshot.profile.isEnabled = isEnabled
        snapshot.profile.updatedAt = timestamp
        return snapshot
    }

    func saveSynthesisResult(profile: UserVoiceProfile, traits: [UserVoiceTrait], at timestamp: String) async throws -> VoiceProfileSnapshot {
        saveCallCount += 1
        snapshot.profile = profile
        snapshot.traits = traits
        return snapshot
    }

    func updateTraitState(traitID: String, state: VoiceTraitState, summaryText: String, at timestamp: String) async throws -> VoiceProfileSnapshot {
        snapshot
    }

    func softDeleteTrait(traitID: String, summaryText: String, at timestamp: String) async throws -> VoiceProfileSnapshot {
        snapshot
    }

    func resetProfile(at timestamp: String) async throws -> VoiceProfileSnapshot {
        snapshot
    }

    func adoptedSynthesisSamples(limit: Int) async throws -> VoiceSynthesisSampleBundle {
        bundle
    }
}

private func checkSynthesizeUseCaseGatingRedactionAndFailurePreservation() async {
    let fixedNow = Date(timeIntervalSince1970: 1_800_000_000) // fixed reference time
    let lessThan24h = Timestamp.string(for: fixedNow.addingTimeInterval(-3600))
    let moreThan24h = Timestamp.string(for: fixedNow.addingTimeInterval(-90_000))

    let triggerPolicy = VoiceProfileTriggerPolicy.defaultPolicy

    // 1. Trigger gating: requires BOTH >= 15 new adopted AND >= 24h cooldown
    let baseProfile = UserVoiceProfile.makeDefault(isEnabled: true, baselineRecordCount: 10, lastSynthesizedAt: lessThan24h, now: lessThan24h)
    let snapNotEnoughTime = VoiceProfileSnapshot(profile: baseProfile, traits: [], totalAdoptedCount: 25)
    expect(!triggerPolicy.shouldAutoTrigger(snapshot: snapNotEnoughTime, now: fixedNow), "15 records but <24h does not trigger")

    var profileOldEnough = baseProfile
    profileOldEnough.lastSynthesizedAt = moreThan24h
    let snapNotEnoughRecords = VoiceProfileSnapshot(profile: profileOldEnough, traits: [], totalAdoptedCount: 24)
    expect(!triggerPolicy.shouldAutoTrigger(snapshot: snapNotEnoughRecords, now: fixedNow), ">=24h but 14 records does not trigger")

    let snapEligible = VoiceProfileSnapshot(profile: profileOldEnough, traits: [], totalAdoptedCount: 25)
    expect(triggerPolicy.shouldAutoTrigger(snapshot: snapEligible, now: fixedNow), "15 records AND >=24h triggers")

    var disabledProfile = profileOldEnough
    disabledProfile.isEnabled = false
    let snapDisabled = VoiceProfileSnapshot(profile: disabledProfile, traits: [], totalAdoptedCount: 25)
    expect(!triggerPolicy.shouldAutoTrigger(snapshot: snapDisabled, now: fixedNow), "disabled profile never auto triggers")

    // 2. ProviderSelection.resolveVoiceSynthesis falls back to fastTarget when slowLoop is disabled
    let policyDisabledSlow = ModelRoutingPolicy(isHybridEnabled: true, fastProviderID: .openai, slowLoopRoute: .disabled)
    let states = [
        ProviderState(provider: .openai, hasKey: true, hasModelName: true, status: .accepted, checkedAt: "2026-12-01T00:00:00Z"),
        ProviderState(provider: .ollama, hasKey: false, allowsEmptyKey: true, hasModelName: true, status: .accepted, checkedAt: "2026-12-01T01:00:00Z"),
    ]
    let fastTarget = ProviderSelection.resolveFast(policy: policyDisabledSlow, states: states)
    let voiceTarget = ProviderSelection.resolveVoiceSynthesis(policy: policyDisabledSlow, fastTarget: fastTarget, states: states)
    expect(voiceTarget?.providerID == ProviderPresetID.openai, "voice synthesis falls back to fast target even when per-adoption slowLoop is disabled")

    // 3. Mandatory RedactionEngine scrubbing before model call
    let existingTrait = UserVoiceTrait(
        id: "existing-t1",
        profileID: profileOldEnough.id,
        category: .registerStance,
        traitKey: "register_stance:existing",
        title: "Existing Healthy Trait",
        guidance: "Keep tone direct.",
        evidenceCount: 5,
        confidence: 0.9,
        createdAt: moreThan24h,
        updatedAt: moreThan24h
    )
    var healthyProfile = profileOldEnough
    healthyProfile.summaryText = "- Keep tone direct."

    let repo = InMemoryVoiceProfileRepo(
        snapshot: VoiceProfileSnapshot(profile: healthyProfile, traits: [existingTrait], totalAdoptedCount: 25),
        bundle: VoiceSynthesisSampleBundle(
            samples: [
                AdoptedPolishSample(recordID: "r1", polishedText: "Email alice@secretcorp.com about sk-abc12345678901234567890.", adoptedAt: moreThan24h),
                AdoptedPolishSample(recordID: "r2", polishedText: "Context first, then ask.", adoptedAt: moreThan24h),
                AdoptedPolishSample(recordID: "r3", polishedText: "Keep SLO clear.", adoptedAt: moreThan24h),
            ],
            positiveKnowledge: [],
            totalAdoptedCount: 25
        )
    )

    let session = makeStubSession()
    let client = VoiceProfileSynthesizerClient(session: session)
    let creds = LLMCredentials(
        provider: .openai,
        wireProtocol: .openaiCompatible,
        apiKey: "k",
        baseURL: URL(string: "https://voiceprofile.test/v1")!,
        model: "gpt-4o",
        structuredOutputMode: .strictJsonSchema
    )

    let validPayload = #"{"schema_version":"1","compact_prompt_summary":"ignored","traits":[{"category":"structure_rhythm","title":"Context First","guidance":"Lead with brief context before the ask.","evidence_count":4,"confidence":0.88,"is_grammatical_error_risk":false}]}"#
    let okResp = try! JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": validPayload], "finish_reason": "stop"]]])
    VoiceStubProtocol.state.configure([(200, String(data: okResp, encoding: .utf8)!)])

    let useCase = SynthesizeUserVoiceProfile(
        repository: repo,
        client: client,
        triggerPolicy: triggerPolicy,
        loadCredentials: { VoiceSynthesisCredentials(credentials: creds, isLocalLightweight: false) },
        now: { fixedNow }
    )
    let outcome = await useCase.execute(mode: .automatic, redactionPreferences: .default)
    if case .updated(let updatedSnap, let added, _) = outcome {
        expect(added == 1, "new trait merged")
        expect(updatedSnap.profile.summaryText.contains("Lead with brief context"), "summary rebuilt")
    } else {
        expect(false, "expected updated outcome, got \(outcome)")
    }
    let outboundBody = VoiceStubProtocol.state.bodies.first ?? ""
    expect(!outboundBody.contains("alice@secretcorp.com"), "email redacted before leaving device")
    expect(!outboundBody.contains("sk-abc12345678901234567890"), "API key redacted before leaving device")

    // 4. Failure / local empty-filter preserves existing healthy profile without overwriting
    VoiceStubProtocol.state.configure([(503, "{}")])
    let failOutcome = await useCase.execute(mode: .manual, redactionPreferences: .default)
    if case .failed(_, let preserved) = failOutcome {
        expect(preserved.traits.contains { $0.id == "existing-t1" }, "healthy trait preserved on HTTP 503 failure")
    } else {
        expect(false, "expected failed outcome preserving existing snapshot")
    }
    let savesAfterFail = await repo.saveCallCount
    expect(savesAfterFail == 1, "failed synthesis never overwrites persisted profile")

    // Local lightweight model: borderline candidate filtered out -> preserves healthy profile
    let borderlinePayload = #"{"schema_version":"1","compact_prompt_summary":"x","traits":[{"category":"register_stance","title":"Borderline","guidance":"Keep short.","evidence_count":3,"confidence":0.70,"is_grammatical_error_risk":false}]}"#
    let borderlineResp = try! JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": borderlinePayload], "finish_reason": "stop"]]])
    VoiceStubProtocol.state.configure([(200, String(data: borderlineResp, encoding: .utf8)!)])

    let localUseCase = SynthesizeUserVoiceProfile(
        repository: repo,
        client: client,
        triggerPolicy: triggerPolicy,
        loadCredentials: { VoiceSynthesisCredentials(credentials: creds, isLocalLightweight: true) },
        now: { fixedNow }
    )
    let localOutcome = await localUseCase.execute(mode: .manual, redactionPreferences: .default)
    if case .emptyTraitsPreserved(let preserved, let isLocal) = localOutcome {
        expect(isLocal && preserved.traits.contains { $0.id == "existing-t1" }, "local empty filter preserves healthy profile")
    } else {
        expect(false, "expected emptyTraitsPreserved for local lightweight model, got \(localOutcome)")
    }
}
