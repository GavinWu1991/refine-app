import Foundation

public struct ReadWriteDiagnosisInputs: Sendable, Equatable {
    public var lookupSignals: [HighFrequencyLookupSignal]
    public var translationRecords: [TranslationRecord]
    public var savedExpressions: [SavedExpression]
    public var polishRecords: [PolishRecord]
    public var knowledgeEntries: [KnowledgeArchiveEntry]

    public init(
        lookupSignals: [HighFrequencyLookupSignal] = [],
        translationRecords: [TranslationRecord] = [],
        savedExpressions: [SavedExpression] = [],
        polishRecords: [PolishRecord] = [],
        knowledgeEntries: [KnowledgeArchiveEntry] = []
    ) {
        self.lookupSignals = lookupSignals
        self.translationRecords = translationRecords
        self.savedExpressions = savedExpressions
        self.polishRecords = polishRecords
        self.knowledgeEntries = knowledgeEntries
    }
}

public struct StubbornBlindSpot: Sendable, Equatable, Identifiable {
    public var id: String { normalizedQuery }
    public var normalizedQuery: String
    public var lookupCount: Int
    public var lastSeenAt: String
    public var errorCategory: ErrorCategory
    public var knowledgePointIDs: [String]
    public var polishRecordIDs: [String]
    public var sampleContexts: [String]

    public init(
        normalizedQuery: String,
        lookupCount: Int,
        lastSeenAt: String,
        errorCategory: ErrorCategory,
        knowledgePointIDs: [String],
        polishRecordIDs: [String],
        sampleContexts: [String]
    ) {
        self.normalizedQuery = normalizedQuery
        self.lookupCount = lookupCount
        self.lastSeenAt = lastSeenAt
        self.errorCategory = errorCategory
        self.knowledgePointIDs = knowledgePointIDs
        self.polishRecordIDs = polishRecordIDs
        self.sampleContexts = sampleContexts
    }
}

public struct AppScenePortrait: Sendable, Equatable, Identifiable {
    public var id: String { appName }
    public var appName: String
    public var readingSampleCount: Int
    public var writingSampleCount: Int
    public var topLookupQueries: [String]
    public var topErrorCategories: [ErrorCategory]
    public var readingInsufficient: Bool
    public var writingInsufficient: Bool

    public init(
        appName: String,
        readingSampleCount: Int,
        writingSampleCount: Int,
        topLookupQueries: [String],
        topErrorCategories: [ErrorCategory],
        readingInsufficient: Bool,
        writingInsufficient: Bool
    ) {
        self.appName = appName
        self.readingSampleCount = readingSampleCount
        self.writingSampleCount = writingSampleCount
        self.topLookupQueries = topLookupQueries
        self.topErrorCategories = topErrorCategories
        self.readingInsufficient = readingInsufficient
        self.writingInsufficient = writingInsufficient
    }
}

public struct ReadWriteDiagnosis: Sendable, Equatable {
    public var stubbornBlindSpots: [StubbornBlindSpot]
    public var unusedExpressions: [SavedExpression]
    public var appPortraits: [AppScenePortrait]
    public var generatedAt: Date

    public init(
        stubbornBlindSpots: [StubbornBlindSpot] = [],
        unusedExpressions: [SavedExpression] = [],
        appPortraits: [AppScenePortrait] = [],
        generatedAt: Date = Date()
    ) {
        self.stubbornBlindSpots = stubbornBlindSpots
        self.unusedExpressions = unusedExpressions
        self.appPortraits = appPortraits
        self.generatedAt = generatedAt
    }

    public static let empty = ReadWriteDiagnosis()
}

public enum MicroPracticeStatus: String, Sendable, Codable {
    case ready
    case unavailable
}

public struct MicroPracticeItem: Sendable, Equatable, Identifiable {
    public var id: String
    public var cardType: ReviewCardType
    public var status: MicroPracticeStatus
    public var promptText: String
    public var hintZh: String
    public var answerText: String
    public var contrastText: String?
    public var rationaleZh: String?
    public var unavailableReason: String?

    public init(
        id: String = UUID().uuidString.lowercased(),
        cardType: ReviewCardType,
        status: MicroPracticeStatus,
        promptText: String,
        hintZh: String,
        answerText: String,
        contrastText: String? = nil,
        rationaleZh: String? = nil,
        unavailableReason: String? = nil
    ) {
        self.id = id
        self.cardType = cardType
        self.status = status
        self.promptText = promptText
        self.hintZh = hintZh
        self.answerText = answerText
        self.contrastText = contrastText
        self.rationaleZh = rationaleZh
        self.unavailableReason = unavailableReason
    }

    public var payload: ReviewPromptPayload {
        ReviewPromptPayload(
            cardType: cardType,
            promptText: promptText,
            hintZh: hintZh,
            answerText: answerText,
            contrastText: contrastText,
            rationaleZh: rationaleZh
        )
    }
}

public struct WeeklyDiagnosisNote: Sendable, Equatable, Codable {
    public var summaryZh: String
    public var focusItems: [String]

    public init(summaryZh: String, focusItems: [String]) {
        self.summaryZh = summaryZh
        self.focusItems = focusItems
    }
}
