import AppKit
import SwiftUI

/// Menu-bar apps (`LSUIElement`) create regular windows without standard controls or transparent
/// frosted-glass title bars. Restore window chrome and sync Reduce Transparency with AppKit.
struct MainWindowChrome: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        MainWindowChromeView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

private final class MainWindowChromeView: NSView {
    nonisolated(unsafe) private var accessibilityObserver: NSObjectProtocol?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        accessibilityObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: NSWorkspace.shared,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.restoreControls()
            }
        }
    }

    required init?(coder: NSCoder) {
        nil
    }

    deinit {
        if let accessibilityObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(accessibilityObserver)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        restoreControls()
        DispatchQueue.main.async { [weak self] in
            self?.restoreControls()
        }
    }

    private func restoreControls() {
        guard let window, !(window is FloatingPanel) else { return }
        NSApp.setActivationPolicy(.regular)
        window.styleMask.formUnion([.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView])
        window.titleVisibility = .visible
        window.titlebarAppearsTransparent = true
        window.standardWindowButton(.closeButton)?.isHidden = false
        window.standardWindowButton(.miniaturizeButton)?.isHidden = false
        window.standardWindowButton(.zoomButton)?.isHidden = false
        if NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
            window.isOpaque = true
            window.backgroundColor = .windowBackgroundColor
        } else {
            window.isOpaque = false
            window.backgroundColor = .clear
        }
    }
}
