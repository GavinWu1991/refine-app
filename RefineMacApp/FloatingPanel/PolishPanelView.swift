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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isStatusPopoverPresented = false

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
        .alert(
            "确认移除受保护附件？",
            isPresented: Binding(
                get: { model.richSession?.pendingAttachmentDeleteID != nil },
                set: { if !$0 { model.cancelDeleteRichAttachment() } }
            )
        ) {
            Button("取消", role: .cancel) {
                model.cancelDeleteRichAttachment()
            }
            Button("移除", role: .destructive) {
                model.confirmDeleteRichAttachment()
            }
        } message: {
            Text("该图片或附件原本处于锁定保护状态。移除后写回原文将不再包含此附件。")
        }
        .sheet(
            isPresented: Binding(
                get: { model.richSession?.zoomedAttachmentID != nil },
                set: { if !$0 { model.closeRichAttachmentZoom() } }
            )
        ) {
            if let anchorID = model.richSession?.zoomedAttachmentID,
               let data = model.richAttachmentFullData(for: anchorID),
               let nsImage = NSImage(data: data) {
                VStack(spacing: 12) {
                    Image(nsImage: nsImage)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: 520, maxHeight: 420)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    Button("关闭") {
                        model.closeRichAttachmentZoom()
                    }
                    .buttonStyle(.glass)
                }
                .padding(16)
                .background(
                    reduceTransparency
                        ? AnyShapeStyle(Color(nsColor: .windowBackgroundColor))
                        : AnyShapeStyle(.thinMaterial)
                )
            }
        }
        .onChange(of: model.sourceText) { _, _ in
            model.refreshAccessibility()
            if model.origin == .draft {
                model.handleDraftSourceTextChanged()
            }
        }
        .onKeyPress(.escape) {
            if isStatusPopoverPresented {
                isStatusPopoverPresented = false
                return .handled
            }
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

            if model.shouldShowCompactKeycapHint {
                RefineHairline(opacity: GlassMetrics.separatorOpacity)
                compactKeycapHintStrip
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var compactSingleRowBar: some View {
        HStack(spacing: 4) {
            // Group 1: 3-tier style selector
            RefineStylePillBar(
                styles: model.visibleStyles,
                selectedStyleID: model.selectedStyleID
            ) { styleID in
                model.selectStyle(styleID)
            }

            // Group 2: Consolidated status indicator + permission warning (only when unauthorized)
            if !model.compactStatusSummary.isEmpty {
                compactStatusChip
            }

            if !model.accessibilityTrusted {
                RefineIconChip(
                    systemImage: "hand.raised",
                    helpText: "需要辅助功能权限以支持原位替换"
                ) {
                    AccessibilityPermission.request()
                }
                .accessibilityIdentifier("refine.panel.accessibilityWarning")
            }

            Spacer(minLength: 4)

            // Group 3: Diff toggle + overflow menu for low-frequency actions
            HStack(spacing: 3) {
                RefineIconChip(
                    title: compactDiffLabel,
                    isActive: model.diffMode != .clean,
                    helpText: "切换对比模式：\(model.diffMode.title) (⌘D)"
                ) {
                    model.cycleDiffMode()
                }
                .accessibilityIdentifier("refine.panel.diffToggle")

                Menu {
                    Button {
                        model.switchPanelMode(.translate)
                    } label: {
                        Label("切换到翻译模式", systemImage: "character.book.closed")
                    }

                    if model.hasRedactions && model.selectedTab.isAdoptable {
                        Button {
                            model.copySelectedRedacted()
                        } label: {
                            Label("以脱敏形式复制", systemImage: "shield.lefthalf.filled")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .contentShape(RoundedRectangle(cornerRadius: RefineTheme.Radius.pill, style: .continuous))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("更多操作")
                .accessibilityHint("包含切换到翻译模式等低频操作")
                .accessibilityIdentifier("refine.panel.moreMenu")
                .hoverTip("更多操作（翻译模式、脱敏复制）")
            }

            // Group 4: Expand + Primary Adopt
            HStack(spacing: 3) {
                RefineIconChip(
                    systemImage: "arrow.up.left.and.arrow.down.right",
                    helpText: "展开原文与全部风格 Tab (⌘E)"
                ) {
                    model.toggleExpanded()
                }
                .accessibilityIdentifier("refine.panel.expand")

                if model.phase == .running && !model.hidesPrimaryAdopt {
                    RefineAdoptChip(title: model.primaryActionTitle, keycap: "↩") {
                        model.performPrimaryAction()
                    }
                    .accessibilityIdentifier("refine.panel.adopt")
                    .hoverTip("↩ \(model.primaryActionTitle) · ⇧↩ \(model.secondaryActionTitle) · Tab 切风格")
                }
            }

            // Group 5: Close
            RefineIconChip(
                systemImage: "xmark",
                helpText: "取消并关闭 (Esc)",
                action: onClose
            )
            .accessibilityIdentifier("refine.panel.close")
        }
    }

    private var compactStatusChip: some View {
        let summary = model.compactStatusSummary
        return Button {
            isStatusPopoverPresented.toggle()
        } label: {
            HStack(spacing: 3) {
                Image(systemName: summary.primaryIcon)
                    .font(.system(size: 11, weight: .medium))
                if summary.items.count > 1 {
                    Text("\(summary.items.count)")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                }
            }
            .foregroundStyle(RefineTheme.accent)
            .frame(minWidth: 24, minHeight: 24)
            .padding(.horizontal, summary.items.count > 1 ? 5 : 4)
            .background(
                RoundedRectangle(cornerRadius: RefineTheme.Radius.pill, style: .continuous)
                    .fill(RefineTheme.accentSoft(reduceTransparency: reduceTransparency))
            )
            .contentShape(RoundedRectangle(cornerRadius: RefineTheme.Radius.pill, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("refine.panel.statusSummary")
        .accessibilityLabel("当前状态指示（\(summary.items.count) 项）")
        .accessibilityValue(summary.accessibilitySummary)
        .accessibilityHint("点击展开状态详情")
        .hoverTip(summary.accessibilitySummary)
        .popover(isPresented: $isStatusPopoverPresented, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(summary.items) { item in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: item.icon)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(RefineTheme.accent)
                            .frame(width: 16)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                            Text(item.detail)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .padding(12)
            .frame(minWidth: 220, maxWidth: 280, alignment: .leading)
            .background(
                reduceTransparency
                    ? AnyShapeStyle(Color(nsColor: .windowBackgroundColor))
                    : AnyShapeStyle(.thinMaterial)
            )
        }
    }

    private var compactKeycapHintStrip: some View {
        HStack(spacing: 6) {
            Text("Tab 切档 · ⌘D 对比 · ⇧↩ 复制 · Esc 取消")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 4)
            Button("不再提示") {
                model.dismissCompactKeycapHint()
            }
            .buttonStyle(.plain)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(RefineTheme.accent)
            .accessibilityIdentifier("refine.panel.dismissKeycapHint")
            .accessibilityLabel("不再提示快捷键")
            .accessibilityHint("关闭底部快捷键引导条")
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
                    title: compactDiffLabel,
                    isActive: model.diffMode != .clean,
                    helpText: "切换对比模式：\(model.diffMode.title) (⌘D)"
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
            errorRecoveryBanner(PanelErrorRecoveryResolver.resolveNoProvider())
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
                        if model.isRichSession, let doc = model.activeRichDocument {
                            compactRichBody(doc)
                                .accessibilityIdentifier("refine.panel.body")
                        } else {
                            candidateBodyText(for: model.selectedTab)
                                .accessibilityIdentifier("refine.panel.body")
                        }
                    }
                    if model.hasMissingPlaceholdersForSelectedStyle {
                        GlassNoticeBanner(
                            "部分脱敏标记未完整保留，已阻止自动还原。可选择「以脱敏形式复制」或重试。",
                            tone: .warning,
                            icon: "exclamationmark.triangle"
                        )
                    }
                    if let recovery = model.activeErrorRecovery {
                        errorRecoveryBanner(recovery)
                    } else if let message = model.message, !message.isEmpty {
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

    @ViewBuilder
    private func errorRecoveryBanner(_ recovery: PanelErrorRecovery) -> some View {
        let bannerTone: GlassStatusTone = recovery.tone == .negative ? .negative : .warning
        let iconName: String = switch recovery.kind {
        case .networkOrTimeout: "wifi.exclamationmark"
        case .rateLimitOrQuota: "speedometer"
        case .authOrMissingConfig: "key.slash"
        case .selectionDrift: "doc.on.clipboard"
        }
        GlassNoticeBanner(recovery.message, tone: bannerTone, icon: iconName) {
            Button(recovery.actionTitle) {
                switch recovery.action {
                case .retryCurrentStyle:
                    model.retrySelectedStyle()
                case .switchToFallbackModel(let providerID, _):
                    model.switchToFallbackModelAndRetry(providerID: providerID)
                case .openModelSettings:
                    onNeedsKeyWindow()
                    onOpenSettings()
                case .copyResultOnly:
                    model.copySelectedResultKeepingPanelOpen()
                }
            }
            .buttonStyle(.glass)
            .controlSize(.mini)
            .accessibilityIdentifier("refine.panel.errorRecoveryAction")
        }
        .accessibilityIdentifier("refine.panel.errorRecovery")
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

                        if let recovery = model.activeErrorRecovery {
                            errorRecoveryBanner(recovery)
                        } else if let message = model.message, !message.isEmpty {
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
                if model.isRichSession, tab.status == .completed {
                    expandedRichPreviewSection(tab: tab)
                } else {
                    candidateBodyText(for: tab, font: RefineTheme.Font.candidateBody)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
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

    // MARK: - Rich Text Preview, Diff & Inline Edit

    private func compactRichBody(_ doc: RichDocumentIR) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if model.diffMode != .clean, !model.activeRichDiffSegments.isEmpty {
                RichDiffReadout(segments: model.activeRichDiffSegments, mode: model.diffMode)
            } else {
                Text(doc.plainTextSummary)
                    .font(RefineTheme.Font.candidateBody)
                    .foregroundStyle(.primary)
                    .lineLimit(3)
                    .lineSpacing(3)
            }

            if !doc.allAttachments.isEmpty || !doc.allLinks.isEmpty {
                HStack(spacing: 6) {
                    ForEach(doc.allAttachments, id: \.id) { anchor in
                        richLockedPill(
                            icon: anchor.kind == .image ? "photo" : "paperclip",
                            label: anchor.previewLabel
                        )
                    }
                    ForEach(doc.allLinks, id: \.id) { link in
                        richLockedPill(
                            icon: "link",
                            label: link.visibleText.isEmpty ? link.id : link.visibleText
                        )
                    }
                }
            }
        }
    }

    private func richLockedPill(icon: String, label: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 10))
            Text(label)
                .font(RefineTheme.Font.hint)
                .lineLimit(1)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(
            Capsule(style: .continuous)
                .fill(
                    reduceTransparency
                        ? AnyShapeStyle(Color(nsColor: .windowBackgroundColor))
                        : AnyShapeStyle(.thinMaterial)
                )
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(RefineTheme.stroke(reduceTransparency: reduceTransparency), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func expandedRichPreviewSection(tab: StyleTabSession) -> some View {
        if case let .invalid(violations) = model.activeRichIntegrityResult {
            VStack(alignment: .leading, spacing: 8) {
                GlassNoticeBanner(
                    "完整性校验未通过（" + violations.map(\.userDescription).joined(separator: "；") + "）",
                    tone: .warning,
                    icon: "exclamationmark.triangle"
                ) {
                    HStack(spacing: 6) {
                        Button("仅复制纯文本") {
                            model.adopt(tab.id, copyOnly: true)
                        }
                        .buttonStyle(.glass)
                        .controlSize(.mini)
                    }
                }
                Text(tab.text)
                    .font(RefineTheme.Font.candidateBody)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        } else if let doc = model.activeRichDocument, let rich = model.richSession {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    ForEach(RichPreviewDisplayMode.allCases, id: \.self) { mode in
                        RefineIconChip(
                            title: mode.title,
                            isActive: !rich.isInlineEditing && rich.previewMode == mode
                        ) {
                            model.setRichInlineEditing(false)
                            model.setRichPreviewMode(mode)
                        }
                    }

                    RefineIconChip(
                        title: "微调",
                        isActive: rich.isInlineEditing
                    ) {
                        model.setRichInlineEditing(!rich.isInlineEditing)
                    }
                    Spacer()
                }

                if rich.isInlineEditing {
                    richInlineEditor(doc)
                } else if rich.previewMode == .diff {
                    RichDiffReadout(segments: model.activeRichDiffSegments, mode: model.diffMode)
                } else {
                    richFormattedPreview(doc)
                }
            }
        } else {
            candidateBodyText(for: tab, font: RefineTheme.Font.candidateBody)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func richFormattedPreview(_ doc: RichDocumentIR) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(doc.blocks.enumerated()), id: \.offset) { _, block in
                richBlockView(block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func richBlockView(_ block: RichBlock) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            let textSpans = block.spans.filter {
                if case .attachment = $0 { return false }
                return true
            }
            if !textSpans.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    switch block {
                    case .unorderedListItem:
                        Text("•").foregroundStyle(.secondary)
                    case let .orderedListItem(index, _, _):
                        Text("\(index).").foregroundStyle(.secondary)
                    case .blockquote:
                        Rectangle()
                            .fill(RefineTheme.accent.opacity(0.6))
                            .frame(width: 2)
                    case .paragraph, .heading:
                        EmptyView()
                    }
                    richAttributedText(from: textSpans, block: block)
                        .textSelection(.enabled)
                }
            }

            ForEach(attachments(in: block.spans), id: \.id) { anchor in
                if anchor.kind == .image,
                   let data = model.richAttachmentThumbnailData(for: anchor.id),
                   let nsImage = NSImage(data: data) {
                    Button {
                        model.openRichAttachmentZoom(anchor.id)
                    } label: {
                        Image(nsImage: nsImage)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(maxHeight: 120)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(RefineTheme.stroke(reduceTransparency: reduceTransparency), lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                    .help("点击放大查看原图")
                } else {
                    richLockedPill(icon: "paperclip", label: anchor.previewLabel)
                }
            }
        }
    }

    private func richAttributedText(from spans: [RichSpan], block: RichBlock) -> Text {
        var result = Text("")
        for span in spans {
            switch span {
            case let .text(str, styles):
                var t = Text(str)
                if styles.contains(.bold) { t = t.bold() }
                if styles.contains(.italic) { t = t.italic() }
                if styles.contains(.strikethrough) { t = t.strikethrough() }
                if styles.contains(.inlineCode) { t = t.font(.system(.body, design: .monospaced)) }
                result = result + t
            case let .link(node):
                result = result + Text(node.visibleText)
                    .foregroundStyle(RefineTheme.accent)
                    .underline()
            case .attachment:
                break
            }
        }
        if case let .heading(level, _) = block {
            let size: CGFloat = level == 1 ? 16 : (level == 2 ? 15 : 14)
            return result.font(.system(size: size, weight: .semibold)).foregroundStyle(.primary)
        }
        return result.font(RefineTheme.Font.candidateBody).foregroundStyle(.primary)
    }

    private func richInlineEditor(_ doc: RichDocumentIR) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(doc.blocks.enumerated()), id: \.offset) { idx, block in
                VStack(alignment: .leading, spacing: 4) {
                    let textOnly = block.spans.compactMap { span -> String? in
                        switch span {
                        case let .text(str, _): return str
                        case .link, .attachment: return nil
                        }
                    }.joined()

                    TextField(
                        "编辑段落文字…",
                        text: Binding(
                            get: { textOnly },
                            set: { model.updateRichInlineBlockText(blockIndex: idx, newText: $0) }
                        ),
                        axis: .vertical
                    )
                    .textFieldStyle(.roundedBorder)
                    .font(RefineTheme.Font.candidateBody)

                    let blockAttachments = attachments(in: block.spans)
                    if !blockAttachments.isEmpty {
                        HStack(spacing: 6) {
                            ForEach(blockAttachments, id: \.id) { anchor in
                                HStack(spacing: 4) {
                                    richLockedPill(
                                        icon: anchor.kind == .image ? "photo" : "paperclip",
                                        label: anchor.previewLabel
                                    )
                                    Button {
                                        model.requestDeleteRichAttachment(anchor.id)
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.system(size: 11))
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                    .help("移除受保护附件（需确认）")
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func attachments(in spans: [RichSpan]) -> [RichAttachmentAnchor] {
        var result: [RichAttachmentAnchor] = []
        for span in spans {
            switch span {
            case let .attachment(anchor):
                result.append(anchor)
            case let .link(node):
                result.append(contentsOf: attachments(in: node.children))
            case .text:
                break
            }
        }
        return result
    }
}
