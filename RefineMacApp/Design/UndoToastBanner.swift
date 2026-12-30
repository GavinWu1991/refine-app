import SwiftUI

/// Bottom 5-second inline toast banner for reversible history and review actions.
struct UndoToastBanner: View {
    var message: String
    var onUndo: () -> Void
    var onDismiss: () -> Void

    var body: some View {
        GlassNoticeBanner(message, tone: .neutral, icon: "arrow.uturn.backward.circle") {
            HStack(spacing: 6) {
                Button("撤销", action: onUndo)
                    .buttonStyle(.glass)
                    .controlSize(.small)
                    .accessibilityLabel("撤销操作")
                    .accessibilityHint("恢复刚才移除或隐藏的条目")

                Button {
                    onDismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.glass)
                .controlSize(.small)
                .accessibilityLabel("关闭提示")
            }
        }
        .frame(maxWidth: 460)
        .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
    }
}
