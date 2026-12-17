import Foundation

public enum APIKeyDetectionResult: Sendable, Equatable {
    case matched(ProviderPresetID)
    case ambiguous([ProviderPresetID])
    case unknown
}

public enum APIKeyProviderDetector {
    /// Pure local prefix check. Returns `nil` when the trimmed text is empty.
    /// Never performs network I/O and never embeds the key or a URL in the result.
    public static func detect(from rawKey: String) -> APIKeyDetectionResult? {
        let trimmed = stripMatchingQuotes(rawKey.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !trimmed.isEmpty else { return nil }

        if trimmed.hasPrefix("sk-ant-") {
            return .matched(.anthropic)
        }
        if trimmed.hasPrefix("sk-or-v1-") {
            return .matched(.openrouter)
        }
        if trimmed.hasPrefix("sk-proj-") || trimmed.hasPrefix("sk-svcacct-") || trimmed.hasPrefix("sk-admin-") {
            return .matched(.openai)
        }
        if trimmed.hasPrefix("gsk_") {
            return .matched(.groq)
        }
        if trimmed.hasPrefix("AIza") {
            return .matched(.gemini)
        }
        if trimmed.hasPrefix("xai-") {
            return .matched(.xai)
        }
        if isBigModelKeyFormat(trimmed) {
            return .matched(.bigmodel)
        }
        if trimmed.hasPrefix("sk-") {
            return .ambiguous([.openai, .deepseek, .kimi, .siliconflow, .dashscope])
        }
        return .unknown
    }

    private static func stripMatchingQuotes(_ value: String) -> String {
        guard value.count >= 2 else { return value }
        if (value.hasPrefix("\"") && value.hasSuffix("\""))
            || (value.hasPrefix("'") && value.hasSuffix("'"))
        {
            return String(value.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return value
    }

    private static func isBigModelKeyFormat(_ value: String) -> Bool {
        let parts = value.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2 else { return false }
        let prefix = parts[0]
        let secret = parts[1]
        guard prefix.count == 32, !secret.isEmpty else { return false }
        return prefix.allSatisfy { $0.isHexDigit }
    }
}
