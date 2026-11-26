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
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(card.tone.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text("⌘\(shortcutNumber)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                    Spacer()
                    statusLabel
                }
                bodyText
                    .frame(maxWidth: .infinity, minHeight: 56, alignment: .topLeading)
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
            Label {
                Text("这些片段没有原样保留：" + card.missingSpans.map(\.text).joined(separator: "、"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } icon: {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
            }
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
    private var statusLabel: some View {
        switch card.status {
        case .queued:
            Text("等待中")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .streaming:
            HStack(spacing: 4) {
                ProgressView().controlSize(.small)
                Text("生成中")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .completed:
            if card.truncated && card.diff?.isUnchanged == true {
                Text("输出被截断 · 无改动")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if card.truncated {
                Text("输出被截断")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if card.diff?.isUnchanged == true {
                Text("无改动")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("已完成")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .failed:
            Text("失败")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .empty:
            Text("无结果")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .cancelled:
            EmptyView()
        }
    }

    @ViewBuilder
    private var footer: some View {
        switch card.status {
        case .failed(.authRejected):
            HStack {
                Label(failureMessage(.authRejected), systemImage: "exclamationmark.circle")
                    .font(.callout)
                    .foregroundStyle(.primary)
                Spacer()
                Button("打开设置", action: onOpenSettings)
                    .buttonStyle(.glass)
                Button("重试", action: onRetry)
                    .buttonStyle(.glass)
            }
        case .failed(let failure):
            HStack {
                Label(failureMessage(failure), systemImage: "exclamationmark.circle")
                    .font(.callout)
                    .foregroundStyle(.primary)
                Spacer()
                Button("重试", action: onRetry)
                    .buttonStyle(.glass)
            }
        case .empty:
            HStack {
                Spacer()
                Button("重试", action: onRetry)
                    .buttonStyle(.glass)
            }
        case .completed:
            HStack {
                Spacer()
                if origin == .selection {
                    Button("替换 ⌘\(shortcutNumber)") { onAdopt(false) }
                        .buttonStyle(.glass)
                    Button("仅复制") { onAdopt(true) }
                        .buttonStyle(.glass)
                } else {
                    Button("复制 ⌘\(shortcutNumber)") { onAdopt(true) }
                        .buttonStyle(.glass)
                }
            }
        case .queued, .streaming, .cancelled:
            EmptyView()
        }
    }
}
