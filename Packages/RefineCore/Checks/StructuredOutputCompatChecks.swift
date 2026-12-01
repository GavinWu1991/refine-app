import Foundation
import RefineCore

private enum CompatStubReply: Sendable {
    case http(status: Int, body: String)
    case error(URLError.Code)
}

private final class CompatStubState: @unchecked Sendable {
    private let lock = NSLock()
    private var replies: [CompatStubReply] = []
    private(set) var bodies: [String] = []

    var requestCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return bodies.count
    }

    func configure(_ newReplies: [CompatStubReply]) {
        lock.lock()
        defer { lock.unlock() }
        replies = newReplies
        bodies = []
    }

    func next(body: String) -> CompatStubReply {
        lock.lock()
        defer { lock.unlock() }
        bodies.append(body)
        if replies.isEmpty {
            return .error(.badServerResponse)
        }
        return replies.removeFirst()
    }
}

private final class CompatStubProtocol: URLProtocol {
    static let state = CompatStubState()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let bodyData = readStream(request.httpBodyStream) ?? request.httpBody ?? Data()
        let body = String(data: bodyData, encoding: .utf8) ?? ""
        switch Self.state.next(body: body) {
        case .http(let status, let text):
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: status,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(text.utf8))
            client?.urlProtocolDidFinishLoading(self)
        case .error(let code):
            client?.urlProtocol(self, didFailWithError: URLError(code))
        }
    }

    override func stopLoading() {}

    private func readStream(_ stream: InputStream?) -> Data? {
        guard let stream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 1024)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return data
    }
}

private func makeCompatSession() -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [CompatStubProtocol.self]
    return URLSession(configuration: config)
}

private func openAIReply(content: String, finishReason: String = "stop", refusalJSON: String = "null") -> String {
    let contentJSON = String(data: try! JSONEncoder().encode(content), encoding: .utf8)!
    return #"{"choices":[{"index":0,"message":{"role":"assistant","content":\#(contentJSON),"refusal":\#(refusalJSON)},"finish_reason":"\#(finishReason)"}]}"#
}

private func anthropicReply(content: String, stopReason: String = "end_turn") -> String {
    let contentJSON = String(data: try! JSONEncoder().encode(content), encoding: .utf8)!
    return #"{"content":[{"type":"text","text":\#(contentJSON)}],"stop_reason":"\#(stopReason)"}"#
}

func runStructuredOutputCompatChecks() async {
    capabilityKeyNormalizationAndCodable()
    errorClassifierTruthTable()
    await us1AutoLearningCacheHitAndTTLExpiration()
    await us2ExplicitModesResetAndAnthropicIsolation()
    await us3ErrorBoundariesDoubleUnsupportedAndCancellation()
}

private func capabilityKeyNormalizationAndCodable() {
    let k1 = StructuredOutputCapabilityKey(
        baseURL: URL(string: "HTTPS://API.DeepSeek.com:443/v1/?x=1#frag")!,
        model: " deepseek-chat "
    )
    let k2 = StructuredOutputCapabilityKey(
        baseURL: URL(string: "https://api.deepseek.com/v1")!,
        model: "deepseek-chat"
    )
    expect(k1 == k2, "capability key normalizes scheme/host/default-port/trailing-slash/query")
    expect(k1.storageKey == "https://api.deepseek.com/v1#deepseek-chat", "canonical storageKey format")

    let http80 = StructuredOutputCapabilityKey(
        baseURL: URL(string: "http://localhost:80/v1/")!,
        model: "qwen2.5:1.5b"
    )
    expect(http80.storageKey == "http://localhost/v1#qwen2.5:1.5b", "strips http port 80")

    let customPort = StructuredOutputCapabilityKey(
        baseURL: URL(string: "http://127.0.0.1:11434/v1/")!,
        model: "qwen2.5:1.5b"
    )
    let otherModel = StructuredOutputCapabilityKey(
        baseURL: URL(string: "http://127.0.0.1:11434/v1")!,
        model: "llama3.2:3b"
    )
    expect(customPort.storageKey == "http://127.0.0.1:11434/v1#qwen2.5:1.5b", "preserves non-default port")
    expect(customPort != otherModel, "isolates distinct models on same endpoint")

    let entry = StructuredOutputCapabilityEntry(
        key: k1,
        capability: .jsonObjectOnly,
        recordedAt: Date(timeIntervalSince1970: 1_700_000_000),
        expiresAt: Date(timeIntervalSince1970: 1_700_000_000 + StructuredOutputCapabilityPolicy.defaultTTL)
    )
    let encoded = try! JSONEncoder().encode([k1.storageKey: entry])
    let decoded = try! JSONDecoder().decode([String: StructuredOutputCapabilityEntry].self, from: encoded)
    expect(decoded[k1.storageKey] == entry, "capability entry Codable round-trip")
}

private func errorClassifierTruthTable() {
    expect(
        StructuredOutputErrorClassifier.classifyOpenAIError(
            statusCode: 400,
            bodyText: #"{"error":{"message":"Failed to deserialize the JSON body into the target type: response_format: unknown variant `json_schema`"}}"#,
            usedJSONSchema: true
        ) == .unsupportedJSONSchema,
        "DeepSeek 400 unknown variant json_schema"
    )
    expect(
        StructuredOutputErrorClassifier.classifyOpenAIError(
            statusCode: 400,
            bodyText: #"{"error":{"message":"json_schema is not supported for this model"}}"#,
            usedJSONSchema: true
        ) == .unsupportedJSONSchema,
        "Gateway 400 json_schema not supported"
    )
    expect(
        StructuredOutputErrorClassifier.classifyOpenAIError(
            statusCode: 422,
            bodyText: #"{"detail":"response_format.type must be one of ['text', 'json_object']"}"#,
            usedJSONSchema: true
        ) == .unsupportedJSONSchema,
        "Pydantic/FastAPI 422 response_format.type must be one of"
    )
    expect(
        StructuredOutputErrorClassifier.classifyOpenAIError(
            statusCode: 400,
            bodyText: #"{"error":{"message":"Structured outputs are unavailable for this deployment"}}"#,
            usedJSONSchema: true
        ) == .unsupportedJSONSchema,
        "Deployment structured outputs unavailable"
    )
    expect(
        StructuredOutputErrorClassifier.classifyOpenAIError(
            statusCode: 400,
            bodyText: #"{"error":{"message":"bad schema"}}"#,
            usedJSONSchema: true
        ) == .clientContractError,
        "bad schema stays clientContractError"
    )
    expect(
        StructuredOutputErrorClassifier.classifyOpenAIError(
            statusCode: 400,
            bodyText: #"{"error":{"message":"Invalid schema for response_format 'refine_knowledge_extraction': In context=(), 'additionalProperties' is required to be supplied and to be false."}}"#,
            usedJSONSchema: true
        ) == .clientContractError,
        "additionalProperties defect stays clientContractError"
    )
    expect(
        StructuredOutputErrorClassifier.classifyOpenAIError(
            statusCode: 400,
            bodyText: #"{"error":{"message":"Invalid API key provided"}}"#,
            usedJSONSchema: true
        ) == .clientContractError,
        "auth error stays clientContractError"
    )
    expect(
        StructuredOutputErrorClassifier.classifyOpenAIError(
            statusCode: 400,
            bodyText: #"{"error":{"message":"insufficient_quota for response_format json_schema"}}"#,
            usedJSONSchema: true
        ) == .clientContractError,
        "quota error excluded even when mentioning json_schema"
    )
    expect(
        StructuredOutputErrorClassifier.classifyOpenAIError(
            statusCode: 400,
            bodyText: #"{"error":{"message":"model_not_found"}}"#,
            usedJSONSchema: true
        ) == .clientContractError,
        "model_not_found stays clientContractError"
    )
    expect(
        StructuredOutputErrorClassifier.classifyOpenAIError(
            statusCode: 400,
            bodyText: #"{"error":{"message":"maximum context length exceeded"}}"#,
            usedJSONSchema: true
        ) == .clientContractError,
        "context length stays clientContractError"
    )
    expect(
        StructuredOutputErrorClassifier.classifyOpenAIError(
            statusCode: 400,
            bodyText: #"{"error":{"message":"json_object is not supported"}}"#,
            usedJSONSchema: false
        ) == .clientContractError,
        "usedJSONSchema=false never classified as unsupportedJSONSchema"
    )
}

private final class MutableClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(_ initial: Date) {
        self.current = initial
    }

    var now: Date {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    func advance(by interval: TimeInterval) {
        lock.lock()
        defer { lock.unlock() }
        current = current.addingTimeInterval(interval)
    }
}

private func us1AutoLearningCacheHitAndTTLExpiration() async {
    let validPayload = #"{"schema_version":"1","knowledge_points":[{"kind":"term","title":"API","source_span":"","preferred_text":"API","rationale":"","confidence":0.9}]}"#
    let repairedPayload = #"{"schema_version":"1","knowledge_points":[{"kind":"term","title":"Repaired","source_span":"","preferred_text":"API","rationale":"","confidence":0.95}]}"#
    let session = makeCompatSession()
    let cache = InMemoryStructuredOutputCapabilityCache()

    let clock = MutableClock(Date(timeIntervalSince1970: 1_700_000_000))
    let client = SlowLoopClient(session: session, capabilityCache: cache, now: { clock.now })

    let baseURL = URL(string: "https://relay.example.com/v1")!
    let relayCreds = LLMCredentials(
        provider: .openrouter,
        apiKey: "key",
        baseURL: baseURL,
        model: "deepseek/deepseek-chat",
        structuredOutputMode: .auto
    )

    // 1. First extraction: json_schema rejected -> falls back to json_object -> learns .jsonObjectOnly
    CompatStubProtocol.state.configure([
        .http(status: 400, body: #"{"error":{"message":"response_format: unknown variant `json_schema`"}}"#),
        .http(status: 200, body: openAIReply(content: validPayload)),
    ])
    do {
        let pts = try await client.extract(source: "hi", polished: "hello", credentials: relayCreds)
        expect(pts.count == 1 && CompatStubProtocol.state.requestCount == 2, "US1 first extraction falls back in 2 requests")
        let key = StructuredOutputCapabilityKey(baseURL: URL(string: "HTTPS://RELAY.EXAMPLE.COM/v1/")!, model: "deepseek/deepseek-chat")
        expect(cache.entry(for: key, now: clock.now)?.capability == .jsonObjectOnly, "US1 learns jsonObjectOnly")
    } catch {
        expect(false, "US1 first extraction threw \(error)")
    }

    // 2. Second extraction: directly hits json_object on round 1, preserves round 2 for truncation repair
    CompatStubProtocol.state.configure([
        .http(status: 200, body: openAIReply(content: validPayload, finishReason: "length")),
        .http(status: 200, body: openAIReply(content: repairedPayload, finishReason: "stop")),
    ])
    do {
        let pts = try await client.extract(source: "hi", polished: "hello", credentials: relayCreds)
        expect(pts.count == 1 && pts[0].title == "Repaired", "US1 second extraction repairs in round 2")
        expect(CompatStubProtocol.state.requestCount == 2, "US1 second extraction uses 2 requests")
        expect((CompatStubProtocol.state.bodies.first ?? "").contains("json_object"), "US1 round 1 hits cached json_object")
        expect(!(CompatStubProtocol.state.bodies.first ?? "").contains("refine_knowledge_extraction"), "US1 round 1 skips json_schema")
    } catch {
        expect(false, "US1 second extraction threw \(error)")
    }

    // 3. Different model on same endpoint stays isolated and caches .strictJsonSchema
    let strictModelCreds = LLMCredentials(
        provider: .openrouter,
        apiKey: "key",
        baseURL: baseURL,
        model: "openai/gpt-4o",
        structuredOutputMode: .auto
    )
    CompatStubProtocol.state.configure([
        .http(status: 200, body: openAIReply(content: validPayload)),
    ])
    do {
        _ = try await client.extract(source: "hi", polished: "hello", credentials: strictModelCreds)
        expect((CompatStubProtocol.state.bodies.first ?? "").contains("json_schema"), "different model uses json_schema")
        let key2 = StructuredOutputCapabilityKey(baseURL: baseURL, model: "openai/gpt-4o")
        expect(cache.entry(for: key2, now: clock.now)?.capability == .strictJsonSchema, "caches strictJsonSchema for gpt-4o")
    } catch {
        expect(false, "US1 different model threw \(error)")
    }

    // 4. After 30-day TTL expiration, deepseek/deepseek-chat re-probes json_schema
    clock.advance(by: StructuredOutputCapabilityPolicy.defaultTTL + 1)
    CompatStubProtocol.state.configure([
        .http(status: 200, body: openAIReply(content: validPayload)),
    ])
    do {
        _ = try await client.extract(source: "hi", polished: "hello", credentials: relayCreds)
        expect((CompatStubProtocol.state.bodies.first ?? "").contains("json_schema"), "expired cache re-probes json_schema")
        let key = StructuredOutputCapabilityKey(baseURL: baseURL, model: "deepseek/deepseek-chat")
        expect(cache.entry(for: key, now: clock.now)?.capability == .strictJsonSchema, "upgrades capability after server upgrade")
    } catch {
        expect(false, "US1 TTL expiry threw \(error)")
    }
}

private func us2ExplicitModesResetAndAnthropicIsolation() async {
    let validPayload = #"{"schema_version":"1","knowledge_points":[{"kind":"term","title":"API","source_span":"","preferred_text":"API","rationale":"","confidence":0.9}]}"#
    let session = makeCompatSession()
    let cache = InMemoryStructuredOutputCapabilityCache()
    let now = Date(timeIntervalSince1970: 1_700_000_000)
    let client = SlowLoopClient(session: session, capabilityCache: cache, now: { now })

    let baseURL = URL(string: "https://api.example.com/v1")!
    let key = StructuredOutputCapabilityKey(baseURL: baseURL, model: "model-x")
    cache.record(.jsonObjectOnly, for: key, now: now)

    // 1. Explicit .strictJsonSchema ignores .jsonObjectOnly cache and does NOT auto-downgrade
    let strictCreds = LLMCredentials(
        provider: .customOpenAI,
        apiKey: "k",
        baseURL: baseURL,
        model: "model-x",
        structuredOutputMode: .strictJsonSchema
    )
    CompatStubProtocol.state.configure([
        .http(status: 400, body: #"{"error":{"message":"json_schema is not supported"}}"#),
        .http(status: 200, body: openAIReply(content: validPayload)),
    ])
    do {
        _ = try await client.extract(source: "hi", polished: "hello", credentials: strictCreds)
        expect(false, "explicit strictJsonSchema must not downgrade")
    } catch let error as LLMError {
        expect(error == .structuredOutputUnsupported, "explicit strict throws structuredOutputUnsupported")
        expect(CompatStubProtocol.state.requestCount == 1, "explicit strict stops at 1 request")
        expect(cache.entry(for: key, now: now)?.capability == .jsonObjectOnly, "explicit mode preserves existing cache entry")
    } catch {
        expect(false, "explicit strict unexpected error \(error)")
    }

    // 2. Explicit .jsonObject bypasses cache and uses json_object with repair
    let jsonObjCreds = LLMCredentials(
        provider: .customOpenAI,
        apiKey: "k",
        baseURL: baseURL,
        model: "model-y",
        structuredOutputMode: .jsonObject
    )
    CompatStubProtocol.state.configure([
        .http(status: 200, body: openAIReply(content: validPayload, finishReason: "length")),
        .http(status: 200, body: openAIReply(content: validPayload, finishReason: "stop")),
    ])
    do {
        let pts = try await client.extract(source: "hi", polished: "hello", credentials: jsonObjCreds)
        expect(pts.count == 1 && CompatStubProtocol.state.requestCount == 2, "explicit jsonObject uses repair")
        let keyY = StructuredOutputCapabilityKey(baseURL: baseURL, model: "model-y")
        expect(cache.entry(for: keyY, now: now) == nil, "explicit jsonObject does not write cache")
    } catch {
        expect(false, "explicit jsonObject threw \(error)")
    }

    // 3. Cache remove & removeAll
    cache.remove(for: key)
    expect(cache.entry(for: key, now: now) == nil, "cache remove clears specific entry")
    cache.record(.strictJsonSchema, for: key, now: now)
    cache.removeAll()
    expect(cache.entry(for: key, now: now) == nil, "cache removeAll clears all entries")

    // 4. Anthropic channel unaffected by cache and throws schemaRejected on 400
    let anthropicCreds = LLMCredentials(
        provider: .anthropic,
        apiKey: "ant-key",
        baseURL: URL(string: "https://api.anthropic.com")!,
        model: "claude-sonnet-4-5"
    )
    CompatStubProtocol.state.configure([
        .http(status: 400, body: #"{"error":{"message":"json_schema not supported"}}"#),
    ])
    do {
        _ = try await client.extract(source: "hi", polished: "hello", credentials: anthropicCreds)
        expect(false, "Anthropic 400 must throw")
    } catch let error as LLMError {
        expect(error == .schemaRejected, "Anthropic 400 remains schemaRejected")
        expect(CompatStubProtocol.state.requestCount == 1, "Anthropic 400 stops at 1 request")
    } catch {
        expect(false, "Anthropic unexpected error \(error)")
    }
}

private func us3ErrorBoundariesDoubleUnsupportedAndCancellation() async {
    let validPayload = #"{"schema_version":"1","knowledge_points":[{"kind":"term","title":"API","source_span":"","preferred_text":"API","rationale":"","confidence":0.9}]}"#
    let session = makeCompatSession()
    let cache = InMemoryStructuredOutputCapabilityCache()
    let now = Date(timeIntervalSince1970: 1_700_000_000)
    let client = SlowLoopClient(session: session, capabilityCache: cache, now: { now })

    let baseURL = URL(string: "https://gateway.example.com/v1")!
    let creds = LLMCredentials(
        provider: .customOpenAI,
        apiKey: "k",
        baseURL: baseURL,
        model: "legacy-model",
        structuredOutputMode: .auto
    )
    let key = StructuredOutputCapabilityKey(baseURL: baseURL, model: "legacy-model")

    // 1. Client contract 400/422 -> schemaRejected in 1 request, 0 cache writes
    CompatStubProtocol.state.configure([
        .http(status: 400, body: #"{"error":{"message":"Invalid schema: additionalProperties must be false"}}"#),
        .http(status: 200, body: openAIReply(content: validPayload)),
    ])
    do {
        _ = try await client.extract(source: "hi", polished: "hello", credentials: creds)
        expect(false, "contract error should throw")
    } catch let error as LLMError {
        expect(error == .schemaRejected && CompatStubProtocol.state.requestCount == 1, "contract error stops at 1 request")
        expect(cache.entry(for: key, now: now) == nil, "contract error does not pollute cache")
    } catch {
        expect(false, "contract error unexpected \(error)")
    }

    // 2. Double unsupported (json_schema 400 then json_object 422) -> structuredOutputUnsupported, 0 cache writes
    CompatStubProtocol.state.configure([
        .http(status: 400, body: #"{"error":{"message":"json_schema is not supported"}}"#),
        .http(status: 422, body: #"{"detail":"response_format json_object not supported"}"#),
    ])
    do {
        _ = try await client.extract(source: "hi", polished: "hello", credentials: creds)
        expect(false, "double unsupported should throw")
    } catch let error as LLMError {
        expect(error == .structuredOutputUnsupported, "double unsupported throws structuredOutputUnsupported")
        expect(CompatStubProtocol.state.requestCount == 2, "double unsupported caps at 2 requests")
        expect(cache.entry(for: key, now: now) == nil, "double unsupported does NOT write jsonObjectOnly")
    } catch {
        expect(false, "double unsupported unexpected \(error)")
    }

    // 3. Fallback HTTP 200 truncated -> caps at 2 requests, preserves .jsonObjectOnly for retry
    CompatStubProtocol.state.configure([
        .http(status: 422, body: #"{"detail":"response_format.type must be one of ['text', 'json_object']"}"#),
        .http(status: 200, body: openAIReply(content: "{", finishReason: "length")),
        .http(status: 200, body: openAIReply(content: validPayload)),
    ])
    do {
        _ = try await client.extract(source: "hi", polished: "hello", credentials: creds)
        expect(false, "truncated fallback should fail without 3rd request")
    } catch {
        expect(CompatStubProtocol.state.requestCount == 2, "fallback truncated stops at 2 requests")
        expect(cache.entry(for: key, now: now)?.capability == .jsonObjectOnly, "fallback HTTP 200 retains jsonObjectOnly for next retry")
    }

    // 4. Stale cached jsonObjectOnly getting 400 -> evicts cache entry & throws structuredOutputUnsupported
    CompatStubProtocol.state.configure([
        .http(status: 400, body: #"{"error":{"message":"response_format not supported"}}"#),
    ])
    do {
        _ = try await client.extract(source: "hi", polished: "hello", credentials: creds)
        expect(false, "stale cache rejection should throw")
    } catch let error as LLMError {
        expect(error == .structuredOutputUnsupported && CompatStubProtocol.state.requestCount == 1, "stale cache fails cleanly")
        expect(cache.entry(for: key, now: now) == nil, "stale cache entry evicted")
    } catch {
        expect(false, "stale cache unexpected \(error)")
    }

    // 5. Refusal & cancellation write 0 cache entries
    CompatStubProtocol.state.configure([
        .http(status: 200, body: openAIReply(content: "", refusalJSON: #""policy""#)),
    ])
    _ = try? await client.extract(source: "hi", polished: "hello", credentials: creds)
    expect(cache.entry(for: key, now: now) == nil, "refusal does not write strictJsonSchema cache")

    let cancelledTask = Task {
        try await client.extract(source: "hi", polished: "hello", credentials: creds)
    }
    cancelledTask.cancel()
    _ = try? await cancelledTask.value
    expect(cache.entry(for: key, now: now) == nil, "cancellation writes 0 cache entries")

    // 6. ExtractionFailure classification mapping
    expect(
        ExtractionFailure.classify(LLMError.structuredOutputUnsupported) == .unsupportedStructuredOutput,
        "ExtractionFailure maps structuredOutputUnsupported"
    )
    expect(
        ExtractionFailure.unsupportedStructuredOutput.rawValue == "unsupported_structured_output",
        "ExtractionFailure rawValue stable"
    )
    expect(
        ExtractionFailure.classify(LLMError.schemaRejected) == .unreadable,
        "ExtractionFailure maps schemaRejected to unreadable"
    )
}
