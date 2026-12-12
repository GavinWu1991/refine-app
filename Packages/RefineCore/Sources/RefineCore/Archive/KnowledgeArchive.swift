import Foundation

public struct KnowledgeClusterID: Hashable, Sendable {
    public var kind: String
    public var foldKey: String

    public init(kind: String, foldKey: String) {
        self.kind = kind
        self.foldKey = foldKey
    }
}

public struct KnowledgeCluster: Sendable, Equatable, Identifiable {
    public var id: KnowledgeClusterID { KnowledgeClusterID(kind: kind, foldKey: foldKey) }
    public var conceptID: String?
    public var isPinned: Bool
    public var kind: String
    public var foldKey: String
    public var displayTitle: String?
    public var displayTitleZh: String?
    public var displayPreferred: String
    public var displayPreferredZh: String?
    public var frequency: Int
    public var pointCount: Int
    public var rationale: String?
    public var rationaleZh: String?
    public var members: [KnowledgePoint]

    public var latestCreatedAt: String {
        members.first?.createdAt ?? ""
    }

    public init(
        kind: String,
        foldKey: String,
        conceptID: String? = nil,
        isPinned: Bool = false,
        displayTitle: String? = nil,
        displayTitleZh: String? = nil,
        displayPreferred: String,
        displayPreferredZh: String? = nil,
        frequency: Int,
        pointCount: Int,
        rationale: String?,
        rationaleZh: String? = nil,
        members: [KnowledgePoint]
    ) {
        self.kind = kind
        self.foldKey = foldKey
        self.conceptID = conceptID
        self.isPinned = isPinned
        self.displayTitle = displayTitle
        self.displayTitleZh = displayTitleZh
        self.displayPreferred = displayPreferred
        self.displayPreferredZh = displayPreferredZh
        self.frequency = frequency
        self.pointCount = pointCount
        self.rationale = rationale
        self.rationaleZh = rationaleZh
        self.members = members
    }

    /// Returns up to `limit` (default 3) comparison items from `members`.
    /// When `highlighting` names a member outside the first `limit` items,
    /// it replaces the oldest of those `limit` items so the list never exceeds `limit`.
    public func examples(highlighting pointID: String? = nil, limit: Int = 3) -> (shown: [KnowledgePoint], remainingCount: Int) {
        guard limit > 0, !members.isEmpty else { return ([], members.count) }
        var shown = Array(members.prefix(limit))
        if let pointID,
           !shown.contains(where: { $0.id == pointID }),
           let target = members.first(where: { $0.id == pointID }) {
            shown[shown.count - 1] = target
        }
        return (shown, max(0, members.count - shown.count))
    }
}

public struct CategorySummary: Sendable, Equatable, Identifiable {
    public var id: String { kind }
    public var kind: String
    public var pointCount: Int
    public var recordCount: Int
    public var clusterCount: Int

    public init(kind: String, pointCount: Int, recordCount: Int, clusterCount: Int) {
        self.kind = kind
        self.pointCount = pointCount
        self.recordCount = recordCount
        self.clusterCount = clusterCount
    }
}

public struct KnowledgeArchive: Sendable, Equatable {
    public static let orderedKinds: [String] = ["term", "phrasing", "tone", "glossary"]

    public var clusters: [KnowledgeCluster]
    public var summaries: [CategorySummary]

    public init(clusters: [KnowledgeCluster], summaries: [CategorySummary]) {
        self.clusters = clusters
        self.summaries = summaries
    }

    public static let empty = KnowledgeArchive(
        clusters: [],
        summaries: orderedKinds.map { CategorySummary(kind: $0, pointCount: 0, recordCount: 0, clusterCount: 0) }
    )

    public static func foldKey(for preferredText: String) -> String {
        KnowledgeNormalizer.canonicalKey(sourceSpan: nil, preferredText: preferredText)
    }

    public static func build(
        from points: [KnowledgePoint],
        concepts: [KnowledgeConcept] = []
    ) -> KnowledgeArchive {
        let activeConcepts = Dictionary(
            uniqueKeysWithValues: concepts.filter { $0.deletedAt == nil }.map { ($0.id, $0) }
        )

        enum GroupingKey: Hashable {
            case concept(String)
            case normalized(kindGroup: String, canonicalKey: String)
        }

        var grouped: [GroupingKey: [KnowledgePoint]] = [:]
        var pointsByKind: [String: [KnowledgePoint]] = [:]

        for point in points where point.deletedAt == nil {
            if let cid = point.conceptID, activeConcepts[cid] != nil {
                grouped[.concept(cid), default: []].append(point)
            } else {
                let rawKey = point.canonicalKey?.trimmingCharacters(in: .whitespacesAndNewlines)
                let key = (rawKey?.isEmpty == false ? rawKey! : KnowledgeNormalizer.canonicalKey(
                    sourceSpan: point.sourceSpan,
                    preferredText: point.preferredText
                ))
                guard !key.isEmpty else { continue }
                let kindGroup = KnowledgeNormalizer.normalizedKindGroup(for: point.kind)
                grouped[.normalized(kindGroup: kindGroup, canonicalKey: key), default: []].append(point)
            }
            pointsByKind[point.kind, default: []].append(point)
        }

        var builtClusters: [KnowledgeCluster] = []
        builtClusters.reserveCapacity(grouped.count)

        for (groupKey, rawMembers) in grouped {
            let sortedMembers = rawMembers.sorted { lhs, rhs in
                if lhs.createdAt != rhs.createdAt {
                    return lhs.createdAt > rhs.createdAt
                }
                return lhs.id > rhs.id
            }

            let matchedConcept: KnowledgeConcept?
            let resolvedFoldKey: String
            switch groupKey {
            case .concept(let cid):
                matchedConcept = activeConcepts[cid]
                resolvedFoldKey = matchedConcept?.canonicalKey ?? cid
            case .normalized(_, let key):
                matchedConcept = nil
                resolvedFoldKey = key
            }

            let resolvedKind = matchedConcept?.kind ?? dominantKind(from: sortedMembers)
            let displayPreferred = matchedConcept?.canonicalExpression ?? sortedMembers[0].preferredText
            let displayTitle = matchedConcept?.title
                ?? sortedMembers.first(where: { !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })?.title
            let displayTitleZh = matchedConcept?.titleZh
                ?? selectFirstNonEmpty(from: sortedMembers, keyPath: \.titleZh)
            let displayPreferredZh = matchedConcept?.canonicalExpressionZh
                ?? selectFirstNonEmpty(from: sortedMembers, keyPath: \.preferredZh)
            let recordIDs = Set(sortedMembers.compactMap { point -> String? in
                guard let id = point.polishRecordID, !id.isEmpty else { return nil }
                return id
            })
            let bestRationale = matchedConcept?.ruleSummary ?? selectRationale(from: sortedMembers)
            let bestRationaleZh = matchedConcept?.ruleSummaryZh ?? selectRationaleZh(from: sortedMembers)

            builtClusters.append(KnowledgeCluster(
                kind: resolvedKind,
                foldKey: resolvedFoldKey,
                conceptID: matchedConcept?.id,
                isPinned: matchedConcept?.isPinned ?? false,
                displayTitle: displayTitle,
                displayTitleZh: displayTitleZh,
                displayPreferred: displayPreferred,
                displayPreferredZh: displayPreferredZh,
                frequency: recordIDs.count,
                pointCount: sortedMembers.count,
                rationale: bestRationale,
                rationaleZh: bestRationaleZh,
                members: sortedMembers
            ))
        }

        builtClusters.sort { lhs, rhs in
            if lhs.isPinned != rhs.isPinned {
                return lhs.isPinned && !rhs.isPinned
            }
            if lhs.frequency != rhs.frequency {
                return lhs.frequency > rhs.frequency
            }
            if lhs.latestCreatedAt != rhs.latestCreatedAt {
                return lhs.latestCreatedAt > rhs.latestCreatedAt
            }
            if lhs.kind != rhs.kind {
                return lhs.kind < rhs.kind
            }
            return lhs.foldKey < rhs.foldKey
        }

        let clustersByKind = Dictionary(grouping: builtClusters, by: \.kind)
        let summaries = orderedKinds.map { kind -> CategorySummary in
            let kindPoints = pointsByKind[kind] ?? []
            let recordIDs = Set(kindPoints.compactMap { point -> String? in
                guard let id = point.polishRecordID, !id.isEmpty else { return nil }
                return id
            })
            let clusterCount = clustersByKind[kind]?.count ?? 0
            return CategorySummary(
                kind: kind,
                pointCount: kindPoints.count,
                recordCount: recordIDs.count,
                clusterCount: clusterCount
            )
        }

        return KnowledgeArchive(clusters: builtClusters, summaries: summaries)
    }

    private static func dominantKind(from sortedMembers: [KnowledgePoint]) -> String {
        var counts: [String: Int] = [:]
        for member in sortedMembers {
            counts[member.kind, default: 0] += 1
        }
        return sortedMembers.max { lhs, rhs in
            let lc = counts[lhs.kind, default: 0]
            let rc = counts[rhs.kind, default: 0]
            if lc != rc { return lc < rc }
            return lhs.createdAt < rhs.createdAt
        }?.kind ?? sortedMembers[0].kind
    }

    public func filtered(by kind: String?) -> [KnowledgeCluster] {
        guard let kind, !kind.isEmpty else { return clusters }
        return clusters.filter { $0.kind == kind }
    }

    public func cluster(id: KnowledgeClusterID) -> KnowledgeCluster? {
        clusters.first { $0.id == id }
    }

    public func cluster(containing point: KnowledgePoint) -> KnowledgeCluster? {
        if let cid = point.conceptID,
           let match = clusters.first(where: { $0.conceptID == cid && $0.members.contains(where: { $0.id == point.id }) }) {
            return match
        }
        let key = point.canonicalKey ?? Self.foldKey(for: point.preferredText)
        guard !key.isEmpty else { return nil }
        if let match = clusters.first(where: {
            $0.foldKey == key && $0.members.contains(where: { $0.id == point.id })
        }) {
            return match
        }
        return clusters.first(where: { $0.members.contains(where: { $0.id == point.id }) })
    }

    private static func selectRationale(from sortedMembers: [KnowledgePoint]) -> String? {
        var bestText: String?
        var bestConfidence = -Double.infinity
        var bestCreatedAt = ""
        var bestID = ""

        for member in sortedMembers {
            guard let raw = member.rationale?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty
            else { continue }
            let conf = member.confidence ?? -Double.infinity
            let isBetter: Bool
            if bestText == nil {
                isBetter = true
            } else if conf != bestConfidence {
                isBetter = conf > bestConfidence
            } else if member.createdAt != bestCreatedAt {
                isBetter = member.createdAt > bestCreatedAt
            } else {
                isBetter = member.id > bestID
            }
            if isBetter {
                bestText = raw
                bestConfidence = conf
                bestCreatedAt = member.createdAt
                bestID = member.id
            }
        }
        return bestText
    }

    private static func selectFirstNonEmpty(
        from sortedMembers: [KnowledgePoint],
        keyPath: KeyPath<KnowledgePoint, String?>
    ) -> String? {
        for member in sortedMembers {
            if let raw = member[keyPath: keyPath]?.trimmingCharacters(in: .whitespacesAndNewlines),
               !raw.isEmpty {
                return raw
            }
        }
        return nil
    }

    private static func selectRationaleZh(from sortedMembers: [KnowledgePoint]) -> String? {
        var bestText: String?
        var bestConfidence = -Double.infinity
        var bestCreatedAt = ""
        var bestID = ""

        for member in sortedMembers {
            guard let raw = member.rationaleZh?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty
            else { continue }
            let conf = member.confidence ?? -Double.infinity
            let isBetter: Bool
            if bestText == nil {
                isBetter = true
            } else if conf != bestConfidence {
                isBetter = conf > bestConfidence
            } else if member.createdAt != bestCreatedAt {
                isBetter = member.createdAt > bestCreatedAt
            } else {
                isBetter = member.id > bestID
            }
            if isBetter {
                bestText = raw
                bestConfidence = conf
                bestCreatedAt = member.createdAt
                bestID = member.id
            }
        }
        return bestText
    }
}
