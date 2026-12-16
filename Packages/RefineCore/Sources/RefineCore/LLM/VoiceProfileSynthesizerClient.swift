import Foundation

public struct VoiceProfileSynthesizerClient: Sendable {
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

    public func synthesize(
        bundle: VoiceSynthesisSampleBundle,
        existingTraits: [UserVoiceTrait] = [],
        credentials: LLMCredentials,
        policy: VoiceProfileValidationPolicy
    ) async throws -> VoiceProfileSynthesisOutput {
        try Task.checkCancellation()
        let initialUser = VoiceProfileSchema.userMessage(from: bundle, existingTraits: existingTraits)
        switch credentials.wireProtocol {
        case .anthropic:
            return try await synthesizeAnthropic(initialUser: initialUser, credentials: credentials, policy: policy)
        case .openaiCompatible:
            return try await synthesizeOpenAI(initialUser: initialUser, credentials: credentials, policy: policy)
        }
    }

    private func synthesizeAnthropic(
        initialUser: String,
        credentials: LLMCredentials,
        policy: VoiceProfileValidationPolicy
    ) async throws -> VoiceProfileSynthesisOutput {
        let first = try await completeAnthropic(
            credentials: credentials,
            user: initialUser,
            allowRepair: true,
            policy: policy
        )
        switch first {
        case .accepted(let output):
            return output
        case .repair(let notes, let previous):
            let second = try await completeAnthropic(
                credentials: credentials,
                user: VoiceProfileSchema.repairMessage(previous: previous, notes: notes),
                allowRepair: false,
                policy: policy
            )
            switch second {
            case .accepted(let output):
                return output
            case .repair:
                throw LLMError.emptyContent
            }
        }
    }

    private func synthesizeOpenAI(
        initialUser: String,
        credentials: LLMCredentials,
        policy: VoiceProfileValidationPolicy
    ) async throws -> VoiceProfileSynthesisOutput {
        let cacheKey = StructuredOutputCapabilityKey(baseURL: credentials.baseURL, model: credentials.model)

        switch credentials.structuredOutputMode {
        case .strictJsonSchema:
            return try await runOpenAIRoundWithOptionalRepair(
                initialUser: initialUser,
                credentials: credentials,
                useJSONObject: false,
                policy: policy,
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
                policy: policy,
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
                    policy: policy,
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

            let first: Outcome
            do {
                first = try await completeOpenAI(
                    credentials: credentials,
                    user: initialUser,
                    allowRepair: true,
                    useJSONObject: false,
                    policy: policy,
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
                let fallback: Outcome
                do {
                    fallback = try await completeOpenAI(
                        credentials: credentials,
                        user: initialUser,
                        allowRepair: false,
                        useJSONObject: true,
                        policy: policy,
                        onAcceptedTransport: { [capabilityCache, now] in
                            capabilityCache?.record(.jsonObjectOnly, for: cacheKey, now: now())
                        }
                    )
                } catch is OpenAIHTTP4xxError {
                    throw LLMError.structuredOutputUnsupported
                }
                switch fallback {
                case .accepted(let output):
                    return output
                case .repair:
                    throw LLMError.emptyContent
                }
            }

            switch first {
            case .accepted(let output):
                return output
            case .repair(let notes, let previous):
                let second: Outcome
                do {
                    second = try await completeOpenAI(
                        credentials: credentials,
                        user: VoiceProfileSchema.repairMessage(previous: previous, notes: notes),
                        allowRepair: false,
                        useJSONObject: false,
                        policy: policy
                    )
                } catch is OpenAIHTTP4xxError {
                    throw LLMError.schemaRejected
                }
                switch second {
                case .accepted(let output):
                    return output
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
        policy: VoiceProfileValidationPolicy,
        onRound1HTTP4xx: (Int, String) throws -> Never,
        onRound2HTTP4xx: ((Int, String) throws -> Never)? = nil
    ) async throws -> VoiceProfileSynthesisOutput {
        let first: Outcome
        do {
            first = try await completeOpenAI(
                credentials: credentials,
                user: initialUser,
                allowRepair: true,
                useJSONObject: useJSONObject,
                policy: policy
            )
        } catch let error as OpenAIHTTP4xxError {
            try onRound1HTTP4xx(error.statusCode, error.bodyText)
        }

        switch first {
        case .accepted(let output):
            return output
        case .repair(let notes, let previous):
            let second: Outcome
            do {
                second = try await completeOpenAI(
                    credentials: credentials,
                    user: VoiceProfileSchema.repairMessage(previous: previous, notes: notes),
                    allowRepair: false,
                    useJSONObject: useJSONObject,
                    policy: policy
                )
            } catch let error as OpenAIHTTP4xxError {
                if let onRound2HTTP4xx {
                    try onRound2HTTP4xx(error.statusCode, error.bodyText)
                }
                throw LLMError.schemaRejected
            }
            switch second {
            case .accepted(let output):
                return output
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
        case accepted(VoiceProfileSynthesisOutput)
        case repair(notes: String, previous: String)
    }

    private enum Stop {
        case finished
        case truncated
        case refused
    }

    private func completeOpenAI(
        credentials: LLMCredentials,
        user: String,
        allowRepair: Bool,
        useJSONObject: Bool,
        policy: VoiceProfileValidationPolicy,
        onAcceptedTransport: (() -> Void)? = nil
    ) async throws -> Outcome {
        let (text, stop) = try await openAI(
            credentials: credentials,
            user: user,
            useJSONObject: useJSONObject
        )
        return try validateResponse(
            text: text,
            stop: stop,
            allowRepair: allowRepair,
            policy: policy,
            onAcceptedTransport: onAcceptedTransport
        )
    }

    private func completeAnthropic(
        credentials: LLMCredentials,
        user: String,
        allowRepair: Bool,
        policy: VoiceProfileValidationPolicy
    ) async throws -> Outcome {
        let (text, stop) = try await anthropic(credentials: credentials, user: user)
        return try validateResponse(
            text: text,
            stop: stop,
            allowRepair: allowRepair,
            policy: policy,
            onAcceptedTransport: nil
        )
    }

    private func validateResponse(
        text: String,
        stop: Stop,
        allowRepair: Bool,
        policy: VoiceProfileValidationPolicy,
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
            let output = try VoiceProfileValidator.validate(jsonData: data, policy: policy)
            if stop == .truncated {
                if allowRepair {
                    return .repair(notes: "truncated", previous: text)
                }
                throw LLMError.emptyContent
            }
            return .accepted(output)
        } catch let error as VoiceProfileValidationError where error == .emptyAfterFilter {
            // Do not waste an extra repair round when all candidates were deliberately discarded by
            // the anti-fossilization guard or evidence/confidence threshold.
            throw error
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
    ) async throws -> (String, Stop) {
        guard let url = LLMHTTP.endpoint(base: credentials.baseURL, path: "chat/completions") else {
            throw LLMError.invalidURL
        }
        let systemPrompt = useJSONObject ? VoiceProfileSchema.systemWithInlineSchema : VoiceProfileSchema.system
        let responseFormat: [String: Any] = useJSONObject
            ? ["type": "json_object"]
            : [
                "type": "json_schema",
                "json_schema": [
                    "name": VoiceProfileSchema.name,
                    "strict": true,
                    "schema": VoiceProfileSchema.schemaObject(),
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
        let object = try await post(
            url: url,
            body: body,
            headers: headers,
            extraHeaders: credentials.extraHeaders,
            wireProtocol: .openaiCompatible
        )
        let choice = (object["choices"] as? [[String: Any]])?.first
        let message = choice?["message"] as? [String: Any]
        if let refusal = message?["refusal"] as? String,
           !refusal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return ("", .refused)
        }
        let text = message?["content"] as? String ?? ""
        let finish = choice?["finish_reason"] as? String
        if finish == "length" { return (text, .truncated) }
        return (text, .finished)
    }

    private func anthropic(credentials: LLMCredentials, user: String) async throws -> (String, Stop) {
        guard let url = LLMHTTP.endpoint(base: credentials.baseURL, path: "v1/messages") else {
            throw LLMError.invalidURL
        }
        let body: [String: Any] = [
            "model": credentials.model,
            "max_tokens": 2048,
            "temperature": 0,
            "system": VoiceProfileSchema.system,
            "messages": [
                ["role": "user", "content": user],
            ],
            "output_config": [
                "format": [
                    "type": "json_schema",
                    "schema": VoiceProfileSchema.schemaObject(),
                ],
            ],
        ]
        let object = try await post(
            url: url,
            body: body,
            headers: [
                "x-api-key": credentials.apiKey,
                "anthropic-version": LLMHTTP.anthropicVersion,
            ],
            extraHeaders: credentials.extraHeaders,
            wireProtocol: .anthropic
        )
        let blocks = object["content"] as? [[String: Any]] ?? []
        let text = blocks.first { $0["type"] as? String == "text" }?["text"] as? String ?? ""
        switch object["stop_reason"] as? String {
        case "refusal":
            return (text, .refused)
        case "max_tokens":
            return (text, .truncated)
        default:
            return (text, .finished)
        }
    }

    private func post(
        url: URL,
        body: [String: Any],
        headers: [String: String],
        extraHeaders: [String: String],
        wireProtocol: ProviderProtocol
    ) async throws -> [String: Any] {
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
        return object
    }

    public func consolidateBatch(
        traits: [UserVoiceTrait],
        credentials: LLMCredentials
    ) async throws -> [VoiceConsolidatedTraitGroup] {
        try Task.checkCancellation()
        let user = VoiceConsolidationSchema.batchUserMessage(traits: traits)
        let text = try await completeCustomSchema(
            system: VoiceConsolidationSchema.batchSystem,
            user: user,
            schemaName: VoiceConsolidationSchema.batchName,
            schemaObject: VoiceConsolidationSchema.batchSchemaObject(),
            credentials: credentials
        )
        let cleaned = JSONRepair.stripFences(text)
        guard let data = cleaned.data(using: .utf8) else {
            throw VoiceProfileValidationError.invalidJSON
        }
        let traitsByID = Dictionary(uniqueKeysWithValues: traits.map { ($0.id, $0) })
        return try VoiceConsolidationValidator.validateBatch(jsonData: data, existingTraitsByID: traitsByID)
    }

    public func calibrateSingleTrait(
        target: UserVoiceTrait,
        otherTraits: [UserVoiceTrait],
        samples: [AdoptedPolishSample],
        credentials: LLMCredentials
    ) async throws -> VoiceSingleTraitCalibrationResult {
        try Task.checkCancellation()
        let user = VoiceConsolidationSchema.singleUserMessage(
            target: target,
            otherTraits: otherTraits,
            samples: samples
        )
        let text = try await completeCustomSchema(
            system: VoiceConsolidationSchema.singleSystem,
            user: user,
            schemaName: VoiceConsolidationSchema.singleName,
            schemaObject: VoiceConsolidationSchema.singleSchemaObject(),
            credentials: credentials
        )
        let cleaned = JSONRepair.stripFences(text)
        guard let data = cleaned.data(using: .utf8) else {
            throw VoiceProfileValidationError.invalidJSON
        }
        let othersByID = Dictionary(uniqueKeysWithValues: otherTraits.map { ($0.id, $0) })
        return try VoiceConsolidationValidator.validateSingle(jsonData: data, otherTraitsByID: othersByID)
    }

    private func completeCustomSchema(
        system: String,
        user: String,
        schemaName: String,
        schemaObject: [String: Any],
        credentials: LLMCredentials
    ) async throws -> String {
        switch credentials.wireProtocol {
        case .anthropic:
            guard let url = LLMHTTP.endpoint(base: credentials.baseURL, path: "v1/messages") else {
                throw LLMError.invalidURL
            }
            let body: [String: Any] = [
                "model": credentials.model,
                "max_tokens": 2048,
                "temperature": 0,
                "system": system,
                "messages": [["role": "user", "content": user]],
                "output_config": [
                    "format": [
                        "type": "json_schema",
                        "schema": schemaObject,
                    ],
                ],
            ]
            let object = try await post(
                url: url,
                body: body,
                headers: [
                    "x-api-key": credentials.apiKey,
                    "anthropic-version": LLMHTTP.anthropicVersion,
                ],
                extraHeaders: credentials.extraHeaders,
                wireProtocol: .anthropic
            )
            if object["stop_reason"] as? String == "refusal" {
                throw LLMError.refused
            }
            let blocks = object["content"] as? [[String: Any]] ?? []
            return blocks.first { $0["type"] as? String == "text" }?["text"] as? String ?? ""

        case .openaiCompatible:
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
            let responseFormat: [String: Any] = useJSONObject
                ? ["type": "json_object"]
                : [
                    "type": "json_schema",
                    "json_schema": [
                        "name": schemaName,
                        "strict": true,
                        "schema": schemaObject,
                    ],
                ]
            let body: [String: Any] = [
                "model": credentials.model,
                "temperature": 0,
                "max_tokens": 2048,
                "messages": [
                    ["role": "system", "content": system],
                    ["role": "user", "content": user],
                ],
                "response_format": responseFormat,
            ]
            var headers: [String: String] = [:]
            let trimmedKey = credentials.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedKey.isEmpty {
                headers["Authorization"] = "Bearer \(trimmedKey)"
            }
            let object = try await post(url: url, body: body, headers: headers, extraHeaders: credentials.extraHeaders, wireProtocol: .openaiCompatible)
            let choice = (object["choices"] as? [[String: Any]])?.first
            let message = choice?["message"] as? [String: Any]
            if let refusal = message?["refusal"] as? String,
               !refusal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                throw LLMError.refused
            }
            return message?["content"] as? String ?? ""
        }
    }
}
