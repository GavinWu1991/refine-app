import Foundation

enum CancellableLineStream {
    static func make(
        request: URLRequest,
        fallbackRequest: URLRequest? = nil,
        session: URLSession = PolishTransport.session
    ) -> AsyncThrowingStream<String, Error> {
        make(request: request, session: session, maxFallbacks: 1) { errorBody in
            guard let fallback = fallbackRequest else { return nil }
            if errorBody.contains("stream_options") || errorBody.contains("include_usage") {
                return fallback
            }
            return nil
        }
    }

    static func make(
        request: URLRequest,
        session: URLSession = PolishTransport.session,
        maxFallbacks: Int = 4,
        fallbackBuilder: (@Sendable (String) -> URLRequest?)? = nil
    ) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var activeRequest = request
                    var (bytes, response) = try await session.bytes(for: activeRequest)
                    try Task.checkCancellation()
                    guard var http = response as? HTTPURLResponse else {
                        continuation.finish(throwing: PolishFailure.provider(message: "响应无法识别。"))
                        return
                    }
                    var remainingFallbacks = max(0, maxFallbacks)
                    while http.statusCode == 400,
                          remainingFallbacks > 0,
                          let fallbackBuilder
                    {
                        var body = ""
                        for try await line in bytes.lines {
                            try Task.checkCancellation()
                            if !body.isEmpty { body.append("\n") }
                            body.append(line)
                            if body.count > 4_000 { break }
                        }
                        let lower = body.lowercased()
                        guard let nextRequest = fallbackBuilder(lower) else {
                            continuation.finish(throwing: PolishFailure.classify(httpStatus: http.statusCode, body: body))
                            return
                        }
                        remainingFallbacks -= 1
                        activeRequest = nextRequest
                        (bytes, response) = try await session.bytes(for: activeRequest)
                        try Task.checkCancellation()
                        guard let retryHTTP = response as? HTTPURLResponse else {
                            continuation.finish(throwing: PolishFailure.provider(message: "响应无法识别。"))
                            return
                        }
                        http = retryHTTP
                    }
                    guard (200..<300).contains(http.statusCode) else {
                        var body = ""
                        for try await line in bytes.lines {
                            try Task.checkCancellation()
                            if !body.isEmpty { body.append("\n") }
                            body.append(line)
                            if body.count > 4_000 { break }
                        }
                        // The body is only used to classify the failure; it is never forwarded.
                        continuation.finish(throwing: PolishFailure.classify(httpStatus: http.statusCode, body: body))
                        return
                    }
                    for try await line in bytes.lines {
                        try Task.checkCancellation()
                        continuation.yield(line)
                    }
                    continuation.finish()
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
}

public enum LLMHTTP {
    public static let anthropicVersion = "2026-10-21"

    public static func endpoint(base: URL, path: String) -> URL? {
        var root = base.absoluteString
        if root.hasSuffix("/") { root.removeLast() }
        let suffix = path.hasPrefix("/") ? path : "/" + path
        return URL(string: root + suffix)
    }

    public static func jsonBody(_ object: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: object)
    }

    /// Applies non-sensitive custom headers before protocol headers (`Content-Type`, `Accept`, auth)
    /// so authentication headers can never be overridden.
    public static func applyExtraHeaders(_ headers: [String: String], to request: inout URLRequest) {
        let sanitized = ExtraHeaderValidator.sanitizeForRequest(headers)
        for key in sanitized.keys.sorted() {
            if let value = sanitized[key] {
                request.setValue(value, forHTTPHeaderField: key)
            }
        }
    }
}
