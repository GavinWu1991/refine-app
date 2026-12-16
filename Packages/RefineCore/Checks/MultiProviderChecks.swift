import Foundation
import RefineCore

func runMultiProviderChecks() async {
    catalogPresetsAndLegacyCompatibility()
    endpointPolicyValidationAndLoopback()
    await connectivityProbeDiscoveryAndErrors()
    await openAIStreamOptionsAndEmptyAuthHeaders()
    await slowLoopStructuredOutputModes()
    await localStreamCancellationParity()
    hybridRoutingResolution()
}

private func catalogPresetsAndLegacyCompatibility() {
    let expectedIDs: [ProviderPresetID] = [
        .openai, .anthropic, .openrouter, .groq, .gemini, .requesty, .xai,
        .siliconflow, .deepseek, .dashscope, .bigmodel, .kimi,
        .ollama, .lmStudio, .llamaCpp, .customOpenAI,
    ]
    expect(ProviderCatalog.allPresets.count == 16, "catalog has 16 built-in presets")
    for id in expectedIDs {
        expect(ProviderCatalog.preset(for: id) != nil, "preset exists for \(id.rawValue)")
    }

    // Legacy rawValue and default compatibility
    expect(ModelProvider.openai.rawValue == "openai", "legacy openai rawValue")
    expect(ModelProvider.anthropic.rawValue == "anthropic", "legacy anthropic rawValue")
    expect(ProviderPresetID.openai.defaultModel == "gpt-4o-mini", "openai default model preserved")
    expect(ProviderPresetID.anthropic.defaultModel == "claude-sonnet-4-5", "anthropic default model preserved")
    expect(ProviderCatalog.presets(in: .cloud).count == 12, "12 cloud presets")
    expect(ProviderCatalog.presets(in: .local).count == 3, "3 local presets")
    expect(ProviderCatalog.presets(in: .custom).count == 1, "1 custom preset")
    expect(ProviderCatalog.displayName(forRawID: "siliconflow") == "硅基流动 SiliconFlow", "displayName resolves preset")
}

private func endpointPolicyValidationAndLoopback() {
    expect(EndpointPolicy.validateURL("  https://api.siliconflow.cn/v1 ")?.host == "api.siliconflow.cn", "valid https url")
    expect(EndpointPolicy.validateURL("ftp://127.0.0.1:11434/v1") == nil, "rejects ftp")
    expect(EndpointPolicy.validateURL("file:///tmp/model") == nil, "rejects file")
    expect(EndpointPolicy.validateURL("not-a-url") == nil, "rejects malformed")

    expect(EndpointPolicy.isLoopbackHost(URL(string: "http://127.0.0.1:11434/v1")!), "127.0.0.1 is loopback")
    expect(EndpointPolicy.isLoopbackHost(URL(string: "http://localhost:1234/v1")!), "localhost is loopback")
    expect(EndpointPolicy.isLoopbackHost(URL(string: "http://[::1]:8080/v1")!), "::1 is loopback")
    expect(!EndpointPolicy.isLoopbackHost(URL(string: "http://192.168.1.50:11434/v1")!), "LAN IP is not loopback")
    expect(!EndpointPolicy.isLoopbackHost(URL(string: "https://api.deepseek.com/v1")!), "public host is not loopback")

    let cloudPreset = ProviderCatalog.preset(for: .siliconflow)!
    let localPreset = ProviderCatalog.preset(for: .ollama)!
    let customPreset = ProviderCatalog.preset(for: .customOpenAI)!

    expect(
        EndpointPolicy.validateCredentialsRequirement(
            preset: cloudPreset,
            url: URL(string: "http://127.0.0.1:11434/v1")!,
            effectiveAPIKey: "",
            allowUnauthenticatedRemote: true
        ) == .missingAPIKey,
        "cloud preset always requires API key"
    )
    expect(
        EndpointPolicy.validateCredentialsRequirement(
            preset: localPreset,
            url: URL(string: "http://127.0.0.1:11434/v1")!,
            effectiveAPIKey: nil,
            allowUnauthenticatedRemote: false
        ) == nil,
        "local loopback permits empty API key"
    )
    expect(
        EndpointPolicy.validateCredentialsRequirement(
            preset: localPreset,
            url: URL(string: "http://192.168.1.50:11434/v1")!,
            effectiveAPIKey: "",
            allowUnauthenticatedRemote: false
        ) == .unauthenticatedRemoteRequiresConfirmation,
        "non-loopback local requires confirmation when empty"
    )
    expect(
        EndpointPolicy.validateCredentialsRequirement(
            preset: customPreset,
            url: URL(string: "http://192.168.1.50:8000/v1")!,
            effectiveAPIKey: "",
            allowUnauthenticatedRemote: true
        ) == nil,
        "non-loopback custom allowed with confirmation"
    )
}

private func connectivityProbeDiscoveryAndErrors() async {
    let session = makeMultiStubSession()
    let probe = ConnectivityProbe(session: session)

    // 1. Cloud /models returns 200 with duplicates
    MultiStubProtocol.state.configure([
        .http(status: 200, body: #"{"data":[{"id":"Qwen/Qwen2.5-7B-Instruct"},{"id":"deepseek-ai/DeepSeek-V3"},{"id":"Qwen/Qwen2.5-7B-Instruct"}]}"#),
    ])
    let sfCreds = LLMCredentials(
        provider: .siliconflow,
        apiKey: "sf-key",
        baseURL: URL(string: "https://multistub.test/v1")!,
        model: "Qwen/Qwen2.5-7B-Instruct"
    )
    let sfRes = await probe.probe(sfCreds)
    expect(sfRes.status == .accepted, "siliconflow accepted")
    expect(sfRes.modelDiscoverySupported, "discovery supported")
    expect(sfRes.discoveredModels == ["Qwen/Qwen2.5-7B-Instruct", "deepseek-ai/DeepSeek-V3"], "deduplicates models in order")
    expect(MultiStubProtocol.state.requests.first?.value(forHTTPHeaderField: "Authorization") == "Bearer sf-key", "cloud probe sends auth")

    // 2. Cloud /models returns 404 -> fallback 1-token chat completion returns 200
    MultiStubProtocol.state.configure([
        .http(status: 404, body: #"{"error":"not found"}"#),
        .http(status: 200, body: #"{"choices":[{"message":{"content":"ok"}}]}"#),
    ])
    let fallbackRes = await probe.probe(sfCreds)
    expect(fallbackRes.status == .accepted && !fallbackRes.modelDiscoverySupported, "404 falls back cleanly when model exists")
    expect(MultiStubProtocol.state.requests.count == 2, "404 triggers 1 fallback request")

    // 3. 401 -> rejected
    MultiStubProtocol.state.configure([
        .http(status: 401, body: #"{"error":"unauthorized"}"#),
    ])
    let rejectedRes = await probe.probe(sfCreds)
    expect(rejectedRes.status == .rejected && rejectedRes.failureKind == .authRejected, "401 yields authRejected")

    // 4. Local empty /models -> noModelsInstalled + omits empty Authorization header
    MultiStubProtocol.state.configure([
        .http(status: 200, body: #"{"data":[]}"#),
    ])
    let localCreds = LLMCredentials(
        provider: .ollama,
        apiKey: "",
        baseURL: URL(string: "http://127.0.0.1:11434/v1")!,
        model: "qwen2.5:1.5b"
    )
    let emptyLocalRes = await probe.probe(localCreds, category: .local)
    expect(emptyLocalRes.status == .noModelsInstalled && emptyLocalRes.failureKind == .noModelsInstalled, "empty local models distinguished")
    expect(MultiStubProtocol.state.requests.first?.value(forHTTPHeaderField: "Authorization") == nil, "empty key omits Authorization header")

    // 5. Local discovered qwen2.5:1.5b
    MultiStubProtocol.state.configure([
        .http(status: 200, body: #"{"data":[{"id":"qwen2.5:1.5b"}]}"#),
    ])
    let okLocalRes = await probe.probe(localCreds, category: .local)
    expect(okLocalRes.status == .accepted && okLocalRes.discoveredModels == ["qwen2.5:1.5b"], "local discovers qwen2.5:1.5b")

    // 6. Loopback offline -> localServiceOffline
    MultiStubProtocol.state.configure([
        .error(.cannotConnectToHost),
    ])
    let offlineRes = await probe.probe(localCreds, category: .local)
    expect(offlineRes.status == .unreachable && offlineRes.failureKind == .localServiceOffline, "loopback offline classified accurately")
}

private func openAIStreamOptionsAndEmptyAuthHeaders() async {
    let session = makeMultiStubSession()
    let client = OpenAICompatibleClient(session: session)

    // Official OpenAI sends stream_options
    MultiStubProtocol.state.configure([
        .http(status: 200, body: "data: [DONE]\n"),
    ])
    let openAICreds = LLMCredentials(
        provider: .openai,
        apiKey: "sk-1",
        baseURL: URL(string: "https://multistub.test/v1")!,
        model: "gpt-4o-mini"
    )
    do {
        for try await _ in client.stream(PolishRequest(sourceText: "hi", tone: .casual, targetLocale: nil, credentials: openAICreds)) {}
    } catch {
        expect(false, "openai stream threw \(error)")
    }
    let openAIBody = MultiStubProtocol.state.bodies.first ?? ""
    expect(openAIBody.contains("include_obfuscation"), "openai includes stream_options.include_obfuscation")

    // Local Ollama omits stream_options and Authorization header
    MultiStubProtocol.state.configure([
        .http(status: 200, body: "data: [DONE]\n"),
    ])
    let ollamaCreds = LLMCredentials(
        provider: .ollama,
        apiKey: "",
        baseURL: URL(string: "http://127.0.0.1:11434/v1")!,
        model: "qwen2.5:1.5b"
    )
    do {
        for try await _ in client.stream(PolishRequest(sourceText: "hi", tone: .casual, targetLocale: nil, credentials: ollamaCreds)) {}
    } catch {
        expect(false, "local stream threw \(error)")
    }
    let ollamaReq = MultiStubProtocol.state.requests.first
    let ollamaBody = MultiStubProtocol.state.bodies.first ?? ""
    expect(!ollamaBody.contains("include_obfuscation"), "local preset omits stream_options")
    expect(ollamaReq?.value(forHTTPHeaderField: "Authorization") == nil, "local stream omits Authorization header")
}

private func slowLoopStructuredOutputModes() async {
    let session = makeMultiStubSession()
    let client = SlowLoopClient(session: session)
    let validPayload = #"{"schema_version":"1","knowledge_points":[{"kind":"term","title":"API","source_span":"","preferred_text":"API","rationale":"","confidence":0.9}]}"#
    let reply = #"{"choices":[{"index":0,"message":{"role":"assistant","content":"{\"schema_version\":\"1\",\"knowledge_points\":[{\"kind\":\"term\",\"title\":\"API\",\"source_span\":\"\",\"preferred_text\":\"API\",\"rationale\":\"\",\"confidence\":0.9}]}","refusal":null},"finish_reason":"stop"}]}"#

    // 1. DeepSeek preset uses json_object declaratively without domain check
    MultiStubProtocol.state.configure([.http(status: 200, body: reply)])
    let deepseekCreds = LLMCredentials(
        provider: .deepseek,
        apiKey: "ds-key",
        baseURL: URL(string: "https://multistub.test/v1")!,
        model: "deepseek-chat"
    )
    _ = try? await client.extract(source: "hi", polished: "hello", credentials: deepseekCreds)
    expect((MultiStubProtocol.state.bodies.first ?? "").contains("json_object"), "deepseek preset uses json_object mode")

    // 2. SiliconFlow (.auto) tries json_schema, falls back to json_object on HTTP 400 mentioning json_schema
    MultiStubProtocol.state.configure([
        .http(status: 400, body: #"{"error":{"message":"json_schema not supported"}}"#),
        .http(status: 200, body: reply),
    ])
    let sfCreds = LLMCredentials(
        provider: .siliconflow,
        apiKey: "sf-key",
        baseURL: URL(string: "https://multistub.test/v1")!,
        model: "Qwen/Qwen2.5-7B-Instruct"
    )
    let pts = try? await client.extract(source: "hi", polished: "hello", credentials: sfCreds)
    expect(pts?.count == 1 && MultiStubProtocol.state.bodies.count == 2, "auto mode falls back once to json_object")
    expect((MultiStubProtocol.state.bodies.last ?? "").contains("json_object"), "auto fallback uses json_object")
    _ = validPayload
}

private func localStreamCancellationParity() async {
    let session = makeMultiStubSession()
    let client = OpenAICompatibleClient(session: session)
    MultiStubProtocol.state.configure([.hanging])
    let ollamaCreds = LLMCredentials(
        provider: .ollama,
        apiKey: "",
        baseURL: URL(string: "http://127.0.0.1:11434/v1")!,
        model: "qwen2.5:1.5b"
    )
    let stream = PolishSessionRunner().run(
        sessionID: UUID(),
        client: client,
        sourceText: "hi",
        credentials: ollamaCreds,
        tones: [.casual],
        attempts: [:]
    )
    let consumer = Task { () -> [PolishSessionEvent] in
        var events: [PolishSessionEvent] = []
        for await event in stream {
            events.append(event)
        }
        return events
    }
    let started = Date()
    while MultiStubProtocol.state.requests.isEmpty, Date().timeIntervalSince(started) < 2 {
        try? await Task.sleep(for: .milliseconds(10))
    }
    expect(MultiStubProtocol.state.requests.count == 1, "local stream started")
    try? await Task.sleep(for: .milliseconds(30))
    let cancelledAt = Date()
    consumer.cancel()
    while MultiStubProtocol.state.stopCount == 0, Date().timeIntervalSince(cancelledAt) < 0.3 {
        try? await Task.sleep(for: .milliseconds(5))
    }
    expect(MultiStubProtocol.state.stopCount >= 1, "local stream stopLoading within 0.3s of cancel")
    let events = await consumer.value
    let failures = events.filter {
        if case .failed = $0.kind { true } else { false }
    }
    expect(failures.isEmpty, "cancelled local session emits no failure")
}

private func hybridRoutingResolution() {
    let ollamaReady = ProviderState(
        provider: .ollama,
        category: .local,
        hasKey: false,
        allowsEmptyKey: true,
        hasModelName: true,
        status: .accepted,
        checkedAt: "2026-12-01T10:00:00Z"
    )
    let deepseekReady = ProviderState(
        provider: .deepseek,
        category: .cloud,
        hasKey: true,
        allowsEmptyKey: false,
        hasModelName: true,
        status: .accepted,
        checkedAt: "2026-12-01T09:00:00Z"
    )
    let unconfiguredGroq = ProviderState(
        provider: .groq,
        category: .cloud,
        hasKey: false,
        allowsEmptyKey: false,
        hasModelName: true,
        status: .notChecked,
        checkedAt: nil
    )
    let states = [ollamaReady, deepseekReady, unconfiguredGroq]

    // 1. Hybrid: Fast = Ollama (empty key allowed), Slow = DeepSeek
    let hybridPolicy = ModelRoutingPolicy(
        isHybridEnabled: true,
        fastProviderID: .ollama,
        fastModelOverride: "qwen2.5:1.5b",
        slowLoopRoute: .custom(providerID: .deepseek, model: nil)
    )
    let fast = ProviderSelection.resolveFast(policy: hybridPolicy, states: states)
    let slow = ProviderSelection.resolveSlow(policy: hybridPolicy, fastTarget: fast, states: states)
    expect(fast == ResolvedRouteTarget(providerID: .ollama, modelOverride: "qwen2.5:1.5b"), "hybrid fast picks ollama")
    expect(slow == ResolvedRouteTarget(providerID: .deepseek, modelOverride: nil), "hybrid slow picks deepseek")
    expect(!ProviderSelection.isSlowLoopDisabled(policy: hybridPolicy), "slow loop not disabled")

    // 2. Slow disabled
    let disabledPolicy = ModelRoutingPolicy(
        isHybridEnabled: true,
        fastProviderID: .ollama,
        slowLoopRoute: .disabled
    )
    expect(ProviderSelection.isSlowLoopDisabled(policy: disabledPolicy), "slow loop disabled flag")
    expect(ProviderSelection.resolveSlow(policy: disabledPolicy, fastTarget: fast, states: states) == nil, "disabled slow resolves nil")

    // 3. Unavailable Slow does not fall back to Fast
    let brokenSlowPolicy = ModelRoutingPolicy(
        isHybridEnabled: true,
        fastProviderID: .ollama,
        slowLoopRoute: .custom(providerID: .groq, model: nil)
    )
    expect(ProviderSelection.resolveSlow(policy: brokenSlowPolicy, fastTarget: fast, states: states) == nil, "unavailable slow stays nil")
}

private enum MultiStubReply {
    case http(status: Int, body: String)
    case error(URLError.Code)
    case hanging
}

private final class MultiStubState: @unchecked Sendable {
    private let lock = NSLock()
    private var replies: [MultiStubReply] = []
    private(set) var requests: [URLRequest] = []
    private(set) var bodies: [String] = []
    private var stops = 0

    var stopCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return stops
    }

    func recordStop() {
        lock.lock()
        stops += 1
        lock.unlock()
    }

    func configure(_ next: [MultiStubReply]) {
        lock.lock()
        replies = next
        requests = []
        bodies = []
        stops = 0
        lock.unlock()
    }

    func next(request: URLRequest, body: String) -> MultiStubReply {
        lock.lock()
        requests.append(request)
        bodies.append(body)
        let reply = replies.isEmpty ? .http(status: 500, body: "") : replies.removeFirst()
        lock.unlock()
        return reply
    }
}

private final class MultiStubProtocol: URLProtocol {
    static let state = MultiStubState()

    override class func canInit(with request: URLRequest) -> Bool {
        let host = request.url?.host
        return host == "multistub.test" || host == "127.0.0.1"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        let bodyData: Data
        if let direct = request.httpBody {
            bodyData = direct
        } else if let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = Data()
            var chunk = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let read = stream.read(&chunk, maxLength: chunk.count)
                if read <= 0 { break }
                buffer.append(chunk, count: read)
            }
            bodyData = buffer
        } else {
            bodyData = Data()
        }
        let bodyString = String(data: bodyData, encoding: .utf8) ?? ""
        switch Self.state.next(request: request, body: bodyString) {
        case .hanging:
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "text/event-stream"]
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            let line = #"data: {"choices":[{"index":0,"delta":{"content":"Hi"},"finish_reason":null}]}"#
            client?.urlProtocol(self, didLoad: Data((line + "\n\n").utf8))
        case .error(let code):
            client?.urlProtocol(self, didFailWithError: URLError(code))
        case .http(let status, let body):
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: status,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {
        Self.state.recordStop()
    }
}

private func makeMultiStubSession() -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MultiStubProtocol.self]
    return URLSession(configuration: config)
}
