import SwiftUI
import RefineCore

struct PolishPanelView: View {
    @Bindable var model: PolishPanelModel
    var onRecapture: () -> Void
    var onNeedsKeyWindow: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(model.appName ?? "Refine")
                    .font(.headline)
                Spacer()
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
            TextEditor(text: $model.sourceText)
                .font(.body)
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
            DiffText(diff: model.diff, fallback: model.polishedText)
                .frame(minHeight: 70, alignment: .topLeading)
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
        }
        .padding(14)
        .frame(minWidth: 420, minHeight: 300)
        .onKeyPress(.escape) {
            model.cancel()
            return .handled
        }
    }
}

private struct DiffText: View {
    var diff: WordDiff
    var fallback: String

    var body: some View {
        Text(attributed)
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
    }

    private var attributed: AttributedString {
        guard !diff.changes.isEmpty else {
            return AttributedString(fallback)
        }
        var result = AttributedString()
        for change in diff.changes {
            var piece = AttributedString(change.text)
            switch change {
            case .insert:
                piece.foregroundColor = .green
            case .delete:
                piece.foregroundColor = .red
                piece.strikethroughStyle = .single
            case .move:
                piece.foregroundColor = .orange
            case .equal:
                break
            }
            result += piece
        }
        return result
    }
}
