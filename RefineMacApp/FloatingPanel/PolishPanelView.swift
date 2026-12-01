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
        }
        .onKeyPress(.escape) {
            onClose()
            return .handled
        }
    }

    // MARK: - Compact Candidate Bar (Single-Row Chrome + Body)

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
            RefineTonePillBar(selected: model.selectedTone) { tone in
                model.selectTone(tone)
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
                    helpText: "展开原文与三档对比 (⌘E)"
                ) {
                    model.toggleExpanded()
                }

                if model.phase == .running {
                    RefineAdoptChip(title: model.primaryActionTitle, keycap: "↩") {
                        model.performPrimaryAction()
                    }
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
            RefineTonePillBar(selected: model.selectedTone) { tone in
                model.selectTone(tone)
            }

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

                RefineIconChip(
                    systemImage: model.isExpanded
                        ? "arrow.down.right.and.arrow.up.left"
                        : "arrow.up.left.and.arrow.down.right",
                    isActive: model.isExpanded,
                    helpText: model.isExpanded ? "收起候选框 (⌘E)" : "展开原文与三档对比 (⌘E)"
                ) {
                    model.toggleExpanded()
                }

                if model.isExpanded {
                    RefineIconChip(
                        systemImage: "slider.horizontal.3",
                        helpText: "打开设置"
                    ) {
                        onNeedsKeyWindow()
                        onOpenSettings()
                    }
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
            HStack(spacing: 8) {
                Text("还没有可用的大模型配置。")
                    .font(RefineTheme.Font.candidateBody)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Button("打开设置") {
                    onNeedsKeyWindow()
                    onOpenSettings()
                }
                .buttonStyle(.glass)
                .controlSize(.small)
            }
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
                    if model.hasMissingPlaceholdersForSelectedTone {
                        GlassNoticeBanner(
                            "部分脱敏标记未完整保留，已阻止自动还原。可选择「以脱敏形式复制」或重试。",
                            tone: .warning,
                            icon: "exclamationmark.triangle"
                        )
                    }
                    candidateBodyText(for: model.selectedCard)
                    if model.hasRedactions && model.selectedCard.isAdoptable {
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
                    }
                    if !model.selectedCard.missingSpans.isEmpty {
                        Text("未原样保留：" + model.selectedCard.missingSpans.map(\.text).joined(separator: "、"))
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

    // MARK: - Expanded / Draft View (Mockup Scene 1 Expanded)

    private var expandedView: some View {
        VStack(alignment: .leading, spacing: 0) {
            topChromeBar
                .padding(.horizontal, 12)
                .padding(.vertical, 8)

            RefineHairline(opacity: GlassMetrics.separatorOpacity)

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    expandedSourceSection

                    if !model.accessibilityTrusted {
                        accessibilityNoticeBanner
                    }

                    if let message = model.message, !message.isEmpty {
                        Text(message)
                            .font(RefineTheme.Font.hint)
                            .foregroundStyle(.secondary)
                    }

                    if model.phase == .noProvider {
                        HStack(spacing: 8) {
                            Text("还没有可用的大模型配置。")
                                .font(RefineTheme.Font.rowDesc)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("打开设置") {
                                onNeedsKeyWindow()
                                onOpenSettings()
                            }
                            .buttonStyle(.glass)
                            .controlSize(.small)
                        }
                    } else if model.phase == .running {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(Array(model.cards.enumerated()), id: \.element.id) { index, card in
                                expandedToneCard(card: card, shortcutNumber: index + 1)
                            }
                        }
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

                Spacer(minLength: 4)

                if model.origin == .draft && !model.isPartialPreview {
                    let canCopyNow = model.phase == .running && model.selectedCard.isAdoptable
                    RefineAdoptChip(title: canCopyNow ? "复制" : "润色", keycap: "⌘↩") {
                        onNeedsKeyWindow()
                        model.handleDraftCommandReturn()
                    }
                } else if model.phase == .running {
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
                            Text("输入要润色的英文…")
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

    private func expandedToneCard(card: ToneCard, shortcutNumber: Int) -> some View {
        let isSelected = model.selectedTone == card.tone
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(card.tone.title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(isSelected ? RefineTheme.accent : .secondary)
                RefineKeycap(text: "⌘\(shortcutNumber)")
                Spacer()
                if card.truncated {
                    RefinePillTag(text: "已截断", style: .neutral)
                }
            }

            candidateBodyText(for: card, font: RefineTheme.Font.expandedToneText)

            if !model.missingPlaceholders(for: card.tone).isEmpty {
                GlassNoticeBanner(
                    "部分脱敏标记未完整保留，已阻止自动还原。",
                    tone: .warning,
                    icon: "exclamationmark.triangle"
                )
            }

            if !card.missingSpans.isEmpty {
                Text("未原样保留：" + card.missingSpans.map(\.text).joined(separator: "、"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isSelected
                      ? RefineTheme.accentSoft(reduceTransparency: reduceTransparency)
                      : RefineTheme.controlFill(reduceTransparency: reduceTransparency))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    isSelected
                        ? RefineTheme.accentBorder(reduceTransparency: reduceTransparency)
                        : RefineTheme.stroke(reduceTransparency: reduceTransparency),
                    lineWidth: 1
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onTapGesture {
            model.selectTone(card.tone)
        }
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

    // MARK: - Shared Candidate Text

    @ViewBuilder
    private func candidateBodyText(for card: ToneCard, font: SwiftUI.Font = RefineTheme.Font.candidateBody) -> some View {
        let visibleText = model.displayText(for: card)
        switch card.status {
        case .completed:
            if let diff = card.diff {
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
        case .queued:
            if model.isStreamActive(for: card.tone) {
                HStack(spacing: 6) {
                    Text("生成中")
                        .font(font)
                        .foregroundStyle(.secondary)
                    RoundedRectangle(cornerRadius: 1, style: .continuous)
                        .fill(RefineTheme.accent)
                        .frame(width: 2, height: 14)
                }
            } else {
                Text("未生成")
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
                    model.retry(card.tone)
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
                    model.retry(card.tone)
                }
                .buttonStyle(.glass)
                .controlSize(.mini)
            }
        case .cancelled:
            Text("已取消")
                .font(RefineTheme.Font.hint)
                .foregroundStyle(.secondary)
        }
    }
}
