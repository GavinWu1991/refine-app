import SwiftUI
import RefineCore

struct KeySetupView: View {
    let bootstrap: AppBootstrap

    var body: some View {
        if let model = bootstrap.keys {
            KeySetupForm(model: model)
        } else if let error = bootstrap.launchError {
            Text(error).padding()
        } else {
            ProgressView("正在启动…").padding()
        }
    }
}

private struct KeySetupForm: View {
    @Bindable var model: KeySetupModel

    var body: some View {
        Form {
            Picker("提供商", selection: $model.provider) {
                ForEach(ModelProvider.allCases) { provider in
                    Text(provider.displayName).tag(provider)
                }
            }
            .onChange(of: model.provider) { _, _ in
                model.loadFields()
            }
            TextField("Base URL", text: $model.baseURL)
            TextField("模型", text: $model.modelName)
            SecureField("API Key", text: $model.draftKey)
            LabeledContent("钥匙串") {
                Text(model.hasStoredKey ? "已保存" : "尚未配置")
            }
            HStack {
                Button("保存到钥匙串", action: model.save)
                Button("删除", role: .destructive, action: model.deleteKey)
                    .disabled(!model.hasStoredKey)
            }
            .buttonStyle(.glass)
            if let message = model.message {
                Text(message)
                    .foregroundStyle(message.contains("失败") || message.contains("状态码") ? .red : .secondary)
            }
        }
        .padding()
        .scrollContentBackground(.hidden)
        .frame(width: 460)
        .background(GlassBackground(material: .thinMaterial))
    }
}
