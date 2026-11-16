import AppKit
import SwiftUI

struct GlassPushButton: View {
    var title: String
    var enabled: Bool = true
    var action: () -> Void

    var body: some View {
        GlassPushButtonRepresentable(title: title, enabled: enabled, action: action)
            .fixedSize()
    }
}

private struct GlassPushButtonRepresentable: NSViewRepresentable {
    var title: String
    var enabled: Bool
    var action: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(action: action)
    }

    func makeNSView(context: Context) -> GlassPushButtonView {
        let view = GlassPushButtonView()
        view.title = title
        view.isEnabled = enabled
        view.onAction = { context.coordinator.action() }
        return view
    }

    func updateNSView(_ view: GlassPushButtonView, context: Context) {
        context.coordinator.action = action
        view.title = title
        view.isEnabled = enabled
        view.onAction = { context.coordinator.action() }
    }

    final class Coordinator {
        var action: () -> Void
        init(action: @escaping () -> Void) {
            self.action = action
        }
    }
}

final class GlassPushButtonView: NSView {
    var title = "" {
        didSet {
            guard title != oldValue else { return }
            invalidateIntrinsicContentSize()
            titleOverlay.title = title
        }
    }

    var isEnabled = true {
        didSet {
            titleOverlay.isEnabled = isEnabled
            alphaValue = isEnabled ? 1 : 0.45
        }
    }

    var onAction: () -> Void = {}

    private let effectView = NSVisualEffectView()
    private let titleOverlay = ButtonChromeView()
    private var pressed = false
    private var hovering = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        focusRingType = .none
        layer?.cornerRadius = GlassMetrics.controlRadius
        layer?.masksToBounds = true
        effectView.material = .contentBackground
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.autoresizingMask = [.width, .height]
        titleOverlay.autoresizingMask = [.width, .height]
        addSubview(effectView)
        addSubview(titleOverlay)
        applyChrome()
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(accessibilityOptionsChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: NSWorkspace.shared
        )
    }

    required init?(coder: NSCoder) {
        nil
    }

    deinit {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    override var intrinsicContentSize: NSSize {
        let text = (title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: NSFont.systemFontSize)])
        return NSSize(width: ceil(text.width) + 24, height: ceil(text.height) + 12)
    }

    override var acceptsFirstResponder: Bool { false }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        bounds.contains(point) ? self : nil
    }

    override func layout() {
        super.layout()
        effectView.frame = bounds
        titleOverlay.frame = bounds
        applyChrome()
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        setPressed(bounds.contains(convert(event.locationInWindow, from: nil)))
        var tracking = true
        while tracking {
            guard let next = window?.nextEvent(matching: [.leftMouseUp, .leftMouseDragged]) else { break }
            let inside = bounds.contains(convert(next.locationInWindow, from: nil))
            setPressed(inside)
            if next.type == .leftMouseUp {
                if inside { onAction() }
                setPressed(false)
                tracking = false
            }
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreas.first {
            removeTrackingArea(existing)
        }
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self
        ))
    }

    override func mouseEntered(with event: NSEvent) {
        hovering = true
        titleOverlay.showsSheen = hovering || pressed
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        titleOverlay.showsSheen = pressed
    }

    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { title }

    override func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        onAction()
        return true
    }

    @objc
    private func accessibilityOptionsChanged(_ notification: Notification) {
        applyChrome()
    }

    private func setPressed(_ value: Bool) {
        pressed = value
        titleOverlay.showsSheen = value || hovering
        titleOverlay.sheenStrong = value
    }

    private func applyChrome() {
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        effectView.isHidden = reduce
        layer?.backgroundColor = reduce ? NSColor.windowBackgroundColor.cgColor : NSColor.clear.cgColor
        titleOverlay.strokeAlpha = reduce ? GlassMetrics.strokeReduced : GlassMetrics.stroke
        titleOverlay.needsDisplay = true
    }
}

private final class ButtonChromeView: NSView {
    var title = "" { didSet { needsDisplay = true } }
    var isEnabled = true { didSet { needsDisplay = true } }
    var showsSheen = false { didSet { needsDisplay = true } }
    var sheenStrong = false { didSet { needsDisplay = true } }
    var strokeAlpha = GlassMetrics.stroke { didSet { needsDisplay = true } }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        if showsSheen {
            let top: CGFloat = sheenStrong ? 0.08 : 0.16
            NSGradient(colors: [
                NSColor.white.withAlphaComponent(top),
                NSColor.white.withAlphaComponent(0.02),
            ])?.draw(in: bounds, angle: -90)
        }
        let path = NSBezierPath(
            roundedRect: bounds.insetBy(dx: GlassMetrics.strokeWidth / 2, dy: GlassMetrics.strokeWidth / 2),
            xRadius: GlassMetrics.controlRadius,
            yRadius: GlassMetrics.controlRadius
        )
        NSColor.labelColor.withAlphaComponent(strokeAlpha).setStroke()
        path.lineWidth = GlassMetrics.strokeWidth
        path.stroke()

        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let color = NSColor.labelColor.withAlphaComponent(isEnabled ? 1 : 0.4)
        let string = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: NSFont.systemFontSize),
            .foregroundColor: color,
            .paragraphStyle: style,
        ])
        let size = string.size()
        string.draw(in: NSRect(
            x: 0,
            y: (bounds.height - size.height) / 2,
            width: bounds.width,
            height: size.height
        ))
    }
}
