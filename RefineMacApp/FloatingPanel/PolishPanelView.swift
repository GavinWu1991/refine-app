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
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(model.appName ?? "Refine")
                    .font(.headline)
                Spacer()
                Button("关闭", action: onClose)
                    .buttonStyle(.glass)
            }
            GlassCard {
                TextEditor(text: $model.sourceText)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 70)
                    .overlay(alignment: .topLeading) {
                        if model.sourceText.isEmpty {
                            Text("输入或捕获要润色的英文")
                                .foregroundStyle(.secondary)
                                .padding(.top, 8)
                                .padding(.leading, 5)
                                .allowsHitTesting(false)
                        }
                    }
            }
            if !model.accessibilityTrusted {
                Text("需要允许辅助功能，才能读取其他应用里的选中文字。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Button("前往系统设置") {
                    AccessibilityPermission.request()
                }
                .buttonStyle(.glass)
            }
            if let message = model.message, !message.isEmpty {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            content
            HStack {
                Button("重新获取", action: onRecapture)
                Spacer()
                if model.origin == .draft && !model.isPartialPreview {
                    Button("润色") {
                        onNeedsKeyWindow()
                        model.startSession()
                    }
                    .keyboardShortcut(.return, modifiers: .command)
                }
            }
            .buttonStyle(.glass)
        }
        .padding(14)
        .frame(minWidth: 420, minHeight: 300)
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

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .noProvider:
            HStack {
                Text("还没有可用的提供商。先在设置里保存一个 API Key。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("打开设置") {
                    onNeedsKeyWindow()
                    onOpenSettings()
                }
                .buttonStyle(.glass)
            }
        case .idle:
            EmptyView()
        case .partialPreview:
            EmptyView()
        case .running:
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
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
        }
    }
}
