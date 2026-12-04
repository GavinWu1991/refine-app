import SwiftUI
import RefineCore

/// One tone's card: header with the ⌘n hint, streamed text, and the failure / retry row.
struct ToneCardView: View {
    var card: ToneCard
    var shortcutNumber: Int
    var origin: PolishSessionOrigin
    var onRetry: () -> Void
    var onOpenSettings: () -> Void
    /// `copyOnly` is `true` for the 「仅复制」 button.
    var onAdopt: (_ copyOnly: Bool) -> Void

    var body: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: GlassMetrics.controlSpacing) {
                HStack(spacing: 6) {
                    Text(card.tone.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    GlassStatusBadge(text: "⌘\(shortcutNumber)", tone: .neutral, monospaced: true)
                    Spacer()
                    statusBadge
                }
                Divider()
                bodyText
                    .frame(maxWidth: .infinity, minHeight: 52, alignment: .topLeading)
                missingWarning
                footer
            }
        }
    }

    @ViewBuilder
    private var bodyText: some View {
        if card.status == .completed, let diff = card.diff {
            DiffReadout(diff: diff, fallback: card.text)
        } else if card.status == .empty || card.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Text(placeholder)
                .font(.body)
                .foregroundStyle(.secondary)
        } else if card.text == SkipStreamGate.sentinel {
            Text("表达已很地道，无需改写")
                .font(.body)
                .foregroundStyle(.secondary)
        } else {
            Text(card.text)
                .font(.body)
                .foregroundStyle(.primary)
                .textSelection(.enabled)
        }
    }

    /// Protected spans the rewrite dropped. Shown as a warning only; nothing is added back automatically.
    @ViewBuilder
    private var missingWarning: some View {
        if !card.missingSpans.isEmpty {
            GlassNoticeBanner(
                "这些片段没有原样保留：" + card.missingSpans.map(\.text).joined(separator: "、"),
                tone: .warning,
                icon: "exclamationmark.triangle"
            )
        }
    }

    private var placeholder: String {
        switch card.status {
        case .queued: "等待中…"
        case .streaming: "生成中…"
        case .cancelled: "已取消。"
        case .empty: "没有得到结果。"
        case .failed, .completed: ""
        }
    }

    @ViewBuilder
    private var statusBadge: some View {
        switch card.status {
        case .queued:
            GlassStatusBadge(text: "等待中", tone: .neutral)
        case .streaming:
            GlassStatusBadge(text: "生成中", tone: .neutral, isBusy: true)
        case .completed:
            if card.truncated && card.diff?.isUnchanged == true {
                GlassStatusBadge(text: "输出被截断 · 无改动", tone: .warning)
            } else if card.truncated {
                GlassStatusBadge(text: "输出被截断", tone: .warning)
            } else if card.diff?.isUnchanged == true {
                GlassStatusBadge(text: "无改动", tone: .neutral)
            } else {
                GlassStatusBadge(text: "已完成", tone: .positive)
            }
        case .failed:
            GlassStatusBadge(text: "失败", tone: .negative)
        case .empty:
            GlassStatusBadge(text: "无结果", tone: .warning)
        case .cancelled:
            EmptyView()
        }
    }

    @ViewBuilder
    private var footer: some View {
        switch card.status {
        case .failed(.authRejected):
            GlassNoticeBanner(failureMessage(.authRejected), tone: .negative, icon: "exclamationmark.circle") {
                HStack(spacing: 6) {
                    Button("打开设置", action: onOpenSettings)
                        .buttonStyle(.glass)
                        .controlSize(.small)
                    Button("重试", action: onRetry)
                        .buttonStyle(.glass)
                        .controlSize(.small)
                }
            }
        case .failed(let failure):
            GlassNoticeBanner(failureMessage(failure), tone: .negative, icon: "exclamationmark.circle") {
                Button("重试", action: onRetry)
                    .buttonStyle(.glass)
                    .controlSize(.small)
            }
        case .empty:
            HStack {
                Spacer()
                Button("重试", action: onRetry)
                    .buttonStyle(.glass)
                    .controlSize(.small)
            }
        case .completed:
            HStack(spacing: GlassMetrics.controlSpacing) {
                Spacer()
                if origin == .selection {
                    Button("仅复制") { onAdopt(true) }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                    Button("替换 ⌘\(shortcutNumber)") { onAdopt(false) }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                } else {
                    Button("复制 ⌘\(shortcutNumber)") { onAdopt(true) }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                }
            }
        case .queued, .streaming, .cancelled:
            EmptyView()
        }
    }
}
