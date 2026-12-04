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
        preferredText
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .lowercased()
    }

    public static func build(from points: [KnowledgePoint]) -> KnowledgeArchive {
        var grouped: [KnowledgeClusterID: [KnowledgePoint]] = [:]
        var pointsByKind: [String: [KnowledgePoint]] = [:]

        for point in points {
            let key = foldKey(for: point.preferredText)
            guard !key.isEmpty else { continue }
            let clusterID = KnowledgeClusterID(kind: point.kind, foldKey: key)
            grouped[clusterID, default: []].append(point)
            pointsByKind[point.kind, default: []].append(point)
        }

        var builtClusters: [KnowledgeCluster] = []
        builtClusters.reserveCapacity(grouped.count)

        for (clusterID, rawMembers) in grouped {
            let sortedMembers = rawMembers.sorted { lhs, rhs in
                if lhs.createdAt != rhs.createdAt {
                    return lhs.createdAt > rhs.createdAt
                }
                return lhs.id > rhs.id
            }
            let displayPreferred = sortedMembers[0].preferredText
            let displayTitle = sortedMembers.first(where: { !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })?.title
            let displayTitleZh = selectFirstNonEmpty(from: sortedMembers, keyPath: \.titleZh)
            let displayPreferredZh = selectFirstNonEmpty(from: sortedMembers, keyPath: \.preferredZh)
            let recordIDs = Set(sortedMembers.compactMap { point -> String? in
                guard let id = point.polishRecordID, !id.isEmpty else { return nil }
                return id
            })
            let bestRationale = selectRationale(from: sortedMembers)
            let bestRationaleZh = selectRationaleZh(from: sortedMembers)
            builtClusters.append(KnowledgeCluster(
                kind: clusterID.kind,
                foldKey: clusterID.foldKey,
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

    public func filtered(by kind: String?) -> [KnowledgeCluster] {
        guard let kind, !kind.isEmpty else { return clusters }
        return clusters.filter { $0.kind == kind }
    }

    public func cluster(id: KnowledgeClusterID) -> KnowledgeCluster? {
        clusters.first { $0.id == id }
    }

    public func cluster(containing point: KnowledgePoint) -> KnowledgeCluster? {
        let key = Self.foldKey(for: point.preferredText)
        guard !key.isEmpty else { return nil }
        let targetID = KnowledgeClusterID(kind: point.kind, foldKey: key)
        guard let match = clusters.first(where: { $0.id == targetID }),
              match.members.contains(where: { $0.id == point.id })
        else { return nil }
        return match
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
