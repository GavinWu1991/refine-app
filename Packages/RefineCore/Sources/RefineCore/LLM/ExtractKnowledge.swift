import Foundation

public struct ExtractKnowledge: Sendable {
    private let records: any PolishRecordRepository
    private let client: SlowLoopClient
    private let loadCredentials: @Sendable () -> LLMCredentials?

    public init(
        records: any PolishRecordRepository,
        client: SlowLoopClient = SlowLoopClient(),
        loadCredentials: @escaping @Sendable () -> LLMCredentials?
    ) {
        self.records = records
        self.client = client
        self.loadCredentials = loadCredentials
    }

    public func execute(record: PolishRecord) async {
        guard let credentials = loadCredentials() else {
            _ = try? await records.failExtraction(
                id: record.id,
                error: .unconfigured,
                at: Timestamp.string()
            )
            return
        }
        guard let polished = record.polishedText, !polished.isEmpty else {
            _ = try? await records.failExtraction(
                id: record.id,
                error: .unreadable,
                at: Timestamp.string()
            )
            return
        }
        do {
            let accepted = try await client.extract(
                source: record.sourceText,
                polished: polished,
                credentials: credentials
            )
            let completedAt = Timestamp.string()
            let points = accepted.map { item in
                KnowledgePoint(
                    id: UUID().uuidString.lowercased(),
                    polishRecordID: record.id,
                    kind: item.kind,
                    title: item.title,
                    sourceSpan: item.sourceSpan,
                    preferredText: item.preferredText,
                    rationale: item.rationale,
                    confidence: item.confidence,
                    schemaVersion: SlowLoopSchema.version,
                    extractorProvider: credentials.provider.rawValue,
                    extractorModel: credentials.model,
                    createdAt: completedAt,
                    updatedAt: completedAt,
                    deletedAt: nil
                )
            }
            _ = try await records.completeExtraction(
                id: record.id,
                points: points,
                at: completedAt
            )
        } catch {
            if PolishFailure.isCancellation(error) {
                return
            }
            let failure = ExtractionFailure.classify(error)
            _ = try? await records.failExtraction(
                id: record.id,
                error: failure,
                at: Timestamp.string()
            )
        }
    }

    @discardableResult
    public func retry(record: PolishRecord) async -> Bool {
        guard (try? await records.claimRetry(id: record.id, at: Timestamp.string())) == true else {
            return false
        }
        await execute(record: record)
        return true
    }
}
