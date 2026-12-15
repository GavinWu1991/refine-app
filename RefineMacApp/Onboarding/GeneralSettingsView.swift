import SwiftUI
import RefineCore

struct GeneralSettingsView: View {
    var candidatePreferences: CandidatePreferenceStore
    var styleLibrary: StyleLibraryModel?
    var updateCoordinator: UpdateCoordinator? = nil
    var onOpenStyleOrdering: () -> Void
    var onOpenSceneTones: () -> Void
    var onReviewPreferencesChanged: () -> Void = {}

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
            }

            RefineHairline()

            RefineSettingsRow(
                title: "自动场景语气推荐",
                description: "按前台应用选择开头的内置语气，可被手动选择、固定习惯和记住的档取代"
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
                title: "自动保存翻译历史",
                description: "关闭后不再自动记录划词翻译历史，仍可在浮窗手动收藏入个人素材本"
            ) {
                Toggle("自动保存翻译历史", isOn: Binding(
                    get: { candidatePreferences.preferences.autoSaveTranslationHistory },
                    set: { next in candidatePreferences.update { $0.autoSaveTranslationHistory = next } }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
            }

            Text("推荐图标只在当前档仍是这次自动推荐时出现。悬停会写出应用名和档名。")
                .font(RefineTheme.Font.rowDesc)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 14)
                .padding(.bottom, 4)

            HStack(spacing: GlassMetrics.controlSpacing) {
                if styleLibrary != nil {
                    RefineIconButton(
                        systemImage: "slider.horizontal.3",
                        tooltip: "管理润色风格与排序"
                    ) {
                        onOpenStyleOrdering()
                    }

                    RefineIconButton(
                        systemImage: "sparkles",
                        tooltip: "管理各应用自动场景语气"
                    ) {
                        onOpenSceneTones()
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 8)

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

            RefineHairline()

            RefineSettingsRow(
                title: "每日温习上限",
                description: "今日推荐不超过这个数量，超出的到期卡片继续待温习"
            ) {
                RefineSegmentedControl(
                    selection: candidatePreferences.preferences.reviewDailyCap,
                    options: [5, 6, 7, 8, 9, 10].map { .init(value: $0, label: "\($0)") },
                    onSelect: { next in
                        candidatePreferences.update { $0.reviewDailyCap = next }
                        onReviewPreferencesChanged()
                    }
                )
            }

            RefineHairline()

            RefineSettingsRow(
                title: "温习评价方式",
                description: "四档为忘了 / 吃力 / 记得 / 秒懂；两档只保留忘了 / 记得"
            ) {
                RefineSegmentedControl(
                    selection: candidatePreferences.preferences.reviewRatingMode,
                    options: [
                        .init(value: ReviewRatingMode.four, label: "四档"),
                        .init(value: ReviewRatingMode.two, label: "两档"),
                    ],
                    onSelect: { next in
                        candidatePreferences.update { $0.reviewRatingMode = next }
                        onReviewPreferencesChanged()
                    }
                )
            }

            RefineHairline()

            RefineSettingsRow(
                title: "轻量到期徽标",
                description: "默认关闭。打开后只在菜单栏和「复盘与练习」旁显示待温习数量，不发通知"
            ) {
                Toggle("轻量到期徽标", isOn: Binding(
                    get: { candidatePreferences.preferences.showReviewDueBadge },
                    set: { next in
                        candidatePreferences.update { $0.showReviewDueBadge = next }
                        onReviewPreferencesChanged()
                    }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
            }

            if let updateCoordinator {
                RefineHairline()

                RefineSettingsRow(
                    title: "应用版本与更新",
                    description: updateCoordinator.statusMessage ?? "当前版本 v\(updateCoordinator.currentVersionDisplay)"
                ) {
                    Button(updateCoordinator.isChecking ? "检查中…" : "检查更新") {
                        Task { await updateCoordinator.checkForUpdates(manual: true) }
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                    .disabled(updateCoordinator.isChecking)
                }
            }
        }
    }
}