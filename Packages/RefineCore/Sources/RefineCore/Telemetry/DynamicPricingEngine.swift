import Foundation

public struct ResolvedModelPrice: Sendable, Equatable {
    public let currency: PricingCurrency
    public let inputPer1M: Double
    public let outputPer1M: Double
    public let cachedInputPer1M: Double?
    public let reasoningPer1M: Double?
    public let provenance: PricingProvenance

    public init(
        currency: PricingCurrency,
        inputPer1M: Double,
        outputPer1M: Double,
        cachedInputPer1M: Double? = nil,
        reasoningPer1M: Double? = nil,
        provenance: PricingProvenance
    ) {
        self.currency = currency
        self.inputPer1M = inputPer1M
        self.outputPer1M = outputPer1M
        self.cachedInputPer1M = cachedInputPer1M
        self.reasoningPer1M = reasoningPer1M
        self.provenance = provenance
    }
}

public struct CostEstimateResult: Sendable, Equatable {
    public let amount: Double?
    public let currency: PricingCurrency
    public let provenance: PricingProvenance

    public init(amount: Double?, currency: PricingCurrency, provenance: PricingProvenance) {
        self.amount = amount
        self.currency = currency
        self.provenance = provenance
    }

    public var formattedAmount: String {
        guard let amount else { return "暂无单价" }
        let prefix = provenance.isEstimated ? "~" : ""
        return "\(prefix)\(currency.symbol)\(Self.formatNumber(amount))"
    }

    public static func formatNumber(_ value: Double) -> String {
        if value == 0 { return "0.00" }
        if value < 0.01 { return String(format: "%.4f", value) }
        return String(format: "%.2f", value)
    }
}

public struct UsagePricingInsights: Sendable, Equatable {
    public let totalUSD: Double
    public let totalCNY: Double
    public let hasUSD: Bool
    public let hasCNY: Bool
    public let hasEstimatedCost: Bool
    public let hasCustomCost: Bool
    public let hasUnavailableModel: Bool
    public let averageCostPerPolishUSD: Double?
    public let averageCostPerPolishCNY: Double?
    public let costPer1KCharsUSD: Double?
    public let costPer1KCharsCNY: Double?

    public static let empty = UsagePricingInsights(
        totalUSD: 0,
        totalCNY: 0,
        hasUSD: false,
        hasCNY: false,
        hasEstimatedCost: false,
        hasCustomCost: false,
        hasUnavailableModel: false,
        averageCostPerPolishUSD: nil,
        averageCostPerPolishCNY: nil,
        costPer1KCharsUSD: nil,
        costPer1KCharsCNY: nil
    )
}

/// 4-tier dynamic pricing resolution engine:
/// L1 Local Free -> L2 User Custom Override -> L3 Remote/Baseline Exact & Family Normalization -> L4 Heuristic Tier Guess -> Unavailable.
public enum DynamicPricingEngine {
    public static func resolvePrice(
        model: String,
        providerID: String,
        billingMode: BillingMode? = nil,
        customPrices: [CustomModelPrice] = [],
        remoteCatalog: RemotePricingCatalog? = nil
    ) -> ResolvedModelPrice? {
        let provider = ProviderPresetID(rawValue: providerID)
        if billingMode == .localFree || BillingMode.resolve(for: provider) == .localFree {
            return ResolvedModelPrice(
                currency: .usd,
                inputPer1M: 0,
                outputPer1M: 0,
                cachedInputPer1M: 0,
                reasoningPer1M: 0,
                provenance: .localFree
            )
        }

        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedModel.isEmpty else { return nil }
        let lowerModel = trimmedModel.lowercased()

        // L2: User Custom Price Override (active only, exact match then longest prefix/substring match)
        let activeCustom = customPrices.filter { $0.deletedAt == nil && $0.providerID == providerID }
        if let exactCustom = activeCustom.first(where: { $0.modelPattern.lowercased() == lowerModel }) {
            return ResolvedModelPrice(
                currency: exactCustom.currency,
                inputPer1M: exactCustom.inputPer1M,
                outputPer1M: exactCustom.outputPer1M,
                cachedInputPer1M: exactCustom.cachedInputPer1M,
                reasoningPer1M: exactCustom.reasoningPer1M,
                provenance: .custom
            )
        }
        if let prefixCustom = activeCustom
            .filter({ lowerModel.contains($0.modelPattern.lowercased()) })
            .max(by: { $0.modelPattern.count < $1.modelPattern.count })
        {
            return ResolvedModelPrice(
                currency: prefixCustom.currency,
                inputPer1M: prefixCustom.inputPer1M,
                outputPer1M: prefixCustom.outputPer1M,
                cachedInputPer1M: prefixCustom.cachedInputPer1M,
                reasoningPer1M: prefixCustom.reasoningPer1M,
                provenance: .custom
            )
        }

        // L3a: Remote catalog exact match, then built-in baseline exact match
        let strippedGateway = stripGatewayPrefix(lowerModel)
        if let entries = remoteCatalog?.entries {
            if let exactRemote = matchCatalogEntries(entries, model: lowerModel, providerID: providerID, exactOnly: true) {
                return ResolvedModelPrice(
                    currency: exactRemote.currency,
                    inputPer1M: exactRemote.inputPer1M,
                    outputPer1M: exactRemote.outputPer1M,
                    cachedInputPer1M: exactRemote.cachedInputPer1M,
                    reasoningPer1M: exactRemote.reasoningPer1M,
                    provenance: .exactCatalog
                )
            }
        }
        if let exactBuiltin = UsagePricingCatalog.referencePrices.first(where: { $0.modelPattern.lowercased() == lowerModel }) {
            return ResolvedModelPrice(
                currency: .usd,
                inputPer1M: exactBuiltin.inputUSDPer1M,
                outputPer1M: exactBuiltin.outputUSDPer1M,
                cachedInputPer1M: exactBuiltin.cachedInputUSDPer1M,
                reasoningPer1M: nil,
                provenance: .exactCatalog
            )
        }

        // L3b: Family normalization (strip gateway prefix, date suffix, -latest / -preview)
        let normalizedFamily = normalizeFamilyName(strippedGateway)
        if let entries = remoteCatalog?.entries,
           let familyRemote = matchCatalogEntries(entries, model: normalizedFamily, providerID: providerID, exactOnly: false)
        {
            return ResolvedModelPrice(
                currency: familyRemote.currency,
                inputPer1M: familyRemote.inputPer1M,
                outputPer1M: familyRemote.outputPer1M,
                cachedInputPer1M: familyRemote.cachedInputPer1M,
                reasoningPer1M: familyRemote.reasoningPer1M,
                provenance: .familyNormalized
            )
        }
        if let familyBuiltin = UsagePricingCatalog.referencePrices
            .filter({ normalizedFamily.contains($0.modelPattern.lowercased()) || strippedGateway.contains($0.modelPattern.lowercased()) })
            .max(by: { $0.modelPattern.count < $1.modelPattern.count })
        {
            return ResolvedModelPrice(
                currency: .usd,
                inputPer1M: familyBuiltin.inputUSDPer1M,
                outputPer1M: familyBuiltin.outputUSDPer1M,
                cachedInputPer1M: familyBuiltin.cachedInputUSDPer1M,
                reasoningPer1M: nil,
                provenance: .familyNormalized
            )
        }

        // L4: Heuristic tier keyword guessing
        if let guess = heuristicGuess(normalizedModel: normalizedFamily, providerID: providerID) {
            return guess
        }

        return nil
    }

    public static func estimateCost(
        for event: LLMUsageEvent,
        customPrices: [CustomModelPrice] = [],
        remoteCatalog: RemotePricingCatalog? = nil
    ) -> CostEstimateResult {
        guard let resolved = resolvePrice(
            model: event.model,
            providerID: event.provider,
            billingMode: event.billingMode,
            customPrices: customPrices,
            remoteCatalog: remoteCatalog
        ) else {
            return CostEstimateResult(amount: nil, currency: .usd, provenance: .unavailable)
        }

        if resolved.provenance == .localFree {
            return CostEstimateResult(amount: 0, currency: .usd, provenance: .localFree)
        }

        let cached = min(event.cachedTokens ?? 0, event.promptTokens)
        let uncachedPrompt = max(0, event.promptTokens - cached)
        let reasoning = min(event.reasoningTokens ?? 0, event.completionTokens)
        let regularOutput = max(0, event.completionTokens - reasoning)

        let cachedRate = resolved.cachedInputPer1M ?? resolved.inputPer1M
        let reasoningRate = resolved.reasoningPer1M ?? resolved.outputPer1M

        let inputCost = (Double(uncachedPrompt) / 1_000_000.0) * resolved.inputPer1M
        let cachedCost = (Double(cached) / 1_000_000.0) * cachedRate
        let outputCost = (Double(regularOutput) / 1_000_000.0) * resolved.outputPer1M
        let reasoningCost = (Double(reasoning) / 1_000_000.0) * reasoningRate

        return CostEstimateResult(
            amount: inputCost + cachedCost + outputCost + reasoningCost,
            currency: resolved.currency,
            provenance: resolved.provenance
        )
    }

    public static func summarizeInsights(
        events: [LLMUsageEvent],
        customPrices: [CustomModelPrice] = [],
        remoteCatalog: RemotePricingCatalog? = nil
    ) -> UsagePricingInsights {
        summarizeInsights(
            buckets: UsageAggregateBucket.bucketize(events),
            customPrices: customPrices,
            remoteCatalog: remoteCatalog
        )
    }

    public static func summarizeInsights(
        buckets: [UsageAggregateBucket],
        customPrices: [CustomModelPrice] = [],
        remoteCatalog: RemotePricingCatalog? = nil
    ) -> UsagePricingInsights {
        var totalUSD = 0.0
        var totalCNY = 0.0
        var hasUSD = false
        var hasCNY = false
        var usdCount = 0
        var cnyCount = 0
        var usdTokens = 0
        var cnyTokens = 0
        var hasEstimated = false
        var hasCustom = false
        var hasUnavailable = false

        for bucket in buckets where bucket.eventCount > 0 {
            guard let resolved = resolvePrice(
                model: bucket.model,
                providerID: bucket.provider,
                billingMode: bucket.billingMode,
                customPrices: customPrices,
                remoteCatalog: remoteCatalog
            ) else {
                hasUnavailable = true
                continue
            }
            if resolved.provenance.isEstimated { hasEstimated = true }
            if resolved.provenance == .custom { hasCustom = true }

            let amount: Double
            if resolved.provenance == .localFree {
                amount = 0
            } else {
                let cached = min(bucket.sumClampedCachedTokens, bucket.sumPromptTokens)
                let uncachedPrompt = max(0, bucket.sumPromptTokens - cached)
                let reasoning = min(bucket.sumClampedReasoningTokens, bucket.sumCompletionTokens)
                let regularOutput = max(0, bucket.sumCompletionTokens - reasoning)
                let cachedRate = resolved.cachedInputPer1M ?? resolved.inputPer1M
                let reasoningRate = resolved.reasoningPer1M ?? resolved.outputPer1M
                let inputCost = (Double(uncachedPrompt) / 1_000_000.0) * resolved.inputPer1M
                let cachedCost = (Double(cached) / 1_000_000.0) * cachedRate
                let outputCost = (Double(regularOutput) / 1_000_000.0) * resolved.outputPer1M
                let reasoningCost = (Double(reasoning) / 1_000_000.0) * reasoningRate
                amount = inputCost + cachedCost + outputCost + reasoningCost
            }

            switch resolved.currency {
            case .usd:
                hasUSD = true
                totalUSD += amount
                usdCount += bucket.eventCount
                usdTokens += max(0, bucket.sumTotalTokens)
            case .cny:
                hasCNY = true
                totalCNY += amount
                cnyCount += bucket.eventCount
                cnyTokens += max(0, bucket.sumTotalTokens)
            }
        }

        // Approximate 1,000 English/mixed characters ~ 250 tokens for per-1k-chars insight.
        let avgUSD = usdCount > 0 ? totalUSD / Double(usdCount) : nil
        let avgCNY = cnyCount > 0 ? totalCNY / Double(cnyCount) : nil
        let per1kUSD = usdTokens > 0 ? (totalUSD / Double(usdTokens)) * 250.0 : nil
        let per1kCNY = cnyTokens > 0 ? (totalCNY / Double(cnyTokens)) * 250.0 : nil

        return UsagePricingInsights(
            totalUSD: totalUSD,
            totalCNY: totalCNY,
            hasUSD: hasUSD,
            hasCNY: hasCNY,
            hasEstimatedCost: hasEstimated,
            hasCustomCost: hasCustom,
            hasUnavailableModel: hasUnavailable,
            averageCostPerPolishUSD: avgUSD,
            averageCostPerPolishCNY: avgCNY,
            costPer1KCharsUSD: per1kUSD,
            costPer1KCharsCNY: per1kCNY
        )
    }

    static func stripGatewayPrefix(_ model: String) -> String {
        if let slash = model.lastIndex(of: "/") {
            return String(model[model.index(after: slash)...])
        }
        return model
    }

    static func normalizeFamilyName(_ model: String) -> String {
        var s = model.lowercased()
        let suffixes = ["-latest", "-preview", "-exp"]
        for suffix in suffixes {
            if s.hasSuffix(suffix) {
                s = String(s.dropLast(suffix.count))
            }
        }
        // Strip trailing date patterns like -20250219 or -2025-02-19
        if let range = s.range(of: #"-\d{4}-?\d{2}-?\d{2}$"#, options: .regularExpression) {
            s.removeSubrange(range)
        }
        return s
    }

    private static func matchCatalogEntries(
        _ entries: [RemoteModelPriceEntry],
        model: String,
        providerID: String,
        exactOnly: Bool
    ) -> RemoteModelPriceEntry? {
        let scoped = entries.filter { $0.providerID == nil || $0.providerID == providerID }
        if exactOnly {
            return scoped.first(where: { $0.providerID == providerID && $0.modelPattern.lowercased() == model })
                ?? scoped.first(where: { $0.modelPattern.lowercased() == model })
        }
        return scoped
            .filter { model.contains($0.modelPattern.lowercased()) || $0.modelPattern.lowercased() == model }
            .max(by: { lhs, rhs in
                let lhsScore = (lhs.providerID == providerID ? 1000 : 0) + lhs.modelPattern.count
                let rhsScore = (rhs.providerID == providerID ? 1000 : 0) + rhs.modelPattern.count
                return lhsScore < rhsScore
            })
    }

    private static func heuristicGuess(normalizedModel: String, providerID: String) -> ResolvedModelPrice? {
        let isCNY = providerID == ProviderPresetID.dashscope.rawValue
            || providerID == ProviderPresetID.bigmodel.rawValue
            || providerID == ProviderPresetID.kimi.rawValue
            || providerID == ProviderPresetID.deepseek.rawValue
        let currency: PricingCurrency = isCNY ? .cny : .usd

        if normalizedModel.contains("nano") || normalizedModel.contains("8b") || normalizedModel.contains("flash") || normalizedModel.contains("lite") {
            return ResolvedModelPrice(
                currency: currency,
                inputPer1M: isCNY ? 0.5 : 0.10,
                outputPer1M: isCNY ? 1.5 : 0.40,
                provenance: .heuristicGuess
            )
        }
        if normalizedModel.contains("mini") || normalizedModel.contains("haiku") || normalizedModel.contains("air") {
            return ResolvedModelPrice(
                currency: currency,
                inputPer1M: isCNY ? 1.0 : 0.35,
                outputPer1M: isCNY ? 3.0 : 1.40,
                provenance: .heuristicGuess
            )
        }
        if normalizedModel.contains("opus") || normalizedModel.contains("max") || normalizedModel.contains("ultra") {
            return ResolvedModelPrice(
                currency: currency,
                inputPer1M: isCNY ? 12.0 : 10.0,
                outputPer1M: isCNY ? 36.0 : 30.0,
                provenance: .heuristicGuess
            )
        }
        if normalizedModel.contains("pro") || normalizedModel.contains("plus") || normalizedModel.contains("sonnet") || normalizedModel.contains("70b") {
            return ResolvedModelPrice(
                currency: currency,
                inputPer1M: isCNY ? 3.0 : 2.50,
                outputPer1M: isCNY ? 9.0 : 10.0,
                provenance: .heuristicGuess
            )
        }
        return nil
    }
}
