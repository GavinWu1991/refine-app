import SwiftUI
import RefineCore

struct CustomProviderEditorSheet: View {
    @Bindable var registry: ProviderRegistryModel
    let existing: CustomProviderDefinition?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var displayName: String
    @State private var wireProtocol: ProviderProtocol
    @State private var baseURLString: String
    @State private var defaultModel: String
    @State private var requiresAPIKey: Bool
    @State private var structuredOutputMode: StructuredOutputMode
    @State private var apiKeyInput: String = ""
    @State private var headerPairs: [(id: UUID, key: String, value: String)]
    @State private var localError: String?
    @State private var discoveredModels: [String] = []
    @State private var modelFilter = ""
    @State private var latencyMs: Int?
    @State private var isWorking = false

    init(registry: ProviderRegistryModel, existing: CustomProviderDefinition?) {
        self.registry = registry
        self.existing = existing
        _displayName = State(initialValue: existing?.displayName ?? "")
        _wireProtocol = State(initialValue: existing?.wireProtocol ?? .openaiCompatible)
        _baseURLString = State(initialValue: existing?.baseURLString ?? "https://api.openai.com/v1")
        _defaultModel = State(initialValue: existing?.defaultModel ?? "")
        _requiresAPIKey = State(initialValue: existing?.requiresAPIKey ?? true)
        _structuredOutputMode = State(initialValue: existing?.structuredOutputMode ?? .auto)
        let pairs = (existing?.extraHeaders ?? [:])
            .sorted { $0.key < $1.key }
            .map { (id: UUID(), key: $0.key, value: $0.value) }
        _headerPairs = State(initialValue: pairs)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(existing == nil ? "新增自定义提供商" : "编辑自定义提供商")
                    .font(.headline)
                Spacer()
                Button("取消") { dismiss() }
                    .buttonStyle(.glass)
                    .controlSize(.small)
            }

            if let errorText = localError ?? registry.lastError {
                GlassNoticeBanner(errorText, tone: .negative, icon: "exclamationmark.triangle")
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    GlassCard {
                        VStack(alignment: .leading, spacing: 10) {
                            TextField("显示名称（如 公司代理 / Local Gateway）", text: $displayName)
                                .textFieldStyle(.roundedBorder)

                            Picker("通信协议", selection: $wireProtocol) {
                                Text("OpenAI Compatible").tag(ProviderProtocol.openaiCompatible)
                                Text("Anthropic").tag(ProviderProtocol.anthropic)
                            }
                            .pickerStyle(.segmented)

                            TextField("Base URL（仅支持 http:// 或 https://）", text: $baseURLString)
                                .textFieldStyle(.roundedBorder)

                            HStack(spacing: 8) {
                                TextField("默认模型 ID（如 gpt-4o-mini / claude-sonnet-4-5）", text: $defaultModel)
                                    .textFieldStyle(.roundedBorder)

                                Button("拉取模型列表") {
                                    Task { await runFetchModels() }
                                }
                                .buttonStyle(.glass)
                                .controlSize(.small)
                                .disabled(isWorking)
                            }

                            if !discoveredModels.isEmpty {
                                VStack(alignment: .leading, spacing: 6) {
                                    TextField("筛选模型名称…", text: $modelFilter)
                                        .textFieldStyle(.roundedBorder)
                                    let filtered = discoveredModels.filter {
                                        modelFilter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                            || $0.localizedCaseInsensitiveContains(modelFilter)
                                    }
                                    Picker("选择已发现模型", selection: $defaultModel) {
                                        Text("自定义输入").tag(defaultModel)
                                        ForEach(filtered.prefix(60), id: \.self) { modelID in
                                            Text(modelID).tag(modelID)
                                        }
                                    }
                                    .labelsHidden()
                                }
                            }

                            Toggle("需要 API Key 鉴权", isOn: $requiresAPIKey)

                            if requiresAPIKey {
                                SecureField(
                                    existing == nil ? "API Key（仅存系统登录钥匙串）" : "更新 API Key（留空保持原有钥匙串密钥）",
                                    text: $apiKeyInput
                                )
                                .textFieldStyle(.roundedBorder)
                            }

                            Picker("结构化输出模式", selection: $structuredOutputMode) {
                                ForEach(StructuredOutputMode.allCases) { mode in
                                    Text(mode.title).tag(mode)
                                }
                            }
                        }
                    }

                    GlassCard {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("非敏感自定义请求头")
                                    .font(.subheadline.weight(.semibold))
                                Spacer()
                                Button("添加请求头") {
                                    headerPairs.append((id: UUID(), key: "", value: ""))
                                }
                                .buttonStyle(.glass)
                                .controlSize(.small)
                            }
                            Text("支持 HTTP-Referer、X-Title 等网关路由头；禁止填入 Authorization 或 x-api-key。")
                                .font(.caption)
                                .foregroundStyle(.secondary)

                            ForEach($headerPairs, id: \.id) { $pair in
                                HStack(spacing: 6) {
                                    TextField("Header 名称", text: $pair.key)
                                        .textFieldStyle(.roundedBorder)
                                    TextField("Header 值", text: $pair.value)
                                        .textFieldStyle(.roundedBorder)
                                    Button {
                                        headerPairs.removeAll { $0.id == pair.id }
                                    } label: {
                                        Image(systemName: "trash")
                                    }
                                    .buttonStyle(.glass)
                                    .controlSize(.small)
                                }
                            }
                        }
                    }
                }
            }

            HStack {
                Button("测试连接") {
                    Task { await runTestConnection() }
                }
                .buttonStyle(.glass)
                .controlSize(.small)
                .disabled(isWorking)

                if let latencyMs {
                    GlassStatusBadge(text: "延迟 \(latencyMs) ms", tone: .positive)
                }

                Spacer()

                Button(existing == nil ? "创建" : "保存") {
                    saveAndClose()
                }
                .buttonStyle(.glass)
                .controlSize(.regular)
                .disabled(isWorking)
            }
        }
        .padding(18)
        .frame(width: 540, height: 560)
        .background(sheetBackground)
    }

    @ViewBuilder
    private var sheetBackground: some View {
        if reduceTransparency {
            Color(nsColor: .windowBackgroundColor)
        } else {
            Rectangle().fill(.ultraThinMaterial)
        }
    }

    private func buildValidatedHeaders() -> [String: String]? {
        var dict: [String: String] = [:]
        for pair in headerPairs {
            let k = pair.key.trimmingCharacters(in: .whitespacesAndNewlines)
            let v = pair.value.trimmingCharacters(in: .whitespacesAndNewlines)
            if k.isEmpty && v.isEmpty { continue }
            dict[k] = v
        }
        do {
            return try ExtraHeaderValidator.validate(dict)
        } catch let error as ExtraHeaderValidationError {
            switch error {
            case .emptyName:
                localError = "请求头名称不能为空。"
            case .invalidCharacters(let name):
                localError = "请求头「\(name)」包含非法字符。"
            case .forbiddenAuthHeader(let name):
                localError = "禁止在自定义请求头中填写「\(name)」，请改用上方的 API Key 输入框。"
            }
            return nil
        } catch {
            localError = error.localizedDescription
            return nil
        }
    }

    private func makeDraftCredentials() -> LLMCredentials? {
        localError = nil
        guard let url = EndpointPolicy.validateURL(baseURLString) else {
            localError = "Base URL 无效，仅支持 http:// 或 https:// 地址。"
            return nil
        }
        guard let headers = buildValidatedHeaders() else { return nil }
        return LLMCredentials(
            provider: existing?.providerID ?? .customOpenAI,
            wireProtocol: wireProtocol,
            apiKey: apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines),
            baseURL: url,
            model: defaultModel.trimmingCharacters(in: .whitespacesAndNewlines),
            structuredOutputMode: structuredOutputMode,
            extraHeaders: headers
        )
    }

    private func runFetchModels() async {
        guard let creds = makeDraftCredentials() else { return }
        isWorking = true
        defer { isWorking = false }
        let models = await registry.fetchModels(for: creds.provider, overrideCredentials: creds)
        discoveredModels = models
        if defaultModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let first = models.first {
            defaultModel = first
        }
    }

    private func runTestConnection() async {
        guard let creds = makeDraftCredentials() else { return }
        guard !creds.model.isEmpty else {
            localError = "请先填写或拉取默认模型 ID 后再测试连接。"
            return
        }
        isWorking = true
        defer { isWorking = false }
        if let result = await registry.testConnection(for: creds.provider, overrideCredentials: creds),
           result.status == .accepted {
            latencyMs = result.latencyMs
        }
    }

    private func saveAndClose() {
        localError = nil
        guard let headers = buildValidatedHeaders() else { return }
        if let existing {
            if registry.updateCustomProvider(
                existing,
                displayName: displayName,
                wireProtocol: wireProtocol,
                baseURLString: baseURLString,
                defaultModel: defaultModel,
                requiresAPIKey: requiresAPIKey,
                structuredOutputMode: structuredOutputMode,
                extraHeaders: headers,
                apiKey: apiKeyInput.isEmpty ? nil : apiKeyInput
            ) != nil {
                dismiss()
            }
        } else {
            if registry.createCustomProvider(
                displayName: displayName,
                wireProtocol: wireProtocol,
                baseURLString: baseURLString,
                defaultModel: defaultModel,
                requiresAPIKey: requiresAPIKey,
                structuredOutputMode: structuredOutputMode,
                extraHeaders: headers,
                apiKey: apiKeyInput
            ) != nil {
                dismiss()
            }
        }
    }
}
