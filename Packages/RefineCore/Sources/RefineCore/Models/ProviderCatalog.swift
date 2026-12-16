import Foundation

public enum ModelRole: String, Sendable, Codable, Equatable {
    case fastLoop
    case slowLoop
    case both

    public var label: String {
        switch self {
        case .fastLoop: "快速润色"
        case .slowLoop: "后台提炼"
        case .both: "通用"
        }
    }
}

public struct RecommendedModel: Sendable, Equatable, Identifiable {
    public var id: String
    public var label: String
    public var role: ModelRole
    public var note: String?

    public init(id: String, label: String, role: ModelRole, note: String? = nil) {
        self.id = id
        self.label = label
        self.role = role
        self.note = note
    }
}

public struct ProviderPreset: Sendable, Equatable, Identifiable {
    public let id: ProviderPresetID
    public let displayName: String
    public let category: ProviderCategory
    public let wireProtocol: ProviderProtocol
    public let defaultBaseURL: URL
    public let recommendedModels: [RecommendedModel]
    public let structuredOutputMode: StructuredOutputMode
    public let supportsStreamObfuscationOption: Bool
    public let requiresAPIKeyByDefault: Bool
    public let apiKeyHelpURL: URL?

    public var defaultModel: String {
        recommendedModels.first?.id ?? ""
    }

    /// First fast-loop recommendation, otherwise the first general-purpose model, otherwise the first entry.
    public var polishRecommendationID: String? {
        recommendedModels.first { $0.role == .fastLoop }?.id
            ?? recommendedModels.first { $0.role == .both }?.id
            ?? recommendedModels.first?.id
    }

    /// First slow-loop recommendation, otherwise the first general-purpose model, otherwise the polish recommendation.
    public var extractionRecommendationID: String? {
        recommendedModels.first { $0.role == .slowLoop }?.id
            ?? recommendedModels.first { $0.role == .both }?.id
            ?? polishRecommendationID
    }

    public init(
        id: ProviderPresetID,
        displayName: String,
        category: ProviderCategory,
        wireProtocol: ProviderProtocol,
        defaultBaseURL: URL,
        recommendedModels: [RecommendedModel],
        structuredOutputMode: StructuredOutputMode,
        supportsStreamObfuscationOption: Bool,
        requiresAPIKeyByDefault: Bool,
        apiKeyHelpURL: URL?
    ) {
        self.id = id
        self.displayName = displayName
        self.category = category
        self.wireProtocol = wireProtocol
        self.defaultBaseURL = defaultBaseURL
        self.recommendedModels = recommendedModels
        self.structuredOutputMode = structuredOutputMode
        self.supportsStreamObfuscationOption = supportsStreamObfuscationOption
        self.requiresAPIKeyByDefault = requiresAPIKeyByDefault
        self.apiKeyHelpURL = apiKeyHelpURL
    }
}

public enum ProviderCatalog {
    public static let allPresets: [ProviderPreset] = [
        // International cloud
        ProviderPreset(
            id: .openai,
            displayName: "OpenAI",
            category: .cloud,
            wireProtocol: .openaiCompatible,
            defaultBaseURL: URL(string: "https://api.openai.com/v1")!,
            recommendedModels: [
                RecommendedModel(id: "gpt-4o-mini", label: "gpt-4o-mini", role: .fastLoop, note: "低延迟日常润色"),
                RecommendedModel(id: "gpt-4o", label: "gpt-4o", role: .slowLoop, note: "结构化提炼与复杂改写"),
            ],
            structuredOutputMode: .strictJsonSchema,
            supportsStreamObfuscationOption: true,
            requiresAPIKeyByDefault: true,
            apiKeyHelpURL: URL(string: "https://platform.openai.com/api-keys")
        ),
        ProviderPreset(
            id: .anthropic,
            displayName: "Anthropic",
            category: .cloud,
            wireProtocol: .anthropic,
            defaultBaseURL: URL(string: "https://api.anthropic.com")!,
            recommendedModels: [
                RecommendedModel(id: "claude-sonnet-4-5", label: "claude-sonnet-4-5", role: .both, note: "润色与提炼兼顾"),
                RecommendedModel(id: "claude-haiku-4-5", label: "claude-haiku-4-5", role: .fastLoop, note: "极速响应"),
            ],
            structuredOutputMode: .strictJsonSchema,
            supportsStreamObfuscationOption: false,
            requiresAPIKeyByDefault: true,
            apiKeyHelpURL: URL(string: "https://console.anthropic.com/settings/keys")
        ),
        ProviderPreset(
            id: .openrouter,
            displayName: "OpenRouter",
            category: .cloud,
            wireProtocol: .openaiCompatible,
            defaultBaseURL: URL(string: "https://openrouter.ai/api/v1")!,
            recommendedModels: [
                RecommendedModel(id: "openai/gpt-4o-mini", label: "openai/gpt-4o-mini", role: .fastLoop),
                RecommendedModel(id: "anthropic/claude-sonnet-4", label: "anthropic/claude-sonnet-4", role: .slowLoop),
            ],
            structuredOutputMode: .auto,
            supportsStreamObfuscationOption: false,
            requiresAPIKeyByDefault: true,
            apiKeyHelpURL: URL(string: "https://openrouter.ai/keys")
        ),
        ProviderPreset(
            id: .groq,
            displayName: "Groq",
            category: .cloud,
            wireProtocol: .openaiCompatible,
            defaultBaseURL: URL(string: "https://api.groq.com/openai/v1")!,
            recommendedModels: [
                RecommendedModel(id: "llama-3.1-8b-instant", label: "llama-3.1-8b-instant", role: .fastLoop),
                RecommendedModel(id: "llama-3.3-70b-versatile", label: "llama-3.3-70b-versatile", role: .slowLoop),
            ],
            structuredOutputMode: .auto,
            supportsStreamObfuscationOption: false,
            requiresAPIKeyByDefault: true,
            apiKeyHelpURL: URL(string: "https://console.groq.com/keys")
        ),
        ProviderPreset(
            id: .gemini,
            displayName: "Google Gemini",
            category: .cloud,
            wireProtocol: .openaiCompatible,
            defaultBaseURL: URL(string: "https://generativelanguage.googleapis.com/v1beta/openai")!,
            recommendedModels: [
                RecommendedModel(id: "gemini-2.5-flash", label: "gemini-2.5-flash", role: .fastLoop, note: "低延迟日常润色"),
                RecommendedModel(id: "gemini-2.5-pro", label: "gemini-2.5-pro", role: .slowLoop, note: "复杂改写与提炼"),
            ],
            structuredOutputMode: .auto,
            supportsStreamObfuscationOption: false,
            requiresAPIKeyByDefault: true,
            apiKeyHelpURL: URL(string: "https://aistudio.google.com/apikey")
        ),
        ProviderPreset(
            id: .requesty,
            displayName: "Requesty",
            category: .cloud,
            wireProtocol: .openaiCompatible,
            defaultBaseURL: URL(string: "https://router.requesty.ai/v1")!,
            recommendedModels: [
                RecommendedModel(id: "openai/gpt-4o-mini", label: "openai/gpt-4o-mini", role: .fastLoop),
                RecommendedModel(id: "anthropic/claude-sonnet-4-5", label: "anthropic/claude-sonnet-4-5", role: .slowLoop),
            ],
            structuredOutputMode: .auto,
            supportsStreamObfuscationOption: false,
            requiresAPIKeyByDefault: true,
            apiKeyHelpURL: URL(string: "https://app.requesty.ai/api-keys")
        ),
        ProviderPreset(
            id: .xai,
            displayName: "xAI (Grok)",
            category: .cloud,
            wireProtocol: .openaiCompatible,
            defaultBaseURL: URL(string: "https://api.x.ai/v1")!,
            recommendedModels: [
                RecommendedModel(id: "grok-3-mini", label: "grok-3-mini", role: .fastLoop),
                RecommendedModel(id: "grok-3", label: "grok-3", role: .slowLoop),
            ],
            structuredOutputMode: .auto,
            supportsStreamObfuscationOption: false,
            requiresAPIKeyByDefault: true,
            apiKeyHelpURL: URL(string: "https://console.x.ai/")
        ),

        // China & Chinese-friendly cloud
        ProviderPreset(
            id: .siliconflow,
            displayName: "硅基流动 SiliconFlow",
            category: .cloud,
            wireProtocol: .openaiCompatible,
            defaultBaseURL: URL(string: "https://api.siliconflow.cn/v1")!,
            recommendedModels: [
                RecommendedModel(id: "Qwen/Qwen2.5-7B-Instruct", label: "Qwen/Qwen2.5-7B-Instruct", role: .fastLoop),
                RecommendedModel(id: "deepseek-ai/DeepSeek-V3", label: "deepseek-ai/DeepSeek-V3", role: .slowLoop),
            ],
            structuredOutputMode: .auto,
            supportsStreamObfuscationOption: false,
            requiresAPIKeyByDefault: true,
            apiKeyHelpURL: URL(string: "https://cloud.siliconflow.cn/account/ak")
        ),
        ProviderPreset(
            id: .deepseek,
            displayName: "DeepSeek",
            category: .cloud,
            wireProtocol: .openaiCompatible,
            defaultBaseURL: URL(string: "https://api.deepseek.com/v1")!,
            recommendedModels: [
                RecommendedModel(id: "deepseek-chat", label: "deepseek-chat", role: .both),
            ],
            structuredOutputMode: .jsonObject,
            supportsStreamObfuscationOption: false,
            requiresAPIKeyByDefault: true,
            apiKeyHelpURL: URL(string: "https://platform.deepseek.com/api_keys")
        ),
        ProviderPreset(
            id: .dashscope,
            displayName: "阿里云百炼",
            category: .cloud,
            wireProtocol: .openaiCompatible,
            defaultBaseURL: URL(string: "https://dashscope.aliyuncs.com/compatible-mode/v1")!,
            recommendedModels: [
                RecommendedModel(id: "qwen-turbo", label: "qwen-turbo", role: .fastLoop),
                RecommendedModel(id: "qwen-plus", label: "qwen-plus", role: .slowLoop),
            ],
            structuredOutputMode: .auto,
            supportsStreamObfuscationOption: false,
            requiresAPIKeyByDefault: true,
            apiKeyHelpURL: URL(string: "https://bailian.console.aliyun.com/")
        ),
        ProviderPreset(
            id: .bigmodel,
            displayName: "智谱 BigModel",
            category: .cloud,
            wireProtocol: .openaiCompatible,
            defaultBaseURL: URL(string: "https://open.bigmodel.cn/api/paas/v4")!,
            recommendedModels: [
                RecommendedModel(id: "glm-4-flash", label: "glm-4-flash", role: .fastLoop),
                RecommendedModel(id: "glm-4-plus", label: "glm-4-plus", role: .slowLoop),
            ],
            structuredOutputMode: .auto,
            supportsStreamObfuscationOption: false,
            requiresAPIKeyByDefault: true,
            apiKeyHelpURL: URL(string: "https://open.bigmodel.cn/usercenter/apikeys")
        ),
        ProviderPreset(
            id: .kimi,
            displayName: "月之暗面 Kimi",
            category: .cloud,
            wireProtocol: .openaiCompatible,
            defaultBaseURL: URL(string: "https://api.moonshot.cn/v1")!,
            recommendedModels: [
                RecommendedModel(id: "moonshot-v1-8k", label: "moonshot-v1-8k", role: .fastLoop),
                RecommendedModel(id: "moonshot-v1-32k", label: "moonshot-v1-32k", role: .slowLoop),
            ],
            structuredOutputMode: .auto,
            supportsStreamObfuscationOption: false,
            requiresAPIKeyByDefault: true,
            apiKeyHelpURL: URL(string: "https://platform.moonshot.cn/console/api-keys")
        ),

        // Local inference services (Phase 1)
        ProviderPreset(
            id: .ollama,
            displayName: "Ollama（本机）",
            category: .local,
            wireProtocol: .openaiCompatible,
            defaultBaseURL: URL(string: "http://127.0.0.1:11434/v1")!,
            recommendedModels: [
                RecommendedModel(id: "qwen2.5:1.5b", label: "qwen2.5:1.5b", role: .fastLoop, note: "1.5B 轻量极速"),
                RecommendedModel(id: "qwen2.5:7b", label: "qwen2.5:7b", role: .slowLoop, note: "7B 结构化更稳"),
            ],
            structuredOutputMode: .auto,
            supportsStreamObfuscationOption: false,
            requiresAPIKeyByDefault: false,
            apiKeyHelpURL: nil
        ),
        ProviderPreset(
            id: .lmStudio,
            displayName: "LM Studio（本机）",
            category: .local,
            wireProtocol: .openaiCompatible,
            defaultBaseURL: URL(string: "http://127.0.0.1:1234/v1")!,
            recommendedModels: [
                RecommendedModel(id: "qwen2.5-1.5b-instruct", label: "qwen2.5-1.5b-instruct", role: .fastLoop),
                RecommendedModel(id: "qwen2.5-7b-instruct", label: "qwen2.5-7b-instruct", role: .slowLoop),
            ],
            structuredOutputMode: .auto,
            supportsStreamObfuscationOption: false,
            requiresAPIKeyByDefault: false,
            apiKeyHelpURL: nil
        ),
        ProviderPreset(
            id: .llamaCpp,
            displayName: "llama.cpp server（本机）",
            category: .local,
            wireProtocol: .openaiCompatible,
            defaultBaseURL: URL(string: "http://127.0.0.1:8080/v1")!,
            recommendedModels: [
                RecommendedModel(id: "qwen2.5-1.5b-instruct", label: "qwen2.5-1.5b-instruct", role: .fastLoop),
                RecommendedModel(id: "qwen2.5-7b-instruct", label: "qwen2.5-7b-instruct", role: .slowLoop),
            ],
            structuredOutputMode: .auto,
            supportsStreamObfuscationOption: false,
            requiresAPIKeyByDefault: false,
            apiKeyHelpURL: nil
        ),

        // Custom OpenAI-compatible
        ProviderPreset(
            id: .customOpenAI,
            displayName: "自定义兼容端点",
            category: .custom,
            wireProtocol: .openaiCompatible,
            defaultBaseURL: URL(string: "https://api.example.com/v1")!,
            recommendedModels: [],
            structuredOutputMode: .auto,
            supportsStreamObfuscationOption: false,
            requiresAPIKeyByDefault: true,
            apiKeyHelpURL: nil
        ),
    ]

    public static func presets(in category: ProviderCategory) -> [ProviderPreset] {
        allPresets.filter { $0.category == category }
    }

    public static func preset(for id: ProviderPresetID) -> ProviderPreset? {
        allPresets.first { $0.id == id }
    }

    public static func displayName(forRawID raw: String?) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        return preset(for: ProviderPresetID(rawValue: raw))?.displayName ?? raw
    }
}
