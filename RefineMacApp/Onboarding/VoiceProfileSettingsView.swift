import SwiftUI
import RefineCore

struct VoiceProfileSettingsView: View {
    @Bindable var model: VoiceProfileModel
    var onOpenModelSettings: () -> Void

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let snapshot = model.snapshot
        let traits = snapshot?.traits ?? []

        VStack(alignment: .leading, spacing: GlassMetrics.sectionSpacing) {
            masterControlCard(snapshot: snapshot)

            if let notice = model.statusNotice {
                GlassNoticeBanner(
                    notice.message,
                    tone: notice.tone,
                    icon: iconName(for: notice.tone)
                ) {
                    HStack(spacing: GlassMetrics.controlSpacing) {
                        if notice.showsSettingsLink {
                            RefineIconButton(
                                systemImage: "cpu",
                                tooltip: "前往模型设置"
                            ) {
                                onOpenModelSettings()
                            }
                        }
                        RefineIconButton(
                            systemImage: "xmark",
                            tooltip: "关闭提示"
                        ) {
                            model.dismissNotice()
                        }
                    }
                }
            }

            if traits.isEmpty {
                coldStartEmptyCard(snapshot: snapshot)
            } else {
                groupedTraitsSection(traits: traits)
            }

            summaryPreviewCard(snapshot: snapshot)
            resetSectionCard(hasTraits: !traits.isEmpty)
        }
        .confirmationDialog(
            "清空个人表达画像并重新学习？",
            isPresented: $model.isResetConfirmationPresented,
            titleVisibility: .visible
        ) {
            Button("清空画像并重新学习", role: .destructive) {
                model.resetProfile()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将清空当前提炼的所有表达特征与摘要，并重新设定自动学习起点。您原有的历史润色记录与薄弱点档案将 100% 完整保留。")
        }
        .confirmationDialog(
            "全量重提并去重整理表达特征？",
            isPresented: $model.isFullTraitConsolidationConfirmPresented,
            titleVisibility: .visible
        ) {
            Button("全量重提并整理") {
                model.consolidateTraits(scope: .full)
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将基于最新已采纳样本重新提炼并去重合并重复特征；您手动编辑、置顶和暂停使用的特征均会被完整保护。")
        }
    }

    // MARK: - Top Master Card

    private func masterControlCard(snapshot: VoiceProfileSnapshot?) -> some View {
        let isEnabled = snapshot?.profile.isEnabled ?? true
        let activeCount = snapshot?.activeTraits.count ?? 0
        let totalAdopted = snapshot?.totalAdoptedCount ?? 0
        let lastUpdated = formattedTimestamp(snapshot?.profile.lastSynthesizedAt)

        return RefineSettingsGroup(icon: "waveform.and.person.filled", title: "个人表达画像（软约束）") {
            RefineSettingsRow(
                title: "在润色中融入个人表达风格",
                description: "从已采纳的润色成稿中沉淀正向沟通分寸与领域词习惯，严格隔离语法错误与母语负迁移；开启后仅作为低优先级软偏好，不覆盖显式风格与核心护栏。"
            ) {
                Toggle(
                    "在润色中融入个人表达风格",
                    isOn: Binding(
                        get: { isEnabled },
                        set: { model.setEnabled($0) }
                    )
                )
                .labelsHidden()
                .toggleStyle(.switch)
            }

            RefineHairline()

            HStack(alignment: .center, spacing: GlassMetrics.controlSpacing) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        GlassStatusBadge(
                            text: isEnabled ? (activeCount > 0 ? "生效中" : "已启用 · 待生成") : "已暂停注入",
                            tone: isEnabled ? (activeCount > 0 ? .positive : .neutral) : .warning
                        )
                        GlassStatusBadge(
                            text: "活跃 \(activeCount) / 12 条",
                            tone: .neutral,
                            monospaced: true
                        )
                        GlassStatusBadge(
                            text: "累计采纳 \(totalAdopted) 条",
                            tone: .neutral,
                            monospaced: true
                        )
                        if model.isUsingLocalLightweightModel {
                            GlassStatusBadge(
                                text: "本地严格门槛",
                                tone: .neutral
                            )
                        }
                    }

                    Text("上次合成：\(lastUpdated) · 自动更新门控：新增 ≥ \(model.triggerPolicy.requiredNewAdoptedRecords) 条采纳且间隔 ≥ 24 小时")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)

                if model.isConsolidatingTraits {
                    Button {
                        model.cancelTraitConsolidation()
                    } label: {
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.mini)
                            Text("整理中 · 取消")
                        }
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                } else {
                    Menu {
                        Button("去重整理既有特征（推荐）") {
                            model.consolidateTraits(scope: .incremental)
                        }
                        Button("全量重提并去重…") {
                            model.isFullTraitConsolidationConfirmPresented = true
                        }
                    } label: {
                        Label("重新整理特征", systemImage: "wand.and.stars")
                    } primaryAction: {
                        model.consolidateTraits(scope: .incremental)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                    .disabled(model.isSynthesizing)
                }

                Button {
                    model.refreshNow()
                } label: {
                    HStack(spacing: 6) {
                        if model.isSynthesizing {
                            ProgressView()
                                .controlSize(.mini)
                        }
                        Text(model.isSynthesizing ? "刷新中…" : "立即刷新")
                    }
                }
                .buttonStyle(.glass)
                .controlSize(.small)
                .disabled(model.isSynthesizing || model.isConsolidatingTraits)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
        }
    }

    // MARK: - Cold Start Empty State

    private func coldStartEmptyCard(snapshot: VoiceProfileSnapshot?) -> some View {
        let newCount = snapshot?.newAdoptedSinceLastSynthesis ?? 0
        let target = model.triggerPolicy.requiredNewAdoptedRecords
        let totalAdopted = snapshot?.totalAdoptedCount ?? 0
        let manualMin = model.triggerPolicy.minManualSampleRecords

        return GlassCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles.rectangle.stack")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text("尚未沉淀个人表达特征")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Spacer()
                    GlassStatusBadge(
                        text: "自动进度 \(min(newCount, target)) / \(target) 条",
                        tone: .neutral,
                        monospaced: true
                    )
                }

                Text("Refine 仅从您点击「替换」或「复制」采纳后的成稿中学习正向表达习惯，并自动经过本地离线敏感信息脱敏与语法错因防火墙。当距离上次合成累计新增 \(target) 条采纳且满足 24 小时冷却期时，将在后台静默生成。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if totalAdopted >= manualMin {
                    Text("当前已有 \(totalAdopted) 条已采纳记录，您也可以随时点击上方「立即刷新」提前尝试提炼。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("再采纳 \(max(0, manualMin - totalAdopted)) 条润色结果后即可支持手动试生成。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - Grouped Traits

    private func groupedTraitsSection(traits: [UserVoiceTrait]) -> some View {
        VStack(alignment: .leading, spacing: GlassMetrics.sectionSpacing) {
            ForEach(VoiceTraitCategory.allCases, id: \.self) { category in
                let categoryTraits = model.snapshot?.traits(in: category) ?? traits.filter { $0.category == category }
                if !categoryTraits.isEmpty {
                    RefineSettingsGroup(icon: iconName(for: category), title: "\(category.displayName)（\(categoryTraits.count)）") {
                        ForEach(Array(categoryTraits.enumerated()), id: \.element.id) { index, trait in
                            if index > 0 {
                                RefineHairline()
                            }
                            traitRow(trait)
                        }
                    }
                }
            }
        }
    }

    private func traitRow(_ trait: UserVoiceTrait) -> some View {
        let isMuted = trait.state == .muted

        return HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(trait.title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(isMuted ? .secondary : .primary)

                    GlassStatusBadge(
                        text: "\(trait.evidenceCount) 次采纳",
                        tone: .neutral,
                        monospaced: true
                    )

                    if isMuted {
                        GlassStatusBadge(
                            text: "已暂停",
                            tone: .warning
                        )
                    }
                }

                Text(trait.guidance)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            HStack(spacing: GlassMetrics.controlSpacing) {
                if model.consolidatingTraitIDs.contains(trait.id) {
                    RefineIconButton(
                        systemImage: "xmark.circle",
                        tooltip: "取消整理此条特征"
                    ) {
                        model.cancelSingleTraitConsolidation(traitID: trait.id)
                    }
                } else {
                    RefineIconButton(
                        systemImage: "arrow.triangle.2.circlepath",
                        tooltip: "重新整理此条风格特征",
                        isDisabled: isMuted
                    ) {
                        model.consolidateSingleTrait(traitID: trait.id)
                    }
                }

                let mergeTargets = (model.snapshot?.traits ?? []).filter {
                    $0.id != trait.id && $0.deletedAt == nil && $0.state != .muted
                }
                if !isMuted && !mergeTargets.isEmpty {
                    Menu {
                        ForEach(mergeTargets) { target in
                            Button(target.title) {
                                model.mergeTrait(sourceTraitID: trait.id, into: target.id)
                            }
                        }
                    } label: {
                        Image(systemName: "arrow.triangle.merge")
                            .font(.system(size: 12, weight: .medium))
                            .frame(minWidth: 20, minHeight: 18)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                    .accessibilityLabel("将此特征合并到其他已有特征")
                    .help("将此特征合并到其他已有特征")
                    .hoverTip("将此特征合并到其他已有特征")
                }

                RefineIconButton(
                    systemImage: isMuted ? "play.circle" : "pause.circle",
                    tooltip: isMuted ? "恢复使用此特征" : "暂停使用此特征"
                ) {
                    model.setTraitMuted(traitID: trait.id, muted: !isMuted)
                }

                RefineIconButton(
                    systemImage: "trash",
                    tooltip: "移除此条特征，并在后续后台合成中拦截等价偏好再次回流",
                    role: .destructive
                ) {
                    model.removeTrait(traitID: trait.id)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .opacity(isMuted ? (reduceTransparency ? 0.85 : 0.72) : 1.0)
    }

    // MARK: - Transparent Summary Preview

    private func summaryPreviewCard(snapshot: VoiceProfileSnapshot?) -> some View {
        let effective = snapshot?.effectiveSummaryForFastLoop
        let rawSummary = snapshot?.profile.summaryText ?? ""
        let charCount = effective?.count ?? 0

        return GlassCard {
            VStack(alignment: .leading, spacing: 8) {
                Button {
                    model.isSummaryExpanded.toggle()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: model.isSummaryExpanded ? "chevron.down" : "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text("当前注入 Fast Loop 的精简摘要原文")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                        Spacer()
                        GlassStatusBadge(
                            text: "\(charCount) / 800 字符",
                            tone: charCount > 0 ? .positive : .neutral,
                            monospaced: true
                        )
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if model.isSummaryExpanded {
                    RefineHairline()
                    if let effective {
                        Text(effective)
                            .font(.caption.monospaced())
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 2)
                    } else if !(snapshot?.profile.isEnabled ?? true), !rawSummary.isEmpty {
                        Text("总开关当前已关闭，润色请求注入 0 字符（已暂停的特征摘要仍保留如下，开启开关后立即生效）：\n\(rawSummary)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 2)
                    } else {
                        Text("当前未向润色注入任何画像文本（0 字符）。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 2)
                    }
                }
            }
        }
    }

    // MARK: - Reset Section

    private func resetSectionCard(hasTraits: Bool) -> some View {
        RefineSettingsGroup(icon: "arrow.counterclockwise.circle", title: "重置与数据边界") {
            RefineSettingsRow(
                title: "清空画像并重新学习",
                description: "清除当前个人表达特征与摘要，并重置自动合成水线；不会影响历史润色记录与薄弱点档案。"
            ) {
                RefineIconButton(
                    systemImage: "trash",
                    tooltip: "清空个人表达画像并重新学习",
                    role: .destructive,
                    isDisabled: !hasTraits && (model.snapshot?.profile.lastSynthesizedAt == nil)
                ) {
                    model.isResetConfirmationPresented = true
                }
            }
        }
    }

    // MARK: - Helpers

    private func iconName(for tone: GlassStatusTone) -> String {
        switch tone {
        case .positive: return "checkmark.circle"
        case .negative: return "exclamationmark.triangle"
        case .warning: return "exclamationmark.circle"
        case .neutral: return "info.circle"
        }
    }

    private func iconName(for category: VoiceTraitCategory) -> String {
        switch category {
        case .registerStance: return "bubble.left.and.text.bubble.right"
        case .structureRhythm: return "list.bullet.indent"
        case .domainGlossary: return "textformat.abc"
        case .stylisticPreference: return "wand.and.stars"
        }
    }

    private func formattedTimestamp(_ iso: String?) -> String {
        guard let iso, let date = Timestamp.date(from: iso) else {
            return "尚未合成"
        }
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
}
