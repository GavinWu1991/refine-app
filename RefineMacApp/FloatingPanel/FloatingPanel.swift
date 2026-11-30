import AppKit
import SwiftUI
import RefineCore

@MainActor
final class FloatingPanel: NSPanel {
    static let compactDefaultSize = NSSize(width: 420, height: 112)
    static let compactMinSize = NSSize(width: 340, height: 104)
    static let compactMaxSize = NSSize(width: 480, height: 220)

    static let expandedDefaultSize = NSSize(width: 560, height: 440)
    static let expandedMinSize = NSSize(width: 480, height: 320)
    static let expandedMaxSize = NSSize(width: 960, height: 800)

    private let effectView: NSVisualEffectView
    private let fallbackView: WindowBackgroundView
    private var hostingView: NSView?
    private var isExpandedLayout = false

    init() {
        let effect = NSVisualEffectView()
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.autoresizingMask = [.width, .height]
        effect.wantsLayer = true
        effectView = effect

        let fallback = WindowBackgroundView()
        fallback.autoresizingMask = [.width, .height]
        fallbackView = fallback

        super.init(
            contentRect: NSRect(origin: .zero, size: Self.compactDefaultSize),
            styleMask: [.nonactivatingPanel, .borderless, .resizable],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        hasShadow = true
        becomesKeyOnlyIfNeeded = true
        isMovableByWindowBackground = true
        contentMinSize = Self.compactMinSize
        contentMaxSize = Self.compactMaxSize
        installChrome()
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(accessibilityOptionsChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: NSWorkspace.shared
        )
    }

    deinit {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown {
            let edges = PanelEdges.at(event.locationInWindow, in: contentView?.bounds ?? .zero)
            if !edges.isEmpty {
                trackResize(from: event, edges: edges)
                return
            }
            if !becomesKeyOnlyIfNeeded && !isKeyWindow {
                makeKey()
            }
        }
        super.sendEvent(event)
    }

    func embed<Content: View>(_ rootView: Content) {
        let hosting = PanelHostingView(rootView: rootView)
        hosting.sizingOptions = []
        hosting.autoresizingMask = [.width, .height]
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        hostingView = hosting
        installChrome()
    }

    func configureLayout(isExpanded: Bool, anchor: CandidateAnchorKind? = nil) {
        isExpandedLayout = isExpanded
        if isExpanded {
            contentMinSize = Self.expandedMinSize
            contentMaxSize = Self.expandedMaxSize
            let targetSize = NSSize(
                width: max(Self.expandedDefaultSize.width, Self.expandedMinSize.width),
                height: max(Self.expandedDefaultSize.height, Self.expandedMinSize.height)
            )
            setContentSize(targetSize)
        } else {
            contentMinSize = Self.compactMinSize
            contentMaxSize = Self.compactMaxSize
            setContentSize(Self.compactDefaultSize)
        }
        if let anchor {
            place(anchor: anchor)
        } else {
            clampToCurrentScreen()
        }
    }

    @discardableResult
    func place(anchor: CandidateAnchorKind) -> CandidatePlacement? {
        guard let primary = NSScreen.screens.first(where: { $0.frame.origin == .zero }) ?? NSScreen.screens.first else {
            center()
            return nil
        }
        let primaryHeight = Double(primary.frame.height)
        let targetScreen: NSScreen
        switch anchor {
        case .selection(let axFrame), .field(let axFrame):
            let appKitRect = CandidateAnchor.appKitRect(from: axFrame, primaryScreenHeight: primaryHeight)
            let point = NSPoint(x: appKitRect.x, y: appKitRect.y)
            targetScreen = NSScreen.screens.first { $0.frame.contains(point) } ?? primary
        case .pointer(let x, let y):
            let point = NSPoint(x: x, y: y)
            targetScreen = NSScreen.screens.first { $0.frame.contains(point) } ?? primary
        }
        let visible = targetScreen.visibleFrame
        let placement = CandidateAnchor.place(
            anchor: anchor,
            panelWidth: Double(frame.width),
            panelHeight: Double(frame.height),
            primaryScreenHeight: primaryHeight,
            visibleFrame: CandidateRect(
                x: Double(visible.minX),
                y: Double(visible.minY),
                width: Double(visible.width),
                height: Double(visible.height)
            )
        )
        setFrameOrigin(NSPoint(x: placement.x, y: placement.y))
        return placement
    }

    func presentWithMotion(orderKey: Bool) {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if reduceMotion {
            alphaValue = 1
            if orderKey {
                makeKeyAndOrderFront(nil)
            } else {
                orderFrontRegardless()
            }
            return
        }
        let targetOrigin = frame.origin
        setFrameOrigin(NSPoint(x: targetOrigin.x, y: targetOrigin.y - 4))
        alphaValue = 0
        if orderKey {
            makeKeyAndOrderFront(nil)
        } else {
            orderFrontRegardless()
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            self.animator().alphaValue = 1
            self.animator().setFrameOrigin(targetOrigin)
        }
    }

    private func clampToCurrentScreen() {
        guard let screen = self.screen ?? NSScreen.screens.first else { return }
        let visible = screen.visibleFrame
        var origin = frame.origin
        origin.x = min(max(origin.x, visible.minX), max(visible.minX, visible.maxX - frame.width))
        origin.y = min(max(origin.y, visible.minY), max(visible.minY, visible.maxY - frame.height))
        setFrameOrigin(origin)
    }

    @objc
    private func accessibilityOptionsChanged(_ notification: Notification) {
        installChrome()
    }

    private func installChrome() {
        let reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        let container: NSView = reduceTransparency ? fallbackView : effectView

        // Keep window transparent so the 14pt continuous rounded corner mask shows cleanly.
        isOpaque = false
        backgroundColor = .clear

        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = GlassMetrics.candidateRadius
        effectView.layer?.cornerCurve = .continuous
        effectView.layer?.masksToBounds = true

        fallbackView.wantsLayer = true
        fallbackView.layer?.cornerRadius = GlassMetrics.candidateRadius
        fallbackView.layer?.cornerCurve = .continuous
        fallbackView.layer?.masksToBounds = true

        if contentView !== container {
            contentView = container
        }
        guard let hostingView else { return }
        if hostingView.superview !== container {
            hostingView.removeFromSuperview()
            container.addSubview(hostingView)
        }
        hostingView.frame = container.bounds
        invalidateShadow()
    }

    private func trackResize(from event: NSEvent, edges: PanelEdges) {
        let startFrame = frame
        let start = NSEvent.mouseLocation
        let minimum = contentMinSize
        let maximum = contentMaxSize
        trackEvents(
            matching: [.leftMouseDragged, .leftMouseUp],
            timeout: .infinity,
            mode: .eventTracking
        ) { next, stop in
            guard let next else { return }
            if next.type == .leftMouseUp {
                stop.pointee = true
                return
            }
            let now = NSEvent.mouseLocation
            var nextFrame = startFrame
            let dx = now.x - start.x
            let dy = now.y - start.y
            if edges.contains(.right) {
                nextFrame.size.width = min(maximum.width, max(minimum.width, startFrame.width + dx))
            }
            if edges.contains(.left) {
                let width = min(maximum.width, max(minimum.width, startFrame.width - dx))
                nextFrame.origin.x = startFrame.maxX - width
                nextFrame.size.width = width
            }
            if edges.contains(.top) {
                nextFrame.size.height = min(maximum.height, max(minimum.height, startFrame.height + dy))
            }
            if edges.contains(.bottom) {
                let height = min(maximum.height, max(minimum.height, startFrame.height - dy))
                nextFrame.origin.y = startFrame.maxY - height
                nextFrame.size.height = height
            }
            self.setFrame(nextFrame, display: true)
        }
    }
}

private struct PanelEdges: OptionSet {
    let rawValue: Int
    static let left = PanelEdges(rawValue: 1 << 0)
    static let right = PanelEdges(rawValue: 1 << 1)
    static let bottom = PanelEdges(rawValue: 1 << 2)
    static let top = PanelEdges(rawValue: 1 << 3)

    static func at(_ point: NSPoint, in bounds: NSRect) -> PanelEdges {
        let margin: CGFloat = 8
        guard bounds.contains(point) else { return [] }
        var edges: PanelEdges = []
        if point.x <= bounds.minX + margin { edges.insert(.left) }
        if point.x >= bounds.maxX - margin { edges.insert(.right) }
        if point.y <= bounds.minY + margin { edges.insert(.bottom) }
        if point.y >= bounds.maxY - margin { edges.insert(.top) }
        return edges
    }
}

private final class PanelHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
}

private final class WindowBackgroundView: NSView {
    override var wantsUpdateLayer: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
    }

    override func updateLayer() {
        super.updateLayer()
        layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
    }
}

struct PasteboardClipboard: Sendable {
    @MainActor
    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
