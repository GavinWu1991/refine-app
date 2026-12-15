import Foundation
import GRDB
import RefineCore

public final class GRDBReadWriteDiagnosisRepository: ReadWriteDiagnosisRepository, Sendable {
    private let pool: DatabasePool
    private let translations: GRDBTranslationRecordRepository
    private let expressions: GRDBSavedExpressionRepository
    private let knowledge: GRDBKnowledgePointRepository

    public init(pool: DatabasePool) {
        self.pool = pool
        self.translations = GRDBTranslationRecordRepository(pool: pool)
        self.expressions = GRDBSavedExpressionRepository(pool: pool)
        self.knowledge = GRDBKnowledgePointRepository(pool: pool)
    }

    public func fetchReadWriteDiagnosisInputs() async throws -> ReadWriteDiagnosisInputs {
        async let signals = translations.highFrequencySignals(minCount: QueryNormalizer.blindSpotThreshold, limit: 10_000)
        async let translationRecords = fetchUnhiddenTranslationRecords()
        async let savedExpressions = expressions.list(kindFilter: nil, limit: 10_000)
        async let polishRecords = fetchUnhiddenPolishRecords()
        async let knowledgeEntries = knowledge.fetchKnowledgeArchiveEntries()
        return try await ReadWriteDiagnosisInputs(
            lookupSignals: signals,
            translationRecords: translationRecords,
            savedExpressions: savedExpressions,
            polishRecords: polishRecords,
            knowledgeEntries: knowledgeEntries
        )
    }

    private func fetchUnhiddenTranslationRecords() async throws -> [TranslationRecord] {
        try await pool.read { db in
            try TranslationRecordRow
                .filter(Column("deleted_at") == nil)
                .order(Column("created_at").desc)
                .fetchAll(db)
                .map { $0.toDomain() }
        }
    }

    private func fetchUnhiddenPolishRecords() async throws -> [PolishRecord] {
        try await pool.read { db in
            try PolishRecordRow
                .filter(Column("deleted_at") == nil)
                .order(Column("created_at").desc)
                .fetchAll(db)
                .map { $0.toDomain() }
        }
    }
}
