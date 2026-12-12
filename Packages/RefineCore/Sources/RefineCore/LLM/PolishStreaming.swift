import Foundation

public struct PolishRequest: Sendable {
    public var sourceText: String
    public var style: PolishStyle
    public var targetLocale: String?
    public var voiceProfileSummary: String?
    public var allowsSkip: Bool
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
        systemPromptOverride: String? = nil,
        userMessageOverride: String? = nil,
        credentials: LLMCredentials
    ) {
        self.sourceText = sourceText
        self.style = style
        self.targetLocale = targetLocale
        self.voiceProfileSummary = voiceProfileSummary
        self.allowsSkip = allowsSkip
        self.systemPromptOverride = systemPromptOverride
        self.userMessageOverride = userMessageOverride
        self.credentials = credentials
    }

    public init(
        sourceText: String,
        tone: TonePreset,
        targetLocale: String?,
        voiceProfileSummary: String? = nil,
        credentials: LLMCredentials
    ) {
        self.init(
            sourceText: sourceText,
            style: PolishStyle.builtIn(for: tone),
            targetLocale: targetLocale,
            voiceProfileSummary: voiceProfileSummary,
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

    public init(session: URLSession = PolishTransport.session) {
        self.session = session
    }

    public func stream(_ request: PolishRequest) -> AsyncThrowingStream<PolishChunk, Error> {
        guard let url = LLMHTTP.endpoint(base: request.credentials.baseURL, path: "chat/completions") else {
            return failing(.provider(message: "Base URL 无效。"))
        }
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = 60
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        let trimmedKey = request.credentials.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedKey.isEmpty {
            urlRequest.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
        }
        let composed = TabPromptComposer.compose(
            style: request.style,
            source: request.sourceText,
            targetLocaleOverride: request.targetLocale,
            voiceProfileSummary: request.voiceProfileSummary,
            allowsSkip: request.allowsSkip
        )
        let systemPrompt = request.systemPromptOverride ?? composed.systemPrompt
        let userMessage = request.userMessageOverride ?? composed.userMessage
        var streamOptions: [String: Any] = ["include_usage": true]
        if request.credentials.supportsStreamObfuscationOption {
            streamOptions["include_obfuscation"] = false
        }
        var body: [String: Any] = [
            "model": request.credentials.model,
            "temperature": 0,
            "stream": true,
            "stream_options": streamOptions,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": userMessage],
            ],
        ]
        guard let data = try? LLMHTTP.jsonBody(body) else {
            return failing(.provider(message: "请求无法编码。"))
        }
        urlRequest.httpBody = data

        var fallbackURLRequest = urlRequest
        if request.credentials.supportsStreamObfuscationOption {
            body["stream_options"] = ["include_obfuscation": false]
        } else {
            body.removeValue(forKey: "stream_options")
        }
        if let fallbackData = try? LLMHTTP.jsonBody(body) {
            fallbackURLRequest.httpBody = fallbackData
        }

        return parse(
            CancellableLineStream.make(request: urlRequest, fallbackRequest: fallbackURLRequest, session: session),
            anthropic: false
        )
    }
}

public struct AnthropicClient: PolishStreaming, Sendable {
    private let session: URLSession

    public init(session: URLSession = PolishTransport.session) {
        self.session = session
    }

    public func stream(_ request: PolishRequest) -> AsyncThrowingStream<PolishChunk, Error> {
        guard let url = LLMHTTP.endpoint(base: request.credentials.baseURL, path: "v1/messages") else {
            return failing(.provider(message: "Base URL 无效。"))
        }
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = 60
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        urlRequest.setValue(request.credentials.apiKey, forHTTPHeaderField: "x-api-key")
        urlRequest.setValue(LLMHTTP.anthropicVersion, forHTTPHeaderField: "anthropic-version")
        let composed = TabPromptComposer.compose(
            style: request.style,
            source: request.sourceText,
            targetLocaleOverride: request.targetLocale,
            voiceProfileSummary: request.voiceProfileSummary,
            allowsSkip: request.allowsSkip
        )
        let systemPrompt = request.systemPromptOverride ?? composed.systemPrompt
        let userMessage = request.userMessageOverride ?? composed.userMessage
        let body: [String: Any] = [
            "model": request.credentials.model,
            "max_tokens": 4096,
            "temperature": 0,
            "stream": true,
            "system": systemPrompt,
            "messages": [
                ["role": "user", "content": userMessage],
            ],
        ]
        guard let data = try? LLMHTTP.jsonBody(body) else {
            return failing(.provider(message: "请求无法编码。"))
        }
        urlRequest.httpBody = data
        return parse(CancellableLineStream.make(request: urlRequest, session: session), anthropic: true)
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
                            continuation.yield(.delta(text))
                        case .usage(let usage):
                            continuation.yield(.usage(usage))
                        case .done:
                            if anthropic {
                                if let usage = parser.latestUsage {
                                    continuation.yield(.usage(usage))
                                }
                                continuation.yield(.finished(truncated: false))
                                continuation.finish()
                                return
                            }
                            sawTerminal = true
                            if isDoneMarker {
                                continuation.yield(.finished(truncated: wasTruncated))
                                continuation.finish()
                                return
                            }
                        case .truncated:
                            if anthropic {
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
