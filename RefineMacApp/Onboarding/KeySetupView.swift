import SwiftUI
import RefineCore
import RefineMacSystem

struct KeySetupView: View {
    let bootstrap: AppBootstrap
    var navigation: SettingsNavigationState = SettingsNavigationState()

    var body: some View {
        if let model = bootstrap.keys {
            KeySetupContent(
                model: model,
                shortcuts: model.shortcuts,
                candidatePreferences: bootstrap.candidatePreferences,
                privacyPreferences: bootstrap.privacyPreferences,
                customRedactionLibrary: bootstrap.customRedactionLibrary,
                navigation: navigation
            )
        } else if let error = bootstrap.launchError {
            VStack(spacing: GlassMetrics.itemSpacing) {
                GlassCard {
                    GlassNoticeBanner(error, tone: .negative, icon: "exclamationmark.circle")
                }
            }
            .padding(GlassMetrics.pagePadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ProgressView("正在启动…")
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct KeySetupContent: View {
    @Bindable var model: KeySetupModel
    @Bindable var shortcuts: ShortcutRecorderModel
    var candidatePreferences: CandidatePreferenceStore
    var privacyPreferences: PrivacyPreferenceStore
    var customRedactionLibrary: CustomRedactionLibraryModel?
    @Bindable var navigation: SettingsNavigationState

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("设置")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(GuideStatus.settingsStatus(activeSummary: model.activeModelSummary))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                RefineSegmentedControl(
                    selection: navigation.selectedTab,
                    options: SettingsTab.allCases.map { .init(value: $0, label: $0.title) },
                    onSelect: { next in navigation.selectedTab = next }
                )
            }
            .padding(.horizontal, GlassMetrics.pagePadding)
            .padding(.top, 8)
            .padding(.bottom, 12)

            RefineHairline()

            ScrollView {
                VStack(alignment: .leading, spacing: GlassMetrics.sectionSpacing) {
                    switch navigation.selectedTab {
                    case .general:
                        candidateInteractionCard
                        providerRoutingCard
                        modelConnectionCard
                        systemIntegrationCard
                    case .privacy:
                        PrivacySettingsView(
                            privacyPreferences: privacyPreferences,
                            customLibrary: customRedactionLibrary
                        )
                    }
                }
                .padding(GlassMetrics.pagePadding)
            }
            .scrollContentBackground(.hidden)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .sheet(isPresented: Binding(
            get: { customRedactionLibrary?.isLibrarySheetPresented ?? false },
            set: { value in customRedactionLibrary?.isLibrarySheetPresented = value }
        )) {
            if let library = customRedactionLibrary {
                CustomRedactionLibraryView(
                    model: library,
                    privacyPreferences: privacyPreferences
                )
            }
        }
        .onAppear {
            model.refreshSystemState()
        }
    }

    private var candidateInteractionCard: some View {
        RefineSettingsGroup(icon: "text.bubble", title: "候选框与交互") {
            RefineSettingsRow(
                title: "默认档",
                description: "按下热键时先流式生成该档，按 Tab 懒加载其余档"
            ) {
                RefineSegmentedControl(
                    selection: candidatePreferences.preferences.defaultTone,
                    options: TonePreset.allCases.map { .init(value: $0, label: $0.title) },
                    onSelect: { next in candidatePreferences.update { $0.defaultTone = next } }
                )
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

    private var providerRoutingCard: some View {
        RefineSettingsGroup(icon: "arrow.triangle.branch", title: "模型路由") {
            HStack(spacing: GlassMetrics.itemSpacing) {
                ForEach(ModelProvider.allCases) { item in
                    ProviderTileButton(
                        provider: item,
                        state: model.state(for: item),
                        statusLabel: model.statusLabel(for: item),
                        isSelected: model.provider == item,
                        isActive: model.activeProvider == item,
                        onSelect: { model.selectProvider(item) }
                    )
                }
            }
            .padding(14)

            RefineHairline()

            RefineSettingsRow(title: "默认提供商") {
                Picker("默认提供商", selection: Binding(
                    get: { model.preferredProvider },
                    set: { model.setPreferredProvider($0) }
                )) {
                    Text("自动").tag(ModelProvider?.none)
                    ForEach(ModelProvider.allCases.filter { model.keyedProviders.contains($0) }) { provider in
                        Text(provider.displayName).tag(ModelProvider?.some(provider))
                    }
                }
                .labelsHidden()
                .frame(width: 150)
            }
        }
    }

    private var modelConnectionCard: some View {
        RefineSettingsGroup(icon: "network", title: "\(model.provider.displayName) 连接") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: GlassMetrics.controlSpacing) {
                    ForEach(model.presets) { preset in
                        Button(preset.name) {
                            model.applyPreset(preset)
                        }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                        .disabled(model.isChecking)
                    }
                    Spacer(minLength: 8)
                    Button("恢复默认") {
                        model.resetDefaults()
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                    .disabled(model.isChecking)
                }

                LabeledFieldRow(title: "Base URL") {
                    TextField(model.provider.defaultBaseURL.absoluteString, text: $model.baseURL)
                        .textFieldStyle(.roundedBorder)
                        .disabled(model.isChecking)
                }

                LabeledFieldRow(title: "模型 ID") {
                    TextField(model.provider.defaultModel, text: $model.modelName)
                        .textFieldStyle(.roundedBorder)
                        .disabled(model.isChecking)
                }

                LabeledFieldRow(title: "API Key") {
                    SecureField(
                        model.hasStoredKey
                            ? "已保存（\(model.maskedKey)）"
                            : "粘贴 API Key（存入登录钥匙串）",
                        text: $model.draftKey
                    )
                    .textFieldStyle(.roundedBorder)
                    .disabled(model.isChecking)
                }

                RefineHairline()

                HStack(spacing: 12) {
                    Text(model.hasStoredKey ? model.maskedKey : "尚未配置")
                        .font(.callout.monospaced())
                        .foregroundStyle(.secondary)
                    Spacer()
                    GlassStatusBadge(
                        text: model.isCheckingCurrentProvider ? "检查中…" : model.statusText,
                        tone: model.isCheckingCurrentProvider
                            ? .neutral
                            : badgeTone(hasKey: model.hasStoredKey, status: model.status),
                        isBusy: model.isCheckingCurrentProvider
                    )
                }

                HStack(spacing: GlassMetrics.controlSpacing) {
                    Button(model.isChecking ? "检查中…" : "保存并检查") {
                        Task { await model.save() }
                    }
                    .disabled(model.isChecking)

                    Button("再次检查") {
                        Task { await model.recheck() }
                    }
                    .disabled(!model.hasStoredKey || model.isChecking)

                    Spacer()

                    Button("删除密钥", role: .destructive) {
                        model.deleteKey()
                    }
                    .disabled(!model.hasStoredKey || model.isChecking)
                }
                .buttonStyle(.glass)

                if let message = model.message, !message.isEmpty {
                    GlassNoticeBanner(message, tone: model.messageTone)
                }
            }
            .padding(14)
        }
    }

    private var systemIntegrationCard: some View {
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

    private func badgeTone(hasKey: Bool, status: ConnectivityStatus) -> GlassStatusTone {
        guard hasKey else { return .neutral }
        switch status {
        case .accepted: return .positive
        case .rejected: return .negative
        case .unreachable: return .warning
        case .notChecked: return .neutral
        }
    }
}

private struct ProviderTileButton: View {
    var provider: ModelProvider
    var state: ProviderState
    var statusLabel: String
    var isSelected: Bool
    var isActive: Bool
    var onSelect: () -> Void

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(provider.displayName)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.primary)
                    Spacer()
                    if isActive {
                        Text("生效中")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                GlassStatusBadge(text: statusLabel, tone: tone)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: GlassMetrics.controlRadius, style: .continuous)
                    .fill(tileFill)
            }
            .overlay {
                RoundedRectangle(cornerRadius: GlassMetrics.controlRadius, style: .continuous)
                    .strokeBorder(
                        isSelected
                            ? GlassMetrics.selectedStrokeColor(reduceTransparency: reduceTransparency)
                            : GlassMetrics.strokeColor(reduceTransparency: reduceTransparency),
                        lineWidth: isSelected ? GlassMetrics.selectedStrokeWidth : GlassMetrics.strokeWidth
                    )
            }
        }
        .buttonStyle(.plain)
    }

    private var tileFill: AnyShapeStyle {
        if reduceTransparency {
            AnyShapeStyle(Color(nsColor: .windowBackgroundColor))
        } else {
            AnyShapeStyle(Material.ultraThinMaterial)
        }
    }

    private var tone: GlassStatusTone {
        guard state.hasKey else { return .neutral }
        switch state.status {
        case .accepted: return .positive
        case .rejected: return .negative
        case .unreachable: return .warning
        case .notChecked: return .neutral
        }
    }
}

private struct LabeledFieldRow<Field: View>: View {
    var title: String
    @ViewBuilder var field: Field

    var body: some View {
        HStack(alignment: .center, spacing: GlassMetrics.itemSpacing) {
            Text(title)
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(width: 72, alignment: .leading)
            field
        }
    }
}
