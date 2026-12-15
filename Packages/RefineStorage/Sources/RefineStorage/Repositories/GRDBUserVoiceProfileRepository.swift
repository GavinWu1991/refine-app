import Foundation
import GRDB
import RefineCore

public final class GRDBUserVoiceProfileRepository: UserVoiceProfileRepository, Sendable {
    private let pool: DatabasePool

    public init(pool: DatabasePool) {
        self.pool = pool
    }

    public func loadSnapshot(now: String) async throws -> VoiceProfileSnapshot {
        let existing: VoiceProfileSnapshot? = try await pool.read { db in
            try Self.fetchSnapshotIfPresent(db)
        }
        if let existing {
            return existing
        }
        return try await pool.write { db in
            try Self.ensureActiveSnapshot(db, now: now)
        }
    }

    public func setEnabled(_ isEnabled: Bool, at timestamp: String) async throws -> VoiceProfileSnapshot {
        try await pool.write { db in
            var snapshot = try Self.ensureActiveSnapshot(db, now: timestamp)
            var profile = snapshot.profile
            profile.isEnabled = isEnabled
            profile.updatedAt = timestamp
            try UserVoiceProfileRow.fromDomain(profile).save(db)
            snapshot.profile = profile
            return snapshot
        }
    }

    public func saveSynthesisResult(
        profile: UserVoiceProfile,
        traits: [UserVoiceTrait],
        at timestamp: String
    ) async throws -> VoiceProfileSnapshot {
        var nextProfile = profile
        nextProfile.updatedAt = timestamp
        nextProfile.deletedAt = nil
        let storedProfile = nextProfile
        let storedTraits = traits

        return try await pool.write { db in
            try UserVoiceProfileRow.fromDomain(storedProfile).save(db)
            for trait in storedTraits {
                try UserVoiceTraitRow.fromDomain(trait).save(db)
            }
            return try Self.ensureActiveSnapshot(db, now: timestamp)
        }
    }

    public func updateTraitState(
        traitID: String,
        state: VoiceTraitState,
        summaryText: String,
        at timestamp: String
    ) async throws -> VoiceProfileSnapshot {
        try await pool.write { db in
            let snapshot = try Self.ensureActiveSnapshot(db, now: timestamp)
            try db.execute(
                sql: """
                UPDATE user_voice_traits
                SET state = ?, updated_at = ?
                WHERE id = ? AND profile_id = ? AND deleted_at IS NULL
                """,
                arguments: [state.rawValue, timestamp, traitID, snapshot.profile.id]
            )
            try db.execute(
                sql: """
                UPDATE user_voice_profiles
                SET summary_text = ?, updated_at = ?
                WHERE id = ? AND deleted_at IS NULL
                """,
                arguments: [summaryText, timestamp, snapshot.profile.id]
            )
            return try Self.ensureActiveSnapshot(db, now: timestamp)
        }
    }

    public func softDeleteTrait(
        traitID: String,
        summaryText: String,
        at timestamp: String
    ) async throws -> VoiceProfileSnapshot {
        try await pool.write { db in
            let snapshot = try Self.ensureActiveSnapshot(db, now: timestamp)
            try db.execute(
                sql: """
                UPDATE user_voice_traits
                SET deleted_at = ?, updated_at = ?
                WHERE id = ? AND profile_id = ? AND deleted_at IS NULL
                """,
                arguments: [timestamp, timestamp, traitID, snapshot.profile.id]
            )
            try db.execute(
                sql: """
                UPDATE user_voice_profiles
                SET summary_text = ?, updated_at = ?
                WHERE id = ? AND deleted_at IS NULL
                """,
                arguments: [summaryText, timestamp, snapshot.profile.id]
            )
            return try Self.ensureActiveSnapshot(db, now: timestamp)
        }
    }

    public func resetProfile(at timestamp: String) async throws -> VoiceProfileSnapshot {
        try await pool.write { db in
            let previous = try Self.fetchSnapshotIfPresent(db)
            let preserveEnabled = previous?.profile.isEnabled ?? true
            let totalAdopted = try Self.countAdoptedRecords(db)

            if let oldProfile = previous?.profile {
                try db.execute(
                    sql: """
                    UPDATE user_voice_traits
                    SET deleted_at = ?, updated_at = ?
                    WHERE profile_id = ? AND deleted_at IS NULL
                    """,
                    arguments: [timestamp, timestamp, oldProfile.id]
                )
                try db.execute(
                    sql: """
                    UPDATE user_voice_profiles
                    SET deleted_at = ?, updated_at = ?
                    WHERE id = ? AND deleted_at IS NULL
                    """,
                    arguments: [timestamp, timestamp, oldProfile.id]
                )
            }

            let fresh = UserVoiceProfile.makeDefault(
                isEnabled: preserveEnabled,
                baselineRecordCount: totalAdopted,
                lastSynthesizedAt: timestamp,
                now: timestamp
            )
            try UserVoiceProfileRow.fromDomain(fresh).save(db)

            return VoiceProfileSnapshot(
                profile: fresh,
                traits: [],
                suppressedTraitKeys: [],
                totalAdoptedCount: totalAdopted
            )
        }
    }

    public func adoptedSynthesisSamples(limit: Int) async throws -> VoiceSynthesisSampleBundle {
        let clampedLimit = max(1, limit)
        return try await pool.read { db in
            // Strictly project only `polished_text` (never `source_text`) so raw user grammar errors
            // cannot enter voice profile synthesis.
            let sampleRows = try Row.fetchAll(
                db,
                sql: """
                SELECT id, polished_text, adopted_at
                FROM polish_records
                WHERE deleted_at IS NULL
                  AND adoption_state = ?
                  AND polished_text IS NOT NULL
                  AND TRIM(polished_text) != ''
                ORDER BY COALESCE(adopted_at, created_at) DESC
                LIMIT ?
                """,
                arguments: [AdoptionState.adopted, clampedLimit]
            )
            let samples = sampleRows.compactMap { row -> AdoptedPolishSample? in
                guard let id: String = row["id"],
                      let polishedText: String = row["polished_text"]
                else {
                    return nil
                }
                let adoptedAt: String? = row["adopted_at"]
                return AdoptedPolishSample(
                    recordID: id,
                    polishedText: polishedText,
                    adoptedAt: adoptedAt
                )
            }

            let conceptRows = try Row.fetchAll(
                db,
                sql: """
                SELECT kind, COALESCE(title_zh, title) AS title, canonical_expression, rule_summary
                FROM knowledge_concepts AS kc
                WHERE kc.deleted_at IS NULL
                  AND kc.kind IN ('term', 'tone', 'glossary')
                  AND NOT EXISTS (
                    SELECT 1
                    FROM knowledge_points AS kp
                    WHERE kp.concept_id = kc.id
                      AND kp.deleted_at IS NULL
                      AND kp.error_category IS NOT NULL
                      AND TRIM(kp.error_category) != ''
                  )
                ORDER BY kc.is_pinned DESC, kc.updated_at DESC
                LIMIT 40
                """
            )
            var knowledge = conceptRows.compactMap { row -> VoicePositiveKnowledgeSample? in
                guard let kind: String = row["kind"],
                      let title: String = row["title"],
                      let preferredText: String = row["canonical_expression"]
                else {
                    return nil
                }
                let rationale: String? = row["rule_summary"]
                return VoicePositiveKnowledgeSample(
                    kind: kind,
                    title: title,
                    preferredText: preferredText,
                    rationale: rationale,
                    confidence: 1.0
                )
            }

            if knowledge.isEmpty {
                let knowledgeRows = try Row.fetchAll(
                    db,
                    sql: """
                    SELECT kind, title, preferred_text, rationale, confidence
                    FROM knowledge_points
                    WHERE deleted_at IS NULL
                      AND kind IN ('term', 'tone', 'glossary')
                      AND (confidence IS NULL OR confidence >= 0.65)
                      AND (error_category IS NULL OR TRIM(error_category) = '')
                    ORDER BY updated_at DESC
                    LIMIT 80
                    """
                )
                knowledge = knowledgeRows.compactMap { row -> VoicePositiveKnowledgeSample? in
                    guard let kind: String = row["kind"],
                          let title: String = row["title"],
                          let preferredText: String = row["preferred_text"]
                    else {
                        return nil
                    }
                    let rationale: String? = row["rationale"]
                    let confidence: Double? = row["confidence"]
                    return VoicePositiveKnowledgeSample(
                        kind: kind,
                        title: title,
                        preferredText: preferredText,
                        rationale: rationale,
                        confidence: confidence
                    )
                }
            }

            let totalAdopted = try Self.countAdoptedRecords(db)
            return VoiceSynthesisSampleBundle(
                samples: samples,
                positiveKnowledge: knowledge,
                totalAdoptedCount: totalAdopted
            )
        }
    }

    public func applyTraitConsolidation(
        primaryTraitsToUpdate: [UserVoiceTrait],
        redundantMerges: [VoiceTraitMergeReference],
        summaryText: String,
        at timestamp: String
    ) async throws -> VoiceProfileSnapshot {
        let updates = primaryTraitsToUpdate
        let merges = redundantMerges
        let summary = summaryText
        let ts = timestamp

        return try await pool.write { db in
            let snapshot = try Self.ensureActiveSnapshot(db, now: ts)
            for trait in updates {
                var next = trait
                next.updatedAt = ts
                try UserVoiceTraitRow.fromDomain(next).save(db)
            }
            for merge in merges {
                try db.execute(
                    sql: """
                    UPDATE user_voice_traits
                    SET deleted_at = ?, merged_into_trait_id = ?, consolidation_source = 'llm_consolidated', updated_at = ?
                    WHERE id = ? AND profile_id = ? AND deleted_at IS NULL
                    """,
                    arguments: [ts, merge.mergedIntoID, ts, merge.redundantID, snapshot.profile.id]
                )
            }
            try db.execute(
                sql: """
                UPDATE user_voice_profiles
                SET summary_text = ?, updated_at = ?
                WHERE id = ? AND deleted_at IS NULL
                """,
                arguments: [summary, ts, snapshot.profile.id]
            )
            return try Self.ensureActiveSnapshot(db, now: ts)
        }
    }

    public func updateSingleTrait(
        _ trait: UserVoiceTrait,
        summaryText: String,
        at timestamp: String
    ) async throws -> VoiceProfileSnapshot {
        var nextTrait = trait
        nextTrait.updatedAt = timestamp
        let storedTrait = nextTrait
        let summary = summaryText
        let ts = timestamp

        return try await pool.write { db in
            let snapshot = try Self.ensureActiveSnapshot(db, now: ts)
            try UserVoiceTraitRow.fromDomain(storedTrait).save(db)
            try db.execute(
                sql: """
                UPDATE user_voice_profiles
                SET summary_text = ?, updated_at = ?
                WHERE id = ? AND deleted_at IS NULL
                """,
                arguments: [summary, ts, snapshot.profile.id]
            )
            return try Self.ensureActiveSnapshot(db, now: ts)
        }
    }

    public func mergeTraits(
        sourceTraitID: String,
        into targetTraitID: String,
        summaryText: String,
        at timestamp: String
    ) async throws -> VoiceProfileSnapshot {
        guard sourceTraitID != targetTraitID else {
            return try await loadSnapshot(now: timestamp)
        }
        return try await pool.write { db in
            let snapshot = try Self.ensureActiveSnapshot(db, now: timestamp)
            guard let sourceRow = try UserVoiceTraitRow
                .filter(Column("id") == sourceTraitID && Column("profile_id") == snapshot.profile.id && Column("deleted_at") == nil)
                .fetchOne(db),
                  var targetRow = try UserVoiceTraitRow
                    .filter(Column("id") == targetTraitID && Column("profile_id") == snapshot.profile.id && Column("deleted_at") == nil)
                    .fetchOne(db)
            else {
                return snapshot
            }

            targetRow.evidenceCount += max(0, sourceRow.evidenceCount)
            targetRow.consolidationSource = "user_manual"
            targetRow.updatedAt = timestamp
            try targetRow.save(db)

            try db.execute(
                sql: """
                UPDATE user_voice_traits
                SET deleted_at = ?, merged_into_trait_id = ?, consolidation_source = 'user_manual', updated_at = ?
                WHERE id = ? AND profile_id = ? AND deleted_at IS NULL
                """,
                arguments: [timestamp, targetTraitID, timestamp, sourceTraitID, snapshot.profile.id]
            )
            try db.execute(
                sql: """
                UPDATE user_voice_profiles
                SET summary_text = ?, updated_at = ?
                WHERE id = ? AND deleted_at IS NULL
                """,
                arguments: [summaryText, timestamp, snapshot.profile.id]
            )
            return try Self.ensureActiveSnapshot(db, now: timestamp)
        }
    }

    // MARK: - Helpers

    private static func countAdoptedRecords(_ db: Database) throws -> Int {
        try Int.fetchOne(
            db,
            sql: """
            SELECT COUNT(*)
            FROM polish_records
            WHERE deleted_at IS NULL AND adoption_state = ?
            """,
            arguments: [AdoptionState.adopted]
        ) ?? 0
    }

    private static func fetchSnapshotIfPresent(_ db: Database) throws -> VoiceProfileSnapshot? {
        guard let profileRow = try UserVoiceProfileRow.fetchOne(
            db,
            sql: """
            SELECT *
            FROM user_voice_profiles
            WHERE deleted_at IS NULL
            ORDER BY created_at DESC, id DESC
            LIMIT 1
            """
        ) else {
            return nil
        }

        let traitRows = try UserVoiceTraitRow.fetchAll(
            db,
            sql: """
            SELECT *
            FROM user_voice_traits
            WHERE profile_id = ? AND deleted_at IS NULL
            ORDER BY evidence_count DESC, created_at ASC, id ASC
            """,
            arguments: [profileRow.id]
        )
        let traits = traitRows.compactMap { $0.toDomain() }

        let suppressed = try String.fetchAll(
            db,
            sql: """
            SELECT DISTINCT trait_key
            FROM user_voice_traits
            WHERE profile_id = ? AND deleted_at IS NOT NULL
            """,
            arguments: [profileRow.id]
        )
        let totalAdopted = try countAdoptedRecords(db)

        return VoiceProfileSnapshot(
            profile: profileRow.toDomain(),
            traits: traits,
            suppressedTraitKeys: Set(suppressed),
            totalAdoptedCount: totalAdopted
        )
    }

    private static func ensureActiveSnapshot(_ db: Database, now: String) throws -> VoiceProfileSnapshot {
        if let existing = try fetchSnapshotIfPresent(db) {
            return existing
        }
        let fresh = UserVoiceProfile.makeDefault(isEnabled: true, baselineRecordCount: 0, lastSynthesizedAt: nil, now: now)
        try UserVoiceProfileRow.fromDomain(fresh).save(db)
        let totalAdopted = try countAdoptedRecords(db)
        return VoiceProfileSnapshot(
            profile: fresh,
            traits: [],
            suppressedTraitKeys: [],
            totalAdoptedCount: totalAdopted
        )
    }
}
