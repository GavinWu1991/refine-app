import Foundation

public struct PolishRequest: Sendable {
    public var sourceText: String
    public var tone: TonePreset
    public var targetLocale: String?
    public var credentials: LLMCredentials

    public init(sourceText: String, tone: TonePreset, targetLocale: String?, credentials: LLMCredentials) {
        self.sourceText = sourceText
        self.tone = tone
        self.targetLocale = targetLocale
        self.credentials = credentials
    }
}

public protocol PolishStreaming: Sendable {
    func stream(_ request: PolishRequest) -> AsyncThrowingStream<String, Error>
}

public struct OpenAICompatibleClient: PolishStreaming, Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func stream(_ request: PolishRequest) -> AsyncThrowingStream<String, Error> {
        guard let url = LLMHTTP.endpoint(base: request.credentials.baseURL, path: "chat/completions") else {
            return failing(LLMError.invalidURL)
        }
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = 60
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        urlRequest.setValue("Bearer \(request.credentials.apiKey)", forHTTPHeaderField: "Authorization")
        let body: [String: Any] = [
            "model": request.credentials.model,
            "temperature": 0,
            "stream": true,
            "stream_options": ["include_obfuscation": false],
            "messages": [
                ["role": "system", "content": FastLoopPrompts.system],
                ["role": "user", "content": FastLoopPrompts.userMessage(
                    source: request.sourceText,
                    tone: request.tone,
                    targetLocale: request.targetLocale
                )],
            ],
        ]
        guard let data = try? LLMHTTP.jsonBody(body) else {
            return failing(LLMError.invalidResponse)
        }
        urlRequest.httpBody = data
        return parse(CancellableLineStream.make(request: urlRequest, session: session), anthropic: false)
    }
}

public struct AnthropicClient: PolishStreaming, Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func stream(_ request: PolishRequest) -> AsyncThrowingStream<String, Error> {
        guard let url = LLMHTTP.endpoint(base: request.credentials.baseURL, path: "v1/messages") else {
            return failing(LLMError.invalidURL)
        }
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = 60
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        urlRequest.setValue(request.credentials.apiKey, forHTTPHeaderField: "x-api-key")
        urlRequest.setValue(LLMHTTP.anthropicVersion, forHTTPHeaderField: "anthropic-version")
        let body: [String: Any] = [
            "model": request.credentials.model,
            "max_tokens": 1024,
            "temperature": 0,
            "stream": true,
            "system": FastLoopPrompts.system,
            "messages": [
                ["role": "user", "content": FastLoopPrompts.userMessage(
                    source: request.sourceText,
                    tone: request.tone,
                    targetLocale: request.targetLocale
                )],
            ],
        ]
        guard let data = try? LLMHTTP.jsonBody(body) else {
            return failing(LLMError.invalidResponse)
        }
        urlRequest.httpBody = data
        return parse(CancellableLineStream.make(request: urlRequest, session: session), anthropic: true)
    }

    public static func make(provider: ModelProvider, session: URLSession = .shared) -> any PolishStreaming {
        switch provider {
        case .openai: OpenAICompatibleClient(session: session)
        case .anthropic: AnthropicClient(session: session)
        }
    }
}

private func failing(_ error: LLMError) -> AsyncThrowingStream<String, Error> {
    AsyncThrowingStream { continuation in
        continuation.finish(throwing: error)
    }
}

private func parse(_ lines: AsyncThrowingStream<String, Error>, anthropic: Bool) -> AsyncThrowingStream<String, Error> {
    AsyncThrowingStream { continuation in
        let task = Task {
            var parser = AnthropicSSEParser()
            do {
                for try await line in lines {
                    try Task.checkCancellation()
                    let event = anthropic ? parser.consume(line) : OpenAISSE.consume(line)
                    switch event {
                    case .delta(let text):
                        continuation.yield(text)
                    case .done:
                        continuation.finish()
                        return
                    case .truncated:
                        continuation.finish(throwing: LLMError.truncated)
                        return
                    case .failure(let message):
                        continuation.finish(throwing: LLMError.http(status: 200, body: message))
                        return
                    case .ignored:
                        break
                    }
                }
                continuation.finish()
            } catch is CancellationError {
                continuation.finish(throwing: CancellationError())
            } catch {
                continuation.finish(throwing: error)
            }
        }
        continuation.onTermination = { @Sendable _ in
            task.cancel()
        }
    }
}
