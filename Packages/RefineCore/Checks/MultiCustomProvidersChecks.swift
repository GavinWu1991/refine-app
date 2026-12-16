import Foundation
import RefineCore

func runMultiCustomProvidersChecks() async {
    checkReasoningTagFilter()
    checkExtraHeaderValidatorAndPrecedence()
    checkProviderPresetsBackwardCompatibility()
    await checkFetchModelsAndConnectionTests()
}

private func checkReasoningTagFilter() {
    // 1. Single-chunk <think> stripping
    var f1 = ReasoningTagFilter()
    let out1 = f1.consume("<think>internal reasoning</think>\n\nPolished text.") + f1.finish()
    expect(out1 == "Polished text.", "single-chunk <think> stripped")

    // 2. Cross-chunk split on opening tag, body, and closing tag + leading whitespace
    var f2 = ReasoningTagFilter()
    let chunks2 = ["  \n", "<tho", "ught>", "step 1\n", "step 2", "</thou", "ght>  ", "Hello ", "<div>world</div>", " <think>literal</think>"]
    let out2 = chunks2.map { f2.consume($0) }.joined() + f2.finish()
    expect(out2 == "Hello <div>world</div> <think>literal</think>", "cross-chunk <thought> stripped while preserving body XML and literal <think>")

    // 3. Case-insensitive <THINKING>
    var f3 = ReasoningTagFilter()
    let out3 = f3.consume("<THINKING>plan</THINKING>Final answer.") + f3.finish()
    expect(out3 == "Final answer.", "case-insensitive <thinking> stripped")

    // 4. Plain body starting with non-tag or other HTML tag goes passthrough immediately
    var f4 = ReasoningTagFilter()
    let out4a = f4.consume("  <div>kept</div>")
    let out4b = f4.consume(" more") + f4.finish()
    expect(out4a + out4b == "  <div>kept</div> more", "non-reasoning HTML tag at start passes through")

    // 5. Partial prefix "<th" that turns out to be normal text "<th >"
    var f5 = ReasoningTagFilter()
    let out5 = f5.consume("<th") + f5.consume(">Header</th>") + f5.finish()
    expect(out5 == "<th>Header</th>", "partial prefix fallback preserves <th>")

    // 6. Unclosed thought block at EOF is discarded
    var f6 = ReasoningTagFilter()
    let out6 = f6.consume("<think>never closed") + f6.finish()
    expect(out6 == "", "unclosed thought block discarded at EOF")
}

private func checkExtraHeaderValidatorAndPrecedence() {
    // Valid headers trimmed
    do {
        let valid = try ExtraHeaderValidator.validate([" X-Title ": " Refine ", "HTTP-Referer": "https://refine.gavwu.top"])
        expect(valid["X-Title"] == "Refine", "valid header trimmed")
        expect(valid["HTTP-Referer"] == "https://refine.gavwu.top", "referer preserved")
    } catch {
        expect(false, "valid headers should not throw: \(error)")
    }

    // Forbidden auth headers (case-insensitive)
    for forbidden in ["Authorization", "authorization", "X-API-Key", "x-api-key", "Proxy-Authorization"] {
        do {
            _ = try ExtraHeaderValidator.validate([forbidden: "secret"])
            expect(false, "forbidden header \(forbidden) must fail")
        } catch let error as ExtraHeaderValidationError {
            if case .forbiddenAuthHeader = error {
                // expected
            } else {
                expect(false, "unexpected error for \(forbidden): \(error)")
            }
        } catch {
            expect(false, "unexpected error type: \(error)")
        }
    }

    // Empty name & invalid characters
    do {
        _ = try ExtraHeaderValidator.validate(["   ": "val"])
        expect(false, "empty header name must fail")
    } catch let error as ExtraHeaderValidationError {
        expect(error == .emptyName, "empty name error")
    } catch {
        expect(false, "unexpected error: \(error)")
    }

    do {
        _ = try ExtraHeaderValidator.validate(["Bad:Name": "val"])
        expect(false, "colon in header name must fail")
    } catch let error as ExtraHeaderValidationError {
        if case .invalidCharacters = error { } else { expect(false, "invalidCharacters expected") }
    } catch {
        expect(false, "unexpected error: \(error)")
    }

    // Precedence: applyExtraHeaders skips auth/content-type and protocol headers win
    var req = URLRequest(url: URL(string: "https://example.com/v1/chat/completions")!)
    LLMHTTP.applyExtraHeaders([
        "X-Custom": "abc",
        "Authorization": "Bearer evil",
        "x-api-key": "evil2",
        "Content-Type": "text/plain",
    ], to: &req)
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.setValue("Bearer real-key", forHTTPHeaderField: "Authorization")
    expect(req.value(forHTTPHeaderField: "X-Custom") == "abc", "custom non-sensitive header applied")
    expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer real-key", "auth header never overridden")
    expect(req.value(forHTTPHeaderField: "x-api-key") == nil, "forbidden x-api-key stripped")
    expect(req.value(forHTTPHeaderField: "Content-Type") == "application/json", "Content-Type preserved")
}

private func checkProviderPresetsBackwardCompatibility() {
    let legacyRawValues = [
        "openai", "anthropic", "openrouter", "groq",
        "siliconflow", "deepseek", "dashscope", "bigmodel", "kimi",
        "ollama", "lm_studio", "llama_cpp", "custom_openai",
    ]
    for raw in legacyRawValues {
        expect(ProviderCatalog.preset(for: ProviderPresetID(rawValue: raw)) != nil, "legacy preset \(raw) preserved")
    }
    expect(ProviderCatalog.preset(for: .gemini)?.wireProtocol == .openaiCompatible, "gemini preset present")
    expect(ProviderCatalog.preset(for: .requesty)?.wireProtocol == .openaiCompatible, "requesty preset present")
    expect(ProviderCatalog.preset(for: .xai)?.wireProtocol == .openaiCompatible, "xai preset present")
}

private final class MockProbeURLProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

private func checkFetchModelsAndConnectionTests() async {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MockProbeURLProtocol.self]
    let session = URLSession(configuration: config)
    let probe = ConnectivityProbe(session: session)

    // 1. OpenAI fetchModels alphabetical sorting & extraHeaders
    MockProbeURLProtocol.handler = { req in
        expect(req.value(forHTTPHeaderField: "X-Title") == "Refine", "fetchModels forwards extraHeaders")
        expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer sk-test", "fetchModels sets auth")
        let json = #"{"data":[{"id":"zebra-model"},{"id":"alpha-model"},{"id":"alpha-model"},{"id":"Beta-Model"}]}"#
        let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        return (resp, Data(json.utf8))
    }
    let openAICreds = LLMCredentials(
        provider: .customOpenAI,
        wireProtocol: .openaiCompatible,
        apiKey: "sk-test",
        baseURL: URL(string: "https://example.com/v1")!,
        model: "alpha-model",
        extraHeaders: ["X-Title": "Refine"]
    )
    let oaiModels = await probe.fetchModels(openAICreds)
    switch oaiModels {
    case .success(let res):
        expect(res.models == ["alpha-model", "Beta-Model", "zebra-model"], "OpenAI models deduplicated and sorted")
        expect(res.pagesFetched == 1 && !res.wasPageLimitReached, "OpenAI single page")
    case .failure(let err):
        expect(false, "OpenAI fetchModels should succeed, got \(err)")
    }

    // 2. Anthropic fetchModels cursor pagination + 50-page cap
    nonisolated(unsafe) var pageCounter = 0
    MockProbeURLProtocol.handler = { req in
        pageCounter += 1
        expect(req.value(forHTTPHeaderField: "x-api-key") == "ak-test", "Anthropic key sent")
        let hasMore = true
        let json = #"{"data":[{"id":"claude-m-\#(pageCounter)"}],"has_more":\#(hasMore),"last_id":"cursor-\#(pageCounter)"}"#
        let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        return (resp, Data(json.utf8))
    }
    let anthCreds = LLMCredentials(
        provider: ProviderPresetID(rawValue: "custom_anth"),
        wireProtocol: .anthropic,
        apiKey: "ak-test",
        baseURL: URL(string: "https://api.anthropic.com")!,
        model: "claude-sonnet-4-5"
    )
    let anthModels = await probe.fetchModels(anthCreds)
    switch anthModels {
    case .success(let res):
        expect(res.pagesFetched == 50 && res.wasPageLimitReached, "Anthropic pagination capped at 50 pages")
        expect(res.models.count == 50, "Anthropic collected 50 models")
    case .failure(let err):
        expect(false, "Anthropic fetchModels should succeed at cap, got \(err)")
    }

    // 3. testConnection max_tokens -> max_completion_tokens fallback
    nonisolated(unsafe) var attempt = 0
    MockProbeURLProtocol.handler = { req in
        attempt += 1
        var bodyData = req.httpBody ?? Data()
        if bodyData.isEmpty, let stream = req.httpBodyStream {
            stream.open()
            let bufferSize = 4096
            var buffer = [UInt8](repeating: 0, count: bufferSize)
            while stream.hasBytesAvailable {
                let read = stream.read(&buffer, maxLength: bufferSize)
                if read > 0 { bodyData.append(contentsOf: buffer.prefix(read)) } else { break }
            }
            stream.close()
        }
        let bodyObj = (try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any]) ?? [:]
        if attempt == 1 {
            expect(bodyObj["max_tokens"] as? Int == 16, "first attempt uses max_tokens: 16")
            let errJSON = #"{"error":{"message":"Unsupported parameter: 'max_tokens' is not supported with this model. Use 'max_completion_tokens' instead."}}"#
            let resp = HTTPURLResponse(url: req.url!, statusCode: 400, httpVersion: nil, headerFields: nil)!
            return (resp, Data(errJSON.utf8))
        } else {
            expect(bodyObj["max_completion_tokens"] as? Int == 16, "retry uses max_completion_tokens: 16")
            expect(bodyObj["max_tokens"] == nil, "retry omits max_tokens")
            let okJSON = #"{"id":"chatcmpl-1","choices":[{"message":{"content":"hi"}}]}"#
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (resp, Data(okJSON.utf8))
        }
    }
    let testRes = await probe.testConnection(openAICreds)
    expect(testRes.status == .accepted, "testConnection succeeds after max_completion_tokens retry")
    expect(testRes.usedMaxCompletionTokensFallback, "fallback flag recorded")
    expect(testRes.latencyMs >= 0, "latencyMs recorded")

    // 4. testConnection 401 authRejected
    MockProbeURLProtocol.handler = { req in
        let resp = HTTPURLResponse(url: req.url!, statusCode: 401, httpVersion: nil, headerFields: nil)!
        return (resp, Data(#"{"error":"invalid_api_key"}"#.utf8))
    }
    let rejectedRes = await probe.testConnection(openAICreds)
    expect(rejectedRes.status == .rejected && rejectedRes.failureKind == .authRejected, "401 maps to authRejected")
}
