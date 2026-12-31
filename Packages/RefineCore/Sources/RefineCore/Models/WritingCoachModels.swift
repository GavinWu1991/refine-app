import Foundation

public enum HunkDecision: String, Sendable, Equatable, Codable {
    case accepted
    case rejected
}

public enum DiffReasonCategory: String, Sendable, Equatable, Codable, CaseIterable {
    case fillerRemoval = "filler_removal"
    case articleFix = "article_fix"
    case prepositionFix = "preposition_fix"
    case tenseOrAgreement = "tense_or_agreement"
    case punctuationOrCase = "punctuation_or_case"
    case politenessTone = "politeness_tone"
    case clarityOrConcise = "clarity_or_concise"
    case vocabularyUpgrade = "vocabulary_upgrade"

    public var titleZh: String {
        switch self {
        case .fillerRemoval: "冗词精简"
        case .articleFix: "冠词修正"
        case .prepositionFix: "介词搭配"
        case .tenseOrAgreement: "时态/主谓一致"
        case .punctuationOrCase: "标点/大小写规范"
        case .politenessTone: "更礼貌"
        case .clarityOrConcise: "表达更清晰"
        case .vocabularyUpgrade: "词汇地道升级"
        }
    }
}

public struct DiffReasonBadge: Sendable, Equatable, Codable {
    public var category: DiffReasonCategory
    public var labelZh: String
    public var explanationZh: String?
    public var isLocalDeterministic: Bool

    public init(
        category: DiffReasonCategory,
        labelZh: String? = nil,
        explanationZh: String? = nil,
        isLocalDeterministic: Bool = true
    ) {
        self.category = category
        self.labelZh = labelZh ?? category.titleZh
        self.explanationZh = explanationZh
        self.isLocalDeterministic = isLocalDeterministic
    }
}

public struct InlineAlternative: Sendable, Equatable, Codable, Identifiable {
    public var id: String
    public var text: String
    public var toneTagZh: String

    public init(
        id: String = UUID().uuidString.lowercased(),
        text: String,
        toneTagZh: String
    ) {
        self.id = id
        self.text = text
        self.toneTagZh = toneTagZh
    }
}

public struct DiffHunk: Sendable, Equatable, Identifiable {
    public var id: String
    public var originalText: String
    public var polishedText: String
    public var decision: HunkDecision
    public var reasonBadge: DiffReasonBadge?
    public var alternatives: [InlineAlternative]
    public var isInteractive: Bool

    public init(
        id: String = UUID().uuidString.lowercased(),
        originalText: String,
        polishedText: String,
        decision: HunkDecision = .accepted,
        reasonBadge: DiffReasonBadge? = nil,
        alternatives: [InlineAlternative] = [],
        isInteractive: Bool
    ) {
        self.id = id
        self.originalText = originalText
        self.polishedText = polishedText
        self.decision = decision
        self.reasonBadge = reasonBadge
        self.alternatives = alternatives
        self.isInteractive = isInteractive
    }

    public var effectiveText: String {
        guard isInteractive else { return polishedText }
        return decision == .accepted ? polishedText : originalText
    }
}

public enum RewriteIntensity: String, Sendable, Equatable, Codable, CaseIterable {
    case minimal
    case balanced
    case nativeRewrite = "native_rewrite"

    public var titleZh: String {
        switch self {
        case .minimal: "保真微调"
        case .balanced: "自然润色"
        case .nativeRewrite: "地道重塑"
        }
    }

    public var shortTitleZh: String {
        switch self {
        case .minimal: "保真"
        case .balanced: "均衡"
        case .nativeRewrite: "重塑"
        }
    }
}

public enum RefinementChip: String, Sendable, Equatable, Codable, CaseIterable {
    case shorter
    case softer
    case moreLikeMe = "more_like_me"

    public var titleZh: String {
        switch self {
        case .shorter: "更短"
        case .softer: "更委婉"
        case .moreLikeMe: "更像我"
        }
    }
}

public struct BackTranslationResult: Sendable, Equatable, Codable {
    public var chineseLiteral: String
    public var toneShiftNoteZh: String?
    public var hasSignificantToneShift: Bool

    public init(
        chineseLiteral: String,
        toneShiftNoteZh: String? = nil,
        hasSignificantToneShift: Bool = false
    ) {
        self.chineseLiteral = chineseLiteral
        self.toneShiftNoteZh = toneShiftNoteZh
        self.hasSignificantToneShift = hasSignificantToneShift
    }
}
