import Foundation

public enum CustomRedactionMatchMode: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case literal
    case regex

    public var title: String {
        switch self {
        case .literal: return "精确词"
        case .regex: return "正则"
        }
    }
}

public enum CustomRedactionTag: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case term
    case project
    case org
    case person
    case domain
    case secret

    public var placeholderSegment: String {
        rawValue.uppercased()
    }

    public var displayName: String {
        switch self {
        case .term: return "通用词"
        case .project: return "项目代号"
        case .org: return "公司与客户"
        case .person: return "人名"
        case .domain: return "内部域名"
        case .secret: return "高敏凭据"
        }
    }

    public var previewPlaceholder: String {
        "{{CUSTOM_\(placeholderSegment)_1}}"
    }
}

public struct CustomRedactionRule: Codable, Sendable, Equatable, Identifiable, CustomStringConvertible, CustomDebugStringConvertible {
    public var id: String
    public var pattern: String
    public var matchMode: CustomRedactionMatchMode
    public var caseInsensitive: Bool
    public var wholeWord: Bool
    public var semanticTag: CustomRedactionTag
    public var redactInHistory: Bool
    public var isEnabled: Bool
    public var note: String?
    public var createdAt: String
    public var updatedAt: String
    public var deletedAt: String?

    public init(
        id: String = UUID().uuidString.lowercased(),
        pattern: String,
        matchMode: CustomRedactionMatchMode = .literal,
        caseInsensitive: Bool? = nil,
        wholeWord: Bool? = nil,
        semanticTag: CustomRedactionTag = .term,
        redactInHistory: Bool? = nil,
        isEnabled: Bool = true,
        note: String? = nil,
        createdAt: String = Timestamp.string(),
        updatedAt: String? = nil,
        deletedAt: String? = nil
    ) {
        self.id = id.lowercased()
        self.pattern = pattern
        self.matchMode = matchMode
        self.caseInsensitive = caseInsensitive ?? (matchMode == .literal)
        self.wholeWord = wholeWord ?? (matchMode == .literal && !Self.containsCJK(pattern))
        self.semanticTag = semanticTag
        self.redactInHistory = redactInHistory ?? (semanticTag == .secret)
        self.isEnabled = isEnabled
        let trimmedNote = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.note = (trimmedNote?.isEmpty == false) ? trimmedNote : nil
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.deletedAt = deletedAt
    }

    public var previewPlaceholder: String {
        semanticTag.previewPlaceholder
    }

    public var maskedPattern: String {
        KeyMask.display(pattern)
    }

    public var description: String {
        "CustomRedactionRule(id: \(id), mode: \(matchMode.rawValue), tag: \(semanticTag.rawValue), enabled: \(isEnabled))"
    }

    public var debugDescription: String {
        description
    }

    public static func containsCJK(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            let v = scalar.value
            return (0x3400...0x4DBF).contains(v)
                || (0x4E00...0x9FFF).contains(v)
                || (0x3040...0x30FF).contains(v)
                || (0xAC00...0xD7AF).contains(v)
        }
    }
}

public struct CustomRedactionRuleDraft: Sendable, Equatable {
    public var pattern: String
    public var matchMode: CustomRedactionMatchMode
    public var caseInsensitive: Bool
    public var wholeWord: Bool
    public var semanticTag: CustomRedactionTag
    public var redactInHistory: Bool
    public var isEnabled: Bool
    public var note: String

    public init(
        pattern: String = "",
        matchMode: CustomRedactionMatchMode = .literal,
        caseInsensitive: Bool = true,
        wholeWord: Bool = true,
        semanticTag: CustomRedactionTag = .term,
        redactInHistory: Bool = false,
        isEnabled: Bool = true,
        note: String = ""
    ) {
        self.pattern = pattern
        self.matchMode = matchMode
        self.caseInsensitive = caseInsensitive
        self.wholeWord = wholeWord
        self.semanticTag = semanticTag
        self.redactInHistory = redactInHistory
        self.isEnabled = isEnabled
        self.note = note
    }

    public init(rule: CustomRedactionRule) {
        self.pattern = rule.pattern
        self.matchMode = rule.matchMode
        self.caseInsensitive = rule.caseInsensitive
        self.wholeWord = rule.wholeWord
        self.semanticTag = rule.semanticTag
        self.redactInHistory = rule.redactInHistory
        self.isEnabled = rule.isEnabled
        self.note = rule.note ?? ""
    }
}

public struct RedactionRuleValidationIssue: Sendable, Equatable, Identifiable {
    public enum Kind: String, Sendable, Equatable {
        case emptyPattern
        case duplicate
        case shortOrStopword
        case regexTooLong
        case invalidRegex
        case emptyMatchRegex
        case catastrophicBacktracking
    }

    public var id: String { "\(kind.rawValue):\(message)" }
    public let kind: Kind
    public let message: String

    public init(kind: Kind, message: String) {
        self.kind = kind
        self.message = message
    }
}

public struct RedactionRuleValidationResult: Sendable, Equatable {
    public let errors: [RedactionRuleValidationIssue]
    public let warnings: [RedactionRuleValidationIssue]
    public let duplicateRuleID: String?

    public var canSave: Bool { errors.isEmpty }
    public var requiresConfirmation: Bool { !warnings.isEmpty && errors.isEmpty }

    public init(
        errors: [RedactionRuleValidationIssue] = [],
        warnings: [RedactionRuleValidationIssue] = [],
        duplicateRuleID: String? = nil
    ) {
        self.errors = errors
        self.warnings = warnings
        self.duplicateRuleID = duplicateRuleID
    }
}
