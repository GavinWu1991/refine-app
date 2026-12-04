import AppKit
import SwiftUI

/// Reusable full-bleed frosted-glass window container for regular macOS windows (Settings, History).
///
/// - Creates a single `NSVisualEffectView` (`.behindWindow`, `autoresizingMask = [.width, .height]`)
///   covering the entire window frame including the transparent titlebar, so there is never a hollow
///   transparent strip behind traffic lights or window titles.
/// - Pins the SwiftUI `NSHostingView` strictly to `window.contentLayoutGuide` so SwiftUI content
///   never scrolls into or collides with the titlebar / traffic-light buttons.
/// - Automatically hides `NSVisualEffectView` and falls back to opaque `NSColor.windowBackgroundColor`
///   when macOS "Reduce Transparency" is enabled (AGENTS.md §6).
@MainActor
final class FrostedWindowHost {
    let window: NSWindow
    private let effectView: NSVisualEffectView
    nonisolated(unsafe) private var accessibilityObserver: NSObjectProtocol?

    init<Content: View>(
        title: String,
        contentSize: NSSize,
        minSize: NSSize,
        delegate: NSWindowDelegate? = nil,
        rootView: Content
    ) {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: contentSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = title
        window.titleVisibility = .visible
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.contentMinSize = minSize
        window.delegate = delegate

        let container = NSView(frame: NSRect(origin: .zero, size: contentSize))
        container.autoresizingMask = [.width, .height]
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.clear.cgColor

        let effectView = NSVisualEffectView(frame: container.bounds)
        effectView.material = .windowBackground
        effectView.blendingMode = .behindWindow
        effectView.state = .followsWindowActiveState
        effectView.autoresizingMask = [.width, .height]
        container.addSubview(effectView)

        let hosting = NSHostingView(rootView: FrostedWindowContentScrim { rootView })
        hosting.translatesAutoresizingMaskIntoConstraints = false
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        container.addSubview(hosting)

        window.contentView = container

        // Pin SwiftUI strictly below the native titlebar using AppKit's contentLayoutGuide.
        if let layoutGuide = window.contentLayoutGuide as? NSLayoutGuide {
            NSLayoutConstraint.activate([
                hosting.topAnchor.constraint(equalTo: layoutGuide.topAnchor),
                hosting.leadingAnchor.constraint(equalTo: layoutGuide.leadingAnchor),
                hosting.trailingAnchor.constraint(equalTo: layoutGuide.trailingAnchor),
                hosting.bottomAnchor.constraint(equalTo: layoutGuide.bottomAnchor),
            ])
        } else {
            NSLayoutConstraint.activate([
                hosting.topAnchor.constraint(equalTo: container.topAnchor, constant: 28),
                hosting.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                hosting.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                hosting.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            ])
        }

        self.window = window
        self.effectView = effectView

        applyAppearance()
        accessibilityObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: NSWorkspace.shared,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.applyAppearance()
            }
        }
    }

    deinit {
        if let accessibilityObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(accessibilityObserver)
        }
    }

    func applyAppearance() {
        window.standardWindowButton(.closeButton)?.isHidden = false
        window.standardWindowButton(.miniaturizeButton)?.isHidden = false
        window.standardWindowButton(.zoomButton)?.isHidden = false

        if NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
            effectView.isHidden = true
            window.isOpaque = true
            window.backgroundColor = .windowBackgroundColor
        } else {
            effectView.isHidden = false
            window.isOpaque = false
            window.backgroundColor = .clear
        }
    }
}

/// Subtle adaptive semantic scrim for regular desktop windows (History, Settings).
/// Lowers background see-through while preserving frosted-glass feel; omitted under Reduce Transparency.
private struct FrostedWindowContentScrim<Content: View>: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                if !reduceTransparency {
                    Color(nsColor: .windowBackgroundColor).opacity(0.42)
                }
            }
    }
}
