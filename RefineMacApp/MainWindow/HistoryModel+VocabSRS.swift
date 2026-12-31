import Foundation
import RefineCore

@MainActor
extension HistoryModel {
    static func parseDayString(_ day: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: day)
    }

    func setSRSTargetRetention(_ retention: SRSTargetRetention) {
        candidatePreferences?.update { $0.srsTargetRetention = retention }
        reloadReviewPractice()
    }

    func runLocalFSRSCalibration() {
        guard let reviewCardsRepo else { return }
        calibrationMessage = "正在本地分析历史复习记录…"
        Task { [weak self] in
            guard let self else { return }
            let since = Timestamp.string(for: Date().addingTimeInterval(-365 * 86_400))
            let logs = (try? await reviewCardsRepo.recentLogs(since: since)) ?? []
            let cards = (try? await reviewCardsRepo.allActiveCards()) ?? []
            let result = FSRSCalibrator.calibrate(logs: logs, cards: cards)
            switch result {
            case .insufficientSamples(let current, let required):
                self.calibrationMessage = "本地样本不足（当前 \(current)/\(required) 条），继续使用默认 FSRS-5/6 参数。"
            case .calibrated(let weights, let sampleCount):
                self.candidatePreferences?.update {
                    $0.srsCalibratedWeights = weights
                    $0.srsCalibratedAt = Timestamp.string()
                }
                self.calibrationMessage = "已完成个人曲线校准（基于 \(sampleCount) 条本地复习记录）。"
                self.reloadReviewPractice()
            }
        }
    }

    func toggleHalfDailyCapToday() {
        let todayKey = ReviewLoadForecaster.dayKey(for: Date())
        let isCurrentlyHalved = reviewPreferences.srsDailyCapHalvedOnDay == todayKey
        candidatePreferences?.update {
            $0.srsDailyCapHalvedOnDay = isCurrentlyHalved ? nil : todayKey
        }
        reloadReviewPractice()
    }

    func toggleVacationDeferral(days: Int = 2) {
        let isCurrentlyPaused = reviewPreferences.srsVacationUntil != nil
        if isCurrentlyPaused {
            candidatePreferences?.update { $0.srsVacationUntil = nil }
        } else {
            let until = Date().addingTimeInterval(Double(max(1, days)) * 86_400)
            let untilKey = ReviewLoadForecaster.dayKey(for: until)
            candidatePreferences?.update { $0.srsVacationUntil = untilKey }
        }
        reloadReviewPractice()
    }

    func advanceClozeHint() {
        switch clozeRevealLevel {
        case .level0IntentOnly:
            clozeRevealLevel = .level1ProgressiveClues
            clozeRevealedLetters = 1
        case .level1ProgressiveClues:
            let answerLen = practiceSession?.item.answerText.count ?? 0
            if clozeRevealedLetters < max(1, min(3, answerLen / 2)) {
                clozeRevealedLetters += 1
            } else {
                clozeRevealLevel = .level2FullAnswer
                practiceSession?.revealed = true
            }
        case .level2FullAnswer:
            practiceSession?.revealed = true
        }
    }

    func resetClozeProgress() {
        clozeRevealLevel = .level0IntentOnly
        clozeRevealedLetters = 0
    }

    func speakOffline(_ text: String) {
        guard let speechSynthesizer else {
            speechNotice = "离线语音引擎未就绪。"
            return
        }
        let accent = reviewPreferences.speechAccent
        let slow = reviewPreferences.speechSlowMode
        Task { [weak self] in
            let result = await speechSynthesizer.speak(text: text, accent: accent, slowMode: slow)
            guard let self else { return }
            switch result {
            case .started(let usedFallback):
                self.speechNotice = usedFallback ? "本机未安装所选口音，已回退至可用英语语音。" : nil
            case .emptyText:
                self.speechNotice = nil
            case .voiceUnavailable:
                self.speechNotice = "本机暂无可用的英语系统语音。"
            }
        }
    }

    func toggleSpeechAccent() {
        let next: OfflineSpeechAccent = reviewPreferences.speechAccent == .us ? .uk : .us
        candidatePreferences?.update { $0.speechAccent = next }
    }

    func toggleSpeechSlowMode() {
        let next = !reviewPreferences.speechSlowMode
        candidatePreferences?.update { $0.speechSlowMode = next }
    }

    func familiarityLevel(for expression: SavedExpression) -> FamiliarityLevel {
        let override = familiarityOverridesByID[expression.id]
        let matchingCard = allActiveReviewCards.first {
            $0.sourceKind == .savedExpression && $0.sourceID == expression.id
        }
        return FamiliarityMapper.resolveLevel(card: matchingCard, override: override)
    }

    func setFamiliarityOverride(expressionID: String, level: FamiliarityLevel?) {
        guard let familiarityOverridesRepo else { return }
        let now = Timestamp.string()
        Task { [weak self] in
            if let level {
                try? await familiarityOverridesRepo.setOverride(
                    targetKind: "saved_expression",
                    targetID: expressionID,
                    level: level,
                    at: now
                )
                self?.familiarityOverridesByID[expressionID] = level
            } else {
                try? await familiarityOverridesRepo.clearOverride(
                    targetKind: "saved_expression",
                    targetID: expressionID,
                    at: now
                )
                self?.familiarityOverridesByID.removeValue(forKey: expressionID)
            }
        }
    }

    func relatedExpressions(for expression: SavedExpression) -> [SavedExpression] {
        RelatedExpressionMatcher.findRelated(for: expression, in: savedExpressionItems, limit: 5)
    }

    func handleLeechAction(_ action: LeechAction) {
        guard let card = activeLeechCard, let reviewCardsRepo else { return }
        let now = Timestamp.string()
        var payload = card.promptPayload
        payload.leechActionCount = (payload.leechActionCount ?? 0) + 1

        switch action {
        case .pauseCard:
            payload.isPaused = true
            activeLeechCard = nil
            activeLeechStatus = nil
            Task { [weak self] in
                try? await reviewCardsRepo.updatePayload(cardID: card.id, payload: payload, at: now)
                self?.reviewNotice = "已暂停该顽固卡，不再机械重复。"
                self?.reloadReviewPractice()
            }

        case .splitCollocation:
            let shortWords = payload.answerText.split(separator: " ").prefix(2).joined(separator: " ")
            if !shortWords.isEmpty {
                payload.answerText = shortWords
                payload.hintZh = "核心搭配拆分 · \(payload.hintZh)"
            }
            activeLeechCard = nil
            activeLeechStatus = nil
            Task { [weak self] in
                try? await reviewCardsRepo.updatePayload(cardID: card.id, payload: payload, at: now)
                self?.reviewNotice = "已拆分为更短核心搭配并更新卡片。"
                self?.reloadReviewPractice()
            }

        case .regenerateExample:
            guard let client = reviewAssistClient, let creds = loadReviewAssistCredentials() else {
                reviewNotice = "当前未配置辅助模型，可先拆分搭配或暂停卡片。"
                return
            }
            let redactionPrefs = redactionPreferencesProvider()
            let rules = customRulesProvider()
            activeLeechCard = nil
            activeLeechStatus = nil
            Task { [weak self] in
                do {
                    let generated = try await client.generateLeechExample(
                        expression: payload.answerText,
                        meaningZh: payload.hintZh,
                        credentials: creds,
                        redactionPreferences: redactionPrefs,
                        customRules: rules
                    )
                    payload.promptText = generated.exampleEn
                    payload.rationaleZh = generated.meaningZh
                    try await reviewCardsRepo.updatePayload(cardID: card.id, payload: payload, at: now)
                    self?.reviewNotice = "已为顽固卡生成全新场景例句。"
                    self?.reloadReviewPractice()
                } catch {
                    self?.reviewNotice = "重生成例句失败，可改为拆分搭配或暂停。"
                }
            }
        }
    }
}
