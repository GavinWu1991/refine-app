import AppKit
import SwiftUI

/// Menu-bar apps (`LSUIElement`) create the history window without the standard
/// title-bar buttons. Restore close, minimize, and zoom once the view is in a window.
struct MainWindowChrome: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        MainWindowChromeView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

private final class MainWindowChromeView: NSView {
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
        window.styleMask.formUnion([.titled, .closable, .miniaturizable, .resizable])
        window.titleVisibility = .visible
        window.titlebarAppearsTransparent = false
        window.standardWindowButton(.closeButton)?.isHidden = false
        window.standardWindowButton(.miniaturizeButton)?.isHidden = false
        window.standardWindowButton(.zoomButton)?.isHidden = false
    }
}
