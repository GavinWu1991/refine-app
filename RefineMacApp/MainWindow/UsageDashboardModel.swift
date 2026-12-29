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
    private(set) var buckets: [UsageAggregateBucket] = []
    private(set) var summary: UsageSummary = .empty
    private(set) var pricingInsights: UsagePricingInsights = .empty
    private(set) var customPrices: [CustomModelPrice] = []
    private(set) var modelRows: [UsageDimensionRow] = []
    private(set) var loopRows: [UsageDimensionRow] = []
    private(set) var styleRows: [UsageDimensionRow] = []
    private(set) var isExporting = false
    private(set) var exportNotice: String?
    private(set) var exportError: String?
    var isCustomPricingPresented = false

    private let repository: (any UsageEventRepository)?
    private let customPricesRepository: (any CustomModelPriceRepository)?
    private let remotePricingProvider: @MainActor () -> RemotePricingCatalog?
    private let styleNamesProvider: @MainActor () -> [String: String]
    private var loadTask: Task<Void, Never>?
    private var exportTask: Task<Void, Never>?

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

    /// Releases cached usage buckets and rows and resets phase to `.idle` when the History window closes.
    func releaseHeavyCaches() {
        loadTask?.cancel()
        loadTask = nil
        exportTask?.cancel()
        exportTask = nil
        buckets.removeAll()
        summary = .empty
        pricingInsights = .empty
        modelRows.removeAll()
        loopRows.removeAll()
        styleRows.removeAll()
        isExporting = false
        exportNotice = nil
        exportError = nil
        phase = .idle
    }

    func reload() {
        loadTask?.cancel()
        exportNotice = nil
        exportError = nil
        guard let repository else {
            phase = .loaded
            buckets = []
            recompute()
            return
        }
        if phase != .loaded {
            phase = .loading
        }
        let sinceStamp = timeRange.cutoffDate(relativeTo: Date(), calendar: .current).map { Timestamp.string(for: $0) }
        loadTask = Task { [weak self, repository, customPricesRepository] in
            do {
                let fetchedBuckets = try await repository.fetchAggregatedBuckets(since: sinceStamp, until: nil)
                let loadedCustom = (try? await customPricesRepository?.fetchActive()) ?? []
                guard !Task.isCancelled, let self else { return }
                self.buckets = fetchedBuckets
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
        let styleNames = styleNamesProvider()
        summary = UsageAggregator.summarize(buckets: buckets)
        pricingInsights = DynamicPricingEngine.summarizeInsights(
            buckets: buckets,
            customPrices: customPrices,
            remoteCatalog: remotePricingProvider()
        )
        modelRows = UsageAggregator.breakdownByModel(buckets: buckets)
        loopRows = UsageAggregator.breakdownByLoopType(buckets: buckets)
        styleRows = UsageAggregator.breakdownByStyle(buckets: buckets, styleNames: styleNames)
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
        presentStreamingExport(format: .csv)
    }

    func exportJSON() {
        presentStreamingExport(format: .json)
    }

    private enum ExportFormat {
        case csv
        case json

        var contentType: UTType {
            switch self {
            case .csv: .commaSeparatedText
            case .json: .json
            }
        }

        func suggestedName(range: UsageTimeRange) -> String {
            switch self {
            case .csv: "refine-usage-\(range.rawValue).csv"
            case .json: "refine-usage-\(range.rawValue).json"
            }
        }
    }

    private func presentStreamingExport(format: ExportFormat) {
        exportNotice = nil
        exportError = nil
        guard let repository else { return }
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = format.suggestedName(range: timeRange)
        panel.allowedContentTypes = [format.contentType]
        let sinceStamp = timeRange.cutoffDate(relativeTo: Date(), calendar: .current).map { Timestamp.string(for: $0) }
        let styleNames = styleNamesProvider()
        panel.begin { [weak self, repository] response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.exportTask?.cancel()
                self.isExporting = true
                self.exportTask = Task.detached(priority: .utility) {
                    do {
                        let count = try await Self.streamExport(
                            repository: repository,
                            format: format,
                            since: sinceStamp,
                            styleNames: styleNames,
                            to: url
                        )
                        await MainActor.run { [weak self] in
                            self?.isExporting = false
                            self?.exportNotice = "已导出 \(count) 条用量记录至 \(url.lastPathComponent)"
                        }
                    } catch is CancellationError {
                        await MainActor.run { [weak self] in
                            self?.isExporting = false
                        }
                    } catch {
                        await MainActor.run { [weak self] in
                            self?.isExporting = false
                            self?.exportError = "导出失败：\(error.localizedDescription)"
                        }
                    }
                }
            }
        }
    }

    private static func streamExport(
        repository: any UsageEventRepository,
        format: ExportFormat,
        since: String?,
        styleNames: [String: String],
        to destinationURL: URL
    ) async throws -> Int {
        let tempURL = destinationURL.deletingLastPathComponent()
            .appendingPathComponent(".refine-export-\(UUID().uuidString).tmp")
        FileManager.default.createFile(atPath: tempURL.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: tempURL) }
        let handle = try FileHandle(forWritingTo: tempURL)
        defer { try? handle.close() }

        switch format {
        case .csv:
            try handle.write(contentsOf: UsageExporter.csvHeaderData())
        case .json:
            try handle.write(contentsOf: Data("[".utf8))
        }

        var cursor: UsageEventPageCursor?
        var exportedCount = 0
        var wroteJSONElement = false
        let batchSize = 500
        while true {
            try Task.checkCancellation()
            let page = try await repository.fetchEventsPage(
                since: since,
                until: nil,
                after: cursor,
                limit: batchSize
            )
            if !page.items.isEmpty {
                switch format {
                case .csv:
                    let chunk = UsageExporter.csvRowsData(for: page.items, styleNames: styleNames)
                    if !chunk.isEmpty {
                        try handle.write(contentsOf: chunk)
                    }
                case .json:
                    let elements = try UsageExporter.jsonElementsData(for: page.items, styleNames: styleNames)
                    for elem in elements {
                        if wroteJSONElement {
                            try handle.write(contentsOf: Data(",".utf8))
                        }
                        try handle.write(contentsOf: elem)
                        wroteJSONElement = true
                    }
                }
                exportedCount += page.items.count
            }
            guard page.hasMore, let next = page.nextCursor else { break }
            cursor = next
        }

        if format == .json {
            try handle.write(contentsOf: Data("]".utf8))
        }
        try handle.synchronize()
        try handle.close()
        if FileManager.default.fileExists(atPath: destinationURL.path) {
            _ = try FileManager.default.replaceItemAt(destinationURL, withItemAt: tempURL)
        } else {
            try FileManager.default.moveItem(at: tempURL, to: destinationURL)
        }
        return exportedCount
    }
}
