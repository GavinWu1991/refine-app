import AppKit
import SwiftUI

extension View {
    /// Shows a hover sentence even when this view sits in a non-activating panel.
    func hoverTip(_ text: String) -> some View {
        background {
            HoverTipAnchor(text: text)
        }
    }
}

private struct HoverTipAnchor: NSViewRepresentable {
    var text: String

    func makeNSView(context: Context) -> HoverTipHitView {
        let view = HoverTipHitView()
        view.text = text
        return view
    }

    func updateNSView(_ nsView: HoverTipHitView, context: Context) {
        nsView.text = text
        HoverTipWindow.shared.updateIfOwner(nsView, text: text)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: HoverTipHitView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 0, height: proposal.height ?? 0)
    }
}

private final class HoverTipHitView: NSView {
    var text = ""

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateTrackingAreas()
    }

    override func layout() {
        super.layout()
        updateTrackingAreas()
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
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        HoverTipWindow.shared.schedule(text: trimmed, anchor: screenAnchor, owner: self)
    }

    override func mouseExited(with event: NSEvent) {
        HoverTipWindow.shared.cancelIfOwner(self)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            HoverTipWindow.shared.cancelIfOwner(self)
        }
    }

    private var screenAnchor: NSRect {
        guard let window else { return .zero }
        return window.convertToScreen(convert(bounds, to: nil))
    }
}

@MainActor
final class HoverTipWindow {
    static let shared = HoverTipWindow()

    private let panel: NSPanel
    private let effectView: NSVisualEffectView
    private let solidView: NSView
    private let label: NSTextField
    private var task: Task<Void, Never>?
    private var transparencyObserver: NSObjectProtocol?
    private var appObserver: NSObjectProtocol?
    private var windowObservers: [NSObjectProtocol] = []
    private weak var owner: NSView?
    private weak var ownerWindow: NSWindow?

    private init() {
        let effect = NSVisualEffectView()
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 8
        effect.layer?.masksToBounds = true
        effect.autoresizingMask = [.width, .height]
        effectView = effect

        let solid = NSView()
        solid.wantsLayer = true
        solid.layer?.cornerRadius = 8
        solid.layer?.masksToBounds = true
        solid.autoresizingMask = [.width, .height]
        solidView = solid

        let label = NSTextField(wrappingLabelWithString: "")
        label.font = .systemFont(ofSize: 11)
        label.textColor = .labelColor
        label.maximumNumberOfLines = 4
        label.preferredMaxLayoutWidth = 260
        label.translatesAutoresizingMaskIntoConstraints = false
        self.label = label

        let container = NSView()
        container.addSubview(effect)
        container.addSubview(solid)
        container.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -8),
            label.topAnchor.constraint(equalTo: container.topAnchor, constant: 5),
            label.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -5),
            label.widthAnchor.constraint(lessThanOrEqualToConstant: 260)
        ])

        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 20, height: 16),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.contentView = container

        transparencyObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.applyTransparency()
            }
        }
        appObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.cancel()
            }
        }
        applyTransparency()
    }

    func schedule(text: String, anchor: NSRect, owner: NSView) {
        task?.cancel()
        self.owner = owner
        observeWindow(owner.window)
        task = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            show(text: text, anchor: anchor)
        }
    }

    func updateIfOwner(_ view: NSView, text: String) {
        guard owner === view, panel.isVisible else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            cancel()
            return
        }
        label.stringValue = trimmed
    }

    func cancelIfOwner(_ view: NSView) {
        guard owner === view else { return }
        cancel()
    }

    func dismiss() {
        cancel()
    }

    private func observeWindow(_ window: NSWindow?) {
        if ownerWindow === window && !windowObservers.isEmpty { return }
        clearWindowObservers()
        ownerWindow = window
        guard let window else { return }
        let names: [Notification.Name] = [
            NSWindow.willCloseNotification,
            NSWindow.didResignKeyNotification,
            NSWindow.didResignMainNotification,
        ]
        windowObservers = names.map { name in
            NotificationCenter.default.addObserver(
                forName: name,
                object: window,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.cancel()
                }
            }
        }
    }

    private func clearWindowObservers() {
        for observer in windowObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        windowObservers.removeAll()
        ownerWindow = nil
    }

    private func cancel() {
        task?.cancel()
        task = nil
        owner = nil
        clearWindowObservers()
        panel.orderOut(nil)
    }

    private func show(text: String, anchor: NSRect) {
        guard let owner, let window = owner.window, window.isVisible else {
            cancel()
            return
        }
        applyTransparency()
        label.stringValue = text
        label.preferredMaxLayoutWidth = 260
        let textSize = label.sizeThatFits(NSSize(width: 260, height: 800))
        let size = NSSize(width: ceil(textSize.width) + 16, height: ceil(textSize.height) + 10)
        panel.setContentSize(size)

        guard let screen = screen(containing: anchor) else { return }
        let visible = screen.visibleFrame
        var origin = NSPoint(x: anchor.midX - size.width / 2, y: anchor.maxY + 6)
        if origin.y + size.height > visible.maxY {
            origin.y = anchor.minY - size.height - 6
        }
        origin.x = min(max(origin.x, visible.minX + 4), visible.maxX - size.width - 4)
        origin.y = min(max(origin.y, visible.minY + 4), visible.maxY - size.height - 4)
        panel.setFrameOrigin(origin)
        panel.orderFrontRegardless()
    }

    private func screen(containing anchor: NSRect) -> NSScreen? {
        NSScreen.screens.first { $0.frame.intersects(anchor) } ?? NSScreen.main
    }

    private func applyTransparency() {
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        effectView.isHidden = reduce
        solidView.isHidden = !reduce
        if reduce {
            solidView.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        }
    }
}
