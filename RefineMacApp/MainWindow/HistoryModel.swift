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
    private(set) var phase: HistoryPhase = .idle
    var query = ""
    var selectedID: String? {
        didSet {
            if selectedID != oldValue {
                copiedTag = nil
            }
        }
    }
    private(set) var copiedTag: String?

    private let repository: any PolishRecordRepository
    private var loadTask: Task<Void, Never>?

    init(repository: any PolishRecordRepository) {
        self.repository = repository
    }

    var selected: PolishRecord? {
        records.first { $0.id == selectedID }
    }

    func markCopied(_ tag: String) {
        copiedTag = tag
    }

    func onAppear() {
        if case .idle = phase { reload() }
    }

    func reload() {
        loadTask?.cancel()
        let query = query
        phase = .loading
        loadTask = Task { [weak self, repository] in
            do {
                let records = try await repository.search(query, limit: 100)
                guard !Task.isCancelled else { return }
                self?.records = records
                if let current = self?.selectedID, records.contains(where: { $0.id == current }) {
                    // Keep the active selection when it remains in the refreshed list.
                } else {
                    self?.selectedID = records.first?.id
                }
                self?.phase = .loaded
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self?.phase = .failed(userMessage(for: error))
            }
        }
    }
}
