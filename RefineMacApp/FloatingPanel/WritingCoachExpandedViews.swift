import SwiftUI
import RefineCore

struct InteractiveHunkDiffView: View {
    @Bindable var model: PolishPanelModel
    var styleID: String
    var hunks: [DiffHunk]

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var activePopoverHunkID: String?

    var body: some View {
        let interactiveHunks = hunks.filter(\.isInteractive)
        VStack(alignment: .leading, spacing: 8) {
            Text(HunkRecomposer.recompose(hunks: hunks))
                .font(RefineTheme.Font.candidateBody)
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)

            if !interactiveHunks.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(interactiveHunks) { hunk in
                            hunkChip(hunk)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    @ViewBuilder
    private func hunkChip(_ hunk: DiffHunk) -> some View {
        let isRejected = hunk.decision == .rejected
        let displayLabel: String = {
            if isRejected {
                return hunk.originalText.isEmpty ? "保留" : "原文: \(hunk.originalText)"
            }
            if hunk.polishedText.isEmpty {
                return "删: \(hunk.originalText)"
            }
            if hunk.originalText.isEmpty {
                return "+\(hunk.polishedText)"
            }
            return "\(hunk.originalText) → \(hunk.polishedText)"
        }()

        Button {
            model.toggleHunkDecision(styleID: styleID, hunkID: hunk.id)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: isRejected ? "arrow.uturn.backward.circle" : "checkmark.circle.fill")
                    .font(.system(size: 10, weight: .semibold))
                Text(displayLabel)
                    .font(.caption)
                    .lineLimit(1)
                if let badge = hunk.reasonBadge {
                    Text("· \(badge.labelZh)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: RefineTheme.Radius.control, style: .continuous)
                    .fill(
                        isRejected
                            ? RefineTheme.controlFill(reduceTransparency: reduceTransparency)
                            : RefineTheme.accent.opacity(0.14)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: RefineTheme.Radius.control, style: .continuous)
                    .strokeBorder(
                        isRejected
                            ? RefineTheme.stroke(reduceTransparency: reduceTransparency)
                            : RefineTheme.accent.opacity(0.45),
                        lineWidth: 0.75
                    )
            )
        }
        .buttonStyle(.plain)
        .help(hunk.reasonBadge.map { "\($0.labelZh)：点击切换保留原文或采纳修改" } ?? "点击切换保留原文或采纳修改")
        .accessibilityLabel(isRejected ? "已保留原文 \(hunk.originalText)" : "已采纳修改 \(hunk.polishedText)")
        .accessibilityHint("点击切换采纳或保留原文；右键可加入个人术语白名单或查看近义替换")
        .contextMenu {
            Button(isRejected ? "采纳修改" : "保留原文（拒绝此修改）") {
                model.toggleHunkDecision(styleID: styleID, hunkID: hunk.id)
            }
            if !hunk.originalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button("不再改写这个词「\(hunk.originalText)」") {
                    model.addProtectedTermFromHunk(hunk.originalText)
                }
            }
            if !hunk.polishedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button("查看近义替换候选…") {
                    activePopoverHunkID = hunk.id
                    model.requestInlineAlternatives(styleID: styleID, hunkID: hunk.id)
                }
            }
        }
        .popover(isPresented: Binding(
            get: { activePopoverHunkID == hunk.id },
            set: { if !$0 { activePopoverHunkID = nil } }
        )) {
            alternativesPopover(hunk: hunk)
        }
    }

    private func alternativesPopover(hunk: DiffHunk) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("原地近义替换")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            if model.isLoadingCoachAssist && hunk.alternatives.isEmpty {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("正在生成候选…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else if hunk.alternatives.isEmpty {
                Text("暂无更多替换建议")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(hunk.alternatives) { alt in
                    Button {
                        model.applyInlineAlternative(styleID: styleID, hunkID: hunk.id, alternative: alt)
                        activePopoverHunkID = nil
                    } label: {
                        HStack {
                            Text(alt.text)
                                .font(.callout)
                                .foregroundStyle(.primary)
                            Spacer()
                            GlassStatusBadge(text: alt.toneTagZh, tone: .neutral)
                        }
                        .frame(minWidth: 180)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                }
            }
        }
        .padding(12)
        .background(
            reduceTransparency
                ? AnyShapeStyle(Color(nsColor: .windowBackgroundColor))
                : AnyShapeStyle(.thinMaterial)
        )
    }
}

struct WritingCoachControlsView: View {
    @Bindable var model: PolishPanelModel
    var styleID: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                RefineSegmentedControl(
                    selection: model.preferences.rewriteIntensity,
                    options: RewriteIntensity.allCases.map { .init(value: $0, label: $0.shortTitleZh) },
                    onSelect: { intensity in
                        model.setRewriteIntensity(intensity)
                    }
                )
                .accessibilityLabel("改动力度")

                Spacer(minLength: 4)

                ForEach(RefinementChip.allCases, id: \.self) { chip in
                    Button(chip.titleZh) {
                        model.applyRefinementChip(chip)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.mini)
                    .disabled(model.isLoadingCoachAssist)
                    .accessibilityLabel("微调：\(chip.titleZh)")
                }

                Button {
                    model.requestBackTranslation()
                } label: {
                    Label("回译核意", systemImage: "arrow.left.arrow.right")
                }
                .buttonStyle(.glass)
                .controlSize(.mini)
                .disabled(model.isLoadingCoachAssist)
                .accessibilityLabel("回译核对原意")
            }

            if let notice = model.coachNotice {
                GlassNoticeBanner(notice, tone: .neutral, icon: "sparkles")
            }

            if let error = model.backTranslationError {
                GlassNoticeBanner(error, tone: .negative, icon: "exclamationmark.triangle")
            }

            if let back = model.backTranslationByStyleID[styleID] {
                GlassCard {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            GlassStatusBadge(text: "回译核意", tone: back.hasSignificantToneShift ? .warning : .positive)
                            if let shift = back.toneShiftNoteZh, !shift.isEmpty {
                                Text(shift)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Text(back.chineseLiteral)
                            .font(.caption)
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }
}
