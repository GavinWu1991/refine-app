import Foundation

public struct SlowLoopExtractionResult: Sendable, Equatable {
    public var points: [AcceptedKnowledge]
    public var usage: LLMTokenUsage?
    public var durationMs: Int
    public var serverRequestID: String?

    public init(
        points: [AcceptedKnowledge],
        usage: LLMTokenUsage? = nil,
        durationMs: Int = 0,
        serverRequestID: String? = nil
    ) {
        self.points = points
        self.usage = usage
        self.durationMs = max(0, durationMs)
        self.serverRequestID = serverRequestID
    }
}

public struct SlowLoopClient: Sendable {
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

    public func extract(source: String, polished: String, credentials: LLMCredentials) async throws -> [AcceptedKnowledge] {
        try await extractWithUsage(source: source, polished: polished, credentials: credentials).points
    }

    public func extractWithUsage(
        source: String,
        polished: String,
        credentials: LLMCredentials,
        candidateConcepts: [KnowledgeConcept] = []
    ) async throws -> SlowLoopExtractionResult {
        try Task.checkCancellation()
        let startedAt = now()
        let initialUser = SlowLoopSchema.userMessage(
            source: source,
            polished: polished,
            candidateConcepts: candidateConcepts
        )
        let (points, usage, serverRequestID): ([AcceptedKnowledge], LLMTokenUsage?, String?)
        switch credentials.wireProtocol {
        case .anthropic:
            (points, usage, serverRequestID) = try await extractAnthropic(initialUser: initialUser, credentials: credentials)
        case .openaiCompatible:
            (points, usage, serverRequestID) = try await extractOpenAI(initialUser: initialUser, credentials: credentials)
        }
        let elapsedMs = max(0, Int(now().timeIntervalSince(startedAt) * 1000))
        return SlowLoopExtractionResult(
            points: points,
            usage: usage,
            durationMs: elapsedMs,
            serverRequestID: serverRequestID
        )
    }

    private func extractAnthropic(
        initialUser: String,
        credentials: LLMCredentials
    ) async throws -> ([AcceptedKnowledge], LLMTokenUsage?, String?) {
        let first = try await completeAnthropic(credentials: credentials, user: initialUser, allowRepair: true)
        switch first.outcome {
        case .accepted(let points):
            return (points, first.usage, first.serverRequestID)
        case .repair(let notes, let previous):
            let second = try await completeAnthropic(
                credentials: credentials,
                user: SlowLoopSchema.repairMessage(previous: previous, notes: notes),
                allowRepair: false
            )
            let combinedUsage = Self.mergeUsage(first.usage, second.usage)
            let requestID = second.serverRequestID ?? first.serverRequestID
            switch second.outcome {
            case .accepted(let points):
                return (points, combinedUsage, requestID)
            case .repair:
                throw LLMError.emptyContent
            }
        }
    }

    private func extractOpenAI(
        initialUser: String,
        credentials: LLMCredentials
    ) async throws -> ([AcceptedKnowledge], LLMTokenUsage?, String?) {
        let cacheKey = StructuredOutputCapabilityKey(baseURL: credentials.baseURL, model: credentials.model)

        switch credentials.structuredOutputMode {
        case .strictJsonSchema:
            return try await runOpenAIRoundWithOptionalRepair(
                initialUser: initialUser,
                credentials: credentials,
                useJSONObject: false,
                onRound1HTTP4xx: { statusCode, bodyText in
                    let kind = StructuredOutputErrorClassifier.classifyOpenAIError(
                        statusCode: statusCode,
                        bodyText: bodyText,
                        usedJSONSchema: true
                    )
                    throw kind == .unsupportedJSONSchema ? LLMError.structuredOutputUnsupported : LLMError.schemaRejected
                }
            )

        case .jsonObject:
            return try await runOpenAIRoundWithOptionalRepair(
                initialUser: initialUser,
                credentials: credentials,
                useJSONObject: true,
                onRound1HTTP4xx: { statusCode, bodyText in
                    throw Self.classifyJSONObjectRejection(statusCode: statusCode, bodyText: bodyText)
                }
            )

        case .auto:
            let cached = capabilityCache?.entry(for: cacheKey, now: now())
            if cached?.capability == .jsonObjectOnly {
                return try await runOpenAIRoundWithOptionalRepair(
                    initialUser: initialUser,
                    credentials: credentials,
                    useJSONObject: true,
                    onRound1HTTP4xx: { _, _ in
                        capabilityCache?.remove(for: cacheKey)
                        throw LLMError.structuredOutputUnsupported
                    },
                    onRound2HTTP4xx: { _, _ in
                        capabilityCache?.remove(for: cacheKey)
                        throw LLMError.structuredOutputUnsupported
                    }
                )
            }

            let first: RoundResult
            do {
                first = try await completeOpenAI(
                    credentials: credentials,
                    user: initialUser,
                    allowRepair: true,
                    useJSONObject: false,
                    onAcceptedTransport: { [capabilityCache, now] in
                        capabilityCache?.record(.strictJsonSchema, for: cacheKey, now: now())
                    }
                )
            } catch let error as OpenAIHTTP4xxError {
                let kind = StructuredOutputErrorClassifier.classifyOpenAIError(
                    statusCode: error.statusCode,
                    bodyText: error.bodyText,
                    usedJSONSchema: true
                )
                guard kind == .unsupportedJSONSchema else {
                    throw LLMError.schemaRejected
                }
                let fallback: RoundResult
                do {
                    fallback = try await completeOpenAI(
                        credentials: credentials,
                        user: initialUser,
                        allowRepair: false,
                        useJSONObject: true,
                        onAcceptedTransport: { [capabilityCache, now] in
                            capabilityCache?.record(.jsonObjectOnly, for: cacheKey, now: now())
                        }
                    )
                } catch is OpenAIHTTP4xxError {
                    throw LLMError.structuredOutputUnsupported
                }
                switch fallback.outcome {
                case .accepted(let points):
                    return (points, fallback.usage, fallback.serverRequestID)
                case .repair:
                    throw LLMError.emptyContent
                }
            }

            switch first.outcome {
            case .accepted(let points):
                return (points, first.usage, first.serverRequestID)
            case .repair(let notes, let previous):
                let second: RoundResult
                do {
                    second = try await completeOpenAI(
                        credentials: credentials,
                        user: SlowLoopSchema.repairMessage(previous: previous, notes: notes),
                        allowRepair: false,
                        useJSONObject: false
                    )
                } catch is OpenAIHTTP4xxError {
                    throw LLMError.schemaRejected
                }
                let combinedUsage = Self.mergeUsage(first.usage, second.usage)
                let requestID = second.serverRequestID ?? first.serverRequestID
                switch second.outcome {
                case .accepted(let points):
                    return (points, combinedUsage, requestID)
                case .repair:
                    throw LLMError.emptyContent
                }
            }
        }
    }

    private func runOpenAIRoundWithOptionalRepair(
        initialUser: String,
        credentials: LLMCredentials,
        useJSONObject: Bool,
        onRound1HTTP4xx: (Int, String) throws -> Never,
        onRound2HTTP4xx: ((Int, String) throws -> Never)? = nil
    ) async throws -> ([AcceptedKnowledge], LLMTokenUsage?, String?) {
        let first: RoundResult
        do {
            first = try await completeOpenAI(
                credentials: credentials,
                user: initialUser,
                allowRepair: true,
                useJSONObject: useJSONObject
            )
        } catch let error as OpenAIHTTP4xxError {
            try onRound1HTTP4xx(error.statusCode, error.bodyText)
        }

        switch first.outcome {
        case .accepted(let points):
            return (points, first.usage, first.serverRequestID)
        case .repair(let notes, let previous):
            let second: RoundResult
            do {
                second = try await completeOpenAI(
                    credentials: credentials,
                    user: SlowLoopSchema.repairMessage(previous: previous, notes: notes),
                    allowRepair: false,
                    useJSONObject: useJSONObject
                )
            } catch let error as OpenAIHTTP4xxError {
                if let onRound2HTTP4xx {
                    try onRound2HTTP4xx(error.statusCode, error.bodyText)
                }
                throw LLMError.schemaRejected
            }
            let combinedUsage = Self.mergeUsage(first.usage, second.usage)
            let requestID = second.serverRequestID ?? first.serverRequestID
            switch second.outcome {
            case .accepted(let points):
                return (points, combinedUsage, requestID)
            case .repair:
                throw LLMError.emptyContent
            }
        }
    }

    private static func classifyJSONObjectRejection(statusCode: Int, bodyText: String) -> LLMError {
        let lower = bodyText.lowercased()
        let targetsFormat = lower.contains("json_object") || lower.contains("response_format")
        let indicatesUnsupported = lower.contains("not supported")
            || lower.contains("unsupported")
            || lower.contains("unknown variant")
            || lower.contains("invalid variant")
            || lower.contains("does not support")
            || lower.contains("doesn't support")
            || lower.contains("unavailable")
            || lower.contains("must be one of")
        if (statusCode == 400 || statusCode == 422), targetsFormat, indicatesUnsupported {
            return .structuredOutputUnsupported
        }
        return .schemaRejected
    }

    private struct OpenAIHTTP4xxError: Error {
        let statusCode: Int
        let bodyText: String
    }

    private enum Outcome {
        case accepted([AcceptedKnowledge])
        case repair(notes: String, previous: String)
    }

    private enum Stop {
        case finished
        case truncated
        case refused
    }

    private struct RoundResult {
        let outcome: Outcome
        let usage: LLMTokenUsage?
        let serverRequestID: String?
    }

    private static func mergeUsage(_ lhs: LLMTokenUsage?, _ rhs: LLMTokenUsage?) -> LLMTokenUsage? {
        switch (lhs, rhs) {
        case (nil, nil): nil
        case (let a?, nil): a
        case (nil, let b?): b
        case (let a?, let b?): a.adding(b)
        }
    }

    private func completeOpenAI(
        credentials: LLMCredentials,
        user: String,
        allowRepair: Bool,
        useJSONObject: Bool,
        onAcceptedTransport: (() -> Void)? = nil
    ) async throws -> RoundResult {
        let (text, stop, usage, serverRequestID) = try await openAI(
            credentials: credentials,
            user: user,
            useJSONObject: useJSONObject
        )
        let outcome = try validateResponse(
            text: text,
            stop: stop,
            allowRepair: allowRepair,
            onAcceptedTransport: onAcceptedTransport
        )
        return RoundResult(outcome: outcome, usage: usage, serverRequestID: serverRequestID)
    }

    private func completeAnthropic(
        credentials: LLMCredentials,
        user: String,
        allowRepair: Bool
    ) async throws -> RoundResult {
        let (text, stop, usage, serverRequestID) = try await anthropic(credentials: credentials, user: user)
        let outcome = try validateResponse(
            text: text,
            stop: stop,
            allowRepair: allowRepair,
            onAcceptedTransport: nil
        )
        return RoundResult(outcome: outcome, usage: usage, serverRequestID: serverRequestID)
    }

    private func validateResponse(
        text: String,
        stop: Stop,
        allowRepair: Bool,
        onAcceptedTransport: (() -> Void)?
    ) throws -> Outcome {
        if stop == .refused {
            throw LLMError.refused
        }
        onAcceptedTransport?()
        let cleaned = JSONRepair.stripFences(text)
        guard let data = cleaned.data(using: .utf8) else {
            throw LLMError.emptyContent
        }
        do {
            let points = try SlowLoopValidator.validate(jsonData: data)
            if stop == .truncated {
                if allowRepair {
                    return .repair(notes: "truncated", previous: text)
                }
                throw LLMError.emptyContent
            }
            return .accepted(points)
        } catch {
            if allowRepair {
                return .repair(notes: String(describing: error), previous: text)
            }
            throw error
        }
    }

    private func openAI(
        credentials: LLMCredentials,
        user: String,
        useJSONObject: Bool
    ) async throws -> (String, Stop, LLMTokenUsage?, String?) {
        guard let url = LLMHTTP.endpoint(base: credentials.baseURL, path: "chat/completions") else {
            throw LLMError.invalidURL
        }
        let systemPrompt = useJSONObject ? SlowLoopSchema.systemWithInlineSchema : SlowLoopSchema.system
        let responseFormat: [String: Any] = useJSONObject
            ? ["type": "json_object"]
            : [
                "type": "json_schema",
                "json_schema": [
                    "name": SlowLoopSchema.name,
                    "strict": true,
                    "schema": SlowLoopSchema.schemaObject(),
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
        let (object, serverRequestID) = try await post(
            url: url,
            body: body,
            headers: headers,
            extraHeaders: credentials.extraHeaders,
            wireProtocol: .openaiCompatible
        )
        let usage = (object["usage"] as? [String: Any]).flatMap { OpenAISSE.parseOpenAIUsage($0) }
        let choice = (object["choices"] as? [[String: Any]])?.first
        let message = choice?["message"] as? [String: Any]
        if let refusal = message?["refusal"] as? String,
           !refusal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return ("", .refused, usage, serverRequestID)
        }
        let text = message?["content"] as? String ?? ""
        let finish = choice?["finish_reason"] as? String
        if finish == "length" { return (text, .truncated, usage, serverRequestID) }
        return (text, .finished, usage, serverRequestID)
    }

    private func anthropic(credentials: LLMCredentials, user: String) async throws -> (String, Stop, LLMTokenUsage?, String?) {
        guard let url = LLMHTTP.endpoint(base: credentials.baseURL, path: "v1/messages") else {
            throw LLMError.invalidURL
        }
        let body: [String: Any] = [
            "model": credentials.model,
            "max_tokens": 2048,
            "temperature": 0,
            "system": SlowLoopSchema.system,
            "messages": [
                ["role": "user", "content": user],
            ],
            "output_config": [
                "format": [
                    "type": "json_schema",
                    "schema": SlowLoopSchema.schemaObject(),
                ],
            ],
        ]
        let (object, serverRequestID) = try await post(
            url: url,
            body: body,
            headers: [
                "x-api-key": credentials.apiKey,
                "anthropic-version": LLMHTTP.anthropicVersion,
            ],
            extraHeaders: credentials.extraHeaders,
            wireProtocol: .anthropic
        )
        let usage = AnthropicSSEParser.parseUsage(fromMessageObject: object)
        let blocks = object["content"] as? [[String: Any]] ?? []
        let text = blocks.first { $0["type"] as? String == "text" }?["text"] as? String ?? ""
        switch object["stop_reason"] as? String {
        case "refusal":
            return (text, .refused, usage, serverRequestID)
        case "max_tokens":
            return (text, .truncated, usage, serverRequestID)
        default:
            return (text, .finished, usage, serverRequestID)
        }
    }

    private func post(
        url: URL,
        body: [String: Any],
        headers: [String: String],
        extraHeaders: [String: String],
        wireProtocol: ProviderProtocol
    ) async throws -> ([String: Any], String?) {
        try Task.checkCancellation()
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        LLMHTTP.applyExtraHeaders(extraHeaders, to: &request)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (field, value) in headers {
            request.setValue(value, forHTTPHeaderField: field)
        }
        request.httpBody = try LLMHTTP.jsonBody(body)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw LLMError.invalidResponse }
        let serverRequestID = http.value(forHTTPHeaderField: "x-request-id")
        guard (200..<300).contains(http.statusCode) else {
            let bodyText = String(data: data.prefix(4_000), encoding: .utf8) ?? ""
            if http.statusCode == 400 || http.statusCode == 422 {
                switch wireProtocol {
                case .openaiCompatible:
                    throw OpenAIHTTP4xxError(statusCode: http.statusCode, bodyText: bodyText)
                case .anthropic:
                    throw LLMError.schemaRejected
                }
            }
            throw LLMError.http(status: http.statusCode, body: bodyText)
        }
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw LLMError.invalidResponse
        }
        return (object, serverRequestID)
    }
}
