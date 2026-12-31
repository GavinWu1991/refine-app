import Foundation

public enum ReviewSourceKind: String, Sendable, Codable, CaseIterable {
    case savedExpression = "saved_expression"
    case knowledgePoint = "knowledge_point"
    case polishRecord = "polish_record"

    public var titleZh: String {
        switch self {
        case .savedExpression: "收藏表达"
        case .knowledgePoint: "写作错因"
        case .polishRecord: "润色记录"
        }
    }
}

public enum ReviewCardType: String, Sendable, Codable, CaseIterable {
    case cloze
    case spotFix = "spot_fix"
    case activeRecall = "active_recall"

    public var titleZh: String {
        switch self {
        case .cloze: "语境完形"
        case .spotFix: "真题纠错"
        case .activeRecall: "主动回忆"
        }
    }
}

public enum ReviewRating: String, Sendable, Codable, CaseIterable {
    case again
    case hard
    case good
    case easy

    public var titleZh: String {
        switch self {
        case .again: "忘了"
        case .hard: "吃力"
        case .good: "记得"
        case .easy: "秒懂"
        }
    }

    public var fsrsGrade: Int {
        switch self {
        case .again: 1
        case .hard: 2
        case .good: 3
        case .easy: 4
        }
    }
}

public enum ReviewRatingMode: String, Sendable, Codable, CaseIterable {
    case four
    case two

    public var allowedRatings: [ReviewRating] {
        switch self {
        case .four: [.again, .hard, .good, .easy]
        case .two: [.again, .good]
        }
    }
}

public enum ReviewFSRSState: String, Sendable, Codable, CaseIterable {
    case new
    case learning
    case review
    case relearning
}

public struct ReviewPromptPayload: Sendable, Equatable, Codable {
    public var cardType: ReviewCardType
    public var promptText: String
    public var hintZh: String
    public var answerText: String
    public var contrastText: String?
    public var rationaleZh: String?
    public var sourceAppName: String?
    public var sourceCreatedAt: String?
    public var isPaused: Bool?
    public var leechActionCount: Int?
    public var wordFamilyKey: String?
    public var sourceSentenceKey: String?
    public var relatedExpressionIDs: [String]?

    public init(
        cardType: ReviewCardType,
        promptText: String,
        hintZh: String,
        answerText: String,
        contrastText: String? = nil,
        rationaleZh: String? = nil,
        sourceAppName: String? = nil,
        sourceCreatedAt: String? = nil,
        isPaused: Bool? = nil,
        leechActionCount: Int? = nil,
        wordFamilyKey: String? = nil,
        sourceSentenceKey: String? = nil,
        relatedExpressionIDs: [String]? = nil
    ) {
        self.cardType = cardType
        self.promptText = promptText
        self.hintZh = hintZh
        self.answerText = answerText
        self.contrastText = contrastText
        self.rationaleZh = rationaleZh
        self.sourceAppName = sourceAppName
        self.sourceCreatedAt = sourceCreatedAt
        self.isPaused = isPaused
        self.leechActionCount = leechActionCount
        self.wordFamilyKey = wordFamilyKey
        self.sourceSentenceKey = sourceSentenceKey
        self.relatedExpressionIDs = relatedExpressionIDs
    }

    public var isComplete: Bool {
        !promptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !answerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

public struct ReviewCard: Sendable, Equatable, Identifiable, Codable {
    public var id: String
    public var sourceKind: ReviewSourceKind
    public var sourceID: String
    public var cardType: ReviewCardType
    public var promptPayload: ReviewPromptPayload
    public var fsrsState: ReviewFSRSState
    public var stability: Double
    public var difficulty: Double
    public var reps: Int
    public var lapses: Int
    public var dueAt: String
    public var lastReviewedAt: String?
    public var syncState: String
    public var createdAt: String
    public var updatedAt: String
    public var deletedAt: String?

    public init(
        id: String = UUID().uuidString.lowercased(),
        sourceKind: ReviewSourceKind,
        sourceID: String,
        cardType: ReviewCardType,
        promptPayload: ReviewPromptPayload,
        fsrsState: ReviewFSRSState = .new,
        stability: Double = 0,
        difficulty: Double = 0,
        reps: Int = 0,
        lapses: Int = 0,
        dueAt: String,
        lastReviewedAt: String? = nil,
        syncState: String = "local",
        createdAt: String,
        updatedAt: String,
        deletedAt: String? = nil
    ) {
        self.id = id
        self.sourceKind = sourceKind
        self.sourceID = sourceID
        self.cardType = cardType
        self.promptPayload = promptPayload
        self.fsrsState = fsrsState
        self.stability = stability
        self.difficulty = difficulty
        self.reps = max(0, reps)
        self.lapses = max(0, lapses)
        self.dueAt = dueAt
        self.lastReviewedAt = lastReviewedAt
        self.syncState = syncState
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
    }
}

public struct ReviewLog: Sendable, Equatable, Identifiable, Codable {
    public var id: String
    public var cardID: String
    public var rating: ReviewRating
    public var durationMs: Int?
    public var reviewedAt: String
    public var syncState: String
    public var createdAt: String
    public var updatedAt: String
    public var deletedAt: String?

    public init(
        id: String = UUID().uuidString.lowercased(),
        cardID: String,
        rating: ReviewRating,
        durationMs: Int? = nil,
        reviewedAt: String,
        syncState: String = "local",
        createdAt: String,
        updatedAt: String,
        deletedAt: String? = nil
    ) {
        self.id = id
        self.cardID = cardID
        self.rating = rating
        self.durationMs = durationMs
        self.reviewedAt = reviewedAt
        self.syncState = syncState
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
    }
}

public struct ReviewEnqueueResult: Sendable, Equatable {
    public var card: ReviewCard
    public var alreadyEnrolled: Bool

    public init(card: ReviewCard, alreadyEnrolled: Bool) {
        self.card = card
        self.alreadyEnrolled = alreadyEnrolled
    }
}

public struct ReviewScheduleResult: Sendable, Equatable {
    public var card: ReviewCard
    public var log: ReviewLog

    public init(card: ReviewCard, log: ReviewLog) {
        self.card = card
        self.log = log
    }
}

public struct ReviewQueueSnapshot: Sendable, Equatable {
    public var recommended: [ReviewCard]
    public var dueCount: Int
    public var dailyCap: Int
    public var overflowCount: Int

    public init(recommended: [ReviewCard], dueCount: Int, dailyCap: Int, overflowCount: Int) {
        self.recommended = recommended
        self.dueCount = dueCount
        self.dailyCap = dailyCap
        self.overflowCount = overflowCount
    }

    public static let empty = ReviewQueueSnapshot(recommended: [], dueCount: 0, dailyCap: 8, overflowCount: 0)
}

public enum ReviewSchedulerError: Error, Sendable, Equatable {
    case ratingNotAllowed
}
