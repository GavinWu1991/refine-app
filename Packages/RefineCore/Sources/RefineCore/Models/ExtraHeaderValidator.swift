import Foundation

public enum ExtraHeaderValidationError: Error, Sendable, Equatable {
    case emptyName
    case invalidCharacters(name: String)
    case forbiddenAuthHeader(name: String)
}

public enum ExtraHeaderValidator {
    private static let forbiddenAuthNames: Set<String> = [
        "authorization",
        "x-api-key",
        "proxy-authorization",
    ]

    private static let reservedProtocolNames: Set<String> = [
        "content-type",
        "accept",
        "anthropic-version",
    ]

    public static func isForbiddenAuthHeader(_ name: String) -> Bool {
        let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return forbiddenAuthNames.contains(normalized)
    }

    public static func validate(_ headers: [String: String]) throws -> [String: String] {
        var result: [String: String] = [:]
        for (rawKey, rawValue) in headers {
            let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if key.isEmpty {
                throw ExtraHeaderValidationError.emptyName
            }
            if key.contains(where: { $0.isWhitespace || $0 == ":" || $0 == "\r" || $0 == "\n" }) {
                throw ExtraHeaderValidationError.invalidCharacters(name: key)
            }
            if isForbiddenAuthHeader(key) {
                throw ExtraHeaderValidationError.forbiddenAuthHeader(name: key)
            }
            let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if value.contains("\r") || value.contains("\n") {
                throw ExtraHeaderValidationError.invalidCharacters(name: key)
            }
            result[key] = value
        }
        return result
    }

    /// Defensive filter when applying headers to an outgoing `URLRequest`:
    /// strips forbidden auth headers, reserved protocol headers, and malformed entries.
    public static func sanitizeForRequest(_ headers: [String: String]) -> [String: String] {
        var sanitized: [String: String] = [:]
        for (rawKey, rawValue) in headers {
            let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { continue }
            guard !key.contains(where: { $0.isWhitespace || $0 == ":" || $0 == "\r" || $0 == "\n" }) else { continue }
            let lower = key.lowercased()
            guard !forbiddenAuthNames.contains(lower), !reservedProtocolNames.contains(lower) else { continue }
            let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.contains("\r"), !value.contains("\n") else { continue }
            sanitized[key] = value
        }
        return sanitized
    }
}
