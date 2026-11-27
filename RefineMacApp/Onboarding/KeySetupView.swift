import SwiftUI
import RefineCore
import RefineMacSystem

struct KeySetupView: View {
    let bootstrap: AppBootstrap

    var body: some View {
        if let model = bootstrap.keys {
            KeySetupContent(model: model, shortcuts: model.shortcuts)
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

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: GlassMetrics.sectionSpacing) {
                GlassSectionHeader(
                    "大模型配置与设置",
                    subtitle: model.activeModelSummary.map { "当前生效：\($0)" }
                        ?? "配置至少一个可用模型并验证连通后，即可在任意应用按快捷键润色。",
                    prominent: true
                )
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

    private var providerRoutingCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                GlassSectionHeader("提供商与默认路由")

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

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("默认提供商")
                            .foregroundStyle(.primary)
                        Text("指定的已连通提供商优先，否则用最近一次已连通的一家。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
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
            VStack(alignment: .leading, spacing: 12) {
                GlassSectionHeader("\(model.provider.displayName) 连接配置") {
                    Button("恢复默认") {
                        model.resetDefaults()
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                    .disabled(model.isChecking)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("快捷预设")
                        .font(.caption)
                        .foregroundStyle(.secondary)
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
                            ? "已保存（\(model.maskedKey)），留空则保留原密钥"
                            : "粘贴 API Key（仅加密存入本机登录钥匙串）",
                        text: $model.draftKey
                    )
                    .textFieldStyle(.roundedBorder)
                    .disabled(model.isChecking)
                }

                Divider()

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("登录钥匙串")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(model.hasStoredKey ? model.maskedKey : "尚未配置")
                            .font(.callout.monospaced())
                            .foregroundStyle(.primary)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("连通状态")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        GlassStatusBadge(
                            text: model.isChecking ? "检查中…" : model.statusText,
                            tone: model.isChecking
                                ? .neutral
                                : badgeTone(hasKey: model.hasStoredKey, status: model.status),
                            isBusy: model.isChecking
                        )
                    }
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
                    GlassNoticeBanner(message, tone: feedbackTone)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var systemIntegrationCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: GlassMetrics.itemSpacing) {
                GlassSectionHeader("快捷键与系统权限")

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("全局唤起快捷键")
                            .foregroundStyle(.primary)
                        Text("建议组合 Command 或 Control，避免 macOS 安全输入拦截纯 Option 键。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(shortcuts.isRecording ? "请按下组合键…" : shortcuts.display) {
                        shortcuts.begin()
                    }
                    .buttonStyle(.glass)
                }

                if let shortcutMessage = shortcuts.message {
                    GlassNoticeBanner(shortcutMessage, tone: .warning, icon: "exclamationmark.triangle")
                }

                Divider()

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("辅助功能权限")
                            .foregroundStyle(.primary)
                        Text("用于跨应用读取选中文本与原位写回。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    GlassStatusBadge(
                        text: model.accessibilityTrusted ? "已授权" : "未授权",
                        tone: model.accessibilityTrusted ? .positive : .warning
                    )
                    if !model.accessibilityTrusted {
                        Button("前往系统设置") {
                            AccessibilityPermission.request()
                        }
                        .buttonStyle(.glass)
                    }
                    Button("刷新") {
                        model.refreshSystemState()
                    }
                    .buttonStyle(.glass)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var feedbackTone: GlassStatusTone {
        if model.isChecking { return .neutral }
        guard model.hasStoredKey else { return .neutral }
        switch model.status {
        case .accepted: return .positive
        case .rejected: return .negative
        case .unreachable: return .warning
        case .notChecked: return .neutral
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
