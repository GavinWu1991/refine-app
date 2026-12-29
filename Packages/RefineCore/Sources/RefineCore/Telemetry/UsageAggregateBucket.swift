import Foundation

/// Aggregated summary row produced by SQLite `GROUP BY` pushdown over `llm_usage_events`.
/// Cost computation in both `UsageAggregator` and `DynamicPricingEngine` is strictly linear
/// over `(uncachedPrompt, clampedCached, regularOutput, clampedReasoning)` per `(provider, model, billingMode)`.
public struct UsageAggregateBucket: Sendable, Equatable, Codable {
    public var provider: String
    public var model: String
    public var loopType: UsageLoopType
    public var styleID: String?
    public var billingMode: BillingMode
    public var hasPolishRecord: Bool
    public var eventCount: Int
    public var sumPromptTokens: Int
    public var sumCompletionTokens: Int
    public var sumClampedCachedTokens: Int
    public var sumReasoningTokens: Int
    public var sumClampedReasoningTokens: Int
    public var sumTotalTokens: Int
    public var sumTTFTMs: Int
    public var countTTFTMs: Int
    public var sumDurationMs: Int

    public init(
        provider: String,
        model: String,
        loopType: UsageLoopType,
        styleID: String?,
        billingMode: BillingMode,
        hasPolishRecord: Bool,
        eventCount: Int,
        sumPromptTokens: Int,
        sumCompletionTokens: Int,
        sumClampedCachedTokens: Int,
        sumReasoningTokens: Int,
        sumClampedReasoningTokens: Int,
        sumTotalTokens: Int,
        sumTTFTMs: Int,
        countTTFTMs: Int,
        sumDurationMs: Int
    ) {
        self.provider = provider
        self.model = model
        self.loopType = loopType
        self.styleID = styleID
        self.billingMode = billingMode
        self.hasPolishRecord = hasPolishRecord
        self.eventCount = max(0, eventCount)
        self.sumPromptTokens = max(0, sumPromptTokens)
        self.sumCompletionTokens = max(0, sumCompletionTokens)
        self.sumClampedCachedTokens = min(max(0, sumClampedCachedTokens), max(0, sumPromptTokens))
        self.sumReasoningTokens = max(0, sumReasoningTokens)
        self.sumClampedReasoningTokens = min(max(0, sumClampedReasoningTokens), max(0, sumCompletionTokens))
        self.sumTotalTokens = max(0, sumTotalTokens)
        self.sumTTFTMs = max(0, sumTTFTMs)
        self.countTTFTMs = max(0, countTTFTMs)
        self.sumDurationMs = max(0, sumDurationMs)
    }

    /// Reference in-memory bucketizer matching the SQLite `GROUP BY` definition for tests and default repository fallback.
    public static func bucketize(_ events: [LLMUsageEvent]) -> [UsageAggregateBucket] {
        struct Key: Hashable {
            let provider: String
            let model: String
            let loopType: UsageLoopType
            let styleID: String?
            let billingMode: BillingMode
            let hasPolishRecord: Bool
        }
        var map: [Key: UsageAggregateBucket] = [:]
        for event in events where event.deletedAt == nil {
            let hasRecord = !(event.polishRecordID?.isEmpty ?? true)
            let key = Key(
                provider: event.provider,
                model: event.model,
                loopType: event.loopType,
                styleID: event.styleID,
                billingMode: event.billingMode,
                hasPolishRecord: hasRecord
            )
            let clampedCached = min(max(0, event.cachedTokens ?? 0), max(0, event.promptTokens))
            let rawReasoning = max(0, event.reasoningTokens ?? 0)
            let clampedReasoning = min(rawReasoning, max(0, event.completionTokens))
            if var existing = map[key] {
                existing.eventCount += 1
                existing.sumPromptTokens += max(0, event.promptTokens)
                existing.sumCompletionTokens += max(0, event.completionTokens)
                existing.sumClampedCachedTokens += clampedCached
                existing.sumReasoningTokens += rawReasoning
                existing.sumClampedReasoningTokens += clampedReasoning
                existing.sumTotalTokens += max(0, event.totalTokens)
                if let ttft = event.ttftMs {
                    existing.sumTTFTMs += max(0, ttft)
                    existing.countTTFTMs += 1
                }
                existing.sumDurationMs += max(0, event.durationMs)
                map[key] = existing
            } else {
                map[key] = UsageAggregateBucket(
                    provider: event.provider,
                    model: event.model,
                    loopType: event.loopType,
                    styleID: event.styleID,
                    billingMode: event.billingMode,
                    hasPolishRecord: hasRecord,
                    eventCount: 1,
                    sumPromptTokens: max(0, event.promptTokens),
                    sumCompletionTokens: max(0, event.completionTokens),
                    sumClampedCachedTokens: clampedCached,
                    sumReasoningTokens: rawReasoning,
                    sumClampedReasoningTokens: clampedReasoning,
                    sumTotalTokens: max(0, event.totalTokens),
                    sumTTFTMs: max(0, event.ttftMs ?? 0),
                    countTTFTMs: event.ttftMs == nil ? 0 : 1,
                    sumDurationMs: max(0, event.durationMs)
                )
            }
        }
        return Array(map.values)
    }
}
