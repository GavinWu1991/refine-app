import SwiftUI
import RefineCore

struct UsageDashboardView: View {
    @Bindable var model: UsageDashboardModel
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: GlassMetrics.sectionSpacing) {
                headerBar

                if let exportNotice = model.exportNotice {
                    GlassNoticeBanner(exportNotice, tone: .positive, icon: "checkmark.circle")
                }
                if let exportError = model.exportError {
                    GlassNoticeBanner(exportError, tone: .negative, icon: "exclamationmark.circle")
                }

                switch model.phase {
                case .failed(let message):
                    GlassNoticeBanner(message, tone: .negative, icon: "exclamationmark.circle") {
                        Button("重试") { model.reload() }
                            .buttonStyle(.glass)
                            .controlSize(.small)
                    }
                case .loading where model.summary.totalEvents == 0:
                    GlassCard {
                        HStack(spacing: 8) {
                            ProgressView()
                                .controlSize(.small)
                            Text("正在统计用量流水…")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                default:
                    if model.summary.totalEvents == 0 {
                        emptyStateCard
                    } else {
                        kpiGrid
                        if model.summary.unpricedEventCount > 0 {
                            GlassNoticeBanner(
                                "含 \(model.summary.unpricedEventCount) 次未收录参考单价的自定义模型调用，未计入预估总费用。",
                                tone: .neutral,
                                icon: "info.circle"
                            )
                        }
                        breakdownSection(title: "按模型 / 平台", rows: model.modelRows)
                        breakdownSection(title: "Fast Loop vs Slow Loop", rows: model.loopRows)
                        breakdownSection(title: "按润色风格", rows: model.styleRows)
                    }
                }
            }
            .padding(GlassMetrics.pagePadding)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollContentBackground(.hidden)
        .onAppear { model.onAppearIfNeeded() }
        .sheet(isPresented: $model.isCustomPricingPresented) {
            CustomPricingEditorSheet(model: model)
        }
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            GlassSectionHeader("用量统计", subtitle: "全链路 Token 消耗、响应耗时与参考费用估算")

            Spacer(minLength: 8)

            RefineSegmentedControl(
                selection: model.timeRange,
                options: UsageTimeRange.allCases.map { .init(value: $0, label: $0.title) },
                onSelect: { model.timeRange = $0 }
            )

            Button("自定义单价") {
                model.isCustomPricingPresented = true
            }
            .buttonStyle(.glass)
            .controlSize(.small)

            Menu {
                Button("导出 CSV 明细…") { model.exportCSV() }
                Button("导出 JSON 明细…") { model.exportJSON() }
            } label: {
                Label("导出", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(.glass)
            .controlSize(.small)
            .disabled(model.summary.totalEvents == 0 || model.isExporting)
        }
    }

    private var emptyStateCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 6) {
                Text("当前时间范围内暂无调用记录")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text("在任意应用中触发润色、切换风格或完成后台知识点提炼后，系统会自动记录耗时与 Token 消耗。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var kpiGrid: some View {
        LazyVGrid(
            columns: [
                GridItem(.flexible(), spacing: GlassMetrics.itemSpacing),
                GridItem(.flexible(), spacing: GlassMetrics.itemSpacing),
            ],
            spacing: GlassMetrics.itemSpacing
        ) {
            kpiCard(
                title: "总润色次数与采纳率",
                value: "\(model.summary.fastAttemptCount) 次",
                detail: adoptionRateDetail
            )
            kpiCard(
                title: "总 Token 消耗",
                value: formatTokens(model.summary.totalTokens),
                detail: "输入 \(formatTokens(model.summary.totalPromptTokens)) · 输出 \(formatTokens(model.summary.totalCompletionTokens)) · 缓存 \(formatTokens(model.summary.totalCachedTokens))"
            )
            kpiCard(
                title: "平均首字延迟与总耗时",
                value: formatDuration(model.summary.averageTTFTMs),
                detail: "平均首字 \(formatDuration(model.summary.averageTTFTMs)) · 平均总耗时 \(formatDuration(model.summary.averageDurationMs))"
            )
            kpiCard(
                title: "本地参考预估费用",
                value: formattedTotalCost,
                detail: costInsightsDetail
            )
        }
    }

    private var formattedTotalCost: String {
        let insights = model.pricingInsights
        let prefix = insights.hasEstimatedCost ? "~" : ""
        var parts: [String] = []
        if insights.hasUSD {
            parts.append("\(prefix)$\(CostEstimateResult.formatNumber(insights.totalUSD))")
        }
        if insights.hasCNY {
            parts.append("\(prefix)¥\(CostEstimateResult.formatNumber(insights.totalCNY))")
        }
        if parts.isEmpty {
            return String(format: "$%.4f", model.summary.estimatedCostUSD)
        }
        return parts.joined(separator: " + ")
    }

    private var costInsightsDetail: String {
        let insights = model.pricingInsights
        var segments: [String] = []
        if let avgUSD = insights.averageCostPerPolishUSD {
            segments.append("均次 $\(CostEstimateResult.formatNumber(avgUSD))")
        } else if let avgCNY = insights.averageCostPerPolishCNY {
            segments.append("均次 ¥\(CostEstimateResult.formatNumber(avgCNY))")
        }
        if let per1kUSD = insights.costPer1KCharsUSD {
            segments.append("千字 $\(CostEstimateResult.formatNumber(per1kUSD))")
        } else if let per1kCNY = insights.costPer1KCharsCNY {
            segments.append("千字 ¥\(CostEstimateResult.formatNumber(per1kCNY))")
        }
        if insights.hasCustomCost {
            segments.append("含自定义单价")
        }
        segments.append("仅供参考，以服务商账单为准")
        return segments.joined(separator: " · ")
    }

    private var adoptionRateDetail: String {
        guard let rate = model.summary.acceptanceRate else {
            return "采纳率 —"
        }
        let pct = Int((rate * 100).rounded())
        return "已采纳 \(model.summary.adoptedFastCount) 次 · 采纳率 \(pct)%"
    }

    private func kpiCard(title: String, value: String, detail: String) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.title2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.primary)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func breakdownSection(title: String, rows: [UsageDimensionRow]) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(title)
                        .font(RefineTheme.Font.sectionTitle)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(rows.count) 项")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                if rows.isEmpty {
                    Text("暂无数据")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    RefineHairline()
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(rows) { row in
                            dimensionRowView(row)
                            if row.id != rows.last?.id {
                                RefineHairline(opacity: 0.4)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func dimensionRowView(_ row: UsageDimensionRow) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary)
                if let subtitle = row.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 8)

            HStack(spacing: 14) {
                Text("\(row.callCount) 次")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Text("\(formatTokens(row.totalTokens)) tok (\(Int((row.tokenShare * 100).rounded()))%)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.primary)
                Text("首字 \(formatDuration(row.averageTTFTMs))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Text("总 \(formatDuration(row.averageDurationMs))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Text(row.hasUnpricedCalls && row.estimatedCostUSD == 0 ? "暂无参考单价" : String(format: "$%.4f", row.estimatedCostUSD))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func formatTokens(_ count: Int) -> String {
        count.formatted()
    }

    private func formatDuration(_ ms: Int?) -> String {
        guard let ms else { return "—" }
        if ms < 1000 {
            return "\(ms)ms"
        }
        return String(format: "%.2fs", Double(ms) / 1000.0)
    }
}
