import AppKit
import SwiftUI

enum SettingsTabGroup: String, CaseIterable, Identifiable, Equatable {
    case system
    case aiAndContent

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "基础与系统"
        case .aiAndContent: return "AI 与内容"
        }
    }

    var tabs: [SettingsTab] {
        SettingsTab.allCases.filter { $0.group == self }
    }
}

enum SettingsTab: String, CaseIterable, Identifiable, Equatable {
    case general
    case shortcuts
    case models
    case styles
    case voiceProfile
    case privacy

    var id: String { rawValue }

    var group: SettingsTabGroup {
        switch self {
        case .general, .shortcuts:
            return .system
        case .models, .styles, .voiceProfile, .privacy:
            return .aiAndContent
        }
    }

    var title: String {
        switch self {
        case .general: return "通用与交互"
        case .shortcuts: return "快捷键与权限"
        case .models: return "模型与路由"
        case .styles: return "润色风格"
        case .voiceProfile: return "表达画像"
        case .privacy: return "隐私与脱敏"
        }
    }

    var subtitle: String {
        switch self {
        case .general: return "候选框默认档位、按应用记忆、回车行为与差异对比模式"
        case .shortcuts: return "全局唤起热键录制与系统辅助功能授权状态"
        case .models: return "模型平台预设、Login Keychain 密钥与双循环路由"
        case .styles: return "内置与自定义润色风格管理"
        case .voiceProfile: return "个人英语表达偏好与软约束规则"
        case .privacy: return "本地敏感信息脱敏规则与自定义词库"
        }
    }

    var icon: String {
        switch self {
        case .general: return "slider.horizontal.3"
        case .shortcuts: return "command"
        case .models: return "cpu"
        case .styles: return "sparkles"
        case .voiceProfile: return "person.text.rectangle"
        case .privacy: return "hand.raised"
        }
    }

    var shortcutDigit: KeyEquivalent {
        switch self {
        case .general: return "1"
        case .shortcuts: return "2"
        case .models: return "3"
        case .styles: return "4"
        case .voiceProfile: return "5"
        case .privacy: return "6"
        }
    }
}

enum StylesSettingsAnchor: String, Equatable, Hashable {
    case styleOrdering
    case sceneTones
}

@MainActor
@Observable
final class SettingsNavigationState {
    var selectedTab: SettingsTab = .general
    var stylesAnchor: StylesSettingsAnchor?
    var highlightedItemID: String?
    private var highlightClearTask: Task<Void, Never>?

    func highlightItem(_ id: String?) {
        highlightClearTask?.cancel()
        highlightClearTask = nil
        highlightedItemID = id
        guard let id else { return }
        highlightClearTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .seconds(2))
            } catch {
                return
            }
            guard let self, !Task.isCancelled, self.highlightedItemID == id else { return }
            self.highlightedItemID = nil
        }
    }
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

    func show(tab: SettingsTab? = nil, highlightItemID: String? = nil) {
        if let tab {
            navigation.selectedTab = tab
        }
        if let highlightItemID {
            navigation.highlightItem(highlightItemID)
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
            contentSize: NSSize(width: 740, height: 640),
            minSize: NSSize(width: 660, height: 540),
            delegate: self,
            rootView: KeySetupView(bootstrap: bootstrap, navigation: navigation)
        )
        self.host = created
        return created
    }

    func windowWillClose(_ notification: Notification) {
        bootstrap.keys?.cancelPendingCheck()
        bootstrap.keys?.shortcuts.stop()
        guard let closing = notification.object as? NSWindow else { return }
        DispatchQueue.main.async { [weak self, weak closing] in
            guard let self, let closing, self.host?.window === closing else { return }
            self.host = nil
            self.didCenter = false
        }
    }
}
