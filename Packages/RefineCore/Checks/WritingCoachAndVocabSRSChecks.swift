import Foundation
import RefineCore

func runWritingCoachAndVocabSRSChecks() {
    checkCandidatePreferencesAndPayloadBackwardsCompatibility()
    checkDiffHunkAndLosslessRecomposer()
    checkLocalDiffReasonClassifier()
    checkProtectedTermMatcherAndPrompt()
    checkWritingCoachPromptsParsing()
    checkFSRS56AndCalibrator()
    checkLoadForecastSpoilerAndLeech()
    checkClozeFamiliarityRelatedAndHabit()
}

private func checkCandidatePreferencesAndPayloadBackwardsCompatibility() {
    let legacyJSON = #"{"defaultTone":"formal","returnCopies":false}"#
    let decoded = try? JSONDecoder().decode(CandidatePreferences.self, from: Data(legacyJSON.utf8))
    expect(decoded != nil, "legacy CandidatePreferences decodes")
    expect(decoded?.rewriteIntensity == .balanced, "default rewriteIntensity")
    expect(decoded?.srsTargetRetention == .balanced, "default srsTargetRetention")
    expect(decoded?.speechAccent == .us, "default speechAccent")
    expect(decoded?.dailyHabitFloorCards == 5, "default dailyHabitFloorCards")

    var prefs = CandidatePreferences.default
    prefs.rewriteIntensity = .nativeRewrite
    prefs.srsTargetRetention = .intensive
    prefs.speechAccent = .uk
    prefs.speechSlowMode = true
    prefs.dailyHabitFloorCards = 20 // clamped to 10 on decode
    let encoded = try! JSONEncoder().encode(prefs)
    let roundTripped = try! JSONDecoder().decode(CandidatePreferences.self, from: encoded)
    expect(roundTripped.rewriteIntensity == .nativeRewrite, "roundTrip rewriteIntensity")
    expect(roundTripped.srsTargetRetention == .intensive, "roundTrip srsTargetRetention")
    expect(roundTripped.speechAccent == .uk, "roundTrip speechAccent")
    expect(roundTripped.speechSlowMode == true, "roundTrip speechSlowMode")
    expect(roundTripped.dailyHabitFloorCards == 10, "clamped dailyHabitFloorCards")

    let legacyPayloadJSON = #"{"cardType":"cloze","promptText":"p","hintZh":"h","answerText":"a"}"#
    let payload = try? JSONDecoder().decode(ReviewPromptPayload.self, from: Data(legacyPayloadJSON.utf8))
    expect(payload?.isPaused == nil, "legacy payload isPaused nil")
    expect(payload?.wordFamilyKey == nil, "legacy payload wordFamilyKey nil")
}

private func checkDiffHunkAndLosslessRecomposer() {
    let original = "I just want to talk about the issue in detail."
    let polished = "I want to discuss the issue thoroughly."
    let diff = WordDiffEngine.diff(original: original, polished: polished)
    var hunks = DiffHunkBuilder.buildHunks(from: diff)
    expect(hunks.contains(where: \.isInteractive), "has interactive hunks")

    // Default all accepted equals normalized polished text
    expect(HunkRecomposer.recompose(hunks: hunks) == polished, "all accepted recomposes to polished")
    expect(!HunkRecomposer.isAllRejected(hunks: hunks), "not all rejected initially")

    // Reject all hunks strictly restores original
    for idx in hunks.indices where hunks[idx].isInteractive {
        hunks[idx].decision = .rejected
    }
    expect(HunkRecomposer.isAllRejected(hunks: hunks), "all rejected detected")
    expect(HunkRecomposer.recompose(hunks: hunks) == original, "all rejected recomposes to original")

    // Partial accept/reject
    if let firstInteractive = hunks.firstIndex(where: \.isInteractive) {
        hunks[firstInteractive].decision = .accepted
        let partial = HunkRecomposer.recompose(hunks: hunks)
        expect(partial != original && partial != polished, "partial edit differs from both endpoints")
    }
}

private func checkLocalDiffReasonClassifier() {
    let filler = LocalDiffReasonClassifier.classify(original: "just", polished: "")
    expect(filler?.category == .fillerRemoval, "filler removal detected")
    let article = LocalDiffReasonClassifier.classify(original: "", polished: "the")
    expect(article?.category == .articleFix, "article fix detected")
    let prep = LocalDiffReasonClassifier.classify(original: "on", polished: "in")
    expect(prep?.category == .prepositionFix, "preposition fix detected")
    let polite = LocalDiffReasonClassifier.classify(original: "Send it", polished: "Please send it")
    expect(polite?.category == .politenessTone, "politeness detected")
    let tense = LocalDiffReasonClassifier.classify(original: "walk", polished: "walked")
    expect(tense?.category == .tenseOrAgreement, "tense change detected")
}

private func checkProtectedTermMatcherAndPrompt() {
    let now = Timestamp.string(for: Date())
    let terms = [
        ProtectedTerm(term: "KubeFlowX", isEnabled: true, createdAt: now, updatedAt: now),
        ProtectedTerm(term: "DisabledTerm", isEnabled: false, createdAt: now, updatedAt: now),
    ]
    let matched = ProtectedTermMatcher.matchingTerms(
        in: "Please deploy KubeFlowX and DisabledTerm today.",
        from: terms
    )
    expect(matched == ["KubeFlowX"], "only enabled matching term returned")
    let missing = ProtectedTermMatcher.missingTerms(
        original: "Deploy KubeFlowX now.",
        polished: "Deploy Kubeflow now.",
        terms: ["KubeFlowX"]
    )
    expect(missing == ["KubeFlowX"], "missing altered term detected")

    let prompt = StylePromptComposer.compose(
        style: .builtInTechnical,
        source: "Deploy KubeFlowX now.",
        intensity: .minimal,
        protectedTerms: ["KubeFlowX"]
    )
    expect(prompt.systemPrompt.contains("Rewrite intensity (Minimal)"), "minimal intensity injected")
    expect(prompt.systemPrompt.contains("KubeFlowX"), "protected term injected")
}

private func checkWritingCoachPromptsParsing() {
    let backJson = #"{"chinese_literal":"请把报告发给我。","tone_shift_note_zh":"语气更直接","has_significant_tone_shift":true}"#
    let back = try? WritingCoachPrompts.parseBackTranslation(from: Data(backJson.utf8))
    expect(back?.chineseLiteral == "请把报告发给我。", "back translation literal")
    expect(back?.hasSignificantToneShift == true, "tone shift bool")

    let altJson = #"{"alternatives":[{"text":"deliver","tone_tag_zh":"正式"},{"text":"send","tone_tag_zh":"中性"},{"text":"ship","tone_tag_zh":"简短"}]}"#
    let alts = try? WritingCoachPrompts.parseInlineAlternatives(from: Data(altJson.utf8), excluding: "send")
    expect(alts?.count == 2 && alts?.contains(where: { $0.text == "deliver" }) == true, "inline alternatives excludes current")
}

private func checkFSRS56AndCalibrator() {
    let now = Date()
    let nowStr = Timestamp.string(for: now)
    let card = ReviewCard(
        sourceKind: .savedExpression,
        sourceID: "expr-1",
        cardType: .cloze,
        promptPayload: ReviewPromptPayload(cardType: .cloze, promptText: "p", hintZh: "h", answerText: "a"),
        dueAt: nowStr,
        createdAt: nowStr,
        updatedAt: nowStr
    )
    let res85 = try! ReviewScheduler.apply(
        card: card,
        rating: .good,
        reviewedAt: now,
        durationMs: 1200,
        ratingMode: .four,
        requestRetention: SRSTargetRetention.gentle.retentionValue
    )
    let res95 = try! ReviewScheduler.apply(
        card: card,
        rating: .good,
        reviewedAt: now,
        durationMs: 1200,
        ratingMode: .four,
        requestRetention: SRSTargetRetention.intensive.retentionValue
    )
    let due85 = Timestamp.date(from: res85.card.dueAt)!
    let due95 = Timestamp.date(from: res95.card.dueAt)!
    expect(due85 >= due95, "higher retention produces shorter or equal interval")

    let insufficient = FSRSCalibrator.calibrate(logs: [res85.log], cards: [card])
    if case .insufficientSamples(let current, let required) = insufficient {
        expect(current == 1 && required == 50, "calibrator reports threshold")
    } else {
        expect(false, "expected insufficient samples")
    }

    var manyLogs: [ReviewLog] = []
    for i in 0..<55 {
        let d = now.addingTimeInterval(Double(i) * 86_400)
        manyLogs.append(ReviewLog(
            cardID: card.id,
            rating: i % 5 == 0 ? .again : .good,
            reviewedAt: Timestamp.string(for: d),
            createdAt: Timestamp.string(for: d),
            updatedAt: Timestamp.string(for: d)
        ))
    }
    let calibrated = FSRSCalibrator.calibrate(logs: manyLogs, cards: [card])
    if case .calibrated(let weights, let sampleCount) = calibrated {
        expect(weights.count == 19 && sampleCount == 55, "calibrator returns 19 weights")
    } else {
        expect(false, "expected calibrated weights")
    }
}

private func checkLoadForecastSpoilerAndLeech() {
    let now = Date()
    let nowStr = Timestamp.string(for: now)
    let c1 = ReviewCard(
        sourceKind: .savedExpression,
        sourceID: "s1",
        cardType: .cloze,
        promptPayload: ReviewPromptPayload(
            cardType: .cloze,
            promptText: "p1",
            hintZh: "h1",
            answerText: "streamline",
            wordFamilyKey: "stream",
            sourceSentenceKey: "sent-1"
        ),
        lapses: 4,
        dueAt: nowStr,
        createdAt: nowStr,
        updatedAt: nowStr
    )
    let c2 = ReviewCard(
        sourceKind: .savedExpression,
        sourceID: "s2",
        cardType: .activeRecall,
        promptPayload: ReviewPromptPayload(
            cardType: .activeRecall,
            promptText: "p2",
            hintZh: "h2",
            answerText: "streamlined",
            wordFamilyKey: "stream",
            sourceSentenceKey: "sent-1"
        ),
        dueAt: nowStr,
        createdAt: nowStr,
        updatedAt: nowStr
    )

    let staggered = SpoilerProtectionScheduler.staggerDueCards([c1, c2])
    expect(staggered.today.count == 1 && staggered.deferred.count == 1, "spoiler protection staggers sibling card")

    let forecast = ReviewLoadForecaster.forecastNext7Days(
        cards: [c1, c2],
        from: now,
        vacationUntil: now
    )
    expect(forecast.count == 7 && forecast[0].isDeferredByVacation && forecast[0].dueCount == 0 && forecast[1].dueCount == 2, "vacation defers day 0 to day 1")

    let leech = LeechDetector.evaluate(card: c1, recentLogs: [])
    expect(leech.isLeech && leech.cumulativeLapses == 4, "leech detected at 4 lapses")
}

private func checkClozeFamiliarityRelatedAndHabit() {
    let nowStr = Timestamp.string(for: Date())
    let expr = SavedExpression(
        kind: .collocation,
        expressionText: "touch base",
        normalizedText: "touch base",
        meaningOrTranslation: "联系沟通",
        sourceContext: "Let's touch base before Friday.",
        sourceAppBundleID: "com.tinyspeck.slackmacgap",
        createdAt: nowStr,
        updatedAt: nowStr
    )
    let item = ClozeProgressiveEngine.makeItem(from: expr)
    expect(item.cardType == .cloze && item.promptText.contains("______"), "cloze blanks target")
    let hint1 = ClozeProgressiveEngine.hintText(answer: "touch base", level: .level1ProgressiveClues, revealedLetterCount: 1, intentZh: "联系沟通")
    expect(hint1.contains("t____ b___"), "progressive level 1 shows first letters")

    let now = Date()
    let masteredCard = ReviewCard(
        sourceKind: .savedExpression,
        sourceID: expr.id,
        cardType: .cloze,
        promptPayload: ReviewPromptPayload(cardType: .cloze, promptText: "p", hintZh: "h", answerText: "touch base"),
        fsrsState: .review,
        stability: 35.0,
        dueAt: nowStr,
        createdAt: nowStr,
        updatedAt: nowStr
    )
    expect(FamiliarityMapper.resolveLevel(card: masteredCard, override: nil) == .mastered, "stability >= 30 maps to mastered")
    expect(FamiliarityMapper.resolveLevel(card: masteredCard, override: .fuzzy) == .fuzzy, "manual override wins")

    let relatedExpr = SavedExpression(
        kind: .collocation,
        expressionText: "touch upon",
        normalizedText: "touch upon",
        meaningOrTranslation: "简要提及",
        sourceAppBundleID: "com.tinyspeck.slackmacgap",
        createdAt: nowStr,
        updatedAt: nowStr
    )
    let related = RelatedExpressionMatcher.findRelated(for: expr, in: [expr, relatedExpr])
    expect(related.map(\.id) == [relatedExpr.id], "related expression matched by stem and app")

    let logs = (0..<5).map { _ in
        ReviewLog(cardID: masteredCard.id, rating: .good, reviewedAt: nowStr, createdAt: nowStr, updatedAt: nowStr)
    }
    let habit = DailyHabitTracker.snapshot(logs: logs, cards: [masteredCard], floorTarget: 5, now: now)
    expect(habit.isFloorMet && habit.weeklyMasteredCount == 1, "daily floor met and weekly mastered counted")
}
