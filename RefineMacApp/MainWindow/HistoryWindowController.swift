import AppKit
import SwiftUI

/// Single-instance window controller for the History & Review Archive window.
/// Uses `FrostedWindowHost` so the standard Close / Minimize / Zoom traffic lights are always
/// visible and the frosted-glass backdrop fills the entire window including the titlebar.
@MainActor
final class HistoryWindowController: NSObject, NSWindowDelegate {
    private static let autosaveName = "RefineHistoryWindow"
    private static let defaultContentSize = NSSize(width: 1200, height: 780)
    private static let minimumContentSize = NSSize(width: 960, height: 620)

    private let bootstrap: AppBootstrap
    private var host: FrostedWindowHost?
    private var didPositionInitially = false

    init(bootstrap: AppBootstrap) {
        self.bootstrap = bootstrap
        super.init()
    }

    func show() {
        let host = ensureHost()
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
        NSApp.activate(ignoringOtherApps: true)
        host.applyAppearance()
        if !didPositionInitially {
            let restored = host.window.setFrameUsingName(Self.autosaveName)
            if !restored {
                let clamped = Self.clampedInitialSize(for: host.window.screen ?? NSScreen.main ?? NSScreen.screens.first)
                host.window.setContentSize(clamped)
                host.window.center()
            }
            host.window.setFrameAutosaveName(Self.autosaveName)
            didPositionInitially = true
        }
        host.window.makeKeyAndOrderFront(nil)
        host.window.orderFrontRegardless()
    }

    private func ensureHost() -> FrostedWindowHost {
        if let host {
            host.applyAppearance()
            return host
        }
        let initialSize = Self.clampedInitialSize(for: NSScreen.main ?? NSScreen.screens.first)
        let minSize = Self.clampedMinSize(for: NSScreen.main ?? NSScreen.screens.first)
        let created = FrostedWindowHost(
            title: "历史",
            contentSize: initialSize,
            minSize: minSize,
            delegate: self,
            rootView: HistoryView(bootstrap: bootstrap)
        )
        self.host = created
        return created
    }

    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow else { return }
        closing.saveFrame(usingName: Self.autosaveName)
        bootstrap.history?.releaseHeavyCaches()
        DispatchQueue.main.async { [weak self, weak closing] in
            guard let self, let closing, self.host?.window === closing else { return }
            self.host = nil
            self.didPositionInitially = false
        }
    }

    static func clampedInitialSize(for screen: NSScreen?) -> NSSize {
        guard let visible = screen?.visibleFrame else {
            return defaultContentSize
        }
        let maxW = max(320, visible.width - 80)
        let maxH = max(320, visible.height - 80)
        let width = min(defaultContentSize.width, maxW)
        let height = min(defaultContentSize.height, maxH)
        return NSSize(width: floor(width), height: floor(height))
    }

    static func clampedMinSize(for screen: NSScreen?) -> NSSize {
        guard let visible = screen?.visibleFrame else {
            return minimumContentSize
        }
        let maxW = max(320, visible.width - 80)
        let maxH = max(320, visible.height - 80)
        return NSSize(
            width: floor(min(minimumContentSize.width, maxW)),
            height: floor(min(minimumContentSize.height, maxH))
        )
    }
}
