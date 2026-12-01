import AppKit
import SwiftUI

enum SettingsTab: String, CaseIterable, Equatable {
    case general
    case privacy

    var title: String {
        switch self {
        case .general: return "常规与模型"
        case .privacy: return "隐私与脱敏"
        }
    }
}

@MainActor
@Observable
final class SettingsNavigationState {
    var selectedTab: SettingsTab = .general
}

/// Single-instance window controller for LLM configuration and app settings.
/// Replaces `showSettingsWindow:`, which fails silently on macOS 14+ in `LSUIElement` / `MenuBarExtra` apps.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let bootstrap: AppBootstrap
    let navigation = SettingsNavigationState()
    private var window: NSWindow?
    private var didCenter = false
    nonisolated(unsafe) private var accessibilityObserver: NSObjectProtocol?

    init(bootstrap: AppBootstrap) {
        self.bootstrap = bootstrap
        super.init()
    }

    deinit {
        if let accessibilityObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(accessibilityObserver)
        }
    }

    func show(tab: SettingsTab? = nil) {
        if let tab {
            navigation.selectedTab = tab
        }
        let window = ensureWindow()
        bootstrap.keys?.refreshSystemState()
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

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 640),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "大模型配置与设置"
        window.titleVisibility = .visible
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 500, height: 520)
        window.delegate = self

        let hosting = NSHostingView(rootView: KeySetupView(bootstrap: bootstrap, navigation: navigation))
        hosting.autoresizingMask = [.width, .height]
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        window.contentView = hosting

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

    func windowWillClose(_ notification: Notification) {
        bootstrap.keys?.cancelPendingCheck()
        bootstrap.keys?.shortcuts.stop()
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
