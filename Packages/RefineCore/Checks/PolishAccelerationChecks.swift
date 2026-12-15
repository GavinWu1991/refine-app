import Foundation
import RefineCore

func runPolishAccelerationChecks() async {
    await checkThinkingSuppressionAndHTTP400Fallback()
    checkPredictedOutputsPromptCachingAndBudget()
    await checkAnthropicSystemCacheControlAndFallback()
    checkProtectedSpansInAcceleratedRequests()
    checkInMemorySessionResultCache()
    await checkParagraphChunkSplitterAndParallelClient()
}

private func checkThinkingSuppressionAndHTTP400Fallback() async {
    final class StubProtocol: URLProtocol {
        nonisolated(unsafe) static var capturedBodies: [[String: Any]] = []
        nonisolated(unsafe) static var rejectUnknownParamsOnce = true

        override class func canInit(with request: URLRequest) -> Bool {
            request.url?.scheme == "accel-openai"
        }

        override class func canonicalRequest(for request: URLRequest) -> URLRequest {
            request
        }

        override func startLoading() {
            let body = decodeBody(request) ?? [:]
            Self.capturedBodies.append(body)

            if Self.rejectUnknownParamsOnce, body["enable_thinking"] != nil {
                Self.rejectUnknownParamsOnce = false
                let response = HTTPURLResponse(
                    url: request.url!,
                    statusCode: 400,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "application/json"]
                )!
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                let errorPayload = #"{"error":{"message":"unknown parameter enable_thinking"}}"#
                client?.urlProtocol(self, didLoad: Data(errorPayload.utf8))
                client?.urlProtocolDidFinishLoading(self)
                return
            }

            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "text/event-stream"]
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            let sse = """
            data: {"choices":[{"delta":{"content":"Polished ok"}}]}

            data: {"choices":[{"finish_reason":"stop"}]}

            data: [DONE]

            """
            client?.urlProtocol(self, didLoad: Data(sse.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }

        override func stopLoading() {}
    }

    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [StubProtocol.self]
    let session = URLSession(configuration: config)
    let store = EndpointCapabilityStore()
    let client = OpenAICompatibleClient(session: session, capabilityStore: store)

    StubProtocol.capturedBodies = []
    StubProtocol.rejectUnknownParamsOnce = true

    let dashscopeCreds = LLMCredentials(
        provider: .dashscope,
        wireProtocol: .openaiCompatible,
        apiKey: "test-key",
        baseURL: URL(string: "accel-openai://dashscope.example/v1")!,
        model: "qwen3-plus"
    )
    let req1 = PolishRequest(
        sourceText: "Please fix this quick message.",
        tone: .technical,
        targetLocale: nil,
        accelerationMode: .polish,
        credentials: dashscopeCreds
    )

    var output1 = ""
    do {
        for try await chunk in client.stream(req1) {
            if case .delta(let text) = chunk { output1.append(text) }
        }
    } catch {
        expect(false, "first request with 400 fallback should succeed, got \(error)")
    }
    expect(output1 == "Polished ok", "HTTP 400 fallback recovers output")
    expect(StubProtocol.capturedBodies.count == 2, "first call retried once after 400")
    expect(StubProtocol.capturedBodies[0]["enable_thinking"] as? Bool == false, "initial request sets enable_thinking=false")
    expect(StubProtocol.capturedBodies[1]["enable_thinking"] == nil, "fallback request strips enable_thinking")

    // Second request to same endpoint+model skips enable_thinking immediately without 400.
    var output2 = ""
    do {
        for try await chunk in client.stream(req1) {
            if case .delta(let text) = chunk { output2.append(text) }
        }
    } catch {
        expect(false, "second request should succeed directly, got \(error)")
    }
    expect(output2 == "Polished ok", "second request succeeds")
    expect(StubProtocol.capturedBodies.count == 3, "second request did not trigger another 400 retry")
    expect(StubProtocol.capturedBodies[2]["enable_thinking"] == nil, "capability store remembered enable_thinking=false unsupported")

    // OpenAI reasoning model sets reasoning_effort = "none" for .syntaxFix, omitted for .disabled
    StubProtocol.capturedBodies = []
    StubProtocol.rejectUnknownParamsOnce = false
    let oaiCreds = LLMCredentials(
        provider: .openai,
        wireProtocol: .openaiCompatible,
        apiKey: "test-key",
        baseURL: URL(string: "accel-openai://api.openai.example/v1")!,
        model: "gpt-5-mini"
    )
    let syntaxReq = PolishRequest(
        sourceText: "He go to school yesterday.",
        tone: .technical,
        targetLocale: nil,
        accelerationMode: .syntaxFix,
        credentials: oaiCreds
    )
    _ = try? await collectChunks(client.stream(syntaxReq))
    expect(StubProtocol.capturedBodies.last?["reasoning_effort"] as? String == "none", "syntaxFix suppresses reasoning_effort")

    let disabledReq = PolishRequest(
        sourceText: "He go to school yesterday.",
        tone: .technical,
        targetLocale: nil,
        accelerationMode: .disabled,
        credentials: oaiCreds
    )
    _ = try? await collectChunks(client.stream(disabledReq))
    expect(StubProtocol.capturedBodies.last?["reasoning_effort"] == nil, "disabled mode omits reasoning_effort")

    session.invalidateAndCancel()
}

private func checkPredictedOutputsPromptCachingAndBudget() {
    expect(DynamicTokenBudget.maxOutputTokens(for: "hi") == 256, "minimum token budget is 256")
    let medium = String(repeating: "word ", count: 200) // ~1000 chars
    let mediumBudget = DynamicTokenBudget.maxOutputTokens(for: medium)
    expect(mediumBudget > 256 && mediumBudget <= 8192, "medium budget scales dynamically: \(mediumBudget)")
    let huge = String(repeating: "word ", count: 5000)
    expect(DynamicTokenBudget.maxOutputTokens(for: huge) == 8192, "maximum token budget is capped at 8192")

    // Check gating via StubProtocol
    final class CaptureProtocol: URLProtocol {
        nonisolated(unsafe) static var lastBody: [String: Any]?

        override class func canInit(with request: URLRequest) -> Bool {
            request.url?.scheme == "accel-gate"
        }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            Self.lastBody = decodeBody(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "text/event-stream"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            let sse = "data: {\"choices\":[{\"delta\":{\"content\":\"ok\"}}]}\n\ndata: {\"choices\":[{\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n"
            client?.urlProtocol(self, didLoad: Data(sse.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
        override func stopLoading() {}
    }

    let sem = DispatchSemaphore(value: 0)
    Task {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CaptureProtocol.self]
        let session = URLSession(configuration: config)
        let client = OpenAICompatibleClient(session: session, capabilityStore: EndpointCapabilityStore())
        let creds = LLMCredentials(
            provider: .openai,
            wireProtocol: .openaiCompatible,
            apiKey: "k",
            baseURL: URL(string: "accel-gate://api.openai.com/v1")!,
            model: "gpt-4o-mini"
        )
        let longDraft = String(repeating: "Please refine this sentence for clarity. ", count: 5) // > 120 chars
        _ = try? await collectChunks(client.stream(PolishRequest(sourceText: longDraft, tone: .casual, targetLocale: nil, accelerationMode: .polish, credentials: creds)))
        let prediction = CaptureProtocol.lastBody?["prediction"] as? [String: Any]
        expect(prediction?["type"] as? String == "content", "polish >=120 chars enables prediction")
        expect(CaptureProtocol.lastBody?["prompt_cache_key"] as? String != nil, "polish attaches prompt_cache_key")

        _ = try? await collectChunks(client.stream(PolishRequest(sourceText: longDraft, tone: .casual, targetLocale: "zh-Hans", accelerationMode: .translation, credentials: creds)))
        expect(CaptureProtocol.lastBody?["prediction"] == nil, "translation excludes prediction")

        _ = try? await collectChunks(client.stream(PolishRequest(sourceText: "Short text.", tone: .casual, targetLocale: nil, accelerationMode: .polish, credentials: creds)))
        expect(CaptureProtocol.lastBody?["prediction"] == nil, "short draft <120 chars excludes prediction")

        session.invalidateAndCancel()
        sem.signal()
    }
    sem.wait()
}

private func checkAnthropicSystemCacheControlAndFallback() async {
    final class AnthropicStubProtocol: URLProtocol {
        nonisolated(unsafe) static var capturedBodies: [[String: Any]] = []
        nonisolated(unsafe) static var rejectCacheControlOnce = true

        override class func canInit(with request: URLRequest) -> Bool {
            request.url?.scheme == "accel-anthropic"
        }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            let body = decodeBody(request) ?? [:]
            Self.capturedBodies.append(body)

            if Self.rejectCacheControlOnce, body["system"] is [[String: Any]] {
                Self.rejectCacheControlOnce = false
                let response = HTTPURLResponse(url: request.url!, statusCode: 400, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: Data(#"{"error":{"message":"cache_control is not supported"}}"#.utf8))
                client?.urlProtocolDidFinishLoading(self)
                return
            }

            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "text/event-stream"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            let sse = """
            event: content_block_delta
            data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"Anthropic ok"}}

            event: message_stop
            data: {"type":"message_stop"}

            """
            client?.urlProtocol(self, didLoad: Data(sse.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
        override func stopLoading() {}
    }

    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [AnthropicStubProtocol.self]
    let session = URLSession(configuration: config)
    let store = EndpointCapabilityStore()
    let client = AnthropicClient(session: session, capabilityStore: store)
    let creds = LLMCredentials(
        provider: .anthropic,
        wireProtocol: .anthropic,
        apiKey: "ant-k",
        baseURL: URL(string: "accel-anthropic://api.anthropic.example")!,
        model: "claude-sonnet-4-5"
    )
    let req = PolishRequest(sourceText: "Polish this short sentence.", tone: .formal, targetLocale: nil, accelerationMode: .polish, credentials: creds)
    let chunks = try? await collectChunks(client.stream(req))
    let joined = (chunks ?? []).compactMap { if case .delta(let s) = $0 { return s }; return nil }.joined()
    expect(joined == "Anthropic ok", "Anthropic fallback returns output")
    expect(AnthropicStubProtocol.capturedBodies.count == 2, "Anthropic retries once when cache_control rejected")
    expect(AnthropicStubProtocol.capturedBodies[0]["system"] is [[String: Any]], "Anthropic sends system array with cache_control initially")
    expect(AnthropicStubProtocol.capturedBodies[1]["system"] is String, "Anthropic falls back to string system")
    expect(AnthropicStubProtocol.capturedBodies[1]["thinking"] == nil, "Anthropic omits thinking in Fast Loop")

    session.invalidateAndCancel()
}

private func checkProtectedSpansInAcceleratedRequests() {
    let draft = "Check {{SECRET_API_KEY_1}}, https://refine.gavwu.top/docs, @alice, PROJ-123, and `snake_case_id`."
    let composed = TabPromptComposer.compose(style: .builtInTechnical, source: draft)
    expect(composed.userMessage.contains("{{SECRET_API_KEY_1}}"), "user message preserves redaction placeholder")
    expect(composed.userMessage.contains("https://refine.gavwu.top/docs"), "user message preserves URL")
    expect(composed.userMessage.contains("PROJ-123"), "user message preserves ticket key")
    expect(composed.userMessage.contains("`snake_case_id`"), "user message preserves code identifier")
}

private func checkInMemorySessionResultCache() {
    final class ClockBox: @unchecked Sendable {
        var now = Date(timeIntervalSince1970: 1_000)
    }
    let clock = ClockBox()
    let cache = PolishResultCache(capacity: 2, ttl: 600) { clock.now }
    let creds = LLMCredentials(
        provider: .openai,
        wireProtocol: .openaiCompatible,
        apiKey: "k",
        baseURL: URL(string: "https://api.openai.com/v1")!,
        model: "gpt-4o-mini"
    )
    let reqA = PolishRequest(sourceText: "Draft A", tone: .casual, targetLocale: nil, accelerationMode: .polish, credentials: creds)
    let reqB = PolishRequest(sourceText: "Draft B", tone: .casual, targetLocale: nil, accelerationMode: .polish, credentials: creds)
    let reqC = PolishRequest(sourceText: "Draft C", tone: .casual, targetLocale: nil, accelerationMode: .polish, credentials: creds)

    let keyA = PolishCacheKey(request: reqA)
    let keyB = PolishCacheKey(request: reqB)
    let keyC = PolishCacheKey(request: reqC)

    cache.set("Out A", for: keyA)
    clock.now = clock.now.addingTimeInterval(1)
    cache.set("Out B", for: keyB)
    clock.now = clock.now.addingTimeInterval(1)
    expect(cache.get(keyA)?.text == "Out A", "cache hits Draft A") // refreshes A's lastAccessedAt
    clock.now = clock.now.addingTimeInterval(1)
    cache.set("Out C", for: keyC) // evicts B (LRU)

    expect(cache.count == 2, "cache enforces capacity 2")
    expect(cache.get(keyB) == nil, "LRU entry B evicted")
    expect(cache.get(keyA)?.text == "Out A", "recently accessed A retained")

    // Punctuation sensitivity
    let reqAPunct = PolishRequest(sourceText: "Draft A!", tone: .casual, targetLocale: nil, accelerationMode: .polish, credentials: creds)
    expect(cache.get(PolishCacheKey(request: reqAPunct)) == nil, "punctuation change misses cache")

    // TTL expiration
    clock.now = clock.now.addingTimeInterval(601)
    expect(cache.get(keyA) == nil, "expired entry returns nil")

    // invalidateAll
    cache.set("Out C2", for: keyC)
    expect(cache.count == 1, "cache holds 1 item before invalidateAll")
    cache.invalidateAll()
    expect(cache.count == 0, "invalidateAll clears cache")
}

private func checkParagraphChunkSplitterAndParallelClient() async {
    let p1 = String(repeating: "First paragraph sentence. ", count: 16)
    let codeBlock = "```swift\nlet a = 1\n\nlet b = 2\n```"
    let p2 = String(repeating: "Second paragraph sentence. ", count: 16)
    let p3 = String(repeating: "Third paragraph sentence. ", count: 16)
    let longMulti = [p1, codeBlock, p2, p3].joined(separator: "\n\n")

    let plan = ParagraphChunkSplitter.plan(for: longMulti, allowsSkip: false)
    expect(plan != nil, "long multi-paragraph draft produces chunk plan")
    expect((plan?.chunks.count ?? 0) >= 2 && (plan?.chunks.count ?? 0) <= 4, "chunk count bounded 2...4")
    expect(plan?.chunks.contains(where: { $0.text.contains("let a = 1\n\nlet b = 2") }) == true, "fenced code block with blank line is never split")

    let singleParagraph = String(repeating: "Single paragraph without breaks. ", count: 40)
    expect(ParagraphChunkSplitter.plan(for: singleParagraph, allowsSkip: false) == nil, "single long paragraph falls back to single stream")
    expect(ParagraphChunkSplitter.plan(for: longMulti, allowsSkip: true) == nil, "allowsSkip falls back to single stream")

    // ParallelChunkedPolishClient ordered emission even when chunk 1 finishes before chunk 0
    struct MockChunkClient: PolishStreaming {
        func stream(_ request: PolishRequest) -> AsyncThrowingStream<PolishChunk, Error> {
            AsyncThrowingStream { continuation in
                let task = Task {
                    if request.sourceText.contains("First") {
                        try? await Task.sleep(for: .milliseconds(60))
                        continuation.yield(.delta("FIRST_OUT"))
                    } else {
                        try? await Task.sleep(for: .milliseconds(5))
                        continuation.yield(.delta("SECOND_OUT"))
                    }
                    continuation.yield(.usage(LLMTokenUsage(promptTokens: 10, completionTokens: 5, totalTokens: 15, cachedTokens: nil, reasoningTokens: nil, source: .providerReported)))
                    continuation.yield(.finished(truncated: false))
                    continuation.finish()
                }
                continuation.onTermination = { @Sendable _ in task.cancel() }
            }
        }
    }

    let parallelClient = ParallelChunkedPolishClient(base: MockChunkClient(), minLength: 20, maxChunks: 4, maxConcurrency: 3)
    let creds = LLMCredentials(
        provider: .openai,
        wireProtocol: .openaiCompatible,
        apiKey: "k",
        baseURL: URL(string: "https://api.openai.com/v1")!,
        model: "gpt-4o-mini"
    )
    let twoChunkText = "First chunk text.\n\nSecond chunk text."
    let chunks = try? await collectChunks(parallelClient.stream(PolishRequest(sourceText: twoChunkText, tone: .technical, targetLocale: nil, accelerationMode: .polish, credentials: creds)))
    let joined = (chunks ?? []).compactMap { if case .delta(let s) = $0 { return s }; return nil }.joined()
    expect(joined == "FIRST_OUT\n\nSECOND_OUT", "parallel chunks emit strictly in original paragraph order")
    let usage = (chunks ?? []).compactMap { if case .usage(let u) = $0 { return u }; return nil }.last
    expect(usage?.totalTokens == 30, "parallel chunks aggregate token usage")
}

private func collectChunks(_ stream: AsyncThrowingStream<PolishChunk, Error>) async throws -> [PolishChunk] {
    var result: [PolishChunk] = []
    for try await chunk in stream {
        result.append(chunk)
    }
    return result
}

private func decodeBody(_ request: URLRequest) -> [String: Any]? {
    let data: Data?
    if let body = request.httpBody {
        data = body
    } else if let stream = request.httpBodyStream {
        stream.open()
        defer { stream.close() }
        var buffer = Data()
        var temp = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let read = stream.read(&temp, maxLength: temp.count)
            if read <= 0 { break }
            buffer.append(temp, count: read)
        }
        data = buffer
    } else {
        data = nil
    }
    guard let data else { return nil }
    return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
}
