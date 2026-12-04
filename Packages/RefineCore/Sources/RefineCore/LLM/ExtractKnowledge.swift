import Foundation

public struct ExtractKnowledge: Sendable {
    private let records: any PolishRecordRepository
    private let client: SlowLoopClient
    private let loadCredentials: @Sendable () -> LLMCredentials?
    private let usageEvents: (any UsageEventRepository)?

    public init(
        records: any PolishRecordRepository,
        client: SlowLoopClient = SlowLoopClient(),
        usageEvents: (any UsageEventRepository)? = nil,
        loadCredentials: @escaping @Sendable () -> LLMCredentials?
    ) {
        self.records = records
        self.client = client
        self.usageEvents = usageEvents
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
        let startedAt = Date()
        do {
            let result = try await client.extractWithUsage(
                source: record.sourceText,
                polished: polished,
                credentials: credentials
            )
            let completedAt = Timestamp.string()
            let points = result.points.map { item in
                KnowledgePoint(
                    id: UUID().uuidString.lowercased(),
                    polishRecordID: record.id,
                    kind: item.kind,
                    title: item.title,
                    titleZh: item.titleZh,
                    sourceSpan: item.sourceSpan,
                    preferredText: item.preferredText,
                    preferredZh: item.preferredZh,
                    rationale: item.rationale,
                    rationaleZh: item.rationaleZh,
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
            let promptText = SlowLoopSchema.system + "\n" + SlowLoopSchema.userMessage(source: record.sourceText, polished: polished)
            let usage = result.usage ?? TokenEstimator.estimateUsage(promptText: promptText, completionText: "")
            let event = LLMUsageEvent(
                serverRequestID: result.serverRequestID,
                polishRecordID: record.id,
                loopType: .slow,
                provider: credentials.provider.rawValue,
                model: credentials.model,
                styleID: record.styleID,
                outcome: .succeeded,
                ttftMs: nil,
                durationMs: result.durationMs,
                usage: usage,
                createdAt: completedAt
            )
            try? await usageEvents?.insert(event)
        } catch {
            if PolishFailure.isCancellation(error) {
                return
            }
            let failedAt = Timestamp.string()
            let elapsedMs = max(0, Int(Date().timeIntervalSince(startedAt) * 1000))
            let promptText = SlowLoopSchema.system + "\n" + SlowLoopSchema.userMessage(source: record.sourceText, polished: polished)
            let estimated = TokenEstimator.estimateUsage(promptText: promptText, completionText: "")
            let event = LLMUsageEvent(
                polishRecordID: record.id,
                loopType: .slow,
                provider: credentials.provider.rawValue,
                model: credentials.model,
                styleID: record.styleID,
                outcome: .failed,
                ttftMs: nil,
                durationMs: elapsedMs,
                usage: estimated,
                createdAt: failedAt
            )
            try? await usageEvents?.insert(event)
            let failure = ExtractionFailure.classify(error)
            _ = try? await records.failExtraction(
                id: record.id,
                error: failure,
                at: failedAt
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

    /// Manually re-extracts bilingual knowledge points for an already-succeeded record.
    /// Existing English knowledge points are preserved untouched if extraction fails.
    public func reextractBilingual(record: PolishRecord) async -> ExtractionFailure? {
        guard let credentials = loadCredentials() else {
            return .unconfigured
        }
        guard let polished = record.polishedText, !polished.isEmpty else {
            return .unreadable
        }
        let startedAt = Date()
        do {
            let result = try await client.extractWithUsage(
                source: record.sourceText,
                polished: polished,
                credentials: credentials
            )
            let completedAt = Timestamp.string()
            let points = result.points.map { item in
                KnowledgePoint(
                    id: UUID().uuidString.lowercased(),
                    polishRecordID: record.id,
                    kind: item.kind,
                    title: item.title,
                    titleZh: item.titleZh,
                    sourceSpan: item.sourceSpan,
                    preferredText: item.preferredText,
                    preferredZh: item.preferredZh,
                    rationale: item.rationale,
                    rationaleZh: item.rationaleZh,
                    confidence: item.confidence,
                    schemaVersion: SlowLoopSchema.version,
                    extractorProvider: credentials.provider.rawValue,
                    extractorModel: credentials.model,
                    createdAt: completedAt,
                    updatedAt: completedAt,
                    deletedAt: nil
                )
            }
            _ = try await records.replaceExtractedPoints(
                id: record.id,
                points: points,
                at: completedAt
            )
            let promptText = SlowLoopSchema.system + "\n" + SlowLoopSchema.userMessage(source: record.sourceText, polished: polished)
            let usage = result.usage ?? TokenEstimator.estimateUsage(promptText: promptText, completionText: "")
            let event = LLMUsageEvent(
                serverRequestID: result.serverRequestID,
                polishRecordID: record.id,
                loopType: .slow,
                provider: credentials.provider.rawValue,
                model: credentials.model,
                styleID: record.styleID,
                outcome: .succeeded,
                ttftMs: nil,
                durationMs: result.durationMs,
                usage: usage,
                createdAt: completedAt
            )
            try? await usageEvents?.insert(event)
            return nil
        } catch {
            if PolishFailure.isCancellation(error) {
                return .interrupted
            }
            let failedAt = Timestamp.string()
            let elapsedMs = max(0, Int(Date().timeIntervalSince(startedAt) * 1000))
            let promptText = SlowLoopSchema.system + "\n" + SlowLoopSchema.userMessage(source: record.sourceText, polished: polished)
            let estimated = TokenEstimator.estimateUsage(promptText: promptText, completionText: "")
            let event = LLMUsageEvent(
                polishRecordID: record.id,
                loopType: .slow,
                provider: credentials.provider.rawValue,
                model: credentials.model,
                styleID: record.styleID,
                outcome: .failed,
                ttftMs: nil,
                durationMs: elapsedMs,
                usage: estimated,
                createdAt: failedAt
            )
            try? await usageEvents?.insert(event)
            return ExtractionFailure.classify(error)
        }
    }
}
