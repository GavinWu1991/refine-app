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

            RefineHairline()

            RefineSettingsRow(
                title: "自动场景语气推荐",
                description: "按前台应用选择开头的内置语气，可被手动选择、应用覆盖和记住的档取代"
            ) {
                Toggle("自动场景语气推荐", isOn: Binding(
                    get: { candidatePreferences.preferences.enableAutoSceneDetection },
                    set: { next in candidatePreferences.update { $0.enableAutoSceneDetection = next } }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
            }

            RefineHairline()

            RefineSettingsRow(
                title: "地道表达自动跳过",
                description: "原文已经通顺时直接提示无需改写，不再生成一版新文本"
            ) {
                Toggle("地道表达自动跳过", isOn: Binding(
                    get: { candidatePreferences.preferences.enableSkipDetection },
                    set: { next in candidatePreferences.update { $0.enableSkipDetection = next } }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
            }
        }

        RefineSettingsGroup(icon: "app.badge", title: "场景语气") {
            ForEach(SceneToneCatalog.apps) { app in
                RefineSettingsRow(
                    title: app.displayName,
                    description: "推荐 \(app.recommendedTone.title)"
                ) {
                    Picker(app.displayName, selection: sceneOverrideBinding(for: app.id)) {
                        Text("跟随推荐").tag("auto")
                        Text(TonePreset.casual.title).tag(TonePreset.casual.rawValue)
                        Text(TonePreset.technical.title).tag(TonePreset.technical.rawValue)
                        Text(TonePreset.formal.title).tag(TonePreset.formal.rawValue)
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 140)
                }
                if app.id != SceneToneCatalog.apps.last?.id {
                    RefineHairline()
                }
            }
        }
    }

    private func sceneOverrideBinding(for appID: String) -> Binding<String> {
        Binding(
            get: {
                candidatePreferences.preferences.sceneToneOverrides[appID]?.rawValue ?? "auto"
            },
            set: { raw in
                candidatePreferences.update { prefs in
                    if raw == "auto" {
                        prefs.sceneToneOverrides.removeValue(forKey: appID)
                    } else if let tone = TonePreset(rawValue: raw) {
                        prefs.sceneToneOverrides[appID] = tone
                    }
                }
            }
        )
    }
}
