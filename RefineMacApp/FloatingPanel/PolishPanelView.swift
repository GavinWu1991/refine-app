import SwiftUI
import RefineCore
import RefineMacSystem

struct PolishPanelView: View {
    @Bindable var model: PolishPanelModel
    var onRecapture: () -> Void
    var onClose: () -> Void
    var onNeedsKeyWindow: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(model.appName ?? "Refine")
                    .font(.headline)
                Spacer()
                Button("关闭", action: onClose)
                    .buttonStyle(.glass)
                Picker("语气", selection: $model.tone) {
                    ForEach(TonePreset.allCases) { tone in
                        Text(tone.title).tag(tone)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 220)
            }
            Picker("提供商", selection: $model.provider) {
                ForEach(ModelProvider.allCases) { provider in
                    Text(provider.displayName).tag(provider)
                }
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
            GlassCard {
                DiffReadout(diff: model.diff, fallback: model.polishedText)
                    .frame(minHeight: 70, alignment: .topLeading)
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
            if case .failed(let message) = model.phase {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.red)
            }
            HStack {
                Button("重新获取", action: onRecapture)
                Button(model.phase == .streaming ? "润色中…" : "润色") {
                    onNeedsKeyWindow()
                    model.polish()
                }
                .disabled(model.phase == .streaming)
                Spacer()
                Button("仅复制") { model.adopt(replacing: false) }
                Button("替换") { model.adopt(replacing: true) }
                    .keyboardShortcut(.return, modifiers: [])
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
}
