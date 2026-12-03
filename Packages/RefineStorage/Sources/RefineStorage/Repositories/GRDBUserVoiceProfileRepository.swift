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

            let knowledgeRows = try Row.fetchAll(
                db,
                sql: """
                SELECT kind, title, preferred_text, rationale, confidence
                FROM knowledge_points
                WHERE deleted_at IS NULL
                  AND kind IN ('term', 'tone', 'glossary')
                  AND (confidence IS NULL OR confidence >= 0.65)
                ORDER BY updated_at DESC
                LIMIT 80
                """
            )
            let knowledge = knowledgeRows.compactMap { row -> VoicePositiveKnowledgeSample? in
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

            let totalAdopted = try Self.countAdoptedRecords(db)
            return VoiceSynthesisSampleBundle(
                samples: samples,
                positiveKnowledge: knowledge,
                totalAdoptedCount: totalAdopted
            )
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
