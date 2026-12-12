import SwiftUI
import RefineCore

struct CustomRedactionLibraryView: View {
    @Bindable var model: CustomRedactionLibraryModel
    var privacyPreferences: PrivacyPreferenceStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        VStack(alignment: .leading, spacing: GlassMetrics.sectionSpacing) {
            headerBar
            filterBar

            if let banner = model.statusBanner {
                GlassNoticeBanner(
                    banner.message,
                    tone: banner.isError ? .negative : .positive,
                    icon: banner.isError ? "exclamationmark.circle" : "checkmark.circle"
                )
            }

            if let preview = model.pendingImportPreview {
                importPreviewBanner(preview)
            }

            rulesListSection
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            if let deleted = model.undoDeletedRule {
                undoDeleteBanner(deleted)
            }

            collapsibleSandbox
        }
        .padding(GlassMetrics.pagePadding)
        .frame(minWidth: 560, idealWidth: 640, minHeight: 520, idealHeight: 580)
        .background(GlassBackground(material: .thinMaterial))
        .onAppear {
            model.reload()
        }
        .sheet(isPresented: $model.isEditorPresented) {
            ruleEditorSheet
        }
        .sheet(isPresented: $model.isBulkAddPresented) {
            bulkAddSheet
        }
        .sheet(isPresented: $model.isExportSheetPresented) {
            exportConfirmSheet
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        VStack(alignment: .leading, spacing: GlassMetrics.itemSpacing) {
            GlassSectionHeader(
                "自定义脱敏库",
                subtitle: "仅存于本机；上传云端前自动替换，采纳后本地还原",
                prominent: true
            ) {
                Button("完成") {
                    dismiss()
                }
                .buttonStyle(.glass)
                .controlSize(.small)
            }

            HStack(spacing: GlassMetrics.controlSpacing) {
                Button {
                    model.isMaskModeEnabled.toggle()
                } label: {
                    Label(model.isMaskModeEnabled ? "已遮罩" : "遮罩", systemImage: model.isMaskModeEnabled ? "eye.slash" : "eye")
                }
                .buttonStyle(.glass)
                .controlSize(.small)
                .help("开启后所有词条按掩码显示，适合屏幕共享或会议投屏")

                Menu {
                    Button("批量粘贴新增…") {
                        model.bulkText = ""
                        model.isBulkAddPresented = true
                    }
                    Button("从文件导入 (JSON / TXT / CSV)…") {
                        model.chooseFileToImport()
                    }
                    Divider()
                    Button("导出词库…") {
                        model.exportExcludeSecrets = true
                        model.isExportSheetPresented = true
                    }
                } label: {
                    Label("导入 / 导出", systemImage: "square.and.arrow.up.on.square")
                        .font(.callout)
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: GlassMetrics.controlRadius, style: .continuous)
                                .fill(reduceTransparency
                                      ? AnyShapeStyle(Color(nsColor: .windowBackgroundColor))
                                      : AnyShapeStyle(Material.ultraThinMaterial))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: GlassMetrics.controlRadius, style: .continuous)
                                .strokeBorder(
                                    GlassMetrics.strokeColor(reduceTransparency: reduceTransparency),
                                    lineWidth: GlassMetrics.strokeWidth
                                )
                        )
                }
                .menuStyle(.borderlessButton)
                .fixedSize()

                Spacer(minLength: 8)

                RefineIconButton(
                    systemImage: "plus",
                    tooltip: "新增自定义脱敏词条"
                ) {
                    model.startAddNew()
                }
            }
        }
    }

    // MARK: - Search & Filter Bar

    private var filterBar: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: GlassMetrics.itemSpacing) {
                HStack(spacing: GlassMetrics.controlSpacing) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.secondary)
                        TextField("搜索词条、类别或备注…", text: $model.searchQuery)
                            .textFieldStyle(.plain)
                        if !model.searchQuery.isEmpty {
                            Button {
                                model.searchQuery = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: RefineTheme.Radius.control, style: .continuous)
                            .fill(RefineTheme.controlFill(reduceTransparency: reduceTransparency))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: RefineTheme.Radius.control, style: .continuous)
                            .strokeBorder(RefineTheme.stroke(reduceTransparency: reduceTransparency), lineWidth: 0.75)
                    )

                    GlassStatusBadge(
                        text: "已启用 \(model.enabledCount) / 共 \(model.totalCount) 条",
                        tone: .neutral,
                        monospaced: true
                    )
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        filterChip(.all)
                        filterChip(.literal)
                        filterChip(.regex)
                        ForEach(CustomRedactionTag.allCases, id: \.self) { tag in
                            filterChip(.tag(tag))
                        }
                        filterChip(.disabled)
                    }
                    .padding(.vertical, 1)
                }
            }
        }
    }

    private func filterChip(_ filter: CustomRuleFilter) -> some View {
        let selected = model.activeFilter == filter
        return Button(filter.title) {
            model.activeFilter = filter
        }
        .buttonStyle(.plain)
        .font(.caption.weight(selected ? .semibold : .regular))
        .foregroundStyle(selected ? RefineTheme.accent : .primary)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: GlassMetrics.controlRadius, style: .continuous)
                .fill(selected
                      ? RefineTheme.accentSoft(reduceTransparency: reduceTransparency)
                      : RefineTheme.controlFill(reduceTransparency: reduceTransparency))
        )
        .overlay(
            RoundedRectangle(cornerRadius: GlassMetrics.controlRadius, style: .continuous)
                .strokeBorder(
                    selected
                        ? RefineTheme.accentBorder(reduceTransparency: reduceTransparency)
                        : RefineTheme.stroke(reduceTransparency: reduceTransparency),
                    lineWidth: 0.75
                )
        )
    }

    // MARK: - Rules List & Empty States

    @ViewBuilder
    private var rulesListSection: some View {
        if model.rules.isEmpty {
            GlassCard {
                VStack(spacing: 10) {
                    Text("自定义脱敏库为空")
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text("添加内部项目代号、未公开客户名或内部域名，发往云端前自动替换为语义占位符，采纳后本地精准还原。")
                        .font(RefineTheme.Font.rowDesc)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    HStack(spacing: 8) {
                        Button("起点模板：项目代号") {
                            model.startAddNew(prefillPattern: "Project Apollo", tag: .project, note: "未公开项目代号")
                        }
                        .buttonStyle(.glass)
                        .controlSize(.small)

                        Button("起点模板：内部域名") {
                            model.startAddNew(prefillPattern: "corp.internal", tag: .domain, note: "公司内网域名")
                        }
                        .buttonStyle(.glass)
                        .controlSize(.small)

                        Button("起点模板：客户名称") {
                            model.startAddNew(prefillPattern: "Acme Corp", tag: .org, note: "保密客户名称")
                        }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
            }
        } else if model.filteredRules.isEmpty {
            GlassCard {
                VStack(spacing: 8) {
                    Text("没有匹配的脱敏词条")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                    RefineIconButton(
                        systemImage: "line.3.horizontal.decrease.circle",
                        tooltip: "清空当前搜索与分类筛选"
                    ) {
                        model.searchQuery = ""
                        model.activeFilter = .all
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
            }
        } else {
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(model.filteredRules) { rule in
                        RedactionRuleTile(
                            rule: rule,
                            isInvalid: model.isRuleInvalid(rule),
                            isHighlighted: model.highlightedRuleID == rule.id,
                            shouldMask: (model.isMaskModeEnabled || rule.semanticTag == .secret)
                                && model.temporarilyRevealedRuleID != rule.id,
                            onToggleReveal: {
                                if model.temporarilyRevealedRuleID == rule.id {
                                    model.temporarilyRevealedRuleID = nil
                                } else {
                                    model.temporarilyRevealedRuleID = rule.id
                                }
                            },
                            onToggleEnabled: { model.toggleEnabled(rule) },
                            onEdit: { model.startEdit(rule) },
                            onDelete: { model.softDelete(rule) }
                        )
                    }
                }
                .padding(.vertical, 2)
            }
            .scrollContentBackground(.hidden)
        }
    }

    // MARK: - Banners (Import Preview & Undo Delete)

    private func importPreviewBanner(_ preview: RedactionImportPreview) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: GlassMetrics.controlSpacing) {
                HStack(spacing: GlassMetrics.controlSpacing) {
                    Text("导入预览（增量合并，不覆盖已有规则）")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Spacer(minLength: 8)
                    Button("取消") {
                        model.pendingImportPreview = nil
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                    Button("确认导入 \(preview.toInsert.count) 条") {
                        model.commitImportPreview(preview)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                    .disabled(preview.toInsert.isEmpty)
                }
                Text("将新增 \(preview.toInsert.count) 条 · 重复跳过 \(preview.skippedDuplicateCount) 条 · 非法/不安全跳过 \(preview.skippedInvalidCount) 条")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func undoDeleteBanner(_ deleted: CustomRedactionRule) -> some View {
        GlassNoticeBanner("已移除 1 条自定义脱敏词条。", tone: .neutral, icon: "trash") {
            RefineIconButton(
                systemImage: "arrow.uturn.backward",
                tooltip: "撤销刚才的删除"
            ) {
                model.undoLastDelete()
            }
        }
    }

    // MARK: - Collapsible Sandbox

    private var collapsibleSandbox: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                model.isSandboxExpanded.toggle()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: model.isSandboxExpanded ? "chevron.down" : "chevron.right")
                        .font(.caption.weight(.semibold))
                    Text("本地即时测试（粘贴文本验证当前词库命中效果）")
                        .font(.caption.weight(.medium))
                    Spacer()
                }
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)

            if model.isSandboxExpanded {
                OfflineRedactionSandboxCard(
                    preferences: privacyPreferences.preferences,
                    compiledCustomRules: model.compiledRules,
                    sandbox: model.sandboxModel
                )
            }
        }
    }

    // MARK: - Add / Edit Rule Sheet

    private var ruleEditorSheet: some View {
        let validation = model.currentValidation
        let hasMultilineLiteral = model.editorDraft.matchMode == .literal
            && model.editorDraft.pattern.contains(where: \.isNewline)
        let needsShortWordConfirm = validation.warnings.contains(where: { $0.kind == .shortOrStopword })

        return VStack(alignment: .leading, spacing: 12) {
            GlassSectionHeader(
                model.editingRuleID == nil ? "新增自定义脱敏词条" : "编辑自定义脱敏词条",
                subtitle: "预览占位符：\(model.editorDraft.semanticTag.previewPlaceholder)",
                prominent: true
            )

            GlassCard {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("匹配内容")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        TextField(
                            model.editorDraft.matchMode == .literal ? "例如：Project Apollo 或内部客户名" : "例如：internal-[0-9]{4}",
                            text: $model.editorDraft.pattern
                        )
                        .textFieldStyle(.roundedBorder)
                        .font(model.editorDraft.matchMode == .regex ? .body.monospaced() : .body)
                    }

                    if hasMultilineLiteral {
                        GlassNoticeBanner("检测到多行内容，可切换为批量添加。", tone: .neutral, icon: "text.alignleft") {
                            Button("转批量添加") {
                                model.bulkText = model.editorDraft.pattern
                                model.bulkTag = model.editorDraft.semanticTag
                                model.isEditorPresented = false
                                model.isBulkAddPresented = true
                            }
                            .buttonStyle(.glass)
                            .controlSize(.small)
                        }
                    }

                    RefineHairline()

                    HStack(spacing: 12) {
                        Text("匹配模式")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        RefineSegmentedControl(
                            selection: model.editorDraft.matchMode,
                            options: CustomRedactionMatchMode.allCases.map { .init(value: $0, label: $0.title) },
                            onSelect: { mode in
                                model.editorDraft.matchMode = mode
                                model.editorDraft.caseInsensitive = (mode == .literal)
                            }
                        )
                    }

                    HStack(spacing: 12) {
                        Text("语义类别")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        Picker("", selection: $model.editorDraft.semanticTag) {
                            ForEach(CustomRedactionTag.allCases, id: \.self) { tag in
                                Text("\(tag.displayName) (\(tag.previewPlaceholder))").tag(tag)
                            }
                        }
                        .labelsHidden()
                        .onChange(of: model.editorDraft.semanticTag) { _, next in
                            if next == .secret {
                                model.editorDraft.redactInHistory = true
                            }
                        }
                    }

                    RefineHairline()

                    HStack(spacing: 16) {
                        Toggle("忽略大小写", isOn: $model.editorDraft.caseInsensitive)
                        if model.editorDraft.matchMode == .literal {
                            Toggle("英文整词匹配", isOn: $model.editorDraft.wholeWord)
                        }
                    }
                    .font(.caption)

                    Toggle("本地历史记录中保持脱敏（不存明文）", isOn: $model.editorDraft.redactInHistory)
                        .font(.caption)

                    RefineHairline()

                    VStack(alignment: .leading, spacing: 5) {
                        Text("备注（可选）")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        TextField("例如：Q4 未公开客户代号", text: $model.editorDraft.note)
                            .textFieldStyle(.roundedBorder)
                    }
                }
            }

            ForEach(validation.errors) { err in
                GlassNoticeBanner(err.message, tone: .negative, icon: "xmark.octagon")
            }

            ForEach(validation.warnings) { warn in
                if warn.kind == .duplicate, let dupID = validation.duplicateRuleID {
                    GlassNoticeBanner(warn.message, tone: .warning, icon: "exclamationmark.triangle") {
                        Button("定位已有项") {
                            model.highlightedRuleID = dupID
                            model.isEditorPresented = false
                        }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                    }
                } else {
                    GlassNoticeBanner(warn.message, tone: .warning, icon: "exclamationmark.triangle")
                }
            }

            if needsShortWordConfirm && validation.canSave {
                Toggle("我了解大面积误替换风险，仍要保存该词条", isOn: $model.confirmedShortWordWarning)
                    .font(.caption)
            }

            HStack(spacing: GlassMetrics.controlSpacing) {
                Spacer()
                Button("取消") {
                    model.isEditorPresented = false
                }
                .buttonStyle(.glass)
                Button("保存") {
                    model.saveEditorDraft()
                }
                .buttonStyle(.glass)
                .disabled(!validation.canSave || (needsShortWordConfirm && !model.confirmedShortWordWarning))
            }
        }
        .padding(GlassMetrics.pagePadding)
        .frame(width: 480)
        .background(GlassBackground(material: .thinMaterial))
    }

    // MARK: - Bulk Add Sheet

    private var bulkAddSheet: some View {
        let preview = RedactionImportExport.parseBulkLines(
            model.bulkText,
            semanticTag: model.bulkTag,
            caseInsensitive: model.bulkCaseInsensitive,
            wholeWord: model.bulkWholeWord,
            redactInHistory: model.bulkRedactInHistory,
            existingRules: model.rules
        )

        return VStack(alignment: .leading, spacing: 12) {
            GlassSectionHeader(
                "批量添加精确词",
                subtitle: "每行一条，自动忽略空行与 # 注释行",
                prominent: true
            )

            GlassCard {
                VStack(alignment: .leading, spacing: 10) {
                    TextEditor(text: $model.bulkText)
                        .font(.system(size: 12.5, design: .monospaced))
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 140)
                        .padding(8)
                        .background(
                            RoundedRectangle(cornerRadius: RefineTheme.Radius.control, style: .continuous)
                                .fill(RefineTheme.controlFill(reduceTransparency: reduceTransparency))
                        )

                    HStack(spacing: 12) {
                        Text("语义类别")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        Picker("语义类别", selection: $model.bulkTag) {
                            ForEach(CustomRedactionTag.allCases, id: \.self) { tag in
                                Text(tag.displayName).tag(tag)
                            }
                        }
                        .labelsHidden()
                    }

                    HStack(spacing: 16) {
                        Toggle("忽略大小写", isOn: $model.bulkCaseInsensitive)
                        Toggle("英文整词", isOn: $model.bulkWholeWord)
                    }
                    .font(.caption)

                    Toggle("本地历史记录中保持脱敏", isOn: $model.bulkRedactInHistory)
                        .font(.caption)
                }
            }

            Text("将新增 \(preview.toInsert.count) 条，跳过重复 \(preview.skippedDuplicateCount) 条")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: GlassMetrics.controlSpacing) {
                Spacer()
                Button("取消") {
                    model.isBulkAddPresented = false
                }
                .buttonStyle(.glass)
                Button("确认新增 \(preview.toInsert.count) 条") {
                    model.commitImportPreview(preview)
                }
                .buttonStyle(.glass)
                .disabled(preview.toInsert.isEmpty)
            }
        }
        .padding(GlassMetrics.pagePadding)
        .frame(width: 480)
        .background(GlassBackground(material: .thinMaterial))
    }

    // MARK: - Export Confirm Sheet

    private var exportConfirmSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            GlassSectionHeader(
                "导出自定义脱敏词库",
                subtitle: "选择导出格式与高敏词条过滤选项",
                prominent: true
            )

            if model.hasSecretRules {
                GlassNoticeBanner(
                    "导出文件将包含明文词条，请勿上传至公共仓库或云盘。",
                    tone: .warning,
                    icon: "exclamationmark.triangle"
                )
                Toggle("导出时排除高敏凭据（SECRET）", isOn: $model.exportExcludeSecrets)
                    .font(.callout)
            }

            HStack(spacing: GlassMetrics.controlSpacing) {
                Spacer()
                Button("取消") {
                    model.isExportSheetPresented = false
                }
                .buttonStyle(.glass)
                Button("导出纯文本 (.txt)") {
                    model.exportToFile(asJSON: false)
                }
                .buttonStyle(.glass)
                Button("导出 JSON (.json)") {
                    model.exportToFile(asJSON: true)
                }
                .buttonStyle(.glass)
            }
        }
        .padding(GlassMetrics.pagePadding)
        .frame(width: 440)
        .background(GlassBackground(material: .thinMaterial))
    }
}

private struct RedactionRuleTile: View {
    let rule: CustomRedactionRule
    let isInvalid: Bool
    let isHighlighted: Bool
    let shouldMask: Bool
    let onToggleReveal: () -> Void
    let onToggleEnabled: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(shouldMask ? rule.maskedPattern : rule.pattern)
                    .font(rule.matchMode == .regex ? .callout.monospaced() : .callout.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Spacer(minLength: 8)

                HStack(spacing: 6) {
                    if shouldMask || rule.semanticTag == .secret {
                        Button(action: onToggleReveal) {
                            Image(systemName: shouldMask ? "eye" : "eye.slash")
                        }
                        .buttonStyle(.glass)
                        .controlSize(.mini)
                        .help(shouldMask ? "短暂查看明文" : "隐藏明文")
                    }

                    Toggle("", isOn: Binding(
                        get: { rule.isEnabled },
                        set: { _ in onToggleEnabled() }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)

                    Button(action: onEdit) {
                        Image(systemName: "pencil")
                    }
                    .buttonStyle(.glass)
                    .controlSize(.mini)
                    .help("编辑词条")

                    Button(action: onDelete) {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.glass)
                    .controlSize(.mini)
                    .help("删除词条")
                }
            }

            HStack(spacing: 6) {
                GlassStatusBadge(text: rule.previewPlaceholder, tone: .neutral, monospaced: true)

                if rule.matchMode == .regex {
                    GlassStatusBadge(text: "正则", tone: .neutral)
                } else if rule.wholeWord && !CustomRedactionRule.containsCJK(rule.pattern) {
                    GlassStatusBadge(text: "整词", tone: .neutral)
                }

                if rule.caseInsensitive {
                    GlassStatusBadge(text: "忽略大小写", tone: .neutral)
                }

                if isInvalid {
                    GlassStatusBadge(text: "规则无效 · 已跳过", tone: .negative)
                }
            }

            if let note = rule.note, !note.isEmpty {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .opacity(rule.isEnabled ? 1.0 : 0.55)
        .background(
            RoundedRectangle(cornerRadius: GlassMetrics.controlRadius, style: .continuous)
                .fill(isHighlighted
                      ? RefineTheme.accentSoft(reduceTransparency: reduceTransparency)
                      : (reduceTransparency ? Color(nsColor: .windowBackgroundColor) : RefineTheme.controlFill(reduceTransparency: false)))
        )
        .overlay(
            RoundedRectangle(cornerRadius: GlassMetrics.controlRadius, style: .continuous)
                .strokeBorder(
                    isHighlighted
                        ? RefineTheme.accentBorder(reduceTransparency: reduceTransparency)
                        : RefineTheme.stroke(reduceTransparency: reduceTransparency),
                    lineWidth: isHighlighted ? 1.2 : 0.75
                )
        )
    }
}
