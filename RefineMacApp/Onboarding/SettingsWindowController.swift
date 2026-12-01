import AppKit
import SwiftUI

enum SettingsTab: String, CaseIterable, Equatable {
    case general
    case styles
    case voiceProfile
    case privacy

    var title: String {
        switch self {
        case .general: return "常规与模型"
        case .styles: return "润色风格"
        case .voiceProfile: return "表达画像"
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
    private var host: FrostedWindowHost?
    private var didCenter = false

    init(bootstrap: AppBootstrap) {
        self.bootstrap = bootstrap
        super.init()
    }

    func show(tab: SettingsTab? = nil) {
        if let tab {
            navigation.selectedTab = tab
        }
        let host = ensureHost()
        bootstrap.keys?.refreshSystemState()
        NSApp.setActivationPolicy(.regular)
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
            title: "大模型配置与设置",
            contentSize: NSSize(width: 620, height: 680),
            minSize: NSSize(width: 560, height: 540),
            delegate: self,
            rootView: KeySetupView(bootstrap: bootstrap, navigation: navigation)
        )
        self.host = created
        return created
    }

    func windowWillClose(_ notification: Notification) {
        bootstrap.keys?.cancelPendingCheck()
        bootstrap.keys?.shortcuts.stop()
    }
}
