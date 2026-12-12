import Foundation
import GRDB
import RefineCore

struct KnowledgeConceptRow: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "knowledge_concepts"

    var id: String
    var kind: String
    var canonicalKey: String
    var title: String
    var titleZh: String?
    var canonicalExpression: String
    var canonicalExpressionZh: String?
    var ruleSummary: String?
    var ruleSummaryZh: String?
    var source: String
    var isPinned: Bool
    var createdAt: String
    var updatedAt: String
    var deletedAt: String?
    var ckSystemFields: String?

    enum CodingKeys: String, CodingKey {
        case id
        case kind
        case canonicalKey = "canonical_key"
        case title
        case titleZh = "title_zh"
        case canonicalExpression = "canonical_expression"
        case canonicalExpressionZh = "canonical_expression_zh"
        case ruleSummary = "rule_summary"
        case ruleSummaryZh = "rule_summary_zh"
        case source
        case isPinned = "is_pinned"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
        case ckSystemFields = "ck_system_fields"
    }

    func toDomain() -> KnowledgeConcept {
        KnowledgeConcept(
            id: id,
            kind: kind,
            canonicalKey: canonicalKey,
            title: title,
            titleZh: titleZh,
            canonicalExpression: canonicalExpression,
            canonicalExpressionZh: canonicalExpressionZh,
            ruleSummary: ruleSummary,
            ruleSummaryZh: ruleSummaryZh,
            source: source,
            isPinned: isPinned,
            createdAt: createdAt,
            updatedAt: updatedAt,
            deletedAt: deletedAt
        )
    }

    static func fromDomain(_ concept: KnowledgeConcept) -> KnowledgeConceptRow {
        KnowledgeConceptRow(
            id: concept.id,
            kind: concept.kind,
            canonicalKey: concept.canonicalKey,
            title: concept.title,
            titleZh: concept.titleZh,
            canonicalExpression: concept.canonicalExpression,
            canonicalExpressionZh: concept.canonicalExpressionZh,
            ruleSummary: concept.ruleSummary,
            ruleSummaryZh: concept.ruleSummaryZh,
            source: concept.source,
            isPinned: concept.isPinned,
            createdAt: concept.createdAt,
            updatedAt: concept.updatedAt,
            deletedAt: concept.deletedAt,
            ckSystemFields: nil
        )
    }
}
