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
                    model.reload()
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                }
                .help("刷新历史记录")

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
            if case .failed(let message) = model.phase {
                GlassNoticeBanner(message, tone: .negative, icon: "exclamationmark.circle") {
                    Button("重试") { model.reload() }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                }
                .padding(GlassMetrics.pagePadding)
            }
        }
    }

    private var sidebar: some View {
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
                TextField("搜索原文或润色结果", text: $model.query)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { model.reload() }
                if !model.query.isEmpty {
                    Button {
                        model.query = ""
                        model.reload()
                    } label: {
                        Image(systemName: "xmark.circle")
                    }
                    .help("清空搜索")
                    .buttonStyle(.glass)
                    .controlSize(.small)
                }
                Button("搜索") { model.reload() }
                    .buttonStyle(.glass)
                    .controlSize(.small)
            }

            Divider()

            if model.records.isEmpty {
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
                                onSelect: { model.selectedID = record.id }
                            )
                        }
                    }
                    .padding(.vertical, 2)
                }
                .scrollContentBackground(.hidden)
            }
        }
        .padding(GlassMetrics.panelPadding)
    }

    @ViewBuilder
    private var detailPane: some View {
        if let record = model.selected {
            HistoryDetail(
                record: record,
                copiedTag: model.copiedTag,
                onCopy: { text, tag in
                    guard !text.isEmpty else { return }
                    PasteboardClipboard().copy(text)
                    model.markCopied(tag)
                }
            )
        } else {
            VStack {
                GlassCard {
                    VStack(spacing: GlassMetrics.controlSpacing) {
                        Image(systemName: "text.badge.checkmark")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                        Text("还没有采纳过的润色")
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
                    .lineLimit(2)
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
                    Text(HistoryPresentation.shortTimestamp(record.createdAt))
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
    var copiedTag: String?
    var onCopy: (String, String) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: GlassMetrics.sectionSpacing) {
                GlassSectionHeader(
                    HistoryPresentation.toneTitle(record.tone),
                    subtitle: headerSubtitle,
                    prominent: true
                ) {
                    let badge = HistoryPresentation.extractionBadge(record.extractionState)
                    GlassStatusBadge(text: badge.label, tone: badge.tone, isBusy: badge.isBusy)
                }

                metadataCard
                sourceCard
                polishedCard
            }
            .padding(GlassMetrics.pagePadding)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollContentBackground(.hidden)
    }

    private var headerSubtitle: String {
        var parts: [String] = []
        if let app = record.sourceAppName, !app.isEmpty {
            parts.append("来源：\(app)")
        }
        parts.append(HistoryPresentation.shortTimestamp(record.createdAt))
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

private enum HistoryPresentation {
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
}
