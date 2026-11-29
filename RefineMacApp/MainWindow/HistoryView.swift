import SwiftUI
import RefineCore
import RefineMacSystem

struct HistoryView: View {
    let bootstrap: AppBootstrap

    var body: some View {
        if let model = bootstrap.history {
            HistoryContent(model: model, onOpenSettings: { bootstrap.openSettings() })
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
                    LazyVStack(alignment: .leading, spacing: GlassMetrics.controlSpacing) {
                        ForEach(model.records) { record in
                            HistoryRowTile(
                                record: record,
                                isSelected: model.selectedID == record.id,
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
    var onSelect: () -> Void

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 6) {
                Text(record.sourceText)
                    .font(.callout)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Text(record.polishedText ?? "")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 6) {
                    GlassStatusBadge(text: HistoryPresentation.toneTitle(record.tone), tone: .neutral)
                    if let app = record.sourceAppName, !app.isEmpty {
                        Text(app)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Text(HistoryPresentation.shortTimestamp(record.adoptedAt ?? record.createdAt))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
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

private struct HistoryDetail: View {
    var record: PolishRecord
    var points: [KnowledgePoint]
    var copiedTag: String?
    var isRetrying: Bool
    var onCopy: (String, String) -> Void
    var onRetryExtraction: () -> Void
    var onHideRecord: () -> Void
    var onViewPointInArchive: (KnowledgePoint) -> Void
    var onHidePoint: (KnowledgePoint) -> Void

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

                metadataCard
                sourceCard
                polishedCard
                extractionSection
            }
            .padding(GlassMetrics.pagePadding)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollContentBackground(.hidden)
    }

    @ViewBuilder
    private var extractionSection: some View {
        switch record.extractionState {
        case ExtractionState.succeeded:
            knowledgeCard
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

    private var knowledgeCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: GlassMetrics.controlSpacing) {
                GlassSectionHeader("提炼的知识点") {
                    if !points.isEmpty {
                        GlassStatusBadge(text: "\(points.count) 条", tone: .positive, monospaced: true)
                    }
                }
                Divider()
                if points.isEmpty {
                    Text("这次没有需要保存的写法偏好")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    VStack(alignment: .leading, spacing: GlassMetrics.itemSpacing) {
                        ForEach(Array(points.enumerated()), id: \.element.id) { index, point in
                            if index > 0 {
                                Divider()
                            }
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
    }

    private var headerSubtitle: String {
        var parts: [String] = []
        if let app = record.sourceAppName, !app.isEmpty {
            parts.append("来源：\(app)")
        }
        parts.append(HistoryPresentation.shortTimestamp(record.adoptedAt ?? record.createdAt))
        return parts.joined(separator: " · ")
    }

    private var metadataCard: some View {
        GlassCard {
            HStack(spacing: 16) {
                MetadataItem(title: "语气", value: HistoryPresentation.toneTitle(record.tone))
                Divider().frame(height: 28)
                MetadataItem(title: "模型", value: HistoryPresentation.modelSummary(provider: record.provider, model: record.model))
                Divider().frame(height: 28)
                MetadataItem(title: "来源应用", value: record.sourceAppName ?? "草稿输入")
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var sourceCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: GlassMetrics.controlSpacing) {
                GlassSectionHeader("原文") {
                    Button(copiedTag == "source" ? "已复制" : "复制原文") {
                        onCopy(record.sourceText, "source")
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                }
                Divider()
                Text(record.sourceText)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var polishedCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: GlassMetrics.controlSpacing) {
                GlassSectionHeader("采纳稿与词级 Diff") {
                    HStack(spacing: 6) {
                        GlassStatusBadge(text: "新增", tone: .positive)
                        GlassStatusBadge(text: "删除", tone: .negative)
                        GlassStatusBadge(text: "移动", tone: .warning)
                        Button(copiedTag == "polished" ? "已复制" : "复制采纳稿") {
                            onCopy(record.polishedText ?? "", "polished")
                        }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                        .disabled((record.polishedText ?? "").isEmpty)
                    }
                }
                Divider()
                DiffReadout(
                    diff: WordDiffEngine.diff(
                        original: record.sourceText,
                        polished: record.polishedText ?? ""
                    ),
                    fallback: record.polishedText ?? ""
                )
            }
        }
    }
}

private struct KnowledgePointRowView: View {
    var point: KnowledgePoint
    var onViewInArchive: () -> Void
    var onHidePoint: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                GlassStatusBadge(text: HistoryPresentation.knowledgeKindTitle(point.kind), tone: .neutral)
                Text(point.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer(minLength: 4)
                if let confidence = point.confidence {
                    Text(HistoryPresentation.confidenceText(confidence))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Button("在档案中查看") {
                    onViewInArchive()
                }
                .buttonStyle(.glass)
                .controlSize(.mini)
                Button("隐藏这条知识点") {
                    onHidePoint()
                }
                .buttonStyle(.glass)
                .controlSize(.mini)
            }

            Text(point.preferredText)
                .font(.body)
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
        .frame(maxWidth: .infinity, alignment: .leading)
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
