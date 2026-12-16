import Foundation

public enum ProviderProtocol: String, Sendable, Codable, Equatable {
    case openaiCompatible
    case anthropic
}

public enum ProviderCategory: String, Sendable, Codable, Equatable, CaseIterable, Identifiable {
    case cloud
    case local
    case custom

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .cloud: "云端平台"
        case .local: "本地模型"
        case .custom: "自定义兼容"
        }
    }
}

public enum StructuredOutputMode: String, Sendable, Codable, Equatable, CaseIterable, Identifiable {
    case auto
    case strictJsonSchema
    case jsonObject

    public static let allCases: [StructuredOutputMode] = [.auto, .strictJsonSchema, .jsonObject]

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .auto: "自动适配"
        case .strictJsonSchema: "严格结构化"
        case .jsonObject: "兼容 JSON"
        }
    }
}

public struct ProviderPresetID: RawRepresentable, Hashable, Sendable, Codable, Identifiable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public var id: String { rawValue }

    // Legacy raw values preserved 100% for Keychain, UserDefaults, and SQLite compatibility.
    public static let openai = ProviderPresetID(rawValue: "openai")
    public static let anthropic = ProviderPresetID(rawValue: "anthropic")

    // International cloud presets
    public static let openrouter = ProviderPresetID(rawValue: "openrouter")
    public static let groq = ProviderPresetID(rawValue: "groq")
    public static let gemini = ProviderPresetID(rawValue: "gemini")
    public static let requesty = ProviderPresetID(rawValue: "requesty")
    public static let xai = ProviderPresetID(rawValue: "xai")

    // China & Chinese-friendly cloud presets
    public static let siliconflow = ProviderPresetID(rawValue: "siliconflow")
    public static let deepseek = ProviderPresetID(rawValue: "deepseek")
    public static let dashscope = ProviderPresetID(rawValue: "dashscope")
    public static let bigmodel = ProviderPresetID(rawValue: "bigmodel")
    public static let kimi = ProviderPresetID(rawValue: "kimi")

    // Local inference service presets (Phase 1)
    public static let ollama = ProviderPresetID(rawValue: "ollama")
    public static let lmStudio = ProviderPresetID(rawValue: "lm_studio")
    public static let llamaCpp = ProviderPresetID(rawValue: "llama_cpp")

    // Custom OpenAI-compatible endpoint
    public static let customOpenAI = ProviderPresetID(rawValue: "custom_openai")
}

public extension ProviderPresetID {
    static var allCases: [ProviderPresetID] {
        ProviderCatalog.allPresets.map(\.id)
    }

    var preset: ProviderPreset? {
        ProviderCatalog.preset(for: self)
    }

    var displayName: String {
        preset?.displayName ?? rawValue
    }

    var defaultBaseURL: URL {
        preset?.defaultBaseURL ?? URL(string: "https://api.openai.com/v1")!
    }

    var defaultModel: String {
        preset?.defaultModel ?? ""
    }
}

public typealias ModelProvider = ProviderPresetID

public struct LLMCredentials: Sendable, Equatable {
    public var provider: ProviderPresetID
    public var wireProtocol: ProviderProtocol
    public var apiKey: String
    public var baseURL: URL
    public var model: String
    public var structuredOutputMode: StructuredOutputMode
    public var supportsStreamObfuscationOption: Bool
    public var extraHeaders: [String: String]

    public init(
        provider: ProviderPresetID,
        wireProtocol: ProviderProtocol? = nil,
        apiKey: String,
        baseURL: URL,
        model: String,
        structuredOutputMode: StructuredOutputMode? = nil,
        supportsStreamObfuscationOption: Bool? = nil,
        extraHeaders: [String: String] = [:]
    ) {
        let preset = ProviderCatalog.preset(for: provider)
        self.provider = provider
        self.wireProtocol = wireProtocol ?? preset?.wireProtocol ?? .openaiCompatible
        self.apiKey = apiKey
        self.baseURL = baseURL
        self.model = model
        self.structuredOutputMode = structuredOutputMode ?? preset?.structuredOutputMode ?? .auto
        self.supportsStreamObfuscationOption = supportsStreamObfuscationOption
            ?? preset?.supportsStreamObfuscationOption
            ?? false
        self.extraHeaders = extraHeaders
    }
}

public protocol ModelCredentialProviding: Sendable {
    func credentials(for provider: ProviderPresetID) throws -> LLMCredentials?
    func credentials(for provider: ProviderPresetID, modelOverride: String?) throws -> LLMCredentials?
}

public extension ModelCredentialProviding {
    func credentials(for provider: ProviderPresetID, modelOverride: String?) throws -> LLMCredentials? {
        guard var loaded = try credentials(for: provider) else { return nil }
        if let override = modelOverride?.trimmingCharacters(in: .whitespacesAndNewlines), !override.isEmpty {
            loaded.model = override
        }
        return loaded
    }
}

public protocol APIKeyStore: Sendable {
    func load(provider: ProviderPresetID) throws -> String?
    func save(key: String, provider: ProviderPresetID) throws
    func delete(provider: ProviderPresetID) throws
}

public enum ThinkingSuppressionStyle: Sendable, Equatable {
    case none
    case reasoningEffortNone
    case enableThinkingFalse
}

public extension LLMCredentials {
    /// Heuristic indicating which thinking-suppression parameter (if any) fits this model/endpoint.
    var thinkingSuppressionStyle: ThinkingSuppressionStyle {
        guard wireProtocol == .openaiCompatible else { return .none }
        let lowerModel = model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let lowerHost = baseURL.host?.lowercased() ?? ""

        if lowerModel.hasPrefix("o1")
            || lowerModel.hasPrefix("o3")
            || lowerModel.hasPrefix("o4")
            || lowerModel.hasPrefix("gpt-5")
            || lowerModel.contains("/o1")
            || lowerModel.contains("/o3")
            || lowerModel.contains("/o4")
            || lowerModel.contains("/gpt-5")
        {
            return .reasoningEffortNone
        }

        if lowerModel.contains("qwen3")
            || lowerModel.contains("deepseek-reasoner")
            || lowerModel.contains("deepseek-r1")
            || lowerModel.contains("glm-4.5")
            || lowerModel.contains("glm-4-think")
            || provider == .dashscope
            || lowerHost.contains("dashscope")
        {
            return .enableThinkingFalse
        }

        return .none
    }

    /// Heuristic indicating whether the model/endpoint can benefit from OpenAI-style `prediction`.
    var supportsPredictedOutputsHeuristic: Bool {
        guard wireProtocol == .openaiCompatible else { return false }
        if provider == .ollama || provider == .lmStudio || provider == .llamaCpp {
            return false
        }
        if thinkingSuppressionStyle == .reasoningEffortNone {
            return false
        }
        let lowerModel = model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lowerModel.contains("reasoner") || lowerModel.contains("-r1") {
            return false
        }
        return true
    }
}
