import SwiftUI
import RefineCore
import RefineMacSystem

/// Compact top health overview strip inside Settings summarizing Accessibility, Fast/Slow models, and Update status.
struct SettingsHealthStripView: View {
    let bootstrap: AppBootstrap
    var onSelectTab: (SettingsTab, String?) -> Void

    @State private var isAccessibilityTrusted = AccessibilityPermission.isTrusted()

    var body: some View {
        GlassCard {
            HStack(spacing: 10) {
                Button {
                    if !isAccessibilityTrusted {
                        AccessibilityPermission.request()
                    }
                    onSelectTab(.shortcuts, "shortcuts.accessibility")
                } label: {
                    GlassStatusBadge(
                        text: isAccessibilityTrusted ? "辅助功能已授权" : "未授权辅助功能",
                        tone: isAccessibilityTrusted ? .positive : .warning
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("辅助功能权限状态")
                .accessibilityValue(isAccessibilityTrusted ? "已授权" : "未授权")
                .accessibilityHint("点击前往快捷键与权限设置")

                let hasModel = !(bootstrap.activeModelSummary?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                Button {
                    onSelectTab(.models, "models.routing")
                } label: {
                    GlassStatusBadge(
                        text: hasModel ? "模型就绪" : "未配置模型",
                        tone: hasModel ? .positive : .warning
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("模型就绪状态")
                .accessibilityValue(bootstrap.activeModelSummary ?? "未配置")
                .accessibilityHint("点击前往模型与路由设置")

                let updateReady = bootstrap.updateCoordinator.availableUpdate != nil
                Button {
                    if updateReady {
                        onSelectTab(.general, "general.updates")
                    } else {
                        Task { await bootstrap.updateCoordinator.checkForUpdates(manual: true) }
                    }
                } label: {
                    GlassStatusBadge(
                        text: updateReady ? "有可用更新" : "版本正常",
                        tone: updateReady ? .warning : .neutral
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("应用更新状态")
                .accessibilityHint("点击检查更新或前往更新设置")

                Spacer(minLength: 4)

                Text("⌘K 搜索设置")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear {
            isAccessibilityTrusted = AccessibilityPermission.isTrusted()
        }
    }
}
