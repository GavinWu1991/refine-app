import SwiftUI
import RefineCore
import RefineMacSystem

struct PolishPanelView: View {
    @Bindable var model: PolishPanelModel
    var onRecapture: () -> Void
    var onClose: () -> Void
    var onNeedsKeyWindow: () -> Void
    var onOpenSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: GlassMetrics.itemSpacing) {
            headerBar
            sourceCard
            banners
            content
            footerBar
        }
        .padding(GlassMetrics.panelPadding)
        .frame(minWidth: 440, minHeight: 320)
        .background(.clear)
        .onAppear {
            model.refreshAccessibility()
        }
        .onChange(of: model.sourceText) { _, _ in
            model.refreshAccessibility()
        }
        .onKeyPress(.escape) {
            onClose()
            return .handled
        }
    }

    private var headerBar: some View {
        HStack(alignment: .center, spacing: GlassMetrics.controlSpacing) {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.appName ?? "Refine")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.primary)
                HStack(spacing: 6) {
                    GlassStatusBadge(
                        text: model.origin == .draft ? "草稿模式" : "选区润色",
                        tone: .neutral
                    )
                    if let provider = model.provider {
                        GlassStatusBadge(text: provider.displayName, tone: .positive)
                    }
                }
            }
            Spacer(minLength: 8)
            Button {
                onNeedsKeyWindow()
                onOpenSettings()
            } label: {
                Label("设置", systemImage: "slider.horizontal.3")
                    .labelStyle(.iconOnly)
            }
            .help("打开模型与设置")
            .buttonStyle(.glass)
            .controlSize(.small)

            Button("关闭", action: onClose)
                .buttonStyle(.glass)
                .controlSize(.small)
        }
    }

    private var sourceCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: GlassMetrics.controlSpacing) {
                GlassSectionHeader(model.origin == .draft ? "草稿输入" : "原文") {
                    Text("\(model.sourceText.count) 字符")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Divider()
                TextEditor(text: $model.sourceText)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 68, maxHeight: 120)
                    .overlay(alignment: .topLeading) {
                        if model.sourceText.isEmpty {
                            Text("输入或捕获要润色的英文")
                                .foregroundStyle(.secondary)
                                .padding(.top, 4)
                                .padding(.leading, 5)
                                .allowsHitTesting(false)
                        }
                    }
            }
        }
    }

    @ViewBuilder
    private var banners: some View {
        if !model.accessibilityTrusted {
            GlassNoticeBanner(
                "需要允许辅助功能，才能读取并原位替换其他应用里的选中文字。",
                tone: .warning,
                icon: "hand.raised"
            ) {
                Button("前往系统设置") {
                    AccessibilityPermission.request()
                }
                .buttonStyle(.glass)
                .controlSize(.small)
            }
        }
        if let message = model.message, !message.isEmpty {
            GlassNoticeBanner(
                message,
                tone: model.isPartialPreview ? .warning : .neutral,
                icon: model.isPartialPreview ? "exclamationmark.triangle" : "info.circle"
            )
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .noProvider:
            GlassNoticeBanner(
                "还没有可用的大模型配置。请先在设置中保存 API Key 并完成连通性检查。",
                tone: .warning,
                icon: "key"
            ) {
                Button("打开设置") {
                    onNeedsKeyWindow()
                    onOpenSettings()
                }
                .buttonStyle(.glass)
                .controlSize(.small)
            }
        case .idle, .partialPreview:
            EmptyView()
        case .running:
            ScrollView {
                VStack(alignment: .leading, spacing: GlassMetrics.itemSpacing) {
                    ForEach(Array(model.cards.enumerated()), id: \.element.id) { index, card in
                        ToneCardView(
                            card: card,
                            shortcutNumber: index + 1,
                            origin: model.origin,
                            onRetry: { model.retry(card.tone) },
                            onOpenSettings: {
                                onNeedsKeyWindow()
                                onOpenSettings()
                            },
                            onAdopt: { copyOnly in
                                model.adopt(card.tone, copyOnly: copyOnly)
                            }
                        )
                    }
                }
            }
            .scrollContentBackground(.hidden)
        }
    }

    private var footerBar: some View {
        HStack(spacing: GlassMetrics.controlSpacing) {
            Button("重新获取", action: onRecapture)
                .buttonStyle(.glass)
            Spacer()
            Text(model.phase == .running ? "Esc 关闭 · ⌘1–3 采纳" : "Esc 关闭")
                .font(.caption)
                .foregroundStyle(.secondary)
            if model.origin == .draft && !model.isPartialPreview {
                Button("润色 ⌘↩") {
                    onNeedsKeyWindow()
                    model.startSession()
                }
                .keyboardShortcut(.return, modifiers: .command)
                .buttonStyle(.glass)
            }
        }
    }
}
