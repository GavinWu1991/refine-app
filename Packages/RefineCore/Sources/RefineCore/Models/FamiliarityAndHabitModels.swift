import Foundation

public enum ProtectedTermSourceKind: String, Sendable, Equatable, Codable, CaseIterable {
    case manual
    case autoRejected = "auto_rejected"
}

public struct ProtectedTerm: Sendable, Equatable, Identifiable, Codable {
    public var id: String
    public var term: String
    public var normalizedTerm: String
    public var sourceKind: ProtectedTermSourceKind
    public var isEnabled: Bool
    public var rejectionCount: Int
    public var createdAt: String
    public var updatedAt: String
    public var deletedAt: String?

    public init(
        id: String = UUID().uuidString.lowercased(),
        term: String,
        normalizedTerm: String? = nil,
        sourceKind: ProtectedTermSourceKind = .manual,
        isEnabled: Bool = true,
        rejectionCount: Int = 0,
        createdAt: String,
        updatedAt: String,
        deletedAt: String? = nil
    ) {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        self.id = id
        self.term = trimmed
        self.normalizedTerm = normalizedTerm ?? trimmed.lowercased()
        self.sourceKind = sourceKind
        self.isEnabled = isEnabled
        self.rejectionCount = max(0, rejectionCount)
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
    }
}

public enum HunkFeedbackDecision: String, Sendable, Equatable, Codable, CaseIterable {
    case rejected
    case accepted
    case replacedWithAlternative = "replaced_with_alternative"
}

public struct HunkFeedbackEvent: Sendable, Equatable, Identifiable, Codable {
    public var id: String
    public var polishRecordID: String?
    public var sourceSpan: String
    public var suggestedSpan: String
    public var decision: HunkFeedbackDecision
    public var reasonCategory: DiffReasonCategory?
    public var sourceAppBundleID: String?
    public var createdAt: String
    public var updatedAt: String
    public var deletedAt: String?

    public init(
        id: String = UUID().uuidString.lowercased(),
        polishRecordID: String? = nil,
        sourceSpan: String,
        suggestedSpan: String,
        decision: HunkFeedbackDecision,
        reasonCategory: DiffReasonCategory? = nil,
        sourceAppBundleID: String? = nil,
        createdAt: String,
        updatedAt: String,
        deletedAt: String? = nil
    ) {
        self.id = id
        self.polishRecordID = polishRecordID
        self.sourceSpan = sourceSpan
        self.suggestedSpan = suggestedSpan
        self.decision = decision
        self.reasonCategory = reasonCategory
        self.sourceAppBundleID = sourceAppBundleID
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
    }
}

public enum SRSTargetRetention: String, Sendable, Equatable, Codable, CaseIterable {
    case gentle
    case balanced
    case intensive

    public var retentionValue: Double {
        switch self {
        case .gentle: 0.85
        case .balanced: 0.90
        case .intensive: 0.95
        }
    }

    public var titleZh: String {
        switch self {
        case .gentle: "温和 (85%)"
        case .balanced: "均衡 (90%)"
        case .intensive: "强化 (95%)"
        }
    }
}

public struct DailyReviewForecast: Sendable, Equatable, Identifiable {
    public var id: String
    public var dayString: String
    public var dueCount: Int
    public var isDeferredByVacation: Bool

    public init(dayString: String, dueCount: Int, isDeferredByVacation: Bool = false) {
        self.id = dayString
        self.dayString = dayString
        self.dueCount = max(0, dueCount)
        self.isDeferredByVacation = isDeferredByVacation
    }
}

public enum LeechAction: String, Sendable, Equatable, Codable, CaseIterable {
    case regenerateExample = "regenerate_example"
    case splitCollocation = "split_collocation"
    case pauseCard = "pause_card"
}

public struct LeechStatus: Sendable, Equatable {
    public var isLeech: Bool
    public var cumulativeLapses: Int
    public var consecutiveAgainCount: Int

    public init(isLeech: Bool, cumulativeLapses: Int, consecutiveAgainCount: Int) {
        self.isLeech = isLeech
        self.cumulativeLapses = max(0, cumulativeLapses)
        self.consecutiveAgainCount = max(0, consecutiveAgainCount)
    }
}

public enum ClozeRevealLevel: Int, Sendable, Equatable, Comparable {
    case level0IntentOnly = 0
    case level1ProgressiveClues = 1
    case level2FullAnswer = 2

    public static func < (lhs: ClozeRevealLevel, rhs: ClozeRevealLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

public enum FamiliarityLevel: String, Sendable, Equatable, Codable, CaseIterable {
    case new
    case fuzzy
    case familiar
    case mastered

    public var titleZh: String {
        switch self {
        case .new: "新遇"
        case .fuzzy: "模糊"
        case .familiar: "熟悉"
        case .mastered: "已掌握"
        }
    }
}

public struct DailyHabitSnapshot: Sendable, Equatable {
    public var dateKey: String
    public var completedUnits: Int
    public var floorTarget: Int
    public var isFloorMet: Bool
    public var activeDaysLast30: [String]
    public var weeklyMasteredCount: Int

    public init(
        dateKey: String,
        completedUnits: Int,
        floorTarget: Int,
        isFloorMet: Bool,
        activeDaysLast30: [String],
        weeklyMasteredCount: Int
    ) {
        self.dateKey = dateKey
        self.completedUnits = max(0, completedUnits)
        self.floorTarget = max(1, floorTarget)
        self.isFloorMet = isFloorMet
        self.activeDaysLast30 = activeDaysLast30
        self.weeklyMasteredCount = max(0, weeklyMasteredCount)
    }
}

public enum OfflineSpeechAccent: String, Sendable, Equatable, Codable, CaseIterable {
    case us = "en-US"
    case uk = "en-GB"

    public var titleZh: String {
        switch self {
        case .us: "美式"
        case .uk: "英式"
        }
    }
}

public enum OfflineSpeechResult: Sendable, Equatable {
    case started(usedFallbackVoice: Bool)
    case emptyText
    case voiceUnavailable
}

public protocol OfflineSpeechSynthesizing: Sendable {
    func speak(text: String, accent: OfflineSpeechAccent, slowMode: Bool) async -> OfflineSpeechResult
    func stop()
}
