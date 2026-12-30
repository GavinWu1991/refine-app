import Foundation
import RefineCore

func runPerfOptimizationChecks() {
    checkAXCapabilityPolicy()
    checkClipboardPollPolicy()
    checkUsageAggregateBucketParity()
    checkPaginationCursorValueSemantics()
}

private func checkAXCapabilityPolicy() {
    let key1 = AXProcessKey(pid: 1001, launchTimeStamp: 1_700_000_000.0, bundleIdentifier: "com.apple.TextEdit")
    let key1Same = AXProcessKey(pid: 1001, launchTimeStamp: 1_700_000_000.2, bundleIdentifier: "com.apple.TextEdit")
    let key1Reused = AXProcessKey(pid: 1001, launchTimeStamp: 1_700_000_060.0, bundleIdentifier: "com.google.Chrome")
    expect(key1.matches(key1Same), "same process within 0.5s launch jitter should match")
    expect(!key1.matches(key1Reused), "reused PID with different launch timestamp must not match")

    var caps = AXProcessCapabilities(key: key1)
    expect(!caps.shouldSkipManualWake, "unknown process should allow initial wake")
    caps.recordManualWakeResult(supported: false)
    expect(caps.shouldSkipManualWake, "unsupported manual wake must short-circuit subsequent wakes")
    expect(caps.manualAccessibility == .unsupported, "manualAccessibility must be marked unsupported")

    caps.updateRole("AXTextField") { roleCaps in
        roleCaps.recordDirectRead(hadText: false)
        expect(!roleCaps.shouldPreferFastClipboardFallback(), "single empty read stays below threshold")
        roleCaps.recordDirectRead(hadText: false)
        expect(roleCaps.shouldPreferFastClipboardFallback(), "two empty reads trigger fast fallback hint")
        roleCaps.boundsForRange = .unsupported
    }
    let webRole = caps.capabilities(forRole: "AXWebArea")
    expect(!webRole.shouldPreferFastClipboardFallback(), "role-switch must isolate AXWebArea from AXTextField")
    expect(AXCapabilityPolicy.shouldAttemptBoundsForRange(roleCapabilities: webRole), "AXWebArea still probes bounds")
    expect(!AXCapabilityPolicy.shouldAttemptBoundsForRange(roleCapabilities: caps.capabilities(forRole: "AXTextField")), "unsupported bounds skipped for AXTextField")

    caps.updateRole("AXTextField") { roleCaps in
        roleCaps.recordDirectRead(hadText: true)
    }
    expect(!caps.capabilities(forRole: "AXTextField").shouldPreferFastClipboardFallback(), "non-empty read resets empty counter")
    expect(AXCapabilityPolicy.shouldReset(existing: caps, for: key1Reused), "policy must reset on PID reuse")
    expect(!AXCapabilityPolicy.shouldReset(existing: caps, for: key1Same), "policy keeps profile for same process")
}

private func checkClipboardPollPolicy() {
    expect(
        ClipboardPollPolicy.evaluateChangePoll(initialChangeCount: 10, currentChangeCount: 11, elapsedMs: 8) == .changedSettleAndRead,
        "changeCount increment returns changedSettleAndRead immediately"
    )
    expect(
        ClipboardPollPolicy.evaluateChangePoll(initialChangeCount: 10, currentChangeCount: 10, elapsedMs: 40) == .keepPolling,
        "unchanged within maxWaitMs keeps polling"
    )
    expect(
        ClipboardPollPolicy.evaluateChangePoll(initialChangeCount: 10, currentChangeCount: 10, elapsedMs: ClipboardPollPolicy.maxWaitMs) == .timedOutReadNow,
        "reaching maxWaitMs stops polling with timedOutReadNow"
    )
    expect(ClipboardPollPolicy.bringToFrontPollIntervalMs(elapsedMs: 10) == ClipboardPollPolicy.bringToFrontFastPollMs, "fast window uses 10ms")
    expect(ClipboardPollPolicy.bringToFrontPollIntervalMs(elapsedMs: 100) == ClipboardPollPolicy.bringToFrontSlowPollMs, "slow window uses 25ms")
    expect(ClipboardPollPolicy.pasteSettleMs(chromiumFamily: false) == ClipboardPollPolicy.nativePasteSettleMs, "native settle duration")
    expect(ClipboardPollPolicy.pasteSettleMs(chromiumFamily: true) == ClipboardPollPolicy.chromiumPasteSettleMs, "chromium settle duration")
}

private func checkUsageAggregateBucketParity() {
    let emptyBuckets = UsageAggregateBucket.bucketize([])
    expect(emptyBuckets.isEmpty, "empty events yield empty buckets")
    expect(UsageAggregator.summarize(buckets: emptyBuckets) == .empty, "empty buckets summarize to .empty")

    let events: [LLMUsageEvent] = [
        LLMUsageEvent(
            id: "u1", requestID: "r1", polishRecordID: "p1", loopType: .fast,
            provider: "openai", model: "gpt-4o-mini", styleID: "natural",
            outcome: .succeeded, ttftMs: 120, durationMs: 400,
            usage: LLMTokenUsage(promptTokens: 100, completionTokens: 50, cachedTokens: 120, reasoningTokens: 80, source: .providerReported),
            billingMode: .byok, createdAt: "2026-12-29T00:00:00.000Z"
        ),
        LLMUsageEvent(
            id: "u2", requestID: "r2", polishRecordID: nil, loopType: .fast,
            provider: "openai", model: "gpt-4o-mini", styleID: "natural",
            outcome: .cancelled, ttftMs: nil, durationMs: 250,
            usage: LLMTokenUsage(promptTokens: 80, completionTokens: 20, cachedTokens: 30, reasoningTokens: 5, source: .providerReported),
            billingMode: .byok, createdAt: "2026-12-29T00:01:00.000Z"
        ),
        LLMUsageEvent(
            id: "u3", requestID: "r3", polishRecordID: nil, loopType: .slow,
            provider: "ollama", model: "qwen2.5:7b", styleID: nil,
            outcome: .succeeded, ttftMs: 300, durationMs: 1200,
            usage: LLMTokenUsage(promptTokens: 200, completionTokens: 100, source: .estimated),
            billingMode: .localFree, createdAt: "2026-12-29T00:02:00.000Z"
        ),
        LLMUsageEvent(
            id: "u4", requestID: "r4", polishRecordID: "p2", loopType: .fast,
            provider: "custom-x", model: "my-private-model-xyz", styleID: "concise",
            outcome: .succeeded, ttftMs: 150, durationMs: 600,
            usage: LLMTokenUsage(promptTokens: 50, completionTokens: 40, source: .providerReported),
            billingMode: .byok, createdAt: "2026-12-29T00:03:00.000Z"
        ),
        {
            var deleted = LLMUsageEvent(
                id: "u5", requestID: "r5", polishRecordID: "p3", loopType: .fast,
                provider: "openai", model: "gpt-4o-mini", styleID: "natural",
                outcome: .succeeded, ttftMs: 90, durationMs: 300,
                usage: LLMTokenUsage(promptTokens: 999, completionTokens: 999, source: .providerReported),
                billingMode: .byok, createdAt: "2026-12-29T00:04:00.000Z"
            )
            deleted.deletedAt = "2026-12-29T00:05:00.000Z"
            return deleted
        }(),
    ]
    let customPrices: [CustomModelPrice] = [
        CustomModelPrice(providerID: "custom-x", modelPattern: "my-private-model-xyz", currency: .usd, inputPer1M: 1.5, outputPer1M: 4.5)
    ]

    let buckets = UsageAggregateBucket.bucketize(events)
    let rawSummary = UsageAggregator.summarize(events)
    let bucketSummary = UsageAggregator.summarize(buckets: buckets)
    expect(rawSummary.totalEvents == bucketSummary.totalEvents && rawSummary.totalEvents == 4, "deleted event excluded and count matches")
    expect(rawSummary.totalPromptTokens == bucketSummary.totalPromptTokens, "prompt tokens match")
    expect(rawSummary.totalCompletionTokens == bucketSummary.totalCompletionTokens, "completion tokens match")
    expect(rawSummary.totalCachedTokens == bucketSummary.totalCachedTokens, "clamped cached tokens match")
    expect(rawSummary.totalReasoningTokens == bucketSummary.totalReasoningTokens, "reasoning tokens match")
    expect(rawSummary.averageTTFTMs == bucketSummary.averageTTFTMs, "average TTFT matches")
    expect(rawSummary.averageDurationMs == bucketSummary.averageDurationMs, "average duration matches")
    expect(rawSummary.acceptanceRate == bucketSummary.acceptanceRate, "acceptance rate matches")
    expect(abs(rawSummary.estimatedCostUSD - bucketSummary.estimatedCostUSD) < 1e-12, "estimated cost parity within 1e-12")

    let rawModel = UsageAggregator.breakdownByModel(events)
    let bucketModel = UsageAggregator.breakdownByModel(buckets: buckets)
    expect(rawModel.map(\.id) == bucketModel.map(\.id), "model breakdown sort order matches")
    let rawLoop = UsageAggregator.breakdownByLoopType(events)
    let bucketLoop = UsageAggregator.breakdownByLoopType(buckets: buckets)
    expect(rawLoop.map(\.id) == bucketLoop.map(\.id), "loop breakdown sort order matches")
    let rawStyle = UsageAggregator.breakdownByStyle(events, styleNames: ["natural": "自然地道"])
    let bucketStyle = UsageAggregator.breakdownByStyle(buckets: buckets, styleNames: ["natural": "自然地道"])
    expect(rawStyle.map(\.id) == bucketStyle.map(\.id), "style breakdown sort order matches")

    let rawInsights = DynamicPricingEngine.summarizeInsights(events: events.filter { $0.deletedAt == nil }, customPrices: customPrices)
    let bucketInsights = DynamicPricingEngine.summarizeInsights(buckets: buckets, customPrices: customPrices)
    expect(abs(rawInsights.totalUSD - bucketInsights.totalUSD) < 1e-12, "pricing insights USD parity")
    expect(rawInsights.hasCustomCost == bucketInsights.hasCustomCost && bucketInsights.hasCustomCost, "pricing insights custom flag parity")
    expect(rawInsights.hasEstimatedCost == bucketInsights.hasEstimatedCost, "pricing insights estimated flag parity")
    expect(rawInsights.hasUnavailableModel == bucketInsights.hasUnavailableModel, "pricing insights unavailable flag parity")
}

private func checkPaginationCursorValueSemantics() {
    let c1 = PolishRecordPageCursor(sortTimestamp: "2026-12-29T00:00:00.000Z", id: "abc")
    let c2 = PolishRecordPageCursor(sortTimestamp: "2026-12-29T00:00:00.000Z", id: "abc")
    expect(c1 == c2, "identical polish cursors are equal")
    expect(PolishRecordPage.empty.items.isEmpty && !PolishRecordPage.empty.hasMore, "empty polish page invariants")
    expect(UsageEventPage.empty.items.isEmpty && !UsageEventPage.empty.hasMore, "empty usage page invariants")
}
