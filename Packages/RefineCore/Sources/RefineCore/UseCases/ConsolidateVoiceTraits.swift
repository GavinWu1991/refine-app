import Foundation

public enum VoiceConsolidationOutcome: Sendable, Equatable {
    case updated(snapshot: VoiceProfileSnapshot, summary: ConsolidationSummary)
    case skipped(message: String, snapshot: VoiceProfileSnapshot)
    case failed(message: String, snapshot: VoiceProfileSnapshot)
}

public struct ConsolidateVoiceTraits: Sendable {
    private let repository: any UserVoiceProfileRepository
    private let client: VoiceProfileSynthesizerClient
    private let synthesizer: SynthesizeUserVoiceProfile
    private let redactionEngine: RedactionEngine
    private let usageEvents: (any UsageEventRepository)?
    private let loadCredentials: @Sendable () -> VoiceSynthesisCredentials?

    public init(
        repository: any UserVoiceProfileRepository,
        client: VoiceProfileSynthesizerClient = VoiceProfileSynthesizerClient(),
        synthesizer: SynthesizeUserVoiceProfile,
        redactionEngine: RedactionEngine = RedactionEngine(),
        usageEvents: (any UsageEventRepository)? = nil,
        loadCredentials: @escaping @Sendable () -> VoiceSynthesisCredentials?
    ) {
        self.repository = repository
        self.client = client
        self.synthesizer = synthesizer
        self.redactionEngine = redactionEngine
        self.usageEvents = usageEvents
        self.loadCredentials = loadCredentials
    }

    public func execute(
        scope: ConsolidationScope,
        redactionPreferences: RedactionPreferences = .default,
        customRules: CompiledCustomRules = .empty
    ) async -> VoiceConsolidationOutcome {
        let now = Timestamp.string()
        let snapshot: VoiceProfileSnapshot
        do {
            snapshot = try await repository.loadSnapshot(now: now)
        } catch {
            let fallback = VoiceProfileSnapshot(profile: UserVoiceProfile.makeDefault(now: now), traits: [])
            return .failed(message: "无法读取个人表达画像数据。", snapshot: fallback)
        }

        switch scope {
        case .single(let traitID):
            return await executeSingle(
                traitID: traitID,
                snapshot: snapshot,
                redactionPreferences: redactionPreferences,
                customRules: customRules,
                now: now
            )
        case .incremental:
            return await executeBatch(
                snapshot: snapshot,
                resynthesizeFirst: false,
                redactionPreferences: redactionPreferences,
                customRules: customRules,
                now: now
            )
        case .full:
            return await executeBatch(
                snapshot: snapshot,
                resynthesizeFirst: true,
                redactionPreferences: redactionPreferences,
                customRules: customRules,
                now: now
            )
        }
    }

    private func executeSingle(
        traitID: String,
        snapshot: VoiceProfileSnapshot,
        redactionPreferences: RedactionPreferences,
        customRules: CompiledCustomRules,
        now: String
    ) async -> VoiceConsolidationOutcome {
        guard let target = snapshot.traits.first(where: { $0.id == traitID && $0.deletedAt == nil }) else {
            return .skipped(message: "未找到该表达特征。", snapshot: snapshot)
        }
        let others = snapshot.traits.filter { $0.id != traitID && $0.deletedAt == nil }

        guard let resolved = loadCredentials() else {
            return await runLocalSingleFallback(target: target, others: others, snapshot: snapshot, now: now)
        }

        let startedAt = Date()
        do {
            let bundle = try await repository.adoptedSynthesisSamples(limit: 15)
            let redactedSamples = bundle.samples.map { sample in
                AdoptedPolishSample(
                    recordID: sample.recordID,
                    polishedText: scrub(sample.polishedText, preferences: redactionPreferences, customRules: customRules),
                    adoptedAt: sample.adoptedAt
                )
            }
            let calibrated = try await client.calibrateSingleTrait(
                target: target,
                otherTraits: others,
                samples: redactedSamples,
                credentials: resolved.credentials
            )
            try Task.checkCancellation()

            let elapsedMs = max(0, Int(Date().timeIntervalSince(startedAt) * 1000))
            try? await usageEvents?.insert(LLMUsageEvent(
                polishRecordID: nil,
                loopType: .consolidation,
                provider: resolved.credentials.provider.rawValue,
                model: resolved.credentials.model,
                outcome: .succeeded,
                durationMs: elapsedMs,
                usage: TokenEstimator.estimateUsage(promptText: target.title, completionText: calibrated.guidance),
                createdAt: now
            ))

            if let dupID = calibrated.duplicateOfTraitID,
               let dupTarget = others.first(where: { $0.id == dupID && $0.state != .muted }) {
                var mergedTraits = snapshot.traits.filter { $0.id != target.id }
                if let idx = mergedTraits.firstIndex(where: { $0.id == dupTarget.id }) {
                    mergedTraits[idx].evidenceCount += target.evidenceCount
                }
                let summary = VoiceProfileSummaryBuilder.build(traits: mergedTraits)
                let saved = try await repository.mergeTraits(
                    sourceTraitID: target.id,
                    into: dupTarget.id,
                    summaryText: summary,
                    at: now
                )
                return .updated(
                    snapshot: saved,
                    summary: ConsolidationSummary(
                        mode: .semanticLLM,
                        processedCount: 1,
                        mergedCount: 1,
                        createdConceptCount: 0,
                        assignedClusterTitle: dupTarget.title
                    )
                )
            }

            var updated = target
            updated.category = calibrated.category
            updated.canonicalTopic = calibrated.canonicalTopic
            updated.title = calibrated.title
            updated.guidance = calibrated.guidance
            updated.evidenceCount = max(target.evidenceCount, calibrated.evidenceCount)
            updated.consolidationSource = "llm_matched"
            updated.updatedAt = now

            var nextTraits = snapshot.traits
            if let idx = nextTraits.firstIndex(where: { $0.id == updated.id }) {
                nextTraits[idx] = updated
            }
            let summary = VoiceProfileSummaryBuilder.build(traits: nextTraits)
            let saved = try await repository.updateSingleTrait(updated, summaryText: summary, at: now)
            return .updated(
                snapshot: saved,
                summary: ConsolidationSummary(
                    mode: .semanticLLM,
                    processedCount: 1,
                    mergedCount: 0,
                    createdConceptCount: 0,
                    assignedClusterTitle: updated.title
                )
            )
        } catch {
            if PolishFailure.isCancellation(error) || Task.isCancelled {
                return .failed(message: "已取消单条特征整理，原有特征保持不变。", snapshot: snapshot)
            }
            return await runLocalSingleFallback(target: target, others: others, snapshot: snapshot, now: now)
        }
    }

    private func executeBatch(
        snapshot: VoiceProfileSnapshot,
        resynthesizeFirst: Bool,
        redactionPreferences: RedactionPreferences,
        customRules: CompiledCustomRules,
        now: String
    ) async -> VoiceConsolidationOutcome {
        var workingSnapshot = snapshot
        if resynthesizeFirst {
            let outcome = await synthesizer.execute(
                mode: .manual,
                redactionPreferences: redactionPreferences,
                customRules: customRules
            )
            switch outcome {
            case .updated(let refreshed, _, _):
                workingSnapshot = refreshed
            case .failed(let message, _):
                if message.contains("取消") {
                    return .failed(message: message, snapshot: snapshot)
                }
            default:
                break
            }
        }

        let activeNonMuted = workingSnapshot.traits.filter { $0.deletedAt == nil && $0.state != .muted }
        guard activeNonMuted.count >= 2 else {
            return .skipped(message: "当前没有需要去重合并的重复特征。", snapshot: workingSnapshot)
        }

        guard let resolved = loadCredentials() else {
            return await runLocalBatchFallback(snapshot: workingSnapshot, now: now)
        }

        let startedAt = Date()
        do {
            let groups = try await client.consolidateBatch(
                traits: activeNonMuted,
                credentials: resolved.credentials
            )
            try Task.checkCancellation()

            let elapsedMs = max(0, Int(Date().timeIntervalSince(startedAt) * 1000))
            try? await usageEvents?.insert(LLMUsageEvent(
                polishRecordID: nil,
                loopType: .consolidation,
                provider: resolved.credentials.provider.rawValue,
                model: resolved.credentials.model,
                outcome: .succeeded,
                durationMs: elapsedMs,
                usage: TokenEstimator.estimateUsage(
                    promptText: activeNonMuted.map(\.title).joined(separator: " "),
                    completionText: ""
                ),
                createdAt: now
            ))

            guard !groups.isEmpty else {
                return .updated(
                    snapshot: workingSnapshot,
                    summary: ConsolidationSummary(
                        mode: .semanticLLM,
                        processedCount: activeNonMuted.count,
                        mergedCount: 0,
                        createdConceptCount: 0
                    )
                )
            }

            let traitsByID = Dictionary(uniqueKeysWithValues: workingSnapshot.traits.map { ($0.id, $0) })
            var primaryUpdates: [UserVoiceTrait] = []
            var merges: [VoiceTraitMergeReference] = []
            var removedIDs = Set<String>()

            for group in groups {
                guard var primary = traitsByID[group.primaryTraitID] else { continue }
                primary.category = group.category
                primary.canonicalTopic = group.canonicalTopic
                if primary.sourceOrigin != .userEdited {
                    primary.title = group.title
                    primary.guidance = group.guidance
                }
                primary.evidenceCount = max(primary.evidenceCount, group.combinedEvidenceCount)
                primary.consolidationSource = "llm_consolidated"
                primary.updatedAt = now
                primaryUpdates.append(primary)

                for rid in group.redundantTraitIDs {
                    removedIDs.insert(rid)
                    merges.append(VoiceTraitMergeReference(redundantID: rid, mergedIntoID: primary.id))
                }
            }

            let updatesByID = Dictionary(uniqueKeysWithValues: primaryUpdates.map { ($0.id, $0) })
            let nextTraits = workingSnapshot.traits.compactMap { trait -> UserVoiceTrait? in
                if removedIDs.contains(trait.id) { return nil }
                return updatesByID[trait.id] ?? trait
            }
            let summaryText = VoiceProfileSummaryBuilder.build(traits: nextTraits)
            let saved = try await repository.applyTraitConsolidation(
                primaryTraitsToUpdate: primaryUpdates,
                redundantMerges: merges,
                summaryText: summaryText,
                at: now
            )
            return .updated(
                snapshot: saved,
                summary: ConsolidationSummary(
                    mode: .semanticLLM,
                    processedCount: activeNonMuted.count,
                    mergedCount: merges.count,
                    createdConceptCount: 0
                )
            )
        } catch {
            if PolishFailure.isCancellation(error) || Task.isCancelled {
                return .failed(message: "已取消特征去重整理，原有画像保持不变。", snapshot: workingSnapshot)
            }
            return await runLocalBatchFallback(snapshot: workingSnapshot, now: now)
        }
    }

    private func runLocalSingleFallback(
        target: UserVoiceTrait,
        others: [UserVoiceTrait],
        snapshot: VoiceProfileSnapshot,
        now: String
    ) async -> VoiceConsolidationOutcome {
        let key = VoiceTraitKeyNormalizer.normalize(
            category: target.category,
            title: target.title,
            guidance: target.guidance
        )
        if let dup = others.first(where: {
            $0.state != .muted && VoiceTraitKeyNormalizer.areNearDuplicates(
                categoryA: target.category,
                titleA: target.title,
                guidanceA: target.guidance,
                categoryB: $0.category,
                titleB: $0.title,
                guidanceB: $0.guidance
            )
        }) {
            let nextTraits = snapshot.traits.filter { $0.id != target.id }
            let summary = VoiceProfileSummaryBuilder.build(traits: nextTraits)
            if let saved = try? await repository.mergeTraits(
                sourceTraitID: target.id,
                into: dup.id,
                summaryText: summary,
                at: now
            ) {
                return .updated(
                    snapshot: saved,
                    summary: ConsolidationSummary(
                        mode: .localFallback,
                        processedCount: 1,
                        mergedCount: 1,
                        createdConceptCount: 0,
                        assignedClusterTitle: dup.title
                    )
                )
            }
        }

        var updated = target
        updated.canonicalTopic = key
        updated.consolidationSource = "local_rule"
        updated.updatedAt = now
        let nextTraits = snapshot.traits.map { $0.id == updated.id ? updated : $0 }
        let summary = VoiceProfileSummaryBuilder.build(traits: nextTraits)
        if let saved = try? await repository.updateSingleTrait(updated, summaryText: summary, at: now) {
            return .updated(
                snapshot: saved,
                summary: ConsolidationSummary(
                    mode: .localFallback,
                    processedCount: 1,
                    mergedCount: 0,
                    createdConceptCount: 0,
                    assignedClusterTitle: updated.title
                )
            )
        }
        return .failed(message: "本地特征整理失败，已保留原有特征。", snapshot: snapshot)
    }

    private func runLocalBatchFallback(
        snapshot: VoiceProfileSnapshot,
        now: String
    ) async -> VoiceConsolidationOutcome {
        let active = snapshot.traits
            .filter { $0.deletedAt == nil && $0.state != .muted }
            .sorted { lhs, rhs in
                if lhs.state == .pinned, rhs.state != .pinned { return true }
                if lhs.state != .pinned, rhs.state == .pinned { return false }
                if lhs.sourceOrigin == .userEdited, rhs.sourceOrigin != .userEdited { return true }
                if lhs.sourceOrigin != .userEdited, rhs.sourceOrigin == .userEdited { return false }
                return lhs.evidenceCount > rhs.evidenceCount
            }

        var kept: [UserVoiceTrait] = []
        var primaryUpdates: [UserVoiceTrait] = []
        var merges: [VoiceTraitMergeReference] = []
        var removedIDs = Set<String>()

        for trait in active {
            if let matchIndex = kept.firstIndex(where: { existing in
                VoiceTraitKeyNormalizer.areNearDuplicates(
                    categoryA: existing.category,
                    titleA: existing.title,
                    guidanceA: existing.guidance,
                    categoryB: trait.category,
                    titleB: trait.title,
                    guidanceB: trait.guidance
                )
            }) {
                kept[matchIndex].evidenceCount += trait.evidenceCount
                kept[matchIndex].consolidationSource = "local_rule"
                kept[matchIndex].updatedAt = now
                if !primaryUpdates.contains(where: { $0.id == kept[matchIndex].id }) {
                    primaryUpdates.append(kept[matchIndex])
                } else if let uIdx = primaryUpdates.firstIndex(where: { $0.id == kept[matchIndex].id }) {
                    primaryUpdates[uIdx] = kept[matchIndex]
                }
                merges.append(VoiceTraitMergeReference(redundantID: trait.id, mergedIntoID: kept[matchIndex].id))
                removedIDs.insert(trait.id)
            } else {
                kept.append(trait)
            }
        }

        guard !merges.isEmpty else {
            return .updated(
                snapshot: snapshot,
                summary: ConsolidationSummary(
                    mode: .localFallback,
                    processedCount: active.count,
                    mergedCount: 0,
                    createdConceptCount: 0
                )
            )
        }

        let updatesByID = Dictionary(uniqueKeysWithValues: primaryUpdates.map { ($0.id, $0) })
        let nextTraits = snapshot.traits.compactMap { t -> UserVoiceTrait? in
            if removedIDs.contains(t.id) { return nil }
            return updatesByID[t.id] ?? t
        }
        let summaryText = VoiceProfileSummaryBuilder.build(traits: nextTraits)
        do {
            let saved = try await repository.applyTraitConsolidation(
                primaryTraitsToUpdate: primaryUpdates,
                redundantMerges: merges,
                summaryText: summaryText,
                at: now
            )
            return .updated(
                snapshot: saved,
                summary: ConsolidationSummary(
                    mode: .localFallback,
                    processedCount: active.count,
                    mergedCount: merges.count,
                    createdConceptCount: 0
                )
            )
        } catch {
            return .failed(message: "本地规则去重保存失败，已保留原有画像。", snapshot: snapshot)
        }
    }

    private func scrub(
        _ text: String,
        preferences: RedactionPreferences,
        customRules: CompiledCustomRules
    ) -> String {
        guard !text.isEmpty else { return text }
        var effective = preferences.isEnabled ? preferences : .default
        effective.isEnabled = true
        effective.emailMode = .redact
        effective.enableNetworkIdentifiers = true
        let redacted = redactionEngine.redact(text, preferences: effective, customRules: customRules).redactedText
        return redactionEngine.maskHighRiskForHistory(redacted, customRules: customRules)
    }
}
