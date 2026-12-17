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
            count += 1
            if event.loopType == .fast {
                fastAttemptCount += 1
                if let recordID = event.polishRecordID, !recordID.isEmpty {
                    adoptedFastCount += 1
                }
            }
            totalPrompt += event.promptTokens
            totalCompletion += event.completionTokens
            totalCached += event.cachedTokens ?? 0
            totalReasoning += event.reasoningTokens ?? 0
            totalTokens += event.totalTokens
            if let ttft = event.ttftMs {
                ttftSum += ttft
                ttftCount += 1
            }
            durationSum += event.durationMs

            if event.billingMode == .localFree {
                return
            }
            let key = PriceKey(provider: event.provider, model: event.model)
            let resolvedPrice: ModelReferencePrice?
            if let cached = priceCache[key] {
                resolvedPrice = cached
            } else {
                let lookedUp = UsagePricingCatalog.price(
                    for: event.model,
                    provider: ProviderPresetID(rawValue: event.provider)
                )
                priceCache[key] = lookedUp
                resolvedPrice = lookedUp
            }
            guard let price = resolvedPrice else {
                unpricedCount += 1
                return
            }
            let cached = min(event.cachedTokens ?? 0, event.promptTokens)
            let uncachedPrompt = max(0, event.promptTokens - cached)
            let cachedRate = price.cachedInputUSDPer1M ?? price.inputUSDPer1M
            let inputCost = (Double(uncachedPrompt) / 1_000_000.0) * price.inputUSDPer1M
            let cachedCost = (Double(cached) / 1_000_000.0) * cachedRate
            let outputCost = (Double(event.completionTokens) / 1_000_000.0) * price.outputUSDPer1M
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
        var acc = UsageAccumulator()
        var priceCache: [PriceKey: ModelReferencePrice?] = [:]
        for event in events where event.deletedAt == nil {
            acc.add(event, priceCache: &priceCache)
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
        var grandTotal = 0
        var grouped: [PriceKey: UsageAccumulator] = [:]
        var priceCache: [PriceKey: ModelReferencePrice?] = [:]
        for event in events where event.deletedAt == nil {
            grandTotal += event.totalTokens
            let key = PriceKey(provider: event.provider, model: event.model)
            grouped[key, default: UsageAccumulator()].add(event, priceCache: &priceCache)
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
        var grandTotal = 0
        var grouped: [UsageLoopType: UsageAccumulator] = [:]
        var priceCache: [PriceKey: ModelReferencePrice?] = [:]
        for event in events where event.deletedAt == nil {
            grandTotal += event.totalTokens
            grouped[event.loopType, default: UsageAccumulator()].add(event, priceCache: &priceCache)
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
        var grandTotal = 0
        var grouped: [String: UsageAccumulator] = [:]
        var priceCache: [PriceKey: ModelReferencePrice?] = [:]
        for event in events where event.deletedAt == nil && event.loopType == .fast {
            grandTotal += event.totalTokens
            let key = event.styleID ?? "unknown"
            grouped[key, default: UsageAccumulator()].add(event, priceCache: &priceCache)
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
