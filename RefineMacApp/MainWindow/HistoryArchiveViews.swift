import SwiftUI
import RefineCore
import RefineMacSystem

// MARK: - Shared Error Card

struct ArchiveLoadErrorCard: View {
    var message: String
    var onRetry: () -> Void

    var body: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: GlassMetrics.controlSpacing) {
                GlassNoticeBanner(
                    "没能读出本地档案",
                    tone: .negative,
                    icon: "exclamationmark.triangle"
                )
                if !message.isEmpty {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Button("重试") {
                    onRetry()
                }
                .buttonStyle(.glass)
                .controlSize(.small)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Archive Sidebar

struct ArchiveSidebarView: View {
    @Bindable var model: HistoryModel
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        VStack(alignment: .leading, spacing: GlassMetrics.itemSpacing) {
            GlassSectionHeader(
                "英语提升档案",
                subtitle: sidebarSubtitle
            ) {
                HStack(spacing: 6) {
                    if model.isConsolidatingArchive {
                        if let progress = model.archiveConsolidationProgress {
                            GlassStatusBadge(
                                text: "整理中 \(progress.completedBatches)/\(progress.totalBatches) 批",
                                tone: .neutral,
                                isBusy: true
                            )
                        } else {
                            GlassStatusBadge(text: "整理中", tone: .neutral, isBusy: true)
                        }
                        Button("取消") {
                            model.cancelArchiveConsolidation()
                        }
                        .buttonStyle(.glass)
                        .controlSize(.mini)
                    } else if case .loading = model.archivePhase {
                        GlassStatusBadge(text: "加载中", tone: .neutral, isBusy: true)
                    } else {
                        GlassStatusBadge(text: "\(model.filteredClusters.count) 簇", tone: .neutral, monospaced: true)
                        Menu {
                            Button("增量整理（推荐）") {
                                model.consolidateArchive(scope: .incremental)
                            }
                            Button("全量重整既有记录…") {
                                model.isFullArchiveConsolidationConfirmPresented = true
                            }
                        } label: {
                            Label("重新整理", systemImage: "wand.and.stars")
                                .font(.caption)
                        } primaryAction: {
                            model.consolidateArchive(scope: .incremental)
                        }
                        .buttonStyle(.glass)
                        .controlSize(.mini)
                        .disabled(model.archive.clusters.isEmpty)
                    }
                }
            }

            if let notice = model.archiveConsolidationNotice {
                GlassNoticeBanner(notice, tone: .neutral, icon: "sparkles") {
                    Button("关闭") {
                        model.dismissArchiveConsolidationNotice()
                    }
                    .buttonStyle(.glass)
                    .controlSize(.mini)
                }
            }

            if case .failed(let message) = model.archivePhase {
                Spacer(minLength: 16)
                ArchiveLoadErrorCard(message: message) {
                    model.reloadArchive()
                }
                Spacer()
            } else {
                categorySummaryGrid

                if model.categoryFilter != nil {
                    HStack {
                        Text("仅看：\(HistoryPresentation.knowledgeKindTitle(model.categoryFilter ?? ""))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("清除筛选") {
                            model.categoryFilter = nil
                        }
                        .buttonStyle(.glass)
                        .controlSize(.mini)
                    }
                }

                Divider()

                if model.archive.clusters.isEmpty {
                    Spacer(minLength: 16)
                    GlassCard {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("还没有知识点汇总")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                            Text("采纳润色并完成后台提炼后，反复出现的表达和词汇偏好会自动按类别汇总到这里。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Button("前往时间轴") {
                                model.section = .timeline
                            }
                            .buttonStyle(.glass)
                            .controlSize(.small)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Spacer()
                } else if model.filteredClusters.isEmpty {
                    Spacer(minLength: 16)
                    GlassCard {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("这一类还没有")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                            Text("当前筛选类别下还没有可汇总的知识点。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Button("清除筛选") {
                                model.categoryFilter = nil
                            }
                            .buttonStyle(.glass)
                            .controlSize(.small)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Spacer()
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: GlassMetrics.controlSpacing) {
                            ForEach(model.filteredClusters) { cluster in
                                ArchiveClusterRowTile(
                                    cluster: cluster,
                                    isSelected: model.selectedClusterID == cluster.id,
                                    onSelect: { model.selectCluster(cluster.id) }
                                )
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .scrollContentBackground(.hidden)
                }
            }
        }
        .confirmationDialog(
            "全量重整全部既有知识点？",
            isPresented: $model.isFullArchiveConsolidationConfirmPresented,
            titleVisibility: .visible
        ) {
            Button("全量重整") {
                model.consolidateArchive(scope: .full)
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将对全部未删除的历史知识点重新执行归纳对齐；您此前手动合并、移出或重命名的分组会被完整跳过并保护。")
        }
    }

    private var sidebarSubtitle: String {
        "按类别汇总高频写法偏好"
    }

    private var categorySummaryGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
            ForEach(model.archive.summaries) { summary in
                let isActive = model.categoryFilter == summary.kind
                Button {
                    model.categoryFilter = isActive ? nil : summary.kind
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(HistoryPresentation.knowledgeKindTitle(summary.kind))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                            Spacer(minLength: 4)
                            Text("\(summary.clusterCount) 簇")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Text("\(summary.pointCount) 条 · \(summary.recordCount) 记录")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background {
                        RoundedRectangle(cornerRadius: GlassMetrics.controlRadius, style: .continuous)
                            .fill(summaryFill)
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: GlassMetrics.controlRadius, style: .continuous)
                            .strokeBorder(
                                isActive
                                    ? GlassMetrics.selectedStrokeColor(reduceTransparency: reduceTransparency)
                                    : GlassMetrics.strokeColor(reduceTransparency: reduceTransparency),
                                lineWidth: isActive ? GlassMetrics.selectedStrokeWidth : GlassMetrics.strokeWidth
                            )
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .confirmationDialog(
            "全量重整全部既有知识点？",
            isPresented: $model.isFullArchiveConsolidationConfirmPresented,
            titleVisibility: .visible
        ) {
            Button("全量重整") {
                model.consolidateArchive(scope: .full)
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将对全部未删除的历史知识点重新执行归纳对齐；您此前手动合并、移出或重命名的分组会被完整跳过并保护。")
        }
    }

    private var summaryFill: AnyShapeStyle {
        if reduceTransparency {
            AnyShapeStyle(Color(nsColor: .windowBackgroundColor))
        } else {
            AnyShapeStyle(Material.ultraThinMaterial)
        }
    }
}

private struct ArchiveClusterRowTile: View {
    var cluster: KnowledgeCluster
    var isSelected: Bool
    var onSelect: () -> Void
    @Environment(\.historyTextLens) private var historyText

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    GlassStatusBadge(text: HistoryPresentation.knowledgeKindBilingualTitle(cluster.kind), tone: .neutral)
                    if cluster.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.caption2)
                            .foregroundStyle(RefineTheme.accent)
                    }
                    Spacer(minLength: 4)
                    GlassStatusBadge(text: "频次 \(cluster.frequency)", tone: cluster.frequency >= 2 ? .positive : .neutral, monospaced: true)
                }

                Text(historyText.show(cluster.displayPreferred))
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if let preferredZh = cluster.displayPreferredZh, !preferredZh.isEmpty {
                    Text(historyText.show(preferredZh))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: GlassMetrics.controlRadius, style: .continuous)
                    .fill(tileFill)
            }
            .overlay {
                RoundedRectangle(cornerRadius: GlassMetrics.controlRadius, style: .continuous)
                    .strokeBorder(
                        isSelected
                            ? GlassMetrics.selectedStrokeColor(reduceTransparency: reduceTransparency)
                            : GlassMetrics.strokeColor(reduceTransparency: reduceTransparency),
                        lineWidth: isSelected ? GlassMetrics.selectedStrokeWidth : GlassMetrics.strokeWidth
                    )
            }
        }
        .buttonStyle(.plain)
    }

    private var tileFill: AnyShapeStyle {
        if reduceTransparency {
            AnyShapeStyle(Color(nsColor: .windowBackgroundColor))
        } else {
            AnyShapeStyle(Material.ultraThinMaterial)
        }
    }
}

// MARK: - Archive Detail

struct ArchiveDetailView: View {
    @Bindable var model: HistoryModel
    @Environment(\.historyTextLens) private var historyText

    var body: some View {
        if case .failed(let message) = model.archivePhase {
            VStack {
                ArchiveLoadErrorCard(message: message) {
                    model.reloadArchive()
                }
                .frame(maxWidth: 420)
            }
            .padding(GlassMetrics.pagePadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let missing = model.archiveMissingNotice {
            VStack {
                GlassCard {
                    VStack(spacing: GlassMetrics.controlSpacing) {
                        Image(systemName: "magnifyingglass")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                        Text(missing)
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text("该知识点可能已被隐藏、替换，或所属记录尚未完成提炼。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: 360)
                    .padding(.vertical, 8)
                }
            }
            .padding(GlassMetrics.pagePadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let cluster = model.selectedCluster {
            clusterDetail(cluster)
        } else {
            VStack {
                GlassCard {
                    VStack(spacing: GlassMetrics.controlSpacing) {
                        Image(systemName: "books.vertical")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                        Text(model.archive.clusters.isEmpty ? "还没有可复盘的表达簇" : "选择一簇查看详情")
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(model.archive.clusters.isEmpty
                             ? "完成润色采纳并等待后台提炼结束后，这里会按类别聚合你反复出现的表达偏好。"
                             : "在左侧点选任意一簇，查看原句对照、可复用规则和全部来源记录。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: 380)
                    .padding(.vertical, 8)
                }
            }
            .padding(GlassMetrics.pagePadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func clusterDetail(_ cluster: KnowledgeCluster) -> some View {
        let comparison = cluster.examples(highlighting: model.highlightedPointID)

        return ScrollView {
            VStack(alignment: .leading, spacing: GlassMetrics.sectionSpacing) {
                // 1. Header: Kind, frequency, full preferred expression, copy
                GlassCard {
                    VStack(alignment: .leading, spacing: GlassMetrics.controlSpacing) {
                        HStack(spacing: 8) {
                            GlassStatusBadge(text: HistoryPresentation.knowledgeKindBilingualTitle(cluster.kind), tone: .neutral)
                            GlassStatusBadge(text: "频次 \(cluster.frequency) 条记录", tone: .positive, monospaced: true)
                            GlassStatusBadge(text: "共 \(cluster.pointCount) 条知识点", tone: .neutral, monospaced: true)
                            Spacer(minLength: 4)
                            if let conceptID = cluster.conceptID {
                                Button(cluster.isPinned ? "取消置顶" : "置顶") {
                                    model.togglePinConcept(cluster: cluster)
                                }
                                .buttonStyle(.glass)
                                .controlSize(.small)

                                let mergeTargets = model.archive.clusters.filter {
                                    $0.conceptID != nil && $0.conceptID != conceptID
                                }
                                if !mergeTargets.isEmpty {
                                    Menu("合并到…") {
                                        ForEach(mergeTargets.prefix(15)) { target in
                                            if let targetID = target.conceptID {
                                                Button(historyText.show(target.displayTitleZh ?? target.displayPreferred)) {
                                                    model.mergeCluster(sourceConceptID: conceptID, into: targetID)
                                                }
                                            }
                                        }
                                    }
                                    .buttonStyle(.glass)
                                    .controlSize(.small)
                                }
                            }
                            Button(model.copiedTag == "cluster-preferred" ? "已复制" : "复制优选表达") {
                                PasteboardClipboard().copy(historyText.show(cluster.displayPreferred))
                                model.markCopied("cluster-preferred")
                            }
                            .buttonStyle(.glass)
                            .controlSize(.small)
                        }
                        Divider()
                        if let title = cluster.displayTitle, !title.isEmpty {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(RefineTheme.accent)
                                if let titleZh = cluster.displayTitleZh, !titleZh.isEmpty {
                                    Text(titleZh)
                                        .font(.callout.weight(.medium))
                                        .foregroundStyle(.primary)
                                }
                            }
                        }
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("Prefer")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(RefineTheme.accent)
                            Text(historyText.show(cluster.displayPreferred))
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(.primary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if let preferredZh = cluster.displayPreferredZh, !preferredZh.isEmpty {
                            Text("中文释义：\(historyText.show(preferredZh))")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }

                // 2. Bilingual Prefer Rationale (only when non-empty)
                if (cluster.rationale?.isEmpty == false) || (cluster.rationaleZh?.isEmpty == false) {
                    GlassCard {
                        VStack(alignment: .leading, spacing: 8) {
                            GlassSectionHeader("Prefer 解释 · 可复用规则提示")
                            Divider()
                            if let rationale = cluster.rationale, !rationale.isEmpty {
                                Text("EN：\(historyText.show(rationale))")
                                    .font(.body)
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            if let rationaleZh = cluster.rationaleZh, !rationaleZh.isEmpty {
                                Text("中文：\(historyText.show(rationaleZh))")
                                    .font(.body)
                                    .foregroundStyle(.primary)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                }

                // 3. Up to 3 comparison groups
                GlassCard {
                    VStack(alignment: .leading, spacing: GlassMetrics.controlSpacing) {
                        GlassSectionHeader("原句与优选表达对照") {
                            if comparison.remainingCount > 0 {
                                GlassStatusBadge(text: "还有 \(comparison.remainingCount) 组", tone: .neutral, monospaced: true)
                            }
                        }
                        Divider()
                        VStack(alignment: .leading, spacing: GlassMetrics.itemSpacing) {
                            ForEach(Array(comparison.shown.enumerated()), id: \.element.id) { index, point in
                                if index > 0 {
                                    Divider()
                                }
                                comparisonRow(point: point, isHighlighted: point.id == model.highlightedPointID)
                            }
                        }
                    }
                }

                // 4. All sources (expandable)
                GlassCard {
                    VStack(alignment: .leading, spacing: GlassMetrics.controlSpacing) {
                        GlassSectionHeader(
                            "全部来源记录",
                            subtitle: "共 \(cluster.members.count) 条未隐藏知识点"
                        ) {
                            Button(model.showAllArchiveSources ? "收起" : "展开全部 (\(cluster.members.count))") {
                                model.showAllArchiveSources.toggle()
                            }
                            .buttonStyle(.glass)
                            .controlSize(.small)
                        }

                        if model.showAllArchiveSources {
                            Divider()
                            VStack(alignment: .leading, spacing: GlassMetrics.itemSpacing) {
                                ForEach(Array(cluster.members.enumerated()), id: \.element.id) { index, point in
                                    if index > 0 {
                                        Divider()
                                    }
                                    sourceMemberRow(point: point)
                                }
                            }
                        }
                    }
                }
            }
            .padding(GlassMetrics.pagePadding)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollContentBackground(.hidden)
    }

    private func comparisonRow(point: KnowledgePoint, isHighlighted: Bool) -> some View {
        let span = point.sourceSpan?.trimmingCharacters(in: .whitespacesAndNewlines)
        let shownSpan = span.map { historyText.show($0) } ?? ""
        let shownPreferred = historyText.show(point.preferredText)
        let copyText: String = if let span, !span.isEmpty {
            "原句片段：\(shownSpan)\n优选表达：\(shownPreferred)"
        } else {
            shownPreferred
        }
        let copyTag = "example-\(point.id)"

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if isHighlighted {
                    GlassStatusBadge(text: "当前定位", tone: .warning)
                }
                Text(HistoryPresentation.shortTimestamp(point.createdAt))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                if let recordID = point.polishRecordID, !recordID.isEmpty {
                    Button("打开来源") {
                        model.openSourceRecord(id: recordID)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.mini)
                }
                Button(model.copiedTag == copyTag ? "已复制" : "复制对照") {
                    PasteboardClipboard().copy(copyText)
                    model.markCopied(copyTag)
                }
                .buttonStyle(.glass)
                .controlSize(.mini)
            }

            if let span, !span.isEmpty {
                Text("原句：\(shownSpan)")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text("原句片段未留下")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Text("优选：\(shownPreferred)")
                .font(.body)
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 8) {
                Button("隐藏这条知识点") {
                    model.requestHidePoint(id: point.id)
                }
                .buttonStyle(.glass)
                .controlSize(.mini)

                if let recordID = point.polishRecordID, !recordID.isEmpty {
                    Button("隐藏整条记录") {
                        model.requestHideRecord(id: recordID)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.mini)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func sourceMemberRow(point: KnowledgePoint) -> some View {
        let span = point.sourceSpan?.trimmingCharacters(in: .whitespacesAndNewlines)
        return HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(span?.isEmpty == false ? historyText.show(span!) : "原句片段未留下")
                    .font(.callout)
                    .foregroundStyle(span?.isEmpty == false ? .primary : .secondary)
                    .lineLimit(2)
                Text("优选：\(historyText.show(point.preferredText)) · \(HistoryPresentation.shortTimestamp(point.createdAt))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 6) {
                if let recordID = point.polishRecordID, !recordID.isEmpty {
                    if model.consolidatingRecordIDs.contains(recordID) {
                        Button("取消整理") {
                            model.cancelSingleRecordConsolidation(recordID: recordID)
                        }
                        .buttonStyle(.glass)
                        .controlSize(.mini)
                    } else {
                        Button("重新整理") {
                            model.consolidateSingleRecord(recordID: recordID)
                        }
                        .buttonStyle(.glass)
                        .controlSize(.mini)
                    }
                    Button("打开记录") {
                        model.openSourceRecord(id: recordID)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.mini)
                }
                if (model.selectedCluster?.members.count ?? 0) > 1 {
                    Button("移出此簇") {
                        model.detachPoint(point)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.mini)
                }
                Button("隐藏知识点") {
                    model.requestHidePoint(id: point.id)
                }
                .buttonStyle(.glass)
                .controlSize(.mini)
                if let recordID = point.polishRecordID, !recordID.isEmpty {
                    Button("隐藏记录") {
                        model.requestHideRecord(id: recordID)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.mini)
                }
            }
        }
        .confirmationDialog(
            "全量重整全部既有知识点？",
            isPresented: $model.isFullArchiveConsolidationConfirmPresented,
            titleVisibility: .visible
        ) {
            Button("全量重整") {
                model.consolidateArchive(scope: .full)
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将对全部未删除的历史知识点重新执行归纳对齐；您此前手动合并、移出或重命名的分组会被完整跳过并保护。")
        }
    }
}

// MARK: - Hidden Sidebar

struct HiddenSidebarView: View {
    @Bindable var model: HistoryModel
    @Environment(\.historyTextLens) private var historyText
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        VStack(alignment: .leading, spacing: GlassMetrics.itemSpacing) {
            GlassSectionHeader(
                "已隐藏",
                subtitle: "隐藏项可随时恢复"
            ) {
                if case .loading = model.hiddenPhase {
                    GlassStatusBadge(text: "加载中", tone: .neutral, isBusy: true)
                } else {
                    GlassStatusBadge(
                        text: "\(model.hiddenRecords.count + model.hiddenPoints.count + model.hiddenTranslationRecords.count + model.hiddenSavedExpressions.count) 项",
                        tone: .neutral,
                        monospaced: true
                    )
                }
            }

            Divider()

            if case .failed(let message) = model.hiddenPhase {
                Spacer(minLength: 16)
                ArchiveLoadErrorCard(message: message) {
                    model.reloadHidden()
                }
                Spacer()
            } else if model.hiddenRecords.isEmpty
                        && model.hiddenPoints.isEmpty
                        && model.hiddenTranslationRecords.isEmpty
                        && model.hiddenSavedExpressions.isEmpty {
                Spacer(minLength: 16)
                GlassCard {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("没有已隐藏项")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text("隐藏后的记录和知识点会出现在这里，你可以随时把它们恢复回时间轴和档案。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: GlassMetrics.itemSpacing) {
                        if !model.hiddenRecords.isEmpty {
                            Text("记录")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            ForEach(model.hiddenRecords) { record in
                                hiddenRecordTile(record)
                            }
                        }

                        if !model.hiddenPoints.isEmpty {
                            Text("知识点")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.top, model.hiddenRecords.isEmpty ? 0 : 6)
                            ForEach(model.hiddenPoints) { point in
                                hiddenPointTile(point)
                            }
                        }

                        if !model.hiddenTranslationRecords.isEmpty {
                            Text("翻译历史")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.top, 6)
                            ForEach(model.hiddenTranslationRecords) { record in
                                Button {
                                    model.selectedHidden = .translationRecord(record.id)
                                } label: {
                                    let isSelected = model.selectedHidden == .translationRecord(record.id)
                                    GlassCard {
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(record.queryText)
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                            Text(record.translatedText)
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                    .overlay(
                                        RoundedRectangle(cornerRadius: RefineTheme.Radius.card, style: .continuous)
                                            .strokeBorder(isSelected ? RefineTheme.accent : .clear, lineWidth: 1.5)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        if !model.hiddenSavedExpressions.isEmpty {
                            Text("语料素材")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.top, 6)
                            ForEach(model.hiddenSavedExpressions) { expr in
                                Button {
                                    model.selectedHidden = .savedExpression(expr.id)
                                } label: {
                                    let isSelected = model.selectedHidden == .savedExpression(expr.id)
                                    GlassCard {
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(expr.expressionText)
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                            Text(expr.meaningOrTranslation)
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                    .overlay(
                                        RoundedRectangle(cornerRadius: RefineTheme.Radius.card, style: .continuous)
                                            .strokeBorder(isSelected ? RefineTheme.accent : .clear, lineWidth: 1.5)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
                .scrollContentBackground(.hidden)
            }
        }
        .confirmationDialog(
            "全量重整全部既有知识点？",
            isPresented: $model.isFullArchiveConsolidationConfirmPresented,
            titleVisibility: .visible
        ) {
            Button("全量重整") {
                model.consolidateArchive(scope: .full)
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将对全部未删除的历史知识点重新执行归纳对齐；您此前手动合并、移出或重命名的分组会被完整跳过并保护。")
        }
    }

    private func hiddenRecordTile(_ record: PolishRecord) -> some View {
        let isSelected = model.selectedHidden == .record(record.id)
        return Button {
            model.selectedHidden = .record(record.id)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(historyText.show(record.sourceText))
                    .font(.callout)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 6) {
                    GlassStatusBadge(text: "记录", tone: .neutral)
                    Spacer(minLength: 4)
                    if let deletedAt = record.deletedAt {
                        Text(HistoryPresentation.shortTimestamp(deletedAt))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: GlassMetrics.controlRadius, style: .continuous)
                    .fill(tileFill)
            }
            .overlay {
                RoundedRectangle(cornerRadius: GlassMetrics.controlRadius, style: .continuous)
                    .strokeBorder(
                        isSelected
                            ? GlassMetrics.selectedStrokeColor(reduceTransparency: reduceTransparency)
                            : GlassMetrics.strokeColor(reduceTransparency: reduceTransparency),
                        lineWidth: isSelected ? GlassMetrics.selectedStrokeWidth : GlassMetrics.strokeWidth
                    )
            }
        }
        .buttonStyle(.plain)
    }

    private func hiddenPointTile(_ point: KnowledgePoint) -> some View {
        let isSelected = model.selectedHidden == .point(point.id)
        let parent = model.parentRecordPreview(for: point)
        return Button {
            model.selectedHidden = .point(point.id)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    GlassStatusBadge(text: HistoryPresentation.knowledgeKindTitle(point.kind), tone: .neutral)
                    Spacer(minLength: 4)
                    if let deletedAt = point.deletedAt {
                        Text(HistoryPresentation.shortTimestamp(deletedAt))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                Text(historyText.show(point.preferredText))
                    .font(.callout)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let parent {
                    Text("所属记录：\(historyText.show(parent.sourceText))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: GlassMetrics.controlRadius, style: .continuous)
                    .fill(tileFill)
            }
            .overlay {
                RoundedRectangle(cornerRadius: GlassMetrics.controlRadius, style: .continuous)
                    .strokeBorder(
                        isSelected
                            ? GlassMetrics.selectedStrokeColor(reduceTransparency: reduceTransparency)
                            : GlassMetrics.strokeColor(reduceTransparency: reduceTransparency),
                        lineWidth: isSelected ? GlassMetrics.selectedStrokeWidth : GlassMetrics.strokeWidth
                    )
            }
        }
        .buttonStyle(.plain)
    }

    private var tileFill: AnyShapeStyle {
        if reduceTransparency {
            AnyShapeStyle(Color(nsColor: .windowBackgroundColor))
        } else {
            AnyShapeStyle(Material.ultraThinMaterial)
        }
    }
}

// MARK: - Hidden Detail

struct HiddenDetailView: View {
    @Bindable var model: HistoryModel
    @Environment(\.historyTextLens) private var historyText

    var body: some View {
        if case .failed(let message) = model.hiddenPhase {
            VStack {
                ArchiveLoadErrorCard(message: message) {
                    model.reloadHidden()
                }
                .frame(maxWidth: 420)
            }
            .padding(GlassMetrics.pagePadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            switch model.selectedHidden {
            case .record(let id):
                if let record = model.hiddenRecords.first(where: { $0.id == id }) {
                    hiddenRecordDetail(record)
                } else {
                    emptyHiddenDetail
                }
            case .point(let id):
                if let point = model.hiddenPoints.first(where: { $0.id == id }) {
                    hiddenPointDetail(point)
                } else {
                    emptyHiddenDetail
                }
            case .translationRecord(let id):
                if let record = model.hiddenTranslationRecords.first(where: { $0.id == id }) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: GlassMetrics.sectionSpacing) {
                            GlassSectionHeader(
                                "已隐藏的翻译记录",
                                subtitle: record.deletedAt.map { "隐藏于 \(HistoryPresentation.shortTimestamp($0))" },
                                prominent: true
                            ) {
                                Button("恢复") {
                                    model.restoreTranslationRecord(id: record.id)
                                }
                                .buttonStyle(.glass)
                                .controlSize(.small)
                            }
                            GlassCard {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(record.queryText)
                                        .font(.callout.weight(.semibold))
                                    Text(record.translatedText)
                                        .font(.callout)
                                        .foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .padding(GlassMetrics.pagePadding)
                    }
                    .scrollContentBackground(.hidden)
                } else {
                    emptyHiddenDetail
                }
            case .savedExpression(let id):
                if let expr = model.hiddenSavedExpressions.first(where: { $0.id == id }) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: GlassMetrics.sectionSpacing) {
                            GlassSectionHeader(
                                "已隐藏的语料素材",
                                subtitle: expr.deletedAt.map { "隐藏于 \(HistoryPresentation.shortTimestamp($0))" },
                                prominent: true
                            ) {
                                Button("恢复") {
                                    model.restoreSavedExpression(id: expr.id)
                                }
                                .buttonStyle(.glass)
                                .controlSize(.small)
                            }
                            GlassCard {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(expr.expressionText)
                                        .font(.callout.weight(.semibold))
                                    Text(expr.meaningOrTranslation)
                                        .font(.callout)
                                        .foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .padding(GlassMetrics.pagePadding)
                    }
                    .scrollContentBackground(.hidden)
                } else {
                    emptyHiddenDetail
                }
            case nil:
                emptyHiddenDetail
            }
        }
    }

    private func hiddenRecordDetail(_ record: PolishRecord) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: GlassMetrics.sectionSpacing) {
                GlassSectionHeader(
                    "已隐藏的记录",
                    subtitle: record.deletedAt.map { "隐藏于 \(HistoryPresentation.shortTimestamp($0))" },
                    prominent: true
                ) {
                    Button("恢复") {
                        model.restoreRecord(id: record.id)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                }

                GlassCard {
                    VStack(alignment: .leading, spacing: 6) {
                        GlassSectionHeader("原文")
                        Divider()
                        Text(historyText.show(record.sourceText))
                            .font(.body)
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }

                if let polished = record.polishedText, !polished.isEmpty {
                    GlassCard {
                        VStack(alignment: .leading, spacing: 6) {
                            GlassSectionHeader("采纳稿")
                            Divider()
                            Text(historyText.show(polished))
                                .font(.body)
                                .foregroundStyle(.primary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }

                if !model.hiddenRecordPoints.isEmpty {
                    GlassCard {
                        VStack(alignment: .leading, spacing: GlassMetrics.controlSpacing) {
                            GlassSectionHeader(
                                "名下未单独隐藏的知识点",
                                subtitle: "恢复这条记录后，它们会重新进入档案"
                            )
                            Divider()
                            VStack(alignment: .leading, spacing: GlassMetrics.itemSpacing) {
                                ForEach(Array(model.hiddenRecordPoints.enumerated()), id: \.element.id) { index, point in
                                    if index > 0 {
                                        Divider()
                                    }
                                    HStack(alignment: .top, spacing: 8) {
                                        VStack(alignment: .leading, spacing: 4) {
                                            HStack(spacing: 6) {
                                                GlassStatusBadge(text: HistoryPresentation.knowledgeKindTitle(point.kind), tone: .neutral)
                                                Text(historyText.show(point.preferredText))
                                                    .font(.callout)
                                                    .foregroundStyle(.primary)
                                            }
                                            if let span = point.sourceSpan, !span.isEmpty {
                                                Text("原句片段：\(historyText.show(span))")
                                                    .font(.caption)
                                                    .foregroundStyle(.secondary)
                                            }
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)

                                        Button("隐藏这条知识点") {
                                            model.requestHidePoint(id: point.id)
                                        }
                                        .buttonStyle(.glass)
                                        .controlSize(.mini)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .padding(GlassMetrics.pagePadding)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollContentBackground(.hidden)
    }

    private func hiddenPointDetail(_ point: KnowledgePoint) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: GlassMetrics.sectionSpacing) {
                GlassSectionHeader(
                    "已隐藏的知识点",
                    subtitle: point.deletedAt.map { "隐藏于 \(HistoryPresentation.shortTimestamp($0))" },
                    prominent: true
                ) {
                    Button("恢复") {
                        model.restorePoint(id: point.id)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                }

                if model.isParentRecordHidden(for: point) {
                    GlassNoticeBanner(
                        "这条知识点已经可以恢复，但所属记录目前仍处于隐藏状态，要等记录也恢复后才会回到档案。",
                        tone: .warning,
                        icon: "info.circle"
                    )
                }

                GlassCard {
                    VStack(alignment: .leading, spacing: GlassMetrics.controlSpacing) {
                        HStack(alignment: .top, spacing: 8) {
                            GlassStatusBadge(text: HistoryPresentation.knowledgeKindBilingualTitle(point.kind), tone: .neutral)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(point.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(RefineTheme.accent)
                                if let titleZh = point.titleZh?.trimmingCharacters(in: .whitespacesAndNewlines), !titleZh.isEmpty {
                                    Text(titleZh)
                                        .font(.callout.weight(.medium))
                                        .foregroundStyle(.primary)
                                }
                            }
                        }
                        Divider()
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("Prefer")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(RefineTheme.accent)
                            Text(historyText.show(point.preferredText))
                                .font(.body)
                                .foregroundStyle(.primary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if let preferredZh = point.preferredZh?.trimmingCharacters(in: .whitespacesAndNewlines), !preferredZh.isEmpty {
                            Text("中文释义：\(historyText.show(preferredZh))")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        if let span = point.sourceSpan?.trimmingCharacters(in: .whitespacesAndNewlines), !span.isEmpty {
                            Text("原句片段：\(historyText.show(span))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if let rationale = point.rationale?.trimmingCharacters(in: .whitespacesAndNewlines), !rationale.isEmpty {
                            Text("Prefer 解释 (EN)：\(historyText.show(rationale))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if let rationaleZh = point.rationaleZh?.trimmingCharacters(in: .whitespacesAndNewlines), !rationaleZh.isEmpty {
                            Text("Prefer 解释 (中文)：\(historyText.show(rationaleZh))")
                                .font(.caption)
                                .foregroundStyle(.primary)
                        }
                    }
                }

                if let parent = model.parentRecordPreview(for: point) {
                    GlassCard {
                        VStack(alignment: .leading, spacing: 6) {
                            GlassSectionHeader("所属记录预览")
                            Divider()
                            Text(historyText.show(parent.sourceText))
                                .font(.callout)
                                .foregroundStyle(.primary)
                                .lineLimit(4)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
            .padding(GlassMetrics.pagePadding)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollContentBackground(.hidden)
    }

    private var emptyHiddenDetail: some View {
        VStack {
            GlassCard {
                VStack(spacing: GlassMetrics.controlSpacing) {
                    Image(systemName: "eye.slash")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                    Text("已隐藏项")
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text("隐藏后的记录和知识点会出现在这里，选择任意一项即可预览并恢复。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: 360)
                .padding(.vertical, 8)
            }
        }
        .padding(GlassMetrics.pagePadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
