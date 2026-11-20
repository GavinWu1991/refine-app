import AppKit
import SwiftUI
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
        Settings {
            KeySetupView(bootstrap: delegate.bootstrap)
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
            openGuide()
        }
    }

    func openGuide() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
    }

    @objc
    private func windowWillClose(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            self?.returnToMenuBarIfIdle()
        }
    }

    private func returnToMenuBarIfIdle() {
        let hasVisibleWindow = NSApp.windows.contains { window in
            window.isVisible && !(window is FloatingPanel)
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
        if let error = bootstrap.launchError {
            Text(error)
        } else {
            Button("润色选中文本") {
                Task { await bootstrap.panel?.recapture() }
            }
            Button("历史") {
                NSApp.setActivationPolicy(.regular)
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "history")
            }
            Button("API Key…") {
                NSApp.setActivationPolicy(.regular)
                NSApp.activate(ignoringOtherApps: true)
                NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
            }
            Divider()
            if !bootstrap.setupComplete {
                Text("密钥引导未完成")
            }
            Text("热键 \(GlobalShortcutStore.current.display)")
            Button("退出") {
                NSApp.terminate(nil)
            }
        }
    }
}
