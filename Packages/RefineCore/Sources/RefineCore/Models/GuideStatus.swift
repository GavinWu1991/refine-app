import Foundation

/// Pure formatting helpers for onboarding and menu-bar status copy.
public enum GuideStatus {
    /// Notice displayed beside the draft editor when the hotkey is triggered without Accessibility permission.
    public static let unauthorizedShortcutNotice =
        "需要辅助功能权限才能读取其他应用里的选中文字。可以先在草稿里输入，或前往系统设置开启权限。"

    /// Builds the shared active model summary (`提供商名 · 模型名`), or `nil` when `modelName` is blank.
    public static func summary(providerName: String, modelName: String) -> String? {
        let trimmedModel = modelName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedModel.isEmpty else { return nil }
        let trimmedProvider = providerName.trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(trimmedProvider) · \(trimmedModel)"
    }

    /// The model status line for the menu bar.
    public static func menuModelLine(activeSummary: String?) -> String {
        if let activeSummary, !activeSummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "当前模型：\(activeSummary)"
        }
        return "模型配置未完成"
    }

    /// The Accessibility warning line for the menu bar, or `nil` when permission is granted.
    public static func menuAccessibilityLine(accessibilityGranted: Bool) -> String? {
        accessibilityGranted ? nil : "辅助功能未授权"
    }

    /// All status lines shown in the menu bar. When `launchError` is non-empty, it occupies the menu alone.
    public static func menuLines(
        activeSummary: String?,
        accessibilityGranted: Bool,
        launchError: String? = nil
    ) -> [String] {
        if let launchError, !launchError.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return [launchError]
        }
        var lines = [menuModelLine(activeSummary: activeSummary)]
        if let permissionLine = menuAccessibilityLine(accessibilityGranted: accessibilityGranted) {
            lines.append(permissionLine)
        }
        return lines
    }

    /// The top status line shown in Settings (`KeySetupView`).
    public static func settingsStatus(activeSummary: String?) -> String {
        if let activeSummary, !activeSummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "当前生效：\(activeSummary)"
        }
        return "模型配置未完成"
    }
}
