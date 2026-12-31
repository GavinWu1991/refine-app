import SwiftUI
import RefineCore
import RefineMacSystem

struct PrivacySettingsView: View {
    var privacyPreferences: PrivacyPreferenceStore
    var customLibrary: CustomRedactionLibraryModel?
    var protectedTermsRepo: (any ProtectedTermRepository)? = nil

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var protectedTerms: [ProtectedTerm] = []
    @State private var newProtectedTerm: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: GlassMetrics.sectionSpacing) {
            masterSwitchCard
            displayChoicesCard
            protectedGlossaryCard
            recognitionMechanismsCard
            builtInCategoriesCard
            customLibrarySummaryCard
            if let customLibrary {
                OfflineRedactionSandboxCard(
                    preferences: privacyPreferences.preferences,
                    compiledCustomRules: customLibrary.compiledRules,
                    sandbox: customLibrary.sandboxModel
                )
            }
            complianceBoundaryCard
        }
        .task {
            await reloadProtectedTerms()
        }
    }

    private func reloadProtectedTerms() async {
        guard let protectedTermsRepo else { return }
        protectedTerms = (try? await protectedTermsRepo.listAll()) ?? []
    }

    private var protectedGlossaryCard: some View {
        RefineSettingsGroup(icon: "text.badge.checkmark", title: "个人术语白名单（不再改写）") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    TextField("添加专有名词或团队缩写（如 KubeFlowX）", text: $newProtectedTerm)
                        .textFieldStyle(.roundedBorder)
                    Button("添加") {
                        let term = newProtectedTerm.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !term.isEmpty, let repo = protectedTermsRepo else { return }
                        newProtectedTerm = ""
                        Task {
                            _ = try? await repo.upsertManual(term: term, at: Timestamp.string())
                            await reloadProtectedTerms()
                        }
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                    .disabled(newProtectedTerm.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || protectedTermsRepo == nil)
                }

                if protectedTerms.isEmpty {
                    Text("在候选框展开态右键点击某处改动选择「不再改写这个词」，或在此手动添加，润色时将原样保留。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(protectedTerms) { item in
                        HStack(spacing: 8) {
                            Toggle(item.term, isOn: Binding(
                                get: { item.isEnabled },
                                set: { enabled in
                                    guard let repo = protectedTermsRepo else { return }
                                    Task {
                                        try? await repo.setEnabled(id: item.id, enabled: enabled, at: Timestamp.string())
                                        await reloadProtectedTerms()
                                    }
                                }
                            ))
                            .toggleStyle(.checkbox)

                            Spacer()

                            if item.sourceKind == .autoRejected {
                                GlassStatusBadge(text: "自动沉淀", tone: .neutral)
                            }

                            Button("移除") {
                                guard let repo = protectedTermsRepo else { return }
                                Task {
                                    try? await repo.softDelete(id: item.id, at: Timestamp.string())
                                    await reloadProtectedTerms()
                                }
                            }
                            .buttonStyle(.glass)
                            .controlSize(.mini)
                        }
                    }
                }
            }
            .padding(14)
        }
    }

    // MARK: - 1. Master Switch Card

    private var masterSwitchCard: some View {
        RefineSettingsGroup(icon: "lock.shield", title: "本地离线脱敏总开关") {
            RefineSettingsRow(
                title: "发往云端前自动离线脱敏",
                description: "100% 在本机内存中完成检测与替换，云端仅收到安全占位符"
            ) {
                Toggle("", isOn: Binding(
                    get: { privacyPreferences.preferences.isEnabled },
                    set: { value in privacyPreferences.update { $0.isEnabled = value } }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
            }

            if privacyPreferences.preferences.isEnabled {
                RefineHairline()
                panelIconLegend
            }

            if !privacyPreferences.preferences.isEnabled {
                GlassNoticeBanner(
                    "已关闭脱敏保护：草稿中的密钥、密码与个人身份信息将明文发往云端模型。",
                    tone: .warning,
                    icon: "exclamationmark.triangle"
                )
                .padding(.horizontal, 14)
                .padding(.bottom, 8)

                iconLegendLine(
                    symbol: "shield",
                    active: false,
                    text: "候选框上的盾牌此时为灰色。悬停会显示「\(PanelChromeCopy.shieldOff)」",
                    tip: PanelChromeCopy.shieldOff
                )
                .padding(.horizontal, 14)
                .padding(.bottom, 12)

                RefineHairline()

                RefineSettingsRow(
                    title: "仍阻止高危凭据写入本地历史",
                    description: "即使关闭云端脱敏，采纳记录落入本地历史与全文检索时仍自动掩码高危凭据"
                ) {
                    Toggle("", isOn: Binding(
                        get: { privacyPreferences.preferences.protectSecretsInHistoryWhenDisabled },
                        set: { value in privacyPreferences.update { $0.protectSecretsInHistoryWhenDisabled = value } }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
            }
        }
    }

    // MARK: - Display choices

    private var displayChoicesCard: some View {
        RefineSettingsGroup(icon: "eye", title: "文本展示") {
            RefineSettingsRow(
                title: "润色文本中显示",
                description: polishDisplayDescription
            ) {
                RefineSegmentedControl(
                    selection: privacyPreferences.preferences.polishTextDisplay,
                    options: RedactionDisplayMode.allCases.map { .init(value: $0, label: $0.title) },
                    onSelect: { mode in privacyPreferences.update { $0.polishTextDisplay = mode } }
                )
            }

            RefineHairline()

            RefineSettingsRow(
                title: "历史中显示",
                description: "历史列表、记录详情和同一窗口里的知识点摘录。只改变阅读结果，不改已经保存的记录"
            ) {
                RefineSegmentedControl(
                    selection: privacyPreferences.preferences.historyTextDisplay,
                    options: RedactionDisplayMode.allCases.map { .init(value: $0, label: $0.title) },
                    onSelect: { mode in privacyPreferences.update { $0.historyTextDisplay = mode } }
                )
            }
        }
    }

    private var polishDisplayDescription: String {
        if privacyPreferences.preferences.polishTextDisplay == .original {
            return "紧凑框和展开框里的原文、流式结果和词级对比。带点状下划线的片段已经脱敏后发送，悬停会说明模型看到的是占位符。不改变发给模型的正文"
        }
        return "紧凑框和展开框里的原文、流式结果和词级对比。不改变发给模型的正文"
    }

    /// Explains the candidate-bar icons controlled by this page. Shown while redaction is on.
    private var panelIconLegend: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("候选框上的图标")
                .font(RefineTheme.Font.rowLabel)
                .foregroundStyle(.primary)

            iconLegendLine(
                symbol: "shield",
                active: false,
                text: "灰色盾牌表示关闭。悬停会显示「\(PanelChromeCopy.shieldOff)」",
                tip: PanelChromeCopy.shieldOff
            )
            iconLegendLine(
                symbol: "checkmark.shield",
                active: true,
                text: "带勾的蓝色盾牌表示已开启，这次没有命中。悬停会显示「\(PanelChromeCopy.shieldOnClear)」",
                tip: PanelChromeCopy.shieldOnClear
            )
            iconLegendLine(
                symbol: "shield",
                active: true,
                text: "普通蓝色盾牌表示已开启，这次有命中。悬停会显示「\(PanelChromeCopy.shieldOnHitsPattern)」",
                tip: PanelChromeCopy.shieldOnHitsPattern
            )
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(AliasTextSplitter.markedAttributed("原文"))
                    .font(RefineTheme.Font.rowDesc)
                    .frame(width: 28, alignment: .leading)
                Text("点状下划线只在「润色文本中显示」为「显示原文」时出现，标出已经脱敏后发送的片段。悬停会显示「\(AliasMarkCopy.tooltip)」")
                    .font(RefineTheme.Font.rowDesc)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .hoverTip(AliasMarkCopy.tooltip)
        }
        .padding(.horizontal, 14)
        .padding(.top, 4)
        .padding(.bottom, 12)
    }

    private func iconLegendLine(symbol: String, active: Bool, text: String, tip: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(active ? RefineTheme.accent : .secondary)
                .frame(width: 28, alignment: .leading)
            Text(text)
                .font(RefineTheme.Font.rowDesc)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .hoverTip(tip)
    }

    // MARK: - 2. Built-in Categories Card

    private var builtInCategoriesCard: some View {
        RefineSettingsGroup(icon: "checkmark.shield", title: "内置防护分类") {
            RefineSettingsRow(
                title: "第一梯队：研发凭据与密码",
                description: "API Key、PEM 私钥、JWT、含密码连接串与显式密码键值对（高危默认不落本地历史）"
            ) {
                Toggle("", isOn: Binding(
                    get: { privacyPreferences.preferences.enableTier1Secrets },
                    set: { value in privacyPreferences.update { $0.enableTier1Secrets = value } }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
            }

            RefineHairline()

            RefineSettingsRow(
                title: "第二梯队：证件号与银行卡",
                description: "身份证号（MOD 11-2 校验）、护照、SSN 与银行卡号（Luhn 校验，银行卡不落本地历史）"
            ) {
                Toggle("", isOn: Binding(
                    get: { privacyPreferences.preferences.enableIDAndBankCard },
                    set: { value in privacyPreferences.update { $0.enableIDAndBankCard = value } }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
            }

            RefineHairline()

            RefineSettingsRow(
                title: "第二梯队：手机号",
                description: "中国大陆及常见国际格式手机号"
            ) {
                Toggle("", isOn: Binding(
                    get: { privacyPreferences.preferences.enablePhone },
                    set: { value in privacyPreferences.update { $0.enablePhone = value } }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
            }

            RefineHairline()

            RefineSettingsRow(
                title: "第二梯队：邮箱地址",
                description: "可保留原文语义仅防模型改写，或替换为占位符彻底隐藏"
            ) {
                RefineSegmentedControl(
                    selection: privacyPreferences.preferences.emailMode,
                    options: EmailRedactionMode.allCases.map { .init(value: $0, label: $0.title) },
                    onSelect: { mode in privacyPreferences.update { $0.emailMode = mode } }
                )
            }

            RefineHairline()

            RefineSettingsRow(
                title: "第二梯队：内网 IP 与 MAC 地址",
                description: "私网 IPv4（10/172.16/192.168/127）、本地 IPv6 与 MAC 地址"
            ) {
                Toggle("", isOn: Binding(
                    get: { privacyPreferences.preferences.enableNetworkIdentifiers },
                    set: { value in privacyPreferences.update { $0.enableNetworkIdentifiers = value } }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
            }

            RefineHairline()

            RefineSettingsRow(
                title: "第二梯队：链接与路径",
                description: "http/https 链接（含查询串与账号密码）、mailto、file://、绝对文件路径与 UNC 路径"
            ) {
                Toggle("", isOn: Binding(
                    get: { privacyPreferences.preferences.enableURLAndPaths },
                    set: { value in privacyPreferences.update { $0.enableURLAndPaths = value } }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
            }

            if privacyPreferences.preferences.enableURLAndPaths {
                RefineHairline()

                RefineSettingsRow(
                    title: "历史记录中保留普通链接明文",
                    description: "默认关闭（与高危链接一样仅留掩码）；含账号密码或敏感参数的链接始终强制掩码"
                ) {
                    Toggle("", isOn: Binding(
                        get: { privacyPreferences.preferences.allowPlainURLInHistory },
                        set: { value in privacyPreferences.update { $0.allowPlainURLInHistory = value } }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
            }
        }
        .opacity(privacyPreferences.preferences.isEnabled ? 1 : 0.6)
    }

    // MARK: - 1.5. Three-Mechanism On-Device Recognition Card

    private var recognitionMechanismsCard: some View {
        let modelState = LocalPIIModelManager().currentState()
        return RefineSettingsGroup(icon: "cpu", title: "端侧三种识别机制（100% 本地离线）") {
            RefineSettingsRow(
                title: "机制 1：规则引擎与 Shannon 高熵检测",
                description: "始终在线底座：高精度正则覆盖凭据、证件、邮箱、URL/路径，结合 Shannon 熵捕获随机令牌"
            ) {
                GlassStatusBadge(text: "始终启用", tone: .positive)
            }

            RefineHairline()

            RefineSettingsRow(
                title: "机制 2：系统命名实体识别（推荐默认）",
                description: "调用 macOS 内置语义识别人名、组织名与地名；0 KB 包体增量、毫秒级离线完成"
            ) {
                Toggle("", isOn: Binding(
                    get: { privacyPreferences.preferences.enableSystemNER },
                    set: { value in privacyPreferences.update { $0.enableSystemNER = value } }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
            }

            RefineHairline()

            RefineSettingsRow(
                title: "机制 3：可选端侧隐私小模型",
                description: "补充中英混杂文本漏检；仅存于应用支持目录并校验 SHA-256 摘要，未就绪时自动退回机制 1 + 2"
            ) {
                Toggle("", isOn: Binding(
                    get: { privacyPreferences.preferences.enableLocalPIIModel },
                    set: { value in privacyPreferences.update { $0.enableLocalPIIModel = value } }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
            }

            if privacyPreferences.preferences.enableLocalPIIModel {
                GlassNoticeBanner(
                    "模型状态：\(modelState.statusText)",
                    tone: modelState.isReady ? .positive : .neutral,
                    icon: modelState.isReady ? "checkmark.seal" : "arrow.uturn.backward.circle"
                )
                .padding(.horizontal, 14)
                .padding(.bottom, 12)
            }
        }
        .opacity(privacyPreferences.preferences.isEnabled ? 1 : 0.6)
    }

    // MARK: - 3. Custom Redaction Library Summary Card

    private var customLibrarySummaryCard: some View {
        RefineSettingsGroup(icon: "text.badge.checkmark", title: "自定义脱敏词库（仅存本机）") {
            RefineSettingsRow(
                title: "启用自定义脱敏词库",
                description: "保护内部项目代号、未公开客户名、内部域名与自定义正则"
            ) {
                Toggle("", isOn: Binding(
                    get: { privacyPreferences.preferences.enableCustomLibrary },
                    set: { value in privacyPreferences.update { $0.enableCustomLibrary = value } }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
            }

            if let library = customLibrary {
                RefineHairline()

                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: GlassMetrics.controlSpacing) {
                        GlassStatusBadge(
                            text: "已启用 \(library.enabledCount) 条 · 共 \(library.totalCount) 条规则",
                            tone: library.enabledCount > 0 ? .positive : .neutral,
                            monospaced: true
                        )

                        Spacer(minLength: 8)

                        RefineIconButton(
                            systemImage: "plus",
                            tooltip: "快速新增自定义脱敏词条"
                        ) {
                            library.isLibrarySheetPresented = true
                            library.startAddNew()
                        }

                        RefineIconButton(
                            systemImage: "list.bullet.rectangle",
                            tooltip: "打开并管理自定义脱敏词库"
                        ) {
                            library.openLibrary()
                        }
                    }

                    if !library.tagCounts.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(library.tagCounts, id: \.tag) { item in
                                    GlassStatusBadge(
                                        text: "\(item.tag.displayName) ×\(item.count)",
                                        tone: item.tag == .secret ? .warning : .neutral
                                    )
                                }
                            }
                            .padding(.vertical, 1)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }
        }
    }

    // MARK: - 5. Compliance & Boundary Notice Card

    private var complianceBoundaryCard: some View {
        RefineSettingsGroup(icon: "doc.text.magnifyingglass", title: "隐私承诺与脱敏边界") {
            VStack(alignment: .leading, spacing: 8) {
                boundaryBullet("100% 本地离线执行：所有检测、占位符替换与采纳还原均在你的 Mac 本机内存中完成，不经由任何 Refine 中转服务器。")
                boundaryBullet("直连所选模型提供商：你的润色请求由本机直连你配置的模型接口，API Key 仅存于系统登录钥匙串（Login Keychain）。")
                boundaryBullet("凭据不留痕：单次润色映射仅存于内存，会话结束即销毁；高危密钥、密码、私钥与银行卡号不会明文写入本地历史、全文检索或后台复盘提炼。")
                boundaryBullet("真实边界说明：内置规则属于高置信度自动化防护，无法 100% 识别所有非结构化自然语言机密（如口语描述的商业报价或未收录人名），建议配合自定义敏感词库使用。")
            }
            .font(RefineTheme.Font.rowDesc)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(14)
        }
    }

    private func boundaryBullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text("•")
                .foregroundStyle(.secondary)
            Text(text)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

@MainActor
@Observable
final class OfflineRedactionSandboxModel {
    var sampleText = ""
    private(set) var result: RedactionResult?
    private var debounceTask: Task<Void, Never>?

    func scheduleRun(preferences: RedactionPreferences, compiledCustomRules: CompiledCustomRules) {
        debounceTask?.cancel()
        let text = sampleText
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            result = nil
            return
        }
        debounceTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(100))
            } catch {
                return
            }
            let computed = await Task.detached(priority: .userInitiated) {
                let external = OnDevicePIIRecognizer().detect(in: text, preferences: preferences)
                return RedactionEngine().redact(
                    text,
                    preferences: preferences,
                    customRules: compiledCustomRules,
                    externalSpans: external
                )
            }.value
            guard !Task.isCancelled else { return }
            self?.result = computed
        }
    }
}

/// Reusable 100% offline live redaction test sandbox (used in both PrivacySettingsView and CustomRedactionLibraryView).
struct OfflineRedactionSandboxCard: View {
    let preferences: RedactionPreferences
    let compiledCustomRules: CompiledCustomRules
    @Bindable var sandbox: OfflineRedactionSandboxModel

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        RefineSettingsGroup(icon: "testtube.2", title: "本地脱敏测试（100% 离线实时验证）") {
            VStack(alignment: .leading, spacing: 10) {
                TextEditor(text: $sandbox.sampleText)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.primary)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 68, maxHeight: 110)
                    .padding(8)
                    .background(
                        RoundedRectangle(cornerRadius: RefineTheme.Radius.control, style: .continuous)
                            .fill(RefineTheme.controlFill(reduceTransparency: reduceTransparency))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: RefineTheme.Radius.control, style: .continuous)
                            .strokeBorder(RefineTheme.stroke(reduceTransparency: reduceTransparency), lineWidth: 0.75)
                    )
                    .overlay(alignment: .topLeading) {
                        if sandbox.sampleText.isEmpty {
                            Text("粘贴任意包含测试密钥、身份证号、手机号或自定义词条的样例文本…")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .padding(.top, 12)
                                .padding(.leading, 13)
                                .allowsHitTesting(false)
                        }
                    }

                if let result = sandbox.result, result.hasRedactions {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            GlassStatusBadge(
                                text: "命中 \(result.totalRedactedCount) 处",
                                tone: .positive,
                                monospaced: true
                            )
                            ForEach(result.categoryCounts) { summary in
                                GlassStatusBadge(
                                    text: "\(summary.sourceOrigin)·\(summary.category.displayName) ×\(summary.count)",
                                    tone: summary.isCustom ? .warning : .neutral
                                )
                            }
                        }
                        .padding(.vertical, 1)
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        Text("实际发往云端的脱敏文本：")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Text(result.redactedText)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .background(
                                RoundedRectangle(cornerRadius: RefineTheme.Radius.control, style: .continuous)
                                    .fill(RefineTheme.controlFill(reduceTransparency: reduceTransparency))
                            )
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        Text("占位符映射预览（仅存内存，不落盘）：")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        ForEach(result.map.entries.values.sorted(by: { $0.placeholder < $1.placeholder }), id: \.placeholder) { entry in
                            HStack(spacing: 6) {
                                Text(entry.placeholder)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.primary)
                                Text("→")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text(entry.maskedDisplay)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer(minLength: 8)
                                Text(entry.source.originLabel)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                } else if !sandbox.sampleText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(preferences.isEnabled ? "未命中任何敏感信息，原文将直接发送。" : "脱敏总开关已关闭，原文将直接发送。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(14)
        }
        .onChange(of: sandbox.sampleText) { _, _ in
            sandbox.scheduleRun(preferences: preferences, compiledCustomRules: compiledCustomRules)
        }
        .onChange(of: preferences) { _, _ in
            sandbox.scheduleRun(preferences: preferences, compiledCustomRules: compiledCustomRules)
        }
        .onChange(of: compiledCustomRules.activeCount) { _, _ in
            sandbox.scheduleRun(preferences: preferences, compiledCustomRules: compiledCustomRules)
        }
    }
}
