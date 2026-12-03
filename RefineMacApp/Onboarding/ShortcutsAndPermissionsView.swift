import SwiftUI
import RefineMacSystem

struct ShortcutsAndPermissionsView: View {
    @Bindable var model: KeySetupModel
    @Bindable var shortcuts: ShortcutRecorderModel

    var body: some View {
        RefineSettingsGroup(icon: "gearshape", title: "系统集成") {
            RefineSettingsRow(title: "唤起快捷键") {
                Button(shortcuts.isRecording ? "请按下组合键…" : shortcuts.display) {
                    shortcuts.begin()
                }
                .buttonStyle(.glass)
            }

            if let shortcutMessage = shortcuts.message {
                GlassNoticeBanner(shortcutMessage, tone: .warning, icon: "exclamationmark.triangle")
                    .padding(.horizontal, 14)
                    .padding(.bottom, 10)
            }

            RefineHairline()

            RefineSettingsRow(title: "辅助功能") {
                HStack(spacing: 6) {
                    GlassStatusBadge(
                        text: model.accessibilityTrusted ? "已授权" : "未授权",
                        tone: model.accessibilityTrusted ? .positive : .warning
                    )
                    if !model.accessibilityTrusted {
                        Button("前往设置") {
                            AccessibilityPermission.request()
                        }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                    }
                    Button("刷新") {
                        model.refreshSystemState()
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                }
            }
        }
    }
}
