import Foundation

public struct KnowledgeArchiveEntry: Sendable, Equatable, Identifiable {
    public var id: String { point.id }
    public var point: KnowledgePoint
    public var sourceText: String
    public var polishedText: String
    public var sourceAppBundleID: String?
    public var sourceAppName: String?
    public var recordCreatedAt: String
    public var adoptedAt: String?

    public init(
        point: KnowledgePoint,
        sourceText: String,
        polishedText: String,
        sourceAppBundleID: String?,
        sourceAppName: String?,
        recordCreatedAt: String,
        adoptedAt: String?
    ) {
        self.point = point
        self.sourceText = sourceText
        self.polishedText = polishedText
        self.sourceAppBundleID = sourceAppBundleID
        self.sourceAppName = sourceAppName
        self.recordCreatedAt = recordCreatedAt
        self.adoptedAt = adoptedAt
    }

    public var occurredAt: String {
        adoptedAt ?? recordCreatedAt
    }

    public var displayAppName: String {
        let trimmed = sourceAppName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "未知应用" : trimmed
    }
}

public enum WeaknessTrend: String, Sendable, Equatable {
    case recentHigh
    case declining
    case hidden
}

public struct WeaknessAppShare: Sendable, Equatable, Identifiable {
    public var id: String { appName }
    public var appName: String
    public var percent: Int

    public init(appName: String, percent: Int) {
        self.appName = appName
        self.percent = percent
    }
}

public struct WeaknessOverviewItem: Sendable, Equatable, Identifiable {
    public var id: String { category.rawValue }
    public var category: ErrorCategory
    public var hitCount: Int
    public var recordCount: Int
    public var rank: Int
    public var isTopHighlight: Bool
    public var trend: WeaknessTrend
    public var appShares: [WeaknessAppShare]

    public init(
        category: ErrorCategory,
        hitCount: Int,
        recordCount: Int,
        rank: Int,
        isTopHighlight: Bool,
        trend: WeaknessTrend,
        appShares: [WeaknessAppShare]
    ) {
        self.category = category
        self.hitCount = hitCount
        self.recordCount = recordCount
        self.rank = rank
        self.isTopHighlight = isTopHighlight
        self.trend = trend
        self.appShares = appShares
    }
}

public struct WeaknessPatternCluster: Sendable, Equatable, Identifiable {
    public var id: String { "\(category.rawValue)|\(clusterKey)" }
    public var category: ErrorCategory
    public var clusterKey: String
    public var title: String
    public var hitCount: Int
    public var ruleSummary: String?
    public var examples: [KnowledgeArchiveEntry]

    public init(
        category: ErrorCategory,
        clusterKey: String,
        title: String,
        hitCount: Int,
        ruleSummary: String?,
        examples: [KnowledgeArchiveEntry]
    ) {
        self.category = category
        self.clusterKey = clusterKey
        self.title = title
        self.hitCount = hitCount
        self.ruleSummary = ruleSummary
        self.examples = examples
    }
}

public struct DiffAnnotation: Sendable, Equatable, Identifiable {
    public var id: String { knowledgePointID }
    public var knowledgePointID: String
    public var anchored: Bool
    public var sourceRange: Range<String.Index>?
    public var preferredRange: Range<String.Index>?
    public var sourceSpan: String?
    public var preferredText: String

    public init(
        knowledgePointID: String,
        anchored: Bool,
        sourceRange: Range<String.Index>?,
        preferredRange: Range<String.Index>?,
        sourceSpan: String?,
        preferredText: String
    ) {
        self.knowledgePointID = knowledgePointID
        self.anchored = anchored
        self.sourceRange = sourceRange
        self.preferredRange = preferredRange
        self.sourceSpan = sourceSpan
        self.preferredText = preferredText
    }
}
