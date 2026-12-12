import SwiftUI
import RefineCore
import RefineMacSystem

struct PolishPanelView: View {
    @Bindable var model: PolishPanelModel
    var onRecapture: () -> Void
    var onClose: () -> Void
    var onNeedsKeyWindow: () -> Void
    var onOpenSettings: () -> Void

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
                RefineIconChip(
                    systemImage: "sparkles",
                    helpText: badge
                )
                .accessibilityIdentifier("refine.panel.sceneBadge")
            }

            if model.selectedStyleID == PolishStyleID.syntaxFix {
                Text("语法纠错")
                    .font(RefineTheme.Font.hint)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("refine.panel.syntaxFixBadge")
            }

            Spacer(minLength: 4)

            redactionShield
                .padding(.trailing, 2)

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
                    title: "译",
                    helpText: "切换到划词翻译模式"
                ) {
                    model.switchPanelMode(.translate)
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
                    .hoverTip("↩ \(model.primaryActionTitle) · ⇧↩ \(model.secondaryActionTitle) · Tab 切风格")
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
            RefineSegmentedControl(
                selection: model.panelMode,
                options: [
                    .init(value: .polish, label: "润色"),
                    .init(value: .translate, label: "翻译"),
                ],
                onSelect: { model.switchPanelMode($0) }
            )
            .fixedSize()
            .accessibilityIdentifier("refine.panel.modeSwitch")

            Spacer(minLength: 4)

            if let badge = model.recommendationBadgeText {
                RefineIconChip(
                    systemImage: "sparkles",
                    helpText: badge
                )
                .accessibilityIdentifier("refine.panel.sceneBadge")
            }

            redactionShield
                .padding(.trailing, 2)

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

                    if model.panelMode == .translate {
                        translationContentSection
                    } else {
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
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
            }
            .scrollContentBackground(.hidden)

            RefineHairline(opacity: GlassMetrics.separatorOpacity)

            HStack(spacing: 10) {
                if model.panelMode == .translate {
                    if model.origin == .draft {
                        RefineKeyHint(key: "⌘↩", label: "翻译")
                    } else {
                        RefineKeyHint(key: "↩", label: "复制译文")
                    }
                    RefineKeyHint(key: "Esc")

                    if let usageText = model.translationUsageReadout?.formattedText {
                        Text(usageText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    if model.origin == .draft && model.translationPhase != .streaming {
                        RefineAdoptChip(title: "翻译", keycap: "⌘↩") {
                            onNeedsKeyWindow()
                            model.handleDraftCommandReturn()
                        }
                    } else if !(model.translationResult?.meaningText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
                        RefineAdoptChip(title: "复制译文", keycap: "↩") {
                            model.copyTranslationMeaning()
                        }
                        .accessibilityIdentifier("refine.panel.copyTranslation")
                    }
                } else {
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
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private var translationContentSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                GlassStatusBadge(
                    text: model.translationInputKind == .wordOrPhrase ? "划词释义" : "划句翻译",
                    tone: .neutral,
                    isBusy: model.translationPhase == .streaming
                )
                GlassStatusBadge(
                    text: model.translationDirection == .toChinese ? "外 → 中" : "中 → 英",
                    tone: .neutral
                )
                if model.translationLookupCount >= QueryNormalizer.blindSpotThreshold {
                    GlassStatusBadge(
                        text: "第 \(model.translationLookupCount) 次查询",
                        tone: .warning
                    )
                    .accessibilityIdentifier("refine.panel.translationLookupBadge")
                }
                Spacer(minLength: 4)
                if model.translationPhase != .idle && model.translationPhase != .oversized {
                    Button(model.translationInputKind == .wordOrPhrase ? "按句子翻译" : "按词组解析") {
                        model.toggleTranslationInputKind()
                    }
                    .buttonStyle(.glass)
                    .controlSize(.mini)
                    .accessibilityIdentifier("refine.panel.toggleTranslationKind")
                }
            }

            switch model.translationPhase {
            case .idle:
                Text("输入待翻译或查词的内容，按 ⌘↩ 立即翻译。")
                    .font(RefineTheme.Font.hint)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 6)

            case .oversized:
                GlassNoticeBanner(
                    "选区超过 \(TranslationInputClassifier.oversizedCharacterThreshold) 字，为避免延迟与多余消耗已暂停发送。",
                    tone: .warning,
                    icon: "exclamationmark.triangle"
                ) {
                    Button("仅翻译前 \(TranslationInputClassifier.oversizedCharacterThreshold) 字") {
                        model.translateOversizedPrefix()
                    }
                    .buttonStyle(.glass)
                    .controlSize(.mini)
                }

            case .failed(let message):
                GlassNoticeBanner(message, tone: .negative, icon: "exclamationmark.circle") {
                    if message.contains("设置") {
                        Button("打开设置") {
                            onNeedsKeyWindow()
                            onOpenSettings()
                        }
                        .buttonStyle(.glass)
                        .controlSize(.mini)
                    }
                }

            case .streaming, .completed:
                let result = model.translationResult
                let meaning = result?.meaningText ?? ""

                GlassCard {
                    VStack(alignment: .leading, spacing: 6) {
                        if meaning.isEmpty && model.translationPhase == .streaming {
                            HStack(spacing: 6) {
                                ProgressView()
                                    .controlSize(.mini)
                                Text("正在翻译…")
                                    .font(RefineTheme.Font.candidateBody)
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            Text(meaning)
                                .font(RefineTheme.Font.candidateBody)
                                .foregroundStyle(.primary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        if result?.usedUnstructuredFallback == true {
                            Text("当前模型未返回分段标签，已完整展示主译文。")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        if model.translationPhase == .completed,
                           !meaning.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            HStack(spacing: 6) {
                                Spacer(minLength: 0)
                                Button(model.isTranslationMeaningSaved ? "已收藏" : "收藏") {
                                    model.saveTranslationMeaningToVault()
                                }
                                .buttonStyle(.glass)
                                .controlSize(.mini)
                                .disabled(model.isTranslationMeaningSaved)
                                .accessibilityIdentifier("refine.panel.saveTranslationMeaning")
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                if let items = result?.items, !items.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(model.translationInputKind == .wordOrPhrase ? "高频地道搭配" : "亮点表达")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        ForEach(items) { item in
                            GlassCard {
                                HStack(alignment: .top, spacing: 8) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(item.expression)
                                            .font(.callout.weight(.semibold))
                                            .foregroundStyle(.primary)
                                            .textSelection(.enabled)
                                        Text(item.explanation)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                        if let example = item.example, !example.isEmpty {
                                            Text(example)
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                                .textSelection(.enabled)
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)

                                    VStack(alignment: .trailing, spacing: 4) {
                                        Button(model.translationItemCopiedID == item.id ? "已复制" : "复制") {
                                            model.copyTranslationItem(item)
                                        }
                                        .buttonStyle(.glass)
                                        .controlSize(.mini)

                                        let itemSaved = model.savedTranslationItemIDs.contains(item.id)
                                        Button(itemSaved ? "已收藏" : "收藏") {
                                            model.saveTranslationItemToVault(item)
                                        }
                                        .buttonStyle(.glass)
                                        .controlSize(.mini)
                                        .disabled(itemSaved)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        .accessibilityIdentifier("refine.panel.translationSection")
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
                AliasMarkedText(
                    text: model.sourceDisplay.text,
                    markUTF16Ranges: model.sourceDisplay.markUTF16Ranges
                )
                    .font(RefineTheme.Font.expandedToneText)
                    .foregroundStyle(.secondary)
                    .lineSpacing(3)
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

    private var redactionShield: some View {
        let symbol = model.redactionShieldIsOn && model.totalRedactedCount == 0
            ? "checkmark.shield"
            : "shield"
        return RefineIconChip(
            systemImage: symbol,
            isActive: model.redactionShieldIsOn,
            helpText: model.redactionShieldHelp
        )
        .accessibilityIdentifier("refine.panel.redactionShield")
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
        let display = model.candidateDisplay(for: tab)
        let visibleText = display.text
        switch tab.status {
        case .completed:
            if let diff = tab.diff {
                DiffReadout(
                    diff: diff,
                    fallback: visibleText,
                    mode: model.diffMode,
                    polishedText: visibleText,
                    polishedMarks: display.markUTF16Ranges,
                    originalText: model.sourceDisplay.text,
                    originalMarks: model.sourceDisplay.markUTF16Ranges
                )
                    .font(font)
                    .lineSpacing(4)
            } else {
                AliasMarkedText(text: visibleText, markUTF16Ranges: display.markUTF16Ranges)
                    .font(font)
                    .lineSpacing(4)
            }
        case .streaming:
            HStack(alignment: .bottom, spacing: 2) {
                AliasMarkedText(
                    text: visibleText.isEmpty ? " " : visibleText,
                    markUTF16Ranges: display.markUTF16Ranges
                )
                    .font(font)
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
