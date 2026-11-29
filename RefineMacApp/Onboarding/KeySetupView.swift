import SwiftUI
import RefineCore
import RefineMacSystem

struct KeySetupView: View {
    let bootstrap: AppBootstrap

    var body: some View {
        if let model = bootstrap.keys {
            KeySetupContent(
                model: model,
                shortcuts: model.shortcuts,
                candidatePreferences: bootstrap.candidatePreferences
            )
        } else if let error = bootstrap.launchError {
            VStack(spacing: GlassMetrics.itemSpacing) {
                GlassCard {
                    GlassNoticeBanner(error, tone: .negative, icon: "exclamationmark.circle")
                }
            }
            .padding(GlassMetrics.pagePadding)
            .frame(minWidth: 460, minHeight: 240)
            .background(GlassBackground(material: .thinMaterial))
        } else {
            ProgressView("正在启动…")
                .padding(24)
                .frame(minWidth: 460, minHeight: 240)
                .background(GlassBackground(material: .thinMaterial))
        }
    }
}

private struct KeySetupContent: View {
    @Bindable var model: KeySetupModel
    @Bindable var shortcuts: ShortcutRecorderModel
    var candidatePreferences: CandidatePreferenceStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: GlassMetrics.sectionSpacing) {
                GlassSectionHeader(
                    "设置",
                    subtitle: model.activeModelSummary.map { "当前生效：\($0)" }
                        ?? "配置可用模型后即可按快捷键润色。",
                    prominent: true
                )
                candidateInteractionCard
                providerRoutingCard
                modelConnectionCard
                systemIntegrationCard
            }
            .padding(GlassMetrics.pagePadding)
        }
        .scrollContentBackground(.hidden)
        .frame(minWidth: 500, idealWidth: 560, minHeight: 520, idealHeight: 640)
        .background(GlassBackground(material: .thinMaterial))
        .onAppear {
            model.refreshSystemState()
        }
    }

    private var candidateInteractionCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                SettingsGroupTitle(icon: "text.bubble", title: "候选框与交互")

                SettingsControlRow(icon: "dial.medium", title: "默认档") {
                    Picker("默认档", selection: Binding(
                        get: { candidatePreferences.preferences.defaultTone },
                        set: { next in candidatePreferences.update { $0.defaultTone = next } }
                    )) {
                        ForEach(TonePreset.allCases) { tone in
                            Text(tone.title).tag(tone)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 150)
                }

                Divider()

                SettingsControlRow(icon: "doc.text.magnifyingglass", title: "默认对比") {
                    Picker("默认对比", selection: Binding(
                        get: { candidatePreferences.preferences.diffMode },
                        set: { next in candidatePreferences.update { $0.diffMode = next } }
                    )) {
                        ForEach(DiffDisplayMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 150)
                }

                Divider()

                SettingsControlRow(icon: "return", title: "回车动作") {
                    Picker("回车动作", selection: Binding(
                        get: { candidatePreferences.preferences.returnCopies },
                        set: { next in candidatePreferences.update { $0.returnCopies = next } }
                    )) {
                        Text("复制").tag(true)
                        Text("写回原文").tag(false)
                    }
                    .labelsHidden()
                    .frame(width: 150)
                }

                Divider()

                SettingsControlRow(icon: "app.badge.checkmark", title: "按应用记住档") {
                    Toggle("按应用记住档", isOn: Binding(
                        get: { candidatePreferences.preferences.rememberPerApp },
                        set: { next in candidatePreferences.update { $0.rememberPerApp = next } }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var providerRoutingCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                SettingsGroupTitle(icon: "arrow.triangle.branch", title: "模型路由")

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

                Divider()

                SettingsControlRow(icon: "checkmark.circle", title: "默认提供商") {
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
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var modelConnectionCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    SettingsGroupTitle(icon: "network", title: "\(model.provider.displayName) 连接")
                    Spacer()
                    Button("恢复默认") {
                        model.resetDefaults()
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                    .disabled(model.isChecking)
                }

                SettingsControlRow(icon: "sparkles", title: "预设") {
                    HStack(spacing: 6) {
                        ForEach(model.presets) { preset in
                            Button(preset.name) {
                                model.applyPreset(preset)
                            }
                            .buttonStyle(.glass)
                            .controlSize(.small)
                            .disabled(model.isChecking)
                        }
                    }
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

                Divider()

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
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var systemIntegrationCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                SettingsGroupTitle(icon: "gearshape", title: "系统集成")

                SettingsControlRow(icon: "command", title: "唤起快捷键") {
                    Button(shortcuts.isRecording ? "请按下组合键…" : shortcuts.display) {
                        shortcuts.begin()
                    }
                    .buttonStyle(.glass)
                }

                if let shortcutMessage = shortcuts.message {
                    GlassNoticeBanner(shortcutMessage, tone: .warning, icon: "exclamationmark.triangle")
                }

                Divider()

                SettingsControlRow(icon: "hand.raised", title: "辅助功能") {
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
            .frame(maxWidth: .infinity, alignment: .leading)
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

private struct SettingsGroupTitle: View {
    var icon: String
    var title: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.callout)
                .foregroundStyle(.secondary)
            Text(title)
                .font(.headline.weight(.semibold))
                .foregroundStyle(.primary)
        }
    }
}

private struct SettingsControlRow<Control: View>: View {
    var icon: String
    var title: String
    @ViewBuilder var control: Control

    var body: some View {
        HStack(spacing: GlassMetrics.itemSpacing) {
            Image(systemName: icon)
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(width: 18)
            Text(title)
                .font(.callout)
                .foregroundStyle(.primary)
            Spacer(minLength: 8)
            control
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
