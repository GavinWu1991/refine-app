import AppKit
import SwiftUI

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
            SettingsLink {
                Text("API Key…")
            }
            Divider()
            Text("默认热键 ⌘⇧R")
            Button("退出") {
                NSApp.terminate(nil)
            }
        }
    }
}
