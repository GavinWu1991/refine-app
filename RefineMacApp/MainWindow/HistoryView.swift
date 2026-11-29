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
            .frame(minWidth: 520, minHeight: 300)
            .background(GlassBackground(material: .thinMaterial))
            .background(MainWindowChrome())
        } else {
            ProgressView("正在打开资料库…")
                .padding(24)
                .frame(minWidth: 520, minHeight: 300)
                .background(GlassBackground(material: .thinMaterial))
                .background(MainWindowChrome())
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
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 260, ideal: 300, max: 360)
        } detail: {
            detailPane
        }
        .frame(minWidth: 820, minHeight: 520)
        .background(GlassBackground(material: .thinMaterial))
        .background(MainWindowChrome())
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    model.reloadCurrentSection()
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                }
                .help("刷新当前查看")

                Button {
                    onOpenSettings()
                } label: {
                    Label("模型与设置", systemImage: "slider.horizontal.3")
                }
                .help("打开大模型配置与设置")
            }
        }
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
            Picker("查看方式", selection: $model.section) {
                ForEach(HistorySection.allCases) { section in
                    Text(section.title).tag(section)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            switch model.section {
            case .timeline:
                timelineSidebar
            case .archive:
                ArchiveSidebarView(model: model)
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

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                TextField("搜索原文或润色结果", text: $model.query)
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
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .overlay {
                RoundedRectangle(cornerRadius: GlassMetrics.controlRadius, style: .continuous)
                    .strokeBorder(GlassMetrics.strokeColor(reduceTransparency: reduceTransparency), lineWidth: GlassMetrics.strokeWidth)
            }

            Divider()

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
            VStack(alignment: .leading, spacing: 5) {
                Text(record.polishedText ?? record.sourceText)
                    .font(.callout)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Text(record.sourceText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 6) {
                    Text(HistoryPresentation.toneTitle(record.tone))
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                    if let app = record.sourceAppName, !app.isEmpty {
                        Text("· \(app)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Text(HistoryPresentation.shortTimestamp(record.adoptedAt ?? record.createdAt))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.leading, 12)
            .padding(.trailing, 10)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: GlassMetrics.controlRadius, style: .continuous)
                    .fill(rowBackground)
            }
            .overlay(alignment: .leading) {
                if isSelected {
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(GlassMetrics.indigo)
                        .frame(width: 3)
                        .padding(.vertical, 6)
                }
            }
        }
        .buttonStyle(.plain)
        .onHover(perform: onHoverChanged)
    }

    private var rowBackground: Color {
        if isSelected {
            return GlassMetrics.indigo.opacity(reduceTransparency ? 0.16 : 0.09)
        }
        if isHovered {
            return Color.primary.opacity(reduceTransparency ? 0.10 : 0.05)
        }
        return .clear
    }
}

private struct HistoryDetail: View {
    var record: PolishRecord
    var points: [KnowledgePoint]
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
            VStack(alignment: .leading, spacing: GlassMetrics.sectionSpacing) {
                GlassSectionHeader(
                    HistoryPresentation.toneTitle(record.tone),
                    subtitle: headerSubtitle,
                    prominent: true
                ) {
                    HStack(spacing: 8) {
                        let badge = HistoryPresentation.extractionBadge(record.extractionState)
                        GlassStatusBadge(text: badge.label, tone: badge.tone, isBusy: badge.isBusy)
                        Button("隐藏这条记录") {
                            onHideRecord()
                        }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                    }
                }

                // 1. Adopted result first with full / insertsOnly / clean toggle
                polishedSection
                // 2. Source text and compact metadata below
                sourceAndMetadataSection
                // 3. Knowledge points as light capsules
                extractionSection
            }
            .padding(GlassMetrics.pagePadding)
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
            VStack(alignment: .leading, spacing: GlassMetrics.controlSpacing) {
                HStack(spacing: 8) {
                    Text("采纳结果")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Spacer(minLength: 4)
                    Picker("对比方式", selection: $viewState.detailDiffMode) {
                        ForEach(DiffDisplayMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 210)
                    .controlSize(.small)

                    Button(copiedTag == "polished" ? "已复制" : "复制") {
                        onCopy(record.polishedText ?? "", "polished")
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                    .disabled((record.polishedText ?? "").isEmpty)
                }
                Rectangle()
                    .fill(GlassMetrics.separatorColor)
                    .frame(height: 0.5)
                DiffReadout(
                    diff: WordDiffEngine.diff(
                        original: record.sourceText,
                        polished: record.polishedText ?? ""
                    ),
                    fallback: record.polishedText ?? "",
                    mode: viewState.detailDiffMode
                )
                .font(.system(size: GlassMetrics.candidateBodySize))
            }
        }
    }

    private var sourceAndMetadataSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("原文")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(copiedTag == "source" ? "已复制" : "复制原文") {
                    onCopy(record.sourceText, "source")
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Text(record.sourceText)
                .font(.callout)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: GlassMetrics.controlRadius, style: .continuous)
                        .fill(GlassMetrics.subtleWashColor(reduceTransparency: reduceTransparency))
                )

            HStack(spacing: 16) {
                MetadataItem(title: "语气", value: HistoryPresentation.toneTitle(record.tone))
                MetadataItem(title: "模型", value: HistoryPresentation.modelSummary(provider: record.provider, model: record.model))
                MetadataItem(title: "来源应用", value: record.sourceAppName ?? "草稿输入")
                Spacer(minLength: 0)
            }
            .padding(.top, 2)
        }
    }
}

private struct KnowledgePointRowView: View {
    var point: KnowledgePoint
    var onViewInArchive: () -> Void
    var onHidePoint: () -> Void

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text(HistoryPresentation.knowledgeKindTitle(point.kind))
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(
                        Capsule()
                            .fill(GlassMetrics.subtleWashColor(reduceTransparency: reduceTransparency))
                    )
                Text(point.title)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary)
                Spacer(minLength: 4)
                if let confidence = point.confidence {
                    Text(HistoryPresentation.confidenceText(confidence))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Button("在档案中查看", action: onViewInArchive)
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("隐藏", action: onHidePoint)
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Text(point.preferredText)
                .font(.callout)
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)

            if let span = point.sourceSpan?.trimmingCharacters(in: .whitespacesAndNewlines), !span.isEmpty {
                Text("原文片段：\(span)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let rationale = point.rationale?.trimmingCharacters(in: .whitespacesAndNewlines), !rationale.isEmpty {
                Text(rationale)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: GlassMetrics.controlRadius, style: .continuous)
                .fill(GlassMetrics.subtleWashColor(reduceTransparency: reduceTransparency))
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
    static func toneTitle(_ raw: String?) -> String {
        guard let raw, !raw.isEmpty else { return "未指定语气" }
        if let preset = TonePreset(rawValue: raw) {
            return preset.title
        }
        return raw
    }

    static func modelSummary(provider: String?, model: String?) -> String {
        let providerLabel = provider.flatMap(ModelProvider.init(rawValue:))?.displayName ?? provider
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
        }
    }
}
