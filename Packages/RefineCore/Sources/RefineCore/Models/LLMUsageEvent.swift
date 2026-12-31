import Foundation

public enum UsageLoopType: String, Codable, Sendable, CaseIterable, Equatable {
    case fast
    case slow
    case probe
    case syntaxFix = "syntax_fix"
    case consolidation
    case translation
    case reviewAssist = "review_assist"
    case writingCoach = "writing_coach"

    public var title: String {
        switch self {
        case .fast: "快速润色 (Fast Loop)"
        case .slow: "后台提炼 (Slow Loop)"
        case .probe: "连通性测试"
        case .syntaxFix: "语法纠错"
        case .consolidation: "整理归纳"
        case .translation: "划词翻译"
        case .reviewAssist: "复盘辅助"
        case .writingCoach: "写作教练辅助"
        }
    }
}

public enum UsageOutcome: String, Codable, Sendable, Equatable {
    case succeeded
    case cancelled
    case failed
    case truncated
}

public enum UsageSource: String, Codable, Sendable, Equatable {
    case providerReported = "provider_reported"
    case estimated
}

public enum BillingMode: String, Codable, Sendable, Equatable {
    case byok
    case localFree = "local_free"
    case credits
    case subscription

    /// Resolves the MVP billing mode for a provider preset (`local_free` for local models, `byok` otherwise).
    public static func resolve(for provider: ProviderPresetID) -> BillingMode {
        if ProviderCatalog.preset(for: provider)?.category == .local {
            return .localFree
        }
        return .byok
    }

    public static func resolve(providerID: String) -> BillingMode {
        resolve(for: ProviderPresetID(rawValue: providerID))
    }
}

public struct LLMTokenUsage: Sendable, Equatable, Codable {
    public var promptTokens: Int
    public var completionTokens: Int
    public var totalTokens: Int
    public var cachedTokens: Int?
    public var reasoningTokens: Int?
    public var source: UsageSource

    public init(
        promptTokens: Int,
        completionTokens: Int,
        totalTokens: Int? = nil,
        cachedTokens: Int? = nil,
        reasoningTokens: Int? = nil,
        source: UsageSource
    ) {
        let safePrompt = max(0, promptTokens)
        let safeCompletion = max(0, completionTokens)
        let safeTotal = max(0, totalTokens ?? (safePrompt + safeCompletion))
        self.promptTokens = safePrompt
        self.completionTokens = safeCompletion
        self.totalTokens = safeTotal
        self.cachedTokens = cachedTokens.map { max(0, $0) }
        self.reasoningTokens = reasoningTokens.map { max(0, $0) }
        self.source = source
    }

    /// Combines token usage across multiple rounds (e.g. initial Slow Loop request + repair round).
    public func adding(_ other: LLMTokenUsage?) -> LLMTokenUsage {
        guard let other else { return self }
        let combinedCached: Int? = switch (cachedTokens, other.cachedTokens) {
        case (nil, nil): nil
        case (let a?, nil): a
        case (nil, let b?): b
        case (let a?, let b?): a + b
        }
        let combinedReasoning: Int? = switch (reasoningTokens, other.reasoningTokens) {
        case (nil, nil): nil
        case (let a?, nil): a
        case (nil, let b?): b
        case (let a?, let b?): a + b
        }
        let combinedSource: UsageSource = (source == .providerReported && other.source == .providerReported)
            ? .providerReported
            : .estimated
        return LLMTokenUsage(
            promptTokens: promptTokens + other.promptTokens,
            completionTokens: completionTokens + other.completionTokens,
            totalTokens: totalTokens + other.totalTokens,
            cachedTokens: combinedCached,
            reasoningTokens: combinedReasoning,
            source: combinedSource
        )
    }
}

public struct LLMUsageEvent: Sendable, Equatable, Codable, Identifiable {
    public var id: String
    public var requestID: String
    public var serverRequestID: String?
    public var polishRecordID: String?
    public var loopType: UsageLoopType
    public var provider: String
    public var model: String
    public var styleID: String?
    public var outcome: UsageOutcome
    public var ttftMs: Int?
    public var durationMs: Int
    public var promptTokens: Int
    public var completionTokens: Int
    public var totalTokens: Int
    public var cachedTokens: Int?
    public var reasoningTokens: Int?
    public var usageSource: UsageSource
    public var billingMode: BillingMode
    public var idempotencyKey: String
    public var creditsCharged: Int?
    public var pricingSnapshotJSON: String?
    public var accountID: String?
    public var createdAt: String
    public var updatedAt: String
    public var deletedAt: String?

    public init(
        id: String = UUID().uuidString.lowercased(),
        requestID: String = UUID().uuidString.lowercased(),
        serverRequestID: String? = nil,
        polishRecordID: String? = nil,
        loopType: UsageLoopType,
        provider: String,
        model: String,
        styleID: String? = nil,
        outcome: UsageOutcome,
        ttftMs: Int? = nil,
        durationMs: Int,
        promptTokens: Int,
        completionTokens: Int,
        totalTokens: Int? = nil,
        cachedTokens: Int? = nil,
        reasoningTokens: Int? = nil,
        usageSource: UsageSource,
        billingMode: BillingMode? = nil,
        idempotencyKey: String = UUID().uuidString.lowercased(),
        creditsCharged: Int? = nil,
        pricingSnapshotJSON: String? = nil,
        accountID: String? = nil,
        createdAt: String = Timestamp.string(),
        updatedAt: String? = nil,
        deletedAt: String? = nil
    ) {
        let safePrompt = max(0, promptTokens)
        let safeCompletion = max(0, completionTokens)
        let safeTotal = max(0, totalTokens ?? (safePrompt + safeCompletion))
        self.id = id
        self.requestID = requestID
        self.serverRequestID = serverRequestID
        self.polishRecordID = polishRecordID
        self.loopType = loopType
        self.provider = provider
        self.model = model
        self.styleID = styleID
        self.outcome = outcome
        self.ttftMs = ttftMs.map { max(0, $0) }
        self.durationMs = max(0, durationMs)
        self.promptTokens = safePrompt
        self.completionTokens = safeCompletion
        self.totalTokens = safeTotal
        self.cachedTokens = cachedTokens.map { max(0, $0) }
        self.reasoningTokens = reasoningTokens.map { max(0, $0) }
        self.usageSource = usageSource
        self.billingMode = billingMode ?? BillingMode.resolve(providerID: provider)
        self.idempotencyKey = idempotencyKey
        self.creditsCharged = creditsCharged
        self.pricingSnapshotJSON = pricingSnapshotJSON
        self.accountID = accountID
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.deletedAt = deletedAt
    }

    public init(
        id: String = UUID().uuidString.lowercased(),
        requestID: String = UUID().uuidString.lowercased(),
        serverRequestID: String? = nil,
        polishRecordID: String? = nil,
        loopType: UsageLoopType,
        provider: String,
        model: String,
        styleID: String? = nil,
        outcome: UsageOutcome,
        ttftMs: Int? = nil,
        durationMs: Int,
        usage: LLMTokenUsage,
        billingMode: BillingMode? = nil,
        idempotencyKey: String = UUID().uuidString.lowercased(),
        createdAt: String = Timestamp.string()
    ) {
        self.init(
            id: id,
            requestID: requestID,
            serverRequestID: serverRequestID,
            polishRecordID: polishRecordID,
            loopType: loopType,
            provider: provider,
            model: model,
            styleID: styleID,
            outcome: outcome,
            ttftMs: ttftMs,
            durationMs: durationMs,
            promptTokens: usage.promptTokens,
            completionTokens: usage.completionTokens,
            totalTokens: usage.totalTokens,
            cachedTokens: usage.cachedTokens,
            reasoningTokens: usage.reasoningTokens,
            usageSource: usage.source,
            billingMode: billingMode,
            idempotencyKey: idempotencyKey,
            creditsCharged: nil,
            pricingSnapshotJSON: nil,
            accountID: nil,
            createdAt: createdAt,
            updatedAt: createdAt,
            deletedAt: nil
        )
    }
}

public enum UsageTimeRange: String, CaseIterable, Identifiable, Sendable {
    case today
    case last7Days
    case last30Days
    case all

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .today: "今日"
        case .last7Days: "近 7 天"
        case .last30Days: "近 30 天"
        case .all: "全部"
        }
    }

    public func cutoffDate(relativeTo now: Date = Date(), calendar: Calendar = .current) -> Date? {
        switch self {
        case .today:
            return calendar.startOfDay(for: now)
        case .last7Days:
            let startOfToday = calendar.startOfDay(for: now)
            return calendar.date(byAdding: .day, value: -6, to: startOfToday)
        case .last30Days:
            let startOfToday = calendar.startOfDay(for: now)
            return calendar.date(byAdding: .day, value: -29, to: startOfToday)
        case .all:
            return nil
        }
    }
}

public struct UsageSummary: Sendable, Equatable {
    public var totalEvents: Int
    public var fastAttemptCount: Int
    public var adoptedFastCount: Int
    public var acceptanceRate: Double?
    public var totalPromptTokens: Int
    public var totalCompletionTokens: Int
    public var totalCachedTokens: Int
    public var totalReasoningTokens: Int
    public var totalTokens: Int
    public var averageTTFTMs: Int?
    public var averageDurationMs: Int?
    public var estimatedCostUSD: Double
    public var unpricedEventCount: Int

    public static let empty = UsageSummary(
        totalEvents: 0,
        fastAttemptCount: 0,
        adoptedFastCount: 0,
        acceptanceRate: nil,
        totalPromptTokens: 0,
        totalCompletionTokens: 0,
        totalCachedTokens: 0,
        totalReasoningTokens: 0,
        totalTokens: 0,
        averageTTFTMs: nil,
        averageDurationMs: nil,
        estimatedCostUSD: 0,
        unpricedEventCount: 0
    )

    public init(
        totalEvents: Int,
        fastAttemptCount: Int,
        adoptedFastCount: Int,
        acceptanceRate: Double?,
        totalPromptTokens: Int,
        totalCompletionTokens: Int,
        totalCachedTokens: Int,
        totalReasoningTokens: Int,
        totalTokens: Int,
        averageTTFTMs: Int?,
        averageDurationMs: Int?,
        estimatedCostUSD: Double,
        unpricedEventCount: Int
    ) {
        self.totalEvents = totalEvents
        self.fastAttemptCount = fastAttemptCount
        self.adoptedFastCount = adoptedFastCount
        self.acceptanceRate = acceptanceRate
        self.totalPromptTokens = totalPromptTokens
        self.totalCompletionTokens = totalCompletionTokens
        self.totalCachedTokens = totalCachedTokens
        self.totalReasoningTokens = totalReasoningTokens
        self.totalTokens = totalTokens
        self.averageTTFTMs = averageTTFTMs
        self.averageDurationMs = averageDurationMs
        self.estimatedCostUSD = estimatedCostUSD
        self.unpricedEventCount = unpricedEventCount
    }
}

public struct UsageDimensionRow: Sendable, Equatable, Identifiable {
    public var id: String
    public var title: String
    public var subtitle: String?
    public var callCount: Int
    public var totalTokens: Int
    public var tokenShare: Double
    public var averageTTFTMs: Int?
    public var averageDurationMs: Int?
    public var estimatedCostUSD: Double
    public var hasUnpricedCalls: Bool

    public init(
        id: String,
        title: String,
        subtitle: String? = nil,
        callCount: Int,
        totalTokens: Int,
        tokenShare: Double,
        averageTTFTMs: Int?,
        averageDurationMs: Int?,
        estimatedCostUSD: Double,
        hasUnpricedCalls: Bool
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.callCount = callCount
        self.totalTokens = totalTokens
        self.tokenShare = tokenShare
        self.averageTTFTMs = averageTTFTMs
        self.averageDurationMs = averageDurationMs
        self.estimatedCostUSD = estimatedCostUSD
        self.hasUnpricedCalls = hasUnpricedCalls
    }
}

public struct ModelReferencePrice: Sendable, Equatable {
    public var modelPattern: String
    public var inputUSDPer1M: Double
    public var outputUSDPer1M: Double
    public var cachedInputUSDPer1M: Double?

    public init(
        modelPattern: String,
        inputUSDPer1M: Double,
        outputUSDPer1M: Double,
        cachedInputUSDPer1M: Double? = nil
    ) {
        self.modelPattern = modelPattern
        self.inputUSDPer1M = inputUSDPer1M
        self.outputUSDPer1M = outputUSDPer1M
        self.cachedInputUSDPer1M = cachedInputUSDPer1M
    }
}
