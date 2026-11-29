import AppKit
import SwiftUI

enum GlassMetrics {
    static let candidateRadius: CGFloat = 14
    static let cardRadius: CGFloat = 12
    static let controlRadius: CGFloat = 8
    static let badgeRadius: CGFloat = 6
    static let keycapRadius: CGFloat = 5
    static let strokeWidth: CGFloat = 0.5
    static let selectedStrokeWidth: CGFloat = 1

    static let candidateBodySize: CGFloat = 14

    static let pagePadding: CGFloat = 18
    static let panelPadding: CGFloat = 14
    static let sectionSpacing: CGFloat = 14
    static let cardPadding: CGFloat = 12
    static let itemSpacing: CGFloat = 10
    static let controlSpacing: CGFloat = 8

    static let separatorOpacity: Double = 0.10
    static let primaryActionOpacity: Double = 0.16
    static let primaryActionReducedOpacity: Double = 0.24

    static let wash: Double = 0.15
    static let washReduced: Double = 0.28
    static let stroke: Double = 0.18
    static let strokeReduced: Double = 0.35
    static let selectedStroke: Double = 0.42
    static let selectedStrokeReduced: Double = 0.55

    /// Light: `#3B6CF6`, Dark: `#648CFF`
    static let indigo: Color = Color(nsColor: NSColor(name: nil) { appearance in
        if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
            return NSColor(srgbRed: 0x64 / 255.0, green: 0x8C / 255.0, blue: 0xFF / 255.0, alpha: 1)
        }
        return NSColor(srgbRed: 0x3B / 255.0, green: 0x6C / 255.0, blue: 0xF6 / 255.0, alpha: 1)
    })

    static var separatorColor: Color {
        Color.primary.opacity(separatorOpacity)
    }

    static func primaryActionOpacity(reduceTransparency: Bool) -> Double {
        reduceTransparency ? primaryActionReducedOpacity : primaryActionOpacity
    }

    static func primaryActionBackground(reduceTransparency: Bool) -> Color {
        indigo.opacity(primaryActionOpacity(reduceTransparency: reduceTransparency))
    }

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
