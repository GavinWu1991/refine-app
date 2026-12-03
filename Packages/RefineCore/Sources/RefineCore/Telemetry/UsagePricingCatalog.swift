import Foundation

/// Built-in static reference pricing catalog for BYOK cost estimation (USD per 1M tokens).
/// Prices are for reference only; local models (`local_free`) always cost $0.
public enum UsagePricingCatalog {
    public static let referencePrices: [ModelReferencePrice] = [
        // OpenAI
        ModelReferencePrice(modelPattern: "gpt-4.1-nano", inputUSDPer1M: 0.10, outputUSDPer1M: 0.40, cachedInputUSDPer1M: 0.025),
        ModelReferencePrice(modelPattern: "gpt-4.1-mini", inputUSDPer1M: 0.40, outputUSDPer1M: 1.60, cachedInputUSDPer1M: 0.10),
        ModelReferencePrice(modelPattern: "gpt-4.1", inputUSDPer1M: 2.00, outputUSDPer1M: 8.00, cachedInputUSDPer1M: 0.50),
        ModelReferencePrice(modelPattern: "gpt-4o-mini", inputUSDPer1M: 0.15, outputUSDPer1M: 0.60, cachedInputUSDPer1M: 0.075),
        ModelReferencePrice(modelPattern: "gpt-4o", inputUSDPer1M: 2.50, outputUSDPer1M: 10.00, cachedInputUSDPer1M: 1.25),
        ModelReferencePrice(modelPattern: "o4-mini", inputUSDPer1M: 1.10, outputUSDPer1M: 4.40, cachedInputUSDPer1M: 0.275),
        ModelReferencePrice(modelPattern: "o3-mini", inputUSDPer1M: 1.10, outputUSDPer1M: 4.40, cachedInputUSDPer1M: 0.55),

        // Anthropic
        ModelReferencePrice(modelPattern: "claude-sonnet-4", inputUSDPer1M: 3.00, outputUSDPer1M: 15.00, cachedInputUSDPer1M: 0.30),
        ModelReferencePrice(modelPattern: "claude-3-7-sonnet", inputUSDPer1M: 3.00, outputUSDPer1M: 15.00, cachedInputUSDPer1M: 0.30),
        ModelReferencePrice(modelPattern: "claude-3-5-sonnet", inputUSDPer1M: 3.00, outputUSDPer1M: 15.00, cachedInputUSDPer1M: 0.30),
        ModelReferencePrice(modelPattern: "claude-3-5-haiku", inputUSDPer1M: 0.80, outputUSDPer1M: 4.00, cachedInputUSDPer1M: 0.08),
        ModelReferencePrice(modelPattern: "claude-haiku-4", inputUSDPer1M: 0.80, outputUSDPer1M: 4.00, cachedInputUSDPer1M: 0.08),

        // DeepSeek
        ModelReferencePrice(modelPattern: "deepseek-reasoner", inputUSDPer1M: 0.55, outputUSDPer1M: 2.19, cachedInputUSDPer1M: 0.14),
        ModelReferencePrice(modelPattern: "deepseek-chat", inputUSDPer1M: 0.27, outputUSDPer1M: 1.10, cachedInputUSDPer1M: 0.07),

        // Qwen / DashScope
        ModelReferencePrice(modelPattern: "qwen-turbo", inputUSDPer1M: 0.05, outputUSDPer1M: 0.15, cachedInputUSDPer1M: nil),
        ModelReferencePrice(modelPattern: "qwen-plus", inputUSDPer1M: 0.12, outputUSDPer1M: 0.36, cachedInputUSDPer1M: nil),
        ModelReferencePrice(modelPattern: "qwen-max", inputUSDPer1M: 0.40, outputUSDPer1M: 1.20, cachedInputUSDPer1M: nil),
        ModelReferencePrice(modelPattern: "qwen2.5-72b", inputUSDPer1M: 0.40, outputUSDPer1M: 0.40, cachedInputUSDPer1M: nil),

        // BigModel (Zhipu GLM)
        ModelReferencePrice(modelPattern: "glm-4-flash", inputUSDPer1M: 0.01, outputUSDPer1M: 0.01, cachedInputUSDPer1M: nil),
        ModelReferencePrice(modelPattern: "glm-4-air", inputUSDPer1M: 0.07, outputUSDPer1M: 0.07, cachedInputUSDPer1M: nil),
        ModelReferencePrice(modelPattern: "glm-4-plus", inputUSDPer1M: 0.70, outputUSDPer1M: 0.70, cachedInputUSDPer1M: nil),
        ModelReferencePrice(modelPattern: "glm-4", inputUSDPer1M: 0.70, outputUSDPer1M: 0.70, cachedInputUSDPer1M: nil),

        // Moonshot / Kimi
        ModelReferencePrice(modelPattern: "moonshot-v1-8k", inputUSDPer1M: 0.85, outputUSDPer1M: 0.85, cachedInputUSDPer1M: nil),
        ModelReferencePrice(modelPattern: "moonshot-v1-32k", inputUSDPer1M: 1.70, outputUSDPer1M: 1.70, cachedInputUSDPer1M: nil),
        ModelReferencePrice(modelPattern: "moonshot-v1", inputUSDPer1M: 0.85, outputUSDPer1M: 0.85, cachedInputUSDPer1M: nil),

        // Groq / Open-weight common cloud models
        ModelReferencePrice(modelPattern: "llama-3.3-70b", inputUSDPer1M: 0.59, outputUSDPer1M: 0.79, cachedInputUSDPer1M: nil),
        ModelReferencePrice(modelPattern: "llama-3.1-8b", inputUSDPer1M: 0.05, outputUSDPer1M: 0.08, cachedInputUSDPer1M: nil),
    ]

    public static func price(for model: String, provider: ProviderPresetID) -> ModelReferencePrice? {
        if BillingMode.resolve(for: provider) == .localFree {
            return ModelReferencePrice(modelPattern: model, inputUSDPer1M: 0, outputUSDPer1M: 0, cachedInputUSDPer1M: 0)
        }
        let normalized = normalizeModelName(model)
        guard !normalized.isEmpty else { return nil }
        return referencePrices.first { entry in
            normalized.contains(entry.modelPattern)
        }
    }

    public static func estimatedCostUSD(for event: LLMUsageEvent) -> Double? {
        if event.billingMode == .localFree {
            return 0.0
        }
        guard let price = price(for: event.model, provider: ProviderPresetID(rawValue: event.provider)) else {
            return nil
        }
        let cached = min(event.cachedTokens ?? 0, event.promptTokens)
        let uncachedPrompt = max(0, event.promptTokens - cached)
        let cachedRate = price.cachedInputUSDPer1M ?? price.inputUSDPer1M
        let inputCost = (Double(uncachedPrompt) / 1_000_000.0) * price.inputUSDPer1M
        let cachedCost = (Double(cached) / 1_000_000.0) * cachedRate
        let outputCost = (Double(event.completionTokens) / 1_000_000.0) * price.outputUSDPer1M
        return inputCost + cachedCost + outputCost
    }

    private static func normalizeModelName(_ raw: String) -> String {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let slashIndex = lower.lastIndex(of: "/") {
            return String(lower[lower.index(after: slashIndex)...])
        }
        return lower
    }
}
