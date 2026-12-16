import Foundation

public struct KnowledgeConsolidationResult: Sendable, Equatable {
    public var groups: [KnowledgeConsolidationGroup]
    public var usage: LLMTokenUsage?
    public var durationMs: Int
    public var serverRequestID: String?

    public init(
        groups: [KnowledgeConsolidationGroup],
        usage: LLMTokenUsage? = nil,
        durationMs: Int = 0,
        serverRequestID: String? = nil
    ) {
        self.groups = groups
        self.usage = usage
        self.durationMs = max(0, durationMs)
        self.serverRequestID = serverRequestID
    }
}

public struct KnowledgeConsolidationClient: Sendable {
    private let session: URLSession
    private let capabilityCache: (any StructuredOutputCapabilityCaching)?
    private let now: @Sendable () -> Date

    public init(
        session: URLSession = .shared,
        capabilityCache: (any StructuredOutputCapabilityCaching)? = nil,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.session = session
        self.capabilityCache = capabilityCache
        self.now = now
    }

    public func consolidate(
        points: [KnowledgePoint],
        existingConcepts: [KnowledgeConcept],
        credentials: LLMCredentials
    ) async throws -> KnowledgeConsolidationResult {
        try Task.checkCancellation()
        let startedAt = now()
        let user = KnowledgeConsolidationSchema.userMessage(points: points, existingConcepts: existingConcepts)
        let validPointIDs = Set(points.map(\.id))
        let validConceptIDs = Set(existingConcepts.map(\.id))

        let (text, usage, requestID): (String, LLMTokenUsage?, String?)
        switch credentials.wireProtocol {
        case .anthropic:
            (text, usage, requestID) = try await postAnthropic(credentials: credentials, user: user)
        case .openaiCompatible:
            (text, usage, requestID) = try await postOpenAI(credentials: credentials, user: user)
        }

        let cleaned = JSONRepair.stripFences(text)
        guard let data = cleaned.data(using: .utf8) else {
            throw LLMError.invalidResponse
        }
        let groups = try KnowledgeConsolidationValidator.validate(
            jsonData: data,
            validPointIDs: validPointIDs,
            validConceptIDs: validConceptIDs
        )
        let elapsedMs = max(0, Int(now().timeIntervalSince(startedAt) * 1000))
        return KnowledgeConsolidationResult(
            groups: groups,
            usage: usage,
            durationMs: elapsedMs,
            serverRequestID: requestID
        )
    }

    private func postOpenAI(
        credentials: LLMCredentials,
        user: String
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
            ? KnowledgeConsolidationSchema.systemWithInlineSchema
            : KnowledgeConsolidationSchema.system
        let responseFormat: [String: Any] = useJSONObject
            ? ["type": "json_object"]
            : [
                "type": "json_schema",
                "json_schema": [
                    "name": KnowledgeConsolidationSchema.name,
                    "strict": true,
                    "schema": KnowledgeConsolidationSchema.schemaObject(),
                ],
            ]

        let body: [String: Any] = [
            "model": credentials.model,
            "temperature": 0,
            "max_tokens": 2048,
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
        return (content, usage, requestID)
    }

    private func postAnthropic(
        credentials: LLMCredentials,
        user: String
    ) async throws -> (String, LLMTokenUsage?, String?) {
        guard let url = LLMHTTP.endpoint(base: credentials.baseURL, path: "v1/messages") else {
            throw LLMError.invalidURL
        }
        let body: [String: Any] = [
            "model": credentials.model,
            "max_tokens": 2048,
            "temperature": 0,
            "system": KnowledgeConsolidationSchema.system,
            "messages": [
                ["role": "user", "content": user],
            ],
            "output_config": [
                "format": [
                    "type": "json_schema",
                    "schema": KnowledgeConsolidationSchema.schemaObject(),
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
}
