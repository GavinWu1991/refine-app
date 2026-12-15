import Foundation

public struct ExtractKnowledge: Sendable {
    private let records: any PolishRecordRepository
    private let client: SlowLoopClient
    private let loadCredentials: @Sendable () -> LLMCredentials?
    private let usageEvents: (any UsageEventRepository)?
    private let concepts: (any KnowledgeConceptRepository)?

    public init(
        records: any PolishRecordRepository,
        client: SlowLoopClient = SlowLoopClient(),
        usageEvents: (any UsageEventRepository)? = nil,
        concepts: (any KnowledgeConceptRepository)? = nil,
        loadCredentials: @escaping @Sendable () -> LLMCredentials?
    ) {
        self.records = records
        self.client = client
        self.usageEvents = usageEvents
        self.concepts = concepts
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
            let candidates = (try? await concepts?.recallCandidateConcepts(
                forQueryText: "\(record.sourceText) \(polished)",
                limit: 10
            )) ?? []
            let result = try await client.extractWithUsage(
                source: record.sourceText,
                polished: polished,
                credentials: credentials,
                candidateConcepts: candidates
            )
            let completedAt = Timestamp.string()
            let (points, newConcepts) = await buildPointsAndConcepts(
                from: result.points,
                recordID: record.id,
                candidates: candidates,
                credentials: credentials,
                timestamp: completedAt
            )
            if let concepts {
                for concept in newConcepts {
                    try? await concepts.upsertConcept(concept)
                }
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
            let candidates = (try? await concepts?.recallCandidateConcepts(
                forQueryText: "\(record.sourceText) \(polished)",
                limit: 10
            )) ?? []
            let result = try await client.extractWithUsage(
                source: record.sourceText,
                polished: polished,
                credentials: credentials,
                candidateConcepts: candidates
            )
            let completedAt = Timestamp.string()
            let (points, newConcepts) = await buildPointsAndConcepts(
                from: result.points,
                recordID: record.id,
                candidates: candidates,
                credentials: credentials,
                timestamp: completedAt
            )
            if let concepts {
                for concept in newConcepts {
                    try? await concepts.upsertConcept(concept)
                }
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

    private func buildPointsAndConcepts(
        from accepted: [AcceptedKnowledge],
        recordID: String,
        candidates: [KnowledgeConcept],
        credentials: LLMCredentials,
        timestamp: String
    ) async -> (points: [KnowledgePoint], conceptsToUpsert: [KnowledgeConcept]) {
        let allActive = (try? await concepts?.allActiveConcepts()) ?? candidates
        let validByID = Dictionary(uniqueKeysWithValues: allActive.map { ($0.id, $0) })
        var byKey = Dictionary(
            allActive.map { (key: "\(KnowledgeNormalizer.normalizedKindGroup(for: $0.kind))|\($0.canonicalKey)", value: $0) },
            uniquingKeysWith: { first, _ in first }
        )

        var builtPoints: [KnowledgePoint] = []
        var newConcepts: [KnowledgeConcept] = []

        for item in accepted {
            let keyFromModel = item.canonicalPattern.map { KnowledgeNormalizer.canonicalKey(sourceSpan: item.sourceSpan, preferredText: $0) }
            let computedKey = (keyFromModel?.isEmpty == false)
                ? keyFromModel!
                : KnowledgeNormalizer.canonicalKey(sourceSpan: item.sourceSpan, preferredText: item.preferredText)
            let kindGroup = KnowledgeNormalizer.normalizedKindGroup(for: item.kind)
            let lookupKey = "\(kindGroup)|\(computedKey)"

            var resolvedConceptID: String?
            var assignmentSource = "local_normalizer"

            if let matchedID = item.matchedConceptID, validByID[matchedID] != nil {
                resolvedConceptID = matchedID
                assignmentSource = "llm_matched"
            } else if let existing = byKey[lookupKey] {
                resolvedConceptID = existing.id
                assignmentSource = "local_normalizer"
            } else if concepts != nil, !computedKey.isEmpty {
                let created = KnowledgeConcept(
                    id: UUID().uuidString.lowercased(),
                    kind: item.kind,
                    canonicalKey: computedKey,
                    title: item.title,
                    titleZh: item.canonicalRuleZh ?? item.titleZh,
                    canonicalExpression: item.canonicalPattern ?? item.preferredText,
                    canonicalExpressionZh: item.preferredZh,
                    ruleSummary: item.rationale,
                    ruleSummaryZh: item.rationaleZh,
                    source: "auto_rule",
                    isPinned: false,
                    createdAt: timestamp,
                    updatedAt: timestamp,
                    deletedAt: nil
                )
                byKey[lookupKey] = created
                newConcepts.append(created)
                resolvedConceptID = created.id
                assignmentSource = "auto_rule"
            }

            let normalizedPattern = PatternKeyNormalizer.normalize(item.patternKey ?? "")
            builtPoints.append(KnowledgePoint(
                id: UUID().uuidString.lowercased(),
                polishRecordID: recordID,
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
                createdAt: timestamp,
                updatedAt: timestamp,
                deletedAt: nil,
                conceptID: resolvedConceptID,
                canonicalKey: computedKey.isEmpty ? nil : computedKey,
                assignmentSource: assignmentSource,
                errorCategory: item.errorCategory,
                patternKey: normalizedPattern.isEmpty ? nil : normalizedPattern,
                patternTitle: item.patternTitle,
                microTip: item.microTip
            ))
        }

        return (builtPoints, newConcepts)
    }
}
