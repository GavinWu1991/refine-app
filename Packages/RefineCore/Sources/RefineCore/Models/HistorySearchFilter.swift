import Foundation

public enum HistorySearchScope: String, CaseIterable, Sendable, Equatable, Identifiable {
    case all
    case sourceText
    case polishedText
    case knowledgePoints

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all: return "全部"
        case .sourceText: return "仅原文"
        case .polishedText: return "仅润色稿"
        case .knowledgePoints: return "仅知识点"
        }
    }
}

public enum HistoryDateRange: Sendable, Equatable {
    case all
    case today
    case last7Days
    case last30Days
    case custom(start: Date, end: Date)

    public var isActive: Bool {
        if case .all = self { return false }
        return true
    }

    /// Computes a half-open UTC ISO-8601 interval `[startUTC, endUTC)` for local calendar boundaries.
    public func utcBounds(now: Date = Date(), calendar: Calendar = .current) -> (start: String, end: String)? {
        let startOfToday = calendar.startOfDay(for: now)
        let lower: Date
        let upper: Date
        switch self {
        case .all:
            return nil
        case .today:
            lower = startOfToday
            guard let nextDay = calendar.date(byAdding: .day, value: 1, to: startOfToday) else { return nil }
            upper = nextDay
        case .last7Days:
            guard let start = calendar.date(byAdding: .day, value: -6, to: startOfToday),
                  let nextDay = calendar.date(byAdding: .day, value: 1, to: startOfToday) else { return nil }
            lower = start
            upper = nextDay
        case .last30Days:
            guard let start = calendar.date(byAdding: .day, value: -29, to: startOfToday),
                  let nextDay = calendar.date(byAdding: .day, value: 1, to: startOfToday) else { return nil }
            lower = start
            upper = nextDay
        case .custom(let rawStart, let rawEnd):
            let s = calendar.startOfDay(for: min(rawStart, rawEnd))
            let e = calendar.startOfDay(for: max(rawStart, rawEnd))
            guard let nextDay = calendar.date(byAdding: .day, value: 1, to: e) else { return nil }
            lower = s
            upper = nextDay
        }
        return (Timestamp.string(for: lower), Timestamp.string(for: upper))
    }
}

public struct HistorySearchFilter: Sendable, Equatable {
    public var query: String
    public var scope: HistorySearchScope
    public var dateRange: HistoryDateRange
    public var sourceAppBundleID: String?
    public var styleFilter: String?
    public var extractionState: String?
    public var knowledgeKind: String?

    public init(
        query: String = "",
        scope: HistorySearchScope = .all,
        dateRange: HistoryDateRange = .all,
        sourceAppBundleID: String? = nil,
        styleFilter: String? = nil,
        extractionState: String? = nil,
        knowledgeKind: String? = nil
    ) {
        self.query = query
        self.scope = scope
        self.dateRange = dateRange
        self.sourceAppBundleID = sourceAppBundleID
        self.styleFilter = styleFilter
        self.extractionState = extractionState
        self.knowledgeKind = knowledgeKind
    }

    public var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Number of active advanced filters (excluding free-text `query` itself, except non-default scope when query is non-empty).
    public var activeFilterCount: Int {
        var count = 0
        if dateRange.isActive { count += 1 }
        if sourceAppBundleID != nil { count += 1 }
        if styleFilter != nil { count += 1 }
        if extractionState != nil { count += 1 }
        if knowledgeKind != nil { count += 1 }
        if scope != .all { count += 1 }
        return count
    }

    public var hasActiveFilters: Bool {
        activeFilterCount > 0 || !trimmedQuery.isEmpty
    }

    public mutating func resetAdvancedFilters() {
        scope = .all
        dateRange = .all
        sourceAppBundleID = nil
        styleFilter = nil
        extractionState = nil
        knowledgeKind = nil
    }

    public mutating func resetAll() {
        query = ""
        resetAdvancedFilters()
    }
}

public struct HistoryFilterFacets: Sendable, Equatable {
    public struct AppFacet: Sendable, Equatable, Identifiable {
        public var bundleID: String
        public var displayName: String
        public var id: String { bundleID }

        public init(bundleID: String, displayName: String) {
            self.bundleID = bundleID
            self.displayName = displayName
        }
    }

    public struct StyleFacet: Sendable, Equatable, Identifiable {
        public var key: String
        public var title: String
        public var id: String { key }

        public init(key: String, title: String) {
            self.key = key
            self.title = title
        }
    }

    public var apps: [AppFacet]
    public var styles: [StyleFacet]

    public init(apps: [AppFacet] = [], styles: [StyleFacet] = []) {
        self.apps = apps
        self.styles = styles
    }

    public static let empty = HistoryFilterFacets()
}
