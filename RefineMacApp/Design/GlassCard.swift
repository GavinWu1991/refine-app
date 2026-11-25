import AppKit
import SwiftUI

struct GlassCard<Content: View>: View {
    var material: NSVisualEffectView.Material = .popover
    @ViewBuilder var content: Content

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        content
            .padding(10)
            .background {
                if reduceTransparency {
                    RoundedRectangle(cornerRadius: GlassMetrics.cardRadius)
                        .fill(Color(nsColor: .windowBackgroundColor))
                } else {
                    VisualEffectView(material: material)
                        .clipShape(RoundedRectangle(cornerRadius: GlassMetrics.cardRadius))
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: GlassMetrics.cardRadius)
                    .strokeBorder(
                        GlassMetrics.strokeColor(reduceTransparency: reduceTransparency),
                        lineWidth: GlassMetrics.strokeWidth
                    )
                    .allowsHitTesting(false)
            }
    }
}
