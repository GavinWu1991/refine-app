import Foundation

public enum ModelProvider: String, Sendable, Codable, CaseIterable, Identifiable {
    case openai
    case anthropic

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .openai: "OpenAI 兼容"
        case .anthropic: "Anthropic"
        }
    }

    public var defaultBaseURL: URL {
        switch self {
        case .openai:
            URL(string: "https://api.openai.com/v1")!
        case .anthropic:
            URL(string: "https://api.anthropic.com")!
        }
    }

    public var defaultModel: String {
        switch self {
        case .openai: "gpt-4o-mini"
        case .anthropic: "claude-sonnet-4-5"
        }
    }
}

public struct LLMCredentials: Sendable, Equatable {
    public var provider: ModelProvider
    public var apiKey: String
    public var baseURL: URL
    public var model: String

    public init(provider: ModelProvider, apiKey: String, baseURL: URL, model: String) {
        self.provider = provider
        self.apiKey = apiKey
        self.baseURL = baseURL
        self.model = model
    }
}

public protocol ModelCredentialProviding: Sendable {
    func credentials(for provider: ModelProvider) throws -> LLMCredentials?
}

public protocol APIKeyStore: Sendable {
    func load(provider: ModelProvider) throws -> String?
    func save(key: String, provider: ModelProvider) throws
    func delete(provider: ModelProvider) throws
}
