import Foundation

public enum ProbeFailureKind: String, Error, Sendable, Equatable {
    case authRejected
    case localServiceOffline
    case noModelsInstalled
    case invalidURL
    case unreachable
}

public struct ConnectivityProbeResult: Sendable, Equatable {
    public var status: ConnectivityStatus
    public var discoveredModels: [String]
    public var modelDiscoverySupported: Bool
    public var failureKind: ProbeFailureKind?
    public var durationMs: Int
    public var usage: LLMTokenUsage?

    public init(
        status: ConnectivityStatus,
        discoveredModels: [String] = [],
        modelDiscoverySupported: Bool = false,
        failureKind: ProbeFailureKind? = nil,
        durationMs: Int = 0,
        usage: LLMTokenUsage? = nil
    ) {
        self.status = status
        self.discoveredModels = discoveredModels
        self.modelDiscoverySupported = modelDiscoverySupported
        self.failureKind = failureKind
        self.durationMs = max(0, durationMs)
        self.usage = usage
    }
}

public struct ModelDiscoveryResult: Sendable, Equatable {
    public var models: [String]
    public var pagesFetched: Int
    public var wasPageLimitReached: Bool
    public var durationMs: Int

    public init(
        models: [String],
        pagesFetched: Int = 1,
        wasPageLimitReached: Bool = false,
        durationMs: Int = 0
    ) {
        self.models = models
        self.pagesFetched = max(0, pagesFetched)
        self.wasPageLimitReached = wasPageLimitReached
        self.durationMs = max(0, durationMs)
    }
}

public struct ConnectionTestResult: Sendable, Equatable {
    public var status: ConnectivityStatus
    public var latencyMs: Int
    public var usedMaxCompletionTokensFallback: Bool
    public var failureKind: ProbeFailureKind?
    public var errorMessage: String?
    public var usage: LLMTokenUsage?

    public init(
        status: ConnectivityStatus,
        latencyMs: Int = 0,
        usedMaxCompletionTokensFallback: Bool = false,
        failureKind: ProbeFailureKind? = nil,
        errorMessage: String? = nil,
        usage: LLMTokenUsage? = nil
    ) {
        self.status = status
        self.latencyMs = max(0, latencyMs)
        self.usedMaxCompletionTokensFallback = usedMaxCompletionTokensFallback
        self.failureKind = failureKind
        self.errorMessage = errorMessage
        self.usage = usage
    }
}

public struct ConnectivityProbe: Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func probe(
        _ credentials: LLMCredentials,
        category: ProviderCategory? = nil
    ) async -> ConnectivityProbeResult {
        let startedAt = Date()
        let effectiveCategory = category
            ?? ProviderCatalog.preset(for: credentials.provider)?.category
            ?? .custom
        let path = credentials.wireProtocol == .anthropic ? "v1/models" : "models"
        guard let url = LLMHTTP.endpoint(base: credentials.baseURL, path: path) else {
            return ConnectivityProbeResult(status: .unreachable, failureKind: .invalidURL)
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        LLMHTTP.applyExtraHeaders(credentials.extraHeaders, to: &request)
        applyAuthHeaders(to: &request, credentials: credentials)

        do {
            let (data, response) = try await session.data(for: request)
            let elapsedMs = max(0, Int(Date().timeIntervalSince(startedAt) * 1000))
            guard let http = response as? HTTPURLResponse else {
                return ConnectivityProbeResult(status: .unreachable, failureKind: .unreachable, durationMs: elapsedMs)
            }

            if (200..<300).contains(http.statusCode) {
                let parsed = Self.parseModelIDs(from: data)
                if effectiveCategory == .local && parsed.isEmpty {
                    return ConnectivityProbeResult(
                        status: .noModelsInstalled,
                        discoveredModels: [],
                        modelDiscoverySupported: true,
                        failureKind: .noModelsInstalled,
                        durationMs: elapsedMs
                    )
                }
                if !parsed.isEmpty {
                    return ConnectivityProbeResult(
                        status: .accepted,
                        discoveredModels: parsed,
                        modelDiscoverySupported: true,
                        failureKind: nil,
                        durationMs: elapsedMs
                    )
                }
                return ConnectivityProbeResult(
                    status: .accepted,
                    discoveredModels: [],
                    modelDiscoverySupported: false,
                    failureKind: nil,
                    durationMs: elapsedMs
                )
            }

            if http.statusCode == 401 || http.statusCode == 403 {
                return ConnectivityProbeResult(status: .rejected, failureKind: .authRejected, durationMs: elapsedMs)
            }

            // Relays/proxies or older local servers may omit /models (404/405/501).
            // Fall back to a minimal 1-token chat completion check when a model ID is present.
            if (http.statusCode == 404 || http.statusCode == 405 || http.statusCode == 501),
               !credentials.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return await fallbackCompletionProbe(credentials, startedAt: startedAt)
            }

            return ConnectivityProbeResult(status: .unreachable, failureKind: .unreachable, durationMs: elapsedMs)
        } catch {
            let elapsedMs = max(0, Int(Date().timeIntervalSince(startedAt) * 1000))
            let kind: ProbeFailureKind = EndpointPolicy.isLoopbackHost(credentials.baseURL)
                ? .localServiceOffline
                : .unreachable
            return ConnectivityProbeResult(status: .unreachable, failureKind: kind, durationMs: elapsedMs)
        }
    }

    public func check(_ credentials: LLMCredentials) async -> ConnectivityStatus {
        await probe(credentials).status
    }

    public func fetchModels(_ credentials: LLMCredentials) async -> Result<ModelDiscoveryResult, ProbeFailureKind> {
        let startedAt = Date()
        let path = credentials.wireProtocol == .anthropic ? "v1/models" : "models"
        guard let baseEndpoint = LLMHTTP.endpoint(base: credentials.baseURL, path: path) else {
            return .failure(.invalidURL)
        }

        var collected: [String] = []
        var seen: Set<String> = []
        var pagesFetched = 0
        var wasPageLimitReached = false
        var afterID: String?

        let maxPages = 50
        while pagesFetched < maxPages {
            let pageURL: URL
            if credentials.wireProtocol == .anthropic, let cursor = afterID, !cursor.isEmpty {
                var components = URLComponents(url: baseEndpoint, resolvingAgainstBaseURL: false)
                var items = components?.queryItems ?? []
                items.append(URLQueryItem(name: "after_id", value: cursor))
                components?.queryItems = items
                guard let resolved = components?.url else {
                    return .failure(.invalidURL)
                }
                pageURL = resolved
            } else {
                pageURL = baseEndpoint
            }

            var request = URLRequest(url: pageURL)
            request.httpMethod = "GET"
            request.timeoutInterval = 15
            LLMHTTP.applyExtraHeaders(credentials.extraHeaders, to: &request)
            applyAuthHeaders(to: &request, credentials: credentials)

            do {
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse else {
                    return .failure(.unreachable)
                }
                if http.statusCode == 401 || http.statusCode == 403 {
                    return .failure(.authRejected)
                }
                guard (200..<300).contains(http.statusCode) else {
                    return .failure(.unreachable)
                }

                pagesFetched += 1
                let pageIDs = Self.parseModelIDs(from: data)
                for id in pageIDs where seen.insert(id).inserted {
                    collected.append(id)
                }

                guard credentials.wireProtocol == .anthropic,
                      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let hasMore = object["has_more"] as? Bool,
                      hasMore
                else {
                    break
                }

                let nextCursor = (object["last_id"] as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    ?? pageIDs.last
                guard let nextCursor, !nextCursor.isEmpty, nextCursor != afterID else {
                    break
                }
                afterID = nextCursor
                if pagesFetched >= maxPages {
                    wasPageLimitReached = true
                    break
                }
            } catch {
                let kind: ProbeFailureKind = EndpointPolicy.isLoopbackHost(credentials.baseURL)
                    ? .localServiceOffline
                    : .unreachable
                return .failure(kind)
            }
        }

        let sorted = collected.sorted {
            $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
        }
        let elapsedMs = max(0, Int(Date().timeIntervalSince(startedAt) * 1000))
        return .success(
            ModelDiscoveryResult(
                models: sorted,
                pagesFetched: pagesFetched,
                wasPageLimitReached: wasPageLimitReached,
                durationMs: elapsedMs
            )
        )
    }

    public func testConnection(_ credentials: LLMCredentials) async -> ConnectionTestResult {
        let startedAt = Date()
        let path = credentials.wireProtocol == .anthropic ? "v1/messages" : "chat/completions"
        guard let url = LLMHTTP.endpoint(base: credentials.baseURL, path: path) else {
            return ConnectionTestResult(status: .unreachable, failureKind: .invalidURL, errorMessage: "Base URL 无效。")
        }

        let first = await executeConnectionTest(
            url: url,
            credentials: credentials,
            useMaxCompletionTokens: false,
            startedAt: startedAt
        )
        if case .retryWithMaxCompletionTokens = first {
            return await executeConnectionTest(
                url: url,
                credentials: credentials,
                useMaxCompletionTokens: true,
                startedAt: startedAt
            ).asResult(usedFallback: true)
        }
        return first.asResult(usedFallback: false)
    }

    private enum ConnectionAttemptOutcome {
        case completed(ConnectionTestResult)
        case retryWithMaxCompletionTokens

        func asResult(usedFallback: Bool) -> ConnectionTestResult {
            switch self {
            case .completed(var result):
                result.usedMaxCompletionTokensFallback = usedFallback
                return result
            case .retryWithMaxCompletionTokens:
                return ConnectionTestResult(status: .unreachable, failureKind: .unreachable, errorMessage: "参数重试失败。")
            }
        }
    }

    private func executeConnectionTest(
        url: URL,
        credentials: LLMCredentials,
        useMaxCompletionTokens: Bool,
        startedAt: Date
    ) async -> ConnectionAttemptOutcome {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        LLMHTTP.applyExtraHeaders(credentials.extraHeaders, to: &request)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        applyAuthHeaders(to: &request, credentials: credentials)

        var body: [String: Any] = [
            "model": credentials.model,
            "stream": false,
            "messages": [["role": "user", "content": "hi"]],
        ]
        if credentials.wireProtocol == .openaiCompatible, useMaxCompletionTokens {
            body["max_completion_tokens"] = 16
        } else {
            body["max_tokens"] = 16
        }

        guard let encoded = try? LLMHTTP.jsonBody(body) else {
            return .completed(ConnectionTestResult(status: .unreachable, failureKind: .unreachable, errorMessage: "请求编码失败。"))
        }
        request.httpBody = encoded

        do {
            let (data, response) = try await session.data(for: request)
            let elapsedMs = max(0, Int(Date().timeIntervalSince(startedAt) * 1000))
            guard let http = response as? HTTPURLResponse else {
                return .completed(ConnectionTestResult(status: .unreachable, latencyMs: elapsedMs, failureKind: .unreachable, errorMessage: "响应格式无效。"))
            }

            if (200..<300).contains(http.statusCode) {
                let parsedUsage: LLMTokenUsage? = {
                    guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
                    switch credentials.wireProtocol {
                    case .openaiCompatible:
                        return (object["usage"] as? [String: Any]).flatMap { OpenAISSE.parseOpenAIUsage($0) }
                    case .anthropic:
                        return AnthropicSSEParser.parseUsage(fromMessageObject: object)
                    }
                }()
                return .completed(ConnectionTestResult(status: .accepted, latencyMs: elapsedMs, usage: parsedUsage))
            }

            if http.statusCode == 401 || http.statusCode == 403 {
                return .completed(ConnectionTestResult(
                    status: .rejected,
                    latencyMs: elapsedMs,
                    failureKind: .authRejected,
                    errorMessage: "鉴权失败（HTTP \(http.statusCode)），请检查 API Key。"
                ))
            }

            let bodyText = String(data: data.prefix(2_000), encoding: .utf8) ?? ""
            if !useMaxCompletionTokens,
               credentials.wireProtocol == .openaiCompatible,
               (http.statusCode == 400 || http.statusCode == 422),
               Self.shouldRetryWithMaxCompletionTokens(bodyText)
            {
                return .retryWithMaxCompletionTokens
            }

            let snippet = bodyText.trimmingCharacters(in: .whitespacesAndNewlines)
            let message = snippet.isEmpty
                ? "连接失败（HTTP \(http.statusCode)）。"
                : "HTTP \(http.statusCode)：\(String(snippet.prefix(160)))"
            return .completed(ConnectionTestResult(status: .unreachable, latencyMs: elapsedMs, failureKind: .unreachable, errorMessage: message))
        } catch {
            let elapsedMs = max(0, Int(Date().timeIntervalSince(startedAt) * 1000))
            let kind: ProbeFailureKind = EndpointPolicy.isLoopbackHost(credentials.baseURL)
                ? .localServiceOffline
                : .unreachable
            let message = kind == .localServiceOffline
                ? "本地模型服务未启动或端口不可达。"
                : "网络连接失败或超时：\(error.localizedDescription)"
            return .completed(ConnectionTestResult(status: .unreachable, latencyMs: elapsedMs, failureKind: kind, errorMessage: message))
        }
    }

    private static func shouldRetryWithMaxCompletionTokens(_ bodyText: String) -> Bool {
        let lower = bodyText.lowercased()
        return lower.contains("max_tokens")
            || lower.contains("max_completion_tokens")
            || lower.contains("unsupported")
    }

    private func fallbackCompletionProbe(_ credentials: LLMCredentials, startedAt: Date) async -> ConnectivityProbeResult {
        let path = credentials.wireProtocol == .anthropic ? "v1/messages" : "chat/completions"
        guard let url = LLMHTTP.endpoint(base: credentials.baseURL, path: path) else {
            return ConnectivityProbeResult(status: .unreachable, failureKind: .invalidURL)
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        LLMHTTP.applyExtraHeaders(credentials.extraHeaders, to: &request)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        applyAuthHeaders(to: &request, credentials: credentials)

        let body: [String: Any] = switch credentials.wireProtocol {
        case .openaiCompatible:
            [
                "model": credentials.model,
                "max_tokens": 1,
                "stream": false,
                "messages": [["role": "user", "content": "hi"]],
            ]
        case .anthropic:
            [
                "model": credentials.model,
                "max_tokens": 1,
                "stream": false,
                "messages": [["role": "user", "content": "hi"]],
            ]
        }

        guard let encoded = try? LLMHTTP.jsonBody(body) else {
            return ConnectivityProbeResult(status: .unreachable, failureKind: .unreachable)
        }
        request.httpBody = encoded

        do {
            let (data, response) = try await session.data(for: request)
            let elapsedMs = max(0, Int(Date().timeIntervalSince(startedAt) * 1000))
            guard let http = response as? HTTPURLResponse else {
                return ConnectivityProbeResult(status: .unreachable, failureKind: .unreachable, durationMs: elapsedMs)
            }
            let parsedUsage: LLMTokenUsage? = {
                guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
                switch credentials.wireProtocol {
                case .openaiCompatible:
                    return (object["usage"] as? [String: Any]).flatMap { OpenAISSE.parseOpenAIUsage($0) }
                case .anthropic:
                    return AnthropicSSEParser.parseUsage(fromMessageObject: object)
                }
            }()
            if (200..<300).contains(http.statusCode) {
                return ConnectivityProbeResult(
                    status: .accepted,
                    discoveredModels: [],
                    modelDiscoverySupported: false,
                    failureKind: nil,
                    durationMs: elapsedMs,
                    usage: parsedUsage
                )
            }
            if http.statusCode == 401 || http.statusCode == 403 {
                return ConnectivityProbeResult(status: .rejected, failureKind: .authRejected, durationMs: elapsedMs)
            }
            return ConnectivityProbeResult(status: .unreachable, failureKind: .unreachable, durationMs: elapsedMs)
        } catch {
            let elapsedMs = max(0, Int(Date().timeIntervalSince(startedAt) * 1000))
            let kind: ProbeFailureKind = EndpointPolicy.isLoopbackHost(credentials.baseURL)
                ? .localServiceOffline
                : .unreachable
            return ConnectivityProbeResult(status: .unreachable, failureKind: kind, durationMs: elapsedMs)
        }
    }

    private func applyAuthHeaders(to request: inout URLRequest, credentials: LLMCredentials) {
        let trimmedKey = credentials.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        switch credentials.wireProtocol {
        case .openaiCompatible:
            if !trimmedKey.isEmpty {
                request.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
            }
        case .anthropic:
            if !trimmedKey.isEmpty {
                request.setValue(trimmedKey, forHTTPHeaderField: "x-api-key")
            }
            request.setValue(LLMHTTP.anthropicVersion, forHTTPHeaderField: "anthropic-version")
        }
    }

    static func parseModelIDs(from data: Data) -> [String] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = object["data"] as? [[String: Any]]
        else {
            return []
        }
        var seen: Set<String> = []
        var ordered: [String] = []
        for entry in entries {
            guard let rawID = entry["id"] as? String else { continue }
            let trimmed = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
            ordered.append(trimmed)
        }
        return ordered
    }
}
