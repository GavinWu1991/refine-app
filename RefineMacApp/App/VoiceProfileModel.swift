import Foundation
import RefineCore

struct VoiceProfileStatusNotice: Equatable {
    var message: String
    var tone: GlassStatusTone
    var showsSettingsLink: Bool = false
}

@MainActor
@Observable
final class VoiceProfileModel {
    private let repository: any UserVoiceProfileRepository
    private let synthesizer: SynthesizeUserVoiceProfile
    private let consolidator: ConsolidateVoiceTraits?
    private let privacyPreferences: PrivacyPreferenceStore
    private let compiledCustomRules: @MainActor () -> CompiledCustomRules
    private let isLocalModelActiveProvider: @MainActor () -> Bool

    private(set) var snapshot: VoiceProfileSnapshot?
    private(set) var isLoading = false
    private(set) var isSynthesizing = false
    private(set) var isConsolidatingTraits = false
    private(set) var consolidatingTraitIDs: Set<String> = []
    private(set) var statusNotice: VoiceProfileStatusNotice?

    var isSummaryExpanded = false
    var isResetConfirmationPresented = false
    var isFullTraitConsolidationConfirmPresented = false

    private var activeSynthesisTask: Task<Void, Never>?
    private var consolidationTask: Task<Void, Never>?
    private var singleTraitTasks: [String: Task<Void, Never>] = [:]

    init(
        repository: any UserVoiceProfileRepository,
        synthesizer: SynthesizeUserVoiceProfile,
        consolidator: ConsolidateVoiceTraits? = nil,
        privacyPreferences: PrivacyPreferenceStore,
        compiledCustomRules: @escaping @MainActor () -> CompiledCustomRules = { .empty },
        isLocalModelActiveProvider: @escaping @MainActor () -> Bool = { false }
    ) {
        self.repository = repository
        self.synthesizer = synthesizer
        self.consolidator = consolidator
        self.privacyPreferences = privacyPreferences
        self.compiledCustomRules = compiledCustomRules
        self.isLocalModelActiveProvider = isLocalModelActiveProvider
    }

    /// 0ms synchronous in-memory read for Fast Loop soft-constraint injection.
    var effectiveSummaryForFastLoop: String? {
        snapshot?.effectiveSummaryForFastLoop
    }

    var isEnabled: Bool {
        snapshot?.profile.isEnabled ?? true
    }

    var isUsingLocalLightweightModel: Bool {
        isLocalModelActiveProvider()
    }

    var triggerPolicy: VoiceProfileTriggerPolicy {
        .defaultPolicy
    }

    func reload() {
        let repository = repository
        isLoading = true
        Task {
            do {
                let loaded = try await repository.loadSnapshot(now: Timestamp.string())
                self.snapshot = loaded
                self.isLoading = false
                self.triggerAutomaticIfEligible()
            } catch {
                self.isLoading = false
                self.statusNotice = VoiceProfileStatusNotice(
                    message: "读取个人表达画像失败。",
                    tone: .negative
                )
            }
        }
    }

    func onPolishAdopted() {
        if var current = snapshot {
            current.totalAdoptedCount += 1
            snapshot = current
        }
        let repository = repository
        Task {
            if let refreshed = try? await repository.loadSnapshot(now: Timestamp.string()) {
                self.snapshot = refreshed
            }
            self.triggerAutomaticIfEligible()
        }
    }

    func setEnabled(_ enabled: Bool) {
        PolishResultCache.shared.invalidateAll()
        if var current = snapshot {
            current.profile.isEnabled = enabled
            snapshot = current
        }
        statusNotice = nil
        let repository = repository
        Task {
            do {
                let updated = try await repository.setEnabled(enabled, at: Timestamp.string())
                self.snapshot = updated
            } catch {
                self.statusNotice = VoiceProfileStatusNotice(
                    message: "保存开关状态失败，请重试。",
                    tone: .negative
                )
                self.reload()
            }
        }
    }

    func setTraitMuted(traitID: String, muted: Bool) {
        PolishResultCache.shared.invalidateAll()
        guard var current = snapshot,
              let index = current.traits.firstIndex(where: { $0.id == traitID })
        else { return }

        let nextState: VoiceTraitState = muted ? .muted : .active
        let now = Timestamp.string()
        current.traits[index].state = nextState
        current.traits[index].updatedAt = now
        let nextSummary = VoiceProfileSummaryBuilder.build(traits: current.traits)
        current.profile.summaryText = nextSummary
        current.profile.updatedAt = now
        snapshot = current
        statusNotice = nil

        let repository = repository
        Task {
            do {
                let saved = try await repository.updateTraitState(
                    traitID: traitID,
                    state: nextState,
                    summaryText: nextSummary,
                    at: now
                )
                self.snapshot = saved
            } catch {
                self.statusNotice = VoiceProfileStatusNotice(
                    message: "更新特征状态失败，请重试。",
                    tone: .negative
                )
                self.reload()
            }
        }
    }

    func removeTrait(traitID: String) {
        guard var current = snapshot,
              let removed = current.traits.first(where: { $0.id == traitID })
        else { return }

        let now = Timestamp.string()
        current.traits.removeAll { $0.id == traitID }
        current.suppressedTraitKeys.insert(removed.traitKey)
        let nextSummary = VoiceProfileSummaryBuilder.build(traits: current.traits)
        current.profile.summaryText = nextSummary
        current.profile.updatedAt = now
        snapshot = current
        statusNotice = VoiceProfileStatusNotice(
            message: "已移除「\(removed.title)」，后续更新不会再自动重新收录该特征。",
            tone: .neutral
        )

        let repository = repository
        Task {
            do {
                let saved = try await repository.softDeleteTrait(
                    traitID: traitID,
                    summaryText: nextSummary,
                    at: now
                )
                self.snapshot = saved
            } catch {
                self.statusNotice = VoiceProfileStatusNotice(
                    message: "移除特征失败，请重试。",
                    tone: .negative
                )
                self.reload()
            }
        }
    }

    func refreshNow() {
        guard !isSynthesizing else {
            statusNotice = VoiceProfileStatusNotice(
                message: "正在后台分析已采纳润色记录，请稍候。",
                tone: .neutral
            )
            return
        }
        statusNotice = nil
        startSynthesis(mode: .manual)
    }

    func resetProfile() {
        activeSynthesisTask?.cancel()
        activeSynthesisTask = nil
        isSynthesizing = false
        statusNotice = nil

        let repository = repository
        let now = Timestamp.string()
        if let existing = snapshot {
            snapshot = VoiceProfileSnapshot(
                profile: UserVoiceProfile.makeDefault(
                    isEnabled: existing.profile.isEnabled,
                    baselineRecordCount: existing.totalAdoptedCount,
                    lastSynthesizedAt: now,
                    now: now
                ),
                traits: [],
                suppressedTraitKeys: [],
                totalAdoptedCount: existing.totalAdoptedCount
            )
        }

        Task {
            do {
                let fresh = try await repository.resetProfile(at: now)
                self.snapshot = fresh
                self.statusNotice = VoiceProfileStatusNotice(
                    message: "已清空表达画像并重新设定学习起点；原有历史记录、薄弱点档案、诊断原料、温习计划和作答历史均完整保留。",
                    tone: .positive
                )
            } catch {
                self.statusNotice = VoiceProfileStatusNotice(
                    message: "重置画像失败，请重试。",
                    tone: .negative
                )
                self.reload()
            }
        }
    }

    func dismissNotice() {
        statusNotice = nil
    }

    // MARK: - Scheduling

    private func triggerAutomaticIfEligible() {
        guard !isSynthesizing, let snapshot else { return }
        guard triggerPolicy.shouldAutoTrigger(snapshot: snapshot) else { return }
        startSynthesis(mode: .automatic)
    }

    private func startSynthesis(mode: VoiceSynthesisTriggerMode) {
        guard !isSynthesizing else { return }
        isSynthesizing = true

        let synthesizer = synthesizer
        let redactionPrefs = privacyPreferences.preferences
        let customRules = compiledCustomRules()

        activeSynthesisTask = Task { [weak self] in
            let outcome = await Task.detached(priority: .utility) {
                await synthesizer.execute(
                    mode: mode,
                    redactionPreferences: redactionPrefs,
                    customRules: customRules
                )
            }.value

            guard let self else { return }
            self.isSynthesizing = false
            self.activeSynthesisTask = nil
            self.applyOutcome(outcome, mode: mode)
        }
    }

    private func applyOutcome(_ outcome: VoiceSynthesisOutcome, mode: VoiceSynthesisTriggerMode) {
        switch outcome {
        case .skipped(let reason):
            guard mode == .manual else { return }
            switch reason {
            case .insufficientSamples(let current, let required):
                statusNotice = VoiceProfileStatusNotice(
                    message: "当前共有 \(current) 条已采纳润色记录，至少需要 \(required) 条才能提炼稳定风格特征。",
                    tone: .warning
                )
            case .unconfigured:
                statusNotice = VoiceProfileStatusNotice(
                    message: "尚未配置可用的大模型连接，请先前往「常规与模型」完成配置。",
                    tone: .warning,
                    showsSettingsLink: true
                )
            case .disabled, .cooldownOrQuotaNotMet:
                break
            }

        case .updated(let updatedSnapshot, let addedCount, let updatedCount):
            self.snapshot = updatedSnapshot
            if mode == .manual {
                let summaryCount = updatedSnapshot.activeTraits.count
                statusNotice = VoiceProfileStatusNotice(
                    message: "画像已更新：新增 \(addedCount) 条、刷新 \(updatedCount) 条（当前生效 \(summaryCount) 条，摘要 \(updatedSnapshot.profile.summaryText.count) / 800 字符）。",
                    tone: .positive
                )
            }

        case .emptyTraitsPreserved(let preservedSnapshot, let isLocalModel):
            self.snapshot = preservedSnapshot
            if mode == .manual {
                let detail = isLocalModel
                    ? "本地轻量模型已启用更高防错门槛（至少 4 条样本复现、置信度 ≥ 0.78）。本次未提炼出符合条件的特征，已安全保留原有画像；可积累更多采纳记录或切换云端模型后再试。"
                    : "本次未从当前样本中提炼出满足防错与多样本门槛的新风格特征，已安全保留原有画像。"
                statusNotice = VoiceProfileStatusNotice(
                    message: detail,
                    tone: .warning
                )
            }

        case .failed(let message, let preservedSnapshot):
            self.snapshot = preservedSnapshot
            if mode == .manual {
                statusNotice = VoiceProfileStatusNotice(
                    message: message,
                    tone: .negative,
                    showsSettingsLink: message.contains("常规与模型")
                )
            }
        }
    }

    // MARK: - Trait Consolidation & Manual Merge

    func consolidateTraits(scope: ConsolidationScope) {
        guard let consolidator, !isConsolidatingTraits else { return }
        consolidationTask?.cancel()
        isConsolidatingTraits = true
        statusNotice = nil

        let prefs = privacyPreferences.preferences
        let rules = compiledCustomRules()

        consolidationTask = Task { [weak self, consolidator] in
            let outcome = await consolidator.execute(
                scope: scope,
                redactionPreferences: prefs,
                customRules: rules
            )
            guard let self else { return }
            self.isConsolidatingTraits = false
            self.handleConsolidationOutcome(outcome, isSingle: false)
        }
    }

    func cancelTraitConsolidation() {
        consolidationTask?.cancel()
        consolidationTask = nil
    }

    func consolidateSingleTrait(traitID: String) {
        guard let consolidator, !consolidatingTraitIDs.contains(traitID) else { return }
        consolidatingTraitIDs.insert(traitID)
        statusNotice = nil
        singleTraitTasks[traitID]?.cancel()

        let prefs = privacyPreferences.preferences
        let rules = compiledCustomRules()

        singleTraitTasks[traitID] = Task { [weak self, consolidator] in
            let outcome = await consolidator.execute(
                scope: .single(id: traitID),
                redactionPreferences: prefs,
                customRules: rules
            )
            guard let self else { return }
            self.consolidatingTraitIDs.remove(traitID)
            self.singleTraitTasks[traitID] = nil
            self.handleConsolidationOutcome(outcome, isSingle: true)
        }
    }

    func cancelSingleTraitConsolidation(traitID: String) {
        singleTraitTasks[traitID]?.cancel()
        singleTraitTasks[traitID] = nil
        consolidatingTraitIDs.remove(traitID)
    }

    func mergeTrait(sourceTraitID: String, into targetTraitID: String) {
        guard let current = snapshot, sourceTraitID != targetTraitID else { return }
        var nextTraits = current.traits.filter { $0.id != sourceTraitID }
        if let src = current.traits.first(where: { $0.id == sourceTraitID }),
           let targetIdx = nextTraits.firstIndex(where: { $0.id == targetTraitID }) {
            nextTraits[targetIdx].evidenceCount += src.evidenceCount
        }
        let nextSummary = VoiceProfileSummaryBuilder.build(traits: nextTraits)
        let now = Timestamp.string()
        Task { [weak self, repository] in
            do {
                let saved = try await repository.mergeTraits(
                    sourceTraitID: sourceTraitID,
                    into: targetTraitID,
                    summaryText: nextSummary,
                    at: now
                )
                self?.snapshot = saved
                self?.statusNotice = VoiceProfileStatusNotice(
                    message: "已合并重复风格特征并刷新摘要。",
                    tone: .positive
                )
            } catch {
                self?.statusNotice = VoiceProfileStatusNotice(
                    message: "合并风格特征失败，原有画像保持不变。",
                    tone: .negative
                )
            }
        }
    }

    private func handleConsolidationOutcome(_ outcome: VoiceConsolidationOutcome, isSingle: Bool) {
        switch outcome {
        case .updated(let updatedSnapshot, let summary):
            self.snapshot = updatedSnapshot
            if isSingle {
                let targetTitle = summary.assignedClusterTitle ?? "目标特征"
                statusNotice = VoiceProfileStatusNotice(
                    message: summary.mergedCount > 0
                        ? "已重新整理并归入「\(targetTitle)」。"
                        : "已重新整理特征「\(targetTitle)」。",
                    tone: .positive
                )
            } else if summary.mode == .localFallback {
                statusNotice = VoiceProfileStatusNotice(
                    message: "已完成本地规则去重整理：合并 \(summary.mergedCount) 条重复特征（当前活跃 \(updatedSnapshot.activeTraits.count) / 12 条）。",
                    tone: .positive
                )
            } else {
                statusNotice = VoiceProfileStatusNotice(
                    message: "特征去重完成：合并 \(summary.mergedCount) 条重复特征（当前活跃 \(updatedSnapshot.activeTraits.count) / 12 条）。",
                    tone: .positive
                )
            }
        case .skipped(let message, let preservedSnapshot):
            self.snapshot = preservedSnapshot
            statusNotice = VoiceProfileStatusNotice(message: message, tone: .neutral)
        case .failed(let message, let preservedSnapshot):
            self.snapshot = preservedSnapshot
            statusNotice = VoiceProfileStatusNotice(message: message, tone: .negative)
        }
    }
}
