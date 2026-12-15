import Foundation

/// Controls which inference acceleration strategies apply to a streaming request.
public enum PolishAccelerationMode: String, Sendable, Equatable, Hashable {
    case polish
    case syntaxFix
    case translation
    case disabled

    public var isPolishOrSyntaxFix: Bool {
        self == .polish || self == .syntaxFix
    }
}

/// Canonical key identifying a provider endpoint and model pair in memory.
public struct EndpointCapabilityKey: Hashable, Sendable {
    public let normalizedBaseURL: String
    public let model: String

    public init(baseURL: URL, model: String) {
        self.normalizedBaseURL = Self.normalizeBaseURL(baseURL)
        self.model = model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    public init(normalizedBaseURL: String, model: String) {
        self.normalizedBaseURL = normalizedBaseURL
        self.model = model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    public static func normalizeBaseURL(_ url: URL) -> String {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        }
        components.scheme = components.scheme?.lowercased()
        components.host = components.host?.lowercased()
        components.query = nil
        components.fragment = nil
        var raw = components.string ?? url.absoluteString
        while raw.hasSuffix("/") {
            raw.removeLast()
        }
        return raw
    }
}

/// Session-scoped endpoint acceleration compatibility flags.
public struct EndpointAccelerationCapabilities: Sendable, Equatable {
    public var supportsStreamOptions: Bool
    public var supportsReasoningEffort: Bool
    public var supportsEnableThinking: Bool
    public var supportsPredictedOutputs: Bool
    public var supportsPromptCacheKey: Bool
    public var supportsMaxCompletionTokens: Bool
    public var supportsAnthropicSystemCacheControl: Bool

    public init(
        supportsStreamOptions: Bool = true,
        supportsReasoningEffort: Bool = true,
        supportsEnableThinking: Bool = true,
        supportsPredictedOutputs: Bool = true,
        supportsPromptCacheKey: Bool = true,
        supportsMaxCompletionTokens: Bool = true,
        supportsAnthropicSystemCacheControl: Bool = true
    ) {
        self.supportsStreamOptions = supportsStreamOptions
        self.supportsReasoningEffort = supportsReasoningEffort
        self.supportsEnableThinking = supportsEnableThinking
        self.supportsPredictedOutputs = supportsPredictedOutputs
        self.supportsPromptCacheKey = supportsPromptCacheKey
        self.supportsMaxCompletionTokens = supportsMaxCompletionTokens
        self.supportsAnthropicSystemCacheControl = supportsAnthropicSystemCacheControl
    }
}

public enum EndpointCapabilityFlag: Sendable, Equatable {
    case streamOptions
    case reasoningEffort
    case enableThinking
    case predictedOutputs
    case promptCacheKey
    case maxCompletionTokens
    case anthropicSystemCacheControl
}

/// Strictly in-memory capability store remembering HTTP 400 parameter downgrades.
public final class EndpointCapabilityStore: @unchecked Sendable {
    public static let shared = EndpointCapabilityStore()

    private let lock = NSLock()
    private var entries: [EndpointCapabilityKey: EndpointAccelerationCapabilities] = [:]

    public init() {}

    public func capabilities(for key: EndpointCapabilityKey) -> EndpointAccelerationCapabilities {
        lock.lock()
        defer { lock.unlock() }
        return entries[key] ?? EndpointAccelerationCapabilities()
    }

    public func markUnsupported(_ flag: EndpointCapabilityFlag, for key: EndpointCapabilityKey) {
        lock.lock()
        defer { lock.unlock() }
        var current = entries[key] ?? EndpointAccelerationCapabilities()
        switch flag {
        case .streamOptions:
            current.supportsStreamOptions = false
        case .reasoningEffort:
            current.supportsReasoningEffort = false
        case .enableThinking:
            current.supportsEnableThinking = false
        case .predictedOutputs:
            current.supportsPredictedOutputs = false
        case .promptCacheKey:
            current.supportsPromptCacheKey = false
        case .maxCompletionTokens:
            current.supportsMaxCompletionTokens = false
        case .anthropicSystemCacheControl:
            current.supportsAnthropicSystemCacheControl = false
        }
        entries[key] = current
    }

    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        entries.removeAll()
    }
}

/// Computes a bounded output token budget proportional to input length.
public enum DynamicTokenBudget {
    public static let minimumTokens = 256
    public static let maximumTokens = 8192

    public static func maxOutputTokens(for sourceText: String) -> Int {
        let estimatedInput = max(1, TokenEstimator.estimateTokens(text: sourceText))
        let budgeted = estimatedInput * 2
        return min(maximumTokens, max(minimumTokens, budgeted))
    }
}
