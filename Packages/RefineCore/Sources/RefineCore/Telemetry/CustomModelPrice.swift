import Foundation

public enum PricingCurrency: String, Codable, Sendable, Equatable, CaseIterable, Identifiable {
    case usd = "USD"
    case cny = "CNY"

    public var id: String { rawValue }

    public var symbol: String {
        switch self {
        case .usd: "$"
        case .cny: "¥"
        }
    }
}

public enum PricingProvenance: String, Codable, Sendable, Equatable {
    case localFree
    case custom
    case exactCatalog
    case familyNormalized
    case heuristicGuess
    case unavailable

    public var isEstimated: Bool {
        self == .familyNormalized || self == .heuristicGuess
    }

    public var badgeLabel: String {
        switch self {
        case .localFree: "本地免费"
        case .custom: "自定义"
        case .exactCatalog: "精确目录"
        case .familyNormalized: "智能估算"
        case .heuristicGuess: "智能估算"
        case .unavailable: "暂无单价"
        }
    }
}

public struct CustomModelPrice: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public var providerID: String
    public var modelPattern: String
    public var currency: PricingCurrency
    public var inputPer1M: Double
    public var outputPer1M: Double
    public var cachedInputPer1M: Double?
    public var reasoningPer1M: Double?
    public var createdAt: String
    public var updatedAt: String
    public var deletedAt: String?

    public init(
        id: String = UUID().uuidString.lowercased(),
        providerID: String,
        modelPattern: String,
        currency: PricingCurrency = .usd,
        inputPer1M: Double,
        outputPer1M: Double,
        cachedInputPer1M: Double? = nil,
        reasoningPer1M: Double? = nil,
        createdAt: String = Timestamp.string(),
        updatedAt: String = Timestamp.string(),
        deletedAt: String? = nil
    ) {
        self.id = id
        self.providerID = providerID
        self.modelPattern = modelPattern.trimmingCharacters(in: .whitespacesAndNewlines)
        self.currency = currency
        self.inputPer1M = max(0, inputPer1M)
        self.outputPer1M = max(0, outputPer1M)
        self.cachedInputPer1M = cachedInputPer1M.map { max(0, $0) }
        self.reasoningPer1M = reasoningPer1M.map { max(0, $0) }
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
    }
}
