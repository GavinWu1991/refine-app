import Foundation
import RefineCore

private final class TelemetryStubState: @unchecked Sendable {
    private let lock = NSLock()
    var requestCount = 0
    var requestBodies: [String] = []
    var handlers: [(URLRequest) -> (Int, String)] = []

    func configure(_ list: [(URLRequest) -> (Int, String)]) {
        lock.lock()
        defer { lock.unlock() }
        requestCount = 0
        requestBodies = []
        handlers = list
    }

    func next(_ request: URLRequest) -> (Int, String) {
        lock.lock()
        defer { lock.unlock() }
        requestCount += 1
        if let bodyData = request.httpBody, let text = String(data: bodyData, encoding: .utf8) {
            requestBodies.append(text)
        } else if let stream = request.httpBodyStream {
            stream.open()
            var data = Data()
            let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 4096)
            defer {
                buffer.deallocate()
                stream.close()
            }
            while stream.hasBytesAvailable {
                let count = stream.read(buffer, maxLength: 4096)
                if count > 0 {
                    data.append(buffer, count: count)
                } else {
                    break
                }
            }
            if let text = String(data: data, encoding: .utf8) {
                requestBodies.append(text)
            }
        }
        guard !handlers.isEmpty else { return (500, "{}") }
        return handlers.removeFirst()(request)
    }
}

private final class TelemetryStubProtocol: URLProtocol {
    static let state = TelemetryStubState()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let (status, body) = Self.state.next(request)
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "text/event-stream"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private func makeTelemetrySession() -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [TelemetryStubProtocol.self]
    return URLSession(configuration: config)
}

func runUsageTelemetryChecks() async {
    await checkOpenAIIncludeUsageAndTrailingFrame()
    await checkOpenAIHTTP400FallbackWithoutIncludeUsage()
    await checkAnthropicMergedSSEUsage()
    checkTokenEstimator()
    checkUsagePricingCatalog()
    checkUsageAggregatorAndEmptySafety()
    checkUsageExporterCSVAndJSON()
    checkBillingModeInvariants()
}

private func checkOpenAIIncludeUsageAndTrailingFrame() async {
    let sse = [
        #"data: {"choices":[{"delta":{"content":"Hello "},"finish_reason":null}]}"#,
        #"data: {"choices":[{"delta":{"content":"world"},"finish_reason":"stop"}]}"#,
        #"data: {"choices":[],"usage":{"prompt_tokens":120,"completion_tokens":45,"total_tokens":165,"prompt_tokens_details":{"cached_tokens":32},"completion_tokens_details":{"reasoning_tokens":10}}}"#,
        #"data: [DONE]"#,
    ].joined(separator: "\n") + "\n"

    TelemetryStubProtocol.state.configure([{ _ in (200, sse) }])
    let client = OpenAICompatibleClient(session: makeTelemetrySession())
    let creds = LLMCredentials(
        provider: .openai,
        apiKey: "sk-test",
        baseURL: URL(string: "https://telemetry.test/v1")!,
        model: "gpt-4o-mini"
    )
    let request = PolishRequest(sourceText: "hello world", tone: .technical, targetLocale: nil, credentials: creds)

    var text = ""
    var usage: LLMTokenUsage?
    var finishedTruncated: Bool?
    do {
        for try await chunk in client.stream(request) {
            switch chunk {
            case .delta(let piece):
                text += piece
            case .usage(let u):
                usage = u
            case .finished(let truncated):
                finishedTruncated = truncated
            }
        }
    } catch {
        expect(false, "openAI usage stream threw \(error)")
    }

    expect(text == "Hello world", "openAI stream text assembled")
    expect(finishedTruncated == false, "openAI stream finished non-truncated")
    expect(usage?.promptTokens == 120 && usage?.completionTokens == 45 && usage?.totalTokens == 165, "openAI trailing usage parsed")
    expect(usage?.cachedTokens == 32 && usage?.reasoningTokens == 10, "openAI cached and reasoning tokens parsed")
    expect(usage?.source == .providerReported, "openAI usage source is provider_reported")
    expect((TelemetryStubProtocol.state.requestBodies.first ?? "").contains("include_usage"), "openAI request includes include_usage")
}

private func checkOpenAIHTTP400FallbackWithoutIncludeUsage() async {
    let sse = [
        #"data: {"choices":[{"delta":{"content":"Fallback OK"},"finish_reason":"stop"}]}"#,
        #"data: [DONE]"#,
    ].joined(separator: "\n") + "\n"

    TelemetryStubProtocol.state.configure([
        { _ in (400, #"{"error":{"message":"Unknown parameter: 'stream_options.include_usage'"}}"#) },
        { _ in (200, sse) },
    ])
    let client = OpenAICompatibleClient(session: makeTelemetrySession())
    let creds = LLMCredentials(
        provider: .customOpenAI,
        apiKey: "sk-test",
        baseURL: URL(string: "https://legacy-proxy.test/v1")!,
        model: "custom-model"
    )
    let request = PolishRequest(sourceText: "test", tone: .casual, targetLocale: nil, credentials: creds)

    var text = ""
    var finished = false
    do {
        for try await chunk in client.stream(request) {
            switch chunk {
            case .delta(let piece): text += piece
            case .usage: break
            case .finished: finished = true
            }
        }
    } catch {
        expect(false, "HTTP 400 fallback threw \(error)")
    }

    expect(TelemetryStubProtocol.state.requestCount == 2, "HTTP 400 retried once without include_usage")
    expect(text == "Fallback OK" && finished, "HTTP 400 fallback streamed cleanly")
    let secondBody = TelemetryStubProtocol.state.requestBodies.last ?? ""
    expect(!secondBody.contains("include_usage"), "retry body omits include_usage")
}

private func checkAnthropicMergedSSEUsage() async {
    let sse = [
        "event: message_start",
        #"data: {"type":"message_start","message":{"id":"msg_1","usage":{"input_tokens":80,"cache_creation_input_tokens":10,"cache_read_input_tokens":20}}}"#,
        "",
        "event: content_block_delta",
        #"data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"Polished"}}"#,
        "",
        "event: message_delta",
        #"data: {"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":25}}"#,
        "",
        "event: message_stop",
        #"data: {"type":"message_stop"}"#,
    ].joined(separator: "\n") + "\n"

    TelemetryStubProtocol.state.configure([{ _ in (200, sse) }])
    let client = AnthropicClient(session: makeTelemetrySession())
    let creds = LLMCredentials(
        provider: .anthropic,
        apiKey: "sk-ant-test",
        baseURL: URL(string: "https://anthropic.test")!,
        model: "claude-3-5-sonnet-latest"
    )
    let request = PolishRequest(sourceText: "test", tone: .technical, targetLocale: nil, credentials: creds)

    var text = ""
    var usage: LLMTokenUsage?
    do {
        for try await chunk in client.stream(request) {
            switch chunk {
            case .delta(let piece): text += piece
            case .usage(let u): usage = u
            case .finished: break
            }
        }
    } catch {
        expect(false, "anthropic stream threw \(error)")
    }

    expect(text == "Polished", "anthropic text assembled")
    expect(usage?.promptTokens == 110 && usage?.completionTokens == 25 && usage?.totalTokens == 135, "anthropic merged input + cache + output tokens")
    expect(usage?.cachedTokens == 20 && usage?.source == .providerReported, "anthropic cached tokens and source")
}

private func checkTokenEstimator() {
    expect(TokenEstimator.estimateTokens(text: "") == 0, "empty text estimates 0")
    expect(TokenEstimator.estimateTokens(text: "   \n ") == 0, "whitespace text estimates 0")
    let en = TokenEstimator.estimateTokens(text: "Hello world, this is a test.")
    let zh = TokenEstimator.estimateTokens(text: "这是一段中文测试文本。")
    expect(en > 0 && zh > 0, "non-empty texts estimate positive tokens")
    let usage = TokenEstimator.estimateUsage(promptText: "System + User", completionText: "Output")
    expect(usage.source == .estimated && usage.totalTokens == usage.promptTokens + usage.completionTokens, "estimateUsage sets estimated source")
}

private func checkUsagePricingCatalog() {
    let localEvent = LLMUsageEvent(
        loopType: .fast,
        provider: ProviderPresetID.ollama.rawValue,
        model: "qwen2.5:7b",
        outcome: .succeeded,
        durationMs: 300,
        promptTokens: 500,
        completionTokens: 200,
        usageSource: .providerReported
    )
    expect(localEvent.billingMode == .localFree, "ollama resolves to local_free")
    expect(UsagePricingCatalog.estimatedCostUSD(for: localEvent) == 0.0, "local_free costs $0")

    let gpt4oMini = LLMUsageEvent(
        loopType: .fast,
        provider: ProviderPresetID.openai.rawValue,
        model: "gpt-4o-mini",
        outcome: .succeeded,
        durationMs: 400,
        promptTokens: 1_000_000,
        completionTokens: 1_000_000,
        cachedTokens: 0,
        usageSource: .providerReported
    )
    let cost = UsagePricingCatalog.estimatedCostUSD(for: gpt4oMini) ?? -1
    expect(abs(cost - 0.75) < 0.0001, "gpt-4o-mini 1M in + 1M out == $0.75")

    let customUnlisted = LLMUsageEvent(
        loopType: .fast,
        provider: ProviderPresetID.customOpenAI.rawValue,
        model: "my-private-model-v9",
        outcome: .succeeded,
        durationMs: 400,
        promptTokens: 100,
        completionTokens: 50,
        usageSource: .estimated
    )
    expect(UsagePricingCatalog.estimatedCostUSD(for: customUnlisted) == nil, "unlisted custom model returns nil price")
}

private func checkUsageAggregatorAndEmptySafety() {
    let emptySummary = UsageAggregator.summarize([])
    expect(emptySummary.totalEvents == 0 && emptySummary.acceptanceRate == nil && emptySummary.averageTTFTMs == nil && emptySummary.averageDurationMs == nil, "empty summary avoids NaN/divide-by-zero")

    let e1 = LLMUsageEvent(
        polishRecordID: "rec-1",
        loopType: .fast,
        provider: "openai",
        model: "gpt-4o-mini",
        styleID: PolishStyleID.technical,
        outcome: .succeeded,
        ttftMs: 120,
        durationMs: 500,
        promptTokens: 100,
        completionTokens: 50,
        cachedTokens: 20,
        usageSource: .providerReported
    )
    let e2 = LLMUsageEvent(
        polishRecordID: nil,
        loopType: .fast,
        provider: "openai",
        model: "gpt-4o-mini",
        styleID: PolishStyleID.casual,
        outcome: .cancelled,
        ttftMs: nil,
        durationMs: 300,
        promptTokens: 100,
        completionTokens: 10,
        usageSource: .estimated
    )
    let e3 = LLMUsageEvent(
        polishRecordID: "rec-1",
        loopType: .slow,
        provider: "custom_openai",
        model: "unlisted-x",
        styleID: nil,
        outcome: .succeeded,
        ttftMs: nil,
        durationMs: 700,
        promptTokens: 200,
        completionTokens: 80,
        usageSource: .providerReported
    )

    let summary = UsageAggregator.summarize([e1, e2, e3])
    expect(summary.fastAttemptCount == 2 && summary.adoptedFastCount == 1, "fast attempt vs adopted count")
    expect(summary.acceptanceRate == 0.5, "50% acceptance rate")
    expect(summary.averageTTFTMs == 120, "average TTFT ignores nil samples")
    expect(summary.averageDurationMs == 500, "average duration across all 3 events")
    expect(summary.totalTokens == 540 && summary.totalCachedTokens == 20, "token sums match")
    expect(summary.unpricedEventCount == 1, "unpriced custom model counted")

    expect(UsageAggregator.breakdownByModel([e1, e2, e3]).count == 2, "model breakdown has 2 rows")
    expect(UsageAggregator.breakdownByLoopType([e1, e2, e3]).count == 2, "loop breakdown has 2 rows")
    expect(UsageAggregator.breakdownByStyle([e1, e2, e3]).count == 2, "style breakdown has 2 fast rows")
}

private func checkUsageExporterCSVAndJSON() {
    let e = LLMUsageEvent(
        id: "evt-1",
        polishRecordID: "rec-1",
        loopType: .fast,
        provider: "openai",
        model: "gpt-4o-mini",
        styleID: PolishStyleID.technical,
        outcome: .succeeded,
        ttftMs: 150,
        durationMs: 620,
        promptTokens: 100,
        completionTokens: 50,
        usageSource: .providerReported,
        createdAt: "2026-12-03T10:00:00Z"
    )
    let csvData = UsageExporter.csvData(for: [e], styleNames: [PolishStyleID.technical: "技术,专业"])
    expect(csvData.starts(with: [0xEF, 0xBB, 0xBF]), "CSV starts with UTF-8 BOM")
    let csv = String(data: csvData, encoding: .utf8) ?? ""
    expect(csv.contains("id,created_at"), "CSV contains header")
    expect(csv.contains("\"技术,专业\""), "CSV escapes comma in style name")

    let json = (try? UsageExporter.jsonData(for: [e])) ?? Data()
    let parsed = try? JSONSerialization.jsonObject(with: json) as? [[String: Any]]
    expect(parsed?.count == 1 && (parsed?.first?["id"] as? String) == "evt-1", "JSON export round-trips")
}

private func checkBillingModeInvariants() {
    let cloud = LLMUsageEvent(
        loopType: .fast,
        provider: "anthropic",
        model: "claude-3-5-sonnet",
        outcome: .succeeded,
        durationMs: 400,
        promptTokens: 10,
        completionTokens: 10,
        usageSource: .providerReported
    )
    expect(cloud.billingMode == .byok, "cloud preset defaults to byok")
    expect(!cloud.idempotencyKey.isEmpty, "idempotencyKey populated")
    expect(cloud.creditsCharged == nil && cloud.pricingSnapshotJSON == nil && cloud.accountID == nil, "SaaS placeholders remain nil")
}
