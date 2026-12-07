import Foundation
import RefineCore

func runSceneToneAndSkipChecks() {
    sceneCatalogMatchesKnownApps()
    openingStyleFollowsPriority()
    habitOpeningAndThresholds()
    oldPreferencesDecodeSceneDefaults()
    compactSessionPinsOpeningBuiltin()
    skipPrecheckOnlyStopsClosedCases()
    skipGateHoldsOnlyTheSentinel()
    skipPromptVersionStaysSplit()
}

private func sceneCatalogMatchesKnownApps() {
    expect(SceneToneCatalog.match(bundleID: "com.tinyspeck.slackmacgap")?.id == "slack", "slack matches")
    expect(SceneToneCatalog.match(bundleID: "com.hnc.Discord")?.recommendedTone == .casual, "discord is casual")
    expect(SceneToneCatalog.match(bundleID: "com.microsoft.teams2")?.id == "teams", "teams prefix covers teams2")
    expect(SceneToneCatalog.match(bundleID: "com.microsoft.edgemac") == nil, "edge is not teams")
    expect(SceneToneCatalog.match(bundleID: "com.google.Chrome") == nil, "chrome is not a scene")
    expect(SceneToneCatalog.match(bundleID: "com.apple.Safari") == nil, "safari is not a scene")
    expect(SceneToneCatalog.match(bundleID: "com.electron.lark")?.id == "feishu", "feishu exact id")
    expect(SceneToneCatalog.match(bundleID: "com.larksuite.larkApp")?.id == "lark", "lark is separate")
    expect(SceneToneCatalog.match(bundleID: "com.tencent.xin")?.id == "wechat", "legacy wechat")
    expect(SceneToneCatalog.match(bundleID: "ru.keepcoder.Telegram")?.id == "telegram", "telegram mac")
    expect(SceneToneCatalog.match(bundleID: "org.telegram.desktop")?.id == "telegram", "telegram desktop")
    expect(SceneToneCatalog.match(bundleID: "com.apple.dt.Xcode")?.recommendedTone == .technical, "xcode is technical")
    expect(SceneToneCatalog.match(bundleID: "com.microsoft.VSCodeInsiders")?.id == "vscode", "vscode insiders")
    expect(SceneToneCatalog.match(bundleID: "com.todesktop.230313mzl4w4u92")?.id == "cursor", "cursor exact id")
    expect(SceneToneCatalog.match(bundleID: "com.todesktop.other") == nil, "cursor is not a prefix")
    expect(SceneToneCatalog.match(bundleID: "com.apple.Terminal")?.recommendedTone == .technical, "terminal")
    expect(SceneToneCatalog.match(bundleID: "com.googlecode.iterm2")?.id == "iterm2", "iterm2")
    expect(SceneToneCatalog.match(bundleID: "dev.warp.Warp-Stable")?.id == "warp", "warp")
    expect(SceneToneCatalog.match(bundleID: "com.linear")?.id == "linear", "linear")
    expect(SceneToneCatalog.match(bundleID: "com.apple.mail")?.recommendedTone == .formal, "mail is formal")
    expect(SceneToneCatalog.match(bundleID: "com.microsoft.Outlook")?.id == "outlook", "outlook")
    expect(SceneToneCatalog.match(bundleID: "com.readdle.SparkDesktop")?.id == "spark", "spark")
    expect(SceneToneCatalog.match(bundleID: nil) == nil, "missing bundle is not a scene")
    expect(SceneToneCatalog.match(bundleID: "  ") == nil, "blank bundle is not a scene")
}

private func openingStyleFollowsPriority() {
    let quick = [
        PolishStyleID.styleID(for: .casual),
        PolishStyleID.styleID(for: .technical),
        PolishStyleID.styleID(for: .formal),
    ]
    let slack = "com.tinyspeck.slackmacgap"

    let recommended = CandidatePreferences.default.openingStyle(bundleID: slack, quickCandidateIDs: quick)
    expect(recommended.styleID == PolishStyleID.styleID(for: .casual), "slack opens casual")
    expect(recommended.showsRecommendation, "slack shows the recommendation")
    expect(recommended.sceneDisplayName == "Slack", "slack badge name")

    let overridden = CandidatePreferences(
        rememberPerApp: true,
        enableAutoSceneDetection: false,
        sceneToneOverrides: ["slack": .formal],
        styleIDByBundleID: [slack: PolishStyleID.styleID(for: .technical)]
    )
    let before = overridden
    let overrideChoice = overridden.openingStyle(bundleID: slack, quickCandidateIDs: quick)
    expect(overrideChoice.styleID == PolishStyleID.styleID(for: .formal), "explicit override beats memory")
    expect(!overrideChoice.showsRecommendation, "override is not a recommendation")
    expect(overrideChoice.sceneDisplayName == "Slack", "override still knows the scene")
    expect(overridden == before, "opening does not write preferences")

    let remembered = overridden.rememberingStyle(PolishStyleID.styleID(for: .casual), in: slack)
    let afterRemember = remembered.openingStyle(bundleID: slack, quickCandidateIDs: quick)
    expect(afterRemember.styleID == PolishStyleID.styleID(for: .formal), "remembering cannot replace an override")

    let rememberedBuiltin = CandidatePreferences(
        rememberPerApp: true,
        styleIDByBundleID: [slack: PolishStyleID.styleID(for: .formal)]
    )
    let memoryChoice = rememberedBuiltin.openingStyle(
        bundleID: slack,
        quickCandidateIDs: [PolishStyleID.styleID(for: .casual)]
    )
    expect(memoryChoice.styleID == PolishStyleID.styleID(for: .formal), "remembered builtin outside the quick list still opens")
    expect(!memoryChoice.showsRecommendation, "remembered style hides the badge")

    let staleCustom = CandidatePreferences(
        rememberPerApp: true,
        styleIDByBundleID: [slack: "custom.gone"]
    )
    let fellThrough = staleCustom.openingStyle(bundleID: slack, quickCandidateIDs: quick)
    expect(fellThrough.styleID == PolishStyleID.styleID(for: .casual), "stale custom memory falls through to the scene")
    expect(fellThrough.showsRecommendation, "scene recommendation returns after a stale memory")

    let chrome = CandidatePreferences.default.openingStyle(bundleID: "com.google.Chrome", quickCandidateIDs: quick)
    expect(chrome.styleID == CandidatePreferences.default.defaultStyleID, "unknown app uses the global default")
    expect(!chrome.showsRecommendation && chrome.sceneDisplayName == nil, "unknown app has no badge")

    let missing = CandidatePreferences.default.openingStyle(bundleID: nil, quickCandidateIDs: quick)
    expect(missing.styleID == chrome.styleID && !missing.showsRecommendation, "missing app uses the global default")
}

private func habitOpeningAndThresholds() {
    let quick = [
        PolishStyleID.styleID(for: .casual),
        PolishStyleID.styleID(for: .technical),
        PolishStyleID.styleID(for: .formal),
    ]
    let ona = "jp.co.omnigroup.OmniNote"
    let slack = "com.tinyspeck.slackmacgap"
    let now = Date(timeIntervalSince1970: 1_700_000_000)
    let fixedNow = { now }

    var seeded = CandidatePreferences.default
    for offset in 0..<5 {
        seeded = seeded.recordingHabitAdopt(
            styleID: PolishStyleID.styleID(for: .technical),
            in: ona,
            displayName: "ONA",
            adoptedAt: now.addingTimeInterval(Double(-offset * 3600)),
            quickCandidateIDs: quick
        )
    }
    seeded = seeded.recordingHabitAdopt(
        styleID: PolishStyleID.styleID(for: .casual),
        in: ona,
        displayName: "ONA",
        adoptedAt: now.addingTimeInterval(-50_000),
        quickCandidateIDs: quick
    )
    let learned = seeded.openingStyle(bundleID: ona, quickCandidateIDs: quick, now: fixedNow())
    expect(learned.styleID == PolishStyleID.styleID(for: .technical), "habit threshold recommends technical")
    expect(learned.showsRecommendation, "learned habit shows recommendation")
    expect(learned.sceneDisplayName == "ONA", "learned habit carries display name")

    let oneShot = seeded.recordingHabitAdopt(
        styleID: PolishStyleID.styleID(for: .technical),
        in: "one.adopt.app",
        displayName: nil,
        adoptedAt: now,
        quickCandidateIDs: quick
    )
    let notYet = oneShot.openingStyle(bundleID: "one.adopt.app", quickCandidateIDs: quick, now: fixedNow())
    expect(notYet.styleID == CandidatePreferences.default.defaultStyleID, "single adopt does not change opening")

    var tie = CandidatePreferences.default
    for _ in 0..<3 {
        tie = tie.recordingHabitAdopt(
            styleID: PolishStyleID.styleID(for: .technical),
            in: ona,
            displayName: "ONA",
            adoptedAt: now,
            quickCandidateIDs: quick
        )
        tie = tie.recordingHabitAdopt(
            styleID: PolishStyleID.styleID(for: .casual),
            in: ona,
            displayName: "ONA",
            adoptedAt: now,
            quickCandidateIDs: quick
        )
    }
    let tiedOna = tie.openingStyle(bundleID: ona, quickCandidateIDs: quick, now: fixedNow())
    expect(tiedOna.styleID == CandidatePreferences.default.defaultStyleID, "3/3 tie does not change opening style")
    expect(!tiedOna.showsRecommendation, "3/3 tie does not show recommendation")

    let slackOpening = seeded.openingStyle(bundleID: slack, quickCandidateIDs: quick, now: fixedNow())
    expect(slackOpening.styleID == PolishStyleID.styleID(for: .casual), "ona habit does not affect slack")

    let pinned = seeded.pinningHabit(in: ona, to: PolishStyleID.styleID(for: .formal))
        .openingStyle(
            bundleID: ona,
            quickCandidateIDs: quick,
            now: fixedNow()
        )
    expect(pinned.styleID == PolishStyleID.styleID(for: .formal), "pinned habit wins over learned")
    expect(!pinned.showsRecommendation, "pinned habit hides recommendation")

    let pinnedBeatsOverride = seeded
        .pinningHabit(in: slack, to: PolishStyleID.styleID(for: .technical))
        .openingStyle(
            bundleID: slack,
            quickCandidateIDs: quick,
            now: fixedNow()
        )
    expect(pinnedBeatsOverride.styleID == PolishStyleID.styleID(for: .technical), "pinned habit beats scene recommendation")

    let disabled = seeded
    var disabledCopy = disabled
    disabledCopy.enableHabitRecommendation = false
    let withoutLearned = disabledCopy.openingStyle(bundleID: ona, quickCandidateIDs: quick, now: fixedNow())
    expect(withoutLearned.styleID == CandidatePreferences.default.defaultStyleID, "habit switch off drops learned opening")
    expect(!withoutLearned.showsRecommendation, "habit switch off hides learned badge")

    let stillPinned = disabledCopy
        .pinningHabit(in: ona, to: PolishStyleID.styleID(for: .formal))
        .openingStyle(bundleID: ona, quickCandidateIDs: quick, now: fixedNow())
    expect(stillPinned.styleID == PolishStyleID.styleID(for: .formal), "habit switch off keeps pinned opening")

    var blankName = CandidatePreferences.default
    for offset in 0..<6 {
        blankName = blankName.recordingHabitAdopt(
            styleID: PolishStyleID.styleID(for: .technical),
            in: "blank.name.app",
            displayName: "",
            adoptedAt: now.addingTimeInterval(Double(-offset * 3600)),
            quickCandidateIDs: quick
        )
    }
    let blankOpening = blankName.openingStyle(bundleID: "blank.name.app", quickCandidateIDs: quick, now: fixedNow())
    expect(blankOpening.sceneDisplayName == nil, "blank display name stays empty for badge fallback")

    let legacyData = Data(#"{"defaultTone":"technical","rememberPerApp":true}"#.utf8)
    let legacy = try? JSONDecoder().decode(CandidatePreferences.self, from: legacyData)
    expect(legacy?.enableHabitRecommendation == true, "old json enables habit recommendation")
    expect(legacy?.habitsByApp.isEmpty == true, "old json has no habits")
    let legacySlack = legacy?.openingStyle(bundleID: slack, quickCandidateIDs: quick)
    expect(legacySlack?.styleID == PolishStyleID.styleID(for: .casual), "old json keeps scene opening")

    let beforeSyntax = CandidatePreferences.default.recordingHabitAdopt(
        styleID: PolishStyleID.syntaxFix,
        in: ona,
        displayName: "ONA",
        adoptedAt: now,
        quickCandidateIDs: quick
    )
    expect(beforeSyntax.habitsByApp[ona] == nil, "syntax fix adopt is not recorded")
}

private func oldPreferencesDecodeSceneDefaults() {
    let data = Data(#"{"defaultTone":"technical","rememberPerApp":true,"toneByBundleID":{"com.apple.mail":"formal"}}"#.utf8)
    let decoded = try? JSONDecoder().decode(CandidatePreferences.self, from: data)
    expect(decoded?.enableAutoSceneDetection == true, "old json enables scene detection")
    expect(decoded?.enableSkipDetection == true, "old json enables skip detection")
    expect(decoded?.sceneToneOverrides.isEmpty == true, "old json has no scene overrides")
    expect(decoded?.toneByBundleID["com.apple.mail"] == .formal, "old remembered tone stays")

    let dirty = Data(#"{"sceneToneOverrides":{"slack":"formal","not-an-app":"casual","slack ":"nope"}}"#.utf8)
    let cleaned = try? JSONDecoder().decode(CandidatePreferences.self, from: dirty)
    expect(cleaned?.sceneToneOverrides == ["slack": .formal], "unknown scene overrides are dropped")

    let encoded = try? JSONEncoder().encode(CandidatePreferences.default)
    let roundTrip = encoded.flatMap { try? JSONDecoder().decode(CandidatePreferences.self, from: $0) }
    expect(roundTrip == CandidatePreferences.default, "new preference fields round-trip")
}

private func compactSessionPinsOpeningBuiltin() {
    let casual = PolishStyle.builtIn(for: .casual)
    let technical = PolishStyle.builtIn(for: .technical)
    let formal = PolishStyle.builtIn(for: .formal)
    let catalog = ResolvedStyleCatalog(
        orderedStyles: [casual, technical, formal],
        quickStyles: [casual, technical],
        extendedStyles: [formal],
        customStyles: [],
        policy: .localDefault
    )
    var state = StyleSessionCoordinatorState()
    state.configure(
        origin: .selection,
        isExpanded: false,
        catalog: catalog,
        preferredStyleID: formal.id,
        sourceText: "Ship the note."
    )
    expect(state.selectedStyleID == formal.id, "opening builtin outside the top 3 stays selected")
    expect(state.visibleStyles.map(\.id) == [formal.id, casual.id, technical.id], "pinned builtin leads the compact list")
    _ = state.startSelectionSession(sessionID: UUID(), sourceText: "Ship the note.")
    expect(state.selectedStyleID == formal.id, "starting the session keeps the pinned opening style")
    _ = state.collapse()
    expect(state.selectedStyleID == formal.id, "collapse keeps the pinned opening builtin")

    state.configure(
        origin: .selection,
        isExpanded: false,
        catalog: catalog,
        preferredStyleID: casual.id,
        sourceText: "hello"
    )
    _ = state.expand()
    _ = state.selectStyle(formal.id)
    _ = state.collapse()
    expect(state.selectedStyleID == casual.id, "a manually chosen non-quick style falls back on collapse")
}

private func skipPrecheckOnlyStopsClosedCases() {
    let acks = ["LGTM", "lgtm", "ACK", "SGTM", "+1", "Done", "Thanks", "Thanks.", "Thanks!"]
    for ack in acks {
        expect(
            SkipPrecheck.evaluate(source: ack, targetLocale: nil, forceRewrite: false, enabled: true) == .trivialAck,
            "\(ack) is a local skip"
        )
    }
    expect(SkipPrecheck.evaluate(source: "LGTM, ship it", targetLocale: nil, forceRewrite: false, enabled: true) == nil, "mixed ack is polished")
    expect(SkipPrecheck.evaluate(source: "Thank you", targetLocale: nil, forceRewrite: false, enabled: true) == nil, "thank you is polished")
    expect(SkipPrecheck.evaluate(source: "  \n", targetLocale: nil, forceRewrite: false, enabled: true) == nil, "blank text is not a skip")
    expect(SkipPrecheck.evaluate(source: "LGTM", targetLocale: nil, forceRewrite: false, enabled: false) == nil, "skip toggle off does not skip")
    expect(SkipPrecheck.evaluate(source: "LGTM", targetLocale: nil, forceRewrite: true, enabled: true) == nil, "force rewrite does not skip")
    expect(SkipPrecheck.evaluate(source: "LGTM", targetLocale: "zh-Hans", forceRewrite: false, enabled: true) == nil, "translation does not skip")
    expect(SkipPrecheck.evaluate(source: "LGTM", targetLocale: "keep", forceRewrite: false, enabled: true) == .trivialAck, "keep locale can skip")
    expect(
        SkipPrecheck.evaluate(source: "https://example.com/doc", targetLocale: nil, forceRewrite: false, enabled: true) == .protectedOnly,
        "a lone protected span skips"
    )
    expect(
        SkipPrecheck.evaluate(source: "see https://example.com/doc", targetLocale: nil, forceRewrite: false, enabled: true) == nil,
        "prose around a protected span is polished"
    )
}

private func skipGateHoldsOnlyTheSentinel() {
    var gate = SkipStreamGate()
    for character in SkipStreamGate.sentinel.dropLast() {
        expect(gate.append(String(character)) == .hold, "sentinel prefix stays held")
    }
    expect(gate.append("]") == .hold, "complete sentinel stays held")
    expect(gate.finish() == .modelApproved, "exact sentinel approves the skip")

    var mismatch = SkipStreamGate()
    expect(mismatch.append("[") == .hold, "opening bracket can still be the sentinel")
    expect(mismatch.append("x") == .reveal("[x"), "the first mismatch reveals the held prefix")
    expect(mismatch.append("y") == .reveal("y"), "later text passes through")
    expect(mismatch.finish() == nil, "a revealed stream is not a model skip")

    var extra = SkipStreamGate()
    expect(extra.append(SkipStreamGate.sentinel + " more") == .reveal(SkipStreamGate.sentinel + " more"), "text after the sentinel is a rewrite")
    expect(extra.finish() == nil, "extra words are not a skip")
}

private func skipPromptVersionStaysSplit() {
    let style = PolishStyle.builtIn(for: .technical)
    let quiet = StylePromptComposer.compose(style: style, source: "Hello there.")
    let skipping = StylePromptComposer.compose(style: style, source: "Hello there.", allowsSkip: true)
    expect(FastLoopPrompts.version == "fast-loop-v8", "base prompt version stays v8")
    expect(!FastLoopPrompts.system.contains(SkipStreamGate.sentinel), "base system prompt has no skip sentence")
    expect(!quiet.systemPrompt.contains(SkipStreamGate.sentinel), "skip off keeps the v8 system bytes")
    expect(skipping.systemPrompt.hasSuffix(FastLoopPrompts.skipRule), "skip sentence is appended at the end")
    expect(!skipping.userMessage.contains(SkipStreamGate.sentinel), "the draft stays in the user message")
    expect(StylePromptComposer.promptVersion(allowsSkip: false) == "fast-loop-v8", "no-skip version is v8")
    expect(StylePromptComposer.promptVersion(allowsSkip: true) == "fast-loop-v9", "skip version is v9")
    expect(SyntaxFixPrompts.version == "fast-loop-syntax-fix-v1", "syntax fix version is unchanged")
    expect(!SyntaxFixPrompts.system.contains(SkipStreamGate.sentinel), "syntax fix prompt has no skip sentence")

    var tab = StyleTabSession(style: style)
    tab.markSkipped(.trivialAck)
    expect(tab.status == .skipped && !tab.isAdoptable, "a skipped tab cannot be adopted")
    tab.beginAttempt()
    expect(tab.status == .streaming && tab.skipReason == nil, "a new attempt clears the skip")
}
