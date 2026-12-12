import Foundation

public struct KnowledgeConcept: Sendable, Equatable, Identifiable {
    public var id: String
    public var kind: String
    public var canonicalKey: String
    public var title: String
    public var titleZh: String?
    public var canonicalExpression: String
    public var canonicalExpressionZh: String?
    public var ruleSummary: String?
    public var ruleSummaryZh: String?
    public var source: String
    public var isPinned: Bool
    public var createdAt: String
    public var updatedAt: String
    public var deletedAt: String?

    public init(
        id: String = UUID().uuidString.lowercased(),
        kind: String,
        canonicalKey: String,
        title: String,
        titleZh: String? = nil,
        canonicalExpression: String,
        canonicalExpressionZh: String? = nil,
        ruleSummary: String? = nil,
        ruleSummaryZh: String? = nil,
        source: String = "auto_rule",
        isPinned: Bool = false,
        createdAt: String,
        updatedAt: String,
        deletedAt: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.canonicalKey = canonicalKey
        self.title = title
        self.titleZh = titleZh
        self.canonicalExpression = canonicalExpression
        self.canonicalExpressionZh = canonicalExpressionZh
        self.ruleSummary = ruleSummary
        self.ruleSummaryZh = ruleSummaryZh
        self.source = source
        self.isPinned = isPinned
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
    }
}
