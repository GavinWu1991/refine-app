import Foundation

public struct AdoptPolish: Sendable {
    private let records: any PolishRecordRepository

    public init(records: any PolishRecordRepository) {
        self.records = records
    }

    public func execute(_ record: PolishRecord, at timestamp: String = Timestamp.string()) async throws -> PolishRecord {
        var draft = record
        draft.adoptionState = AdoptionState.pending
        draft.extractionState = ExtractionState.notStarted
        draft.adoptedAt = nil
        draft.createdAt = timestamp
        draft.updatedAt = timestamp
        draft.deletedAt = nil
        try await records.insert(draft)
        let started = try await records.markAdopted(id: draft.id, at: timestamp)
        draft.adoptionState = AdoptionState.adopted
        draft.adoptedAt = timestamp
        draft.updatedAt = timestamp
        if started {
            draft.extractionState = ExtractionState.running
        }
        return draft
    }
}
