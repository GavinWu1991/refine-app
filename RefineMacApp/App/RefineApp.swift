import AppKit
import SwiftUI
import RefineCore
import RefineMacSystem

@main
struct RefineApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra("Refine", systemImage: "text.badge.checkmark") {
            MenuBarMenu(bootstrap: delegate.bootstrap)
        }
        Window("历史", id: "history") {
            HistoryView(bootstrap: delegate.bootstrap)
        }
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("模型与设置…") {
                    delegate.bootstrap.openSettings()
                }
                .keyboardShortcut(",", modifiers: .command)
            }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let bootstrap = AppBootstrap()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        bootstrap.start()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(windowWillClose(_:)),
            name: NSWindow.willCloseNotification,
            object: nil
        )
        if !bootstrap.setupComplete {
            DispatchQueue.main.async { [weak self] in
                self?.bootstrap.openSettings()
            }
        }
    }

    func openGuide() {
        bootstrap.openSettings()
    }

    @objc
    private func windowWillClose(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            self?.returnToMenuBarIfIdle()
        }
    }

    private func returnToMenuBarIfIdle() {
        let hasVisibleWindow = NSApp.windows.contains { window in
            window.isVisible
                && !(window is FloatingPanel)
                && window.level == .normal
                && window.canBecomeMain
        }
        if !hasVisibleWindow {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

struct MenuBarMenu: View {
    @Environment(\.openWindow) private var openWindow
    let bootstrap: AppBootstrap

    var body: some View {
        if let error = bootstrap.launchError, !error.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            ForEach(
                GuideStatus.menuLines(activeSummary: nil, accessibilityGranted: true, launchError: error),
                id: \.self
            ) { line in
                Text(line)
            }
        } else {
            Button("润色选中文本") {
                Task { await bootstrap.panel?.recapture() }
            }
            Button("历史") {
                NSApp.setActivationPolicy(.regular)
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "history")
            }
            Button("模型与设置…") {
                bootstrap.openSettings()
            }
            Divider()
            ForEach(
                GuideStatus.menuLines(
                    activeSummary: bootstrap.activeModelSummary,
                    accessibilityGranted: AccessibilityPermission.isTrusted()
                ),
                id: \.self
            ) { line in
                Text(line)
            }
            Text("热键 \(GlobalShortcutStore.current.display)")
            Button("退出") {
                NSApp.terminate(nil)
            }
        }
    }
}
