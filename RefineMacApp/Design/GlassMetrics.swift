import SwiftUI

enum GlassMetrics {
    static let cardRadius: CGFloat = 12
    static let controlRadius: CGFloat = 8
    static let strokeWidth: CGFloat = 0.5
    static let wash: Double = 0.15
    static let washReduced: Double = 0.28
    static let stroke: Double = 0.18
    static let strokeReduced: Double = 0.35

    static func washOpacity(reduceTransparency: Bool) -> Double {
        reduceTransparency ? washReduced : wash
    }

    static func strokeOpacity(reduceTransparency: Bool) -> Double {
        reduceTransparency ? strokeReduced : stroke
    }

    static func strokeColor(reduceTransparency: Bool) -> Color {
        Color.primary.opacity(strokeOpacity(reduceTransparency: reduceTransparency))
    }
}
