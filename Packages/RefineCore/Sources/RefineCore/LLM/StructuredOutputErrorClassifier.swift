import Foundation

public enum StructuredOutputHTTP4xxKind: Sendable, Equatable {
    case unsupportedJSONSchema
    case clientContractError
}

public enum StructuredOutputErrorClassifier {
    private static let negativeAuthTerms = [
        "invalid_api_key",
        "incorrect api key",
        "unauthorized",
        "authentication",
        "invalid key",
        "permission denied",
    ]

    private static let negativeQuotaAndRateTerms = [
        "insufficient_quota",
        "quota",
        "billing",
        "credit",
        "balance",
        "rate_limit",
        "rate limit",
        "too many requests",
    ]

    private static let negativeModelAndContextTerms = [
        "model_not_found",
        "model not found",
        "context_length",
        "maximum context",
        "token limit",
        "max_tokens",
    ]

    private static let targetTerms = [
        "json_schema",
        "response_format",
        "structured output",
        "structured_output",
        "structured outputs",
    ]

    private static let strongUnsupportedSignals = [
        "not supported",
        "unsupported",
        "unknown variant",
        "invalid variant",
        "not available",
        "not enabled",
        "only supports",
        "must be one of",
        "does not support",
        "doesn't support",
        "unavailable",
    ]

    private static let additionalUnsupportedSignals = [
        "unrecognized",
        "not allowed",
        "invalid type",
    ]

    private static let schemaDefectTerms = [
        "additionalproperties",
        "invalid schema",
        "schema validation",
        "invalid_json_schema",
    ]

    public static func classifyOpenAIError(
        statusCode: Int,
        bodyText: String,
        usedJSONSchema: Bool
    ) -> StructuredOutputHTTP4xxKind {
        guard usedJSONSchema, statusCode == 400 || statusCode == 422 else {
            return .clientContractError
        }

        let searchable = buildSearchableText(from: bodyText)
        guard !searchable.isEmpty else {
            return .clientContractError
        }

        if matchesNegativeExclusion(searchable) {
            return .clientContractError
        }

        let hasTarget = targetTerms.contains { searchable.contains($0) }
        guard hasTarget else {
            return .clientContractError
        }

        let hasStrongUnsupported = strongUnsupportedSignals.contains { searchable.contains($0) }
        if hasStrongUnsupported {
            return .unsupportedJSONSchema
        }

        let hasSchemaDefect = schemaDefectTerms.contains { searchable.contains($0) }
        if hasSchemaDefect {
            return .clientContractError
        }

        let hasAdditionalUnsupported = additionalUnsupportedSignals.contains { searchable.contains($0) }
        return hasAdditionalUnsupported ? .unsupportedJSONSchema : .clientContractError
    }

    private static func matchesNegativeExclusion(_ text: String) -> Bool {
        if negativeAuthTerms.contains(where: { text.contains($0) }) {
            return true
        }
        if negativeQuotaAndRateTerms.contains(where: { text.contains($0) }) {
            return true
        }
        if negativeModelAndContextTerms.contains(where: { text.contains($0) }) {
            return true
        }
        if text.contains("model") && text.contains("does not exist") {
            return true
        }
        return false
    }

    private static func buildSearchableText(from bodyText: String) -> String {
        let prefix = String(bodyText.prefix(4_000))
        var fragments: [String] = [prefix]

        if let data = prefix.data(using: .utf8),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            collectStrings(from: root, into: &fragments)
        }
        return fragments.joined(separator: " ").lowercased()
    }

    private static func collectStrings(from object: [String: Any], into fragments: inout [String]) {
        for key in ["message", "code", "type", "param"] {
            if let value = object[key] as? String {
                fragments.append(value)
            }
        }
        if let error = object["error"] as? [String: Any] {
            for key in ["message", "code", "type", "param"] {
                if let value = error[key] as? String {
                    fragments.append(value)
                }
            }
        }
        if let detail = object["detail"] as? String {
            fragments.append(detail)
        } else if let details = object["detail"] as? [[String: Any]] {
            for item in details {
                if let msg = item["msg"] as? String {
                    fragments.append(msg)
                }
                if let type = item["type"] as? String {
                    fragments.append(type)
                }
            }
        }
    }
}
