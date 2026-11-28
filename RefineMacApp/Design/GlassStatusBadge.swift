import SwiftUI

enum GlassStatusTone: Equatable {
    case positive
    case negative
    case warning
    case neutral
}

/// Contrast-compliant status pill shared across Settings, FloatingPanel, and History views.
/// Uses semantic translucent washes with `.primary` text so legibility holds over glass and opaque fallbacks.
struct GlassStatusBadge: View {
    var text: String
    var tone: GlassStatusTone = .neutral
    var isBusy: Bool = false
    var monospaced: Bool = false

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        HStack(spacing: 5) {
            if isBusy {
                ProgressView()
                    .controlSize(.mini)
            }
            Text(text)
                .font(monospaced ? .caption.monospaced() : .caption)
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background {
            RoundedRectangle(cornerRadius: GlassMetrics.badgeRadius, style: .continuous)
                .fill(washColor)
        }
        .overlay {
            RoundedRectangle(cornerRadius: GlassMetrics.badgeRadius, style: .continuous)
                .strokeBorder(
                    GlassMetrics.strokeColor(reduceTransparency: reduceTransparency),
                    lineWidth: GlassMetrics.strokeWidth
                )
        }
    }

    private var washColor: Color {
        let opacity = GlassMetrics.washOpacity(reduceTransparency: reduceTransparency)
        switch tone {
        case .positive: return Color.green.opacity(opacity)
        case .negative: return Color.red.opacity(opacity)
        case .warning: return Color.orange.opacity(opacity)
        case .neutral: return GlassMetrics.subtleWashColor(reduceTransparency: reduceTransparency)
        }
    }
}
