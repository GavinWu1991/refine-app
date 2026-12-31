import Foundation

public struct PolishRequest: Sendable {
    public var sourceText: String
    public var style: PolishStyle
    public var targetLocale: String?
    public var voiceProfileSummary: String?
    public var allowsSkip: Bool
    public var richTextMode: Bool
    public var intensity: RewriteIntensity
    public var protectedTerms: [String]
    public var accelerationMode: PolishAccelerationMode
    public var systemPromptOverride: String?
    public var userMessageOverride: String?
    public var credentials: LLMCredentials

    public var tone: TonePreset {
        PolishStyleID.builtinTone(for: style.id) ?? .technical
    }

    public init(
        sourceText: String,
        style: PolishStyle,
        targetLocale: String?,
        voiceProfileSummary: String? = nil,
        allowsSkip: Bool = false,
        richTextMode: Bool = false,
        intensity: RewriteIntensity = .balanced,
        protectedTerms: [String] = [],
        accelerationMode: PolishAccelerationMode = .polish,
        systemPromptOverride: String? = nil,
        userMessageOverride: String? = nil,
        credentials: LLMCredentials
    ) {
        self.sourceText = sourceText
        self.style = style
        self.targetLocale = targetLocale
        self.voiceProfileSummary = voiceProfileSummary
        self.allowsSkip = allowsSkip
        self.richTextMode = richTextMode
        self.intensity = intensity
        self.protectedTerms = protectedTerms
        self.accelerationMode = accelerationMode
        self.systemPromptOverride = systemPromptOverride
        self.userMessageOverride = userMessageOverride
        self.credentials = credentials
    }

    public init(
        sourceText: String,
        tone: TonePreset,
        targetLocale: String?,
        voiceProfileSummary: String? = nil,
        accelerationMode: PolishAccelerationMode = .polish,
        credentials: LLMCredentials
    ) {
        self.init(
            sourceText: sourceText,
            style: PolishStyle.builtIn(for: tone),
            targetLocale: targetLocale,
            voiceProfileSummary: voiceProfileSummary,
            accelerationMode: accelerationMode,
            credentials: credentials
        )
    }
}

/// One element of a polish stream. `delta` is an increment, never the accumulated text.
/// `finished` is the normal end; `truncated` means the provider stopped at its length limit.
public enum PolishChunk: Sendable, Equatable {
    case delta(String)
    case usage(LLMTokenUsage)
    case finished(truncated: Bool)
}

public protocol PolishStreaming: Sendable {
    func stream(_ request: PolishRequest) -> AsyncThrowingStream<PolishChunk, Error>
}

public struct OpenAICompatibleClient: PolishStreaming, Sendable {
    private let session: URLSession
    private let capabilityStore: EndpointCapabilityStore

    public init(
        session: URLSession = PolishTransport.session,
        capabilityStore: EndpointCapabilityStore = .shared
    ) {
        self.session = session
        self.capabilityStore = capabilityStore
    }

    public func stream(_ request: PolishRequest) -> AsyncThrowingStream<PolishChunk, Error> {
        guard let url = LLMHTTP.endpoint(base: request.credentials.baseURL, path: "chat/completions") else {
            return failing(.provider(message: "Base URL 无效。"))
        }
        let composed = TabPromptComposer.compose(
            style: request.style,
            source: request.sourceText,
            targetLocaleOverride: request.targetLocale,
            voiceProfileSummary: request.voiceProfileSummary,
            intensity: request.intensity,
            protectedTerms: request.protectedTerms,
            allowsSkip: request.allowsSkip,
            richTextMode: request.richTextMode
        )
        let systemPrompt = request.systemPromptOverride ?? composed.systemPrompt
        let userMessage = request.userMessageOverride ?? composed.userMessage
        let capabilityKey = EndpointCapabilityKey(baseURL: request.credentials.baseURL, model: request.credentials.model)

        guard let initialRequest = Self.buildURLRequest(
            for: request,
            url: url,
            systemPrompt: systemPrompt,
            userMessage: userMessage,
            capabilities: capabilityStore.capabilities(for: capabilityKey)
        ) else {
            return failing(.provider(message: "请求无法编码。"))
        }

        let store = capabilityStore
        return parse(
            CancellableLineStream.make(request: initialRequest, session: session, maxFallbacks: 5) { errorBody in
                let current = store.capabilities(for: capabilityKey)
                var downgraded = false

                if current.supportsReasoningEffort,
                   (errorBody.contains("reasoning_effort") || errorBody.contains("reasoning"))
                {
                    store.markUnsupported(.reasoningEffort, for: capabilityKey)
                    downgraded = true
                }
                if current.supportsEnableThinking, errorBody.contains("enable_thinking") {
                    store.markUnsupported(.enableThinking, for: capabilityKey)
                    downgraded = true
                }
                if current.supportsPredictedOutputs,
                   (errorBody.contains("prediction") || errorBody.contains("predicted"))
                {
                    store.markUnsupported(.predictedOutputs, for: capabilityKey)
                    downgraded = true
                }
                if current.supportsPromptCacheKey, errorBody.contains("prompt_cache_key") {
                    store.markUnsupported(.promptCacheKey, for: capabilityKey)
                    downgraded = true
                }
                if current.supportsMaxCompletionTokens, errorBody.contains("max_completion_tokens") {
                    store.markUnsupported(.maxCompletionTokens, for: capabilityKey)
                    downgraded = true
                }
                if current.supportsStreamOptions,
                   (errorBody.contains("stream_options") || errorBody.contains("include_usage"))
                {
                    store.markUnsupported(.streamOptions, for: capabilityKey)
                    downgraded = true
                }

                guard downgraded else { return nil }
                return Self.buildURLRequest(
                    for: request,
                    url: url,
                    systemPrompt: systemPrompt,
                    userMessage: userMessage,
                    capabilities: store.capabilities(for: capabilityKey)
                )
            },
            anthropic: false
        )
    }

    private static func buildURLRequest(
        for request: PolishRequest,
        url: URL,
        systemPrompt: String,
        userMessage: String,
        capabilities: EndpointAccelerationCapabilities
    ) -> URLRequest? {
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = 60
        LLMHTTP.applyExtraHeaders(request.credentials.extraHeaders, to: &urlRequest)
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        let trimmedKey = request.credentials.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedKey.isEmpty {
            urlRequest.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
        }

        var body: [String: Any] = [
            "model": request.credentials.model,
            "temperature": 0,
            "stream": true,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": userMessage],
            ],
        ]

        if capabilities.supportsStreamOptions {
            var streamOptions: [String: Any] = ["include_usage": true]
            if request.credentials.supportsStreamObfuscationOption {
                streamOptions["include_obfuscation"] = false
            }
            body["stream_options"] = streamOptions
        } else if request.credentials.supportsStreamObfuscationOption {
            body["stream_options"] = ["include_obfuscation": false]
        }

        if request.accelerationMode != .disabled {
            let tokenBudget = DynamicTokenBudget.maxOutputTokens(for: request.sourceText)
            if capabilities.supportsMaxCompletionTokens {
                body["max_completion_tokens"] = tokenBudget
            } else {
                body["max_tokens"] = tokenBudget
            }

            if capabilities.supportsPromptCacheKey {
                body["prompt_cache_key"] = "refine:\(request.style.id):\(FastLoopPrompts.version)"
            }
        }

        if request.accelerationMode.isPolishOrSyntaxFix {
            switch request.credentials.thinkingSuppressionStyle {
            case .reasoningEffortNone:
                if capabilities.supportsReasoningEffort {
                    body["reasoning_effort"] = "none"
                }
            case .enableThinkingFalse:
                if capabilities.supportsEnableThinking {
                    body["enable_thinking"] = false
                }
            case .none:
                break
            }

            if request.sourceText.count >= 120,
               request.credentials.supportsPredictedOutputsHeuristic,
               capabilities.supportsPredictedOutputs
            {
                body["prediction"] = [
                    "type": "content",
                    "content": request.sourceText,
                ]
            }
        }

        guard let data = try? LLMHTTP.jsonBody(body) else {
            return nil
        }
        urlRequest.httpBody = data
        return urlRequest
    }
}

public struct AnthropicClient: PolishStreaming, Sendable {
    private let session: URLSession
    private let capabilityStore: EndpointCapabilityStore

    public init(
        session: URLSession = PolishTransport.session,
        capabilityStore: EndpointCapabilityStore = .shared
    ) {
        self.session = session
        self.capabilityStore = capabilityStore
    }

    public func stream(_ request: PolishRequest) -> AsyncThrowingStream<PolishChunk, Error> {
        guard let url = LLMHTTP.endpoint(base: request.credentials.baseURL, path: "v1/messages") else {
            return failing(.provider(message: "Base URL 无效。"))
        }
        let composed = TabPromptComposer.compose(
            style: request.style,
            source: request.sourceText,
            targetLocaleOverride: request.targetLocale,
            voiceProfileSummary: request.voiceProfileSummary,
            intensity: request.intensity,
            protectedTerms: request.protectedTerms,
            allowsSkip: request.allowsSkip,
            richTextMode: request.richTextMode
        )
        let systemPrompt = request.systemPromptOverride ?? composed.systemPrompt
        let userMessage = request.userMessageOverride ?? composed.userMessage
        let capabilityKey = EndpointCapabilityKey(baseURL: request.credentials.baseURL, model: request.credentials.model)

        guard let initialRequest = Self.buildURLRequest(
            for: request,
            url: url,
            systemPrompt: systemPrompt,
            userMessage: userMessage,
            capabilities: capabilityStore.capabilities(for: capabilityKey)
        ) else {
            return failing(.provider(message: "请求无法编码。"))
        }

        let store = capabilityStore
        return parse(
            CancellableLineStream.make(request: initialRequest, session: session, maxFallbacks: 2) { errorBody in
                let current = store.capabilities(for: capabilityKey)
                guard current.supportsAnthropicSystemCacheControl,
                      (errorBody.contains("cache_control") || errorBody.contains("system"))
                else {
                    return nil
                }
                store.markUnsupported(.anthropicSystemCacheControl, for: capabilityKey)
                return Self.buildURLRequest(
                    for: request,
                    url: url,
                    systemPrompt: systemPrompt,
                    userMessage: userMessage,
                    capabilities: store.capabilities(for: capabilityKey)
                )
            },
            anthropic: true
        )
    }

    private static func buildURLRequest(
        for request: PolishRequest,
        url: URL,
        systemPrompt: String,
        userMessage: String,
        capabilities: EndpointAccelerationCapabilities
    ) -> URLRequest? {
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = 60
        LLMHTTP.applyExtraHeaders(request.credentials.extraHeaders, to: &urlRequest)
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        let trimmedKey = request.credentials.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedKey.isEmpty {
            urlRequest.setValue(trimmedKey, forHTTPHeaderField: "x-api-key")
        }
        urlRequest.setValue(LLMHTTP.anthropicVersion, forHTTPHeaderField: "anthropic-version")

        let maxTokens = request.accelerationMode == .disabled
            ? 4096
            : DynamicTokenBudget.maxOutputTokens(for: request.sourceText)
        let systemValue: Any
        if request.accelerationMode != .disabled, capabilities.supportsAnthropicSystemCacheControl {
            systemValue = [
                [
                    "type": "text",
                    "text": systemPrompt,
                    "cache_control": ["type": "ephemeral"],
                ],
            ]
        } else {
            systemValue = systemPrompt
        }

        let body: [String: Any] = [
            "model": request.credentials.model,
            "max_tokens": maxTokens,
            "temperature": 0,
            "stream": true,
            "system": systemValue,
            "messages": [
                ["role": "user", "content": userMessage],
            ],
        ]
        guard let data = try? LLMHTTP.jsonBody(body) else {
            return nil
        }
        urlRequest.httpBody = data
        return urlRequest
    }

    public static func make(wireProtocol: ProviderProtocol, session: URLSession = PolishTransport.session) -> any PolishStreaming {
        switch wireProtocol {
        case .openaiCompatible: OpenAICompatibleClient(session: session)
        case .anthropic: AnthropicClient(session: session)
        }
    }

    public static func make(provider: ProviderPresetID, session: URLSession = PolishTransport.session) -> any PolishStreaming {
        let wireProtocol = ProviderCatalog.preset(for: provider)?.wireProtocol ?? .openaiCompatible
        return make(wireProtocol: wireProtocol, session: session)
    }
}

private func failing(_ error: PolishFailure) -> AsyncThrowingStream<PolishChunk, Error> {
    AsyncThrowingStream { continuation in
        continuation.finish(throwing: error)
    }
}

private func parse(_ lines: AsyncThrowingStream<String, Error>, anthropic: Bool) -> AsyncThrowingStream<PolishChunk, Error> {
    AsyncThrowingStream { continuation in
        let task = Task {
            var parser = AnthropicSSEParser()
            var reasoningFilter = ReasoningTagFilter()
            var sawDelta = false
            var sawTerminal = false
            var wasTruncated = false
            do {
                for try await line in lines {
                    try Task.checkCancellation()
                    let isDoneMarker = !anthropic && line.trimmingCharacters(in: .whitespaces) == "data: [DONE]"
                    let events = anthropic ? [parser.consume(line)] : OpenAISSE.consumeAll(line)
                    for event in events {
                        switch event {
                        case .delta(let text):
                            sawDelta = true
                            let filtered = reasoningFilter.consume(text)
                            if !filtered.isEmpty {
                                continuation.yield(.delta(filtered))
                            }
                        case .usage(let usage):
                            continuation.yield(.usage(usage))
                        case .done:
                            if anthropic {
                                let remaining = reasoningFilter.finish()
                                if !remaining.isEmpty {
                                    continuation.yield(.delta(remaining))
                                }
                                if let usage = parser.latestUsage {
                                    continuation.yield(.usage(usage))
                                }
                                continuation.yield(.finished(truncated: false))
                                continuation.finish()
                                return
                            }
                            sawTerminal = true
                            if isDoneMarker {
                                let remaining = reasoningFilter.finish()
                                if !remaining.isEmpty {
                                    continuation.yield(.delta(remaining))
                                }
                                continuation.yield(.finished(truncated: wasTruncated))
                                continuation.finish()
                                return
                            }
                        case .truncated:
                            if anthropic {
                                let remaining = reasoningFilter.finish()
                                if !remaining.isEmpty {
                                    continuation.yield(.delta(remaining))
                                }
                                if let usage = parser.latestUsage {
                                    continuation.yield(.usage(usage))
                                }
                                continuation.yield(.finished(truncated: true))
                                continuation.finish()
                                return
                            }
                            sawTerminal = true
                            wasTruncated = true
                        case .failure(let message):
                            continuation.finish(throwing: PolishFailure.provider(message: String(message.prefix(200))))
                            return
                        case .malformed:
                            continuation.finish(throwing: PolishFailure.emptyOrMalformed)
                            return
                        case .ignored:
                            break
                        }
                    }
                }
                try Task.checkCancellation()
                if sawTerminal {
                    let remaining = reasoningFilter.finish()
                    if !remaining.isEmpty {
                        continuation.yield(.delta(remaining))
                    }
                    continuation.yield(.finished(truncated: wasTruncated))
                    continuation.finish()
                } else {
                    // The line stream ended without a terminal frame. Deltas before the cut mean the
                    // connection was interrupted; no deltas at all means the provider returned nothing usable.
                    continuation.finish(throwing: sawDelta ? PolishFailure.network : PolishFailure.emptyOrMalformed)
                }
            } catch {
                if PolishFailure.isCancellation(error) || Task.isCancelled {
                    continuation.finish(throwing: CancellationError())
                } else {
                    continuation.finish(throwing: PolishFailure.classify(error: error))
                }
            }
        }
        continuation.onTermination = { @Sendable _ in
            task.cancel()
        }
    }
}
