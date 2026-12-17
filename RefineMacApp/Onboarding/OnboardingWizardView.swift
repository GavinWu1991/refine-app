import SwiftUI
import RefineCore
import RefineMacSystem

struct OnboardingWizardView: View {
    @Bindable var model: OnboardingWizardModel
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            stepHeader

            Divider()

            Group {
                switch model.currentStep {
                case .accessibility:
                    accessibilityStepView
                case .modelSetup:
                    modelSetupStepView
                case .ready:
                    readyStepView
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(22)
        .frame(width: 560, height: 500)
        .background(windowBackground)
        .onAppear {
            if model.currentStep == .accessibility {
                model.startPollingAccessibility()
            }
        }
        .onDisappear {
            model.stopPollingAccessibility()
        }
        .onExitCommand {
            model.dismissForLater()
        }
    }

    @ViewBuilder
    private var windowBackground: some View {
        if reduceTransparency {
            Color(nsColor: .windowBackgroundColor)
        } else {
            Rectangle().fill(.ultraThinMaterial)
        }
    }

    private var stepHeader: some View {
        HStack(spacing: 10) {
            stepBadge(index: 1, title: "辅助功能权限", step: .accessibility)
            Image(systemName: "chevron.right")
                .font(.caption2)
                .foregroundStyle(.secondary)
            stepBadge(index: 2, title: "配置模型", step: .modelSetup)
            Image(systemName: "chevron.right")
                .font(.caption2)
                .foregroundStyle(.secondary)
            stepBadge(index: 3, title: "准备就绪", step: .ready)
        }
    }

    private func stepBadge(index: Int, title: String, step: OnboardingStep) -> some View {
        let isActive = model.currentStep == step
        let isDone: Bool = {
            switch step {
            case .accessibility: return model.accessibilityGranted
            case .modelSetup: return model.modelConfigured
            case .ready: return model.currentStep == .ready
            }
        }()
        return HStack(spacing: 5) {
            Text(isDone && !isActive ? "✓" : "\(index)")
                .font(.caption2.weight(.bold))
                .frame(width: 18, height: 18)
                .background(isActive ? Color.accentColor : (isDone ? Color.green.opacity(0.25) : Color.secondary.opacity(0.2)))
                .foregroundStyle(isActive ? .white : .primary)
                .clipShape(Circle())
            Text(title)
                .font(.caption.weight(isActive ? .semibold : .regular))
                .foregroundStyle(isActive ? .primary : .secondary)
        }
    }

    // MARK: - Step 1: Accessibility

    private var accessibilityStepView: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("第 1 步：开启「辅助功能」权限")
                .font(.title3.weight(.semibold))

            GlassCard {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Refine 只有在你主动按下快捷键时，才会读取你选中的英文内容，并在你确认后把润色结果替回原输入框。")
                        .font(.subheadline)
                        .foregroundStyle(.primary)

                    Text("我们不会在后台监控你的键盘输入，也不会保存无关窗口的内容。")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 10) {
                        Button("打开系统设置并授权") {
                            model.requestAccessibility()
                        }
                        .buttonStyle(.glass)

                        if model.accessibilityGranted {
                            GlassStatusBadge(text: "✓ 已授权", tone: .positive)
                        } else {
                            GlassStatusBadge(text: "等待授权…", tone: .warning)
                        }
                    }
                }
            }

            if !model.accessibilityGranted {
                GlassNoticeBanner(
                    "在「系统设置 → 隐私与安全性 → 辅助功能」中打开 Refine 开关后，本页面会自动刷新状态，无需重启应用。",
                    tone: .neutral,
                    icon: "hand.raised"
                )
            }

            Spacer()

            HStack {
                Button("稍后完成") {
                    model.dismissForLater()
                }
                .buttonStyle(.glass)

                Spacer()

                Button("下一步") {
                    model.advanceFromAccessibility()
                }
                .buttonStyle(.glass)
                .disabled(!model.accessibilityGranted)
            }
        }
    }

    // MARK: - Step 2: Model & Token

    private var modelSetupStepView: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("第 2 步：配置 AI 模型")
                .font(.title3.weight(.semibold))

            GlassCard {
                VStack(alignment: .leading, spacing: 10) {
                    Text("直接粘贴你的 API Token，Refine 会在本地自动识别所属平台；密钥仅存放在当前用户的系统登录钥匙串中。")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    SecureField("粘贴 API Token（如 sk-ant-... / sk-proj-... / AIza...）", text: $model.rawToken)
                        .textFieldStyle(.roundedBorder)
                        .disabled(model.isVerifying)

                    detectionFeedbackView

                    if let provider = model.selectedProvider {
                        HStack(spacing: 8) {
                            Text("默认模型：")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            TextField(provider.defaultModel, text: $model.selectedModel)
                                .textFieldStyle(.roundedBorder)
                                .disabled(model.isVerifying)
                        }
                    }
                }
            }

            if let error = model.verificationError {
                GlassNoticeBanner(error, tone: .negative, icon: "exclamationmark.triangle")
            }

            HStack(spacing: 10) {
                Button("使用本机 Ollama（无需 Token）") {
                    model.useLocalOllama()
                }
                .buttonStyle(.glass)
                .controlSize(.small)
                .disabled(model.isVerifying)

                Button("前往高级设置") {
                    model.openAdvancedSettings()
                }
                .buttonStyle(.glass)
                .controlSize(.small)
                .disabled(model.isVerifying)
            }

            Spacer()

            HStack {
                Button("稍后完成") {
                    model.dismissForLater()
                }
                .buttonStyle(.glass)
                .disabled(model.isVerifying)

                Spacer()

                if model.canSkipVerification {
                    Button("跳过验证并保存") {
                        model.skipVerificationAndSave()
                    }
                    .buttonStyle(.glass)
                    .disabled(model.isVerifying)
                }

                Button(model.isVerifying ? "正在验证…" : "验证并保存") {
                    Task { await model.verifyAndSave() }
                }
                .buttonStyle(.glass)
                .disabled(model.isVerifying || model.selectedProvider == nil)
            }
        }
    }

    @ViewBuilder
    private var detectionFeedbackView: some View {
        switch model.detectionResult {
        case .matched(let id):
            HStack(spacing: 8) {
                GlassStatusBadge(text: "✓ 已识别：\(id.displayName)", tone: .positive)
                Text("已自动预填推荐模型")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        case .ambiguous(let candidates):
            VStack(alignment: .leading, spacing: 6) {
                Text("检测到通用 sk- 前缀，请点选对应的模型平台（不会向无关平台发送密钥）：")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    ForEach(candidates) { candidate in
                        Button(candidate.displayName) {
                            model.selectProvider(candidate)
                        }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                    }
                }
            }
        case .unknown, .none:
            Picker("选择模型平台", selection: Binding(
                get: { model.selectedProvider ?? .openai },
                set: { model.selectProvider($0) }
            )) {
                ForEach(ProviderCatalog.allPresets.filter { $0.id != .customOpenAI }) { preset in
                    Text(preset.displayName).tag(preset.id)
                }
            }
            .onAppear {
                if model.selectedProvider == nil && model.detectionResult == .unknown {
                    model.selectProvider(.openai)
                }
            }
        }
    }

    // MARK: - Step 3: Ready

    private var readyStepView: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("第 3 步：准备就绪")
                .font(.title3.weight(.semibold))

            GlassCard {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("辅助功能权限")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        GlassStatusBadge(
                            text: model.accessibilityGranted ? "已授权" : "尚未授权",
                            tone: model.accessibilityGranted ? .positive : .warning
                        )
                    }
                    HStack {
                        Text("当前默认模型")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(model.selectedProvider?.displayName ?? "未配置") · \(model.selectedModel)")
                            .font(.caption.weight(.medium))
                    }
                    HStack {
                        Text("全局唤起快捷键")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(GlobalShortcutStore.current.display)
                            .font(.caption.monospaced().weight(.semibold))
                    }
                }
            }

            GlassCard {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("快速试写预览（可选）")
                            .font(.caption.weight(.semibold))
                        Spacer()
                        Button("试写一次") {
                            model.runQuickTrySample()
                        }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                    }
                    TextField("输入英文草稿…", text: $model.quickTryInput)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)
                    if let result = model.quickTryResult {
                        Text(result)
                            .font(.caption)
                            .foregroundStyle(.primary)
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.accentColor.opacity(0.1))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                }
            }

            Spacer()

            HStack {
                Spacer()
                Button("开始使用") {
                    model.completeAndDismiss()
                }
                .buttonStyle(.glass)
            }
        }
    }
}
