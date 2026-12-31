import Foundation
import RefineCore

@MainActor
extension PolishPanelModel {
    func loadProtectedTerms() {
        guard let protectedTermsRepo else { return }
        Task { [weak self] in
            let loaded = (try? await protectedTermsRepo.listActive()) ?? []
            self?.activeProtectedTerms = loaded
        }
    }

    func refreshHunks(for styleID: String) {
        guard let tab = coordinator.tabsByStyleID[styleID],
              tab.status == .completed,
              let diff = tab.diff
        else { return }
        hunksByStyleID[styleID] = DiffHunkBuilder.buildHunks(from: diff)
    }

    var selectedHunks: [DiffHunk] {
        hunksByStyleID[selectedStyleID] ?? []
    }

    func toggleHunkDecision(styleID: String, hunkID: String) {
        guard var list = hunksByStyleID[styleID],
              let idx = list.firstIndex(where: { $0.id == hunkID && $0.isInteractive })
        else { return }
        list[idx].decision = list[idx].decision == .accepted ? .rejected : .accepted
        hunksByStyleID[styleID] = list
        coachNotice = HunkRecomposer.isAllRejected(hunks: list) ? "已保留全部原文（无改动）" : nil
    }

    func addProtectedTermFromHunk(_ term: String) {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard let protectedTermsRepo else {
            coachNotice = "已标记「\(trimmed)」不再改写"
            return
        }
        Task { [weak self] in
            guard let self else { return }
            if let saved = try? await protectedTermsRepo.upsertManual(term: trimmed, at: Timestamp.string()) {
                if !self.activeProtectedTerms.contains(where: { $0.id == saved.id }) {
                    self.activeProtectedTerms.insert(saved, at: 0)
                }
                self.coachNotice = "已将「\(trimmed)」加入个人术语白名单"
            }
        }
    }

    func setRewriteIntensity(_ intensity: RewriteIntensity) {
        guard preferences.rewriteIntensity != intensity else { return }
        preferenceStore.update { $0.rewriteIntensity = intensity }
        retry(selectedStyleID)
    }

    func applyRefinementChip(_ chip: RefinementChip) {
        let styleID = selectedStyleID
        guard let tab = coordinator.tabsByStyleID[styleID],
              tab.isAdoptable,
              let ready = activeCredentials
        else { return }

        let currentDraft = selectedHunks.isEmpty ? tab.text : HunkRecomposer.recompose(hunks: selectedHunks)
        let matchedTerms = ProtectedTermMatcher.matchingTerms(in: currentDraft, from: activeProtectedTerms)
        let composed = WritingCoachPrompts.composeRefinement(
            currentDraft: currentDraft,
            chip: chip,
            style: tab.style,
            protectedTerms: matchedTerms,
            voiceProfileSummary: voiceProfileSummaryProvider()
        )
        let redaction = redactionEngine.redact(
            composed.userMessage,
            preferences: privacyPreferenceStore.preferences,
            customRules: compiledCustomRules()
        )
        let request = PolishRequest(
            sourceText: redaction.redactedText,
            style: tab.style,
            targetLocale: nil,
            voiceProfileSummary: nil,
            intensity: preferences.rewriteIntensity,
            protectedTerms: matchedTerms,
            systemPromptOverride: composed.systemPrompt,
            userMessageOverride: redaction.redactedText,
            credentials: ready
        )
        let client = AnthropicClient.make(wireProtocol: ready.wireProtocol)
        coachAssistTask?.cancel()
        isLoadingCoachAssist = true
        coachNotice = "正在按「\(chip.titleZh)」微调…"
        coachAssistTask = Task { [weak self] in
            guard let self else { return }
            defer { self.isLoadingCoachAssist = false }
            do {
                var buffer = ""
                for try await chunk in client.stream(request) {
                    try Task.checkCancellation()
                    if case .delta(let delta) = chunk {
                        buffer += delta
                    }
                }
                let restored: String
                if redaction.hasRedactions, case .restored(let value) = self.redactionEngine.restore(buffer, using: redaction.map) {
                    restored = value
                } else {
                    restored = buffer
                }
                let trimmed = restored.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return }
                let updatedDiff = WordDiffEngine.diff(original: self.sessionSourceText, polished: trimmed)
                self.hunksByStyleID[styleID] = DiffHunkBuilder.buildHunks(from: updatedDiff)
                self.backTranslationByStyleID.removeValue(forKey: styleID)
                self.coachNotice = "已按「\(chip.titleZh)」微调"
            } catch is CancellationError {
                self.coachNotice = nil
            } catch {
                self.coachNotice = "微调失败：\(error.localizedDescription)"
            }
        }
    }

    func requestBackTranslation() {
        let styleID = selectedStyleID
        guard let tab = coordinator.tabsByStyleID[styleID],
              tab.isAdoptable,
              let ready = activeCredentials
        else { return }

        let polished = selectedHunks.isEmpty ? tab.text : HunkRecomposer.recompose(hunks: selectedHunks)
        let client = ReviewAssistClient(usageEvents: usageEvents)
        let privacyPrefs = privacyPreferenceStore.preferences
        let rules = compiledCustomRules()
        coachAssistTask?.cancel()
        isLoadingCoachAssist = true
        backTranslationError = nil

        coachAssistTask = Task { [weak self] in
            guard let self else { return }
            defer { self.isLoadingCoachAssist = false }
            do {
                let result = try await client.backTranslate(
                    original: self.sessionSourceText,
                    polished: polished,
                    credentials: ready,
                    redactionPreferences: privacyPrefs,
                    customRules: rules
                )
                try Task.checkCancellation()
                self.backTranslationByStyleID[styleID] = result
            } catch is CancellationError {
                self.backTranslationError = nil
            } catch {
                self.backTranslationError = "回译核意失败：\(error.localizedDescription)"
            }
        }
    }

    func requestInlineAlternatives(styleID: String, hunkID: String) {
        guard let list = hunksByStyleID[styleID],
              let idx = list.firstIndex(where: { $0.id == hunkID && $0.isInteractive }),
              let ready = activeCredentials
        else { return }

        let hunk = list[idx]
        let sentence = HunkRecomposer.recompose(hunks: list)
        let client = ReviewAssistClient(usageEvents: usageEvents)
        let privacyPrefs = privacyPreferenceStore.preferences
        let rules = compiledCustomRules()

        coachAssistTask?.cancel()
        isLoadingCoachAssist = true
        coachAssistTask = Task { [weak self] in
            guard let self else { return }
            defer { self.isLoadingCoachAssist = false }
            do {
                let alts = try await client.inlineAlternatives(
                    sentence: sentence,
                    originalSpan: hunk.originalText,
                    currentSpan: hunk.effectiveText,
                    credentials: ready,
                    redactionPreferences: privacyPrefs,
                    customRules: rules
                )
                try Task.checkCancellation()
                if var latest = self.hunksByStyleID[styleID],
                   let latestIdx = latest.firstIndex(where: { $0.id == hunkID }) {
                    latest[latestIdx].alternatives = alts
                    self.hunksByStyleID[styleID] = latest
                }
            } catch is CancellationError {
                return
            } catch {
                self.coachNotice = "获取近义候选失败"
            }
        }
    }

    func applyInlineAlternative(styleID: String, hunkID: String, alternative: InlineAlternative) {
        guard var list = hunksByStyleID[styleID],
              let idx = list.firstIndex(where: { $0.id == hunkID && $0.isInteractive })
        else { return }
        list[idx].polishedText = alternative.text
        list[idx].decision = .accepted
        hunksByStyleID[styleID] = list
        backTranslationByStyleID.removeValue(forKey: styleID)
        coachNotice = "已替换为「\(alternative.text)」"
    }

    func cancelCoachAssist() {
        coachAssistTask?.cancel()
        coachAssistTask = nil
        isLoadingCoachAssist = false
    }

    func recordHunkFeedbackIfNeeded(styleID: String, polishRecordID: String) {
        let hunks = hunksByStyleID[styleID] ?? []
        let rejected = hunks.filter { $0.isInteractive && $0.decision == .rejected }
        guard !rejected.isEmpty else { return }
        let now = Timestamp.string()
        let events = rejected.map { hunk in
            HunkFeedbackEvent(
                polishRecordID: polishRecordID,
                sourceSpan: hunk.originalText,
                suggestedSpan: hunk.polishedText,
                decision: .rejected,
                reasonCategory: hunk.reasonBadge?.category,
                sourceAppBundleID: bundleID,
                createdAt: now,
                updatedAt: now
            )
        }
        let feedbackRepo = hunkFeedbackRepo
        let termsRepo = protectedTermsRepo
        Task {
            try? await feedbackRepo?.record(events)
            for item in rejected {
                let candidate = item.originalText.trimmingCharacters(in: .whitespacesAndNewlines)
                if candidate.count >= 2 && candidate.count <= 40 && !candidate.contains(" ") {
                    _ = try? await termsRepo?.recordRejection(term: candidate, at: now)
                }
            }
        }
    }
}
