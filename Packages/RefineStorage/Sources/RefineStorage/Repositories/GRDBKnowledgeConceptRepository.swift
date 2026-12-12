import Foundation
import GRDB
import RefineCore

public final class GRDBKnowledgeConceptRepository: KnowledgeConceptRepository, Sendable {
    private let pool: DatabasePool

    public init(pool: DatabasePool) {
        self.pool = pool
    }

    public func allActiveConcepts() async throws -> [KnowledgeConcept] {
        try await pool.read { db in
            try KnowledgeConceptRow
                .filter(Column("deleted_at") == nil)
                .order(Column("is_pinned").desc, Column("updated_at").desc, Column("id").asc)
                .fetchAll(db)
                .map { $0.toDomain() }
        }
    }

    public func recallCandidateConcepts(forQueryText text: String, limit: Int) async throws -> [KnowledgeConcept] {
        let clampedLimit = max(1, limit)
        let active = try await allActiveConcepts()
        guard !active.isEmpty else { return [] }

        let queryTokens = Self.tokenize(text)
        guard !queryTokens.isEmpty else {
            return Array(active.prefix(clampedLimit))
        }

        let scored = active.map { concept -> (concept: KnowledgeConcept, score: Double) in
            let targetTokens = Self.tokenize(
                "\(concept.canonicalExpression) \(concept.title) \(concept.canonicalKey)"
            )
            let overlap = Self.jaccardOverlap(queryTokens, targetTokens)
            let bonus = concept.isPinned ? 0.15 : 0.0
            return (concept, overlap + bonus)
        }
        .sorted { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            if lhs.concept.isPinned != rhs.concept.isPinned { return lhs.concept.isPinned && !rhs.concept.isPinned }
            return lhs.concept.updatedAt > rhs.concept.updatedAt
        }

        return Array(scored.prefix(clampedLimit).map(\.concept))
    }

    public func upsertConcept(_ concept: KnowledgeConcept) async throws {
        try await pool.write { db in
            try KnowledgeConceptRow.fromDomain(concept).save(db)
        }
    }

    public func applyConsolidationBatch(
        conceptsToUpsert: [KnowledgeConcept],
        assignments: [KnowledgePointConceptAssignment],
        at timestamp: String
    ) async throws {
        let concepts = conceptsToUpsert
        let updates = assignments
        let ts = timestamp
        try await pool.write { db in
            for concept in concepts {
                try KnowledgeConceptRow.fromDomain(concept).save(db)
            }
            for item in updates {
                try db.execute(
                    sql: """
                    UPDATE knowledge_points
                    SET concept_id = ?, canonical_key = ?, assignment_source = ?, updated_at = ?
                    WHERE id = ? AND deleted_at IS NULL
                    """,
                    arguments: [item.conceptID, item.canonicalKey, item.source, ts, item.pointID]
                )
            }
        }
    }

    public func mergeConcepts(
        sourceConceptID: String,
        into targetConceptID: String,
        at timestamp: String
    ) async throws -> Bool {
        guard sourceConceptID != targetConceptID else { return false }
        return try await pool.write { db in
            guard let target = try KnowledgeConceptRow
                .filter(Column("id") == targetConceptID && Column("deleted_at") == nil)
                .fetchOne(db)
            else {
                return false
            }

            try db.execute(
                sql: """
                UPDATE knowledge_points
                SET concept_id = ?, canonical_key = ?, assignment_source = 'user_manual', updated_at = ?
                WHERE (concept_id = ? OR concept_id = ?) AND deleted_at IS NULL
                """,
                arguments: [target.id, target.canonicalKey, timestamp, sourceConceptID, targetConceptID]
            )

            try db.execute(
                sql: """
                UPDATE knowledge_concepts
                SET deleted_at = ?, updated_at = ?
                WHERE id = ? AND deleted_at IS NULL
                """,
                arguments: [timestamp, timestamp, sourceConceptID]
            )
            return true
        }
    }

    public func detachPointToNewConcept(
        pointID: String,
        newConcept: KnowledgeConcept,
        at timestamp: String
    ) async throws -> Bool {
        try await pool.write { db in
            guard try KnowledgePointRow
                .filter(Column("id") == pointID && Column("deleted_at") == nil)
                .fetchOne(db) != nil
            else {
                return false
            }
            try KnowledgeConceptRow.fromDomain(newConcept).save(db)
            try db.execute(
                sql: """
                UPDATE knowledge_points
                SET concept_id = ?, canonical_key = ?, assignment_source = 'user_manual', updated_at = ?
                WHERE id = ? AND deleted_at IS NULL
                """,
                arguments: [newConcept.id, newConcept.canonicalKey, timestamp, pointID]
            )
            return true
        }
    }

    public func updateConceptMetadata(
        conceptID: String,
        title: String,
        titleZh: String?,
        ruleSummary: String?,
        ruleSummaryZh: String?,
        isPinned: Bool,
        at timestamp: String
    ) async throws -> Bool {
        try await pool.write { db in
            try db.execute(
                sql: """
                UPDATE knowledge_concepts
                SET title = ?, title_zh = ?, rule_summary = ?, rule_summary_zh = ?,
                    is_pinned = ?, source = 'user_edited', updated_at = ?
                WHERE id = ? AND deleted_at IS NULL
                """,
                arguments: [
                    title,
                    titleZh,
                    ruleSummary,
                    ruleSummaryZh,
                    isPinned ? 1 : 0,
                    timestamp,
                    conceptID,
                ]
            )
            return db.changesCount == 1
        }
    }

    private static func tokenize(_ raw: String) -> Set<String> {
        let parts = raw
            .lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 2 }
        return Set(parts)
    }

    private static func jaccardOverlap(_ lhs: Set<String>, _ rhs: Set<String>) -> Double {
        guard !lhs.isEmpty, !rhs.isEmpty else { return 0 }
        let intersection = lhs.intersection(rhs).count
        if intersection == 0 { return 0 }
        let union = lhs.union(rhs).count
        return Double(intersection) / Double(union)
    }
}
