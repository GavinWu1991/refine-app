import SwiftUI

struct GlassBackground: View {
    var material: Material

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        if reduceTransparency {
            Color(nsColor: .windowBackgroundColor)
        } else {
            Rectangle().fill(material)
        }
    }
}
