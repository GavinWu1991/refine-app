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

    func embed<Content: View>(_ rootView: Content) {
        let hosting = NSHostingView(rootView: rootView)
        hosting.autoresizingMask = [.width, .height]
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        hostingView = hosting
        installChrome()
    }

    func place(near frame: SelectionFrame) {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else {
            center()
            return
        }
        let size = self.frame.size
        var origin = NSPoint(
            x: frame.x,
            y: screen.frame.height - frame.y - frame.height - 8
        )
        let visible = screen.visibleFrame
        origin.x = min(max(origin.x, visible.minX), visible.maxX - size.width)
        origin.y = min(max(origin.y, visible.minY), visible.maxY - size.height)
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
