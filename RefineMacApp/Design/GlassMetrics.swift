import SwiftUI

enum GlassMetrics {
    static let cardRadius: CGFloat = 12
    static let controlRadius: CGFloat = 8
    static let badgeRadius: CGFloat = 6
    static let strokeWidth: CGFloat = 0.5
    static let selectedStrokeWidth: CGFloat = 1

    static let pagePadding: CGFloat = 18
    static let panelPadding: CGFloat = 14
    static let sectionSpacing: CGFloat = 14
    static let cardPadding: CGFloat = 12
    static let itemSpacing: CGFloat = 10
    static let controlSpacing: CGFloat = 8

    static let wash: Double = 0.15
    static let washReduced: Double = 0.28
    static let stroke: Double = 0.18
    static let strokeReduced: Double = 0.35
    static let selectedStroke: Double = 0.42
    static let selectedStrokeReduced: Double = 0.55

    static func washOpacity(reduceTransparency: Bool) -> Double {
        reduceTransparency ? washReduced : wash
    }

    static func strokeOpacity(reduceTransparency: Bool) -> Double {
        reduceTransparency ? strokeReduced : stroke
    }

    static func strokeColor(reduceTransparency: Bool) -> Color {
        Color.primary.opacity(strokeOpacity(reduceTransparency: reduceTransparency))
    }

    static func selectedStrokeColor(reduceTransparency: Bool) -> Color {
        Color.primary.opacity(reduceTransparency ? selectedStrokeReduced : selectedStroke)
    }

    static func subtleWashColor(reduceTransparency: Bool) -> Color {
        Color.primary.opacity(reduceTransparency ? 0.12 : 0.07)
    }
}
