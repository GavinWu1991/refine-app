import AppKit
import SwiftUI

struct GlassCard<Content: View>: View {
    var material: NSVisualEffectView.Material = .popover
    var padding: CGFloat = GlassMetrics.cardPadding
    @ViewBuilder var content: Content

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        content
            .padding(padding)
            .background {
                if reduceTransparency {
                    RoundedRectangle(cornerRadius: GlassMetrics.cardRadius, style: .continuous)
                        .fill(Color(nsColor: .windowBackgroundColor))
                } else {
                    VisualEffectView(material: material)
                        .clipShape(RoundedRectangle(cornerRadius: GlassMetrics.cardRadius, style: .continuous))
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: GlassMetrics.cardRadius, style: .continuous)
                    .strokeBorder(
                        GlassMetrics.strokeColor(reduceTransparency: reduceTransparency),
                        lineWidth: GlassMetrics.strokeWidth
                    )
                    .allowsHitTesting(false)
            }
    }
}
