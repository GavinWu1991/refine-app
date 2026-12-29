import AppKit
import Foundation
import RefineMacSystem

public enum RefineAppRunner {
    @MainActor
    public static func run() {
        if CommandLine.arguments.contains("--check-tcc") {
            let trusted = AccessibilityPermission.isTrusted()
            fputs("TCC_TRUSTED=\(trusted ? "true" : "false")\n", stdout)
            fflush(stdout)
            exit(trusted ? 0 : 20)
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) {
            app.run()
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let bootstrap = AppBootstrap()
    private var statusBar: StatusBarController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.applicationIconImage = AppBrandIcon.applicationIconImage()
        if NSApp.activationPolicy() != .accessory {
            NSApp.setActivationPolicy(.accessory)
        }
        installMainMenu()
        bootstrap.start()
        statusBar = StatusBarController(bootstrap: bootstrap)
        bootstrap.statusBar = statusBar
        bootstrap.history?.onReviewStateChanged = { [weak bootstrap] in
            bootstrap?.refreshReviewBadge()
        }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(windowWillClose(_:)),
            name: NSWindow.willCloseNotification,
            object: nil
        )
        DispatchQueue.main.async { [weak self] in
            self?.bootstrap.presentOnboardingIfNeededOnLaunch()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            bootstrap.openSettings()
        }
        return true
    }

    @objc
    func openSettingsFromMenu() {
        bootstrap.openSettings()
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
        if !hasVisibleWindow, NSApp.activationPolicy() != .accessory {
            NSApp.setActivationPolicy(.accessory)
        }
        if !hasVisibleWindow {
            bootstrap.notifyEnteredIdleWindowState()
        } else {
            bootstrap.cancelIdleMaintenance()
        }
        statusBar?.ensureVisible()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    private func installMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: "Refine")
        let settingsItem = NSMenuItem(
            title: "模型与设置…",
            action: #selector(openSettingsFromMenu),
            keyEquivalent: ","
        )
        settingsItem.target = self
        appMenu.addItem(settingsItem)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "隐藏 Refine", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = NSMenuItem(
            title: "隐藏其他",
            action: #selector(NSApplication.hideOtherApplications(_:)),
            keyEquivalent: "h"
        )
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(hideOthers)
        appMenu.addItem(withTitle: "全部显示", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "退出 Refine", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = NSMenuItem(title: "重做", action: Selector(("redo:")), keyEquivalent: "z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redoItem)
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }
}
