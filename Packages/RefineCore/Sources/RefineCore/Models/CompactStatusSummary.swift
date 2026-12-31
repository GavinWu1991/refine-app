import Foundation

/// Single aggregated status entry surfaced in the compact panel status popover.
public struct CompactStatusItem: Identifiable, Equatable, Sendable {
    public enum Kind: String, Equatable, Sendable {
        case recommendedTone
        case syntaxFix
        case richTextProtected
        case redactionApplied
    }

    public let id: String
    public let kind: Kind
    public let icon: String
    public let title: String
    public let detail: String

    public init(id: String, kind: Kind, icon: String, title: String, detail: String) {
        self.id = id
        self.kind = kind
        self.icon = icon
        self.title = title
        self.detail = detail
    }
}

/// Consolidated summary of secondary status badges for the compact candidate top bar.
public struct CompactStatusSummary: Equatable, Sendable {
    public let items: [CompactStatusItem]

    public var isEmpty: Bool { items.isEmpty }

    public var primaryIcon: String {
        items.first?.icon ?? "info.circle"
    }

    public var accessibilitySummary: String {
        guard !items.isEmpty else { return "" }
        return items.map { "\($0.title)：\($0.detail)" }.joined(separator: "；")
    }

    public init(items: [CompactStatusItem]) {
        self.items = items
    }
}

public enum CompactStatusSummaryBuilder {
    public static func build(
        recommendationBadgeText: String?,
        isSyntaxFix: Bool,
        richLockedBadgeText: String?,
        redactionCount: Int
    ) -> CompactStatusSummary {
        var items: [CompactStatusItem] = []

        if let badge = recommendationBadgeText?.trimmingCharacters(in: .whitespacesAndNewlines),
           !badge.isEmpty {
            items.append(
                CompactStatusItem(
                    id: CompactStatusItem.Kind.recommendedTone.rawValue,
                    kind: .recommendedTone,
                    icon: "sparkles",
                    title: "场景推荐",
                    detail: badge
                )
            )
        }

        if isSyntaxFix {
            items.append(
                CompactStatusItem(
                    id: CompactStatusItem.Kind.syntaxFix.rawValue,
                    kind: .syntaxFix,
                    icon: "checkmark.bubble",
                    title: "语法纠错",
                    detail: "仅修正语法与拼写错误，保留原有表达风格"
                )
            )
        }

        if let richBadge = richLockedBadgeText?.trimmingCharacters(in: .whitespacesAndNewlines),
           !richBadge.isEmpty {
            items.append(
                CompactStatusItem(
                    id: CompactStatusItem.Kind.richTextProtected.rawValue,
                    kind: .richTextProtected,
                    icon: "lock.doc",
                    title: "富文本保护",
                    detail: richBadge
                )
            )
        }

        if redactionCount > 0 {
            items.append(
                CompactStatusItem(
                    id: CompactStatusItem.Kind.redactionApplied.rawValue,
                    kind: .redactionApplied,
                    icon: "shield.lefthalf.filled",
                    title: "已脱敏保护",
                    detail: "已本地识别并替换 \(redactionCount) 处敏感信息，不发送原文"
                )
            )
        }

        return CompactStatusSummary(items: items)
    }
}
