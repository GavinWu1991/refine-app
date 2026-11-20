import AppKit
import SwiftUI
import RefineCore

@MainActor
final class FloatingPanel: NSPanel {
    private let effectView: NSVisualEffectView
    private let fallbackView: WindowBackgroundView
    private var hostingView: NSView?

    init() {
        let effect = NSVisualEffectView()
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.autoresizingMask = [.width, .height]
        effectView = effect

        let fallback = WindowBackgroundView()
        fallback.autoresizingMask = [.width, .height]
        fallbackView = fallback

        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 320),
            styleMask: [.nonactivatingPanel, .titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        standardWindowButton(.closeButton)?.isHidden = true
        standardWindowButton(.miniaturizeButton)?.isHidden = true
        standardWindowButton(.zoomButton)?.isHidden = true
        becomesKeyOnlyIfNeeded = true
        isMovableByWindowBackground = true
        contentMinSize = NSSize(width: 420, height: 300)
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
            if !isKeyWindow {
                makeKey()
            }
        }
        super.sendEvent(event)
    }

    func embed<Content: View>(_ rootView: Content) {
        let hosting = PanelHostingView(rootView: rootView)
        hosting.sizingOptions = [.minSize]
        hosting.autoresizingMask = [.width, .height]
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        hostingView = hosting
        installChrome()
    }

    func place(near frame: SelectionFrame) {
        guard let primary = NSScreen.screens.first(where: { $0.frame.origin == .zero }) ?? NSScreen.screens.first else {
            center()
            return
        }
        let flippedY = primary.frame.height - frame.y - frame.height
        let anchor = NSPoint(x: frame.x, y: flippedY)
        let screen = NSScreen.screens.first { $0.frame.contains(anchor) } ?? primary
        move(origin: NSPoint(x: frame.x, y: flippedY - 8), onto: screen)
    }

    func placeNearPointer() {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.screens.first else {
            center()
            return
        }
        move(origin: NSPoint(x: mouse.x, y: mouse.y - frame.height - 8), onto: screen)
    }

    private func move(origin: NSPoint, onto screen: NSScreen) {
        let visible = screen.visibleFrame
        let size = frame.size
        var origin = origin
        origin.x = min(max(origin.x, visible.minX), max(visible.minX, visible.maxX - size.width))
        origin.y = min(max(origin.y, visible.minY), max(visible.minY, visible.maxY - size.height))
        setFrameOrigin(origin)
    }

    @objc
    private func accessibilityOptionsChanged(_ notification: Notification) {
        installChrome()
    }

    private func installChrome() {
        let reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        let container: NSView = reduceTransparency ? fallbackView : effectView
        if reduceTransparency {
            isOpaque = true
            backgroundColor = .windowBackgroundColor
        } else {
            isOpaque = false
            backgroundColor = .clear
        }
        if contentView !== container {
            contentView = container
        }
        guard let hostingView else { return }
        if hostingView.superview !== container {
            hostingView.removeFromSuperview()
            container.addSubview(hostingView)
        }
        hostingView.frame = container.bounds
    }

    private func trackResize(from event: NSEvent, edges: PanelEdges) {
        let startFrame = frame
        let start = NSEvent.mouseLocation
        let minimum = contentMinSize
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
                nextFrame.size.width = max(minimum.width, startFrame.width + dx)
            }
            if edges.contains(.left) {
                let width = max(minimum.width, startFrame.width - dx)
                nextFrame.origin.x = startFrame.maxX - width
                nextFrame.size.width = width
            }
            if edges.contains(.top) {
                nextFrame.size.height = max(minimum.height, startFrame.height + dy)
            }
            if edges.contains(.bottom) {
                let height = max(minimum.height, startFrame.height - dy)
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
