import Foundation

public enum APIKeyDetectionResult: Sendable, Equatable {
    case matched(ProviderPresetID)
    case ambiguous([ProviderPresetID])
    case unknown
}

public enum APIKeyProviderDetector {
    /// Local prefix check. Returns nil when the trimmed text is empty.
    /// The result never includes the key or a URL.
    public static func detect(from rawKey: String) -> APIKeyDetectionResult? {
        let trimmed = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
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
        if trimmed.hasPrefix("sk-") {
            return .ambiguous([.openai, .deepseek, .kimi, .siliconflow, .dashscope])
        }
        return .unknown
    }
}
