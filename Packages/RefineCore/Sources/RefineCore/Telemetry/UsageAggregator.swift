import Foundation

public enum UsageAggregator {
    public static func filter(
        _ events: [LLMUsageEvent],
        range: UsageTimeRange,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [LLMUsageEvent] {
        let active = events.filter { $0.deletedAt == nil }
        guard let cutoff = range.cutoffDate(relativeTo: now, calendar: calendar) else {
            return active
        }
        let cutoffStamp = Timestamp.string(for: cutoff)
        return active.filter { $0.createdAt >= cutoffStamp }
    }

    private struct PriceKey: Hashable {
        let provider: String
        let model: String
    }

    private struct UsageAccumulator {
        var count = 0
        var fastAttemptCount = 0
        var adoptedFastCount = 0
        var totalPrompt = 0
        var totalCompletion = 0
        var totalCached = 0
        var totalReasoning = 0
        var totalTokens = 0
        var ttftSum = 0
        var ttftCount = 0
        var durationSum = 0
        var costSum = 0.0
        var unpricedCount = 0

        mutating func add(_ event: LLMUsageEvent, priceCache: inout [PriceKey: ModelReferencePrice?]) {
            add(UsageAggregateBucket.bucketize([event])[0], priceCache: &priceCache)
        }

        mutating func add(_ bucket: UsageAggregateBucket, priceCache: inout [PriceKey: ModelReferencePrice?]) {
            guard bucket.eventCount > 0 else { return }
            count += bucket.eventCount
            if bucket.loopType == .fast {
                fastAttemptCount += bucket.eventCount
                if bucket.hasPolishRecord {
                    adoptedFastCount += bucket.eventCount
                }
            }
            totalPrompt += bucket.sumPromptTokens
            totalCompletion += bucket.sumCompletionTokens
            totalCached += bucket.sumClampedCachedTokens
            totalReasoning += bucket.sumReasoningTokens
            totalTokens += bucket.sumTotalTokens
            ttftSum += bucket.sumTTFTMs
            ttftCount += bucket.countTTFTMs
            durationSum += bucket.sumDurationMs

            if bucket.billingMode == .localFree {
                return
            }
            let key = PriceKey(provider: bucket.provider, model: bucket.model)
            let resolvedPrice: ModelReferencePrice?
            if let cached = priceCache[key] {
                resolvedPrice = cached
            } else {
                let lookedUp = UsagePricingCatalog.price(
                    for: bucket.model,
                    provider: ProviderPresetID(rawValue: bucket.provider)
                )
                priceCache[key] = lookedUp
                resolvedPrice = lookedUp
            }
            guard let price = resolvedPrice else {
                unpricedCount += bucket.eventCount
                return
            }
            let cached = min(bucket.sumClampedCachedTokens, bucket.sumPromptTokens)
            let uncachedPrompt = max(0, bucket.sumPromptTokens - cached)
            let cachedRate = price.cachedInputUSDPer1M ?? price.inputUSDPer1M
            let inputCost = (Double(uncachedPrompt) / 1_000_000.0) * price.inputUSDPer1M
            let cachedCost = (Double(cached) / 1_000_000.0) * cachedRate
            let outputCost = (Double(bucket.sumCompletionTokens) / 1_000_000.0) * price.outputUSDPer1M
            costSum += inputCost + cachedCost + outputCost
        }

        var averageTTFTMs: Int? {
            ttftCount > 0 ? Int((Double(ttftSum) / Double(ttftCount)).rounded()) : nil
        }

        var averageDurationMs: Int? {
            count > 0 ? Int((Double(durationSum) / Double(count)).rounded()) : nil
        }
    }

    public static func summarize(_ events: [LLMUsageEvent]) -> UsageSummary {
        summarize(buckets: UsageAggregateBucket.bucketize(events))
    }

    public static func summarize(buckets: [UsageAggregateBucket]) -> UsageSummary {
        var acc = UsageAccumulator()
        var priceCache: [PriceKey: ModelReferencePrice?] = [:]
        for bucket in buckets {
            acc.add(bucket, priceCache: &priceCache)
        }
        guard acc.count > 0 else {
            return .empty
        }

        let acceptanceRate: Double? = acc.fastAttemptCount > 0
            ? Double(acc.adoptedFastCount) / Double(acc.fastAttemptCount)
            : nil

        return UsageSummary(
            totalEvents: acc.count,
            fastAttemptCount: acc.fastAttemptCount,
            adoptedFastCount: acc.adoptedFastCount,
            acceptanceRate: acceptanceRate,
            totalPromptTokens: acc.totalPrompt,
            totalCompletionTokens: acc.totalCompletion,
            totalCachedTokens: acc.totalCached,
            totalReasoningTokens: acc.totalReasoning,
            totalTokens: acc.totalTokens,
            averageTTFTMs: acc.averageTTFTMs,
            averageDurationMs: acc.averageDurationMs,
            estimatedCostUSD: acc.costSum,
            unpricedEventCount: acc.unpricedCount
        )
    }

    public static func breakdownByModel(_ events: [LLMUsageEvent]) -> [UsageDimensionRow] {
        breakdownByModel(buckets: UsageAggregateBucket.bucketize(events))
    }

    public static func breakdownByModel(buckets: [UsageAggregateBucket]) -> [UsageDimensionRow] {
        var grandTotal = 0
        var grouped: [PriceKey: UsageAccumulator] = [:]
        var priceCache: [PriceKey: ModelReferencePrice?] = [:]
        for bucket in buckets {
            grandTotal += bucket.sumTotalTokens
            let key = PriceKey(provider: bucket.provider, model: bucket.model)
            grouped[key, default: UsageAccumulator()].add(bucket, priceCache: &priceCache)
        }
        return grouped.map { key, acc in
            let providerName = ProviderPresetID(rawValue: key.provider).displayName
            return makeRow(
                id: "\(key.provider)::\(key.model)",
                title: key.model.isEmpty ? "未知模型" : key.model,
                subtitle: providerName,
                accumulator: acc,
                grandTotalTokens: grandTotal
            )
        }
        .sorted { lhs, rhs in
            if lhs.totalTokens != rhs.totalTokens { return lhs.totalTokens > rhs.totalTokens }
            return lhs.callCount > rhs.callCount
        }
    }

    public static func breakdownByLoopType(_ events: [LLMUsageEvent]) -> [UsageDimensionRow] {
        breakdownByLoopType(buckets: UsageAggregateBucket.bucketize(events))
    }

    public static func breakdownByLoopType(buckets: [UsageAggregateBucket]) -> [UsageDimensionRow] {
        var grandTotal = 0
        var grouped: [UsageLoopType: UsageAccumulator] = [:]
        var priceCache: [PriceKey: ModelReferencePrice?] = [:]
        for bucket in buckets {
            grandTotal += bucket.sumTotalTokens
            grouped[bucket.loopType, default: UsageAccumulator()].add(bucket, priceCache: &priceCache)
        }
        return UsageLoopType.allCases.compactMap { loopType in
            guard let acc = grouped[loopType], acc.count > 0 else { return nil }
            return makeRow(
                id: loopType.rawValue,
                title: loopType.title,
                subtitle: nil,
                accumulator: acc,
                grandTotalTokens: grandTotal
            )
        }
    }

    public static func breakdownByStyle(
        _ events: [LLMUsageEvent],
        styleNames: [String: String] = [:]
    ) -> [UsageDimensionRow] {
        breakdownByStyle(buckets: UsageAggregateBucket.bucketize(events), styleNames: styleNames)
    }

    public static func breakdownByStyle(
        buckets: [UsageAggregateBucket],
        styleNames: [String: String] = [:]
    ) -> [UsageDimensionRow] {
        var grandTotal = 0
        var grouped: [String: UsageAccumulator] = [:]
        var priceCache: [PriceKey: ModelReferencePrice?] = [:]
        for bucket in buckets where bucket.loopType == .fast {
            grandTotal += bucket.sumTotalTokens
            let key = bucket.styleID ?? "unknown"
            grouped[key, default: UsageAccumulator()].add(bucket, priceCache: &priceCache)
        }
        return grouped.map { styleID, acc in
            let resolvedTitle = styleNames[styleID]
                ?? PolishStyleID.builtinTone(for: styleID)?.title
                ?? (styleID == "unknown" ? "未指定风格" : styleID)
            return makeRow(
                id: styleID,
                title: resolvedTitle,
                subtitle: nil,
                accumulator: acc,
                grandTotalTokens: grandTotal
            )
        }
        .sorted { lhs, rhs in
            if lhs.totalTokens != rhs.totalTokens { return lhs.totalTokens > rhs.totalTokens }
            return lhs.callCount > rhs.callCount
        }
    }

    private static func makeRow(
        id: String,
        title: String,
        subtitle: String?,
        accumulator: UsageAccumulator,
        grandTotalTokens: Int
    ) -> UsageDimensionRow {
        let share = grandTotalTokens > 0
            ? Double(accumulator.totalTokens) / Double(grandTotalTokens)
            : 0
        return UsageDimensionRow(
            id: id,
            title: title,
            subtitle: subtitle,
            callCount: accumulator.count,
            totalTokens: accumulator.totalTokens,
            tokenShare: share,
            averageTTFTMs: accumulator.averageTTFTMs,
            averageDurationMs: accumulator.averageDurationMs,
            estimatedCostUSD: accumulator.costSum,
            hasUnpricedCalls: accumulator.unpricedCount > 0
        )
    }
}
