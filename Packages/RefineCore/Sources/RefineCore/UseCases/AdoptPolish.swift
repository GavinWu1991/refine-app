import Foundation

public struct AdoptPolish: Sendable {
    private let records: any PolishRecordRepository

    public init(records: any PolishRecordRepository) {
        self.records = records
    }

    public func execute(
        _ record: PolishRecord,
        at timestamp: String = Timestamp.string(),
        startExtraction: Bool = true
    ) async throws -> PolishRecord {
        try await records.insertAdopted(record, at: timestamp, startExtraction: startExtraction)
    }
}
