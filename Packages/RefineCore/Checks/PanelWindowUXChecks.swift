import Foundation
import RefineCore

func runPanelWindowUXChecks() {
    candidatePreferencesBackwardsCompatAndClamping()
    compactStatusSummaryAggregation()
    onboardingKeycapHintLifecycle()
    panelErrorRecoveryClassification()
    reviewBadgePauseLifecycle()
    quickJumpCatalogSearch()
}

private func candidatePreferencesBackwardsCompatAndClamping() {
    // Legacy JSON without new fields decodes cleanly with defaults
    let legacyJSON = #"{"defaultTone":"formal","returnCopies":false}"#
    let decoded = try! JSONDecoder().decode(CandidatePreferences.self, from: Data(legacyJSON.utf8))
    expect(decoded.compactKeycapHintShownCount == 0, "legacy hint count defaults to 0")
    expect(!decoded.compactKeycapHintDismissed, "legacy hint dismissed defaults to false")
    expect(decoded.reviewBadgePausedUntilISO == nil, "legacy pause defaults to nil")
    expect(decoded.historySecondarySidebarWidth == 320, "legacy sidebar width defaults to 320")
    expect(!decoded.isHistorySecondarySidebarCollapsed, "legacy sidebar collapsed defaults to false")

    // Clamping & round-trip
    let prefs = CandidatePreferences(
        compactKeycapHintShownCount: 99,
        compactKeycapHintDismissed: true,
        reviewBadgePausedUntilISO: "2026-12-31T00:00:00Z",
        historySecondarySidebarWidth: 120,
        isHistorySecondarySidebarCollapsed: true
    )
    expect(prefs.compactKeycapHintShownCount == 5, "hint count clamped to 5")
    expect(prefs.historySecondarySidebarWidth == 240, "sidebar width clamped to min 240")

    let oversized = CandidatePreferences(historySecondarySidebarWidth: 900)
    expect(oversized.historySecondarySidebarWidth == 420, "sidebar width clamped to max 420")

    let encoded = try! JSONEncoder().encode(prefs)
    let roundTripped = try! JSONDecoder().decode(CandidatePreferences.self, from: encoded)
    expect(roundTripped == prefs, "new CandidatePreferences fields round-trip")
}

private func compactStatusSummaryAggregation() {
    let empty = CompactStatusSummaryBuilder.build(
        recommendationBadgeText: nil,
        isSyntaxFix: false,
        richLockedBadgeText: nil,
        redactionCount: 0
    )
    expect(empty.isEmpty, "empty status summary has no items")

    let full = CompactStatusSummaryBuilder.build(
        recommendationBadgeText: "邮件 · 推荐正式",
        isSyntaxFix: true,
        richLockedBadgeText: "2 个附件已锁定",
        redactionCount: 3
    )
    expect(full.items.count == 4, "all 4 status items aggregated")
    expect(full.items.map(\.kind) == [.recommendedTone, .syntaxFix, .richTextProtected, .redactionApplied], "status order")
    expect(full.accessibilitySummary.contains("已脱敏保护"), "accessibility summary includes redaction")
}

private func onboardingKeycapHintLifecycle() {
    var prefs = CandidatePreferences.default
    for expected in 1...5 {
        expect(OnboardingKeycapHintPolicy.shouldShow(preferences: prefs), "should show before count \(expected)")
        prefs = OnboardingKeycapHintPolicy.recordingShown(preferences: prefs)
        expect(prefs.compactKeycapHintShownCount == expected, "recorded count \(expected)")
    }
    expect(!OnboardingKeycapHintPolicy.shouldShow(preferences: prefs), "auto-hides after 5 invocations")

    let fresh = CandidatePreferences.default
    let dismissed = OnboardingKeycapHintPolicy.dismissing(preferences: fresh)
    expect(!OnboardingKeycapHintPolicy.shouldShow(preferences: dismissed), "dismissing hides immediately")
}

private func panelErrorRecoveryClassification() {
    let noProvider = PanelErrorRecoveryResolver.resolveNoProvider()
    expect(noProvider.kind == .authOrMissingConfig && noProvider.action == .openModelSettings, "noProvider recovery")

    let timeout = PanelErrorRecoveryResolver.resolve(polishFailure: .timedOut, fallbackTarget: nil)
    expect(timeout.kind == .networkOrTimeout && timeout.action == .retryCurrentStyle, "timeout recovery")

    let rateLimitedWithFallback = PanelErrorRecoveryResolver.resolve(
        polishFailure: .rateLimited,
        fallbackTarget: FallbackModelTarget(providerID: "ollama", displayName: "Ollama")
    )
    expect(
        rateLimitedWithFallback.kind == .rateLimitOrQuota
            && rateLimitedWithFallback.action == .switchToFallbackModel(providerID: "ollama", displayName: "Ollama"),
        "rate limit with fallback"
    )

    let rateLimitedNoFallback = PanelErrorRecoveryResolver.resolve(polishFailure: .quotaExhausted, fallbackTarget: nil)
    expect(rateLimitedNoFallback.kind == .rateLimitOrQuota && rateLimitedNoFallback.action == .openModelSettings, "quota without fallback")

    let auth = PanelErrorRecoveryResolver.resolve(polishFailure: .authRejected, fallbackTarget: nil)
    expect(auth.kind == .authOrMissingConfig && auth.action == .openModelSettings, "auth recovery")

    let drift = PanelErrorRecoveryResolver.resolveReplacementFailure(.selectionChanged)
    expect(drift.kind == .selectionDrift && drift.action == .copyResultOnly, "selection drift recovery")
}

private func reviewBadgePauseLifecycle() {
    let now = Date(timeIntervalSince1970: 1_700_000_000)
    let oneHour = ReviewBadgePausePolicy.pauseOneHour(preferences: .default, now: now)
    expect(ReviewBadgePausePolicy.isPaused(preferences: oneHour, now: now.addingTimeInterval(1800)), "paused at +30m")
    expect(!ReviewBadgePausePolicy.isPaused(preferences: oneHour, now: now.addingTimeInterval(3601)), "expired after +1h")

    let cleared = ReviewBadgePausePolicy.clearIfExpired(preferences: oneHour, now: now.addingTimeInterval(3601))
    expect(cleared.reviewBadgePausedUntilISO == nil, "expired pause clears ISO timestamp")

    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let tomorrow = ReviewBadgePausePolicy.pauseUntilTomorrow(preferences: .default, now: now, calendar: calendar)
    let pausedUntil = ReviewBadgePausePolicy.pausedUntilDate(from: tomorrow, now: now)!
    expect(calendar.component(.hour, from: pausedUntil) == 0 && pausedUntil > now, "paused until local midnight")

    let resumed = ReviewBadgePausePolicy.resumed(preferences: tomorrow)
    expect(!ReviewBadgePausePolicy.isPaused(preferences: resumed, now: now), "manual resume clears pause")
}

private func quickJumpCatalogSearch() {
    expect(!QuickJumpCatalog.search(query: "").isEmpty, "empty query returns default suggestions")

    let ollamaResults = QuickJumpCatalog.search(query: "Ollama")
    expect(ollamaResults.first?.destination == .settingsTab("models", highlightItemID: "models.local"), "Ollama hits models.local")

    let redactionResults = QuickJumpCatalog.search(query: "脱敏")
    expect(redactionResults.contains { $0.destination == .settingsTab("privacy", highlightItemID: "privacy.redaction") }, "脱敏 hits privacy")

    let translateResults = QuickJumpCatalog.search(query: "翻译快捷键")
    expect(translateResults.contains { $0.destination == .settingsTab("shortcuts", highlightItemID: "shortcuts.translate") }, "翻译快捷键 hits shortcuts")

    let defaultStyleResults = QuickJumpCatalog.search(query: "默认档位")
    expect(defaultStyleResults.first?.destination == .settingsTab("general", highlightItemID: "general.defaultStyle"), "默认档位 hits general")

    expect(QuickJumpCatalog.search(query: "zzznomatch999").isEmpty, "non-matching query returns empty")
}
