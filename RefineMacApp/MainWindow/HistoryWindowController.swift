import AppKit
import SwiftUI

/// Single-instance window controller for the History & Review Archive window.
/// Uses `FrostedWindowHost` so the standard Close / Minimize / Zoom traffic lights are always
/// visible and the frosted-glass backdrop fills the entire window including the titlebar.
@MainActor
final class HistoryWindowController {
    private let bootstrap: AppBootstrap
    private var host: FrostedWindowHost?
    private var didCenter = false

    init(bootstrap: AppBootstrap) {
        self.bootstrap = bootstrap
    }

    func show() {
        let host = ensureHost()
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
        NSApp.activate(ignoringOtherApps: true)
        host.applyAppearance()
        if !didCenter {
            host.window.center()
            didCenter = true
        }
        host.window.makeKeyAndOrderFront(nil)
        host.window.orderFrontRegardless()
    }

    private func ensureHost() -> FrostedWindowHost {
        if let host {
            host.applyAppearance()
            return host
        }
        let created = FrostedWindowHost(
            title: "历史",
            contentSize: NSSize(width: 940, height: 620),
            minSize: NSSize(width: 820, height: 520),
            rootView: HistoryView(bootstrap: bootstrap)
        )
        self.host = created
        return created
    }
}
