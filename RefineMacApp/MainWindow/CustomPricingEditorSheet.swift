import SwiftUI
import RefineCore

struct CustomPricingEditorSheet: View {
    @Bindable var model: UsageDashboardModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var selectedProvider: ProviderPresetID = .openai
    @State private var modelPattern = ""
    @State private var currency: PricingCurrency = .usd
    @State private var inputPer1MText = ""
    @State private var outputPer1MText = ""
    @State private var cachedInputPer1MText = ""
    @State private var reasoningPer1MText = ""
    @State private var validationError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("自定义模型单价（每百万 Token）")
                    .font(.headline)
                Spacer()
                Button("完成") { dismiss() }
                    .buttonStyle(.glass)
                    .controlSize(.small)
            }

            if let validationError {
                GlassNoticeBanner(validationError, tone: .negative, icon: "exclamationmark.circle")
            }

            GlassCard {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        Picker("平台", selection: $selectedProvider) {
                            let builtIns = ProviderPresetID.allCases.filter { ProviderCatalog.preset(for: $0)?.category != .local }
                            let extras = Set(model.allEvents.map(\.provider))
                                .union(model.customPrices.map(\.providerID))
                                .map { ProviderPresetID(rawValue: $0) }
                                .filter { !builtIns.contains($0) }
                                .sorted { $0.rawValue < $1.rawValue }
                            ForEach(builtIns + extras) { id in
                                Text(id.displayName).tag(id)
                            }
                        }
                        .frame(maxWidth: 220)

                        Picker("币种", selection: $currency) {
                            ForEach(PricingCurrency.allCases) { item in
                                Text(item.rawValue).tag(item)
                            }
                        }
                        .frame(width: 120)
                    }

                    TextField("模型名称或前缀（如 gpt-4o-mini 或 qwen-plus）", text: $modelPattern)
                        .textFieldStyle(.roundedBorder)

                    HStack(spacing: 8) {
                        TextField("输入单价", text: $inputPer1MText)
                            .textFieldStyle(.roundedBorder)
                        TextField("输出单价", text: $outputPer1MText)
                            .textFieldStyle(.roundedBorder)
                        TextField("缓存输入（可选）", text: $cachedInputPer1MText)
                            .textFieldStyle(.roundedBorder)
                        TextField("推理输出（可选）", text: $reasoningPer1MText)
                            .textFieldStyle(.roundedBorder)
                    }

                    HStack {
                        Spacer()
                        Button("保存单价") { saveEntry() }
                            .buttonStyle(.glass)
                            .controlSize(.small)
                    }
                }
            }

            if !model.customPrices.isEmpty {
                GlassCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("已配置的自定义单价")
                            .font(.subheadline.weight(.semibold))
                        ForEach(model.customPrices) { item in
                            HStack(spacing: 8) {
                                Text(ProviderPresetID(rawValue: item.providerID).displayName)
                                    .font(.caption.weight(.medium))
                                Text(item.modelPattern)
                                    .font(.caption.monospaced())
                                Spacer()
                                Text("入 \(item.currency.symbol)\(CostEstimateResult.formatNumber(item.inputPer1M)) · 出 \(item.currency.symbol)\(CostEstimateResult.formatNumber(item.outputPer1M))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Button(role: .destructive) {
                                    model.deleteCustomPrice(id: item.id)
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
        .padding(18)
        .frame(width: 620)
        .background(
            reduceTransparency
                ? AnyShapeStyle(Color(nsColor: .windowBackgroundColor))
                : AnyShapeStyle(.regularMaterial)
        )
    }

    private func saveEntry() {
        validationError = nil
        let pattern = modelPattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pattern.isEmpty else {
            validationError = "请输入模型名称或匹配前缀。"
            return
        }
        guard let inputRate = Double(inputPer1MText.trimmingCharacters(in: .whitespacesAndNewlines)),
              inputRate >= 0,
              let outputRate = Double(outputPer1MText.trimmingCharacters(in: .whitespacesAndNewlines)),
              outputRate >= 0
        else {
            validationError = "请输入有效的非负输入与输出单价。"
            return
        }
        let cachedRate = Double(cachedInputPer1MText.trimmingCharacters(in: .whitespacesAndNewlines))
        let reasoningRate = Double(reasoningPer1MText.trimmingCharacters(in: .whitespacesAndNewlines))

        let price = CustomModelPrice(
            providerID: selectedProvider.rawValue,
            modelPattern: pattern,
            currency: currency,
            inputPer1M: inputRate,
            outputPer1M: outputRate,
            cachedInputPer1M: cachedRate,
            reasoningPer1M: reasoningRate
        )
        model.saveCustomPrice(price)
        modelPattern = ""
        inputPer1MText = ""
        outputPer1MText = ""
        cachedInputPer1MText = ""
        reasoningPer1MText = ""
    }
}
