import Foundation
import RefineCore

enum HistoryPhase: Equatable {
    case idle
    case loading
    case loaded
    case failed(String)
}

@MainActor
@Observable
final class HistoryModel {
    private(set) var records: [PolishRecord] = []
    private(set) var points: [KnowledgePoint] = []
    private(set) var phase: HistoryPhase = .idle
    var query = "" {
        didSet {
            if query != oldValue {
                reload()
            }
        }
    }
    var selectedID: String? {
        didSet {
            if selectedID != oldValue {
                copiedTag = nil
                refreshPointsForSelection()
            }
        }
    }
    private(set) var copiedTag: String?
    private(set) var retryingIDs: Set<String> = []

    private let repository: any PolishRecordRepository
    private let knowledge: any KnowledgePointRepository
    private let prepareBeforeFirstLoad: @Sendable () async -> Void
    private let onRetryExtraction: @MainActor (PolishRecord, @escaping @MainActor @Sendable () -> Void) -> Void
    private var loadTask: Task<Void, Never>?
    private var pointsTask: Task<Void, Never>?
    private var hasLoadedOnce = false
    private var lastLoadedQuery = ""

    init(
        repository: any PolishRecordRepository,
        knowledge: any KnowledgePointRepository,
        prepareBeforeFirstLoad: @escaping @Sendable () async -> Void = {},
        onRetryExtraction: @escaping @MainActor (PolishRecord, @escaping @MainActor @Sendable () -> Void) -> Void = { _, done in done() }
    ) {
        self.repository = repository
        self.knowledge = knowledge
        self.prepareBeforeFirstLoad = prepareBeforeFirstLoad
        self.onRetryExtraction = onRetryExtraction
    }

    var selected: PolishRecord? {
        records.first { $0.id == selectedID }
    }

    func isRetrying(recordID: String) -> Bool {
        retryingIDs.contains(recordID)
    }

    func markCopied(_ tag: String) {
        copiedTag = tag
    }

    func onAppear() {
        if case .idle = phase { reload() }
    }

    func retryExtraction(for record: PolishRecord) {
        guard record.extractionState == ExtractionState.failed,
              !retryingIDs.contains(record.id)
        else { return }
        retryingIDs.insert(record.id)
        onRetryExtraction(record) { [weak self] in
            self?.retryingIDs.remove(record.id)
        }
    }

    func reload() {
        loadTask?.cancel()
        let currentQuery = query
        let trimmedQuery = currentQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if phase != .loaded {
            phase = .loading
        }
        let needsPrepare = !hasLoadedOnce
        loadTask = Task { [weak self, repository, prepareBeforeFirstLoad] in
            do {
                if needsPrepare {
                    await prepareBeforeFirstLoad()
                }
                guard !Task.isCancelled else { return }
                let records = try await repository.search(currentQuery, limit: 1000)
                guard !Task.isCancelled, let self else { return }
                let isFirstLoad = !self.hasLoadedOnce
                let clearedQuery = !self.lastLoadedQuery.isEmpty && trimmedQuery.isEmpty
                self.hasLoadedOnce = true
                self.lastLoadedQuery = trimmedQuery
                self.records = records
                if let current = self.selectedID {
                    if !records.contains(where: { $0.id == current }) {
                        self.selectedID = nil
                    }
                } else if (isFirstLoad || clearedQuery) && trimmedQuery.isEmpty {
                    self.selectedID = records.first?.id
                }
                self.phase = .loaded
                self.refreshPointsForSelection()
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self?.phase = .failed(userMessage(for: error))
            }
        }
    }

    private func refreshPointsForSelection() {
        pointsTask?.cancel()
        guard let record = selected, record.extractionState == ExtractionState.succeeded else {
            points = []
            return
        }
        let recordID = record.id
        pointsTask = Task { [weak self, knowledge] in
            do {
                let loaded = try await knowledge.points(recordID: recordID)
                guard !Task.isCancelled,
                      let self,
                      self.selectedID == recordID,
                      self.selected?.extractionState == ExtractionState.succeeded
                else { return }
                self.points = loaded
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, let self, self.selectedID == recordID else { return }
                self.points = []
            }
        }
    }
}
