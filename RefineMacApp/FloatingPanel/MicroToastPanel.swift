import AppKit
import SwiftUI
import RefineCore

enum MicroToastMessage: Equatable {
    case copied
    case replaced
    case copiedReplaceFallback
    case richCopiedReplaceFallback

    var text: String {
        switch self {
        case .copied:
            "✓ 已复制"
        case .replaced:
            "✓ 已替换"
        case .copiedReplaceFallback:
            "✓ 已复制（原文处未能替换）"
        case .richCopiedReplaceFallback:
            "✓ 已复制富文本（原文处未能替换）"
        }
    }
}

@MainActor
@Observable
private final class MicroToastState {
    var text: String = MicroToastMessage.copied.text
}

/// Click-through 1.0-second confirmation capsule shown at the candidate anchor after adoption.
/// Creates its single `NSVisualEffectView` once in `init()`; showing new text only updates state.
@MainActor
final class MicroToastPanel: NSPanel {
    private let effectView: NSVisualEffectView
    private let fallbackView: MicroToastBackgroundView
    private let hostingView: NSHostingView<MicroToastContentView>
    private let state = MicroToastState()
    private var dismissTask: Task<Void, Never>?

    init() {
        let effect = NSVisualEffectView()
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.autoresizingMask = [.width, .height]
        effect.wantsLayer = true
        effectView = effect

        let fallback = MicroToastBackgroundView()
        fallback.autoresizingMask = [.width, .height]
        fallbackView = fallback

        let hosting = NSHostingView(rootView: MicroToastContentView(state: state))
        hosting.autoresizingMask = [.width, .height]
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        hostingView = hosting

        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 120, height: 32),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        hasShadow = true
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

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func show(_ message: MicroToastMessage, at anchor: CandidateAnchorKind) {
        dismissTask?.cancel()
        state.text = message.text

        hostingView.layoutSubtreeIfNeeded()
        let fitted = hostingView.fittingSize
        let width = max(96, ceil(fitted.width))
        let height = max(30, ceil(fitted.height))
        setContentSize(NSSize(width: width, height: height))
        updateCornerRadius(height: height)
        place(anchor: anchor, width: width, height: height)
        orderFrontRegardless()

        dismissTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(1))
            } catch {
                return
            }
            self?.orderOut(nil)
        }
    }

    func hideImmediately() {
        dismissTask?.cancel()
        dismissTask = nil
        orderOut(nil)
    }

    @objc
    private func accessibilityOptionsChanged(_ notification: Notification) {
        installChrome()
    }

    private func installChrome() {
        let reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        let container: NSView = reduceTransparency ? fallbackView : effectView

        isOpaque = false
        backgroundColor = .clear

        if contentView !== container {
            contentView = container
        }
        if hostingView.superview !== container {
            hostingView.removeFromSuperview()
            container.addSubview(hostingView)
        }
        hostingView.frame = container.bounds
        updateCornerRadius(height: frame.height)
        invalidateShadow()
    }

    private func updateCornerRadius(height: CGFloat) {
        let radius = height / 2
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = radius
        effectView.layer?.cornerCurve = .continuous
        effectView.layer?.masksToBounds = true

        fallbackView.wantsLayer = true
        fallbackView.layer?.cornerRadius = radius
        fallbackView.layer?.cornerCurve = .continuous
        fallbackView.layer?.masksToBounds = true
    }

    private func place(anchor: CandidateAnchorKind, width: CGFloat, height: CGFloat) {
        guard let primary = NSScreen.screens.first(where: { $0.frame.origin == .zero }) ?? NSScreen.screens.first else {
            center()
            return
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
            panelWidth: Double(width),
            panelHeight: Double(height),
            primaryScreenHeight: primaryHeight,
            visibleFrame: CandidateRect(
                x: Double(visible.minX),
                y: Double(visible.minY),
                width: Double(visible.width),
                height: Double(visible.height)
            )
        )
        setFrameOrigin(NSPoint(x: placement.x, y: placement.y))
    }
}

private struct MicroToastContentView: View {
    var state: MicroToastState

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Text(state.text)
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(.primary)
            .fixedSize()
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .overlay(
                Capsule()
                    .strokeBorder(
                        RefineTheme.stroke(reduceTransparency: reduceTransparency),
                        lineWidth: 1
                    )
            )
    }
}

private final class MicroToastBackgroundView: NSView {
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
