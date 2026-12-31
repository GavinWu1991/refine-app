import AppKit
import SwiftUI
import RefineCore
import RefineMacSystem
import UniformTypeIdentifiers

struct TranslationVaultSidebarView: View {
    @Bindable var model: HistoryModel
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        VStack(alignment: .leading, spacing: GlassMetrics.itemSpacing) {
            GlassSectionHeader(
                "语料与翻译",
                subtitle: "个人素材沉淀与查词历史"
            ) {
                if case .loading = model.vaultPhase {
                    GlassStatusBadge(text: "加载中", tone: .neutral, isBusy: true)
                }
            }

            RefineSegmentedControl(
                selection: model.translationVaultTab,
                options: TranslationVaultTab.allCases.map { .init(value: $0, label: $0.title) },
                onSelect: { model.translationVaultTab = $0 }
            )

            TextField("搜索原词、译文或上下文", text: $model.vaultSearchQuery)
                .textFieldStyle(.plain)
                .font(.callout)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: RefineTheme.Radius.control, style: .continuous)
                        .fill(RefineTheme.controlFill(reduceTransparency: reduceTransparency))
                )

            if model.translationVaultTab == .corpus {
                RefineSegmentedControl(
                    selection: model.corpusCategoryFilter,
                    options: CorpusCategoryFilter.allCases.map { .init(value: $0, label: $0.title) },
                    onSelect: { model.corpusCategoryFilter = $0 }
                )

                HStack(spacing: 8) {
                    Picker("排序", selection: $model.corpusSortOrder) {
                        ForEach(CorpusSortOrder.allCases) { order in
                            Text(order.title).tag(order)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 108)

                    Spacer(minLength: 4)

                    Toggle("仅高频盲区 (≥2)", isOn: $model.onlyHighFrequencyBlindSpots)
                        .toggleStyle(.checkbox)
                        .font(.caption)
                }
            } else {
                Toggle("仅看高频盲区（≥ 2 次）", isOn: $model.onlyHighFrequencyBlindSpots)
                    .toggleStyle(.checkbox)
                    .font(.caption)
            }

            Divider()

            if case .failed(let message) = model.vaultPhase {
                Spacer(minLength: 16)
                ArchiveLoadErrorCard(message: message) {
                    model.reloadTranslationVault()
                }
                Spacer()
            } else if model.translationVaultTab == .corpus {
                corpusList
            } else {
                historyList
            }
        }
    }

    @ViewBuilder
    private var corpusList: some View {
        let items = model.filteredSavedExpressions
        if items.isEmpty {
            Spacer(minLength: 16)
            GlassCard {
                VStack(alignment: .leading, spacing: 6) {
                    Text("暂无语料素材")
                        .font(.subheadline.weight(.semibold))
                    Text("在划词翻译浮窗或翻译历史详情中点击「收藏」，即可把地道表达存入这里。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Spacer()
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: GlassMetrics.itemSpacing) {
                    ForEach(items) { item in
                        Button {
                            model.selectedSavedExpressionID = item.id
                        } label: {
                            let isSelected = model.selectedSavedExpressionID == item.id
                            GlassCard {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Text(item.expressionText)
                                            .font(.callout.weight(.semibold))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Spacer(minLength: 4)
                                        let count = model.lookupCount(for: item)
                                        if count >= QueryNormalizer.blindSpotThreshold {
                                            GlassStatusBadge(text: "查 \(count) 次", tone: .warning, monospaced: true)
                                        }
                                    }
                                    Text(item.meaningOrTranslation)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                    HStack(spacing: 6) {
                                        GlassStatusBadge(text: item.kind.displayTitle, tone: .neutral)
                                        if let app = item.sourceAppName, !app.isEmpty {
                                            Text(app)
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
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
                .padding(.vertical, 2)
            }
            .scrollContentBackground(.hidden)
        }
    }

    @ViewBuilder
    private var historyList: some View {
        let items = model.filteredTranslationHistory
        if items.isEmpty {
            Spacer(minLength: 16)
            GlassCard {
                VStack(alignment: .leading, spacing: 6) {
                    Text("暂无翻译历史")
                        .font(.subheadline.weight(.semibold))
                    Text("使用全局快捷键划词或划句翻译后，已完成的查询记录会自动沉淀在这里。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Spacer()
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: GlassMetrics.itemSpacing) {
                    ForEach(items) { record in
                        Button {
                            model.selectedTranslationRecordID = record.id
                        } label: {
                            let isSelected = model.selectedTranslationRecordID == record.id
                            GlassCard {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Text(record.queryText)
                                            .font(.callout.weight(.semibold))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Spacer(minLength: 4)
                                        let count = model.lookupCount(for: record)
                                        if count >= QueryNormalizer.blindSpotThreshold {
                                            GlassStatusBadge(text: "查 \(count) 次", tone: .warning, monospaced: true)
                                        }
                                    }
                                    Text(record.translatedText)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                    HStack(spacing: 6) {
                                        if let app = record.sourceAppName, !app.isEmpty {
                                            Text(app)
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer(minLength: 4)
                                        Text(HistoryPresentation.shortTimestamp(record.createdAt))
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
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
                .padding(.vertical, 2)
            }
            .scrollContentBackground(.hidden)
        }
    }
}

struct TranslationVaultDetailView: View {
    @Bindable var model: HistoryModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.translationVaultTab == .corpus {
                corpusDetailPane
            } else {
                historyDetailPane
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var corpusDetailPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: GlassMetrics.sectionSpacing) {
                HStack(spacing: 8) {
                    Text("个人语料素材本")
                        .font(.title3.weight(.semibold))
                    Spacer(minLength: 4)
                    Button("导出 Markdown") {
                        exportVault(format: .markdown)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)

                    Button("导出 CSV") {
                        exportVault(format: .csv)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                }

                if let notice = model.vaultNotice {
                    GlassNoticeBanner(notice, tone: .neutral, icon: "info.circle")
                }

                if let expr = model.selectedSavedExpression {
                    GlassCard {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) {
                                Text(expr.expressionText)
                                    .font(.headline)
                                    .textSelection(.enabled)
                                Button {
                                    model.speakOffline(expr.expressionText)
                                } label: {
                                    Image(systemName: "speaker.wave.2")
                                }
                                .buttonStyle(.glass)
                                .controlSize(.mini)
                                .keyboardShortcut("r", modifiers: [])
                                .accessibilityLabel("离线朗读 \(expr.expressionText)")

                                Spacer(minLength: 4)
                                let familiarity = model.familiarityLevel(for: expr)
                                Menu {
                                    ForEach(FamiliarityLevel.allCases, id: \.self) { level in
                                        Button(level.titleZh) {
                                            model.setFamiliarityOverride(expressionID: expr.id, level: level)
                                        }
                                    }
                                    Divider()
                                    Button("恢复自动映射") {
                                        model.setFamiliarityOverride(expressionID: expr.id, level: nil)
                                    }
                                } label: {
                                    GlassStatusBadge(
                                        text: familiarity.titleZh,
                                        tone: familiarity == .mastered ? .positive : (familiarity == .new ? .warning : .neutral)
                                    )
                                }
                                .menuStyle(.borderlessButton)

                                GlassStatusBadge(text: expr.kind.displayTitle, tone: .neutral)
                                let count = model.lookupCount(for: expr)
                                if count >= QueryNormalizer.blindSpotThreshold {
                                    GlassStatusBadge(text: "盲区 · \(count) 次", tone: .warning)
                                }
                            }

                            Text(expr.meaningOrTranslation)
                                .font(.body)
                                .textSelection(.enabled)

                            if !expr.examples.isEmpty {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("例句")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                    ForEach(expr.examples, id: \.self) { ex in
                                        Text("• \(ex)")
                                            .font(.callout)
                                            .foregroundStyle(.secondary)
                                            .textSelection(.enabled)
                                    }
                                }
                            }

                            if let ctx = expr.sourceContext, !ctx.isEmpty {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("原句上下文")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                    Text(ctx)
                                        .font(.callout)
                                        .foregroundStyle(.secondary)
                                        .textSelection(.enabled)
                                }
                            }

                            let related = model.relatedExpressions(for: expr)
                            if !related.isEmpty {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("同词根 / 同场景关联表达")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                    ScrollView(.horizontal, showsIndicators: false) {
                                        HStack(spacing: 6) {
                                            ForEach(related) { rel in
                                                Button(rel.expressionText) {
                                                    model.selectedSavedExpressionID = rel.id
                                                }
                                                .buttonStyle(.glass)
                                                .controlSize(.mini)
                                            }
                                        }
                                    }
                                }
                            }

                            HStack(spacing: 8) {
                                if let app = expr.sourceAppName, !app.isEmpty {
                                    Text("来源：\(app)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Text("收藏于 \(HistoryPresentation.shortTimestamp(expr.createdAt))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer(minLength: 4)
                                Button(model.copiedTag == "expr:\(expr.id)" ? "已复制" : "复制") {
                                    PasteboardClipboard().copy(expr.expressionText)
                                    model.markCopied("expr:\(expr.id)")
                                }
                                .buttonStyle(.glass)
                                .controlSize(.small)

                                Button("隐藏") {
                                    model.requestHideSavedExpression(id: expr.id)
                                }
                                .buttonStyle(.glass)
                                .controlSize(.small)

                                Button("现在练一道") {
                                    model.startPracticeFromExpression(expr)
                                }
                                .buttonStyle(.glass)
                                .controlSize(.small)

                                Button("加入温习计划") {
                                    model.enqueueExpression(expr)
                                }
                                .buttonStyle(.glass)
                                .controlSize(.small)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    GlassCard {
                        Text("选择左侧一条语料素材以查看详情。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(GlassMetrics.pagePadding)
        }
        .scrollContentBackground(.hidden)
    }

    @ViewBuilder
    private var historyDetailPane: some View {
        if let record = model.selectedTranslationRecord {
            ScrollView {
                VStack(alignment: .leading, spacing: GlassMetrics.sectionSpacing) {
                    if let notice = model.vaultNotice {
                        GlassNoticeBanner(notice, tone: .positive, icon: "checkmark.circle")
                    }

                    GlassSectionHeader(
                        "翻译记录详情",
                        subtitle: HistoryPresentation.shortTimestamp(record.createdAt),
                        prominent: true
                    ) {
                        HStack(spacing: 6) {
                            Button("补存入素材本") {
                                model.saveFromTranslationRecord(record)
                            }
                            .buttonStyle(.glass)
                            .controlSize(.small)

                            Button("隐藏") {
                                model.requestHideTranslationRecord(id: record.id)
                            }
                            .buttonStyle(.glass)
                            .controlSize(.small)
                        }
                    }

                    GlassCard {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                GlassStatusBadge(
                                    text: record.inputMode == .wordOrPhrase ? "词组" : "句段",
                                    tone: .neutral
                                )
                                let count = model.lookupCount(for: record)
                                if count >= QueryNormalizer.blindSpotThreshold {
                                    GlassStatusBadge(text: "高频盲区 · \(count) 次", tone: .warning)
                                }
                                if let app = record.sourceAppName, !app.isEmpty {
                                    Text(app)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Text(record.queryText)
                                .font(.headline)
                                .textSelection(.enabled)
                            Divider()
                            Text(record.translatedText)
                                .font(.body)
                                .textSelection(.enabled)

                            RefineHairline()

                            HStack(spacing: 18) {
                                MetadataItem(
                                    title: "模型",
                                    value: HistoryPresentation.modelSummary(provider: record.provider, model: record.model)
                                )
                                MetadataItem(
                                    title: "来源应用",
                                    value: record.sourceAppName ?? "草稿输入"
                                )
                                Spacer(minLength: 0)
                            }

                            if let event = model.selectedTranslationUsageEvents.last(where: { $0.loopType == .translation })
                                ?? model.selectedTranslationUsageEvents.last {
                                RefineHairline()
                                MetadataItem(
                                    title: "划词翻译消耗",
                                    value: HistoryPresentation.formatUsageLine(event)
                                )
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    if !record.structuredItems.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("搭配与亮点表达")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            ForEach(record.structuredItems) { item in
                                GlassCard {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(item.expression)
                                            .font(.callout.weight(.semibold))
                                            .textSelection(.enabled)
                                        Text(item.explanation)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                        if let example = item.example, !example.isEmpty {
                                            Text(example)
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }
                    }
                }
                .padding(GlassMetrics.pagePadding)
            }
            .scrollContentBackground(.hidden)
        } else {
            VStack {
                GlassCard {
                    Text("选择左侧一条翻译历史记录以查看详情。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxWidth: 420)
            }
            .padding(GlassMetrics.pagePadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func exportVault(format: CorpusVaultExportFormat) {
        guard let content = model.prepareVaultExport(format: format) else { return }
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        switch format {
        case .markdown:
            panel.nameFieldStringValue = "refine-corpus-vault.md"
            panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        case .csv:
            panel.nameFieldStringValue = "refine-corpus-vault.csv"
            panel.allowedContentTypes = [.commaSeparatedText]
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try content.write(to: url, atomically: true, encoding: .utf8)
            model.vaultNotice = "已导出至 \(url.lastPathComponent)"
        } catch {
            model.vaultNotice = "导出失败：\(error.localizedDescription)"
        }
    }
}
