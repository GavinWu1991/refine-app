import SwiftUI

/// Inline feedback, warning, or error banner aligned with the frosted-glass contrast palette.
struct GlassNoticeBanner<Actions: View>: View {
    var text: String
    var tone: GlassStatusTone = .neutral
    var icon: String?
    @ViewBuilder var actions: Actions

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    init(
        _ text: String,
        tone: GlassStatusTone = .neutral,
        icon: String? = nil,
        @ViewBuilder actions: () -> Actions
    ) {
        self.text = text
        self.tone = tone
        self.icon = icon
        self.actions = actions()
    }

    var body: some View {
        HStack(alignment: .center, spacing: GlassMetrics.controlSpacing) {
            if let icon {
                Image(systemName: icon)
                    .font(.callout)
                    .foregroundStyle(.primary)
            }
            Text(text)
                .font(.callout)
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
            actions
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background {
            RoundedRectangle(cornerRadius: GlassMetrics.controlRadius, style: .continuous)
                .fill(fillColor)
        }
        .overlay {
            RoundedRectangle(cornerRadius: GlassMetrics.controlRadius, style: .continuous)
                .strokeBorder(
                    GlassMetrics.strokeColor(reduceTransparency: reduceTransparency),
                    lineWidth: GlassMetrics.strokeWidth
                )
        }
    }

    private var fillColor: Color {
        let opacity = GlassMetrics.washOpacity(reduceTransparency: reduceTransparency)
        switch tone {
        case .positive: return Color.green.opacity(opacity)
        case .negative: return Color.red.opacity(opacity)
        case .warning: return Color.orange.opacity(opacity)
        case .neutral: return GlassMetrics.subtleWashColor(reduceTransparency: reduceTransparency)
        }
    }
}

extension GlassNoticeBanner where Actions == EmptyView {
    init(_ text: String, tone: GlassStatusTone = .neutral, icon: String? = nil) {
        self.init(text, tone: tone, icon: icon) {
            EmptyView()
        }
    }
}
