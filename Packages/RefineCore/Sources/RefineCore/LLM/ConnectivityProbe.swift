import Foundation

public struct ConnectivityProbe: Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func check(_ credentials: LLMCredentials) async -> ConnectivityStatus {
        let path = switch credentials.provider {
        case .openai: "models"
        case .anthropic: "v1/models"
        }
        guard let url = LLMHTTP.endpoint(base: credentials.baseURL, path: path) else {
            return .unreachable
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        switch credentials.provider {
        case .openai:
            request.setValue("Bearer \(credentials.apiKey)", forHTTPHeaderField: "Authorization")
        case .anthropic:
            request.setValue(credentials.apiKey, forHTTPHeaderField: "x-api-key")
            request.setValue(LLMHTTP.anthropicVersion, forHTTPHeaderField: "anthropic-version")
        }
        do {
            let (_, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { return .unreachable }
            return ConnectivityStatus.classify(httpStatus: http.statusCode)
        } catch {
            return .unreachable
        }
    }
}
