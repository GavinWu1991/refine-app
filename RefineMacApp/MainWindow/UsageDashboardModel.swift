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
    private(set) var modelRows: [UsageDimensionRow] = []
    private(set) var loopRows: [UsageDimensionRow] = []
    private(set) var styleRows: [UsageDimensionRow] = []
    private(set) var exportNotice: String?
    private(set) var exportError: String?

    private let repository: (any UsageEventRepository)?
    private let styleNamesProvider: @MainActor () -> [String: String]
    private var loadTask: Task<Void, Never>?

    init(
        repository: (any UsageEventRepository)?,
        styleNamesProvider: @escaping @MainActor () -> [String: String] = { [:] }
    ) {
        self.repository = repository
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
        loadTask = Task { [weak self, repository] in
            do {
                let fetched = try await repository.fetchEvents(since: nil, until: nil, includeDeleted: false)
                guard !Task.isCancelled, let self else { return }
                self.allEvents = fetched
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
        modelRows = UsageAggregator.breakdownByModel(filtered)
        loopRows = UsageAggregator.breakdownByLoopType(filtered)
        styleRows = UsageAggregator.breakdownByStyle(filtered, styleNames: styleNames)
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
