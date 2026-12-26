import AppKit
import SwiftUI
import RefineCore

struct ModelSettingsView: View {
    @Bindable var model: KeySetupModel
    var remoteCatalog: RemoteCatalogModel? = nil

    @State private var showNewCustomSheet = false
    @State private var editingCustomProvider: CustomProviderDefinition?
    @State private var showRegistryManager = false

    var body: some View {
        VStack(alignment: .leading, spacing: GlassMetrics.sectionSpacing) {
            quickSetupCard
            if let remoteCatalog {
                remoteCatalogBanner(remoteCatalog)
            }
            if let notice = model.registry?.routingFallbackNotice {
                GlassNoticeBanner(notice, tone: .warning, icon: "arrow.triangle.branch")
            }
            DisclosureGroup(isExpanded: $model.advancedSettingsExpanded) {
                VStack(alignment: .leading, spacing: GlassMetrics.sectionSpacing) {
                    taskRoutesCard
                    if let registry = model.registry {
                        customProvidersCard(registry)
                        providerRegistryCard(registry)
                    }
                    providerSelectorCard
                    modelConnectionCard
                }
                .padding(.top, 8)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("高级设置")
                        .font(.body.weight(.semibold))
                    Text("分任务指定模型、自定义端点与协议兼容")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .sheet(isPresented: $showNewCustomSheet) {
            if let registry = model.registry {
                CustomProviderEditorSheet(registry: registry, existing: nil)
            }
        }
        .sheet(item: $editingCustomProvider) { custom in
            if let registry = model.registry {
                CustomProviderEditorSheet(registry: registry, existing: custom)
            }
        }
    }

    @ViewBuilder
    private func customProvidersCard(_ registry: ProviderRegistryModel) -> some View {
        RefineSettingsGroup(icon: "server.rack", title: "自定义提供商（无限多网关）") {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("支持添加任意数量的 OpenAI Compatible 与 Anthropic 端点，API Key 仅存系统登录钥匙串。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("新增自定义提供商") {
                        showNewCustomSheet = true
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                }

                if registry.customProviders.isEmpty {
                    Text("尚未配置自定义提供商，点击右上角「新增自定义提供商」添加中转网关或私有部署。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(registry.customProviders) { custom in
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(custom.displayName)
                                        .font(.subheadline.weight(.medium))
                                    GlassStatusBadge(
                                        text: custom.wireProtocol == .anthropic ? "Anthropic" : "OpenAI 兼容",
                                        tone: .neutral
                                    )
                                    if !custom.requiresAPIKey {
                                        GlassStatusBadge(text: "免鉴权", tone: .positive)
                                    }
                                    if let ms = registry.latencyByProvider[custom.providerID] {
                                        GlassStatusBadge(text: "\(ms) ms", tone: .positive)
                                    }
                                }
                                Text("\(custom.baseURLString) · \(custom.defaultModel.isEmpty ? "未设默认模型" : custom.defaultModel)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { custom.isEnabled },
                                set: { registry.setEnabled($0, for: custom.providerID) }
                            ))
                            .labelsHidden()
                            .toggleStyle(.switch)

                            Button("编辑") { editingCustomProvider = custom }
                                .buttonStyle(.glass)
                                .controlSize(.small)
                            Button("复制") { _ = registry.duplicateCustomProvider(custom) }
                                .buttonStyle(.glass)
                                .controlSize(.small)
                            Button("删除") { registry.deleteCustomProvider(custom) }
                                .buttonStyle(.glass)
                                .controlSize(.small)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .padding(14)
        }
    }

    @ViewBuilder
    private func providerRegistryCard(_ registry: ProviderRegistryModel) -> some View {
        RefineSettingsGroup(icon: "arrow.up.arrow.down.circle", title: "提供商启用与显示排序") {
            VStack(alignment: .leading, spacing: 8) {
                DisclosureGroup("管理全部 \(registry.snapshot.allDescriptors.count) 个提供商的启用与排序", isExpanded: $showRegistryManager) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(registry.snapshot.allDescriptors) { desc in
                            HStack(spacing: 8) {
                                Text(desc.displayName)
                                    .font(.caption.weight(.medium))
                                GlassStatusBadge(text: desc.category.title, tone: .neutral)
                                Spacer()
                                Button {
                                    registry.moveProvider(id: desc.id, delta: -1)
                                } label: {
                                    Image(systemName: "arrow.up")
                                }
                                .buttonStyle(.glass)
                                .controlSize(.mini)

                                Button {
                                    registry.moveProvider(id: desc.id, delta: 1)
                                } label: {
                                    Image(systemName: "arrow.down")
                                }
                                .buttonStyle(.glass)
                                .controlSize(.mini)

                                Toggle("", isOn: Binding(
                                    get: { desc.isEnabled },
                                    set: { registry.setEnabled($0, for: desc.id) }
                                ))
                                .labelsHidden()
                                .toggleStyle(.switch)
                            }
                        }
                    }
                    .padding(.top, 6)
                }
            }
            .padding(14)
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

    @ViewBuilder
    private func remoteCatalogBanner(_ catalog: RemoteCatalogModel) -> some View {
        if let diff = catalog.recommendation(for: model.provider, currentModel: model.modelName) {
            switch diff.kind {
            case .deprecatedCurrentModel(let replacement):
                let targetModel = replacement ?? ""
                GlassNoticeBanner(
                    targetModel.isEmpty
                        ? "当前模型 \(diff.currentModel) 已被服务商标记废弃或即将下线，建议切换其他模型。"
                        : "当前模型 \(diff.currentModel) 已标记废弃，建议切换至 \(targetModel)。",
                    tone: .negative,
                    icon: "exclamationmark.triangle"
                ) {
                    HStack(spacing: 6) {
                        if !targetModel.isEmpty {
                            Button("一键切换") {
                                model.modelName = targetModel
                                Task { await model.save() }
                            }
                            .buttonStyle(.glass)
                            .controlSize(.small)
                        }
                        Button("忽略") {
                            catalog.dismiss(diff)
                        }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                    }
                }
            case .newFastRecommendation(let recommendedModel):
                GlassNoticeBanner(
                    "发现更新的推荐模型 \(recommendedModel)（当前：\(diff.currentModel)）。",
                    tone: .neutral,
                    icon: "sparkles"
                ) {
                    HStack(spacing: 6) {
                        Button("一键切换") {
                            model.modelName = recommendedModel
                            Task { await model.save() }
                        }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                        Button("本次忽略") {
                            catalog.dismiss(diff)
                        }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                    }
                }
            }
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
                    Button("测试连接") {
                        Task { await model.testConnectionWithLatency() }
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                    .disabled(model.isChecking)
                    if let latencyMs = model.lastLatencyMs ?? model.registry?.latencyByProvider[model.provider] {
                        GlassStatusBadge(text: "\(latencyMs) ms", tone: .positive)
                    }
                    if let remoteCatalog {
                        Button(remoteCatalog.isRefreshing ? "刷新中…" : "刷新目录") {
                            Task { await remoteCatalog.refresh(manual: true) }
                        }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                        .disabled(remoteCatalog.isRefreshing)
                    }
                    RefineIconButton(
                        systemImage: "arrow.counterclockwise",
                        tooltip: "恢复默认接口地址",
                        isDisabled: model.isChecking
                    ) {
                        model.resetDefaults()
                    }
                }

                if model.currentPreset.category == .local {
                    GlassNoticeBanner(
                        "1.5B–3B 本地小模型适合低延迟离线快速润色。结构化后台提炼稳定性弱于大模型，可在「按任务指定模型」里改用云端模型，或关闭后台提炼。",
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

                        Button("拉取模型列表") {
                            Task { await model.fetchModelsForCurrentProvider() }
                        }
                        .buttonStyle(.glass)
                        .controlSize(.small)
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
                            RefineIconButton(
                                systemImage: "arrow.triangle.2.circlepath",
                                tooltip: "重置结构化输出兼容缓存",
                                isDisabled: model.cachedCapability == nil || model.isChecking
                            ) {
                                model.resetCapabilityCacheForCurrentEndpoint()
                            }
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
                    .buttonStyle(.glass)
                    .disabled(model.isChecking)
                    .help("保存当前配置并测试连通性")

                    RefineIconButton(
                        systemImage: "antenna.radiowaves.left.and.right",
                        tooltip: "重新探测连接与可用模型",
                        controlSize: .regular,
                        isDisabled: !model.canRecheck
                    ) {
                        Task { await model.recheck() }
                    }

                    Spacer()

                    RefineIconButton(
                        systemImage: "trash",
                        tooltip: "删除当前平台的 API 密钥",
                        role: .destructive,
                        controlSize: .regular,
                        isDisabled: !model.hasStoredKey || model.isChecking
                    ) {
                        model.deleteKey()
                    }
                }

                if let message = model.message, !message.isEmpty {
                    GlassNoticeBanner(message, tone: model.messageTone)
                }
            }
            .padding(14)
        }
    }

    private var quickSetupCard: some View {
        RefineSettingsGroup(icon: "key", title: "快速配置") {
            VStack(alignment: .leading, spacing: 10) {
                LabeledFieldRow(title: "API Key") {
                    SecureField(apiKeyPlaceholder, text: $model.draftKey)
                        .textFieldStyle(.roundedBorder)
                        .disabled(model.isChecking)
                        .onChange(of: model.draftKey) { _, _ in
                            model.noteDraftKeyChanged()
                        }
                }

                HStack(spacing: 8) {
                    quickDetectionBadge
                    if model.quickPreviewProvider != nil || model.quickDetection == nil {
                        Text(model.quickDisplayProvider.displayName)
                            .font(.callout.weight(.semibold))
                    }
                    Spacer(minLength: 8)
                    GlassStatusBadge(
                        text: model.isCheckingCurrentProvider ? "测试中…" : model.statusLabel(for: model.quickDisplayProvider),
                        tone: model.isCheckingCurrentProvider ? .neutral : model.statusTone(for: model.quickDisplayProvider),
                        isBusy: model.isCheckingCurrentProvider && model.provider == model.quickDisplayProvider
                    )
                }

                Text("润色模型：\(model.displayedPolishModel(for: model.quickDisplayProvider))")
                    .font(.callout)
                    .foregroundStyle(.primary)

                if let extraction = model.pendingExtractionRecommendation {
                    Text("提炼模型：\(extraction)")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                if !model.ambiguousQuickProviders.isEmpty {
                    Picker("选择平台", selection: Binding(
                        get: { model.confirmedQuickProvider },
                        set: { model.confirmQuickProvider($0) }
                    )) {
                        Text("请选择").tag(ProviderPresetID?.none)
                        ForEach(model.ambiguousQuickProviders) { preset in
                            Text(preset.displayName).tag(ProviderPresetID?.some(preset.id))
                        }
                    }
                    .labelsHidden()
                }

                if !model.unknownQuickProviders.isEmpty {
                    Picker("选择云端平台", selection: Binding(
                        get: { model.confirmedQuickProvider },
                        set: { model.confirmQuickProvider($0) }
                    )) {
                        Text("请选择云端平台").tag(ProviderPresetID?.none)
                        ForEach(model.unknownQuickProviders) { preset in
                            Text(preset.displayName).tag(ProviderPresetID?.some(preset.id))
                        }
                    }
                    .labelsHidden()
                }

                if !model.usableProviders.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(model.usableProviders) { preset in
                                GlassStatusBadge(text: "\(preset.displayName) 已就绪", tone: .positive)
                            }
                        }
                    }
                }

                HStack(spacing: GlassMetrics.controlSpacing) {
                    Button(model.isChecking ? "测试中…" : "保存并测试") {
                        Task { await model.save(useQuickSetup: true) }
                    }
                    .buttonStyle(.glass)
                    .disabled(model.isChecking)
                    .help("保存当前配置并测试连通性")

                    RefineIconButton(
                        systemImage: "desktopcomputer",
                        tooltip: "切换到本地模型（Ollama / LM Studio）",
                        controlSize: .regular,
                        isDisabled: model.isChecking
                    ) {
                        model.focusLocalModels()
                    }

                    Spacer()
                }

                if let message = model.message, !message.isEmpty {
                    GlassNoticeBanner(message, tone: model.messageTone)
                }
            }
            .padding(14)
        }
    }

    @ViewBuilder
    private var quickDetectionBadge: some View {
        switch model.quickDetection {
        case .matched:
            GlassStatusBadge(text: "已识别", tone: .positive)
        case .ambiguous:
            GlassStatusBadge(text: "请选择平台", tone: .warning)
        case .unknown:
            GlassStatusBadge(text: "无法识别", tone: .warning)
        case nil:
            GlassStatusBadge(text: "当前平台", tone: .neutral)
        }
    }

    private var taskRoutesCard: some View {
        RefineSettingsGroup(icon: "arrow.triangle.branch", title: "按任务指定模型") {
            RefineSettingsRow(
                title: "润色",
                description: "实时改写使用的模型。跟随推荐会写入该平台的快速推荐。"
            ) {
                Picker("润色模型", selection: polishChoice) {
                    ForEach(PolishTaskChoice.allCases) { choice in
                        Text(choice.title).tag(choice)
                    }
                }
                .labelsHidden()
                .frame(width: 180)
            }
            if let warning = model.polishRouteWarning {
                taskWarning(warning)
            }
            if polishChoice.wrappedValue == .custom {
                RefineHairline()
                providerPickerRow(
                    title: "润色平台",
                    selection: Binding(
                        get: { model.fastProviderID },
                        set: { model.setPreferredProvider($0) }
                    ),
                    including: model.fastProviderID
                )
                RefineHairline()
                modelFieldRow(
                    title: "润色模型名",
                    text: Binding(
                        get: { model.fastModelOverride },
                        set: { model.setFastModelOverride($0) }
                    )
                )
            }

            RefineHairline()

            RefineSettingsRow(
                title: "后台提炼",
                description: "采纳后整理知识点。关闭或失败都不会改写已经采纳的稿子。"
            ) {
                Picker("提炼模型", selection: extractionChoice) {
                    ForEach(ExtractionTaskChoice.allCases) { choice in
                        Text(choice.title).tag(choice)
                    }
                }
                .labelsHidden()
                .frame(width: 180)
            }
            if let warning = model.extractionRouteWarning {
                taskWarning(warning)
            }
            if extractionChoice.wrappedValue == .custom {
                RefineHairline()
                providerPickerRow(
                    title: "提炼平台",
                    selection: Binding(
                        get: { model.slowProviderID },
                        set: { model.setSlowProvider($0) }
                    ),
                    including: model.slowProviderID
                )
                RefineHairline()
                modelFieldRow(
                    title: "提炼模型名",
                    text: Binding(
                        get: { model.slowModelOverride },
                        set: { model.setSlowModelOverride($0) }
                    )
                )
            }

            RefineHairline()

            RefineSettingsRow(
                title: "语法纠错",
                description: "默认跟随润色。单独指定只作用于语法纠错。"
            ) {
                Picker("语法纠错模型", selection: Binding(
                    get: { model.syntaxFixFollowsFast ? SyntaxTaskChoice.followPolish : SyntaxTaskChoice.custom },
                    set: { choice in
                        model.setSyntaxFixFollowsFast(choice == .followPolish)
                    }
                )) {
                    ForEach(SyntaxTaskChoice.allCases) { choice in
                        Text(choice.title).tag(choice)
                    }
                }
                .labelsHidden()
                .frame(width: 180)
            }
            if let warning = model.syntaxFixRouteWarning {
                taskWarning(warning)
            }
            if !model.syntaxFixFollowsFast {
                RefineHairline()
                providerPickerRow(
                    title: "语法纠错平台",
                    selection: Binding(
                        get: { model.syntaxFixProviderID },
                        set: { model.setSyntaxFixProvider($0) }
                    ),
                    including: model.syntaxFixProviderID
                )
                RefineHairline()
                modelFieldRow(
                    title: "语法纠错模型名",
                    text: Binding(
                        get: { model.syntaxFixModel },
                        set: { model.setSyntaxFixModel($0) }
                    )
                )
            }

            RefineHairline()

            RefineSettingsRow(
                title: "划词即时翻译",
                description: "默认跟随润色。单独指定只作用于划词翻译。"
            ) {
                Picker("划词即时翻译模型", selection: Binding(
                    get: { model.translationFollowsFast ? SyntaxTaskChoice.followPolish : SyntaxTaskChoice.custom },
                    set: { choice in
                        model.setTranslationFollowsFast(choice == .followPolish)
                    }
                )) {
                    ForEach(SyntaxTaskChoice.allCases) { choice in
                        Text(choice.title).tag(choice)
                    }
                }
                .labelsHidden()
                .frame(width: 180)
            }
            if let warning = model.translationRouteWarning {
                taskWarning(warning)
            }
            if !model.translationFollowsFast {
                RefineHairline()
                providerPickerRow(
                    title: "划词翻译平台",
                    selection: Binding(
                        get: { model.translationProviderID },
                        set: { model.setTranslationProvider($0) }
                    ),
                    including: model.translationProviderID
                )
                RefineHairline()
                modelFieldRow(
                    title: "划词翻译模型名",
                    text: Binding(
                        get: { model.translationModel },
                        set: { model.setTranslationModel($0) }
                    )
                )
            }
        }
    }

    private var polishChoice: Binding<PolishTaskChoice> {
        Binding(
            get: {
                if !model.fastModelOverride.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return .custom
                }
                return model.savedPolishMatchesRecommendation ? .recommendation : .saved
            },
            set: { choice in
                switch choice {
                case .saved:
                    model.useSavedPolishModel()
                case .recommendation:
                    model.applyPolishRecommendation()
                case .custom:
                    model.beginCustomPolish()
                }
            }
        )
    }

    private var extractionChoice: Binding<ExtractionTaskChoice> {
        Binding(
            get: {
                if model.extractionShowsRecommendation {
                    return .recommendation
                }
                if !model.isHybridEnabled || model.slowLoopMode == .followFastLoop {
                    return .followPolish
                }
                if model.slowLoopMode == .disabled {
                    return .disabled
                }
                return .custom
            },
            set: { choice in
                switch choice {
                case .followPolish:
                    model.setExtractionFollowPolish()
                case .recommendation:
                    model.applyExtractionRecommendation()
                case .custom:
                    model.beginCustomExtraction()
                case .disabled:
                    model.setExtractionDisabled()
                }
            }
        )
    }

    private func taskWarning(_ text: String) -> some View {
        GlassStatusBadge(text: text, tone: .warning)
            .padding(.horizontal, 14)
            .padding(.bottom, 6)
    }

    private func providerPickerRow(
        title: String,
        selection: Binding<ProviderPresetID?>,
        including selected: ProviderPresetID?
    ) -> some View {
        RefineSettingsRow(title: title) {
            Picker(title, selection: selection) {
                Text("请选择已配置平台").tag(ProviderPresetID?.none)
                ForEach(model.routeOptions(including: selected)) { preset in
                    Text(preset.displayName).tag(ProviderPresetID?.some(preset.id))
                }
            }
            .labelsHidden()
            .frame(width: 180)
        }
    }

    private func modelFieldRow(title: String, text: Binding<String>) -> some View {
        RefineSettingsRow(title: title) {
            TextField("模型名", text: text)
                .textFieldStyle(.roundedBorder)
                .frame(width: 180)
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

private enum PolishTaskChoice: String, CaseIterable, Identifiable {
    case saved
    case recommendation
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .saved: "使用已保存模型"
        case .recommendation: "跟随推荐"
        case .custom: "单独指定"
        }
    }
}

private enum ExtractionTaskChoice: String, CaseIterable, Identifiable {
    case followPolish
    case recommendation
    case custom
    case disabled

    var id: String { rawValue }

    var title: String {
        switch self {
        case .followPolish: "跟随润色"
        case .recommendation: "跟随推荐"
        case .custom: "单独指定"
        case .disabled: "关闭"
        }
    }
}

private enum SyntaxTaskChoice: String, CaseIterable, Identifiable {
    case followPolish
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .followPolish: "跟随润色"
        case .custom: "单独指定"
        }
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
