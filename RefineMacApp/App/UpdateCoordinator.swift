import AppKit
import Foundation
import RefineCore
import RefineMacSystem

@MainActor
@Observable
final class UpdateCoordinator {
    private(set) var isChecking = false
    private(set) var availableUpdate: ReleaseManifest?
    private(set) var statusMessage: String?
    private(set) var lastCheckedAt: Date?
    private(set) var needsAccessibilityReauth = false

    private let checker: UpdateChecker
    private let currentVersionProvider: @Sendable () -> String
    private let defaults: UserDefaults
    private var backgroundLoopTask: Task<Void, Never>?

    private enum Keys {
        static let etag = "refine.updates.etag"
        static let lastPromptedVersion = "refine.updates.lastPromptedVersion"
        static let lastCheckedAt = "refine.updates.lastCheckedAt"
    }

    init(
        checker: UpdateChecker = UpdateChecker(),
        defaults: UserDefaults = .standard,
        currentVersionProvider: @escaping @Sendable () -> String = {
            Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        }
    ) {
        self.checker = checker
        self.defaults = defaults
        self.currentVersionProvider = currentVersionProvider
        let ts = defaults.double(forKey: Keys.lastCheckedAt)
        if ts > 0 {
            self.lastCheckedAt = Date(timeIntervalSince1970: ts)
        }
        self.needsAccessibilityReauth = !AccessibilityPermission.isTrusted()
    }

    var currentVersionDisplay: String {
        currentVersionProvider()
    }

    func refreshAccessibilityStatus() {
        needsAccessibilityReauth = !AccessibilityPermission.isTrusted()
    }

    func scheduleBackgroundChecks() {
        guard backgroundLoopTask == nil else { return }
        backgroundLoopTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            while !Task.isCancelled {
                await self?.checkForUpdates(manual: false)
                try? await Task.sleep(for: .seconds(24 * 60 * 60))
            }
        }
    }

    func checkForUpdates(manual: Bool) async {
        guard !isChecking else { return }
        isChecking = true
        if manual {
            statusMessage = "正在检查更新…"
        }
        defer { isChecking = false }

        let etag = defaults.string(forKey: Keys.etag)
        let result = await checker.check(currentVersion: currentVersionProvider(), etag: etag)
        let now = Date()
        lastCheckedAt = now
        defaults.set(now.timeIntervalSince1970, forKey: Keys.lastCheckedAt)

        switch result {
        case .upToDate:
            availableUpdate = nil
            statusMessage = manual ? "已是最新版本（v\(currentVersionProvider())）。" : nil
            if manual {
                presentUpToDateAlert()
            }
        case .updateAvailable(let manifest, let newETag):
            if let newETag {
                defaults.set(newETag, forKey: Keys.etag)
            }
            availableUpdate = manifest
            statusMessage = "发现新版本 v\(manifest.version)"
            let lastPrompted = defaults.string(forKey: Keys.lastPromptedVersion)
            if manual || lastPrompted != manifest.version {
                defaults.set(manifest.version, forKey: Keys.lastPromptedVersion)
                presentUpdateAlert(for: manifest)
            }
        case .failed(let message):
            statusMessage = manual ? message : nil
            if manual {
                presentCheckFailedAlert(message: message)
            }
        }
    }

    func copyInstallCommand() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(RemoteEndpoints.installScriptCommand, forType: .string)
    }

    func openDownloadWebsite() {
        NSWorkspace.shared.open(RemoteEndpoints.websiteURL)
    }

    private func presentUpdateAlert(for manifest: ReleaseManifest) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "发现 Refine 新版本 v\(manifest.version)"
        var details = "当前版本：v\(currentVersionProvider())\n最新版本：v\(manifest.version)"
        if let notes = manifest.releaseNotes?.trimmingCharacters(in: .whitespacesAndNewlines), !notes.isEmpty {
            let truncated = notes.count > 500 ? String(notes.prefix(500)) + "…" : notes
            details += "\n\n更新说明：\n\(truncated)"
        }
        details += "\n\n提示：自签名版本升级后若快捷键取词未生效，请在「系统设置 → 隐私与安全性 → 辅助功能」移除旧项并重新勾选 Refine。"
        alert.informativeText = details
        alert.addButton(withTitle: "复制终端升级命令")
        alert.addButton(withTitle: "打开下载页")
        alert.addButton(withTitle: "稍后提醒")

        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            copyInstallCommand()
            statusMessage = "已复制升级命令到剪贴板，请在终端粘贴执行。"
        } else if response == .alertSecondButtonReturn {
            openDownloadWebsite()
        }
    }

    private func presentUpToDateAlert() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "当前已是最新版本"
        alert.informativeText = "Refine v\(currentVersionProvider()) 已是最新版本。"
        alert.addButton(withTitle: "好")
        alert.runModal()
    }

    private func presentCheckFailedAlert(message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "检查更新失败"
        alert.informativeText = message
        alert.addButton(withTitle: "好")
        alert.runModal()
    }
}
