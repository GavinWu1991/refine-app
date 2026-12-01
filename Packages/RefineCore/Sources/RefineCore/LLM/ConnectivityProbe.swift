import Foundation

public enum ProbeFailureKind: String, Sendable, Equatable {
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

    public init(
        status: ConnectivityStatus,
        discoveredModels: [String] = [],
        modelDiscoverySupported: Bool = false,
        failureKind: ProbeFailureKind? = nil
    ) {
        self.status = status
        self.discoveredModels = discoveredModels
        self.modelDiscoverySupported = modelDiscoverySupported
        self.failureKind = failureKind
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
        applyAuthHeaders(to: &request, credentials: credentials)

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return ConnectivityProbeResult(status: .unreachable, failureKind: .unreachable)
            }

            if (200..<300).contains(http.statusCode) {
                let parsed = Self.parseModelIDs(from: data)
                if effectiveCategory == .local && parsed.isEmpty {
                    return ConnectivityProbeResult(
                        status: .noModelsInstalled,
                        discoveredModels: [],
                        modelDiscoverySupported: true,
                        failureKind: .noModelsInstalled
                    )
                }
                if !parsed.isEmpty {
                    return ConnectivityProbeResult(
                        status: .accepted,
                        discoveredModels: parsed,
                        modelDiscoverySupported: true,
                        failureKind: nil
                    )
                }
                return ConnectivityProbeResult(
                    status: .accepted,
                    discoveredModels: [],
                    modelDiscoverySupported: false,
                    failureKind: nil
                )
            }

            if http.statusCode == 401 || http.statusCode == 403 {
                return ConnectivityProbeResult(status: .rejected, failureKind: .authRejected)
            }

            // Relays/proxies or older local servers may omit /models (404/405/501).
            // Fall back to a minimal 1-token chat completion check when a model ID is present.
            if (http.statusCode == 404 || http.statusCode == 405 || http.statusCode == 501),
               !credentials.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return await fallbackCompletionProbe(credentials)
            }

            return ConnectivityProbeResult(status: .unreachable, failureKind: .unreachable)
        } catch {
            let kind: ProbeFailureKind = EndpointPolicy.isLoopbackHost(credentials.baseURL)
                ? .localServiceOffline
                : .unreachable
            return ConnectivityProbeResult(status: .unreachable, failureKind: kind)
        }
    }

    public func check(_ credentials: LLMCredentials) async -> ConnectivityStatus {
        await probe(credentials).status
    }

    private func fallbackCompletionProbe(_ credentials: LLMCredentials) async -> ConnectivityProbeResult {
        let path = credentials.wireProtocol == .anthropic ? "v1/messages" : "chat/completions"
        guard let url = LLMHTTP.endpoint(base: credentials.baseURL, path: path) else {
            return ConnectivityProbeResult(status: .unreachable, failureKind: .invalidURL)
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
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
            let (_, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return ConnectivityProbeResult(status: .unreachable, failureKind: .unreachable)
            }
            if (200..<300).contains(http.statusCode) {
                return ConnectivityProbeResult(
                    status: .accepted,
                    discoveredModels: [],
                    modelDiscoverySupported: false,
                    failureKind: nil
                )
            }
            if http.statusCode == 401 || http.statusCode == 403 {
                return ConnectivityProbeResult(status: .rejected, failureKind: .authRejected)
            }
            return ConnectivityProbeResult(status: .unreachable, failureKind: .unreachable)
        } catch {
            let kind: ProbeFailureKind = EndpointPolicy.isLoopbackHost(credentials.baseURL)
                ? .localServiceOffline
                : .unreachable
            return ConnectivityProbeResult(status: .unreachable, failureKind: kind)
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
