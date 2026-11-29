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

    var body: some View {
        Group {
            if model.isExpanded {
                expandedView
            } else {
                compactView
            }
        }
        .background(.clear)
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

    // MARK: - Compact Candidate View

    private var compactView: some View {
        VStack(alignment: .leading, spacing: 0) {
            compactTopBar
                .padding(.horizontal, 12)
                .padding(.vertical, 7)

            hairlineDivider

            compactBody
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            hairlineDivider

            compactFooter
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var compactTopBar: some View {
        HStack(spacing: 4) {
            toneCapsules

            Spacer(minLength: 6)

            diffModeButton
            expandToggleButton

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)
            .help("关闭 (Esc)")
        }
    }

    private var toneCapsules: some View {
        HStack(spacing: 4) {
            ForEach(Array(TonePreset.allCases.enumerated()), id: \.element.id) { index, tone in
                let isSelected = model.selectedTone == tone
                Button {
                    if reduceMotion {
                        model.selectTone(tone)
                    } else {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            model.selectTone(tone)
                        }
                    }
                } label: {
                    Text(tone.title)
                        .font(.caption.weight(isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? .primary : .secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background {
                            if isSelected {
                                Capsule()
                                    .fill(GlassMetrics.indigo.opacity(reduceTransparency ? 0.24 : 0.16))
                            }
                        }
                        .overlay {
                            if isSelected {
                                Capsule()
                                    .strokeBorder(GlassMetrics.indigo.opacity(0.45), lineWidth: 0.5)
                            }
                        }
                }
                .buttonStyle(.plain)
                .help("\(tone.title) (⌘\(index + 1))")
            }
        }
    }

    private var diffModeButton: some View {
        Button {
            model.cycleDiffMode()
        } label: {
            Text(model.diffMode.title)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2.5)
                .background(
                    Capsule()
                        .fill(GlassMetrics.subtleWashColor(reduceTransparency: reduceTransparency))
                )
        }
        .buttonStyle(.plain)
        .help("切换对比方式 (⌘D)")
    }

    private var expandToggleButton: some View {
        Button {
            model.toggleExpanded()
        } label: {
            Image(systemName: model.isExpanded ? "rectangle.compress.vertical" : "rectangle.expand.vertical")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(width: 20, height: 20)
        }
        .buttonStyle(.plain)
        .help(model.isExpanded ? "收起 (⌘E)" : "展开原文与三档 (⌘E)")
    }

    @ViewBuilder
    private var compactBody: some View {
        switch model.phase {
        case .noProvider:
            HStack(spacing: 8) {
                Text("还没有可用的大模型配置。")
                    .font(.system(size: GlassMetrics.candidateBodySize))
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
                .font(.system(size: GlassMetrics.candidateBodySize))
                .foregroundStyle(.secondary)
        case .idle:
            Text("准备中…")
                .font(.system(size: GlassMetrics.candidateBodySize))
                .foregroundStyle(.secondary)
        case .running:
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    candidateBodyText(for: model.selectedCard)
                    if let message = model.message, !message.isEmpty {
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if !model.selectedCard.missingSpans.isEmpty {
                        Text("未原样保留：" + model.selectedCard.missingSpans.map(\.text).joined(separator: "、"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.automatic)
            .scrollContentBackground(.hidden)
        }
    }

    private var compactFooter: some View {
        HStack(spacing: 8) {
            if !model.accessibilityTrusted {
                Button("辅助功能") {
                    AccessibilityPermission.request()
                }
                .buttonStyle(.plain)
                .font(.caption2)
                .foregroundStyle(.secondary)
            }

            keyHint("Tab", label: "换档")
            keyHint("⇧↩", label: model.secondaryActionTitle)
            keyHint("Esc", label: "取消")

            Spacer(minLength: 6)

            if model.phase == .running {
                primaryActionButton
            }
        }
    }

    private var primaryActionButton: some View {
        Button {
            model.performPrimaryAction()
        } label: {
            HStack(spacing: 4) {
                Text(model.primaryActionTitle)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                Text("↩")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: GlassMetrics.keycapRadius, style: .continuous)
                    .fill(GlassMetrics.primaryActionBackground(reduceTransparency: reduceTransparency))
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Expanded / Draft View

    private var expandedView: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                toneCapsules
                Spacer(minLength: 6)
                diffModeButton
                expandToggleButton
                Button {
                    onNeedsKeyWindow()
                    onOpenSettings()
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .help("打开设置")

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .help("关闭 (Esc)")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)

            hairlineDivider

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    expandedSourceSection

                    if let message = model.message, !message.isEmpty {
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if model.phase == .noProvider {
                        HStack {
                            Text("还没有可用的大模型配置。")
                                .font(.caption)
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
                                expandedToneRow(card: card, shortcutNumber: index + 1)
                            }
                        }
                    }
                }
                .padding(14)
            }
            .scrollContentBackground(.hidden)

            hairlineDivider

            HStack(spacing: 8) {
                if model.origin == .selection {
                    keyHint("⌘E", label: "收起")
                    keyHint("⇧↩", label: model.secondaryActionTitle)
                } else {
                    keyHint("⌘D", label: model.diffMode.title)
                }
                keyHint("Esc", label: "关闭")

                Spacer(minLength: 6)

                if model.origin == .draft && !model.isPartialPreview {
                    let canCopyNow = model.phase == .running && model.selectedCard.isAdoptable
                    Button {
                        onNeedsKeyWindow()
                        model.handleDraftCommandReturn()
                    } label: {
                        HStack(spacing: 4) {
                            Text(canCopyNow ? "复制" : "润色")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.primary)
                            Text("⌘↩")
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 3.5)
                        .background(
                            RoundedRectangle(cornerRadius: GlassMetrics.keycapRadius, style: .continuous)
                                .fill(GlassMetrics.primaryActionBackground(reduceTransparency: reduceTransparency))
                        )
                    }
                    .buttonStyle(.plain)
                } else if model.phase == .running {
                    primaryActionButton
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private var expandedSourceSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(model.origin == .draft ? "草稿" : "原文")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(model.sourceText.count) 字符")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            if model.origin == .draft {
                TextEditor(text: $model.sourceText)
                    .font(.system(size: GlassMetrics.candidateBodySize))
                    .foregroundStyle(.primary)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 64, maxHeight: 110)
                    .padding(8)
                    .background(
                        RoundedRectangle(cornerRadius: GlassMetrics.controlRadius, style: .continuous)
                            .fill(GlassMetrics.subtleWashColor(reduceTransparency: reduceTransparency))
                    )
                    .overlay(alignment: .topLeading) {
                        if model.sourceText.isEmpty {
                            Text("输入要润色的英文…")
                                .font(.system(size: GlassMetrics.candidateBodySize))
                                .foregroundStyle(.secondary)
                                .padding(.top, 12)
                                .padding(.leading, 13)
                                .allowsHitTesting(false)
                        }
                    }
            } else {
                Text(model.sourceText)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(
                        RoundedRectangle(cornerRadius: GlassMetrics.controlRadius, style: .continuous)
                            .fill(GlassMetrics.subtleWashColor(reduceTransparency: reduceTransparency))
                    )
            }
        }
    }

    private func expandedToneRow(card: ToneCard, shortcutNumber: Int) -> some View {
        let isSelected = model.selectedTone == card.tone
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(card.tone.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                Text("⌘\(shortcutNumber)")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                Spacer()
                if card.truncated {
                    Text("已截断")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            candidateBodyText(for: card)
            if !card.missingSpans.isEmpty {
                Text("未原样保留：" + card.missingSpans.map(\.text).joined(separator: "、"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: GlassMetrics.controlRadius, style: .continuous)
                .fill(isSelected
                      ? GlassMetrics.indigo.opacity(reduceTransparency ? 0.14 : 0.08)
                      : GlassMetrics.subtleWashColor(reduceTransparency: reduceTransparency))
        )
        .overlay(alignment: .leading) {
            if isSelected {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(GlassMetrics.indigo)
                    .frame(width: 3)
                    .padding(.vertical, 6)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            model.selectTone(card.tone)
        }
    }

    // MARK: - Shared Helpers

    @ViewBuilder
    private func candidateBodyText(for card: ToneCard) -> some View {
        switch card.status {
        case .completed:
            if let diff = card.diff {
                DiffReadout(diff: diff, fallback: card.text, mode: model.diffMode)
                    .font(.system(size: GlassMetrics.candidateBodySize))
            } else {
                Text(card.text)
                    .font(.system(size: GlassMetrics.candidateBodySize))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
            }
        case .streaming:
            HStack(alignment: .bottom, spacing: 2) {
                Text(card.text.isEmpty ? " " : card.text)
                    .font(.system(size: GlassMetrics.candidateBodySize))
                    .foregroundStyle(.primary)
                Rectangle()
                    .fill(GlassMetrics.indigo)
                    .frame(width: 1.5, height: 15)
            }
        case .queued:
            if model.isStreamActive(for: card.tone) {
                HStack(spacing: 6) {
                    Text("生成中")
                        .font(.system(size: GlassMetrics.candidateBodySize))
                        .foregroundStyle(.secondary)
                    Rectangle()
                        .fill(GlassMetrics.indigo)
                        .frame(width: 1.5, height: 14)
                }
            } else {
                Text("未生成")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .failed(let failure):
            HStack(spacing: 8) {
                Text(failureMessage(failure))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Button("重试") {
                    model.retry(card.tone)
                }
                .buttonStyle(.glass)
                .controlSize(.mini)
            }
        case .empty:
            HStack(spacing: 8) {
                Text("没有得到结果。")
                    .font(.caption)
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
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var hairlineDivider: some View {
        Rectangle()
            .fill(GlassMetrics.separatorColor)
            .frame(height: 0.5)
    }

    private func keyHint(_ key: String, label: String) -> some View {
        HStack(spacing: 4) {
            Text(key)
                .font(.caption2.monospaced())
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
                .padding(.vertical, 1.5)
                .background(
                    RoundedRectangle(cornerRadius: GlassMetrics.keycapRadius, style: .continuous)
                        .fill(GlassMetrics.subtleWashColor(reduceTransparency: reduceTransparency))
                )
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}
