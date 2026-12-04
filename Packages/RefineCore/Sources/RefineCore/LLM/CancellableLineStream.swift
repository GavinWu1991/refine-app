import Foundation

enum CancellableLineStream {
    static func make(
        request: URLRequest,
        fallbackRequest: URLRequest? = nil,
        session: URLSession = PolishTransport.session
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
                    if http.statusCode == 400, let fallback = fallbackRequest {
                        var body = ""
                        for try await line in bytes.lines {
                            try Task.checkCancellation()
                            if !body.isEmpty { body.append("\n") }
                            body.append(line)
                            if body.count > 4_000 { break }
                        }
                        let lower = body.lowercased()
                        if lower.contains("stream_options") || lower.contains("include_usage") {
                            activeRequest = fallback
                            (bytes, response) = try await session.bytes(for: activeRequest)
                            try Task.checkCancellation()
                            guard let retryHTTP = response as? HTTPURLResponse else {
                                continuation.finish(throwing: PolishFailure.provider(message: "响应无法识别。"))
                                return
                            }
                            http = retryHTTP
                        } else {
                            continuation.finish(throwing: PolishFailure.classify(httpStatus: http.statusCode, body: body))
                            return
                        }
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

enum LLMHTTP {
    static let anthropicVersion = "2026-10-21"

    static func endpoint(base: URL, path: String) -> URL? {
        var root = base.absoluteString
        if root.hasSuffix("/") { root.removeLast() }
        let suffix = path.hasPrefix("/") ? path : "/" + path
        return URL(string: root + suffix)
    }

    static func jsonBody(_ object: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: object)
    }
}
