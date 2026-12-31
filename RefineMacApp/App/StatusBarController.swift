import AppKit
import RefineCore
import RefineMacSystem

/// AppKit-managed menu bar status item (`NSStatusItem`).
///
/// Replaces SwiftUI `MenuBarExtra`, which can silently disappear on macOS 14+ / 26+ when
/// `NSApp.setActivationPolicy` toggles between `.accessory` and `.regular` or when macOS
/// persists a stale `NSStatusItem Visible` preference.
@MainActor
final class StatusBarController: NSObject, NSMenuDelegate {
    private let bootstrap: AppBootstrap
    private let statusItem: NSStatusItem
    private let menu: NSMenu

    init(bootstrap: AppBootstrap) {
        self.bootstrap = bootstrap
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        self.menu = NSMenu()
        super.init()

        statusItem.behavior = []
        statusItem.isVisible = true
        configureButton()

        menu.autoenablesItems = false
        menu.delegate = self
        statusItem.menu = menu
    }

    /// Re-asserts visibility after activation policy transitions so the status item never drops.
    func ensureVisible() {
        if statusItem.button?.image == nil && (statusItem.button?.title.isEmpty ?? true) {
            configureButton()
        }
        refreshReviewBadge()
        statusItem.isVisible = true
    }

    func refreshReviewBadge() {
        guard let button = statusItem.button else { return }
        let prefs = bootstrap.candidatePreferences.preferences
        let showBadge = prefs.showReviewDueBadge
        let isPaused = ReviewBadgePausePolicy.isPaused(preferences: prefs)
        let count = bootstrap.history?.reviewDueCount ?? 0
        if showBadge, !isPaused, count > 0 {
            statusItem.length = NSStatusItem.variableLength
            button.title = "待温习 \(count)"
            button.imagePosition = .imageLeading
            button.toolTip = "Refine · 待温习 \(count)"
        } else {
            statusItem.length = NSStatusItem.squareLength
            button.title = ""
            button.imagePosition = .imageOnly
            button.toolTip = isPaused ? "Refine（待温习角标已暂停）" : "Refine"
        }
    }

    private func configureButton() {
        guard let button = statusItem.button else { return }
        button.image = AppBrandIcon.statusBarTemplateImage()
        button.imageScaling = .scaleProportionallyDown
        button.title = ""
        button.imagePosition = .imageOnly
        button.toolTip = "Refine"
        refreshReviewBadge()
    }

    // MARK: - NSMenuDelegate

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        if let error = bootstrap.launchError,
           !error.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let lines = GuideStatus.menuLines(
                activeSummary: nil,
                accessibilityGranted: true,
                launchError: error
            )
            for line in lines {
                menu.addItem(infoItem(line))
            }
            menu.addItem(.separator())
            menu.addItem(actionItem("退出", action: #selector(quitApp)))
            return
        }

        // Group 1: High-frequency actions
        menu.addItem(actionItem("润色选中文本", action: #selector(polishSelection)))
        let copyLastItem = actionItem("复制上一条润色结果", action: #selector(copyLastPolishResult))
        copyLastItem.isEnabled = !(bootstrap.lastCompletedPolishResult?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        menu.addItem(copyLastItem)
        menu.addItem(.separator())

        // Group 2: Quick learning & Review Badge Do Not Disturb
        menu.addItem(actionItem("历史与复盘", action: #selector(openHistory)))
        let dueCount = bootstrap.history?.reviewDueCount ?? 0
        let reviewTitle = dueCount > 0 ? "今日待温习 (\(dueCount))" : "今日待温习"
        menu.addItem(actionItem(reviewTitle, action: #selector(openReviewPractice)))

        let pauseMenuItem = NSMenuItem(title: "暂停待温习角标", action: nil, keyEquivalent: "")
        let pauseSubmenu = NSMenu()
        pauseSubmenu.autoenablesItems = false
        let prefs = bootstrap.candidatePreferences.preferences
        if let pausedUntil = ReviewBadgePausePolicy.pausedUntilDate(from: prefs) {
            let formatter = DateFormatter()
            formatter.timeStyle = .short
            formatter.dateStyle = .none
            pauseSubmenu.addItem(infoItem("已暂停至 \(formatter.string(from: pausedUntil))"))
            pauseSubmenu.addItem(.separator())
            pauseSubmenu.addItem(actionItem("恢复待温习角标", action: #selector(resumeReviewBadge)))
        }
        pauseSubmenu.addItem(actionItem("暂停 1 小时", action: #selector(pauseReviewBadgeOneHour)))
        pauseSubmenu.addItem(actionItem("暂停直到明天", action: #selector(pauseReviewBadgeUntilTomorrow)))
        pauseMenuItem.submenu = pauseSubmenu
        menu.addItem(pauseMenuItem)
        menu.addItem(.separator())

        // Group 3: Settings & read-only status info
        menu.addItem(actionItem("模型与设置…", action: #selector(openSettings)))
        menu.addItem(actionItem("新手引导…", action: #selector(openOnboarding)))
        menu.addItem(actionItem("检查更新…", action: #selector(checkForUpdates)))
        menu.addItem(.separator())

        let statusLines = GuideStatus.menuLines(
            activeSummary: bootstrap.activeModelSummary,
            accessibilityGranted: AccessibilityPermission.isTrusted()
        )
        for line in statusLines {
            menu.addItem(infoItem(line))
        }
        menu.addItem(infoItem("热键 \(GlobalShortcutStore.current.display)"))
        menu.addItem(.separator())

        // Group 4: Quit
        menu.addItem(actionItem("退出", action: #selector(quitApp)))
    }

    private func actionItem(_ title: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.isEnabled = true
        return item
    }

    private func infoItem(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    @objc
    private func polishSelection() {
        Task { await bootstrap.panel?.recapture() }
    }

    @objc
    private func copyLastPolishResult() {
        _ = bootstrap.copyLastPolishResult()
    }

    @objc
    private func openHistory() {
        bootstrap.openHistory()
    }

    @objc
    private func openReviewPractice() {
        bootstrap.openHistory(section: .reviewPractice)
    }

    @objc
    private func pauseReviewBadgeOneHour() {
        bootstrap.pauseReviewBadgeOneHour()
    }

    @objc
    private func pauseReviewBadgeUntilTomorrow() {
        bootstrap.pauseReviewBadgeUntilTomorrow()
    }

    @objc
    private func resumeReviewBadge() {
        bootstrap.resumeReviewBadge()
    }

    @objc
    private func openSettings() {
        bootstrap.openSettings()
    }

    @objc
    private func openOnboarding() {
        bootstrap.openOnboardingWizard(manual: true)
    }

    @objc
    private func checkForUpdates() {
        Task { await bootstrap.updateCoordinator.checkForUpdates(manual: true) }
    }

    @objc
    private func quitApp() {
        NSApp.terminate(nil)
    }
}
