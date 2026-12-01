import SwiftUI
import RefineCore

struct StyleEditorSheet: View {
    @Bindable var model: StyleLibraryModel
    var onOpenModelSettings: () -> Void

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private static let localeChoices: [(label: String, tag: String)] = [
        ("保持原语言", ""),
        ("美式英语 (en-US)", "en-US"),
        ("简体中文 (zh-CN)", "zh-CN"),
        ("日语 (ja-JP)", "ja-JP"),
        ("韩语 (ko-KR)", "ko-KR"),
        ("法语 (fr-FR)", "fr-FR"),
        ("德语 (de-DE)", "de-DE"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: GlassMetrics.sectionSpacing) {
            GlassSectionHeader(
                model.isEditingExisting ? "编辑自定义风格" : "新建自定义风格",
                subtitle: "核心护栏由系统自动锁定：仅输出正文、保留受保护片段与段落结构",
                prominent: true
            ) {
                HStack(spacing: GlassMetrics.controlSpacing) {
                    Button("取消") {
                        model.dismissEditor()
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)

                    Button(model.isSaving ? "保存中…" : "保存") {
                        model.saveEditor()
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                    .disabled(model.isSaving)
                }
            }

            if let error = model.formError {
                GlassNoticeBanner(error, tone: .negative, icon: "exclamationmark.triangle")
            }

            ScrollView {
                VStack(alignment: .leading, spacing: GlassMetrics.sectionSpacing) {
                    starterPresetsSection
                    formFieldsSection
                    livePreviewSection
                }
            }
            .scrollContentBackground(.hidden)
        }
        .padding(GlassMetrics.pagePadding)
        .frame(minWidth: 560, idealWidth: 620, minHeight: 560, idealHeight: 620)
        .background(GlassBackground(material: .thinMaterial))
        .onDisappear {
            model.stopLivePreview()
        }
    }

    // MARK: - Starter Presets

    private var starterPresetsSection: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: GlassMetrics.controlSpacing) {
                Text("官方示例模板（点击一键填入）")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: GlassMetrics.controlSpacing) {
                        ForEach(StyleStarterPreset.all) { preset in
                            Button(preset.name) {
                                model.applyStarterPreset(preset)
                            }
                            .buttonStyle(.glass)
                            .controlSize(.small)
                            .help(preset.summary)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Form Fields

    private var formFieldsSection: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: GlassMetrics.itemSpacing) {
                let nameCount = model.formName.trimmingCharacters(in: .whitespacesAndNewlines).count
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("风格名称 *")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                        Spacer()
                        Text("\(nameCount) / \(StyleValidator.recommendedNameLength) 建议（上限 \(StyleValidator.maxNameLength)）")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(nameCount > StyleValidator.maxNameLength ? .red : .secondary)
                    }
                    TextField("例如：极简提炼、高情商婉拒、商务英文", text: $model.formName)
                        .textFieldStyle(.roundedBorder)
                }

                let instructionCount = model.formInstruction.trimmingCharacters(in: .whitespacesAndNewlines).count
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("风格指令 *")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                        Spacer()
                        Text("\(instructionCount) / \(StyleValidator.maxInstructionLength)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(instructionCount > StyleValidator.maxInstructionLength ? .red : .secondary)
                    }
                    TextEditor(text: $model.formInstruction)
                        .font(.body)
                        .foregroundStyle(.primary)
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 88, maxHeight: 130)
                        .padding(8)
                        .background(
                            RoundedRectangle(cornerRadius: GlassMetrics.controlRadius, style: .continuous)
                                .fill(RefineTheme.controlFill(reduceTransparency: reduceTransparency))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: GlassMetrics.controlRadius, style: .continuous)
                                .strokeBorder(
                                    RefineTheme.stroke(reduceTransparency: reduceTransparency),
                                    lineWidth: 0.75
                                )
                        )
                    Text("用自然语言描述期望语气、篇幅与结构；核心护栏会自动禁止模型输出解释或破坏代码/工单号。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                let summaryCount = model.formSummary.trimmingCharacters(in: .whitespacesAndNewlines).count
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("适用说明（可选）")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                        Spacer()
                        Text("\(summaryCount) / \(StyleValidator.maxSummaryLength)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(summaryCount > StyleValidator.maxSummaryLength ? .red : .secondary)
                    }
                    TextField("用于列表说明与悬停提示，例如：适合周报与客户邮件", text: $model.formSummary)
                        .textFieldStyle(.roundedBorder)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("目标语言覆盖（可选）")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)

                    HStack(spacing: GlassMetrics.controlSpacing) {
                        Menu {
                            ForEach(Self.localeChoices, id: \.tag) { choice in
                                Button(choice.label) {
                                    model.formTargetLocale = choice.tag
                                }
                            }
                        } label: {
                            Label(localeMenuLabel, systemImage: "globe")
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()

                        TextField("自定义 BCP-47 标签，如 en-US / ja-JP（留空保持原语言）", text: $model.formTargetLocale)
                            .textFieldStyle(.roundedBorder)
                    }
                }
            }
        }
    }

    private var localeMenuLabel: String {
        let trimmed = model.formTargetLocale.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return "预设：保持原语言"
        }
        return Self.localeChoices.first(where: { $0.tag == trimmed })?.label ?? "预设：\(trimmed)"
    }

    // MARK: - Q1 Live Streaming Preview

    private var livePreviewSection: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: GlassMetrics.itemSpacing) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("即改即试预览")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text("使用当前表单未保存的指令发起真实流式试写，随时可停止")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    if model.previewStatus == .streaming {
                        Button("停止") {
                            model.stopLivePreview()
                        }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                    } else {
                        Button("试写") {
                            model.runLivePreview()
                        }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                    }
                }

                TextEditor(text: $model.previewDraft)
                    .font(RefineTheme.Font.expandedToneText)
                    .foregroundStyle(.primary)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 54, maxHeight: 82)
                    .padding(8)
                    .background(
                        RoundedRectangle(cornerRadius: GlassMetrics.controlRadius, style: .continuous)
                            .fill(RefineTheme.controlFill(reduceTransparency: reduceTransparency))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: GlassMetrics.controlRadius, style: .continuous)
                            .strokeBorder(
                                RefineTheme.stroke(reduceTransparency: reduceTransparency),
                                lineWidth: 0.75
                            )
                    )

                previewOutputBody
            }
        }
    }

    @ViewBuilder
    private var previewOutputBody: some View {
        switch model.previewStatus {
        case .idle:
            Text("点击「试写」查看润色结果预览。")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .streaming:
            HStack(alignment: .bottom, spacing: 2) {
                Text(model.previewOutput.isEmpty ? "正在生成…" : model.previewOutput)
                    .font(RefineTheme.Font.expandedToneText)
                    .foregroundStyle(model.previewOutput.isEmpty ? .secondary : .primary)
                    .lineSpacing(4)
                RoundedRectangle(cornerRadius: 1, style: .continuous)
                    .fill(RefineTheme.accent)
                    .frame(width: 2, height: 14)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
            .background(
                RoundedRectangle(cornerRadius: GlassMetrics.controlRadius, style: .continuous)
                    .fill(RefineTheme.controlFill(reduceTransparency: reduceTransparency))
            )
        case .completed(let truncated):
            VStack(alignment: .leading, spacing: 6) {
                Text(model.previewOutput)
                    .font(RefineTheme.Font.expandedToneText)
                    .foregroundStyle(.primary)
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(
                        RoundedRectangle(cornerRadius: GlassMetrics.controlRadius, style: .continuous)
                            .fill(RefineTheme.controlFill(reduceTransparency: reduceTransparency))
                    )
                if truncated {
                    GlassStatusBadge(text: "试写输出因长度上限截断", tone: .warning)
                }
            }
        case .failed(let message):
            GlassNoticeBanner(message, tone: .negative, icon: "exclamationmark.circle") {
                if model.previewNeedsModelSetup {
                    Button("前往模型配置") {
                        model.dismissEditor()
                        onOpenModelSettings()
                    }
                    .buttonStyle(.glass)
                    .controlSize(.mini)
                }
            }
        case .cancelled:
            Text("已停止试写。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
