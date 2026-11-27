import SwiftUI
import RefineCore
import RefineMacSystem

struct KeySetupView: View {
    let bootstrap: AppBootstrap

    var body: some View {
        if let model = bootstrap.keys {
            KeySetupForm(model: model, shortcuts: model.shortcuts)
        } else if let error = bootstrap.launchError {
            Text(error).padding()
        } else {
            ProgressView("正在启动…").padding()
        }
    }
}

private struct KeySetupForm: View {
    @Bindable var model: KeySetupModel
    @Bindable var shortcuts: ShortcutRecorderModel

    var body: some View {
        Form {
            LabeledContent("唤起") {
                Button(shortcuts.isRecording ? "请按下组合键" : shortcuts.display) {
                    shortcuts.begin()
                }
                .buttonStyle(.glass)
            }
            if let message = shortcuts.message {
                Text(message)
                    .foregroundStyle(.secondary)
            }
            Picker("提供商", selection: $model.provider) {
                ForEach(ModelProvider.allCases) { provider in
                    Text(provider.displayName).tag(provider)
                }
            }
            .onChange(of: model.provider) { _, _ in
                model.loadFields()
            }
            Picker("默认提供商", selection: Binding(
                get: { model.preferredProvider },
                set: { model.setPreferredProvider($0) }
            )) {
                Text("自动").tag(ModelProvider?.none)
                ForEach(ModelProvider.allCases.filter { model.keyedProviders.contains($0) }) { provider in
                    Text(provider.displayName).tag(ModelProvider?.some(provider))
                }
            }
            TextField("Base URL", text: $model.baseURL)
            TextField("模型", text: $model.modelName)
            SecureField("API Key", text: $model.draftKey)
            LabeledContent("钥匙串") {
                Text(model.hasStoredKey ? model.maskedKey : "尚未配置")
            }
            LabeledContent("连通性") {
                Text(model.statusText)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Button("保存并检查") {
                    Task { await model.save() }
                }
                Button("再次检查") {
                    Task { await model.recheck() }
                }
                .disabled(!model.hasStoredKey)
                Button("删除", role: .destructive, action: model.deleteKey)
                    .disabled(!model.hasStoredKey)
            }
            .buttonStyle(.glass)
            if let message = model.message {
                Text(message)
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
        .scrollContentBackground(.hidden)
        .frame(width: 460)
        .background(GlassBackground(material: .thinMaterial))
    }
}
