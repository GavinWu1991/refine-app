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

    public static func summarize(_ events: [LLMUsageEvent]) -> UsageSummary {
        let active = events.filter { $0.deletedAt == nil }
        guard !active.isEmpty else {
            return .empty
        }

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

        for event in active {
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
            if let cost = UsagePricingCatalog.estimatedCostUSD(for: event) {
                costSum += cost
            } else {
                unpricedCount += 1
            }
        }

        let acceptanceRate: Double? = fastAttemptCount > 0
            ? Double(adoptedFastCount) / Double(fastAttemptCount)
            : nil
        let averageTTFTMs: Int? = ttftCount > 0
            ? Int((Double(ttftSum) / Double(ttftCount)).rounded())
            : nil
        let averageDurationMs: Int? = Int((Double(durationSum) / Double(active.count)).rounded())

        return UsageSummary(
            totalEvents: active.count,
            fastAttemptCount: fastAttemptCount,
            adoptedFastCount: adoptedFastCount,
            acceptanceRate: acceptanceRate,
            totalPromptTokens: totalPrompt,
            totalCompletionTokens: totalCompletion,
            totalCachedTokens: totalCached,
            totalReasoningTokens: totalReasoning,
            totalTokens: totalTokens,
            averageTTFTMs: averageTTFTMs,
            averageDurationMs: averageDurationMs,
            estimatedCostUSD: costSum,
            unpricedEventCount: unpricedCount
        )
    }

    public static func breakdownByModel(_ events: [LLMUsageEvent]) -> [UsageDimensionRow] {
        let active = events.filter { $0.deletedAt == nil }
        let grandTotal = active.reduce(0) { $0 + $1.totalTokens }
        var grouped: [String: [LLMUsageEvent]] = [:]
        for event in active {
            let key = "\(event.provider)::\(event.model)"
            grouped[key, default: []].append(event)
        }
        return grouped.map { key, items in
            let first = items[0]
            let providerName = ProviderPresetID(rawValue: first.provider).displayName
            return makeRow(
                id: key,
                title: first.model.isEmpty ? "未知模型" : first.model,
                subtitle: providerName,
                events: items,
                grandTotalTokens: grandTotal
            )
        }
        .sorted { lhs, rhs in
            if lhs.totalTokens != rhs.totalTokens { return lhs.totalTokens > rhs.totalTokens }
            return lhs.callCount > rhs.callCount
        }
    }

    public static func breakdownByLoopType(_ events: [LLMUsageEvent]) -> [UsageDimensionRow] {
        let active = events.filter { $0.deletedAt == nil }
        let grandTotal = active.reduce(0) { $0 + $1.totalTokens }
        var grouped: [UsageLoopType: [LLMUsageEvent]] = [:]
        for event in active {
            grouped[event.loopType, default: []].append(event)
        }
        return UsageLoopType.allCases.compactMap { loopType in
            guard let items = grouped[loopType], !items.isEmpty else { return nil }
            return makeRow(
                id: loopType.rawValue,
                title: loopType.title,
                subtitle: nil,
                events: items,
                grandTotalTokens: grandTotal
            )
        }
    }

    public static func breakdownByStyle(
        _ events: [LLMUsageEvent],
        styleNames: [String: String] = [:]
    ) -> [UsageDimensionRow] {
        let active = events.filter { $0.deletedAt == nil && $0.loopType == .fast }
        let grandTotal = active.reduce(0) { $0 + $1.totalTokens }
        var grouped: [String: [LLMUsageEvent]] = [:]
        for event in active {
            let key = event.styleID ?? "unknown"
            grouped[key, default: []].append(event)
        }
        return grouped.map { styleID, items in
            let resolvedTitle = styleNames[styleID]
                ?? PolishStyleID.builtinTone(for: styleID)?.title
                ?? (styleID == "unknown" ? "未指定风格" : styleID)
            return makeRow(
                id: styleID,
                title: resolvedTitle,
                subtitle: nil,
                events: items,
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
        events: [LLMUsageEvent],
        grandTotalTokens: Int
    ) -> UsageDimensionRow {
        let summary = summarize(events)
        let share = grandTotalTokens > 0
            ? Double(summary.totalTokens) / Double(grandTotalTokens)
            : 0
        return UsageDimensionRow(
            id: id,
            title: title,
            subtitle: subtitle,
            callCount: events.count,
            totalTokens: summary.totalTokens,
            tokenShare: share,
            averageTTFTMs: summary.averageTTFTMs,
            averageDurationMs: summary.averageDurationMs,
            estimatedCostUSD: summary.estimatedCostUSD,
            hasUnpricedCalls: summary.unpricedEventCount > 0
        )
    }
}
