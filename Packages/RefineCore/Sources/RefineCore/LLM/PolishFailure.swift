import Foundation

/// Why one tone's polish stream did not produce a usable result.
///
/// Carries no request headers, keys, or response bodies. `provider` holds only the
/// server's own `error.message`, truncated to 200 characters.
public enum PolishFailure: Error, Sendable, Equatable {
    case authRejected
    case quotaExhausted
    case rateLimited
    case serverError
    case timedOut
    case network
    case provider(message: String)
    case emptyOrMalformed

    public static func classify(httpStatus: Int, body: String) -> PolishFailure {
        switch httpStatus {
        case 401, 403:
            return .authRejected
        case 402:
            return .quotaExhausted
        case 429:
            let lowered = body.lowercased()
            if lowered.contains("insufficient_quota") || lowered.contains("credit") {
                return .quotaExhausted
            }
            return .rateLimited
        case 500...599:
            return .serverError
        default:
            return .provider(message: serverMessage(in: body) ?? "请求被拒绝（HTTP \(httpStatus)）。")
        }
    }

    public static func classify(error: Error) -> PolishFailure {
        if let failure = error as? PolishFailure { return failure }
        if let url = error as? URLError {
            return url.code == .timedOut ? .timedOut : .network
        }
        return .provider(message: "请求失败。")
    }

    /// `CancellationError` and URLSession's `.cancelled` are not failures; they must not be classified.
    public static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let url = error as? URLError, url.code == .cancelled { return true }
        return false
    }

    static func serverMessage(in body: String) -> String? {
        guard let data = body.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let error = object["error"] as? [String: Any],
              let message = error["message"] as? String,
              !message.isEmpty
        else { return nil }
        return String(message.prefix(200))
    }
}
