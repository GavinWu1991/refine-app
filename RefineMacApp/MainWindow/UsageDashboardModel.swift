import AppKit
import Foundation
import RefineCore
import UniformTypeIdentifiers

@MainActor
@Observable
final class UsageDashboardModel {
    var timeRange: UsageTimeRange = .last7Days {
        didSet {
            if timeRange != oldValue {
                recompute()
            }
        }
    }

    private(set) var phase: HistoryPhase = .idle
    private(set) var allEvents: [LLMUsageEvent] = []
    private(set) var filteredEvents: [LLMUsageEvent] = []
    private(set) var summary: UsageSummary = .empty
    private(set) var pricingInsights: UsagePricingInsights = .empty
    private(set) var customPrices: [CustomModelPrice] = []
    private(set) var modelRows: [UsageDimensionRow] = []
    private(set) var loopRows: [UsageDimensionRow] = []
    private(set) var styleRows: [UsageDimensionRow] = []
    private(set) var exportNotice: String?
    private(set) var exportError: String?
    var isCustomPricingPresented = false

    private let repository: (any UsageEventRepository)?
    private let customPricesRepository: (any CustomModelPriceRepository)?
    private let remotePricingProvider: @MainActor () -> RemotePricingCatalog?
    private let styleNamesProvider: @MainActor () -> [String: String]
    private var loadTask: Task<Void, Never>?

    init(
        repository: (any UsageEventRepository)?,
        customPricesRepository: (any CustomModelPriceRepository)? = nil,
        remotePricingProvider: @escaping @MainActor () -> RemotePricingCatalog? = { nil },
        styleNamesProvider: @escaping @MainActor () -> [String: String] = { [:] }
    ) {
        self.repository = repository
        self.customPricesRepository = customPricesRepository
        self.remotePricingProvider = remotePricingProvider
        self.styleNamesProvider = styleNamesProvider
    }

    func onAppearIfNeeded() {
        if case .idle = phase {
            reload()
        }
    }

    func reload() {
        loadTask?.cancel()
        exportNotice = nil
        exportError = nil
        guard let repository else {
            phase = .loaded
            allEvents = []
            recompute()
            return
        }
        if phase != .loaded {
            phase = .loading
        }
        loadTask = Task { [weak self, repository, customPricesRepository] in
            do {
                let fetched = try await repository.fetchEvents(since: nil, until: nil, includeDeleted: false)
                let loadedCustom = (try? await customPricesRepository?.fetchActive()) ?? []
                guard !Task.isCancelled, let self else { return }
                self.allEvents = fetched
                self.customPrices = loadedCustom
                self.recompute()
                self.phase = .loaded
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self?.phase = .failed(userMessage(for: error))
            }
        }
    }

    func recompute() {
        let filtered = UsageAggregator.filter(allEvents, range: timeRange)
        let styleNames = styleNamesProvider()
        filteredEvents = filtered
        summary = UsageAggregator.summarize(filtered)
        pricingInsights = DynamicPricingEngine.summarizeInsights(
            events: filtered,
            customPrices: customPrices,
            remoteCatalog: remotePricingProvider()
        )
        modelRows = UsageAggregator.breakdownByModel(filtered)
        loopRows = UsageAggregator.breakdownByLoopType(filtered)
        styleRows = UsageAggregator.breakdownByStyle(filtered, styleNames: styleNames)
    }

    func saveCustomPrice(_ price: CustomModelPrice) {
        if let index = customPrices.firstIndex(where: { $0.id == price.id }) {
            customPrices[index] = price
        } else {
            customPrices.insert(price, at: 0)
        }
        recompute()
        guard let customPricesRepository else { return }
        Task {
            try? await customPricesRepository.upsert(price)
        }
    }

    func deleteCustomPrice(id: String) {
        customPrices.removeAll { $0.id == id }
        recompute()
        guard let customPricesRepository else { return }
        let now = Timestamp.string()
        Task {
            try? await customPricesRepository.softDelete(id: id, at: now)
        }
    }

    func exportCSV() {
        exportNotice = nil
        exportError = nil
        let styleNames = styleNamesProvider()
        let data = UsageExporter.csvData(for: filteredEvents, styleNames: styleNames)
        presentSavePanel(
            data: data,
            suggestedName: "refine-usage-\(timeRange.rawValue).csv",
            contentType: .commaSeparatedText
        )
    }

    func exportJSON() {
        exportNotice = nil
        exportError = nil
        do {
            let styleNames = styleNamesProvider()
            let data = try UsageExporter.jsonData(for: filteredEvents, styleNames: styleNames)
            presentSavePanel(
                data: data,
                suggestedName: "refine-usage-\(timeRange.rawValue).json",
                contentType: .json
            )
        } catch {
            exportError = "无法生成导出文件：\(error.localizedDescription)"
        }
    }

    private func presentSavePanel(data: Data, suggestedName: String, contentType: UTType) {
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = suggestedName
        panel.allowedContentTypes = [contentType]
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try data.write(to: url, options: .atomic)
                Task { @MainActor [weak self] in
                    self?.exportNotice = "已导出 \(self?.filteredEvents.count ?? 0) 条用量记录至 \(url.lastPathComponent)"
                }
            } catch {
                Task { @MainActor [weak self] in
                    self?.exportError = "导出失败：\(error.localizedDescription)"
                }
            }
        }
    }
}
