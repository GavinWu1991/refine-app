import AppKit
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
                styleLibrary: bootstrap.styleLibrary,
                voiceProfile: bootstrap.voiceProfile,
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
    var styleLibrary: StyleLibraryModel?
    var voiceProfile: VoiceProfileModel?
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
                        providerSelectorCard
                        modelConnectionCard
                        providerRoutingCard
                        systemIntegrationCard
                    case .styles:
                        if let styleLibrary {
                            CustomStylesSettingsView(
                                model: styleLibrary,
                                onOpenModelSettings: { navigation.selectedTab = .general }
                            )
                        }
                    case .voiceProfile:
                        if let voiceProfile {
                            VoiceProfileSettingsView(
                                model: voiceProfile,
                                onOpenModelSettings: { navigation.selectedTab = .general }
                            )
                        }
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
                            navigation.selectedTab = .styles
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

    private var providerSelectorCard: some View {
        RefineSettingsGroup(icon: "square.grid.2x2", title: "模型平台预设") {
            VStack(alignment: .leading, spacing: 12) {
                RefineSegmentedControl(
                    selection: model.selectedCategory,
                    options: ProviderCategory.allCases.map { .init(value: $0, label: $0.title) },
                    onSelect: { next in model.selectCategory(next) }
                )

                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 156, maximum: 260), spacing: GlassMetrics.controlSpacing)],
                    spacing: GlassMetrics.controlSpacing
                ) {
                    ForEach(model.categoryPresets) { preset in
                        ProviderTileButton(
                            preset: preset,
                            statusLabel: model.statusLabel(for: preset.id),
                            statusTone: model.statusTone(for: preset.id),
                            roleBadge: model.roleBadge(for: preset.id),
                            isSelected: model.provider == preset.id,
                            onSelect: { model.selectProvider(preset.id) }
                        )
                    }
                }
            }
            .padding(14)
        }
    }

    private var modelConnectionCard: some View {
        RefineSettingsGroup(icon: "network", title: "\(model.currentPreset.displayName) 连接配置") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: GlassMetrics.controlSpacing) {
                    GlassStatusBadge(text: model.currentPreset.category.title, tone: .neutral)
                    if let helpURL = model.currentPreset.apiKeyHelpURL {
                        Link(destination: helpURL) {
                            Label("获取 API Key", systemImage: "arrow.up.right.square")
                                .font(.caption)
                        }
                    }
                    Spacer(minLength: 8)
                    Button("恢复默认") {
                        model.resetDefaults()
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                    .disabled(model.isChecking)
                }

                if model.currentPreset.category == .local {
                    GlassNoticeBanner(
                        "1.5B–3B 本地小模型适合低延迟离线快速润色（Fast Loop）；结构化后台提炼（Slow Loop）稳定性弱于大模型，建议在下方开启「高级混合路由」搭配云端模型或关闭后台提炼。",
                        tone: .neutral,
                        icon: "cpu"
                    )
                }

                LabeledFieldRow(title: "Base URL") {
                    TextField(model.currentPreset.defaultBaseURL.absoluteString, text: $model.baseURL)
                        .textFieldStyle(.roundedBorder)
                        .disabled(model.isChecking)
                }

                if model.needsNonLoopbackConfirmation {
                    VStack(alignment: .leading, spacing: 6) {
                        GlassNoticeBanner(
                            "检测到非本机环回地址。无 API Key 调用局域网或远程端点可能存在未鉴权与明文传输风险。",
                            tone: .warning,
                            icon: "exclamationmark.triangle"
                        )
                        Toggle(
                            "允许无 API Key 访问此非环回地址（我了解风险）",
                            isOn: $model.allowUnauthenticatedRemote
                        )
                        .font(.caption)
                        .disabled(model.isChecking)
                    }
                }

                LabeledFieldRow(title: "模型 ID") {
                    HStack(spacing: 6) {
                        TextField(
                            model.currentPreset.defaultModel.isEmpty
                                ? "输入模型 ID（如 qwen2.5:1.5b）"
                                : model.currentPreset.defaultModel,
                            text: $model.modelName
                        )
                        .textFieldStyle(.roundedBorder)
                        .disabled(model.isChecking)

                        if !model.currentPreset.recommendedModels.isEmpty || !model.discoveredModels.isEmpty {
                            Menu {
                                if !model.currentPreset.recommendedModels.isEmpty {
                                    Section("推荐模型") {
                                        ForEach(model.currentPreset.recommendedModels) { rec in
                                            Button {
                                                model.selectModel(rec.id)
                                            } label: {
                                                Text("\(rec.label)（\(rec.role.label)）")
                                            }
                                        }
                                    }
                                }
                                if !model.discoveredModels.isEmpty {
                                    Section("自动发现的可用模型") {
                                        ForEach(model.discoveredModels, id: \.self) { id in
                                            Button(id) {
                                                model.selectModel(id)
                                            }
                                        }
                                    }
                                }
                            } label: {
                                Text("选择模型")
                            }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                            .disabled(model.isChecking)
                        }
                    }
                }

                if !model.currentPreset.recommendedModels.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(model.currentPreset.recommendedModels) { rec in
                                Button("\(rec.label) · \(rec.role.label)") {
                                    model.selectModel(rec.id)
                                }
                                .buttonStyle(.glass)
                                .controlSize(.small)
                                .disabled(model.isChecking)
                            }
                        }
                    }
                }

                LabeledFieldRow(title: "API Key") {
                    SecureField(
                        apiKeyPlaceholder,
                        text: $model.draftKey
                    )
                    .textFieldStyle(.roundedBorder)
                    .disabled(model.isChecking)
                }

                if model.showsStructuredOutputControls {
                    RefineHairline()

                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .center, spacing: 12) {
                            Text("结构化输出")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                                .frame(width: 72, alignment: .leading)

                            RefineSegmentedControl(
                                selection: model.structuredOutputMode,
                                options: StructuredOutputMode.allCases.map { .init(value: $0, label: $0.title) },
                                onSelect: { next in model.setStructuredOutputMode(next) }
                            )
                            .disabled(model.isChecking)
                        }

                        HStack(spacing: 8) {
                            GlassStatusBadge(
                                text: model.capabilityBadgeText,
                                tone: model.capabilityBadgeTone
                            )
                            Spacer()
                            Button("重置缓存") {
                                model.resetCapabilityCacheForCurrentEndpoint()
                            }
                            .buttonStyle(.glass)
                            .controlSize(.small)
                            .disabled(model.cachedCapability == nil || model.isChecking)
                        }

                        Text(model.capabilityDetailText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .onChange(of: model.baseURL) { _, _ in
                        model.refreshCapabilityStatus()
                    }
                    .onChange(of: model.modelName) { _, _ in
                        model.refreshCapabilityStatus()
                    }
                }

                RefineHairline()

                HStack(spacing: 12) {
                    Text(keyStatusDisplay)
                        .font(.callout.monospaced())
                        .foregroundStyle(.secondary)
                    Spacer()
                    GlassStatusBadge(
                        text: model.isCheckingCurrentProvider ? "测试中…" : model.statusText,
                        tone: model.isCheckingCurrentProvider ? .neutral : model.currentStatusTone,
                        isBusy: model.isCheckingCurrentProvider
                    )
                }

                HStack(spacing: GlassMetrics.controlSpacing) {
                    Button(model.isChecking ? "测试中…" : "保存并测试") {
                        Task { await model.save() }
                    }
                    .disabled(model.isChecking)

                    Button("再次探测") {
                        Task { await model.recheck() }
                    }
                    .disabled(!model.canRecheck)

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

    private var providerRoutingCard: some View {
        RefineSettingsGroup(icon: "arrow.triangle.branch", title: "模型路由") {
            RefineSettingsRow(
                title: model.isHybridEnabled ? "快速润色（Fast Loop）" : "当前主用平台",
                description: model.isHybridEnabled
                    ? "控制实时候选框流式润色使用的模型通道"
                    : "自动选择最近连通可用的平台，或手动指定主用平台"
            ) {
                Picker("主用平台", selection: Binding(
                    get: { model.fastProviderID },
                    set: { model.setPreferredProvider($0) }
                )) {
                    Text("自动").tag(ProviderPresetID?.none)
                    ForEach(model.routeOptions(including: model.fastProviderID)) { preset in
                        Text(preset.displayName).tag(ProviderPresetID?.some(preset.id))
                    }
                }
                .labelsHidden()
                .frame(width: 170)
            }

            RefineHairline()

            RefineSettingsRow(
                title: "高级混合路由",
                description: "分别指定快速润色（Fast Loop）与后台复盘提炼（Slow Loop）"
            ) {
                Toggle("高级混合路由", isOn: Binding(
                    get: { model.isHybridEnabled },
                    set: { model.setHybridEnabled($0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
            }

            if model.isHybridEnabled {
                RefineHairline()

                RefineSettingsRow(
                    title: "Fast 模型覆写",
                    description: "留空则跟随上方主用平台当前配置的模型"
                ) {
                    TextField(
                        "跟随平台配置",
                        text: Binding(
                            get: { model.fastModelOverride },
                            set: { model.setFastModelOverride($0) }
                        )
                    )
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 180)
                }

                RefineHairline()

                RefineSettingsRow(
                    title: "后台提炼（Slow Loop）",
                    description: "采纳润色后用于提炼英语知识点，失败不阻塞写回"
                ) {
                    RefineSegmentedControl(
                        selection: model.slowLoopMode,
                        options: SlowLoopMode.allCases.map { .init(value: $0, label: $0.title) },
                        onSelect: { next in model.setSlowLoopMode(next) }
                    )
                }

                if model.slowLoopMode == .custom {
                    RefineHairline()

                    RefineSettingsRow(title: "Slow 目标平台") {
                        Picker("Slow 目标平台", selection: Binding(
                            get: { model.slowProviderID },
                            set: { model.setSlowProvider($0) }
                        )) {
                            Text("请选择已配置平台").tag(ProviderPresetID?.none)
                            ForEach(model.routeOptions(including: model.slowProviderID)) { preset in
                                Text(preset.displayName).tag(ProviderPresetID?.some(preset.id))
                            }
                        }
                        .labelsHidden()
                        .frame(width: 180)
                    }

                    RefineHairline()

                    RefineSettingsRow(
                        title: "Slow 模型覆写",
                        description: "留空则跟随 Slow 目标平台配置的模型"
                    ) {
                        TextField(
                            "跟随平台配置",
                            text: Binding(
                                get: { model.slowModelOverride },
                                set: { model.setSlowModelOverride($0) }
                            )
                        )
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 180)
                    }
                }
            }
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

    private var apiKeyPlaceholder: String {
        if model.hasStoredKey {
            return "已保存（\(model.maskedKey)）"
        }
        if model.currentPreset.category != .cloud && model.isCurrentLoopback {
            return "本机环回地址无需 API Key（可选）"
        }
        return "粘贴 API Key（存入登录钥匙串）"
    }

    private var keyStatusDisplay: String {
        if model.hasStoredKey {
            return model.maskedKey
        }
        if model.currentPreset.category != .cloud && model.isCurrentLoopback {
            return "本机环回免密钥"
        }
        if model.allowUnauthenticatedRemote && model.needsNonLoopbackConfirmation {
            return "已确认无密钥访问"
        }
        return "尚未配置"
    }
}

private struct ProviderTileButton: View {
    var preset: ProviderPreset
    var statusLabel: String
    var statusTone: GlassStatusTone
    var roleBadge: String?
    var isSelected: Bool
    var onSelect: () -> Void

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(preset.displayName)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if let roleBadge {
                        Text(roleBadge)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                GlassStatusBadge(text: statusLabel, tone: statusTone)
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
