import Foundation

public enum UsageExporter {
    private static let csvHeaders = [
        "id",
        "created_at",
        "loop_type",
        "provider",
        "model",
        "style_id",
        "style_name",
        "outcome",
        "polish_record_id",
        "ttft_ms",
        "duration_ms",
        "prompt_tokens",
        "completion_tokens",
        "total_tokens",
        "cached_tokens",
        "reasoning_tokens",
        "usage_source",
        "billing_mode",
        "idempotency_key",
        "estimated_cost_usd",
    ]

    public static func csvData(
        for events: [LLMUsageEvent],
        styleNames: [String: String] = [:]
    ) -> Data {
        var lines: [String] = []
        lines.reserveCapacity(events.count + 1)
        lines.append(csvHeaders.joined(separator: ","))
        for event in events where event.deletedAt == nil {
            let styleName = resolvedStyleName(for: event.styleID, styleNames: styleNames)
            let costText = UsagePricingCatalog.estimatedCostUSD(for: event).map { String(format: "%.6f", $0) } ?? ""
            let fields: [String] = [
                event.id,
                event.createdAt,
                event.loopType.rawValue,
                event.provider,
                event.model,
                event.styleID ?? "",
                styleName,
                event.outcome.rawValue,
                event.polishRecordID ?? "",
                event.ttftMs.map(String.init) ?? "",
                String(event.durationMs),
                String(event.promptTokens),
                String(event.completionTokens),
                String(event.totalTokens),
                event.cachedTokens.map(String.init) ?? "",
                event.reasoningTokens.map(String.init) ?? "",
                event.usageSource.rawValue,
                event.billingMode.rawValue,
                event.idempotencyKey,
                costText,
            ]
            lines.append(fields.map(escapeCSV).joined(separator: ","))
        }
        // UTF-8 BOM ensures Excel on macOS/Windows renders Chinese headers/style names cleanly.
        let payload = "\u{FEFF}" + lines.joined(separator: "\r\n")
        return Data(payload.utf8)
    }

    public static func jsonData(
        for events: [LLMUsageEvent],
        styleNames: [String: String] = [:]
    ) throws -> Data {
        let records = events
            .filter { $0.deletedAt == nil }
            .map { event in
                ExportRecord(
                    id: event.id,
                    created_at: event.createdAt,
                    loop_type: event.loopType.rawValue,
                    provider: event.provider,
                    model: event.model,
                    style_id: event.styleID,
                    style_name: event.styleID.map { resolvedStyleName(for: $0, styleNames: styleNames) },
                    outcome: event.outcome.rawValue,
                    polish_record_id: event.polishRecordID,
                    ttft_ms: event.ttftMs,
                    duration_ms: event.durationMs,
                    prompt_tokens: event.promptTokens,
                    completion_tokens: event.completionTokens,
                    total_tokens: event.totalTokens,
                    cached_tokens: event.cachedTokens,
                    reasoning_tokens: event.reasoningTokens,
                    usage_source: event.usageSource.rawValue,
                    billing_mode: event.billingMode.rawValue,
                    idempotency_key: event.idempotencyKey,
                    estimated_cost_usd: UsagePricingCatalog.estimatedCostUSD(for: event)
                )
            }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(records)
    }

    private static func resolvedStyleName(for styleID: String?, styleNames: [String: String]) -> String {
        guard let styleID, !styleID.isEmpty else { return "" }
        return styleNames[styleID] ?? PolishStyleID.builtinTone(for: styleID)?.title ?? styleID
    }

    private static func escapeCSV(_ field: String) -> String {
        if field.contains(",") || field.contains("\"") || field.contains("\n") || field.contains("\r") {
            let escaped = field.replacingOccurrences(of: "\"", with: "\"\"")
            return "\"\(escaped)\""
        }
        return field
    }

    private struct ExportRecord: Encodable {
        let id: String
        let created_at: String
        let loop_type: String
        let provider: String
        let model: String
        let style_id: String?
        let style_name: String?
        let outcome: String
        let polish_record_id: String?
        let ttft_ms: Int?
        let duration_ms: Int
        let prompt_tokens: Int
        let completion_tokens: Int
        let total_tokens: Int
        let cached_tokens: Int?
        let reasoning_tokens: Int?
        let usage_source: String
        let billing_mode: String
        let idempotency_key: String
        let estimated_cost_usd: Double?
    }
}
