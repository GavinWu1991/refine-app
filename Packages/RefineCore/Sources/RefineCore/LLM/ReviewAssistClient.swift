import Foundation

public struct ReviewAssistClient: Sendable {
    private let session: URLSession
    private let capabilityCache: (any StructuredOutputCapabilityCaching)?
    private let redactionEngine: RedactionEngine
    private let usageEvents: (any UsageEventRepository)?
    private let now: @Sendable () -> Date

    public init(
        session: URLSession = .shared,
        capabilityCache: (any StructuredOutputCapabilityCaching)? = nil,
        redactionEngine: RedactionEngine = RedactionEngine(),
        usageEvents: (any UsageEventRepository)? = nil,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.session = session
        self.capabilityCache = capabilityCache
        self.redactionEngine = redactionEngine
        self.usageEvents = usageEvents
        self.now = now
    }

    public func summarizeDiagnosis(
        _ diagnosis: ReadWriteDiagnosis,
        credentials: LLMCredentials,
        redactionPreferences: RedactionPreferences = .default,
        customRules: CompiledCustomRules = .empty
    ) async throws -> WeeklyDiagnosisNote {
        let user = redact(
            ReviewAssistSchema.weeklyUserMessage(diagnosis: diagnosis),
            preferences: redactionPreferences,
            customRules: customRules
        )
        let text = try await complete(
            credentials: credentials,
            system: ReviewAssistSchema.weeklySystem,
            user: user,
            schemaName: ReviewAssistSchema.weeklyName,
            schema: ReviewAssistSchema.weeklySchemaObject()
        )
        return try ReviewAssistSchema.parseWeeklyNote(from: jsonData(from: text))
    }

    public func makeDistractors(
        item: MicroPracticeItem,
        credentials: LLMCredentials,
        redactionPreferences: RedactionPreferences = .default,
        customRules: CompiledCustomRules = .empty
    ) async throws -> [String] {
        let user = redact(
            """
            题面：\(item.promptText)
            提示：\(item.hintZh)
            正确答案：\(item.answerText)
            """,
            preferences: redactionPreferences,
            customRules: customRules
        )
        let text = try await complete(
            credentials: credentials,
            system: ReviewAssistSchema.distractorSystem,
            user: user,
            schemaName: ReviewAssistSchema.distractorName,
            schema: ReviewAssistSchema.distractorSchemaObject()
        )
        return try ReviewAssistSchema.parseDistractors(from: jsonData(from: text), answer: item.answerText)
    }

    public func commentOnSentence(
        prompt: String,
        answer: String,
        userText: String,
        credentials: LLMCredentials,
        redactionPreferences: RedactionPreferences = .default,
        customRules: CompiledCustomRules = .empty
    ) async throws -> String {
        let user = redact(
            """
            题面：\(prompt)
            参考答案：\(answer)
            用户作答：\(userText)
            """,
            preferences: redactionPreferences,
            customRules: customRules
        )
        let text = try await complete(
            credentials: credentials,
            system: ReviewAssistSchema.commentSystem,
            user: user,
            schemaName: ReviewAssistSchema.commentName,
            schema: ReviewAssistSchema.commentSchemaObject()
        )
        return try ReviewAssistSchema.parseComment(from: jsonData(from: text))
    }

    public func backTranslate(
        original: String,
        polished: String,
        credentials: LLMCredentials,
        redactionPreferences: RedactionPreferences = .default,
        customRules: CompiledCustomRules = .empty
    ) async throws -> BackTranslationResult {
        let user = redact(
            WritingCoachPrompts.backTranslationUserMessage(original: original, polished: polished),
            preferences: redactionPreferences,
            customRules: customRules
        )
        let text = try await complete(
            credentials: credentials,
            system: WritingCoachPrompts.backTranslationSystem,
            user: user,
            schemaName: "refine_back_translation",
            schema: WritingCoachPrompts.backTranslationSchemaObject()
        )
        return try WritingCoachPrompts.parseBackTranslation(from: jsonData(from: text))
    }

    public func inlineAlternatives(
        sentence: String,
        originalSpan: String,
        currentSpan: String,
        credentials: LLMCredentials,
        redactionPreferences: RedactionPreferences = .default,
        customRules: CompiledCustomRules = .empty
    ) async throws -> [InlineAlternative] {
        let user = redact(
            WritingCoachPrompts.inlineAlternativesUserMessage(
                sentence: sentence,
                originalSpan: originalSpan,
                currentSpan: currentSpan
            ),
            preferences: redactionPreferences,
            customRules: customRules
        )
        let text = try await complete(
            credentials: credentials,
            system: WritingCoachPrompts.inlineAlternativesSystem,
            user: user,
            schemaName: "refine_inline_alternatives",
            schema: WritingCoachPrompts.inlineAlternativesSchemaObject()
        )
        return try WritingCoachPrompts.parseInlineAlternatives(from: jsonData(from: text), excluding: currentSpan)
    }

    public func explainDiffReason(
        originalSpan: String,
        polishedSpan: String,
        context: String,
        credentials: LLMCredentials,
        redactionPreferences: RedactionPreferences = .default,
        customRules: CompiledCustomRules = .empty
    ) async throws -> String {
        let user = redact(
            WritingCoachPrompts.deepReasonUserMessage(
                originalSpan: originalSpan,
                polishedSpan: polishedSpan,
                context: context
            ),
            preferences: redactionPreferences,
            customRules: customRules
        )
        let text = try await complete(
            credentials: credentials,
            system: WritingCoachPrompts.deepReasonSystem,
            user: user,
            schemaName: "refine_deep_reason",
            schema: WritingCoachPrompts.deepReasonSchemaObject()
        )
        return try WritingCoachPrompts.parseDeepReason(from: jsonData(from: text))
    }

    public func generateLeechExample(
        expression: String,
        meaningZh: String,
        credentials: LLMCredentials,
        redactionPreferences: RedactionPreferences = .default,
        customRules: CompiledCustomRules = .empty
    ) async throws -> (exampleEn: String, meaningZh: String) {
        let user = redact(
            "目标表达：\(expression)\n中文释义：\(meaningZh)",
            preferences: redactionPreferences,
            customRules: customRules
        )
        let text = try await complete(
            credentials: credentials,
            system: WritingCoachPrompts.leechExampleSystem,
            user: user,
            schemaName: "refine_leech_example",
            schema: WritingCoachPrompts.leechExampleSchemaObject()
        )
        return try WritingCoachPrompts.parseLeechExample(from: jsonData(from: text))
    }

    private func complete(
        credentials: LLMCredentials,
        system: String,
        user: String,
        schemaName: String,
        schema: [String: Any]
    ) async throws -> String {
        try Task.checkCancellation()
        let startedAt = now()
        do {
            let (text, usage, requestID): (String, LLMTokenUsage?, String?)
            switch credentials.wireProtocol {
            case .anthropic:
                (text, usage, requestID) = try await postAnthropic(
                    credentials: credentials,
                    system: system,
                    user: user,
                    schema: schema
                )
            case .openaiCompatible:
                (text, usage, requestID) = try await postOpenAI(
                    credentials: credentials,
                    system: system,
                    user: user,
                    schemaName: schemaName,
                    schema: schema
                )
            }
            try Task.checkCancellation()
            let elapsedMs = max(0, Int(now().timeIntervalSince(startedAt) * 1000))
            let recorded = usage ?? TokenEstimator.estimateUsage(promptText: user, completionText: text)
            try? await usageEvents?.insert(
                LLMUsageEvent(
                    serverRequestID: requestID,
                    loopType: .reviewAssist,
                    provider: credentials.provider.rawValue,
                    model: credentials.model,
                    outcome: .succeeded,
                    durationMs: elapsedMs,
                    usage: recorded,
                    createdAt: Timestamp.string(for: now())
                )
            )
            return text
        } catch {
            let elapsedMs = max(0, Int(now().timeIntervalSince(startedAt) * 1000))
            let cancelled = PolishFailure.isCancellation(error) || Task.isCancelled
            try? await usageEvents?.insert(
                LLMUsageEvent(
                    loopType: .reviewAssist,
                    provider: credentials.provider.rawValue,
                    model: credentials.model,
                    outcome: cancelled ? .cancelled : .failed,
                    durationMs: elapsedMs,
                    usage: TokenEstimator.estimateUsage(promptText: user, completionText: ""),
                    createdAt: Timestamp.string(for: now())
                )
            )
            if cancelled {
                throw CancellationError()
            }
            throw error
        }
    }

    private func postOpenAI(
        credentials: LLMCredentials,
        system: String,
        user: String,
        schemaName: String,
        schema: [String: Any]
    ) async throws -> (String, LLMTokenUsage?, String?) {
        guard let url = LLMHTTP.endpoint(base: credentials.baseURL, path: "chat/completions") else {
            throw LLMError.invalidURL
        }
        let cacheKey = StructuredOutputCapabilityKey(baseURL: credentials.baseURL, model: credentials.model)
        let useJSONObject: Bool
        switch credentials.structuredOutputMode {
        case .jsonObject:
            useJSONObject = true
        case .strictJsonSchema:
            useJSONObject = false
        case .auto:
            useJSONObject = capabilityCache?.entry(for: cacheKey, now: now())?.capability == .jsonObjectOnly
        }

        let systemPrompt = useJSONObject
            ? system + "\nReturn a single JSON object matching the requested fields."
            : system
        let responseFormat: [String: Any] = useJSONObject
            ? ["type": "json_object"]
            : [
                "type": "json_schema",
                "json_schema": [
                    "name": schemaName,
                    "strict": true,
                    "schema": schema,
                ],
            ]
        let body: [String: Any] = [
            "model": credentials.model,
            "temperature": 0,
            "max_tokens": 1024,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": user],
            ],
            "response_format": responseFormat,
        ]
        var headers: [String: String] = [:]
        let trimmedKey = credentials.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedKey.isEmpty {
            headers["Authorization"] = "Bearer \(trimmedKey)"
        }
        let (object, requestID) = try await post(url: url, body: body, headers: headers, extraHeaders: credentials.extraHeaders)
        let usage = (object["usage"] as? [String: Any]).flatMap { OpenAISSE.parseOpenAIUsage($0) }
        let choice = (object["choices"] as? [[String: Any]])?.first
        let message = choice?["message"] as? [String: Any]
        if let refusal = message?["refusal"] as? String,
           !refusal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw LLMError.refused
        }
        let content = message?["content"] as? String ?? ""
        guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw LLMError.emptyContent
        }
        return (content, usage, requestID)
    }

    private func postAnthropic(
        credentials: LLMCredentials,
        system: String,
        user: String,
        schema: [String: Any]
    ) async throws -> (String, LLMTokenUsage?, String?) {
        guard let url = LLMHTTP.endpoint(base: credentials.baseURL, path: "v1/messages") else {
            throw LLMError.invalidURL
        }
        let body: [String: Any] = [
            "model": credentials.model,
            "max_tokens": 1024,
            "temperature": 0,
            "system": system,
            "messages": [
                ["role": "user", "content": user],
            ],
            "output_config": [
                "format": [
                    "type": "json_schema",
                    "schema": schema,
                ],
            ],
        ]
        let (object, requestID) = try await post(
            url: url,
            body: body,
            headers: [
                "x-api-key": credentials.apiKey,
                "anthropic-version": LLMHTTP.anthropicVersion,
            ],
            extraHeaders: credentials.extraHeaders
        )
        let usage = AnthropicSSEParser.parseUsage(fromMessageObject: object)
        let blocks = object["content"] as? [[String: Any]] ?? []
        let content = blocks.first { $0["type"] as? String == "text" }?["text"] as? String ?? ""
        if object["stop_reason"] as? String == "refusal" {
            throw LLMError.refused
        }
        guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw LLMError.emptyContent
        }
        return (content, usage, requestID)
    }

    private func post(
        url: URL,
        body: [String: Any],
        headers: [String: String],
        extraHeaders: [String: String]
    ) async throws -> ([String: Any], String?) {
        try Task.checkCancellation()
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        LLMHTTP.applyExtraHeaders(extraHeaders, to: &request)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else {
            throw LLMError.invalidResponse
        }
        let serverRequestID = http.value(forHTTPHeaderField: "x-request-id")
            ?? http.value(forHTTPHeaderField: "request-id")
        guard (200...299).contains(http.statusCode) else {
            let text = String(data: data.prefix(4_000), encoding: .utf8) ?? ""
            throw LLMError.http(status: http.statusCode, body: text)
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw LLMError.invalidResponse
        }
        return (object, serverRequestID)
    }

    private func redact(
        _ text: String,
        preferences: RedactionPreferences,
        customRules: CompiledCustomRules
    ) -> String {
        redactionEngine.redact(text, preferences: preferences, customRules: customRules).redactedText
    }

    private func jsonData(from text: String) throws -> Data {
        let cleaned = JSONRepair.stripFences(text)
        guard let data = cleaned.data(using: .utf8) else {
            throw LLMError.invalidResponse
        }
        return data
    }
}
