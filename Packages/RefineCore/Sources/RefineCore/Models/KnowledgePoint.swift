import Foundation

public enum ErrorCategory: String, Sendable, Equatable, CaseIterable, Identifiable {
    case articleDeterminer = "article_determiner"
    case verbTense = "verb_tense"
    case preposition = "preposition"
    case collocationIdiom = "collocation_idiom"
    case sentenceStructure = "sentence_structure"
    case techTerminology = "tech_terminology"
    case toneRegister = "tone_register"

    public var id: String { rawValue }

    public var titleZh: String {
        switch self {
        case .articleDeterminer: "冠词与限定词"
        case .verbTense: "动词时态与主谓一致"
        case .preposition: "介词搭配"
        case .collocationIdiom: "词汇搭配与地道表达"
        case .sentenceStructure: "句式结构与语序"
        case .techTerminology: "技术术语与工程用词"
        case .toneRegister: "语气与沟通分寸"
        }
    }

    public static func parse(_ raw: String?) -> ErrorCategory? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return ErrorCategory(rawValue: trimmed)
    }
}

public struct KnowledgePoint: Sendable, Equatable, Identifiable {
    public var id: String
    public var polishRecordID: String?
    public var kind: String
    public var title: String
    public var titleZh: String?
    public var sourceSpan: String?
    public var preferredText: String
    public var preferredZh: String?
    public var rationale: String?
    public var rationaleZh: String?
    public var confidence: Double?
    public var schemaVersion: String
    public var extractorProvider: String?
    public var extractorModel: String?
    public var createdAt: String
    public var updatedAt: String
    public var deletedAt: String?
    public var deletionCause: String?
    public var conceptID: String?
    public var canonicalKey: String?
    public var assignmentSource: String?
    public var errorCategory: String?
    public var patternKey: String?
    public var patternTitle: String?
    public var microTip: String?

    public var resolvedErrorCategory: ErrorCategory? {
        ErrorCategory.parse(errorCategory)
    }

    public var isVoicePositiveSample: Bool {
        resolvedErrorCategory == nil && ["term", "tone", "glossary"].contains(kind)
    }

    public var hasBilingualDetails: Bool {
        let fields = [titleZh, preferredZh, rationaleZh]
        return fields.contains { value in
            guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) else {
                return false
            }
            return !trimmed.isEmpty
        }
    }

    public init(
        id: String,
        polishRecordID: String?,
        kind: String,
        title: String,
        titleZh: String? = nil,
        sourceSpan: String?,
        preferredText: String,
        preferredZh: String? = nil,
        rationale: String?,
        rationaleZh: String? = nil,
        confidence: Double?,
        schemaVersion: String,
        extractorProvider: String?,
        extractorModel: String?,
        createdAt: String,
        updatedAt: String,
        deletedAt: String?,
        deletionCause: String? = nil,
        conceptID: String? = nil,
        canonicalKey: String? = nil,
        assignmentSource: String? = nil,
        errorCategory: String? = nil,
        patternKey: String? = nil,
        patternTitle: String? = nil,
        microTip: String? = nil
    ) {
        self.id = id
        self.polishRecordID = polishRecordID
        self.kind = kind
        self.title = title
        self.titleZh = titleZh
        self.sourceSpan = sourceSpan
        self.preferredText = preferredText
        self.preferredZh = preferredZh
        self.rationale = rationale
        self.rationaleZh = rationaleZh
        self.confidence = confidence
        self.schemaVersion = schemaVersion
        self.extractorProvider = extractorProvider
        self.extractorModel = extractorModel
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
        self.deletionCause = deletionCause
        self.conceptID = conceptID
        self.canonicalKey = canonicalKey
        self.assignmentSource = assignmentSource
        self.errorCategory = errorCategory
        self.patternKey = patternKey
        self.patternTitle = patternTitle
        self.microTip = microTip
    }
}
