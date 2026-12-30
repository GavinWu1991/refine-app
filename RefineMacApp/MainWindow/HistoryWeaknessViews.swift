import SwiftUI
import RefineCore

struct WeaknessSidebarView: View {
    @Bindable var model: HistoryModel
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        VStack(alignment: .leading, spacing: GlassMetrics.itemSpacing) {
            GlassSectionHeader(
                "薄弱点档案",
                subtitle: "按 7 类错因汇总反复出现的改写"
            ) {
                if case .loading = model.weaknessPhase {
                    GlassStatusBadge(text: "加载中", tone: .neutral, isBusy: true)
                } else {
                    GlassStatusBadge(
                        text: "\(classifiedHitCount) 次",
                        tone: .neutral,
                        monospaced: true
                    )
                }
            }

            if case .failed(let message) = model.weaknessPhase {
                ArchiveLoadErrorCard(message: message) {
                    model.reloadWeakness()
                }
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: GlassMetrics.controlSpacing) {
                        ForEach(model.weaknessArchive.overview) { item in
                            weaknessOverviewRow(item)
                        }

                        Button {
                            model.selectUnclassifiedWeakness()
                        } label: {
                            HStack {
                                Text("历史未分类")
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(.primary)
                                Spacer()
                                Text("\(model.weaknessArchive.unclassified.count)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background {
                                RoundedRectangle(cornerRadius: RefineTheme.Radius.row, style: .continuous)
                                    .fill(model.showUnclassifiedWeakness
                                          ? RefineTheme.controlHoverFill(reduceTransparency: reduceTransparency)
                                          : RefineTheme.controlFill(reduceTransparency: reduceTransparency))
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .scrollContentBackground(.hidden)
            }
        }
    }

    private var classifiedHitCount: Int {
        model.weaknessArchive.overview.reduce(0) { $0 + $1.hitCount }
    }

    private func weaknessOverviewRow(_ item: WeaknessOverviewItem) -> some View {
        let selected = model.selectedWeaknessCategory == item.category && !model.showUnclassifiedWeakness
        return Button {
            model.selectWeaknessCategory(item.category)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(item.category.titleZh)
                        .font(.system(size: 12.5, weight: item.isTopHighlight ? .semibold : .medium))
                        .foregroundStyle(.primary)
                    if item.isTopHighlight {
                        GlassStatusBadge(text: "Top \(item.rank)", tone: .warning)
                    }
                    Spacer(minLength: 4)
                    Text("\(item.hitCount)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 6) {
                    Text("\(item.recordCount) 条记录")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    if let trend = HistoryPresentation.weaknessTrendTitle(item.trend) {
                        GlassStatusBadge(
                            text: trend,
                            tone: item.trend == .recentHigh ? .warning : .positive
                        )
                    }
                }
                if !item.appShares.isEmpty {
                    Text(item.appShares.prefix(3).map { "\($0.appName) \($0.percent)%" }.joined(separator: " · "))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: RefineTheme.Radius.row, style: .continuous)
                    .fill(selected
                          ? RefineTheme.controlHoverFill(reduceTransparency: reduceTransparency)
                          : (item.isTopHighlight
                             ? RefineTheme.controlFill(reduceTransparency: reduceTransparency)
                             : Color.clear))
            }
        }
        .buttonStyle(.plain)
    }
}

struct WeaknessDetailView: View {
    @Bindable var model: HistoryModel
    @Environment(\.historyTextLens) private var historyText
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        if case .failed(let message) = model.weaknessPhase {
            VStack {
                ArchiveLoadErrorCard(message: message) {
                    model.reloadWeakness()
                }
                .frame(maxWidth: 420)
            }
            .padding(GlassMetrics.pagePadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.showUnclassifiedWeakness {
            unclassifiedDetail
        } else if let category = model.selectedWeaknessCategory {
            categoryDetail(category)
        } else {
            VStack {
                GlassCard {
                    VStack(spacing: GlassMetrics.controlSpacing) {
                        Text("选择一类错因查看模式簇")
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text("总览按命中次数排列。点进一类后可以看到同一根因下的真实工作原句。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: 360)
                }
            }
            .padding(GlassMetrics.pagePadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var unclassifiedDetail: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: GlassMetrics.sectionSpacing) {
                GlassSectionHeader("历史未分类", subtitle: "升级前保存、尚未标注错因的知识点")
                if model.weaknessArchive.unclassified.isEmpty {
                    GlassCard {
                        Text("没有未分类的历史知识点。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    ForEach(model.weaknessArchive.unclassified) { entry in
                        unclassifiedCard(entry)
                    }
                }
            }
            .padding(GlassMetrics.pagePadding)
        }
        .scrollContentBackground(.hidden)
    }

    private func categoryDetail(_ category: ErrorCategory) -> some View {
        let clusters = model.weaknessArchive.clusters(for: category)
        return ScrollView {
            VStack(alignment: .leading, spacing: GlassMetrics.sectionSpacing) {
                GlassSectionHeader(category.titleZh, subtitle: "同一根因会收成模式簇，并保留真实工作原句")
                if clusters.isEmpty {
                    GlassCard {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("这一类还没有可汇总的纠错记录。")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            Button("前往时间轴") {
                                model.section = .timeline
                            }
                            .buttonStyle(.glass)
                            .controlSize(.small)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    ForEach(clusters) { cluster in
                        clusterCard(cluster)
                    }
                }
            }
            .padding(GlassMetrics.pagePadding)
        }
        .scrollContentBackground(.hidden)
    }

    private func clusterCard(_ cluster: WeaknessPatternCluster) -> some View {
        let expanded = model.expandedWeaknessClusterKeys.contains(cluster.clusterKey)
        let visible = expanded ? cluster.examples : Array(cluster.examples.prefix(5))
        let selected = model.selectedWeaknessClusterKey == cluster.clusterKey
        return GlassCard {
            VStack(alignment: .leading, spacing: GlassMetrics.itemSpacing) {
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(cluster.title)
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(.primary)
                        if let rule = cluster.ruleSummary, !rule.isEmpty {
                            Text(rule)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    GlassStatusBadge(text: "\(cluster.hitCount) 次", tone: selected ? .warning : .neutral, monospaced: true)
                }
                ForEach(visible) { entry in
                    exampleRow(entry)
                }
                if cluster.examples.count > 5 {
                    Button(expanded ? "收起例句" : "展开全部 \(cluster.examples.count) 条原句") {
                        model.selectedWeaknessClusterKey = cluster.clusterKey
                        model.toggleWeaknessClusterExpansion(cluster.clusterKey)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                }
            }
        }
        .overlay {
            if selected {
                RoundedRectangle(cornerRadius: GlassMetrics.cardRadius, style: .continuous)
                    .strokeBorder(RefineTheme.accent.opacity(0.42), lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
    }

    private func exampleRow(_ entry: KnowledgeArchiveEntry) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(historyText.show(entry.sourceText))
                .font(RefineTheme.Font.expandedToneText)
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) {
                if let span = entry.point.sourceSpan, !span.isEmpty {
                    Text(historyText.show(span))
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .strikethrough()
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.red.opacity(GlassMetrics.washOpacity(reduceTransparency: reduceTransparency)))
                }
                Text(historyText.show(entry.point.preferredText))
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.green.opacity(GlassMetrics.washOpacity(reduceTransparency: reduceTransparency)))
                Spacer()
                Text("\(entry.displayAppName) · \(HistoryPresentation.shortTimestamp(entry.occurredAt))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                Button("查看完整对比") {
                    if let recordID = entry.point.polishRecordID {
                        model.openSourceRecord(id: recordID)
                    }
                }
                Button("现在练一道") {
                    model.startPracticeFromWeakness(entry)
                }
                Button("加入温习计划") {
                    model.enqueueWeakness(entry)
                }
            }
            .buttonStyle(.glass)
            .controlSize(.mini)
        }
        .padding(.vertical, 4)
    }

    private func unclassifiedCard(_ entry: KnowledgeArchiveEntry) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 6) {
                Text(entry.point.titleZh ?? entry.point.title)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text("Prefer：\(historyText.show(entry.point.preferredText))")
                    .font(.callout)
                    .foregroundStyle(.primary)
                if let rationale = entry.point.rationaleZh ?? entry.point.rationale, !rationale.isEmpty {
                    Text(rationale)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Button("查看完整对比") {
                    if let recordID = entry.point.polishRecordID {
                        model.openSourceRecord(id: recordID)
                    }
                }
                .buttonStyle(.glass)
                .controlSize(.mini)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
