import AppKit
import SwiftUI
import RefineCore

@MainActor
final class FloatingPanel: NSPanel {
    static let compactDefaultSize = NSSize(width: 390, height: 74)
    static let compactMinSize = NSSize(width: 340, height: 70)
    /// Caps compact height at ~10 lines of 14pt text (~220pt body + chrome); also clamped to screen height.
    static let compactMaxSize = NSSize(width: 480, height: 290)

    static let expandedDefaultSize = NSSize(width: 560, height: 440)
    static let expandedMinSize = NSSize(width: 480, height: 320)
    static let expandedMaxSize = NSSize(width: 960, height: 800)

    private let effectView: NSVisualEffectView
    private let fallbackView: WindowBackgroundView
    private var hostingView: NSView?
    private var isExpandedLayout = false
    private var lastAnchor: CandidateAnchorKind?
    private var userResizedManually = false
    private var userMovedManually = false
    private var isProgrammaticMove = false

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
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(windowDidMoveNotification),
            name: NSWindow.didMoveNotification,
            object: self
        )
    }

    deinit {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func orderOut(_ sender: Any?) {
        HoverTipWindow.shared.dismiss()
        super.orderOut(sender)
    }

    override func resignKey() {
        HoverTipWindow.shared.dismiss()
        super.resignKey()
    }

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

    func configureLayout(isExpanded: Bool, anchor: CandidateAnchorKind? = nil, compactTextHint: String? = nil) {
        isExpandedLayout = isExpanded
        userResizedManually = false
        if let anchor {
            lastAnchor = anchor
            userMovedManually = false
        }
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
            let targetSize = compactTextHint.map {
                measuredCompactSize(for: $0, hasExtraLine: false)
            } ?? Self.compactDefaultSize
            setContentSize(targetSize)
        }
        if !userMovedManually, let resolvedAnchor = anchor ?? lastAnchor {
            place(anchor: resolvedAnchor)
        } else {
            clampToCurrentScreen()
        }
    }

    /// Dynamically updates compact panel width and height to fit `text`, keeping the bottom edge
    /// anchored above the user's text (or top edge anchored below when flipped) and aligned with
    /// the start of the text. Respects manual drags and never recreates `NSVisualEffectView`.
    func updateCompactSize(for text: String, hasExtraLine: Bool) {
        guard !isExpandedLayout, !userResizedManually else { return }
        let target = measuredCompactSize(for: text, hasExtraLine: hasExtraLine)
        guard abs(target.width - frame.width) > 2 || abs(target.height - frame.height) > 2 else {
            return
        }
        if !userMovedManually, let anchor = lastAnchor {
            setContentSize(target)
            place(anchor: anchor)
        } else {
            setContentSize(target)
            clampToCurrentScreen()
        }
    }

    private func measuredCompactSize(for text: String, hasExtraLine: Bool) -> NSSize {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return Self.compactDefaultSize
        }
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: GlassMetrics.candidateBodySize),
            .paragraphStyle: paragraph,
        ]
        let attributed = NSAttributedString(string: trimmed, attributes: attributes)

        // Compute ideal width based on natural single-line width, clamped to [340, 480].
        let singleLineWidth = ceil(attributed.size().width) + 24 + 12
        let targetWidth = min(Self.compactMaxSize.width, max(Self.compactMinSize.width, singleLineWidth))

        // Compute wrapped height at the chosen width, capped at ~10 lines and never exceeding screen height.
        let contentWidth = targetWidth - 24
        let bounds = attributed.boundingRect(
            with: NSSize(width: contentWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        let textHeight = max(21, ceil(bounds.height)) + 8
        let chromeHeight: CGFloat = 33 + 18 + (hasExtraLine ? 20 : 0)
        let screenVisibleHeight = (self.screen ?? NSScreen.screens.first)?.visibleFrame.height ?? Self.compactMaxSize.height
        let effectiveMaxHeight = min(
            Self.compactMaxSize.height,
            max(Self.compactMinSize.height, floor(screenVisibleHeight - 48))
        )
        let targetHeight = min(effectiveMaxHeight, max(Self.compactMinSize.height, textHeight + chromeHeight))
        return NSSize(width: targetWidth, height: targetHeight)
    }

    @discardableResult
    func place(anchor: CandidateAnchorKind) -> CandidatePlacement? {
        let descriptors = Self.screenDescriptors()
        guard !descriptors.isEmpty else {
            center()
            return nil
        }
        let mouse = NSEvent.mouseLocation
        let result = CandidateAnchor.placeAcrossScreens(
            anchor: anchor,
            pointerFallback: (Double(mouse.x), Double(mouse.y)),
            panelWidth: Double(frame.width),
            panelHeight: Double(frame.height),
            screens: descriptors
        )
        setProgrammaticOrigin(NSPoint(x: result.placement.x, y: result.placement.y))
        return result.placement
    }

    static func screenDescriptors() -> [ScreenDescriptor] {
        NSScreen.screens.enumerated().map { index, screen in
            let f = screen.frame
            let v = screen.visibleFrame
            return ScreenDescriptor(
                id: "screen-\(index)",
                frame: CandidateRect(x: Double(f.minX), y: Double(f.minY), width: Double(f.width), height: Double(f.height)),
                visibleFrame: CandidateRect(x: Double(v.minX), y: Double(v.minY), width: Double(v.width), height: Double(v.height)),
                isPrimary: f.origin == .zero
            )
        }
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
        setProgrammaticOrigin(NSPoint(x: targetOrigin.x, y: targetOrigin.y - 4))
        alphaValue = 0
        if orderKey {
            makeKeyAndOrderFront(nil)
        } else {
            orderFrontRegardless()
        }
        isProgrammaticMove = true
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.16
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            self.animator().alphaValue = 1
            self.animator().setFrameOrigin(targetOrigin)
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                self?.isProgrammaticMove = false
            }
        })
    }

    private func setProgrammaticOrigin(_ origin: NSPoint) {
        isProgrammaticMove = true
        setFrameOrigin(origin)
        isProgrammaticMove = false
    }

    private func clampToCurrentScreen() {
        let descriptors = Self.screenDescriptors()
        guard !descriptors.isEmpty else { return }
        let primaryHeight = descriptors.first(where: \.isPrimary)?.frame.height ?? descriptors[0].frame.height
        let targetDescriptor: ScreenDescriptor?
        if let lastAnchor, !userMovedManually {
            targetDescriptor = CandidateAnchor.selectScreen(
                for: lastAnchor,
                screens: descriptors,
                primaryScreenHeight: primaryHeight
            )
        } else {
            let centerPoint = CandidateAnchorKind.pointer(x: Double(frame.midX), y: Double(frame.midY))
            targetDescriptor = CandidateAnchor.selectScreen(
                for: centerPoint,
                screens: descriptors,
                primaryScreenHeight: primaryHeight
            )
        }
        guard let visible = targetDescriptor?.visibleFrame else { return }
        var origin = frame.origin
        origin.x = min(max(origin.x, visible.minX), max(visible.minX, visible.maxX - frame.width))
        origin.y = min(max(origin.y, visible.minY), max(visible.minY, visible.maxY - frame.height))
        setProgrammaticOrigin(origin)
    }

    @objc
    private func windowDidMoveNotification(_ notification: Notification) {
        if !isProgrammaticMove {
            userMovedManually = true
        }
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
        userResizedManually = true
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
    override var mouseDownCanMoveWindow: Bool { true }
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
