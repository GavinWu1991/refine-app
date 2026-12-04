import SwiftUI
import RefineCore
import RefineMacSystem

struct PolishPanelView: View {
    @Bindable var model: PolishPanelModel
    var onRecapture: () -> Void
    var onClose: () -> Void
    var onNeedsKeyWindow: () -> Void
    var onOpenSettings: () -> Void
    var onOpenRedactionLibrary: (String?) -> Void = { _ in }

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Group {
            if model.isExpanded {
                expandedView
            } else {
                compactView
            }
        }
        .background(.clear)
        .accessibilityIdentifier("refine.panel.root")
        .overlay(
            RoundedRectangle(cornerRadius: RefineTheme.Radius.hud, style: .continuous)
                .strokeBorder(
                    RefineTheme.stroke(reduceTransparency: reduceTransparency),
                    lineWidth: 1
                )
                .allowsHitTesting(false)
        )
        .onAppear {
            model.refreshAccessibility()
        }
        .onChange(of: model.sourceText) { _, _ in
            model.refreshAccessibility()
            if model.origin == .draft {
                model.handleDraftSourceTextChanged()
            }
        }
        .onKeyPress(.escape) {
            onClose()
            return .handled
        }
    }

    // MARK: - Compact Candidate Bar (Top 3 Quick Styles)

    private var compactView: some View {
        VStack(alignment: .leading, spacing: 0) {
            compactSingleRowBar
                .padding(.horizontal, 8)
                .padding(.vertical, 5)

            RefineHairline(opacity: GlassMetrics.separatorOpacity)

            compactBody
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var compactSingleRowBar: some View {
        HStack(spacing: 4) {
            RefineStylePillBar(
                styles: model.visibleStyles,
                selectedStyleID: model.selectedStyleID
            ) { styleID in
                model.selectStyle(styleID)
            }

            if let badge = model.recommendationBadgeText {
                GlassStatusBadge(text: badge, tone: .neutral)
                    .accessibilityIdentifier("refine.panel.sceneBadge")
            }

            if model.selectedStyleID == PolishStyleID.syntaxFix {
                Text("语法纠错")
                    .font(RefineTheme.Font.hint)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("refine.panel.syntaxFixBadge")
            }

            Spacer(minLength: 4)

            if model.hasRedactions {
                redactionBadgeButton
                    .padding(.trailing, 2)
            }

            HStack(spacing: 3) {
                if !model.accessibilityTrusted {
                    RefineIconChip(
                        systemImage: "hand.raised",
                        helpText: "需要辅助功能权限以支持原位替换"
                    ) {
                        AccessibilityPermission.request()
                    }
                }

                RefineIconChip(
                    title: compactDiffLabel,
                    isActive: model.diffMode != .clean,
                    helpText: "切换对比模式：\(model.diffMode.title) (⌘D)"
                ) {
                    model.cycleDiffMode()
                }

                RefineIconChip(
                    systemImage: "arrow.up.left.and.arrow.down.right",
                    helpText: "展开原文与全部风格 Tab (⌘E)"
                ) {
                    model.toggleExpanded()
                }

                if model.phase == .running && !model.hidesPrimaryAdopt {
                    RefineAdoptChip(title: model.primaryActionTitle, keycap: "↩") {
                        model.performPrimaryAction()
                    }
                    .accessibilityIdentifier("refine.panel.adopt")
                    .help("↩ \(model.primaryActionTitle) · ⇧↩ \(model.secondaryActionTitle) · Tab 切风格")
                }

                RefineIconChip(
                    systemImage: "xmark",
                    helpText: "取消并关闭 (Esc)",
                    action: onClose
                )
            }
        }
    }

    private var compactDiffLabel: String {
        switch model.diffMode {
        case .full: "完整"
        case .insertsOnly: "新增"
        case .clean: "纯净"
        }
    }

    private var topChromeBar: some View {
        HStack(spacing: 6) {
            Text(model.origin == .draft ? "草稿润色" : "全部风格候选")
                .font(RefineTheme.Font.sectionTitle)
                .foregroundStyle(.secondary)

            Spacer(minLength: 4)

            if model.hasRedactions {
                redactionBadgeButton
                    .padding(.trailing, 2)
            }

            HStack(spacing: 3) {
                RefineIconChip(
                    title: shortDiffLabel,
                    isActive: model.diffMode != .clean,
                    helpText: "切换 Diff 显示模式 (⌘D)"
                ) {
                    model.cycleDiffMode()
                }

                if model.origin == .selection {
                    RefineIconChip(
                        systemImage: "arrow.down.right.and.arrow.up.left",
                        isActive: true,
                        helpText: "收起至快速候选框 (⌘E)"
                    ) {
                        model.toggleExpanded()
                    }
                }

                RefineIconChip(
                    systemImage: "slider.horizontal.3",
                    helpText: "打开设置与风格管理"
                ) {
                    onNeedsKeyWindow()
                    onOpenSettings()
                }

                RefineIconChip(
                    systemImage: "xmark",
                    helpText: "取消并关闭 (Esc)",
                    action: onClose
                )
            }
        }
    }

    private var shortDiffLabel: String {
        switch model.diffMode {
        case .full: "Diff: 完整"
        case .insertsOnly: "Diff: 新增"
        case .clean: "纯净"
        }
    }

    @ViewBuilder
    private var compactBody: some View {
        switch model.phase {
        case .noProvider:
            noProviderBanner
        case .partialPreview:
            Text(model.message ?? "选区过长，请缩短后再试。")
                .font(RefineTheme.Font.candidateBody)
                .foregroundStyle(.secondary)
                .lineSpacing(4)
        case .idle:
            Text("准备中…")
                .font(RefineTheme.Font.candidateBody)
                .foregroundStyle(.secondary)
        case .running:
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    syntaxFixNotices
                    if !model.syntaxFixCleanNotice {
                        candidateBodyText(for: model.selectedTab)
                            .accessibilityIdentifier("refine.panel.body")
                    }
                    if model.hasMissingPlaceholdersForSelectedStyle {
                        GlassNoticeBanner(
                            "部分脱敏标记未完整保留，已阻止自动还原。可选择「以脱敏形式复制」或重试。",
                            tone: .warning,
                            icon: "exclamationmark.triangle"
                        )
                    }
                    if model.hasRedactions && model.selectedTab.isAdoptable {
                        HStack(spacing: 6) {
                            Button("以脱敏形式复制") {
                                model.copySelectedRedacted()
                            }
                            .buttonStyle(.glass)
                            .controlSize(.mini)
                            Spacer(minLength: 0)
                        }
                    }
                    if let message = model.message, !message.isEmpty {
                        Text(message)
                            .font(RefineTheme.Font.hint)
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("refine.panel.message")
                    }
                    if !model.selectedTab.missingSpans.isEmpty {
                        Text("未原样保留：" + model.selectedTab.missingSpans.map(\.text).joined(separator: "、"))
                            .font(RefineTheme.Font.hint)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.automatic)
            .scrollContentBackground(.hidden)
        }
    }

    // MARK: - Expanded / Draft View (Source + Style Tabs + Single Primary Preview)

    private var expandedView: some View {
        VStack(alignment: .leading, spacing: 0) {
            topChromeBar
                .padding(.horizontal, 12)
                .padding(.vertical, 8)

            RefineHairline(opacity: GlassMetrics.separatorOpacity)

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    expandedSourceSection

                    if !model.accessibilityTrusted && model.origin == .selection {
                        accessibilityNoticeBanner
                    }

                    RefineStyleTabBar(
                        styles: model.orderedStyles,
                        quickLimit: model.quickLimit,
                        selectedStyleID: model.selectedStyleID,
                        statuses: model.tabStatuses
                    ) { styleID in
                        model.selectStyle(styleID)
                    }

                    if let message = model.message, !message.isEmpty {
                        Text(message)
                            .font(RefineTheme.Font.hint)
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("refine.panel.message")
                    }

                    if model.phase == .noProvider {
                        noProviderBanner
                    } else if model.phase == .partialPreview {
                        Text(model.message ?? "选区过长，请缩短后再试。")
                            .font(RefineTheme.Font.candidateBody)
                            .foregroundStyle(.secondary)
                    } else {
                        singleTabPreviewCard(tab: model.selectedTab)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
            }
            .scrollContentBackground(.hidden)

            RefineHairline(opacity: GlassMetrics.separatorOpacity)

            HStack(spacing: 10) {
                if model.origin == .selection {
                    RefineKeyHint(key: "⌘E", label: "收起")
                    RefineKeyHint(key: "⇧↩", label: model.secondaryActionTitle)
                } else {
                    RefineKeyHint(key: "⌘D", label: model.diffMode.title)
                }
                RefineKeyHint(key: "Esc")

                if let usageText = model.selectedTabUsageReadoutText {
                    Text(usageText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                if model.origin == .draft && !model.isPartialPreview && !model.hidesPrimaryAdopt {
                    let canCopyNow = model.phase == .running && model.selectedTab.isAdoptable
                    RefineAdoptChip(title: canCopyNow ? "复制" : "润色", keycap: "⌘↩") {
                        onNeedsKeyWindow()
                        model.handleDraftCommandReturn()
                    }
                } else if model.phase == .running && !model.hidesPrimaryAdopt {
                    RefineAdoptChip(title: model.primaryActionTitle, keycap: "↩") {
                        model.performPrimaryAction()
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var noProviderBanner: some View {
        HStack(spacing: 8) {
            Text("还没有可用的大模型配置。")
                .font(RefineTheme.Font.rowDesc)
                .foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Button("打开设置") {
                onNeedsKeyWindow()
                onOpenSettings()
            }
            .buttonStyle(.glass)
            .controlSize(.small)
        }
    }

    private var accessibilityNoticeBanner: some View {
        HStack(alignment: .center, spacing: 8) {
            Text(GuideStatus.unauthorizedShortcutNotice)
                .font(RefineTheme.Font.hint)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("前往设置") {
                AccessibilityPermission.request()
            }
            .buttonStyle(.glass)
            .controlSize(.small)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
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

    @ViewBuilder
    private var expandedSourceSection: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(model.origin == .draft ? "草稿输入" : "原文")
                    .font(RefineTheme.Font.sectionTitle)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(model.sourceText.count) 字符")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            if model.origin == .draft {
                TextEditor(text: $model.sourceText)
                    .font(RefineTheme.Font.candidateBody)
                    .foregroundStyle(.primary)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 68, maxHeight: 112)
                    .padding(8)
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
                    .overlay(alignment: .topLeading) {
                        if model.sourceText.isEmpty {
                            Text("输入要润色的草稿…")
                                .font(RefineTheme.Font.candidateBody)
                                .foregroundStyle(.secondary)
                                .padding(.top, 12)
                                .padding(.leading, 13)
                                .allowsHitTesting(false)
                        }
                    }
            } else {
                Text(model.maskedSourcePreview)
                    .font(RefineTheme.Font.expandedToneText)
                    .foregroundStyle(.secondary)
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: RefineTheme.Radius.control, style: .continuous)
                            .fill(RefineTheme.controlFill(reduceTransparency: reduceTransparency))
                    )
            }
        }
    }

    private func singleTabPreviewCard(tab: StyleTabSession) -> some View {
        let shortcutIndex = model.orderedStyles.firstIndex(where: { $0.id == tab.id })

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(tab.style.name)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(RefineTheme.accent)

                RefinePillTag(
                    text: tab.style.id == PolishStyleID.syntaxFix
                        ? "语法纠错"
                        : (tab.style.isBuiltin ? "内置" : "自定义"),
                    style: tab.style.id == PolishStyleID.syntaxFix
                        ? .accent
                        : (tab.style.isBuiltin ? .neutral : .accent)
                )

                if let locale = tab.style.targetLocale, !locale.isEmpty {
                    GlassStatusBadge(text: locale, tone: .neutral, monospaced: true)
                }

                if let shortcutIndex, shortcutIndex < 8 {
                    RefineKeycap(text: "⌘\(shortcutIndex + 1)")
                }

                Spacer()

                if tab.truncated {
                    RefinePillTag(text: "已截断", style: .neutral)
                }
            }

            syntaxFixNotices
            if !model.syntaxFixCleanNotice {
                candidateBodyText(for: tab, font: RefineTheme.Font.candidateBody)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if !model.missingPlaceholders(for: tab.id).isEmpty {
                GlassNoticeBanner(
                    "部分脱敏标记未完整保留，已阻止自动还原。可选择「以脱敏形式复制」或重试。",
                    tone: .warning,
                    icon: "exclamationmark.triangle"
                )
            }

            if model.hasRedactions && tab.isAdoptable {
                HStack(spacing: 6) {
                    Button("以脱敏形式复制") {
                        model.copySelectedRedacted()
                    }
                    .buttonStyle(.glass)
                    .controlSize(.mini)
                    Spacer(minLength: 0)
                }
            }

            if !tab.missingSpans.isEmpty {
                Text("未原样保留：" + tab.missingSpans.map(\.text).joined(separator: "、"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: RefineTheme.Radius.card, style: .continuous)
                .fill(RefineTheme.controlFill(reduceTransparency: reduceTransparency))
        )
        .overlay(
            RoundedRectangle(cornerRadius: RefineTheme.Radius.card, style: .continuous)
                .strokeBorder(
                    RefineTheme.stroke(reduceTransparency: reduceTransparency),
                    lineWidth: 0.75
                )
        )
    }

    // MARK: - Redaction Badge & Popover

    private var redactionBadgeButton: some View {
        Button {
            model.isRedactionPopoverPresented.toggle()
        } label: {
            GlassStatusBadge(
                text: "已离线脱敏 \(model.totalRedactedCount) 项",
                tone: .positive,
                monospaced: true
            )
        }
        .buttonStyle(.plain)
        .popover(isPresented: $model.isRedactionPopoverPresented, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                Text("本次离线脱敏明细（已隐藏明文）")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)

                VStack(alignment: .leading, spacing: 4) {
                    ForEach(model.redactionCategoryCounts) { item in
                        HStack {
                            Text(item.category.displayName)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 12)
                            Text("×\(item.count)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.primary)
                        }
                    }
                }

                RefineHairline()

                HStack(spacing: 6) {
                    Button("管理自定义脱敏库…") {
                        model.isRedactionPopoverPresented = false
                        onNeedsKeyWindow()
                        onOpenRedactionLibrary(nil)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)

                    Button("加入自定义脱敏库…") {
                        model.isRedactionPopoverPresented = false
                        onNeedsKeyWindow()
                        let snippet = model.sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
                        let shortPrefill = snippet.count <= 64 ? snippet : nil
                        onOpenRedactionLibrary(shortPrefill)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                }
            }
            .padding(12)
            .frame(minWidth: 250)
            .background(GlassBackground(material: .thinMaterial))
        }
    }

    @ViewBuilder
    private var syntaxFixNotices: some View {
        if model.syntaxFixCleanNotice {
            GlassNoticeBanner(
                PolishPanelModel.syntaxFixCleanMessage,
                tone: .positive,
                icon: "checkmark.circle"
            )
        } else if model.selectedSyntaxFixSummary?.heavyEdit == true {
            GlassNoticeBanner(
                PolishPanelModel.syntaxFixHeavyEditMessage,
                tone: .warning,
                icon: "exclamationmark.triangle"
            )
        }
    }

    // MARK: - Shared Candidate Text

    @ViewBuilder
    private func candidateBodyText(for tab: StyleTabSession, font: SwiftUI.Font = RefineTheme.Font.candidateBody) -> some View {
        let visibleText = model.displayText(for: tab)
        switch tab.status {
        case .completed:
            if let diff = tab.diff {
                DiffReadout(diff: diff, fallback: visibleText, mode: model.diffMode)
                    .font(font)
                    .lineSpacing(4)
            } else {
                Text(visibleText)
                    .font(font)
                    .foregroundStyle(.primary)
                    .lineSpacing(4)
                    .textSelection(.enabled)
            }
        case .streaming:
            HStack(alignment: .bottom, spacing: 2) {
                Text(visibleText.isEmpty ? " " : visibleText)
                    .font(font)
                    .foregroundStyle(.primary)
                    .lineSpacing(4)
                RoundedRectangle(cornerRadius: 1, style: .continuous)
                    .fill(RefineTheme.accent)
                    .frame(width: 2, height: 15)
            }
        case .idle:
            if model.isStreamActive(for: tab.id) {
                HStack(spacing: 6) {
                    Text("生成中")
                        .font(font)
                        .foregroundStyle(.secondary)
                    RoundedRectangle(cornerRadius: 1, style: .continuous)
                        .fill(RefineTheme.accent)
                        .frame(width: 2, height: 14)
                }
            } else if model.origin == .draft && !model.coordinator.hasTriggeredDraftPolish {
                Text("输入草稿后按 ⌘↩ 生成「\(tab.style.name)」版本；切换上方 Tab 可随时更换目标风格。")
                    .font(RefineTheme.Font.hint)
                    .foregroundStyle(.secondary)
            } else {
                Text("未开始")
                    .font(RefineTheme.Font.hint)
                    .foregroundStyle(.secondary)
            }
        case .failed(let failure):
            HStack(spacing: 8) {
                Text(failureMessage(failure))
                    .font(RefineTheme.Font.hint)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                if failure == .authRejected {
                    Button("打开设置") {
                        onNeedsKeyWindow()
                        onOpenSettings()
                    }
                    .buttonStyle(.glass)
                    .controlSize(.mini)
                }
                Button("重试") {
                    model.retry(tab.id)
                }
                .buttonStyle(.glass)
                .controlSize(.mini)
            }
        case .empty:
            HStack(spacing: 8) {
                Text("没有得到结果。")
                    .font(RefineTheme.Font.hint)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Button("重试") {
                    model.retry(tab.id)
                }
                .buttonStyle(.glass)
                .controlSize(.mini)
            }
        case .cancelled:
            HStack(spacing: 8) {
                Text("已取消（再次切换或点击重试可重新生成）")
                    .font(RefineTheme.Font.hint)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Button("重新生成") {
                    model.selectStyle(tab.id)
                }
                .buttonStyle(.glass)
                .controlSize(.mini)
            }
        case .skipped:
            VStack(alignment: .leading, spacing: 8) {
                GlassNoticeBanner(
                    "表达已很地道，无需改写",
                    tone: .positive,
                    icon: "checkmark.circle"
                ) {
                    Button("仍要润色") {
                        model.forceRewriteSelected()
                    }
                    .buttonStyle(.glass)
                    .controlSize(.mini)
                    .accessibilityIdentifier("refine.panel.forceRewrite")
                }
                Text("未发现语法或语气问题")
                    .font(RefineTheme.Font.hint)
                    .foregroundStyle(.secondary)
                Text(visibleText)
                    .font(font)
                    .foregroundStyle(.primary)
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("refine.panel.body")
            }
        }
    }
}
