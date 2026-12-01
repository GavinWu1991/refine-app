import AppKit
import SwiftUI

struct GlassButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        GlassButtonLabel(configuration: configuration)
    }
}

extension ButtonStyle where Self == GlassButtonStyle {
    static var glass: GlassButtonStyle { GlassButtonStyle() }
}

private struct GlassButtonLabel: View {
    let configuration: ButtonStyleConfiguration

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controlSize) private var controlSize

    var body: some View {
        configuration.label
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .foregroundStyle(.primary)
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: GlassMetrics.controlRadius, style: .continuous)
                        .fill(fill)
                    HoverSheen(isPressed: configuration.isPressed, active: !reduceTransparency && isEnabled)
                        .clipShape(RoundedRectangle(cornerRadius: GlassMetrics.controlRadius, style: .continuous))
                        .allowsHitTesting(false)
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: GlassMetrics.controlRadius, style: .continuous)
                    .strokeBorder(
                        GlassMetrics.strokeColor(reduceTransparency: reduceTransparency),
                        lineWidth: GlassMetrics.strokeWidth
                    )
                    .allowsHitTesting(false)
            }
            .opacity(isEnabled ? 1 : 0.45)
    }

    private var horizontalPadding: CGFloat {
        switch controlSize {
        case .mini: 7
        case .small: 9
        case .large, .extraLarge: 14
        default: 12
        }
    }

    private var verticalPadding: CGFloat {
        switch controlSize {
        case .mini: 3
        case .small: 4
        case .large, .extraLarge: 8
        default: 6
        }
    }

    private var fill: AnyShapeStyle {
        if reduceTransparency {
            AnyShapeStyle(Color(nsColor: .windowBackgroundColor))
        } else {
            AnyShapeStyle(Material.ultraThinMaterial)
        }
    }
}

private struct HoverSheen: NSViewRepresentable {
    var isPressed: Bool
    var active: Bool

    func makeNSView(context: Context) -> HoverTrackingView {
        let view = HoverTrackingView()
        view.isPressed = isPressed
        view.active = active
        return view
    }

    func updateNSView(_ view: HoverTrackingView, context: Context) {
        view.isPressed = isPressed
        view.active = active
        view.needsDisplay = true
    }
}

private final class HoverTrackingView: NSView {
    var isPressed = false
    var active = true
    private var hovering = false

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas {
            removeTrackingArea(area)
        }
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self
        ))
    }

    override func mouseEntered(with event: NSEvent) {
        hovering = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard active, hovering || isPressed else { return }
        let gradient = NSGradient(colors: [
            NSColor.white.withAlphaComponent(isPressed ? 0.08 : 0.16),
            NSColor.white.withAlphaComponent(0.02),
        ])
        gradient?.draw(in: bounds, angle: -90)
    }
}
