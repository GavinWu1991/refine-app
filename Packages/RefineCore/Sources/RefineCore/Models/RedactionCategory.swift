import Foundation

public enum RedactionTier: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case tier1Secrets
    case tier2PII
    case tier3Custom
}

public enum EmailRedactionMode: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case preserveOnly
    case redact

    public var title: String {
        switch self {
        case .preserveOnly: return "仅防改写"
        case .redact: return "脱敏隐藏"
        }
    }
}

public enum RedactionDisplayMode: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case masked
    case original

    public var title: String {
        switch self {
        case .masked: return "显示脱敏"
        case .original: return "显示原文"
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        self = Self(rawValue: raw) ?? .masked
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

public enum RedactionCategory: Sendable, Equatable, Hashable, Codable {
    case apiKey
    case privateKey
    case jwt
    case connectionURI
    case password
    case highEntropyToken
    case idCard
    case passport
    case ssn
    case bankCard
    case phone
    case email
    case ipAddress
    case macAddress
    case url
    case filePath
    case personName
    case organizationName
    case placeName
    case custom(CustomRedactionTag)

    public var tier: RedactionTier {
        switch self {
        case .apiKey, .privateKey, .jwt, .connectionURI, .password, .highEntropyToken:
            return .tier1Secrets
        case .idCard, .passport, .ssn, .bankCard, .phone, .email, .ipAddress, .macAddress, .url, .filePath, .personName, .organizationName, .placeName:
            return .tier2PII
        case .custom:
            return .tier3Custom
        }
    }

    public var placeholderPrefix: String {
        switch self {
        case .apiKey: return "SECRET_API_KEY"
        case .privateKey: return "SECRET_PRIVATE_KEY"
        case .jwt: return "SECRET_JWT"
        case .connectionURI: return "SECRET_CONN_URI"
        case .password: return "SECRET_PASSWORD"
        case .highEntropyToken: return "SECRET_TOKEN"
        case .idCard: return "PII_ID_CARD"
        case .passport: return "PII_PASSPORT"
        case .ssn: return "PII_SSN"
        case .bankCard: return "PII_BANK_CARD"
        case .phone: return "PII_PHONE"
        case .email: return "PII_EMAIL"
        case .ipAddress: return "PII_IP"
        case .macAddress: return "PII_MAC"
        case .url: return "META_URL"
        case .filePath: return "META_PATH"
        case .personName: return "PII_PERSON"
        case .organizationName: return "PII_ORG"
        case .placeName: return "PII_PLACE"
        case .custom(let tag): return "CUSTOM_\(tag.placeholderSegment)"
        }
    }

    public var displayName: String {
        switch self {
        case .apiKey: return "API 密钥"
        case .privateKey: return "私钥"
        case .jwt: return "访问令牌"
        case .connectionURI: return "数据库连接串"
        case .password: return "明文密码"
        case .highEntropyToken: return "高熵令牌"
        case .idCard: return "身份证号"
        case .passport: return "护照号"
        case .ssn: return "社保号"
        case .bankCard: return "银行卡号"
        case .phone: return "手机号"
        case .email: return "邮箱"
        case .ipAddress: return "内网 IP"
        case .macAddress: return "MAC 地址"
        case .url: return "链接"
        case .filePath: return "文件路径"
        case .personName: return "人名"
        case .organizationName: return "组织名"
        case .placeName: return "地名"
        case .custom(let tag): return "自定义·\(tag.displayName)"
        }
    }

    public var isBuiltInHighRisk: Bool {
        switch self {
        case .apiKey, .privateKey, .jwt, .connectionURI, .password, .bankCard, .highEntropyToken:
            return true
        case .custom(let tag):
            return tag == .secret
        case .idCard, .passport, .ssn, .phone, .email, .ipAddress, .macAddress, .url, .filePath, .personName, .organizationName, .placeName:
            return false
        }
    }
}

public enum RedactionSource: Sendable, Equatable, Hashable {
    case builtIn
    case systemNER
    case localModel
    case custom(ruleID: String)

    public var isCustom: Bool {
        if case .custom = self { return true }
        return false
    }

    public var originLabel: String {
        switch self {
        case .builtIn: return "规则与高熵"
        case .systemNER: return "系统命名实体"
        case .localModel: return "端侧小模型"
        case .custom: return "自定义"
        }
    }
}

public struct ExternalRedactionSpan: Sendable, Equatable {
    public var range: Range<String.Index>
    public var category: RedactionCategory
    public var source: RedactionSource

    public init(range: Range<String.Index>, category: RedactionCategory, source: RedactionSource) {
        self.range = range
        self.category = category
        self.source = source
    }
}

public struct RedactionPreferences: Codable, Sendable, Equatable {
    public var isEnabled: Bool
    public var protectSecretsInHistoryWhenDisabled: Bool
    public var enableTier1Secrets: Bool
    public var enableIDAndBankCard: Bool
    public var enablePhone: Bool
    public var emailMode: EmailRedactionMode
    public var enableNetworkIdentifiers: Bool
    public var enableURLAndPaths: Bool
    public var allowPlainURLInHistory: Bool
    public var enableSystemNER: Bool
    public var enableLocalPIIModel: Bool
    public var enableCustomLibrary: Bool
    public var maskCustomLibraryByDefault: Bool
    public var polishTextDisplay: RedactionDisplayMode
    public var historyTextDisplay: RedactionDisplayMode

    public static let `default` = RedactionPreferences(
        isEnabled: true,
        protectSecretsInHistoryWhenDisabled: true,
        enableTier1Secrets: true,
        enableIDAndBankCard: true,
        enablePhone: true,
        emailMode: .preserveOnly,
        enableNetworkIdentifiers: false,
        enableURLAndPaths: true,
        allowPlainURLInHistory: false,
        enableSystemNER: true,
        enableLocalPIIModel: false,
        enableCustomLibrary: true,
        maskCustomLibraryByDefault: false,
        polishTextDisplay: .masked,
        historyTextDisplay: .masked
    )

    public init(
        isEnabled: Bool = true,
        protectSecretsInHistoryWhenDisabled: Bool = true,
        enableTier1Secrets: Bool = true,
        enableIDAndBankCard: Bool = true,
        enablePhone: Bool = true,
        emailMode: EmailRedactionMode = .preserveOnly,
        enableNetworkIdentifiers: Bool = false,
        enableURLAndPaths: Bool = true,
        allowPlainURLInHistory: Bool = false,
        enableSystemNER: Bool = true,
        enableLocalPIIModel: Bool = false,
        enableCustomLibrary: Bool = true,
        maskCustomLibraryByDefault: Bool = false,
        polishTextDisplay: RedactionDisplayMode = .masked,
        historyTextDisplay: RedactionDisplayMode = .masked
    ) {
        self.isEnabled = isEnabled
        self.protectSecretsInHistoryWhenDisabled = protectSecretsInHistoryWhenDisabled
        self.enableTier1Secrets = enableTier1Secrets
        self.enableIDAndBankCard = enableIDAndBankCard
        self.enablePhone = enablePhone
        self.emailMode = emailMode
        self.enableNetworkIdentifiers = enableNetworkIdentifiers
        self.enableURLAndPaths = enableURLAndPaths
        self.allowPlainURLInHistory = allowPlainURLInHistory
        self.enableSystemNER = enableSystemNER
        self.enableLocalPIIModel = enableLocalPIIModel
        self.enableCustomLibrary = enableCustomLibrary
        self.maskCustomLibraryByDefault = maskCustomLibraryByDefault
        self.polishTextDisplay = polishTextDisplay
        self.historyTextDisplay = historyTextDisplay
    }

    private enum CodingKeys: String, CodingKey {
        case isEnabled
        case protectSecretsInHistoryWhenDisabled
        case enableTier1Secrets
        case enableIDAndBankCard
        case enablePhone
        case emailMode
        case enableNetworkIdentifiers
        case enableURLAndPaths
        case allowPlainURLInHistory
        case enableSystemNER
        case enableLocalPIIModel
        case enableCustomLibrary
        case maskCustomLibraryByDefault
        case polishTextDisplay
        case historyTextDisplay
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let d = Self.default
        self.isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? d.isEnabled
        self.protectSecretsInHistoryWhenDisabled = try container.decodeIfPresent(Bool.self, forKey: .protectSecretsInHistoryWhenDisabled) ?? d.protectSecretsInHistoryWhenDisabled
        self.enableTier1Secrets = try container.decodeIfPresent(Bool.self, forKey: .enableTier1Secrets) ?? d.enableTier1Secrets
        self.enableIDAndBankCard = try container.decodeIfPresent(Bool.self, forKey: .enableIDAndBankCard) ?? d.enableIDAndBankCard
        self.enablePhone = try container.decodeIfPresent(Bool.self, forKey: .enablePhone) ?? d.enablePhone
        self.emailMode = try container.decodeIfPresent(EmailRedactionMode.self, forKey: .emailMode) ?? d.emailMode
        self.enableNetworkIdentifiers = try container.decodeIfPresent(Bool.self, forKey: .enableNetworkIdentifiers) ?? d.enableNetworkIdentifiers
        self.enableURLAndPaths = try container.decodeIfPresent(Bool.self, forKey: .enableURLAndPaths) ?? d.enableURLAndPaths
        self.allowPlainURLInHistory = try container.decodeIfPresent(Bool.self, forKey: .allowPlainURLInHistory) ?? d.allowPlainURLInHistory
        self.enableSystemNER = try container.decodeIfPresent(Bool.self, forKey: .enableSystemNER) ?? d.enableSystemNER
        self.enableLocalPIIModel = try container.decodeIfPresent(Bool.self, forKey: .enableLocalPIIModel) ?? d.enableLocalPIIModel
        self.enableCustomLibrary = try container.decodeIfPresent(Bool.self, forKey: .enableCustomLibrary) ?? d.enableCustomLibrary
        self.maskCustomLibraryByDefault = try container.decodeIfPresent(Bool.self, forKey: .maskCustomLibraryByDefault) ?? d.maskCustomLibraryByDefault
        self.polishTextDisplay = try container.decodeIfPresent(RedactionDisplayMode.self, forKey: .polishTextDisplay) ?? d.polishTextDisplay
        self.historyTextDisplay = try container.decodeIfPresent(RedactionDisplayMode.self, forKey: .historyTextDisplay) ?? d.historyTextDisplay
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(isEnabled, forKey: .isEnabled)
        try container.encode(protectSecretsInHistoryWhenDisabled, forKey: .protectSecretsInHistoryWhenDisabled)
        try container.encode(enableTier1Secrets, forKey: .enableTier1Secrets)
        try container.encode(enableIDAndBankCard, forKey: .enableIDAndBankCard)
        try container.encode(enablePhone, forKey: .enablePhone)
        try container.encode(emailMode, forKey: .emailMode)
        try container.encode(enableNetworkIdentifiers, forKey: .enableNetworkIdentifiers)
        try container.encode(enableURLAndPaths, forKey: .enableURLAndPaths)
        try container.encode(allowPlainURLInHistory, forKey: .allowPlainURLInHistory)
        try container.encode(enableSystemNER, forKey: .enableSystemNER)
        try container.encode(enableLocalPIIModel, forKey: .enableLocalPIIModel)
        try container.encode(enableCustomLibrary, forKey: .enableCustomLibrary)
        try container.encode(maskCustomLibraryByDefault, forKey: .maskCustomLibraryByDefault)
        try container.encode(polishTextDisplay, forKey: .polishTextDisplay)
        try container.encode(historyTextDisplay, forKey: .historyTextDisplay)
    }
}

public struct RedactionMatch: Sendable, Equatable {
    public var sourceRange: Range<String.Index>
    public var redactedRange: Range<String.Index>
    public var placeholder: String
    public var maskedDisplay: String
    public var category: RedactionCategory
    public var source: RedactionSource
    public var isHighRisk: Bool

    public init(
        sourceRange: Range<String.Index>,
        redactedRange: Range<String.Index>,
        placeholder: String,
        maskedDisplay: String,
        category: RedactionCategory,
        source: RedactionSource,
        isHighRisk: Bool
    ) {
        self.sourceRange = sourceRange
        self.redactedRange = redactedRange
        self.placeholder = placeholder
        self.maskedDisplay = maskedDisplay
        self.category = category
        self.source = source
        self.isHighRisk = isHighRisk
    }
}

public struct RedactionCategorySummary: Sendable, Equatable, Identifiable {
    public var id: String { "\(category.placeholderPrefix)-\(sourceOrigin)" }
    public var category: RedactionCategory
    public var isCustom: Bool
    public var sourceOrigin: String
    public var count: Int

    public init(
        category: RedactionCategory,
        isCustom: Bool,
        sourceOrigin: String? = nil,
        count: Int
    ) {
        self.category = category
        self.isCustom = isCustom
        self.sourceOrigin = sourceOrigin ?? (isCustom ? "自定义" : "规则与高熵")
        self.count = count
    }
}

/// In-memory-only bidirectional mapping for a single polish session.
/// Intentionally NOT `Codable` and redacts all original values from string descriptions.
public struct SessionRedactionMap: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    public struct Entry: Sendable, Equatable {
        public let placeholder: String
        public let originalText: String
        public let maskedDisplay: String
        public let category: RedactionCategory
        public let source: RedactionSource
        public let isHighRisk: Bool
        public let occurrenceCount: Int

        public init(
            placeholder: String,
            originalText: String,
            maskedDisplay: String,
            category: RedactionCategory,
            source: RedactionSource,
            isHighRisk: Bool,
            occurrenceCount: Int
        ) {
            self.placeholder = placeholder
            self.originalText = originalText
            self.maskedDisplay = maskedDisplay
            self.category = category
            self.source = source
            self.isHighRisk = isHighRisk
            self.occurrenceCount = occurrenceCount
        }
    }

    public let entries: [String: Entry]

    public static let empty = SessionRedactionMap(entries: [:])

    public init(entries: [String: Entry]) {
        self.entries = entries
    }

    public var isEmpty: Bool { entries.isEmpty }
    public var count: Int { entries.count }

    public var hasHighRiskEntries: Bool {
        entries.values.contains { $0.isHighRisk }
    }

    public var description: String {
        "SessionRedactionMap(count: \(entries.count))"
    }

    public var debugDescription: String {
        "SessionRedactionMap(count: \(entries.count), placeholders: \(entries.keys.sorted()))"
    }
}

public struct RedactionResult: Sendable, Equatable {
    public let originalText: String
    public let redactedText: String
    public let matches: [RedactionMatch]
    public let map: SessionRedactionMap
    public let categoryCounts: [RedactionCategorySummary]

    public var hasRedactions: Bool { !matches.isEmpty }
    public var totalRedactedCount: Int { matches.count }

    public init(
        originalText: String,
        redactedText: String,
        matches: [RedactionMatch],
        map: SessionRedactionMap,
        categoryCounts: [RedactionCategorySummary]
    ) {
        self.originalText = originalText
        self.redactedText = redactedText
        self.matches = matches
        self.map = map
        self.categoryCounts = categoryCounts
    }

    public static func unchanged(_ text: String) -> RedactionResult {
        RedactionResult(
            originalText: text,
            redactedText: text,
            matches: [],
            map: .empty,
            categoryCounts: []
        )
    }
}
