import Foundation

public struct ConsolidateKnowledgeArchive: Sendable {
    private let records: any PolishRecordRepository
    private let points: any KnowledgePointRepository
    private let concepts: any KnowledgeConceptRepository
    private let client: KnowledgeConsolidationClient
    private let extractKnowledge: ExtractKnowledge?
    private let redactionEngine: RedactionEngine
    private let usageEvents: (any UsageEventRepository)?
    private let loadCredentials: @Sendable () -> LLMCredentials?
    private let isSlowLoopDisabled: @Sendable () -> Bool

    public init(
        records: any PolishRecordRepository,
        points: any KnowledgePointRepository,
        concepts: any KnowledgeConceptRepository,
        client: KnowledgeConsolidationClient = KnowledgeConsolidationClient(),
        extractKnowledge: ExtractKnowledge? = nil,
        redactionEngine: RedactionEngine = RedactionEngine(),
        usageEvents: (any UsageEventRepository)? = nil,
        loadCredentials: @escaping @Sendable () -> LLMCredentials?,
        isSlowLoopDisabled: @escaping @Sendable () -> Bool = { false }
    ) {
        self.records = records
        self.points = points
        self.concepts = concepts
        self.client = client
        self.extractKnowledge = extractKnowledge
        self.redactionEngine = redactionEngine
        self.usageEvents = usageEvents
        self.loadCredentials = loadCredentials
        self.isSlowLoopDisabled = isSlowLoopDisabled
    }

    public func execute(
        scope: ConsolidationScope,
        redactionPreferences: RedactionPreferences = .default,
        customRules: CompiledCustomRules = .empty,
        onProgress: (@Sendable (ConsolidationProgress) -> Void)? = nil
    ) async -> Result<ConsolidationSummary, Error> {
        do {
            try Task.checkCancellation()
            switch scope {
            case .single(let recordID):
                return try await executeSingle(recordID: recordID)
            case .incremental, .full:
                return try await executeBatch(
                    includeAll: scope == .full,
                    redactionPreferences: redactionPreferences,
                    customRules: customRules,
                    onProgress: onProgress
                )
            }
        } catch {
            return .failure(error)
        }
    }

    private func executeSingle(recordID: String) async throws -> Result<ConsolidationSummary, Error> {
        guard let record = try await records.record(id: recordID) else {
            return .success(ConsolidationSummary(mode: .localFallback, processedCount: 0, mergedCount: 0, createdConceptCount: 0))
        }

        let existingPoints = try await points.points(recordID: recordID)
        let credentials = isSlowLoopDisabled() ? nil : loadCredentials()

        if credentials != nil, let extractKnowledge, existingPoints.isEmpty || record.polishedText != nil {
            let failure = await extractKnowledge.reextractBilingual(record: record)
            if failure == nil {
                let updated = try await points.points(recordID: recordID)
                let assignedTitle = await resolveClusterTitle(for: updated.first)
                return .success(ConsolidationSummary(
                    mode: .semanticLLM,
                    processedCount: max(1, updated.count),
                    mergedCount: updated.count,
                    createdConceptCount: 0,
                    assignedClusterTitle: assignedTitle
                ))
            } else if failure == .interrupted {
                throw CancellationError()
            }
        }

        // Offline / unconfigured / fallback path: run local deterministic normalizer & concept match.
        let activeConcepts = try await concepts.allActiveConcepts()
        var byKey: [String: KnowledgeConcept] = [:]
        for c in activeConcepts {
            let k = "\(KnowledgeNormalizer.normalizedKindGroup(for: c.kind))|\(c.canonicalKey)"
            if byKey[k] == nil { byKey[k] = c }
        }

        let now = Timestamp.string()
        var assignments: [KnowledgePointConceptAssignment] = []
        var newConcepts: [KnowledgeConcept] = []
        var firstAssignedTitle: String?

        for point in existingPoints where point.assignmentSource != "user_manual" {
            let key = KnowledgeNormalizer.canonicalKey(sourceSpan: point.sourceSpan, preferredText: point.preferredText)
            guard !key.isEmpty else { continue }
            let lookupKey = "\(KnowledgeNormalizer.normalizedKindGroup(for: point.kind))|\(key)"
            if let matched = byKey[lookupKey] {
                assignments.append(KnowledgePointConceptAssignment(
                    pointID: point.id,
                    conceptID: matched.id,
                    canonicalKey: key,
                    source: "local_normalizer"
                ))
                if firstAssignedTitle == nil {
                    firstAssignedTitle = matched.titleZh ?? matched.title
                }
            } else {
                let created = KnowledgeConcept(
                    id: UUID().uuidString.lowercased(),
                    kind: point.kind,
                    canonicalKey: key,
                    title: point.title,
                    titleZh: point.titleZh,
                    canonicalExpression: key,
                    canonicalExpressionZh: point.preferredZh,
                    ruleSummary: point.rationale,
                    ruleSummaryZh: point.rationaleZh,
                    source: "auto_rule",
                    isPinned: false,
                    createdAt: now,
                    updatedAt: now
                )
                byKey[lookupKey] = created
                newConcepts.append(created)
                assignments.append(KnowledgePointConceptAssignment(
                    pointID: point.id,
                    conceptID: created.id,
                    canonicalKey: key,
                    source: "local_normalizer"
                ))
                if firstAssignedTitle == nil {
                    firstAssignedTitle = created.titleZh ?? created.title
                }
            }
        }

        if !assignments.isEmpty {
            try await concepts.applyConsolidationBatch(
                conceptsToUpsert: newConcepts,
                assignments: assignments,
                at: now
            )
        }
        return .success(ConsolidationSummary(
            mode: .localFallback,
            processedCount: existingPoints.count,
            mergedCount: assignments.count,
            createdConceptCount: newConcepts.count,
            assignedClusterTitle: firstAssignedTitle
        ))
    }

    private func executeBatch(
        includeAll: Bool,
        redactionPreferences: RedactionPreferences,
        customRules: CompiledCustomRules,
        onProgress: (@Sendable (ConsolidationProgress) -> Void)?
    ) async throws -> Result<ConsolidationSummary, Error> {
        let candidates = try await points.ungroupedOrSingletonPoints(includeAll: includeAll)
        guard !candidates.isEmpty else {
            return .success(ConsolidationSummary(mode: .localFallback, processedCount: 0, mergedCount: 0, createdConceptCount: 0))
        }

        let credentials = isSlowLoopDisabled() ? nil : loadCredentials()
        let activeConcepts = try await concepts.allActiveConcepts()

        guard let credentials else {
            return try await runLocalBatch(
                candidates: candidates,
                existingConcepts: activeConcepts,
                onProgress: onProgress
            )
        }

        let batchSize = 40
        let totalBatches = max(1, (candidates.count + batchSize - 1) / batchSize)
        var processedCount = 0
        var mergedCount = 0
        var createdConceptCount = 0
        var currentConcepts = activeConcepts

        for batchIndex in 0..<totalBatches {
            try Task.checkCancellation()
            let start = batchIndex * batchSize
            let end = min(candidates.count, start + batchSize)
            let slice = Array(candidates[start..<end])

            let redactedSlice = slice.map { point in
                var copy = point
                copy.sourceSpan = point.sourceSpan.map { scrub($0, preferences: redactionPreferences, customRules: customRules) }
                copy.preferredText = scrub(point.preferredText, preferences: redactionPreferences, customRules: customRules)
                copy.title = scrub(point.title, preferences: redactionPreferences, customRules: customRules)
                return copy
            }

            let startedAt = Date()
            do {
                let result = try await client.consolidate(
                    points: redactedSlice,
                    existingConcepts: currentConcepts,
                    credentials: credentials
                )
                try Task.checkCancellation()

                let now = Timestamp.string()
                var conceptsToUpsert: [KnowledgeConcept] = []
                var assignments: [KnowledgePointConceptAssignment] = []
                let pointsByID = Dictionary(uniqueKeysWithValues: slice.map { ($0.id, $0) })
                let existingByID = Dictionary(uniqueKeysWithValues: currentConcepts.map { ($0.id, $0) })

                for group in result.groups {
                    let canonicalKey = KnowledgeNormalizer.canonicalKey(sourceSpan: nil, preferredText: group.canonicalExpression)
                    guard !canonicalKey.isEmpty else { continue }

                    let targetConcept: KnowledgeConcept
                    if let targetID = group.targetConceptID, let existing = existingByID[targetID] {
                        targetConcept = existing
                    } else {
                        let created = KnowledgeConcept(
                            id: UUID().uuidString.lowercased(),
                            kind: group.kind,
                            canonicalKey: canonicalKey,
                            title: group.title,
                            titleZh: group.titleZh,
                            canonicalExpression: group.canonicalExpression,
                            canonicalExpressionZh: group.canonicalExpressionZh,
                            ruleSummary: group.ruleSummary,
                            ruleSummaryZh: group.ruleSummaryZh,
                            source: "llm_consolidated",
                            isPinned: false,
                            createdAt: now,
                            updatedAt: now
                        )
                        conceptsToUpsert.append(created)
                        currentConcepts.append(created)
                        createdConceptCount += 1
                        targetConcept = created
                    }

                    for pid in group.memberPointIDs where pointsByID[pid] != nil {
                        assignments.append(KnowledgePointConceptAssignment(
                            pointID: pid,
                            conceptID: targetConcept.id,
                            canonicalKey: canonicalKey,
                            source: "llm_consolidated"
                        ))
                        mergedCount += 1
                    }
                }

                // Any remaining points in this batch still get deterministic Layer 1 canonicalKey if missing.
                let assignedIDs = Set(assignments.map(\.pointID))
                var localUpdates: [KnowledgePointAssignmentUpdate] = []
                for point in slice where !assignedIDs.contains(point.id) {
                    let key = KnowledgeNormalizer.canonicalKey(sourceSpan: point.sourceSpan, preferredText: point.preferredText)
                    if !key.isEmpty && point.canonicalKey != key {
                        localUpdates.append(KnowledgePointAssignmentUpdate(
                            pointID: point.id,
                            canonicalKey: key,
                            assignmentSource: "local_normalizer"
                        ))
                    }
                }

                if !conceptsToUpsert.isEmpty || !assignments.isEmpty {
                    try await concepts.applyConsolidationBatch(
                        conceptsToUpsert: conceptsToUpsert,
                        assignments: assignments,
                        at: now
                    )
                }
                if !localUpdates.isEmpty {
                    try await points.updatePointCanonicalFields(updates: localUpdates, at: now)
                }

                let usage = result.usage ?? TokenEstimator.estimateUsage(
                    promptText: redactedSlice.map(\.preferredText).joined(separator: " "),
                    completionText: ""
                )
                try? await usageEvents?.insert(LLMUsageEvent(
                    serverRequestID: result.serverRequestID,
                    polishRecordID: nil,
                    loopType: .consolidation,
                    provider: credentials.provider.rawValue,
                    model: credentials.model,
                    outcome: .succeeded,
                    durationMs: result.durationMs,
                    usage: usage,
                    createdAt: now
                ))
            } catch {
                if PolishFailure.isCancellation(error) || Task.isCancelled {
                    throw CancellationError()
                }
                let elapsedMs = max(0, Int(Date().timeIntervalSince(startedAt) * 1000))
                try? await usageEvents?.insert(LLMUsageEvent(
                    polishRecordID: nil,
                    loopType: .consolidation,
                    provider: credentials.provider.rawValue,
                    model: credentials.model,
                    outcome: .failed,
                    durationMs: elapsedMs,
                    usage: TokenEstimator.estimateUsage(promptText: "", completionText: ""),
                    createdAt: Timestamp.string()
                ))
                // Graceful fallback for this batch if LLM fails.
                let fallback = try await runLocalBatch(
                    candidates: slice,
                    existingConcepts: currentConcepts,
                    onProgress: nil
                )
                if case .success(let summary) = fallback {
                    mergedCount += summary.mergedCount
                    createdConceptCount += summary.createdConceptCount
                }
            }

            processedCount += slice.count
            onProgress?(ConsolidationProgress(
                completedBatches: batchIndex + 1,
                totalBatches: totalBatches,
                processedCount: processedCount
            ))
        }

        return .success(ConsolidationSummary(
            mode: .semanticLLM,
            processedCount: processedCount,
            mergedCount: mergedCount,
            createdConceptCount: createdConceptCount
        ))
    }

    private func runLocalBatch(
        candidates: [KnowledgePoint],
        existingConcepts: [KnowledgeConcept],
        onProgress: (@Sendable (ConsolidationProgress) -> Void)?
    ) async throws -> Result<ConsolidationSummary, Error> {
        let now = Timestamp.string()
        var byKey: [String: KnowledgeConcept] = [:]
        for c in existingConcepts {
            let k = "\(KnowledgeNormalizer.normalizedKindGroup(for: c.kind))|\(c.canonicalKey)"
            if byKey[k] == nil { byKey[k] = c }
        }

        var conceptsToUpsert: [KnowledgeConcept] = []
        var assignments: [KnowledgePointConceptAssignment] = []

        for point in candidates {
            try Task.checkCancellation()
            let key = KnowledgeNormalizer.canonicalKey(sourceSpan: point.sourceSpan, preferredText: point.preferredText)
            guard !key.isEmpty else { continue }
            let lookupKey = "\(KnowledgeNormalizer.normalizedKindGroup(for: point.kind))|\(key)"
            if let existing = byKey[lookupKey] {
                assignments.append(KnowledgePointConceptAssignment(
                    pointID: point.id,
                    conceptID: existing.id,
                    canonicalKey: key,
                    source: "local_normalizer"
                ))
            } else {
                let created = KnowledgeConcept(
                    id: UUID().uuidString.lowercased(),
                    kind: point.kind,
                    canonicalKey: key,
                    title: point.title,
                    titleZh: point.titleZh,
                    canonicalExpression: key,
                    canonicalExpressionZh: point.preferredZh,
                    ruleSummary: point.rationale,
                    ruleSummaryZh: point.rationaleZh,
                    source: "auto_rule",
                    isPinned: false,
                    createdAt: now,
                    updatedAt: now
                )
                byKey[lookupKey] = created
                conceptsToUpsert.append(created)
                assignments.append(KnowledgePointConceptAssignment(
                    pointID: point.id,
                    conceptID: created.id,
                    canonicalKey: key,
                    source: "local_normalizer"
                ))
            }
        }

        if !conceptsToUpsert.isEmpty || !assignments.isEmpty {
            try await concepts.applyConsolidationBatch(
                conceptsToUpsert: conceptsToUpsert,
                assignments: assignments,
                at: now
            )
        }
        onProgress?(ConsolidationProgress(completedBatches: 1, totalBatches: 1, processedCount: candidates.count))
        return .success(ConsolidationSummary(
            mode: .localFallback,
            processedCount: candidates.count,
            mergedCount: assignments.count,
            createdConceptCount: conceptsToUpsert.count
        ))
    }

    private func resolveClusterTitle(for point: KnowledgePoint?) async -> String? {
        guard let point else { return nil }
        if let cid = point.conceptID {
            let active = (try? await concepts.allActiveConcepts()) ?? []
            if let match = active.first(where: { $0.id == cid }) {
                return match.titleZh ?? match.title
            }
        }
        return point.titleZh ?? point.title
    }

    private func scrub(
        _ text: String,
        preferences: RedactionPreferences,
        customRules: CompiledCustomRules
    ) -> String {
        guard !text.isEmpty else { return text }
        var effective = preferences.isEnabled ? preferences : .default
        effective.isEnabled = true
        effective.emailMode = .redact
        effective.enableNetworkIdentifiers = true
        let redacted = redactionEngine.redact(text, preferences: effective, customRules: customRules).redactedText
        return redactionEngine.maskHighRiskForHistory(redacted, customRules: customRules)
    }
}
