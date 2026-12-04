import Foundation

public enum PolishStyleID {
    public static let casual = "builtin.casual"
    public static let technical = "builtin.technical"
    public static let formal = "builtin.formal"
    /// Reserved grammar-only action. It is not a polish style and is absent from `allBuiltins`.
    public static let syntaxFix = "builtin.syntax-fix"

    public static let allBuiltins: [String] = [casual, technical, formal]

    public static func isBuiltin(_ id: String) -> Bool {
        allBuiltins.contains(id)
    }

    public static func styleID(for tone: TonePreset) -> String {
        switch tone {
        case .casual: casual
        case .technical: technical
        case .formal: formal
        }
    }

    public static func builtinTone(for id: String) -> TonePreset? {
        switch id {
        case casual, TonePreset.casual.rawValue: .casual
        case technical, TonePreset.technical.rawValue: .technical
        case formal, TonePreset.formal.rawValue: .formal
        default: nil
        }
    }
}

public enum StyleSource: String, Sendable, Codable, Equatable {
    case builtin
    case custom
}

public struct PolishStyle: Sendable, Equatable, Identifiable, Codable {
    public var id: String
    public var source: StyleSource
    public var name: String
    public var summary: String?
    public var instruction: String
    public var targetLocale: String?
    public var advancedConfigJSON: String?
    public var createdAt: String
    public var updatedAt: String
    public var deletedAt: String?

    public init(
        id: String,
        source: StyleSource,
        name: String,
        summary: String? = nil,
        instruction: String,
        targetLocale: String? = nil,
        advancedConfigJSON: String? = nil,
        createdAt: String = Timestamp.string(),
        updatedAt: String = Timestamp.string(),
        deletedAt: String? = nil
    ) {
        self.id = id
        self.source = source
        self.name = name
        self.summary = summary
        self.instruction = instruction
        self.targetLocale = targetLocale
        self.advancedConfigJSON = advancedConfigJSON
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
    }

    public var isBuiltin: Bool {
        source == .builtin || PolishStyleID.isBuiltin(id)
    }

    public static func newCustom(
        id: String = UUID().uuidString.lowercased(),
        name: String,
        summary: String? = nil,
        instruction: String,
        targetLocale: String? = nil,
        now: String = Timestamp.string()
    ) -> PolishStyle {
        PolishStyle(
            id: id.lowercased(),
            source: .custom,
            name: name,
            summary: summary,
            instruction: instruction,
            targetLocale: targetLocale,
            advancedConfigJSON: nil,
            createdAt: now,
            updatedAt: now,
            deletedAt: nil
        )
    }

    public static let builtInCasual = PolishStyle(
        id: PolishStyleID.casual,
        source: .builtin,
        name: TonePreset.casual.title,
        summary: "友好自然，适合熟悉同事日常沟通",
        instruction: "Friendly and relaxed, like a message to a teammate you know well. Short sentences, contractions allowed, no stiff phrases. Keep it polite. Do not add slang, emoji, or jokes that were not in the draft.",
        targetLocale: nil,
        advancedConfigJSON: nil,
        createdAt: "1970-01-01T00:00:00Z",
        updatedAt: "1970-01-01T00:00:00Z",
        deletedAt: nil
    )

    public static let builtInTechnical = PolishStyle(
        id: PolishStyleID.technical,
        source: .builtin,
        name: TonePreset.technical.title,
        summary: "精准直接，先事实、再原因、后诉求",
        instruction: "Precise and direct, for engineering collaboration. State the fact, the cause, and the ask in that order when the draft contains them. Prefer concrete verbs over soft phrasing. No filler, no apologies unless the draft has one.",
        targetLocale: nil,
        advancedConfigJSON: nil,
        createdAt: "1970-01-01T00:00:00Z",
        updatedAt: "1970-01-01T00:00:00Z",
        deletedAt: nil
    )

    public static let builtInFormal = PolishStyle(
        id: PolishStyleID.formal,
        source: .builtin,
        name: TonePreset.formal.title,
        summary: "礼貌稳重，适合跨团队、客户或汇报",
        instruction: "Courteous and professional, for managers, customers, or cross-team announcements. Complete sentences, no contractions, measured wording. Do not become verbose or add pleasantries that were not in the draft.",
        targetLocale: nil,
        advancedConfigJSON: nil,
        createdAt: "1970-01-01T00:00:00Z",
        updatedAt: "1970-01-01T00:00:00Z",
        deletedAt: nil
    )

    /// Grammar-only action. Not included in `builtIns` and not offered as an editable style.
    public static let syntaxFix = PolishStyle(
        id: PolishStyleID.syntaxFix,
        source: .builtin,
        name: "语法纠错",
        summary: "只改正语法和拼写",
        instruction: "Correct grammar and spelling only. Do not rewrite for style.",
        targetLocale: nil,
        advancedConfigJSON: nil,
        createdAt: "1970-01-01T00:00:00Z",
        updatedAt: "1970-01-01T00:00:00Z",
        deletedAt: nil
    )

    public static let builtIns: [PolishStyle] = [
        builtInCasual,
        builtInTechnical,
        builtInFormal,
    ]

    public static func builtIn(for tone: TonePreset) -> PolishStyle {
        switch tone {
        case .casual: builtInCasual
        case .technical: builtInTechnical
        case .formal: builtInFormal
        }
    }

    public static func builtIn(forID id: String) -> PolishStyle? {
        builtIns.first { $0.id == id }
    }
}

public enum StyleValidationError: Error, Sendable, Equatable {
    case emptyName
    case nameTooLong(limit: Int)
    case emptyInstruction
    case instructionTooLong(limit: Int)
    case summaryTooLong(limit: Int)
    case invalidTargetLocale
    case quotaExceeded(current: Int, limit: Int)
    case cannotDeleteBuiltin
    case cannotEditBuiltin

    public var localizedDescription: String {
        switch self {
        case .emptyName:
            return "请输入风格名称。"
        case .nameTooLong(let limit):
            return "风格名称不能超过 \(limit) 个字符。"
        case .emptyInstruction:
            return "请输入风格指令。"
        case .instructionTooLong(let limit):
            return "风格指令不能超过 \(limit) 个字符。"
        case .summaryTooLong(let limit):
            return "适用说明不能超过 \(limit) 个字符。"
        case .invalidTargetLocale:
            return "目标语言标签格式无效（示例：en-US、zh-CN、ja-JP）。"
        case .quotaExceeded(let current, let limit):
            return "自定义风格已达上限（\(current)/\(limit)），请删除不常用风格后再新建。"
        case .cannotDeleteBuiltin:
            return "系统内置风格不可删除。"
        case .cannotEditBuiltin:
            return "系统内置风格不可修改。"
        }
    }
}

public enum StyleValidator {
    public static let recommendedNameLength = 12
    public static let maxNameLength = 24
    public static let maxInstructionLength = 1000
    public static let maxSummaryLength = 120
    public static let maxTargetLocaleLength = 32

    public static func validateCustom(_ style: PolishStyle) throws -> PolishStyle {
        if style.isBuiltin {
            throw StyleValidationError.cannotEditBuiltin
        }

        let trimmedName = style.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw StyleValidationError.emptyName
        }
        guard trimmedName.count <= maxNameLength else {
            throw StyleValidationError.nameTooLong(limit: maxNameLength)
        }

        let trimmedInstruction = style.instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedInstruction.isEmpty else {
            throw StyleValidationError.emptyInstruction
        }
        guard trimmedInstruction.count <= maxInstructionLength else {
            throw StyleValidationError.instructionTooLong(limit: maxInstructionLength)
        }

        let trimmedSummary = style.summary?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedSummary = (trimmedSummary?.isEmpty ?? true) ? nil : trimmedSummary
        if let normalizedSummary, normalizedSummary.count > maxSummaryLength {
            throw StyleValidationError.summaryTooLong(limit: maxSummaryLength)
        }

        let trimmedLocale = style.targetLocale?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedLocale = (trimmedLocale?.isEmpty ?? true) ? nil : trimmedLocale
        if let normalizedLocale {
            guard normalizedLocale.count <= maxTargetLocaleLength,
                  isValidLocaleTag(normalizedLocale)
            else {
                throw StyleValidationError.invalidTargetLocale
            }
        }

        var validated = style
        validated.id = style.id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        validated.source = .custom
        validated.name = trimmedName
        validated.summary = normalizedSummary
        validated.instruction = trimmedInstruction
        validated.targetLocale = normalizedLocale
        return validated
    }

    private static func isValidLocaleTag(_ tag: String) -> Bool {
        let parts = tag.split(separator: "-", omittingEmptySubsequences: false)
        guard !parts.isEmpty else { return false }
        return parts.allSatisfy { part in
            !part.isEmpty && part.allSatisfy { ch in
                ch.isASCII && (ch.isLetter || ch.isNumber)
            }
        }
    }
}

public struct StyleStarterPreset: Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var summary: String
    public var instruction: String
    public var targetLocale: String?

    public init(id: String, name: String, summary: String, instruction: String, targetLocale: String?) {
        self.id = id
        self.name = name
        self.summary = summary
        self.instruction = instruction
        self.targetLocale = targetLocale
    }

    public static let minimalist = StyleStarterPreset(
        id: "starter.minimalist",
        name: "极简提炼",
        summary: "去掉寒暄与铺垫，1–3 句讲清要点",
        instruction: "Distill the draft to the essential point and clear ask in 1 to 3 concise sentences. Remove filler, hedging, and redundant background while preserving every key fact.",
        targetLocale: nil
    )

    public static let tactfulDecline = StyleStarterPreset(
        id: "starter.tactfulDecline",
        name: "高情商婉拒",
        summary: "温和但坚定地拒绝或推迟排期",
        instruction: "Decline or push back politely yet firmly without over-apologizing or sounding defensive. Keep the tone collaborative and brief, within two or three clear sentences.",
        targetLocale: nil
    )

    public static let businessEnglish = StyleStarterPreset(
        id: "starter.businessEnglish",
        name: "商务英文",
        summary: "将草稿改写为地道专业的美式商务英文",
        instruction: "Rewrite into natural, idiomatic American business English suitable for cross-functional workplace communication. Clear, polite, and concise without stiff translationese.",
        targetLocale: "en-US"
    )

    public static let casualGroupChat = StyleStarterPreset(
        id: "starter.casualGroupChat",
        name: "轻松群聊",
        summary: "像 Slack / 飞书群里同步消息一样自然轻快",
        instruction: "Write like a quick, natural team chat message: short clauses, warm and direct, easy to scan, no formal letter openings or closings.",
        targetLocale: nil
    )

    public static let all: [StyleStarterPreset] = [
        minimalist,
        tactfulDecline,
        businessEnglish,
        casualGroupChat,
    ]
}

public struct StyleQuotaPolicy: Sendable, Equatable, Codable {
    public let maxCustomStyles: Int
    public let quickCandidateLimit: Int

    public static let localDefault = StyleQuotaPolicy(maxCustomStyles: 5, quickCandidateLimit: 3)

    public init(maxCustomStyles: Int = 5, quickCandidateLimit: Int = 3) {
        self.maxCustomStyles = max(0, maxCustomStyles)
        self.quickCandidateLimit = max(1, quickCandidateLimit)
    }

    public var maxTotalStyles: Int {
        PolishStyle.builtIns.count + maxCustomStyles
    }

    public func canCreateCustomStyle(activeCustomCount: Int) -> Bool {
        activeCustomCount < maxCustomStyles
    }

    public func isOverQuota(activeCustomCount: Int) -> Bool {
        activeCustomCount > maxCustomStyles
    }
}

public struct StyleOrderEntry: Sendable, Equatable, Codable {
    public var styleID: String
    public var sortRank: Double
    public var updatedAt: String
    public var deletedAt: String?

    public init(
        styleID: String,
        sortRank: Double,
        updatedAt: String = Timestamp.string(),
        deletedAt: String? = nil
    ) {
        self.styleID = styleID
        self.sortRank = sortRank
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
    }
}

public struct ResolvedStyleCatalog: Sendable, Equatable {
    public var orderedStyles: [PolishStyle]
    public var quickStyles: [PolishStyle]
    public var extendedStyles: [PolishStyle]
    public var customStyles: [PolishStyle]
    public var policy: StyleQuotaPolicy

    public init(
        orderedStyles: [PolishStyle],
        quickStyles: [PolishStyle],
        extendedStyles: [PolishStyle],
        customStyles: [PolishStyle],
        policy: StyleQuotaPolicy
    ) {
        self.orderedStyles = orderedStyles
        self.quickStyles = quickStyles
        self.extendedStyles = extendedStyles
        self.customStyles = customStyles
        self.policy = policy
    }

    public static let defaultCatalog: ResolvedStyleCatalog = StyleOrderResolver.resolve(
        customStyles: [],
        orderEntries: [],
        policy: .localDefault
    )

    public var quickStyleIDs: [String] {
        quickStyles.map(\.id)
    }

    public var activeCustomCount: Int {
        customStyles.count
    }

    public var canCreateCustomStyle: Bool {
        policy.canCreateCustomStyle(activeCustomCount: activeCustomCount)
    }

    public var isOverQuota: Bool {
        policy.isOverQuota(activeCustomCount: activeCustomCount)
    }

    public func style(for id: String) -> PolishStyle? {
        orderedStyles.first { $0.id == id }
    }

    /// Puts the grammar-only action first without dropping polish styles.
    public func insertingSyntaxFixFirst() -> ResolvedStyleCatalog {
        let style = PolishStyle.syntaxFix
        var ordered = orderedStyles
        if !ordered.contains(where: { $0.id == style.id }) {
            ordered.insert(style, at: 0)
        }
        var quick = quickStyles
        if !quick.contains(where: { $0.id == style.id }) {
            quick.insert(style, at: 0)
        }
        return ResolvedStyleCatalog(
            orderedStyles: ordered,
            quickStyles: quick,
            extendedStyles: extendedStyles,
            customStyles: customStyles,
            policy: policy
        )
    }
}

public enum StyleOrderResolver {
    public static func resolve(
        customStyles: [PolishStyle],
        orderEntries: [StyleOrderEntry],
        policy: StyleQuotaPolicy = .localDefault
    ) -> ResolvedStyleCatalog {
        let activeCustom = customStyles.filter { $0.deletedAt == nil && !$0.isBuiltin }
        var rankByID: [String: Double] = [:]
        for entry in orderEntries where entry.deletedAt == nil {
            rankByID[entry.styleID] = entry.sortRank
        }

        let builtinIndex: [String: Int] = Dictionary(
            uniqueKeysWithValues: PolishStyle.builtIns.enumerated().map { ($0.element.id, $0.offset) }
        )

        let combined = PolishStyle.builtIns + activeCustom
        let sorted = combined.sorted { lhs, rhs in
            let lRank = rankByID[lhs.id]
            let rRank = rankByID[rhs.id]
            switch (lRank, rRank) {
            case let (l?, r?):
                if l != r { return l < r }
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            case (nil, nil):
                break
            }

            let lBuiltin = builtinIndex[lhs.id]
            let rBuiltin = builtinIndex[rhs.id]
            switch (lBuiltin, rBuiltin) {
            case let (l?, r?):
                return l < r
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            case (nil, nil):
                if lhs.createdAt != rhs.createdAt {
                    return lhs.createdAt < rhs.createdAt
                }
                return lhs.id < rhs.id
            }
        }

        let quickLimit = min(policy.quickCandidateLimit, sorted.count)
        let quick = Array(sorted.prefix(quickLimit))
        let extended = Array(sorted.dropFirst(quickLimit))

        return ResolvedStyleCatalog(
            orderedStyles: sorted,
            quickStyles: quick,
            extendedStyles: extended,
            customStyles: activeCustom.sorted {
                if $0.createdAt != $1.createdAt { return $0.createdAt < $1.createdAt }
                return $0.id < $1.id
            },
            policy: policy
        )
    }
}
