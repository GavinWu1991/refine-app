import Foundation

public struct TranslationRecord: Sendable, Equatable, Identifiable, Codable {
    public var id: String
    public var queryText: String
    public var normalizedQuery: String
    public var inputMode: TranslationInputKind
    public var sourceLocale: String?
    public var targetLocale: String
    public var translatedText: String
    public var structuredItems: [TranslationExpressionItem]
    public var sourceAppBundleID: String?
    public var sourceAppName: String?
    public var provider: String?
    public var model: String?
    public var promptVersion: String?
    public var syncState: String
    public var createdAt: String
    public var updatedAt: String
    public var deletedAt: String?

    public init(
        id: String = UUID().uuidString.lowercased(),
        queryText: String,
        normalizedQuery: String,
        inputMode: TranslationInputKind,
        sourceLocale: String? = nil,
        targetLocale: String,
        translatedText: String,
        structuredItems: [TranslationExpressionItem] = [],
        sourceAppBundleID: String? = nil,
        sourceAppName: String? = nil,
        provider: String? = nil,
        model: String? = nil,
        promptVersion: String? = nil,
        syncState: String = "local",
        createdAt: String,
        updatedAt: String,
        deletedAt: String? = nil
    ) {
        self.id = id
        self.queryText = queryText
        self.normalizedQuery = normalizedQuery
        self.inputMode = inputMode
        self.sourceLocale = sourceLocale
        self.targetLocale = targetLocale
        self.translatedText = translatedText
        self.structuredItems = structuredItems
        self.sourceAppBundleID = sourceAppBundleID
        self.sourceAppName = sourceAppName
        self.provider = provider
        self.model = model
        self.promptVersion = promptVersion
        self.syncState = syncState
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
    }
}

public enum SavedExpressionKind: String, Sendable, Equatable, Codable, CaseIterable {
    case vocabulary = "vocabulary"
    case collocation = "collocation"
    case sentence = "sentence"
    case highlightPattern = "highlight_pattern"

    public var displayTitle: String {
        switch self {
        case .vocabulary: "生词/词组"
        case .collocation: "地道搭配"
        case .sentence: "好句"
        case .highlightPattern: "亮点表达"
        }
    }

    public var isVocabularyOrCollocation: Bool {
        self == .vocabulary || self == .collocation
    }
}

public struct SavedExpression: Sendable, Equatable, Identifiable, Codable {
    public var id: String
    public var translationRecordID: String?
    public var kind: SavedExpressionKind
    public var expressionText: String
    public var normalizedText: String
    public var meaningOrTranslation: String
    public var phonetic: String?
    public var usageNote: String?
    public var examples: [String]
    public var sourceContext: String?
    public var sourceAppBundleID: String?
    public var sourceAppName: String?
    public var lookupCountSnapshot: Int
    public var syncState: String
    public var createdAt: String
    public var updatedAt: String
    public var deletedAt: String?

    public init(
        id: String = UUID().uuidString.lowercased(),
        translationRecordID: String? = nil,
        kind: SavedExpressionKind,
        expressionText: String,
        normalizedText: String,
        meaningOrTranslation: String,
        phonetic: String? = nil,
        usageNote: String? = nil,
        examples: [String] = [],
        sourceContext: String? = nil,
        sourceAppBundleID: String? = nil,
        sourceAppName: String? = nil,
        lookupCountSnapshot: Int = 1,
        syncState: String = "local",
        createdAt: String,
        updatedAt: String,
        deletedAt: String? = nil
    ) {
        self.id = id
        self.translationRecordID = translationRecordID
        self.kind = kind
        self.expressionText = expressionText
        self.normalizedText = normalizedText
        self.meaningOrTranslation = meaningOrTranslation
        self.phonetic = phonetic
        self.usageNote = usageNote
        self.examples = examples
        self.sourceContext = sourceContext
        self.sourceAppBundleID = sourceAppBundleID
        self.sourceAppName = sourceAppName
        self.lookupCountSnapshot = max(1, lookupCountSnapshot)
        self.syncState = syncState
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
    }
}

public struct HighFrequencyLookupSignal: Sendable, Equatable, Codable, Identifiable {
    public var id: String { normalizedQuery }
    public var normalizedQuery: String
    public var lookupCount: Int
    public var lastSeenAt: String
    public var sampleContexts: [String]

    public init(
        normalizedQuery: String,
        lookupCount: Int,
        lastSeenAt: String,
        sampleContexts: [String] = []
    ) {
        self.normalizedQuery = normalizedQuery
        self.lookupCount = lookupCount
        self.lastSeenAt = lastSeenAt
        self.sampleContexts = sampleContexts
    }
}
