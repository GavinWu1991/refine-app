import SwiftUI
import RefineMacSystem

struct ShortcutsAndPermissionsView: View {
    @Bindable var model: KeySetupModel
    @Bindable var shortcuts: ShortcutRecorderModel
    @Bindable var syntaxFixShortcuts: ShortcutRecorderModel
    @Bindable var translateShortcuts: ShortcutRecorderModel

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

            RefineSettingsRow(
                title: "语法纠错快捷键",
                description: "默认不绑定。需要带上 Command 或 Control，且不能与润色快捷键相同"
            ) {
                Button(syntaxFixShortcuts.isRecording ? "请按下组合键…" : syntaxFixShortcuts.display) {
                    syntaxFixShortcuts.begin()
                }
                .buttonStyle(.glass)
            }

            if let syntaxMessage = syntaxFixShortcuts.message {
                GlassNoticeBanner(syntaxMessage, tone: .warning, icon: "exclamationmark.triangle")
                    .padding(.horizontal, 14)
                    .padding(.bottom, 10)
            }

            RefineHairline()

            RefineSettingsRow(
                title: "划词翻译快捷键",
                description: "默认 ⇧⌘T。需要带上 Command 或 Control，且不能与润色或语法纠错快捷键相同"
            ) {
                HStack(spacing: 6) {
                    Button(translateShortcuts.isRecording ? "请按下组合键…" : translateShortcuts.display) {
                        translateShortcuts.begin()
                    }
                    .buttonStyle(.glass)

                    if translateShortcuts.isTranslateEnabled {
                        Button("停用") {
                            translateShortcuts.disableTranslate()
                        }
                        .buttonStyle(.glass)
                    }

                    if !translateShortcuts.isTranslateEnabled || translateShortcuts.display != "⇧⌘T" {
                        Button("恢复默认") {
                            translateShortcuts.resetTranslateToDefault()
                        }
                        .buttonStyle(.glass)
                    }
                }
            }

            if let translateMessage = translateShortcuts.message {
                GlassNoticeBanner(translateMessage, tone: .warning, icon: "exclamationmark.triangle")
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
