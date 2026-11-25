import SwiftUI
import RefineCore

struct HistoryView: View {
    let bootstrap: AppBootstrap

    var body: some View {
        if let model = bootstrap.history {
            HistoryContent(model: model)
        } else if let error = bootstrap.launchError {
            Text(error).padding()
        } else {
            ProgressView("正在打开资料库…")
                .padding()
        }
    }
}

private struct HistoryContent: View {
    @Bindable var model: HistoryModel

    var body: some View {
        NavigationSplitView {
            VStack {
                HStack {
                    TextField("搜索原文或润色结果", text: $model.query)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { model.reload() }
                    Button("搜索") { model.reload() }
                }
                .padding([.horizontal, .top])
                List(model.records, selection: $model.selectedID) { record in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(record.sourceText)
                            .lineLimit(2)
                        Text(record.createdAt)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .tag(record.id)
                }
                .scrollContentBackground(.hidden)
            }
            .navigationSplitViewColumnWidth(min: 240, ideal: 280)
        } detail: {
            if let record = model.selected {
                HistoryDetail(record: record)
            } else {
                Text("还没有采纳过的润色。")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(minWidth: 760, minHeight: 420)
        .background(GlassBackground(material: .thinMaterial))
        .onAppear { model.onAppear() }
        .overlay(alignment: .bottom) {
            if case .failed(let message) = model.phase {
                GlassCard {
                    Text(message)
                        .foregroundStyle(.primary)
                }
                .padding()
            }
        }
    }
}

private struct HistoryDetail: View {
    var record: PolishRecord

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(record.tone ?? "语气未记录")
                    .font(.headline)
                Text("原文")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                GlassCard {
                    Text(record.sourceText)
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Text("采纳稿")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                GlassCard {
                    DiffReadout(
                        diff: WordDiffEngine.diff(
                            original: record.sourceText,
                            polished: record.polishedText ?? ""
                        ),
                        fallback: record.polishedText ?? ""
                    )
                }
                Text("提炼状态：\(record.extractionState)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
