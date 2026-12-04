import SwiftUI
import RefineCore

struct GeneralSettingsView: View {
    var candidatePreferences: CandidatePreferenceStore
    var styleLibrary: StyleLibraryModel?
    var onManageStyles: () -> Void

    var body: some View {
        RefineSettingsGroup(icon: "text.bubble", title: "候选框与交互") {
            let quickStyles = styleLibrary?.catalog.quickStyles ?? PolishStyle.builtIns
            let validDefaultID = candidatePreferences.preferences.resolvedQuickStyleID(
                for: nil,
                quickCandidateIDs: quickStyles.map(\.id)
            )
            RefineSettingsRow(
                title: "默认档",
                description: "按下热键时先流式生成该档，可在「润色风格」自定义并排序前 3 位"
            ) {
                HStack(spacing: GlassMetrics.controlSpacing) {
                    RefineSegmentedControl(
                        selection: validDefaultID,
                        options: quickStyles.map { style in
                            .init(value: style.id, label: String(style.name.prefix(8)))
                        },
                        onSelect: { nextID in
                            candidatePreferences.update { prefs in
                                prefs.defaultStyleID = nextID
                                if let builtin = PolishStyleID.builtinTone(for: nextID) {
                                    prefs.defaultTone = builtin
                                }
                            }
                        }
                    )

                    if styleLibrary != nil {
                        Button("管理风格…") {
                            onManageStyles()
                        }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                    }
                }
            }

            RefineHairline()

            RefineSettingsRow(
                title: "回车动作",
                description: "⇧↩ 自动作为另一项动作"
            ) {
                RefineSegmentedControl(
                    selection: candidatePreferences.preferences.returnCopies,
                    options: [
                        .init(value: true, label: "复制"),
                        .init(value: false, label: "写回原文"),
                    ],
                    onSelect: { next in candidatePreferences.update { $0.returnCopies = next } }
                )
            }

            RefineHairline()

            RefineSettingsRow(
                title: "默认对比",
                description: "候选框内随时按 ⌘D 循环切换"
            ) {
                RefineSegmentedControl(
                    selection: candidatePreferences.preferences.diffMode,
                    options: DiffDisplayMode.allCases.map { .init(value: $0, label: $0.title) },
                    onSelect: { next in candidatePreferences.update { $0.diffMode = next } }
                )
            }

            RefineHairline()

            RefineSettingsRow(
                title: "纠错作为候选框常驻首档",
                description: "用润色快捷键唤起时，语法纠错排在第一个档位"
            ) {
                Toggle("纠错作为候选框常驻首档", isOn: Binding(
                    get: { candidatePreferences.preferences.pinSyntaxFixFirst },
                    set: { next in candidatePreferences.update { $0.pinSyntaxFixFirst = next } }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
            }

            RefineHairline()

            RefineSettingsRow(
                title: "按应用记住档",
                description: "采纳后记住当前应用偏好，下次唤起自动选中"
            ) {
                Toggle("按应用记住档", isOn: Binding(
                    get: { candidatePreferences.preferences.rememberPerApp },
                    set: { next in candidatePreferences.update { $0.rememberPerApp = next } }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
            }
        }
    }
}
