import Foundation

extension ReadWriteDiagnosis {
    public static func build(
        from inputs: ReadWriteDiagnosisInputs,
        now: Date
    ) -> ReadWriteDiagnosis {
        let categorizedEntries = inputs.knowledgeEntries.filter { $0.point.resolvedErrorCategory != nil }
        return ReadWriteDiagnosis(
            stubbornBlindSpots: stubbornBlindSpots(
                signals: inputs.lookupSignals,
                entries: categorizedEntries
            ),
            unusedExpressions: unusedExpressions(
                expressions: inputs.savedExpressions,
                polishRecords: inputs.polishRecords
            ),
            appPortraits: appPortraits(
                translationRecords: inputs.translationRecords,
                knowledgeEntries: categorizedEntries
            ),
            generatedAt: now
        )
    }

    private static func stubbornBlindSpots(
        signals: [HighFrequencyLookupSignal],
        entries: [KnowledgeArchiveEntry]
    ) -> [StubbornBlindSpot] {
        var spots: [StubbornBlindSpot] = []
        for signal in signals {
            guard signal.lookupCount >= QueryNormalizer.blindSpotThreshold else { continue }
            let query = QueryNormalizer.normalize(signal.normalizedQuery)
            guard !query.isEmpty else { continue }
            guard query.count <= QueryNormalizer.blindSpotMaxCharacterLength
                    || signal.sampleContexts.contains(where: {
                        QueryNormalizer.isEligibleForBlindSpot(text: $0, inputKind: .wordOrPhrase)
                    })
            else { continue }
            if query.count > QueryNormalizer.blindSpotMaxCharacterLength {
                continue
            }

            var matched: [KnowledgeArchiveEntry] = []
            for entry in entries {
                let haystacks = [
                    entry.point.sourceSpan,
                    entry.point.preferredText,
                    entry.point.patternTitle,
                ]
                let hit = haystacks.contains { raw in
                    guard let raw else { return false }
                    let normalized = QueryNormalizer.normalize(raw)
                    return !normalized.isEmpty && normalized.contains(query)
                }
                if hit {
                    matched.append(entry)
                }
            }
            guard let first = matched.first, let category = first.point.resolvedErrorCategory else {
                continue
            }
            let contexts = Array(
                (signal.sampleContexts + matched.map(\.sourceText))
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                    .prefix(3)
            )
            spots.append(
                StubbornBlindSpot(
                    normalizedQuery: query,
                    lookupCount: signal.lookupCount,
                    lastSeenAt: signal.lastSeenAt,
                    errorCategory: category,
                    knowledgePointIDs: matched.map(\.point.id),
                    polishRecordIDs: Array(Set(matched.compactMap(\.point.polishRecordID))).sorted(),
                    sampleContexts: contexts
                )
            )
        }
        return spots.sorted {
            if $0.lookupCount != $1.lookupCount {
                return $0.lookupCount > $1.lookupCount
            }
            return $0.normalizedQuery < $1.normalizedQuery
        }
    }

    private static func unusedExpressions(
        expressions: [SavedExpression],
        polishRecords: [PolishRecord]
    ) -> [SavedExpression] {
        let drafts = polishRecords.map { QueryNormalizer.normalize($0.sourceText) }.filter { !$0.isEmpty }
        return expressions.filter { expression in
            let needle = QueryNormalizer.normalize(expression.expressionText)
            guard !needle.isEmpty else { return false }
            return !drafts.contains { $0.contains(needle) }
        }
    }

    private static func appPortraits(
        translationRecords: [TranslationRecord],
        knowledgeEntries: [KnowledgeArchiveEntry]
    ) -> [AppScenePortrait] {
        var readingByApp: [String: [TranslationRecord]] = [:]
        for record in translationRecords {
            guard QueryNormalizer.isEligibleForBlindSpot(text: record.queryText, inputKind: record.inputMode) else {
                continue
            }
            let app = displayAppName(record.sourceAppName)
            readingByApp[app, default: []].append(record)
        }

        var writingByApp: [String: [KnowledgeArchiveEntry]] = [:]
        for entry in knowledgeEntries {
            let app = displayAppName(entry.sourceAppName)
            writingByApp[app, default: []].append(entry)
        }

        let names = Set(readingByApp.keys).union(writingByApp.keys).sorted()
        return names.map { app in
            let reading = readingByApp[app] ?? []
            let writing = writingByApp[app] ?? []
            let readingInsufficient = reading.count < 3
            let writingInsufficient = writing.count < 3
            return AppScenePortrait(
                appName: app,
                readingSampleCount: reading.count,
                writingSampleCount: writing.count,
                topLookupQueries: readingInsufficient ? [] : topQueries(from: reading),
                topErrorCategories: writingInsufficient ? [] : topCategories(from: writing),
                readingInsufficient: readingInsufficient,
                writingInsufficient: writingInsufficient
            )
        }
    }

    private static func topQueries(from records: [TranslationRecord]) -> [String] {
        var counts: [String: Int] = [:]
        for record in records {
            let key = QueryNormalizer.normalize(record.normalizedQuery.isEmpty ? record.queryText : record.normalizedQuery)
            guard !key.isEmpty else { continue }
            counts[key, default: 0] += 1
        }
        return counts.sorted {
            if $0.value != $1.value { return $0.value > $1.value }
            return $0.key < $1.key
        }
        .prefix(3)
        .map(\.key)
    }

    private static func topCategories(from entries: [KnowledgeArchiveEntry]) -> [ErrorCategory] {
        var counts: [ErrorCategory: Int] = [:]
        for entry in entries {
            guard let category = entry.point.resolvedErrorCategory else { continue }
            counts[category, default: 0] += 1
        }
        return counts.sorted {
            if $0.value != $1.value { return $0.value > $1.value }
            return $0.key.rawValue < $1.key.rawValue
        }
        .prefix(3)
        .map(\.key)
    }

    private static func displayAppName(_ raw: String?) -> String {
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "未知应用" : trimmed
    }
}
