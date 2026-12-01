import AppKit
import SwiftUI

/// Single-instance window controller for the History & Review Archive window.
/// Mirrors `SettingsWindowController` so menu bar clicks always bring up one window cleanly
/// without SwiftUI auto-opening a scene on launch.
@MainActor
final class HistoryWindowController {
    private let bootstrap: AppBootstrap
    private var window: NSWindow?
    private var didCenter = false
    nonisolated(unsafe) private var accessibilityObserver: NSObjectProtocol?

    init(bootstrap: AppBootstrap) {
        self.bootstrap = bootstrap
    }

    deinit {
        if let accessibilityObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(accessibilityObserver)
        }
    }

    func show() {
        let window = ensureWindow()
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
        NSApp.activate(ignoringOtherApps: true)
        if !didCenter {
            window.center()
            didCenter = true
        }
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }

    private func ensureWindow() -> NSWindow {
        if let window {
            applyTransparency(to: window)
            return window
        }

        let hosting = NSHostingController(rootView: HistoryView(bootstrap: bootstrap))
        let window = NSWindow(contentViewController: hosting)
        window.setContentSize(NSSize(width: 940, height: 620))
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.title = "历史"
        window.titleVisibility = .visible
        window.titlebarAppearsTransparent = true
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 820, height: 520)
        hosting.view.wantsLayer = true
        hosting.view.layer?.backgroundColor = NSColor.clear.cgColor

        applyTransparency(to: window)
        accessibilityObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: NSWorkspace.shared,
            queue: .main
        ) { [weak self, weak window] _ in
            MainActor.assumeIsolated {
                guard let self, let window else { return }
                self.applyTransparency(to: window)
            }
        }

        self.window = window
        return window
    }

    private func applyTransparency(to window: NSWindow) {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
            window.isOpaque = true
            window.backgroundColor = .windowBackgroundColor
        } else {
            window.isOpaque = false
            window.backgroundColor = .clear
        }
    }
}
