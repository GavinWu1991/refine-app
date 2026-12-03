import SwiftUI
import RefineCore
import RefineMacSystem

@MainActor
@Observable
private final class HistoryViewState {
    var hoveredRecordID: String?
    var detailDiffMode: DiffDisplayMode = CandidatePreferences.default.diffMode
    var didInitializeDiffMode = false
}

struct HistoryView: View {
    let bootstrap: AppBootstrap
    private let viewState = HistoryViewState()

    var body: some View {
        if let model = bootstrap.history {
            HistoryContent(
                model: model,
                viewState: viewState,
                defaultDiffMode: bootstrap.candidatePreferences.preferences.diffMode,
                onOpenSettings: { bootstrap.openSettings() }
            )
        } else if let error = bootstrap.launchError {
            VStack {
                GlassCard {
                    GlassNoticeBanner(error, tone: .negative, icon: "exclamationmark.circle")
                }
            }
            .padding(GlassMetrics.pagePadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ProgressView("正在打开资料库…")
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct HistoryContent: View {
    @Bindable var model: HistoryModel
    @Bindable var viewState: HistoryViewState
    var defaultDiffMode: DiffDisplayMode
    var onOpenSettings: () -> Void
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                RefineSegmentedControl(
                    selection: model.section,
                    options: HistorySection.allCases.map { .init(value: $0, label: $0.title) },
                    onSelect: { next in model.section = next }
                )

                Spacer(minLength: 8)

                HStack(spacing: 6) {
                    Button {
                        model.reloadCurrentSection()
                    } label: {
                        Label("刷新", systemImage: "arrow.clockwise")
                            .labelStyle(.iconOnly)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                    .help("刷新当前查看")

                    Button {
                        onOpenSettings()
                    } label: {
                        Label("模型与设置", systemImage: "slider.horizontal.3")
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                    .help("打开大模型配置与设置")
                }
            }
            .padding(.horizontal, GlassMetrics.panelPadding)
            .padding(.top, 6)
            .padding(.bottom, 10)

            RefineHairline()

            if model.section == .usage {
                UsageDashboardView(model: model.usageDashboard)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 0) {
                    sidebar
                        .frame(width: 296)
                        .frame(maxHeight: .infinity)

                    Rectangle()
                        .fill(Color.primary.opacity(0.08))
                        .frame(width: 0.5)

                    detailPane
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { model.onAppear() }
        .overlay(alignment: .bottom) {
            if let errorMessage = model.actionError {
                GlassNoticeBanner(errorMessage, tone: .negative, icon: "exclamationmark.circle") {
                    Button("关闭") { model.dismissActionError() }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                }
                .padding(GlassMetrics.pagePadding)
            }
        }
        .confirmationDialog(
            model.pendingHide?.title ?? "",
            isPresented: Binding(
                get: { model.pendingHide != nil },
                set: { if !$0 { model.cancelPendingHide() } }
            ),
            titleVisibility: .visible
        ) {
            if let pending = model.pendingHide {
                Button(pending.confirmButtonTitle, role: .destructive) {
                    model.confirmPendingHide()
                }
                Button("取消", role: .cancel) {
                    model.cancelPendingHide()
                }
            }
        } message: {
            Text(model.pendingHide?.message ?? "")
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: GlassMetrics.itemSpacing) {
            switch model.section {
            case .timeline:
                timelineSidebar
            case .archive:
                ArchiveSidebarView(model: model)
            case .usage:
                EmptyView()
            case .hidden:
                HiddenSidebarView(model: model)
            }
        }
        .padding(GlassMetrics.panelPadding)
    }

    private var timelineSidebar: some View {
        VStack(alignment: .leading, spacing: GlassMetrics.itemSpacing) {
            GlassSectionHeader(
                "历史记录",
                subtitle: sidebarSubtitle
            ) {
                if case .loading = model.phase {
                    GlassStatusBadge(text: "加载中", tone: .neutral, isBusy: true)
                } else {
                    GlassStatusBadge(text: "\(model.records.count) 条", tone: .neutral, monospaced: true)
                }
            }

            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                TextField("搜索润色历史或知识点…", text: $model.query)
                    .font(.system(size: 12.5))
                    .textFieldStyle(.plain)
                if !model.query.isEmpty {
                    Button {
                        model.query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .help("清空搜索")
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: RefineTheme.Radius.control, style: .continuous)
                    .fill(RefineTheme.controlFill(reduceTransparency: reduceTransparency))
            )
            .overlay {
                RoundedRectangle(cornerRadius: RefineTheme.Radius.control, style: .continuous)
                    .strokeBorder(RefineTheme.stroke(reduceTransparency: reduceTransparency), lineWidth: 0.75)
            }

            RefineHairline()

            if case .failed(let message) = model.phase {
                Spacer(minLength: 16)
                ArchiveLoadErrorCard(message: message) {
                    model.reloadTimeline()
                }
                Spacer()
            } else if model.records.isEmpty {
                Spacer(minLength: 16)
                GlassCard {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(model.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "暂无历史记录" : "没有匹配的记录")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(model.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                             ? "在任意应用中按 \(GlobalShortcutStore.current.display) 润色并采纳后，记录会自动出现在这里。"
                             : "可以尝试更换关键词，或清空搜索条件查看全部记录。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(model.records) { record in
                            HistoryRowTile(
                                record: record,
                                isSelected: model.selectedID == record.id,
                                isHovered: viewState.hoveredRecordID == record.id,
                                onHoverChanged: { hovering in
                                    if hovering {
                                        viewState.hoveredRecordID = record.id
                                    } else if viewState.hoveredRecordID == record.id {
                                        viewState.hoveredRecordID = nil
                                    }
                                },
                                onSelect: { model.selectTimelineRecord(record.id) }
                            )
                        }
                    }
                    .padding(.vertical, 2)
                }
                .scrollContentBackground(.hidden)
            }
        }
    }

    @ViewBuilder
    private var detailPane: some View {
        switch model.section {
        case .timeline:
            timelineDetailPane
        case .archive:
            ArchiveDetailView(model: model)
        case .usage:
            EmptyView()
        case .hidden:
            HiddenDetailView(model: model)
        }
    }

    @ViewBuilder
    private var timelineDetailPane: some View {
        if case .failed(let message) = model.phase {
            VStack {
                ArchiveLoadErrorCard(message: message) {
                    model.reloadTimeline()
                }
                .frame(maxWidth: 420)
            }
            .padding(GlassMetrics.pagePadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let record = model.selected {
            HistoryDetail(
                record: record,
                points: model.points,
                usageEvents: model.selectedRecordUsageEvents,
                copiedTag: model.copiedTag,
                isRetrying: model.isRetrying(recordID: record.id),
                viewState: viewState,
                initialDiffMode: defaultDiffMode,
                onCopy: { text, tag in
                    guard !text.isEmpty else { return }
                    PasteboardClipboard().copy(text)
                    model.markCopied(tag)
                },
                onRetryExtraction: {
                    model.retryExtraction(for: record)
                },
                onHideRecord: {
                    model.requestHideRecord(id: record.id)
                },
                onViewPointInArchive: { point in
                    model.viewInArchive(point: point)
                },
                onHidePoint: { point in
                    model.requestHidePoint(id: point.id)
                }
            )
        } else {
            VStack {
                GlassCard {
                    VStack(spacing: GlassMetrics.controlSpacing) {
                        Image(systemName: "text.badge.checkmark")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                        Text(model.records.isEmpty ? "还没有采纳过的润色" : "选择一条记录查看详情")
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text("按 \(GlobalShortcutStore.current.display) 唤起悬浮窗完成润色并采纳，即可在此查看词级 Diff 与后台提炼状态。")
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

    private var sidebarSubtitle: String {
        let trimmed = model.query.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "按时间倒序展示已采纳润色" : "全文检索：\(trimmed)"
    }
}

private struct HistoryRowTile: View {
    var record: PolishRecord
    var isSelected: Bool
    var isHovered: Bool
    var onHoverChanged: (Bool) -> Void
    var onSelect: () -> Void

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 6) {
                Text(record.polishedText ?? record.sourceText)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineSpacing(2)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 6) {
                    RefinePillTag(
                        text: HistoryPresentation.styleTitle(record),
                        style: isSelected ? .accent : .neutral
                    )
                    Spacer(minLength: 4)
                    HStack(spacing: 4) {
                        if let app = record.sourceAppName, !app.isEmpty {
                            Text(app)
                                .lineLimit(1)
                            Text("·")
                        }
                        Text(HistoryPresentation.shortTimestamp(record.adoptedAt ?? record.createdAt))
                            .monospacedDigit()
                    }
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                }
            }
            .padding(.leading, 14)
            .padding(.trailing, 11)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: RefineTheme.Radius.row, style: .continuous)
                    .fill(rowBackground)
            }
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: RefineTheme.Radius.row, style: .continuous)
                        .strokeBorder(
                            RefineTheme.stroke(reduceTransparency: reduceTransparency),
                            lineWidth: 0.75
                        )
                }
            }
            .overlay(alignment: .leading) {
                if isSelected {
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(RefineTheme.accent)
                        .frame(width: 3)
                        .padding(.vertical, 10)
                        .padding(.leading, 4)
                }
            }
        }
        .buttonStyle(.plain)
        .onHover(perform: onHoverChanged)
    }

    private var rowBackground: Color {
        if isSelected {
            return RefineTheme.controlHoverFill(reduceTransparency: reduceTransparency)
        }
        if isHovered {
            return RefineTheme.controlFill(reduceTransparency: reduceTransparency)
        }
        return .clear
    }
}

private struct HistoryDetail: View {
    var record: PolishRecord
    var points: [KnowledgePoint]
    var usageEvents: [LLMUsageEvent] = []
    var copiedTag: String?
    var isRetrying: Bool
    @Bindable var viewState: HistoryViewState
    var initialDiffMode: DiffDisplayMode = CandidatePreferences.default.diffMode
    var onCopy: (String, String) -> Void
    var onRetryExtraction: () -> Void
    var onHideRecord: () -> Void
    var onViewPointInArchive: (KnowledgePoint) -> Void
    var onHidePoint: (KnowledgePoint) -> Void

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("润色详情与表达复盘")
                            .font(RefineTheme.Font.detailTitle)
                            .foregroundStyle(.primary)
                        Text(headerSubtitle)
                            .font(RefineTheme.Font.detailSubtitle)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    HStack(spacing: 8) {
                        let badge = HistoryPresentation.extractionBadge(record.extractionState)
                        if record.extractionState == ExtractionState.succeeded && !points.isEmpty {
                            RefinePillTag(text: "✓ 已提炼 \(points.count) 个知识点", style: .accent)
                        } else {
                            GlassStatusBadge(text: badge.label, tone: badge.tone, isBusy: badge.isBusy)
                        }
                        RefineIconChip(title: "隐藏", helpText: "隐藏这条记录", action: onHideRecord)
                    }
                }

                // 1. Adopted result first with full / insertsOnly / clean toggle
                polishedSection
                // 2. Source text and compact metadata below
                sourceAndMetadataSection
                // 3. Knowledge points as light chips
                extractionSection
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollContentBackground(.hidden)
        .onAppear {
            if !viewState.didInitializeDiffMode {
                viewState.detailDiffMode = initialDiffMode
                viewState.didInitializeDiffMode = true
            }
        }
    }

    @ViewBuilder
    private var extractionSection: some View {
        switch record.extractionState {
        case ExtractionState.succeeded:
            knowledgeSection
        case ExtractionState.failed:
            GlassNoticeBanner(
                HistoryPresentation.extractionFailureMessage(record.extractionError),
                tone: .negative,
                icon: "exclamationmark.circle"
            ) {
                Button("重试") {
                    onRetryExtraction()
                }
                .buttonStyle(.glass)
                .controlSize(.small)
                .disabled(isRetrying)
            }
        default:
            EmptyView()
        }
    }

    private var knowledgeSection: some View {
        VStack(alignment: .leading, spacing: GlassMetrics.controlSpacing) {
            HStack(spacing: 6) {
                Text("提炼的知识点")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                if !points.isEmpty {
                    Text("\(points.count) 条")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            if points.isEmpty {
                Text("这次没有需要保存的写法偏好")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(points) { point in
                        KnowledgePointRowView(
                            point: point,
                            onViewInArchive: { onViewPointInArchive(point) },
                            onHidePoint: { onHidePoint(point) }
                        )
                    }
                }
            }
        }
    }

    private var headerSubtitle: String {
        var parts: [String] = []
        if let app = record.sourceAppName, !app.isEmpty {
            parts.append("来源：\(app)")
        }
        parts.append(HistoryPresentation.shortTimestamp(record.adoptedAt ?? record.createdAt))
        return parts.joined(separator: " · ")
    }

    private var polishedSection: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("采纳结果 · 词级 Diff")
                        .font(RefineTheme.Font.sectionTitle)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    RefineSegmentedControl(
                        selection: viewState.detailDiffMode,
                        options: DiffDisplayMode.allCases.map { .init(value: $0, label: $0.title) },
                        onSelect: { viewState.detailDiffMode = $0 }
                    )
                    RefineIconChip(
                        title: copiedTag == "polished" ? "已复制" : "复制结果",
                        isActive: copiedTag == "polished",
                        helpText: "复制采纳后的纯文本"
                    ) {
                        onCopy(record.polishedText ?? "", "polished")
                    }
                    .disabled((record.polishedText ?? "").isEmpty)
                }
                RefineHairline()
                DiffReadout(
                    diff: WordDiffEngine.diff(
                        original: record.sourceText,
                        polished: record.polishedText ?? ""
                    ),
                    fallback: record.polishedText ?? "",
                    mode: viewState.detailDiffMode
                )
                .font(RefineTheme.Font.candidateBody)
                .lineSpacing(4)
            }
        }
    }

    private var sourceAndMetadataSection: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("原文草稿")
                        .font(RefineTheme.Font.sectionTitle)
                        .foregroundStyle(.secondary)
                    Spacer()
                    RefineIconChip(
                        title: copiedTag == "source" ? "已复制" : "复制原文",
                        isActive: copiedTag == "source",
                        helpText: "复制原文"
                    ) {
                        onCopy(record.sourceText, "source")
                    }
                }

                Text(record.sourceText)
                    .font(RefineTheme.Font.expandedToneText)
                    .foregroundStyle(.secondary)
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)

                RefineHairline()

                HStack(spacing: 18) {
                    MetadataItem(title: "风格", value: HistoryPresentation.styleTitle(record))
                    MetadataItem(title: "模型", value: HistoryPresentation.modelSummary(provider: record.provider, model: record.model))
                    MetadataItem(title: "来源应用", value: record.sourceAppName ?? "草稿输入")
                    Spacer(minLength: 0)
                }

                fastOrSlowTelemetryView
            }
        }
    }

    @ViewBuilder
    private var fastOrSlowTelemetryView: some View {
        let fastEvent = usageEvents.first { $0.loopType == .fast }
        let slowEvent = usageEvents.last { $0.loopType == .slow }
        if fastEvent != nil || slowEvent != nil || record.extractionState == ExtractionState.running {
            RefineHairline()
            VStack(alignment: .leading, spacing: 6) {
                if let fast = fastEvent {
                    MetadataItem(title: "快速润色消耗", value: formatUsageLine(fast))
                }
                if let slow = slowEvent {
                    MetadataItem(title: "后台提炼消耗", value: formatUsageLine(slow))
                } else if record.extractionState == ExtractionState.running {
                    MetadataItem(title: "后台提炼消耗", value: "提炼中…")
                }
            }
        }
    }

    private func formatUsageLine(_ event: LLMUsageEvent) -> String {
        let duration = event.durationMs < 1000
            ? "\(event.durationMs)ms"
            : String(format: "%.2fs", Double(event.durationMs) / 1000.0)
        var parts: [String] = ["耗时 \(duration)"]
        if let ttft = event.ttftMs {
            parts.append("首字 \(ttft)ms")
        }
        let prefix = event.usageSource == .estimated ? "~" : ""
        parts.append("\(prefix)\(event.promptTokens) 输入 / \(prefix)\(event.completionTokens) 输出 tok")
        if let cached = event.cachedTokens, cached > 0 {
            parts.append("缓存命中 \(cached) tok")
        }
        if event.outcome == .failed {
            parts.append("失败")
        }
        return parts.joined(separator: " · ")
    }
}

private struct KnowledgePointRowView: View {
    var point: KnowledgePoint
    var onViewInArchive: () -> Void
    var onHidePoint: () -> Void

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                RefinePillTag(text: HistoryPresentation.knowledgeKindTitle(point.kind), style: .neutral)
                Text(point.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(RefineTheme.accent)
                Spacer(minLength: 4)
                if let confidence = point.confidence {
                    Text(HistoryPresentation.confidenceText(confidence))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                RefineIconChip(title: "在档案中查看", helpText: "跳转到档案簇", action: onViewInArchive)
                RefineIconChip(title: "隐藏", helpText: "隐藏这条知识点", action: onHidePoint)
            }

            Text(point.preferredText)
                .font(RefineTheme.Font.expandedToneText)
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)

            if let span = point.sourceSpan?.trimmingCharacters(in: .whitespacesAndNewlines), !span.isEmpty {
                Text("原文片段：\(span)")
                    .font(RefineTheme.Font.hint)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let rationale = point.rationale?.trimmingCharacters(in: .whitespacesAndNewlines), !rationale.isEmpty {
                Text(rationale)
                    .font(RefineTheme.Font.hint)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: RefineTheme.Radius.control, style: .continuous)
                .fill(RefineTheme.controlFill(reduceTransparency: reduceTransparency))
        )
        .overlay(
            RoundedRectangle(cornerRadius: RefineTheme.Radius.control, style: .continuous)
                .strokeBorder(
                    RefineTheme.stroke(reduceTransparency: reduceTransparency),
                    lineWidth: 0.75
                )
        )
    }
}

private struct MetadataItem: View {
    var title: String
    var value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.callout)
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
    }
}

enum HistoryPresentation {
    static func styleTitle(_ record: PolishRecord) -> String {
        if let snapshot = record.styleNameSnapshot?.trimmingCharacters(in: .whitespacesAndNewlines),
           !snapshot.isEmpty {
            return snapshot
        }
        if let styleID = record.styleID, let builtin = PolishStyleID.builtinTone(for: styleID) {
            return builtin.title
        }
        return toneTitle(record.tone)
    }

    static func toneTitle(_ raw: String?) -> String {
        guard let raw, !raw.isEmpty else { return "未指定风格" }
        if let preset = TonePreset(rawValue: raw) {
            return preset.title
        }
        return raw
    }

    static func modelSummary(provider: String?, model: String?) -> String {
        let providerLabel = ProviderCatalog.displayName(forRawID: provider) ?? provider
        switch (providerLabel, model) {
        case let (p?, m?) where !p.isEmpty && !m.isEmpty:
            return "\(p) · \(m)"
        case let (_, m?) where !m.isEmpty:
            return m
        case let (p?, _) where !p.isEmpty:
            return p
        default:
            return "未记录"
        }
    }

    static func extractionBadge(_ state: String) -> (label: String, tone: GlassStatusTone, isBusy: Bool) {
        switch state {
        case ExtractionState.succeeded:
            return ("知识已提炼", .positive, false)
        case ExtractionState.running:
            return ("提炼中", .neutral, true)
        case ExtractionState.failed:
            return ("提炼失败", .negative, false)
        case ExtractionState.notStarted:
            return ("未提炼", .neutral, false)
        default:
            return (state, .neutral, false)
        }
    }

    static func shortTimestamp(_ iso: String) -> String {
        let replaced = iso.replacingOccurrences(of: "T", with: " ")
        if replaced.count >= 16 {
            return String(replaced.prefix(16))
        }
        return replaced
    }

    static func knowledgeKindTitle(_ kind: String) -> String {
        switch kind {
        case "term":
            return "术语"
        case "phrasing":
            return "固定说法"
        case "tone":
            return "语气"
        case "glossary":
            return "词汇对照"
        default:
            return kind
        }
    }

    static func confidenceText(_ confidence: Double) -> String {
        String(format: "%.2f", confidence)
    }

    static func extractionFailureMessage(_ code: String?) -> String {
        let prefix = "提炼没有保存，润色已保留"
        guard let code, let failure = ExtractionFailure(rawValue: code) else {
            return "\(prefix)。"
        }
        switch failure {
        case .unreachable:
            return "\(prefix)。当前无法连接模型服务或请求超时。"
        case .rejected:
            return "\(prefix)。密钥被拒绝或额度不足。"
        case .unreadable:
            return "\(prefix)。模型返回的内容无法按约定读取。"
        case .refused:
            return "\(prefix)。模型拒绝了这次提炼请求。"
        case .unconfigured:
            return "\(prefix)。当前没有可用的模型提供商或密钥。"
        case .interrupted:
            return "\(prefix)。上次提炼未能完成，已自动中止。"
        case .unsupportedStructuredOutput:
            return "\(prefix)。当前端点或模型不支持结构化输出，可在设置中切换后台提炼模型或关闭后台提炼。"
        }
    }
}
