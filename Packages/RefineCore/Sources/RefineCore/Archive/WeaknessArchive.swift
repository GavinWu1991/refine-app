import Foundation

public struct WeaknessArchive: Sendable, Equatable {
    public var overview: [WeaknessOverviewItem]
    public var clustersByCategory: [String: [WeaknessPatternCluster]]
    public var unclassified: [KnowledgeArchiveEntry]

    public init(
        overview: [WeaknessOverviewItem],
        clustersByCategory: [String: [WeaknessPatternCluster]],
        unclassified: [KnowledgeArchiveEntry]
    ) {
        self.overview = overview
        self.clustersByCategory = clustersByCategory
        self.unclassified = unclassified
    }

    public static let empty = WeaknessArchive(
        overview: ErrorCategory.allCases.enumerated().map { index, category in
            WeaknessOverviewItem(
                category: category,
                hitCount: 0,
                recordCount: 0,
                rank: index + 1,
                isTopHighlight: false,
                trend: .hidden,
                appShares: []
            )
        },
        clustersByCategory: [:],
        unclassified: []
    )

    public static func build(
        from entries: [KnowledgeArchiveEntry],
        now: Date
    ) -> WeaknessArchive {
        let classified = entries.filter { $0.point.resolvedErrorCategory != nil }
        let unclassified = entries
            .filter { $0.point.resolvedErrorCategory == nil }
            .sorted { lhs, rhs in
                if lhs.occurredAt != rhs.occurredAt {
                    return lhs.occurredAt > rhs.occurredAt
                }
                return lhs.point.id > rhs.point.id
            }

        var grouped: [ErrorCategory: [KnowledgeArchiveEntry]] = [:]
        for entry in classified {
            guard let category = entry.point.resolvedErrorCategory else { continue }
            grouped[category, default: []].append(entry)
        }

        var overview: [WeaknessOverviewItem] = ErrorCategory.allCases.map { category in
            let items = grouped[category] ?? []
            let recordIDs = Set(items.compactMap(\.point.polishRecordID))
            return WeaknessOverviewItem(
                category: category,
                hitCount: items.count,
                recordCount: recordIDs.count,
                rank: 0,
                isTopHighlight: false,
                trend: trend(for: items, now: now),
                appShares: appShares(for: items)
            )
        }

        overview.sort { lhs, rhs in
            if lhs.hitCount != rhs.hitCount { return lhs.hitCount > rhs.hitCount }
            if lhs.recordCount != rhs.recordCount { return lhs.recordCount > rhs.recordCount }
            return lhs.category.rawValue < rhs.category.rawValue
        }
        for index in overview.indices {
            overview[index].rank = index + 1
            overview[index].isTopHighlight = overview[index].rank <= 3 && overview[index].hitCount > 0
        }

        var clustersByCategory: [String: [WeaknessPatternCluster]] = [:]
        for category in ErrorCategory.allCases {
            let items = grouped[category] ?? []
            clustersByCategory[category.rawValue] = clusters(for: items, category: category)
        }

        return WeaknessArchive(
            overview: overview,
            clustersByCategory: clustersByCategory,
            unclassified: unclassified
        )
    }

    public func clusters(for category: ErrorCategory) -> [WeaknessPatternCluster] {
        clustersByCategory[category.rawValue] ?? []
    }

    public func recurrenceCount(for point: KnowledgePoint) -> Int {
        guard let category = point.resolvedErrorCategory else { return 0 }
        let key = Self.clusterKey(for: point)
        return clusters(for: category).first(where: { $0.clusterKey == key })?.hitCount ?? 0
    }

    public static func clusterKey(for point: KnowledgePoint) -> String {
        let normalized = PatternKeyNormalizer.normalize(point.patternKey ?? "")
        if !normalized.isEmpty {
            return normalized
        }
        let fallback = KnowledgeNormalizer.canonicalKey(
            sourceSpan: point.sourceSpan,
            preferredText: point.preferredText
        )
        let folded = PatternKeyNormalizer.normalize(fallback)
        return folded.isEmpty ? point.id : folded
    }

    private static func clusters(
        for entries: [KnowledgeArchiveEntry],
        category: ErrorCategory
    ) -> [WeaknessPatternCluster] {
        var buckets: [String: [KnowledgeArchiveEntry]] = [:]
        var order: [String] = []
        for entry in entries {
            let key = clusterKey(for: entry.point)
            if buckets[key] == nil {
                order.append(key)
            }
            buckets[key, default: []].append(entry)
        }

        return order.compactMap { key -> WeaknessPatternCluster? in
            guard var examples = buckets[key], !examples.isEmpty else { return nil }
            examples.sort { lhs, rhs in
                if lhs.occurredAt != rhs.occurredAt {
                    return lhs.occurredAt > rhs.occurredAt
                }
                return lhs.point.id > rhs.point.id
            }
            let representative = examples[0]
            let title = firstNonEmpty(
                representative.point.patternTitle,
                representative.point.titleZh,
                representative.point.title
            ) ?? representative.point.title
            let rule = firstNonEmpty(
                representative.point.microTip,
                representative.point.rationaleZh,
                representative.point.rationale
            )
            return WeaknessPatternCluster(
                category: category,
                clusterKey: key,
                title: title,
                hitCount: examples.count,
                ruleSummary: rule,
                examples: examples
            )
        }
        .sorted { lhs, rhs in
            if lhs.hitCount != rhs.hitCount { return lhs.hitCount > rhs.hitCount }
            return lhs.clusterKey < rhs.clusterKey
        }
    }

    private static func trend(for entries: [KnowledgeArchiveEntry], now: Date) -> WeaknessTrend {
        let recentStart = now.addingTimeInterval(-7 * 24 * 60 * 60)
        let previousStart = now.addingTimeInterval(-14 * 24 * 60 * 60)
        var recent = 0
        var previous = 0
        for entry in entries {
            guard let date = Timestamp.date(from: entry.occurredAt) else { continue }
            if date >= recentStart && date <= now {
                recent += 1
            } else if date >= previousStart && date < recentStart {
                previous += 1
            }
        }
        if recent + previous < 3 { return .hidden }
        if recent > previous { return .recentHigh }
        if recent < previous { return .declining }
        return .hidden
    }

    private static func appShares(for entries: [KnowledgeArchiveEntry]) -> [WeaknessAppShare] {
        guard !entries.isEmpty else { return [] }
        var counts: [String: Int] = [:]
        for entry in entries {
            counts[entry.displayAppName, default: 0] += 1
        }
        let total = Double(entries.count)
        return counts
            .map { name, count in
                WeaknessAppShare(appName: name, percent: Int((Double(count) / total * 100).rounded()))
            }
            .sorted { lhs, rhs in
                if lhs.percent != rhs.percent { return lhs.percent > rhs.percent }
                return lhs.appName < rhs.appName
            }
    }

    private static func firstNonEmpty(_ values: String?...) -> String? {
        for value in values {
            let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !trimmed.isEmpty { return trimmed }
        }
        return nil
    }
}
