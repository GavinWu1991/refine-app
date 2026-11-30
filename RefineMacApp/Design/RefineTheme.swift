import AppKit
import SwiftUI

/// Refine's unified design system tokens (WeType minimal candidate bar × Luminare frosted glass).
/// Follows AGENTS.md §6: translucent native materials when transparency is enabled,
/// opaque `windowBackgroundColor` fallback when Reduce Transparency is on,
/// and `.primary` / `.secondary` text colors.
enum RefineTheme {
    // MARK: - Accent (Dynamic Light #3B6CF6 / Dark #648CFF)

    static let accent: Color = GlassMetrics.indigo

    static func accentSoft(reduceTransparency: Bool) -> Color {
        accent.opacity(reduceTransparency ? 0.24 : 0.15)
    }

    static func accentSoftStrong(reduceTransparency: Bool) -> Color {
        accent.opacity(reduceTransparency ? 0.32 : 0.22)
    }

    static func accentBorder(reduceTransparency: Bool) -> Color {
        accent.opacity(reduceTransparency ? 0.55 : 0.36)
    }

    // MARK: - Surfaces & Strokes

    static var divider: Color {
        Color.primary.opacity(0.08)
    }

    static var candidateDivider: Color {
        GlassMetrics.separatorColor
    }

    static func stroke(reduceTransparency: Bool) -> Color {
        Color.primary.opacity(reduceTransparency ? 0.28 : 0.12)
    }

    static func strokeStrong(reduceTransparency: Bool) -> Color {
        Color.primary.opacity(reduceTransparency ? 0.38 : 0.22)
    }

    static func controlFill(reduceTransparency: Bool) -> Color {
        Color.primary.opacity(reduceTransparency ? 0.10 : 0.055)
    }

    static func controlHoverFill(reduceTransparency: Bool) -> Color {
        Color.primary.opacity(reduceTransparency ? 0.16 : 0.10)
    }

    static func trayFill(reduceTransparency: Bool) -> Color {
        Color.primary.opacity(reduceTransparency ? 0.12 : 0.065)
    }

    static func cardFill(reduceTransparency: Bool) -> AnyShapeStyle {
        if reduceTransparency {
            return AnyShapeStyle(Color(nsColor: .windowBackgroundColor))
        }
        return AnyShapeStyle(Material.ultraThinMaterial)
    }

    // MARK: - Radii

    enum Radius {
        static let hud: CGFloat = GlassMetrics.candidateRadius // 14
        static let card: CGFloat = GlassMetrics.cardRadius     // 12
        static let row: CGFloat = 9
        static let control: CGFloat = GlassMetrics.controlRadius // 8
        static let pill: CGFloat = 6
        static let keycap: CGFloat = GlassMetrics.keycapRadius // 5
    }

    // MARK: - Typography

    enum Font {
        static let candidateBody: SwiftUI.Font = .system(size: GlassMetrics.candidateBodySize)
        static let expandedToneText: SwiftUI.Font = .system(size: 13)
        static let pill: SwiftUI.Font = .system(size: 11.5, weight: .medium)
        static let pillActive: SwiftUI.Font = .system(size: 11.5, weight: .semibold)
        static let keycap: SwiftUI.Font = .system(size: 10, weight: .medium, design: .monospaced)
        static let hint: SwiftUI.Font = .system(size: 11)
        static let sectionTitle: SwiftUI.Font = .system(size: 11.5, weight: .semibold)
        static let rowLabel: SwiftUI.Font = .system(size: 13, weight: .medium)
        static let rowDesc: SwiftUI.Font = .system(size: 11.5)
        static let detailTitle: SwiftUI.Font = .system(size: 17, weight: .semibold)
        static let detailSubtitle: SwiftUI.Font = .system(size: 12)
        static let tag: SwiftUI.Font = .system(size: 10.5, weight: .medium)
    }
}
