import Foundation
import GRDB
import RefineCore
import RefineStorage

@main
enum RefineStorageChecks {
    static func main() async {
        do {
            try await migrationRoundTripAndSoftDelete()
            try await duplicateFieldsReopenAndSchema()
            try await searchContractsAndLatency()
            try await extractionTransactionsAndStaleRecovery()
            try await v3DeletionCauseMigrationBackfill()
            try await archiveReadSetAndPerformance()
            try await hideRestoreAndReplacedCause()
            try await v4CustomRedactionRulesAndHistoryNonLeakage()
            try await slowLoopDisabledPersistsNotStarted()
            try await v5CustomPolishStylesAndSnapshots()
            try await v6UserVoiceProfileAndPositiveSampling()
            try await v6UserVoiceProfileMuteAntiResurrectionAndReset()
            try await v7UsageTelemetryAndPerformance()
            try await v8BilingualKnowledgeAndAdvancedSearch()
            try await syntaxFixRecordIsSearchable()
            try await v9KnowledgeAndVoiceConsolidation()
            try await v10TranslationHistoryAndCorpusVault()
            try await v11WeaknessArchiveAndMicroLearning()
            try await v12ReadWriteFSRSReview()
            try await v13CustomModelPrices()
            try await v14CustomProviders()
            try await v15PerfIndexesAnd20kBenchmark()
            try await v16WritingCoachAndVocabSRS()
            try rejectsCloudSyncedPaths()
            print("RefineStorage checks passed")
        } catch {
            fputs("FAIL \(error)\n", stderr)
            exit(1)
        }
    }
}

private func expect(_ condition: Bool, _ message: String) {
    if !condition {
        fputs("FAIL \(message)\n", stderr)
        exit(1)
    }
}

private func migrationRoundTripAndSoftDelete() async throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("refine-tests-\(UUID().uuidString)", isDirectory: true)
    let databaseURL = directory.appendingPathComponent("refine.sqlite")
    let manager = try DatabaseManager(databaseURL: databaseURL)
    defer { try? FileManager.default.removeItem(at: directory) }

    let mode = try await manager.pool.read { db in
        try String.fetchOne(db, sql: "PRAGMA journal_mode")
    }
    expect(mode == "wal", "journal mode")

    let records = GRDBPolishRecordRepository(pool: manager.pool)
    let knowledge = GRDBKnowledgePointRepository(pool: manager.pool)
    let record = PolishRecord.pendingDraft(
        sourceText: "hello team",
        polishedText: "Greetings everyone,",
        tone: .technical,
        targetLocale: nil,
        provider: .openai,
        model: "test-model",
        sourceAppBundleID: "com.example.host",
        sourceAppName: "Host"
    )
    let adopted = try await AdoptPolish(records: records).execute(record)
    expect(adopted.adoptionState == AdoptionState.adopted, "adopted")
    expect(adopted.extractionState == ExtractionState.running, "extraction started")

    let foundBySource = try await records.search("hello", limit: 10)
    expect(foundBySource.map(\.id) == [record.id], "search hit by source")
    let foundByPolished = try await records.search("everyone", limit: 10)
    expect(foundByPolished.map(\.id) == [record.id], "search hit by polished")

    let point = KnowledgePoint(
        id: UUID().uuidString.lowercased(),
        polishRecordID: record.id,
        kind: "phrasing",
        title: "Greeting",
        sourceSpan: "hello team",
        preferredText: "Hello team,",
        rationale: "Capitalize the greeting.",
        confidence: 0.8,
        schemaVersion: "1",
        extractorProvider: "openai",
        extractorModel: "test-model",
        createdAt: record.createdAt,
        updatedAt: record.updatedAt,
        deletedAt: nil
    )
    try await knowledge.insert([point])
    let stored = try await knowledge.points(recordID: record.id)
    expect(stored.map(\.id) == [point.id], "knowledge point stored")

    try await records.softDelete(id: record.id, at: Timestamp.string())
    let afterDelete = try await records.search("hello", limit: 10)
    expect(afterDelete.isEmpty, "soft delete leaves source search")
    let afterDeletePolished = try await records.search("everyone", limit: 10)
    expect(afterDeletePolished.isEmpty, "soft delete leaves polished search")
    let hidden = try await records.record(id: record.id)
    expect(hidden == nil, "soft delete hides record")
}

private func duplicateFieldsReopenAndSchema() async throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("refine-tests-\(UUID().uuidString)", isDirectory: true)
    let databaseURL = directory.appendingPathComponent("refine.sqlite")
    defer { try? FileManager.default.removeItem(at: directory) }

    let written = try await writeDuplicateAdoptions(at: databaseURL)
    let reopened = try DatabaseManager(databaseURL: databaseURL)
    let records = GRDBPolishRecordRepository(pool: reopened.pool)
    let first = try await records.record(id: written.firstID)
    let second = try await records.record(id: written.secondID)
    expect(first?.sourceText == "alpha draft", "reopen keeps first text")
    expect(second?.sourceText == "beta draft", "reopen keeps second text")
    expect(first?.polishedText == "Alpha draft.", "reopen keeps first rewrite")
    expect(second?.polishedText == "Beta draft.", "reopen keeps second rewrite")
    expect(first?.id == written.firstID && second?.id == written.secondID, "reopen keeps ids")
}

private struct WrittenPair {
    var firstID: String
    var secondID: String
}

private func writeDuplicateAdoptions(at databaseURL: URL) async throws -> WrittenPair {
    let manager = try DatabaseManager(databaseURL: databaseURL)
    let records = GRDBPolishRecordRepository(pool: manager.pool)
    let first = PolishRecord.pendingDraft(
        sourceText: "alpha draft",
        polishedText: "Alpha draft.",
        tone: .technical,
        targetLocale: nil,
        provider: .openai,
        model: "same-model",
        sourceAppBundleID: nil,
        sourceAppName: nil
    )
    let second = PolishRecord.pendingDraft(
        sourceText: "beta draft",
        polishedText: "Beta draft.",
        tone: .technical,
        targetLocale: nil,
        provider: .openai,
        model: "same-model",
        sourceAppBundleID: nil,
        sourceAppName: nil
    )
    let adoptedFirst = try await AdoptPolish(records: records).execute(first)
    let adoptedSecond = try await AdoptPolish(records: records).execute(second)
    expect(adoptedFirst.id != adoptedSecond.id, "duplicate fields keep both ids")
    expect(adoptedFirst.tone == adoptedSecond.tone, "same tone")
    expect(adoptedFirst.provider == adoptedSecond.provider, "same provider")
    expect(adoptedFirst.model == adoptedSecond.model, "same model")
    expect(adoptedFirst.adoptionState == AdoptionState.adopted, "first adopted in one write")
    expect(adoptedSecond.adoptionState == AdoptionState.adopted, "second adopted in one write")
    expect(adoptedFirst.extractionState == ExtractionState.running, "first extraction running")
    expect(adoptedFirst.adoptedAt != nil, "first adopted at")

    let rows = try await manager.pool.read { db -> [(String?, String?, String?)] in
        try Row.fetchAll(db, sql: """
            SELECT ck_system_fields, deleted_at, target_locale
            FROM polish_records
            """).map { row in
                let systemFields: String? = row["ck_system_fields"]
                let deletedAt: String? = row["deleted_at"]
                let locale: String? = row["target_locale"]
                return (systemFields, deletedAt, locale)
            }
    }
    expect(rows.count == 2, "both duplicate rows stored")
    for (systemFields, deletedAt, locale) in rows {
        expect(systemFields == nil, "ck_system_fields stays null")
        expect(deletedAt == nil, "deleted_at stays null")
        expect(locale == nil, "target_locale stays empty")
    }

    let uniqueSQL = try await manager.pool.read { db in
        try String.fetchAll(db, sql: """
            SELECT sql FROM sqlite_master
            WHERE sql IS NOT NULL AND upper(sql) LIKE '%UNIQUE%'
            """)
    }
    expect(uniqueSQL.isEmpty, "no non-primary unique constraint")
    return WrittenPair(firstID: adoptedFirst.id, secondID: adoptedSecond.id)
}

private func rejectsCloudSyncedPaths() throws {
    let url = URL(fileURLWithPath: "/tmp/Mobile Documents/refine.sqlite")
    do {
        _ = try DatabaseManager(databaseURL: url)
        expect(false, "cloud path should be rejected")
    } catch let error as StorageError {
        expect(error == .forbiddenLocation("Mobile Documents"), "forbidden location")
    }
}

private func searchContractsAndLatency() async throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("refine-search-\(UUID().uuidString)", isDirectory: true)
    let databaseURL = directory.appendingPathComponent("refine.sqlite")
    let manager = try DatabaseManager(databaseURL: databaseURL)
    defer { try? FileManager.default.removeItem(at: directory) }

    // Check extraction_error column exists and is nullable
    let extractionErrorCol = try await manager.pool.read { db -> (exists: Bool, notNull: Int) in
        let rows = try Row.fetchAll(db, sql: "PRAGMA table_info(polish_records)")
        for row in rows {
            if (row["name"] as String?) == "extraction_error" {
                return (true, row["notnull"] as Int? ?? 1)
            }
        }
        return (false, 1)
    }
    expect(extractionErrorCol.exists && extractionErrorCol.notNull == 0, "extraction_error column exists and is nullable")

    let records = GRDBPolishRecordRepository(pool: manager.pool)

    // Pending record must not appear in empty query or keyword query
    let pending = PolishRecord.pendingDraft(
        sourceText: "pendingonly alpha beta",
        polishedText: "Pendingonly alpha beta",
        tone: .casual,
        targetLocale: nil,
        provider: .openai,
        model: "m",
        sourceAppBundleID: nil,
        sourceAppName: nil
    )
    try await records.insert(pending)
    expect(try await records.search("", limit: 1000).isEmpty, "pending excluded from empty search")
    expect(try await records.search("pendingonly", limit: 1000).isEmpty, "pending excluded from keyword search")

    // Cross-column AND: alpha in source, beta in polished; vs alpha-only record
    let alphaBeta = PolishRecord.pendingDraft(
        sourceText: "alpha source phrase",
        polishedText: "beta polished phrase",
        tone: .technical,
        targetLocale: nil,
        provider: .openai,
        model: "m",
        sourceAppBundleID: nil,
        sourceAppName: nil
    )
    let adoptedAlphaBeta = try await records.insertAdopted(alphaBeta, at: "2026-11-28T10:00:00Z")

    let alphaOnly = PolishRecord.pendingDraft(
        sourceText: "alpha only source",
        polishedText: "gamma polished",
        tone: .technical,
        targetLocale: nil,
        provider: .openai,
        model: "m",
        sourceAppBundleID: nil,
        sourceAppName: nil
    )
    _ = try await records.insertAdopted(alphaOnly, at: "2026-11-28T10:01:00Z")

    let andHits = try await records.search("alpha beta", limit: 1000)
    expect(andHits.map(\.id) == [adoptedAlphaBeta.id], "alpha beta matches cross-column record only")

    // Case-insensitive and diacritic-insensitive matching
    let diacriticRec = PolishRecord.pendingDraft(
        sourceText: "Hello café owner",
        polishedText: "Greetings cafe manager",
        tone: .formal,
        targetLocale: nil,
        provider: .openai,
        model: "m",
        sourceAppBundleID: nil,
        sourceAppName: nil
    )
    let adoptedDiacritic = try await records.insertAdopted(diacriticRec, at: "2026-11-28T10:02:00Z")
    expect(try await records.search("hello", limit: 1000).map(\.id) == [adoptedDiacritic.id], "Hello/hello match")
    expect(try await records.search("HELLO", limit: 1000).map(\.id) == [adoptedDiacritic.id], "HELLO matches Hello")
    expect(try await records.search("cafe", limit: 1000).map(\.id) == [adoptedDiacritic.id], "cafe matches café")
    expect(try await records.search("café", limit: 1000).map(\.id) == [adoptedDiacritic.id], "café matches cafe")

    // Malformed / operator queries return empty list without throwing
    expect(try await records.search("\"", limit: 1000).isEmpty, "quote query returns empty")
    expect(try await records.search("*", limit: 1000).isEmpty, "star query returns empty")
    expect(try await records.search("\" OR ", limit: 1000).isEmpty, "operator query returns empty")

    // Soft-deleted record disappears from search
    try await records.softDelete(id: adoptedDiacritic.id, at: "2026-11-28T10:03:00Z")
    expect(try await records.search("café", limit: 1000).isEmpty, "soft-deleted record no longer matches")

    // 200 adopted records: warmup + <100ms unique word query, and empty query returns all 200+ ordered by adopted_at DESC
    var uniqueID = ""
    let baseTime = Date(timeIntervalSince1970: 1_764_300_000)
    for i in 0..<200 {
        let ts = Timestamp.string(for: baseTime.addingTimeInterval(Double(i)))
        let body = i == 137 ? "needle_unique_zxq_137 polished text" : "common sample sentence number \(i)"
        let draft = PolishRecord.pendingDraft(
            sourceText: "draft sample \(i)",
            polishedText: body,
            tone: .casual,
            targetLocale: nil,
            provider: .openai,
            model: "m",
            sourceAppBundleID: nil,
            sourceAppName: nil,
            now: ts
        )
        let saved = try await records.insertAdopted(draft, at: ts)
        if i == 137 { uniqueID = saved.id }
    }

    let allAdopted = try await records.search("", limit: 1000)
    expect(allAdopted.count == 202, "empty search returns all 202 adopted non-deleted records without truncating limit")
    expect(allAdopted.first?.adoptedAt ?? "" >= allAdopted.last?.adoptedAt ?? "", "empty search ordered by adopted_at DESC")

    // Warmup
    _ = try await records.search("sample", limit: 1000)

    let clock = ContinuousClock()
    var uniqueHits: [PolishRecord] = []
    let elapsed = try await clock.measure {
        uniqueHits = try await records.search("needle_unique_zxq_137", limit: 1000)
    }
    expect(uniqueHits.map(\.id) == [uniqueID], "unique word returns the exact record")
    expect(elapsed < .milliseconds(100), "unique word search took \(elapsed), expected < 100ms")
}

private func makePoint(recordID: String, title: String, at ts: String) -> KnowledgePoint {
    KnowledgePoint(
        id: UUID().uuidString.lowercased(),
        polishRecordID: recordID,
        kind: "phrasing",
        title: title,
        sourceSpan: "src",
        preferredText: "Pref \(title)",
        rationale: nil,
        confidence: 0.85,
        schemaVersion: "1",
        extractorProvider: "openai",
        extractorModel: "gpt-test",
        createdAt: ts,
        updatedAt: ts,
        deletedAt: nil
    )
}

private func extractionTransactionsAndStaleRecovery() async throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("refine-tx-\(UUID().uuidString)", isDirectory: true)
    let databaseURL = directory.appendingPathComponent("refine.sqlite")
    let manager = try DatabaseManager(databaseURL: databaseURL)
    defer { try? FileManager.default.removeItem(at: directory) }

    let records = GRDBPolishRecordRepository(pool: manager.pool)
    let knowledge = GRDBKnowledgePointRepository(pool: manager.pool)

    // 1. Stale recovery: >10 min becomes failed/interrupted; <10 min stays running
    let now = Date(timeIntervalSince1970: 1_764_400_000)
    let staleTime = Timestamp.string(for: now.addingTimeInterval(-601))
    let freshTime = Timestamp.string(for: now.addingTimeInterval(-300))
    let cutoff = Timestamp.string(for: now.addingTimeInterval(-600))
    let nowStr = Timestamp.string(for: now)

    let staleDraft = PolishRecord.pendingDraft(
        sourceText: "stale source",
        polishedText: "stale polished",
        tone: .casual,
        targetLocale: nil,
        provider: .openai,
        model: "m",
        sourceAppBundleID: nil,
        sourceAppName: nil,
        now: staleTime
    )
    let staleRecord = try await records.insertAdopted(staleDraft, at: staleTime)

    let freshDraft = PolishRecord.pendingDraft(
        sourceText: "fresh source",
        polishedText: "fresh polished",
        tone: .casual,
        targetLocale: nil,
        provider: .openai,
        model: "m",
        sourceAppBundleID: nil,
        sourceAppName: nil,
        now: freshTime
    )
    let freshRecord = try await records.insertAdopted(freshDraft, at: freshTime)

    try await records.failStaleExtractions(olderThan: cutoff, at: nowStr)

    let staleAfter = try await records.record(id: staleRecord.id)
    expect(staleAfter?.extractionState == ExtractionState.failed, "stale running becomes failed")
    expect(staleAfter?.extractionError == ExtractionFailure.interrupted.rawValue, "stale running error is interrupted")

    let freshAfter = try await records.record(id: freshRecord.id)
    expect(freshAfter?.extractionState == ExtractionState.running, "fresh running stays running")
    expect(freshAfter?.extractionError == nil, "fresh running error stays nil")

    // 2. Two consecutive claimRetry on failed: only first succeeds
    let claim1 = try await records.claimRetry(id: staleRecord.id, at: nowStr)
    let claim2 = try await records.claimRetry(id: staleRecord.id, at: nowStr)
    expect(claim1 == true, "first claimRetry succeeds")
    expect(claim2 == false, "second claimRetry returns false")
    let claimedRow = try await records.record(id: staleRecord.id)
    expect(claimedRow?.extractionState == ExtractionState.running && claimedRow?.extractionError == nil, "claimed row is running with nil error")

    // 3. failExtraction leaves 0 knowledge points and preserves source/polished/adopted
    let failedOk = try await records.failExtraction(id: staleRecord.id, error: .unreachable, at: nowStr)
    expect(failedOk, "failExtraction succeeds on running")
    let failedRow = try await records.record(id: staleRecord.id)
    expect(failedRow?.extractionState == ExtractionState.failed, "state is failed")
    expect(failedRow?.extractionError == ExtractionFailure.unreachable.rawValue, "error is unreachable")
    expect(failedRow?.sourceText == "stale source" && failedRow?.polishedText == "stale polished", "texts unchanged after fail")
    expect(failedRow?.adoptionState == AdoptionState.adopted, "adoption state unchanged after fail")
    expect(try await knowledge.points(recordID: staleRecord.id).isEmpty, "0 knowledge points after fail")

    // 4. completeExtraction writes 2 points, then failExtraction on succeeded does nothing
    let p1 = makePoint(recordID: freshRecord.id, title: "First", at: nowStr)
    let p2 = makePoint(recordID: freshRecord.id, title: "Second", at: nowStr)
    let completed1 = try await records.completeExtraction(id: freshRecord.id, points: [p1, p2], at: nowStr)
    expect(completed1, "completeExtraction succeeds on running")
    let stored1 = try await knowledge.points(recordID: freshRecord.id)
    expect(stored1.map(\.title) == ["First", "Second"], "2 points stored")
    let failOnSucceeded = try await records.failExtraction(id: freshRecord.id, error: .unreadable, at: nowStr)
    expect(!failOnSucceeded, "failExtraction rejected on succeeded")
    expect(try await knowledge.points(recordID: freshRecord.id).count == 2, "points unchanged after rejected fail")

    // 5. Second completeExtraction soft-deletes old points and leaves only the new set
    try await records.markExtraction(id: freshRecord.id, state: ExtractionState.running, at: nowStr)
    let p3 = makePoint(recordID: freshRecord.id, title: "Replacement", at: nowStr)
    let completed2 = try await records.completeExtraction(id: freshRecord.id, points: [p3], at: nowStr)
    expect(completed2, "second completeExtraction succeeds")
    let stored2 = try await knowledge.points(recordID: freshRecord.id)
    expect(stored2.map(\.title) == ["Replacement"], "only new points visible after replacement")
}

private func v3DeletionCauseMigrationBackfill() async throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("refine-v3-\(UUID().uuidString)", isDirectory: true)
    let databaseURL = directory.appendingPathComponent("refine.sqlite")
    defer { try? FileManager.default.removeItem(at: directory) }

    let deletedRecordID = UUID().uuidString.lowercased()
    let visibleRecordID = UUID().uuidString.lowercased()
    let deletedPointID = UUID().uuidString.lowercased()
    let visiblePointID = UUID().uuidString.lowercased()
    let ts = "2026-11-28T10:00:00Z"

    do {
        let v2Manager = try DatabaseManager(databaseURL: databaseURL, targetMigration: "v2_extraction_error")
        try await v2Manager.pool.write { db in
            try db.execute(
                sql: """
                INSERT INTO polish_records
                (id, source_text, polished_text, adoption_state, adopted_at, extraction_state, created_at, updated_at, deleted_at)
                VALUES (?, 'src1', 'pol1', 'adopted', ?, 'succeeded', ?, ?, ?)
                """,
                arguments: [deletedRecordID, ts, ts, ts, ts]
            )
            try db.execute(
                sql: """
                INSERT INTO polish_records
                (id, source_text, polished_text, adoption_state, adopted_at, extraction_state, created_at, updated_at, deleted_at)
                VALUES (?, 'src2', 'pol2', 'adopted', ?, 'succeeded', ?, ?, NULL)
                """,
                arguments: [visibleRecordID, ts, ts, ts]
            )
            try db.execute(
                sql: """
                INSERT INTO knowledge_points
                (id, polish_record_id, kind, title, source_span, preferred_text, rationale, confidence, schema_version, created_at, updated_at, deleted_at)
                VALUES (?, ?, 'phrasing', 'Old', 'src', 'use we', 'rule', 0.8, '1', ?, ?, ?)
                """,
                arguments: [deletedPointID, visibleRecordID, ts, ts, ts]
            )
            try db.execute(
                sql: """
                INSERT INTO knowledge_points
                (id, polish_record_id, kind, title, source_span, preferred_text, rationale, confidence, schema_version, created_at, updated_at, deleted_at)
                VALUES (?, ?, 'phrasing', 'Live', 'src', 'use we', 'rule', 0.8, '1', ?, ?, NULL)
                """,
                arguments: [visiblePointID, visibleRecordID, ts, ts]
            )
        }
    }

    let v3Manager = try DatabaseManager(databaseURL: databaseURL)
    let mode = try await v3Manager.pool.read { db in
        try String.fetchOne(db, sql: "PRAGMA journal_mode")
    }
    expect(mode == "wal", "v3 journal mode is wal")

    for table in ["polish_records", "knowledge_points"] {
        let info = try await v3Manager.pool.read { db -> (exists: Bool, notNull: Int) in
            let rows = try Row.fetchAll(db, sql: "PRAGMA table_info(\(table))")
            for row in rows {
                if (row["name"] as String?) == "deletion_cause" {
                    return (true, row["notnull"] as Int? ?? 1)
                }
            }
            return (false, 1)
        }
        expect(info.exists && info.notNull == 0, "\(table).deletion_cause exists and is nullable")
    }

    let uniqueSQL = try await v3Manager.pool.read { db in
        try String.fetchAll(db, sql: """
            SELECT sql FROM sqlite_master
            WHERE sql IS NOT NULL AND upper(sql) LIKE '%UNIQUE%'
            """)
    }
    expect(uniqueSQL.isEmpty, "v3 has no non-primary unique constraint")

    let deletedRecordCause = try await v3Manager.pool.read { db in
        try String.fetchOne(db, sql: "SELECT deletion_cause FROM polish_records WHERE id = ?", arguments: [deletedRecordID])
    }
    let visibleRecordCause = try await v3Manager.pool.read { db in
        try String.fetchOne(db, sql: "SELECT deletion_cause FROM polish_records WHERE id = ?", arguments: [visibleRecordID])
    }
    let deletedPointCause = try await v3Manager.pool.read { db in
        try String.fetchOne(db, sql: "SELECT deletion_cause FROM knowledge_points WHERE id = ?", arguments: [deletedPointID])
    }
    let visiblePointCause = try await v3Manager.pool.read { db in
        try String.fetchOne(db, sql: "SELECT deletion_cause FROM knowledge_points WHERE id = ?", arguments: [visiblePointID])
    }

    expect(deletedRecordCause == DeletionCause.user, "deleted polish_record backfilled as user")
    expect(visibleRecordCause == nil, "visible polish_record keeps nil deletion_cause")
    expect(deletedPointCause == DeletionCause.replaced, "deleted knowledge_point backfilled as replaced")
    expect(visiblePointCause == nil, "visible knowledge_point keeps nil deletion_cause")
}

private func archiveReadSetAndPerformance() async throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("refine-archive-\(UUID().uuidString)", isDirectory: true)
    let databaseURL = directory.appendingPathComponent("refine.sqlite")
    let manager = try DatabaseManager(databaseURL: databaseURL)
    defer { try? FileManager.default.removeItem(at: directory) }

    let records = GRDBPolishRecordRepository(pool: manager.pool)
    let knowledge = GRDBKnowledgePointRepository(pool: manager.pool)
    let ts = "2026-11-28T11:00:00Z"

    // 1. Adopted + succeeded with 1 live point and 1 deleted point
    let liveRec = try await records.insertAdopted(
        PolishRecord.pendingDraft(
            sourceText: "live src", polishedText: "live pol", tone: .technical,
            targetLocale: nil, provider: .openai, model: "m", sourceAppBundleID: nil, sourceAppName: nil, now: ts
        ),
        at: ts
    )
    let livePoint = makePoint(recordID: liveRec.id, title: "Live", at: ts)
    let hiddenPoint = makePoint(recordID: liveRec.id, title: "DeletedPoint", at: ts)
    _ = try await records.completeExtraction(id: liveRec.id, points: [livePoint, hiddenPoint], at: ts)
    _ = try await knowledge.hidePoint(id: hiddenPoint.id, at: ts)

    // 2. Adopted + running (unfinished extraction)
    let runningRec = try await records.insertAdopted(
        PolishRecord.pendingDraft(
            sourceText: "running src", polishedText: "running pol", tone: .technical,
            targetLocale: nil, provider: .openai, model: "m", sourceAppBundleID: nil, sourceAppName: nil, now: ts
        ),
        at: ts
    )
    try await knowledge.insert([makePoint(recordID: runningRec.id, title: "RunningPoint", at: ts)])

    // 3. Adopted + succeeded + soft-deleted parent
    let hiddenParent = try await records.insertAdopted(
        PolishRecord.pendingDraft(
            sourceText: "hidden parent", polishedText: "hidden parent pol", tone: .technical,
            targetLocale: nil, provider: .openai, model: "m", sourceAppBundleID: nil, sourceAppName: nil, now: ts
        ),
        at: ts
    )
    _ = try await records.completeExtraction(id: hiddenParent.id, points: [makePoint(recordID: hiddenParent.id, title: "HiddenParentPoint", at: ts)], at: ts)
    try await records.softDelete(id: hiddenParent.id, at: ts)

    let initialArchive = try await knowledge.archivePoints()
    expect(initialArchive.map(\.id) == [livePoint.id], "archivePoints includes only live point under live succeeded adopted record")

    // 4. Scale check: 200 adopted + succeeded records, up to 8 points each -> read + fold < 1s after warmup
    let baseTime = Date(timeIntervalSince1970: 1_764_500_000)
    let kinds = ["term", "phrasing", "tone", "glossary"]
    for i in 0..<200 {
        let rts = Timestamp.string(for: baseTime.addingTimeInterval(Double(i)))
        let rec = try await records.insertAdopted(
            PolishRecord.pendingDraft(
                sourceText: "scale src \(i)", polishedText: "scale pol \(i)", tone: .casual,
                targetLocale: nil, provider: .openai, model: "m", sourceAppBundleID: nil, sourceAppName: nil, now: rts
            ),
            at: rts
        )
        var pts: [KnowledgePoint] = []
        for j in 0..<8 {
            pts.append(KnowledgePoint(
                id: UUID().uuidString.lowercased(),
                polishRecordID: rec.id,
                kind: kinds[j % kinds.count],
                title: "T\(j)",
                sourceSpan: "span \(j)",
                preferredText: "preferred expr \((i + j) % 25)",
                rationale: "Rule \(j)",
                confidence: 0.8,
                schemaVersion: "1",
                extractorProvider: "openai",
                extractorModel: "m",
                createdAt: rts,
                updatedAt: rts,
                deletedAt: nil
            ))
        }
        _ = try await records.completeExtraction(id: rec.id, points: pts, at: rts)
    }

    // Warmup
    _ = KnowledgeArchive.build(from: try await knowledge.archivePoints())

    let clock = ContinuousClock()
    var built: KnowledgeArchive = .empty
    let elapsed = try await clock.measure {
        let fetched = try await knowledge.archivePoints()
        built = KnowledgeArchive.build(from: fetched)
    }
    expect(built.clusters.count > 0, "scale archive has clusters")
    expect(elapsed < .seconds(1), "200 records x 8 points read+fold took \(elapsed), expected < 1s")
}

private func hideRestoreAndReplacedCause() async throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("refine-hide-\(UUID().uuidString)", isDirectory: true)
    let databaseURL = directory.appendingPathComponent("refine.sqlite")
    let manager = try DatabaseManager(databaseURL: databaseURL)
    defer { try? FileManager.default.removeItem(at: directory) }

    let records = GRDBPolishRecordRepository(pool: manager.pool)
    let knowledge = GRDBKnowledgePointRepository(pool: manager.pool)

    func adoptAndComplete(source: String, polished: String, ts: String, points: [(id: String, kind: String, preferred: String, createdAt: String)]) async throws -> PolishRecord {
        let draft = PolishRecord.pendingDraft(
            sourceText: source, polishedText: polished, tone: .technical,
            targetLocale: nil, provider: .openai, model: "m", sourceAppBundleID: nil, sourceAppName: nil, now: ts
        )
        let rec = try await records.insertAdopted(draft, at: ts)
        let kps = points.map { item in
            KnowledgePoint(
                id: item.id, polishRecordID: rec.id, kind: item.kind, title: "T",
                sourceSpan: "span", preferredText: item.preferred, rationale: "rule",
                confidence: 0.8, schemaVersion: "1", extractorProvider: "openai", extractorModel: "m",
                createdAt: item.createdAt, updatedAt: item.createdAt, deletedAt: nil
            )
        }
        let ok = try await records.completeExtraction(id: rec.id, points: kps, at: ts)
        expect(ok, "completeExtraction succeeded for \(source)")
        return rec
    }

    let pR1ID = UUID().uuidString.lowercased()
    let pR2aID = UUID().uuidString.lowercased()
    let pR2bID = UUID().uuidString.lowercased()
    let pR3ID = UUID().uuidString.lowercased()

    let r1 = try await adoptAndComplete(
        source: "recordone unique alpha", polished: "We should do alpha.", ts: "2026-11-28T12:01:00Z",
        points: [(pR1ID, "phrasing", "use we", "2026-11-28T12:01:00Z")]
    )
    let r2 = try await adoptAndComplete(
        source: "recordtwo beta", polished: "We should do beta.", ts: "2026-11-28T12:02:00Z",
        points: [
            (pR2aID, "phrasing", "use we", "2026-11-28T12:02:01Z"),
            (pR2bID, "phrasing", "use we", "2026-11-28T12:02:02Z"),
        ]
    )
    let r3 = try await adoptAndComplete(
        source: "recordthree gamma", polished: "We should do gamma.", ts: "2026-11-28T12:03:00Z",
        points: [(pR3ID, "phrasing", "Use We", "2026-11-28T12:03:00Z")]
    )

    func useWeFreq() async throws -> Int {
        let archive = KnowledgeArchive.build(from: try await knowledge.archivePoints())
        return archive.cluster(id: KnowledgeClusterID(kind: "phrasing", foldKey: "use we"))?.frequency ?? 0
    }

    expect(try await useWeFreq() == 3, "initial frequency is 3")

    // Hide record 1 -> frequency 2, search excludes record 1
    let hidR1 = try await records.hideRecord(id: r1.id, at: "2026-11-28T12:04:00Z")
    expect(hidR1, "hideRecord returns true")
    expect(try await records.hideRecord(id: r1.id, at: "2026-11-28T12:04:05Z") == false, "double hideRecord is no-op")
    expect(try await useWeFreq() == 2, "frequency after hiding r1 is 2")
    expect(try await records.search("recordone", limit: 10).isEmpty, "hidden record leaves search")
    expect(try await records.userHiddenRecords().map(\.id) == [r1.id], "r1 appears in userHiddenRecords")

    // Hide 1 of 2 points on record 2 -> frequency still 2
    expect(try await knowledge.hidePoint(id: pR2aID, at: "2026-11-28T12:05:00Z"), "hidePoint pR2a succeeds")
    expect(try await useWeFreq() == 2, "frequency stays 2 when r2 still has one live point")

    // Hide second point on record 2 -> frequency 1
    expect(try await knowledge.hidePoint(id: pR2bID, at: "2026-11-28T12:06:00Z"), "hidePoint pR2b succeeds")
    expect(try await useWeFreq() == 1, "frequency drops to 1 when both r2 points hidden")
    expect(try await knowledge.userHiddenPoints().map(\.id) == [pR2bID, pR2aID], "userHiddenPoints sorted by deleted_at DESC")

    // Hide point under already-hidden parent r1, then restore only point -> still excluded from archive until r1 restored
    expect(try await knowledge.hidePoint(id: pR1ID, at: "2026-11-28T12:06:30Z"), "hidePoint under hidden parent succeeds")
    expect(try await knowledge.restorePoint(id: pR1ID, at: "2026-11-28T12:06:40Z"), "restorePoint under hidden parent succeeds")
    expect(try await useWeFreq() == 1, "restored point under hidden parent does not enter archive yet")

    // Restore r1 and both r2 points -> frequency back to 3, ids unchanged
    expect(try await records.restoreRecord(id: r1.id, at: "2026-11-28T12:07:00Z"), "restoreRecord r1 succeeds")
    expect(try await knowledge.restorePoint(id: pR2aID, at: "2026-11-28T12:07:01Z"), "restorePoint pR2a succeeds")
    expect(try await knowledge.restorePoint(id: pR2bID, at: "2026-11-28T12:07:02Z"), "restorePoint pR2b succeeds")
    expect(try await useWeFreq() == 3, "frequency returns to 3 after restoring all")
    expect(try await records.search("recordone", limit: 10).map(\.id) == [r1.id], "restored record re-enters FTS search with same id")
    expect(try await knowledge.points(recordID: r2.id).map(\.id).sorted() == [pR2aID, pR2bID].sorted(), "restored points keep same ids")

    // Re-running extraction replaces old points with deletion_cause = 'replaced'; not in userHiddenPoints and cannot be restored
    try await records.markExtraction(id: r3.id, state: ExtractionState.running, at: "2026-11-28T12:08:00Z")
    let pR3NewID = UUID().uuidString.lowercased()
    let pR3New = KnowledgePoint(
        id: pR3NewID, polishRecordID: r3.id, kind: "phrasing", title: "New",
        sourceSpan: "span", preferredText: "ship it", rationale: "rule",
        confidence: 0.9, schemaVersion: "1", extractorProvider: "openai", extractorModel: "m",
        createdAt: "2026-11-28T12:08:01Z", updatedAt: "2026-11-28T12:08:01Z", deletedAt: nil
    )
    expect(try await records.completeExtraction(id: r3.id, points: [pR3New], at: "2026-11-28T12:08:01Z"), "second completeExtraction succeeds")

    let oldCause = try await manager.pool.read { db in
        try String.fetchOne(db, sql: "SELECT deletion_cause FROM knowledge_points WHERE id = ?", arguments: [pR3ID])
    }
    expect(oldCause == DeletionCause.replaced, "replaced point has deletion_cause = replaced")
    expect(!((try await knowledge.userHiddenPoints()).contains(where: { $0.id == pR3ID })), "replaced point not in userHiddenPoints")
    expect(try await knowledge.restorePoint(id: pR3ID, at: "2026-11-28T12:09:00Z") == false, "restorePoint ignores replaced row")
}

private func v4CustomRedactionRulesAndHistoryNonLeakage() async throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("refine-v4-\(UUID().uuidString)", isDirectory: true)
    let databaseURL = directory.appendingPathComponent("refine.sqlite")
    let manager = try DatabaseManager(databaseURL: databaseURL)
    defer { try? FileManager.default.removeItem(at: directory) }

    // 1. Verify no non-primary UNIQUE constraints exist even after v4.
    let uniqueSQL = try await manager.pool.read { db in
        try String.fetchAll(db, sql: """
            SELECT sql FROM sqlite_master
            WHERE sql IS NOT NULL AND upper(sql) LIKE '%UNIQUE%'
            """)
    }
    expect(uniqueSQL.isEmpty, "v4 has no non-primary unique constraint")

    // 2. Custom rule CRUD, soft delete, and session-undo restore.
    let repo = GRDBCustomRedactionRuleRepository(pool: manager.pool)
    let rule = CustomRedactionRule(
        pattern: "Project Apollo",
        matchMode: .literal,
        semanticTag: .project,
        note: "Q4 codename"
    )
    try await repo.upsert(rule)
    let active1 = try await repo.listActive()
    expect(active1.map(\.id) == [rule.id], "custom rule inserted and listed")

    try await repo.softDelete(id: rule.id, at: "2026-12-01T00:00:00Z")
    expect(try await repo.listActive().isEmpty, "soft-deleted rule excluded from listActive")

    try await repo.restoreDeleted(id: rule.id, at: "2026-12-01T00:00:05Z")
    expect(try await repo.listActive().map(\.id) == [rule.id], "undo restores soft-deleted custom rule")

    // 3. FTS5 non-leakage check when history-safe masked text is stored.
    let engine = RedactionEngine()
    let secret = "sk-proj-ftsnonleak9876543210"
    let rawSource = "Please rotate \(secret) today."
    let redacted = engine.redact(rawSource, preferences: .default)
    let safeSource = engine.historySafeText(from: redacted.redactedText, using: redacted.map)
    let safePolished = engine.historySafeText(from: "Please rotate {{SECRET_API_KEY_1}} today.", using: redacted.map)

    let records = GRDBPolishRecordRepository(pool: manager.pool)
    let draft = PolishRecord.pendingDraft(
        sourceText: safeSource,
        polishedText: safePolished,
        tone: .technical,
        targetLocale: nil,
        provider: .openai,
        model: "m",
        sourceAppBundleID: nil,
        sourceAppName: nil
    )
    _ = try await AdoptPolish(records: records).execute(draft)
    expect(try await records.search("ftsnonleak9876543210", limit: 10).isEmpty, "plaintext secret never appears in FTS5 search")
    expect(try await records.search("rotate", limit: 10).count == 1, "non-secret words remain searchable in FTS5")
}

private func slowLoopDisabledPersistsNotStarted() async throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("refine-tests-\(UUID().uuidString)", isDirectory: true)
    let databaseURL = directory.appendingPathComponent("refine.sqlite")
    let manager = try DatabaseManager(databaseURL: databaseURL)
    defer { try? FileManager.default.removeItem(at: directory) }

    let records = GRDBPolishRecordRepository(pool: manager.pool)
    let draft = PolishRecord.pendingDraft(
        sourceText: "raw draft",
        polishedText: "polished draft",
        tone: .casual,
        targetLocale: nil,
        provider: .ollama,
        model: "qwen2.5:1.5b",
        sourceAppBundleID: nil,
        sourceAppName: nil
    )
    let adopted = try await AdoptPolish(records: records).execute(
        draft,
        at: "2026-12-01T10:00:00Z",
        startExtraction: false
    )
    expect(adopted.adoptionState == AdoptionState.adopted, "adopted state persisted")
    expect(adopted.extractionState == ExtractionState.notStarted, "disabled slow loop persists not_started")
    expect(adopted.provider == ProviderPresetID.ollama.rawValue, "local preset rawValue persisted")

    try await records.failStaleExtractions(
        olderThan: "2099-01-01T00:00:00Z",
        at: "2026-12-01T11:00:00Z"
    )
    let reloaded = try await records.record(id: adopted.id)
    expect(reloaded?.extractionState == ExtractionState.notStarted, "stale sweep leaves not_started untouched")
}

private func v5CustomPolishStylesAndSnapshots() async throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("refine-tests-\(UUID().uuidString)", isDirectory: true)
    let databaseURL = directory.appendingPathComponent("refine.sqlite")
    defer { try? FileManager.default.removeItem(at: directory) }

    // 1. Open at v4 and insert a legacy record via SQL, then reopen at latest (v5) and verify zero data loss.
    do {
        let v4Manager = try DatabaseManager(databaseURL: databaseURL, targetMigration: "v4")
        let legacyID = UUID().uuidString.lowercased()
        try await v4Manager.pool.write { db in
            try db.execute(
                sql: """
                INSERT INTO polish_records
                (id, source_text, polished_text, tone, provider, model, prompt_version, adoption_state, adopted_at, extraction_state, created_at, updated_at, deleted_at)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL)
                """,
                arguments: [
                    legacyID,
                    "legacy raw",
                    "legacy polished",
                    "casual",
                    "openai",
                    "gpt-4o-mini",
                    "fast-loop-v4",
                    AdoptionState.adopted,
                    "2026-12-01T08:00:00Z",
                    ExtractionState.succeeded,
                    "2026-12-01T08:00:00Z",
                    "2026-12-01T08:00:00Z",
                ]
            )
        }
    }

    let manager = try DatabaseManager(databaseURL: databaseURL)
    let records = GRDBPolishRecordRepository(pool: manager.pool)
    let styleRepo = GRDBPolishStyleRepository(pool: manager.pool)

    // Verify Sync-Ready schema invariants on v5 tables
    let tableCheck = try await manager.pool.read { db -> (Bool, Bool) in
        let ddlStyles = try String.fetchOne(db, sql: "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'polish_styles'") ?? ""
        let ddlOrder = try String.fetchOne(db, sql: "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'polish_style_order'") ?? ""
        let combined = (ddlStyles + "\n" + ddlOrder).uppercased()
        let hasForbidden = combined.contains("WITHOUT ROWID") || combined.contains("FOREIGN KEY") || combined.contains("CHECK") || combined.contains("UNIQUE")
        let styleCols = try String.fetchAll(db, sql: "PRAGMA table_info(polish_styles)").map { $0 }
        let hasReserved = ddlStyles.contains("ck_system_fields") && ddlStyles.contains("deleted_at")
            && ddlOrder.contains("ck_system_fields") && ddlOrder.contains("deleted_at")
        _ = styleCols
        return (!hasForbidden, hasReserved)
    }
    expect(tableCheck.0 && tableCheck.1, "v5 tables satisfy Sync-Ready schema invariants")

    // Legacy v4 record remains readable with nil style_id/style_name_snapshot
    let legacyLoaded = try await records.recent(limit: 10)
    expect(legacyLoaded.count == 1 && legacyLoaded.first?.tone == "casual" && legacyLoaded.first?.styleID == nil, "v4 legacy record readable after v5 upgrade")

    // 2. Create custom styles under quota policy (maxCustomStyles = 2), test cap enforcement & downgrade safety
    let policy2 = StyleQuotaPolicy(maxCustomStyles: 2, quickCandidateLimit: 3)
    let style1 = PolishStyle.newCustom(name: "客户婉拒", summary: "礼貌拒绝", instruction: "Decline politely", targetLocale: "en-US")
    let style2 = PolishStyle.newCustom(name: "极简总结", instruction: "Summarize briefly")
    let style3 = PolishStyle.newCustom(name: "第三条超额", instruction: "Extra")
    _ = try await styleRepo.upsertCustomStyle(style1, quotaPolicy: policy2)
    _ = try await styleRepo.upsertCustomStyle(style2, quotaPolicy: policy2)
    do {
        _ = try await styleRepo.upsertCustomStyle(style3, quotaPolicy: policy2)
        expect(false, "3rd custom style must fail under cap=2")
    } catch let error as StyleValidationError {
        expect(error == .quotaExceeded(current: 2, limit: 2), "quotaExceeded(2, 2)")
    }

    // Downgrade safety: existing 2 styles still editable & usable even if policy cap lowers to 1
    let policy1 = StyleQuotaPolicy(maxCustomStyles: 1, quickCandidateLimit: 3)
    var updatedStyle1 = style1
    updatedStyle1.name = "温和拒绝"
    _ = try await styleRepo.upsertCustomStyle(updatedStyle1, quotaPolicy: policy1)

    // 3. Reorder style1 into Top 3, persist across reopen
    let newOrder = [PolishStyleID.casual, style1.id, PolishStyleID.technical, PolishStyleID.formal, style2.id]
    try await styleRepo.saveOrder(newOrder, at: Timestamp.string())

    let reopened = try DatabaseManager(databaseURL: databaseURL)
    let reopenedRepo = GRDBPolishStyleRepository(pool: reopened.pool)
    let catalog = StyleOrderResolver.resolve(
        customStyles: try await reopenedRepo.fetchActiveCustomStyles(),
        orderEntries: try await reopenedRepo.fetchOrderEntries(),
        policy: .localDefault
    )
    expect(catalog.quickStyleIDs == [PolishStyleID.casual, style1.id, PolishStyleID.technical], "order persisted across reopen")

    // 4. Adopt style1 ("温和拒绝") then soft-delete style1 -> snapshot survives & slot 3 backfills
    let adoptedDraft = PolishRecord.pendingDraft(
        sourceText: "Can we push the release?",
        polishedText: "Let us defer the release to Friday.",
        style: updatedStyle1,
        targetLocale: nil,
        provider: .openai,
        model: "gpt-4o-mini",
        sourceAppBundleID: "com.apple.Mail",
        sourceAppName: "Mail"
    )
    let adopted = try await AdoptPolish(records: records).execute(adoptedDraft, startExtraction: false)
    try await reopenedRepo.softDeleteCustomStyle(id: style1.id, at: Timestamp.string())

    let fetchedAdopted = try await records.record(id: adopted.id)
    expect(fetchedAdopted?.styleID == style1.id, "style_id persisted")
    expect(fetchedAdopted?.styleNameSnapshot == "温和拒绝", "style_name_snapshot retained after soft delete")

    let afterDeleteCatalog = StyleOrderResolver.resolve(
        customStyles: try await reopenedRepo.fetchActiveCustomStyles(),
        orderEntries: try await reopenedRepo.fetchOrderEntries(),
        policy: .localDefault
    )
    expect(afterDeleteCatalog.quickStyleIDs == [PolishStyleID.casual, PolishStyleID.technical, PolishStyleID.formal], "delete backfilled slot 3 from rank 4")
}

private func v6UserVoiceProfileAndPositiveSampling() async throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("refine-tests-\(UUID().uuidString)", isDirectory: true)
    let databaseURL = directory.appendingPathComponent("refine.sqlite")
    defer { try? FileManager.default.removeItem(at: directory) }

    // 1. Migrate from v5 -> v6 and check Sync-Ready invariants
    _ = try DatabaseManager(databaseURL: databaseURL, targetMigration: "v5")
    let manager = try DatabaseManager(databaseURL: databaseURL)

    let schemaOK = try await manager.pool.read { db -> Bool in
        let ddlProfiles = try String.fetchOne(db, sql: "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'user_voice_profiles'") ?? ""
        let ddlTraits = try String.fetchOne(db, sql: "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'user_voice_traits'") ?? ""
        let combined = (ddlProfiles + "\n" + ddlTraits).uppercased()
        let hasForbidden = combined.contains("WITHOUT ROWID") || combined.contains("FOREIGN KEY") || combined.contains("CHECK") || combined.contains("UNIQUE")
        let hasReserved = ddlProfiles.contains("deleted_at") && ddlProfiles.contains("ck_system_fields")
            && ddlTraits.contains("deleted_at") && ddlTraits.contains("ck_system_fields")
        return !hasForbidden && hasReserved
    }
    expect(schemaOK, "v6 tables satisfy Sync-Ready invariants")

    // 2. Insert adopted + discarded records and phrasing vs term/tone/glossary knowledge points
    let records = GRDBPolishRecordRepository(pool: manager.pool)
    let knowledge = GRDBKnowledgePointRepository(pool: manager.pool)
    let voiceRepo = GRDBUserVoiceProfileRepository(pool: manager.pool)

    let adoptedRecord = PolishRecord.pendingDraft(
        sourceText: "RAW_ERROR_THERE_HAVE_A_BUG",
        polishedText: "There is a regression in PROJ-12.",
        tone: .technical,
        targetLocale: nil,
        provider: .openai,
        model: "gpt-4o-mini",
        sourceAppBundleID: "com.example",
        sourceAppName: "Example"
    )
    let storedAdopted = try await records.insertAdopted(adoptedRecord, at: "2026-12-01T10:00:00Z", startExtraction: false)

    let pendingRecord = PolishRecord.pendingDraft(
        sourceText: "RAW_PENDING_TEXT",
        polishedText: "SHOULD_NOT_APPEAR_PENDING",
        tone: .casual,
        targetLocale: nil,
        provider: .openai,
        model: "gpt-4o-mini",
        sourceAppBundleID: nil,
        sourceAppName: nil
    )
    try await records.insert(pendingRecord)

    try await knowledge.insert([
        KnowledgePoint(
            id: UUID().uuidString.lowercased(),
            polishRecordID: storedAdopted.id,
            kind: "phrasing",
            title: "There have grammar fix",
            sourceSpan: "there have",
            preferredText: "there is",
            rationale: "Grammar fix",
            confidence: 0.95,
            schemaVersion: "1",
            extractorProvider: "openai",
            extractorModel: "gpt-4o",
            createdAt: "2026-12-01T10:00:00Z",
            updatedAt: "2026-12-01T10:00:00Z",
            deletedAt: nil
        ),
        KnowledgePoint(
            id: UUID().uuidString.lowercased(),
            polishRecordID: storedAdopted.id,
            kind: "term",
            title: "SLO",
            sourceSpan: nil,
            preferredText: "SLO",
            rationale: "Keep team abbreviation",
            confidence: 0.9,
            schemaVersion: "1",
            extractorProvider: "openai",
            extractorModel: "gpt-4o",
            createdAt: "2026-12-01T10:00:00Z",
            updatedAt: "2026-12-01T10:00:00Z",
            deletedAt: nil
        ),
    ])

    let bundle = try await voiceRepo.adoptedSynthesisSamples(limit: 20)
    expect(bundle.totalAdoptedCount == 1, "only 1 adopted record counted")
    expect(bundle.samples.count == 1 && bundle.samples[0].polishedText == "There is a regression in PROJ-12.", "adopted sample reads only polished_text")
    expect(bundle.positiveKnowledge.count == 1 && bundle.positiveKnowledge[0].kind == "term", "positive knowledge excludes phrasing grammar fixes")
}

private func v6UserVoiceProfileMuteAntiResurrectionAndReset() async throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("refine-tests-\(UUID().uuidString)", isDirectory: true)
    let databaseURL = directory.appendingPathComponent("refine.sqlite")
    defer { try? FileManager.default.removeItem(at: directory) }

    let manager = try DatabaseManager(databaseURL: databaseURL)
    let records = GRDBPolishRecordRepository(pool: manager.pool)
    let voiceRepo = GRDBUserVoiceProfileRepository(pool: manager.pool)

    // Seed 1 adopted record & 1 completed knowledge point to verify reset never deletes them
    let adopted = try await records.insertAdopted(
        PolishRecord.pendingDraft(
            sourceText: "raw source",
            polishedText: "Context first. Thanks,",
            tone: .casual,
            targetLocale: nil,
            provider: .openai,
            model: "gpt-4o-mini",
            sourceAppBundleID: "com.apple.Mail",
            sourceAppName: "Mail"
        ),
        at: "2026-12-01T10:00:00Z",
        startExtraction: true
    )
    let completed = try await records.completeExtraction(
        id: adopted.id,
        points: [
            KnowledgePoint(
                id: UUID().uuidString.lowercased(),
                polishRecordID: adopted.id,
                kind: "tone",
                title: "Brief Sign-off",
                sourceSpan: nil,
                preferredText: "Thanks,",
                rationale: "Keep sign-offs concise.",
                confidence: 0.9,
                schemaVersion: "1",
                extractorProvider: "openai",
                extractorModel: "gpt-4o",
                createdAt: "2026-12-01T10:00:00Z",
                updatedAt: "2026-12-01T10:00:00Z",
                deletedAt: nil
            ),
        ],
        at: "2026-12-01T10:00:05Z"
    )
    expect(completed, "seeded completed extraction")

    let t0 = "2026-12-01T10:05:00Z"
    let initial = try await voiceRepo.loadSnapshot(now: t0)
    let keyA = VoiceTraitKeyNormalizer.normalize(category: .registerStance, title: "Direct", guidance: "Stay direct.")
    let keyB = VoiceTraitKeyNormalizer.normalize(category: .stylisticPreference, title: "Sign-off", guidance: "End with Thanks,")

    let traitA = UserVoiceTrait(
        profileID: initial.profile.id,
        category: .registerStance,
        traitKey: keyA,
        title: "Direct",
        guidance: "Stay direct.",
        evidenceCount: 5,
        confidence: 0.9,
        createdAt: t0,
        updatedAt: t0
    )
    let traitB = UserVoiceTrait(
        profileID: initial.profile.id,
        category: .stylisticPreference,
        traitKey: keyB,
        title: "Sign-off",
        guidance: "End with Thanks,",
        evidenceCount: 4,
        confidence: 0.85,
        createdAt: t0,
        updatedAt: t0
    )
    var nextProfile = initial.profile
    nextProfile.summaryText = VoiceProfileSummaryBuilder.build(traits: [traitA, traitB])
    nextProfile.lastSynthesizedRecordCount = 1
    nextProfile.lastSynthesizedAt = t0
    let saved = try await voiceRepo.saveSynthesisResult(profile: nextProfile, traits: [traitA, traitB], at: t0)
    expect(saved.activeTraits.count == 2 && saved.profile.summaryText.contains("End with Thanks,"), "saved 2 active traits")

    // Mute traitB -> atomic summary update excludes traitB
    let afterMuteSummary = VoiceProfileSummaryBuilder.build(traits: [traitA])
    let mutedSnap = try await voiceRepo.updateTraitState(
        traitID: traitB.id,
        state: .muted,
        summaryText: afterMuteSummary,
        at: "2026-12-01T10:06:00Z"
    )
    expect(mutedSnap.mutedTraits.map(\.id) == [traitB.id], "traitB muted")
    expect(!mutedSnap.profile.summaryText.contains("End with Thanks,"), "summary excludes muted trait")

    // Soft-delete traitA -> keyA appears in suppressedTraitKeys
    let deletedSnap = try await voiceRepo.softDeleteTrait(
        traitID: traitA.id,
        summaryText: "",
        at: "2026-12-01T10:07:00Z"
    )
    expect(deletedSnap.suppressedTraitKeys.contains(keyA), "soft-deleted trait key suppressed")
    expect(deletedSnap.activeTraits.isEmpty, "no active traits left")

    // Reopen DB and verify state persists
    let reopened = try DatabaseManager(databaseURL: databaseURL)
    let reopenedRepo = GRDBUserVoiceProfileRepository(pool: reopened.pool)
    let reopenedSnap = try await reopenedRepo.loadSnapshot(now: "2026-12-01T10:08:00Z")
    expect(reopenedSnap.profile.id == initial.profile.id, "same profile persisted")
    expect(reopenedSnap.mutedTraits.map(\.id) == [traitB.id], "muted trait persisted across reopen")
    expect(reopenedSnap.suppressedTraitKeys.contains(keyA), "suppressed key persisted across reopen")

    // Reset profile -> new profile generation, traits empty, history & knowledge 100% preserved
    let resetSnap = try await reopenedRepo.resetProfile(at: "2026-12-01T10:09:00Z")
    expect(resetSnap.profile.id != initial.profile.id, "reset creates new profile generation")
    expect(resetSnap.traits.isEmpty && resetSnap.suppressedTraitKeys.isEmpty && resetSnap.profile.summaryText.isEmpty, "reset clears traits and summary")
    expect(resetSnap.profile.lastSynthesizedRecordCount == 1, "reset anchors watermark at current adopted count")

    let remainingHistory = try await GRDBPolishRecordRepository(pool: reopened.pool).recent(limit: 10)
    let remainingArchive = try await GRDBKnowledgePointRepository(pool: reopened.pool).archivePoints()
    expect(remainingHistory.count == 1 && remainingArchive.count == 1, "reset preserves 100% of history and weakness archive")
}

private func v7UsageTelemetryAndPerformance() async throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("refine-v7-usage-\(UUID().uuidString)", isDirectory: true)
    let databaseURL = directory.appendingPathComponent("refine.sqlite")
    let manager = try DatabaseManager(databaseURL: databaseURL)
    defer { try? FileManager.default.removeItem(at: directory) }

    // 1. Verify Sync-Ready table DDL constraints (no WITHOUT ROWID, no FK, no non-PK UNIQUE, no CHECK)
    let tableSQL = try await manager.pool.read { db in
        try String.fetchOne(db, sql: "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'llm_usage_events'")
    } ?? ""
    let upperSQL = tableSQL.uppercased()
    expect(!tableSQL.isEmpty, "llm_usage_events table exists")
    expect(!upperSQL.contains("WITHOUT ROWID"), "llm_usage_events has no WITHOUT ROWID")
    expect(!upperSQL.contains("FOREIGN KEY"), "llm_usage_events has no FOREIGN KEY")
    expect(!upperSQL.contains("UNIQUE"), "llm_usage_events has no non-PK UNIQUE")
    expect(!upperSQL.contains("CHECK"), "llm_usage_events has no CHECK")

    let indexCount = try await manager.pool.read { db in
        try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM sqlite_master WHERE type = 'index' AND tbl_name = 'llm_usage_events' AND sql IS NOT NULL")
    } ?? 0
    expect(indexCount >= 6, "llm_usage_events has at least 6 plain indexes (plus v15 composite index)")

    // 2. Repository CRUD: insert, attachPolishRecord, fetchByPolishRecordID, softDelete
    let repo = GRDBUsageEventRepository(pool: manager.pool)
    let fastEvent = LLMUsageEvent(
        id: UUID().uuidString.lowercased(),
        requestID: UUID().uuidString.lowercased(),
        polishRecordID: nil,
        loopType: .fast,
        provider: "openai",
        model: "gpt-4o-mini",
        styleID: PolishStyleID.technical,
        outcome: .succeeded,
        ttftMs: 140,
        durationMs: 620,
        promptTokens: 120,
        completionTokens: 40,
        cachedTokens: 20,
        usageSource: .providerReported,
        createdAt: "2026-12-03T10:00:00Z"
    )
    try await repo.insert(fastEvent)
    try await repo.attachPolishRecord(eventID: fastEvent.id, polishRecordID: "rec-123", at: "2026-12-03T10:00:02Z")

    let linked = try await repo.fetchByPolishRecordID("rec-123")
    expect(linked.count == 1 && linked[0].polishRecordID == "rec-123", "attachPolishRecord links event to polish_record_id")

    try await repo.softDelete(id: fastEvent.id, at: "2026-12-03T10:01:00Z")
    let afterSoftDelete = try await repo.fetchEvents(since: nil, until: nil, includeDeleted: false)
    let includingDeleted = try await repo.fetchEvents(since: nil, until: nil, includeDeleted: true)
    expect(afterSoftDelete.isEmpty && includingDeleted.count == 1, "softDelete excludes event from default reads")

    // 3. Scale check: 10,000 events fetch + UsageAggregator summary/breakdowns < 500ms
    let baseDate = Date(timeIntervalSince1970: 1_764_700_000)
    try await manager.pool.write { db in
        for i in 0..<10_000 {
            let id = UUID().uuidString.lowercased()
            let ts = Timestamp.string(for: baseDate.addingTimeInterval(Double(i)))
            try db.execute(
                sql: """
                    INSERT INTO llm_usage_events (
                        id, request_id, polish_record_id, loop_type, provider, model, style_id,
                        outcome, ttft_ms, duration_ms, prompt_tokens, completion_tokens, total_tokens,
                        usage_source, billing_mode, idempotency_key, created_at, updated_at
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                arguments: [
                    id, id, i % 2 == 0 ? "rec-\(i)" : nil, i % 3 == 0 ? "slow" : "fast",
                    "openai", "gpt-4o-mini", PolishStyleID.technical,
                    "succeeded", 150, 500, 100, 50, 150,
                    "provider_reported", "byok", id, ts, ts,
                ]
            )
        }
    }

    let benchStart = Date()
    let all10k = try await repo.fetchEvents(since: nil, until: nil, includeDeleted: false)
    let summary = UsageAggregator.summarize(all10k)
    let modelRows = UsageAggregator.breakdownByModel(all10k)
    let loopRows = UsageAggregator.breakdownByLoopType(all10k)
    let styleRows = UsageAggregator.breakdownByStyle(all10k)
    let elapsedMs = Date().timeIntervalSince(benchStart) * 1000
    expect(all10k.count == 10_000 && summary.totalEvents == 10_000, "10,000 events fetched and summarized")
    expect(!modelRows.isEmpty && !loopRows.isEmpty && !styleRows.isEmpty, "breakdowns non-empty")
    expect(elapsedMs < 500, "10k fetch + aggregation took \(Int(elapsedMs))ms (< 500ms)")
}

private func v8BilingualKnowledgeAndAdvancedSearch() async throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("refine-tests-v8-\(UUID().uuidString)", isDirectory: true)
    let databaseURL = directory.appendingPathComponent("refine.sqlite")
    let manager = try DatabaseManager(databaseURL: databaseURL)
    defer { try? FileManager.default.removeItem(at: directory) }

    let records = GRDBPolishRecordRepository(pool: manager.pool)
    let knowledge = GRDBKnowledgePointRepository(pool: manager.pool)

    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let now = Timestamp.date(from: "2026-12-04T12:00:00Z")!

    let rec1 = PolishRecord.pendingDraft(
        sourceText: "we need sync on schedule soon",
        polishedText: "Let's align on the timeline soon.",
        tone: .casual,
        targetLocale: nil,
        provider: .openai,
        model: "gpt-4o-mini",
        sourceAppBundleID: "com.tinyspeck.slackmacgap",
        sourceAppName: "Slack"
    )
    let adopted1 = try await records.insertAdopted(rec1, at: "2026-12-04T10:00:00Z")

    let rec2 = PolishRecord.pendingDraft(
        sourceText: "please check the latency issue",
        polishedText: "Could you investigate the p95 latency regression?",
        tone: .technical,
        targetLocale: nil,
        provider: .anthropic,
        model: "claude-3-5-sonnet",
        sourceAppBundleID: "com.apple.mail",
        sourceAppName: "Mail"
    )
    let adopted2 = try await records.insertAdopted(rec2, at: "2026-12-01T10:00:00Z")

    let kp1 = KnowledgePoint(
        id: UUID().uuidString.lowercased(),
        polishRecordID: adopted1.id,
        kind: "phrasing",
        title: "Align on timeline",
        titleZh: "对齐时间线",
        sourceSpan: "sync on schedule",
        preferredText: "align on the timeline",
        preferredZh: "就时间线达成一致",
        rationale: "More idiomatic in team updates.",
        rationaleZh: "在团队进度沟通中更地道自然。",
        confidence: 0.92,
        schemaVersion: "1",
        extractorProvider: "openai",
        extractorModel: "gpt-4o-mini",
        createdAt: "2026-12-04T10:01:00Z",
        updatedAt: "2026-12-04T10:01:00Z",
        deletedAt: nil
    )
    let completed1 = try await records.completeExtraction(id: adopted1.id, points: [kp1], at: "2026-12-04T10:01:00Z")
    expect(completed1, "completeExtraction with bilingual fields succeeds")

    let fetched1 = try await knowledge.points(recordID: adopted1.id)
    expect(fetched1.count == 1, "fetched 1 bilingual point")
    expect(fetched1[0].titleZh == "对齐时间线", "v8 title_zh persisted")
    expect(fetched1[0].preferredZh == "就时间线达成一致", "v8 preferred_zh persisted")
    expect(fetched1[0].rationaleZh == "在团队进度沟通中更地道自然。", "v8 rationale_zh persisted")

    // Search Chinese bilingual knowledge point
    let zhHit = try await records.search(
        filter: HistorySearchFilter(query: "达成一致", scope: .knowledgePoints),
        now: now,
        calendar: calendar,
        limit: 20
    )
    expect(zhHit.map(\.id) == [adopted1.id], "Chinese knowledge point search hits record 1")

    // Search by scope sourceText only
    let srcHit = try await records.search(
        filter: HistorySearchFilter(query: "latency", scope: .sourceText),
        now: now,
        calendar: calendar,
        limit: 20
    )
    expect(srcHit.map(\.id) == [adopted2.id], "sourceText scope hits record 2")

    // Date range filter (today)
    let todayHit = try await records.search(
        filter: HistorySearchFilter(dateRange: .today),
        now: now,
        calendar: calendar,
        limit: 20
    )
    expect(todayHit.map(\.id) == [adopted1.id], "today filter excludes Dec 1 record")

    // App + knowledgeKind filter
    let comboHit = try await records.search(
        filter: HistorySearchFilter(sourceAppBundleID: "com.tinyspeck.slackmacgap", knowledgeKind: "phrasing"),
        now: now,
        calendar: calendar,
        limit: 20
    )
    expect(comboHit.map(\.id) == [adopted1.id], "app + knowledgeKind filter matches record 1")

    // Filter facets
    let facets = try await records.availableFilterFacets()
    expect(facets.apps.count == 2, "facets returns 2 apps")
    expect(facets.styles.count >= 2, "facets returns styles")

    // Manual bilingual re-extraction replacement transaction
    let replacementKP = KnowledgePoint(
        id: UUID().uuidString.lowercased(),
        polishRecordID: adopted1.id,
        kind: "phrasing",
        title: "Align on schedule",
        titleZh: "统一排期",
        sourceSpan: "sync on schedule",
        preferredText: "align on the timeline",
        preferredZh: "同步并统一时间线",
        rationale: "Clearer ownership.",
        rationaleZh: "表达更清晰专业。",
        confidence: 0.95,
        schemaVersion: "1",
        extractorProvider: "openai",
        extractorModel: "gpt-4o-mini",
        createdAt: "2026-12-04T11:00:00Z",
        updatedAt: "2026-12-04T11:00:00Z",
        deletedAt: nil
    )
    let replaced = try await records.replaceExtractedPoints(id: adopted1.id, points: [replacementKP], at: "2026-12-04T11:00:00Z")
    expect(replaced, "replaceExtractedPoints succeeds")
    let afterReplace = try await knowledge.points(recordID: adopted1.id)
    expect(afterReplace.count == 1 && afterReplace[0].titleZh == "统一排期", "replaced point visible and old point soft-deleted")

    // Soft-deleted record excluded from advanced search
    _ = try await records.hideRecord(id: adopted1.id, at: "2026-12-04T11:30:00Z")
    let afterHide = try await records.search(
        filter: HistorySearchFilter(query: "统一排期", scope: .all),
        now: now,
        calendar: calendar,
        limit: 20
    )
    expect(afterHide.isEmpty, "hidden record excluded from advanced search")
}

private func syntaxFixRecordIsSearchable() async throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("refine-syntax-fix-\(UUID().uuidString)", isDirectory: true)
    let databaseURL = directory.appendingPathComponent("refine.sqlite")
    let manager = try DatabaseManager(databaseURL: databaseURL)
    defer { try? FileManager.default.removeItem(at: directory) }

    let records = GRDBPolishRecordRepository(pool: manager.pool)
    var draft = PolishRecord.pendingDraft(
        sourceText: "syntaxfixneedle source",
        polishedText: "syntaxfixneedle fixed",
        style: PolishStyle.syntaxFix,
        targetLocale: nil,
        provider: .openai,
        model: "test-model",
        sourceAppBundleID: "com.example.host",
        sourceAppName: "Host"
    )
    draft.tone = "syntax_fix"
    draft.promptVersion = SyntaxFixPrompts.version
    draft.styleNameSnapshot = "语法纠错"
    let adopted = try await AdoptPolish(records: records).execute(draft, startExtraction: false)
    expect(adopted.tone == "syntax_fix", "syntax fix tone is stored")
    expect(adopted.styleID == PolishStyleID.syntaxFix, "syntax fix style id is stored")
    expect(adopted.styleNameSnapshot == "语法纠错", "syntax fix snapshot is stored")
    expect(adopted.promptVersion == SyntaxFixPrompts.version, "syntax fix prompt version is stored")
    expect(adopted.adoptionState == AdoptionState.adopted, "syntax fix adoption uses the existing state")

    let hits = try await records.search("syntaxfixneedle", limit: 10)
    expect(hits.map(\.id) == [adopted.id], "syntax fix record is searchable without a new migration")
}

private func v9KnowledgeAndVoiceConsolidation() async throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("refine-tests-\(UUID().uuidString)", isDirectory: true)
    let databaseURL = directory.appendingPathComponent("refine.sqlite")
    let manager = try DatabaseManager(databaseURL: databaseURL)
    defer { try? FileManager.default.removeItem(at: directory) }

    let concepts = GRDBKnowledgeConceptRepository(pool: manager.pool)
    let pointsRepo = GRDBKnowledgePointRepository(pool: manager.pool)
    let now = Timestamp.string()

    let c1 = KnowledgeConcept(
        id: "concept-1",
        kind: "phrasing",
        canonicalKey: "thanks",
        title: "Use concise thanks",
        titleZh: "用 thanks 替代 thank you",
        canonicalExpression: "thanks",
        source: "auto_rule",
        isPinned: false,
        createdAt: now,
        updatedAt: now
    )
    let c2 = KnowledgeConcept(
        id: "concept-2",
        kind: "phrasing",
        canonicalKey: "thanks a lot",
        title: "Use thanks a lot",
        titleZh: "使用 thanks a lot",
        canonicalExpression: "thanks a lot",
        source: "auto_rule",
        isPinned: false,
        createdAt: now,
        updatedAt: now
    )
    try await concepts.upsertConcept(c1)
    try await concepts.upsertConcept(c2)

    let p1 = KnowledgePoint(
        id: "p-1", polishRecordID: "r-1", kind: "phrasing", title: "thanks",
        sourceSpan: "thank you", preferredText: "thanks", rationale: nil, confidence: 0.9,
        schemaVersion: "2", extractorProvider: "openai", extractorModel: "m",
        createdAt: now, updatedAt: now, deletedAt: nil,
        conceptID: "concept-1", canonicalKey: "thanks", assignmentSource: "llm_matched"
    )
    let p2 = KnowledgePoint(
        id: "p-2", polishRecordID: "r-2", kind: "phrasing", title: "thanks so much",
        sourceSpan: "thank you", preferredText: "thanks so much", rationale: nil, confidence: 0.9,
        schemaVersion: "2", extractorProvider: "openai", extractorModel: "m",
        createdAt: now, updatedAt: now, deletedAt: nil,
        conceptID: "concept-2", canonicalKey: "thanks", assignmentSource: "local_normalizer"
    )
    try await pointsRepo.insert([p1, p2])

    let recalled = try await concepts.recallCandidateConcepts(forQueryText: "thank you so much", limit: 5)
    expect(!recalled.isEmpty, "recalled candidate concepts")

    let merged = try await concepts.mergeConcepts(sourceConceptID: "concept-2", into: "concept-1", at: now)
    expect(merged, "mergeConcepts succeeded")
    let active = try await concepts.allActiveConcepts()
    expect(active.map(\.id) == ["concept-1"], "only target concept remains active")

    let stored = try await pointsRepo.archivePoints()
    expect(stored.allSatisfy { $0.conceptID == "concept-1" && $0.assignmentSource == "user_manual" }, "points reassigned and marked user_manual")

    let ungrouped = try await pointsRepo.ungroupedOrSingletonPoints(includeAll: true)
    expect(ungrouped.isEmpty, "user_manual points excluded from automatic re-org")
}

private func v10TranslationHistoryAndCorpusVault() async throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("refine-v10-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let dbURL = tempDir.appendingPathComponent("refine.sqlite")
    let db = try DatabaseManager(databaseURL: dbURL)

    // 1. Verify Sync-Ready table constraints (no WITHOUT ROWID, no non-PK UNIQUE, no FK, no CHECK)
    try await db.pool.read { conn in
        for table in ["translation_records", "saved_expressions"] {
            let ddl = try String.fetchOne(
                conn,
                sql: "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = ?",
                arguments: [table]
            ) ?? ""
            expect(!ddl.uppercased().contains("WITHOUT ROWID"), "\(table) must not use WITHOUT ROWID")
            expect(!ddl.uppercased().contains("FOREIGN KEY"), "\(table) must not declare FOREIGN KEY")
            expect(!ddl.uppercased().contains("CHECK"), "\(table) must not declare CHECK")
            let indexSQLs = try String.fetchAll(
                conn,
                sql: "SELECT sql FROM sqlite_master WHERE type = 'index' AND tbl_name = ? AND sql IS NOT NULL",
                arguments: [table]
            )
            for idxSQL in indexSQLs {
                expect(!idxSQL.uppercased().contains("UNIQUE"), "\(table) must not have non-PK UNIQUE index")
            }
        }
    }

    let transRepo = GRDBTranslationRecordRepository(pool: db.pool)
    let exprRepo = GRDBSavedExpressionRepository(pool: db.pool)
    let now1 = "2026-12-12T10:00:00Z"
    let now2 = "2026-12-12T10:05:00Z"

    // 2. Insert translation records & verify FTS5 + lookupCount + soft-delete/restore
    let tr1 = TranslationRecord(
        id: "tr-1",
        queryText: "idempotent",
        normalizedQuery: QueryNormalizer.normalize("idempotent"),
        inputMode: .wordOrPhrase,
        sourceLocale: "en",
        targetLocale: "zh-Hans",
        translatedText: "adj. 幂等的",
        structuredItems: [TranslationExpressionItem(expression: "idempotent API", explanation: "幂等接口", example: nil)],
        sourceAppBundleID: "com.apple.Safari",
        sourceAppName: "Safari",
        createdAt: now1,
        updatedAt: now1
    )
    let tr2 = TranslationRecord(
        id: "tr-2",
        queryText: "Idempotent.",
        normalizedQuery: QueryNormalizer.normalize("Idempotent."),
        inputMode: .wordOrPhrase,
        sourceLocale: "en",
        targetLocale: "zh-Hans",
        translatedText: "adj. 幂等的（重复执行结果一致）",
        sourceAppBundleID: "com.tinyspeck.slackmacgap",
        sourceAppName: "Slack",
        createdAt: now2,
        updatedAt: now2
    )
    let longParagraph = String(repeating: "This is a very long technical paragraph about distributed consensus. ", count: 2)
    let trLong1 = TranslationRecord(
        id: "tr-long-1",
        queryText: longParagraph,
        normalizedQuery: QueryNormalizer.normalize(longParagraph),
        inputMode: .sentenceOrParagraph,
        sourceLocale: "en",
        targetLocale: "zh-Hans",
        translatedText: "分布式共识长段落。",
        createdAt: now1,
        updatedAt: now1
    )
    let trLong2 = TranslationRecord(
        id: "tr-long-2",
        queryText: longParagraph,
        normalizedQuery: QueryNormalizer.normalize(longParagraph),
        inputMode: .sentenceOrParagraph,
        sourceLocale: "en",
        targetLocale: "zh-Hans",
        translatedText: "分布式共识长段落。",
        createdAt: now2,
        updatedAt: now2
    )
    try await transRepo.insert(tr1)
    try await transRepo.insert(tr2)
    try await transRepo.insert(trLong1)
    try await transRepo.insert(trLong2)

    let countIdempotent = try await transRepo.lookupCount(forNormalizedQuery: "idempotent")
    expect(countIdempotent == 2, "idempotent lookupCount is 2")

    let signals = try await transRepo.highFrequencySignals(minCount: 2, limit: 10)
    expect(signals.count == 1 && signals[0].normalizedQuery == "idempotent", "only short idempotent triggers blind-spot signal; >60 char paragraph excluded")

    let ftsHits = try await transRepo.search("幂等", limit: 10)
    expect(ftsHits.count == 2, "FTS5 matches 2 records")
    let specialHits = try await transRepo.search("Idempotent.", limit: 10)
    expect(!specialHits.isEmpty, "FTS5 safely escapes punctuation")

    // Soft-delete tr-2 -> drops from FTS5 and blind-spot count drops to 1
    try await transRepo.softDelete(id: "tr-2", at: "2026-12-12T10:10:00Z")
    let afterHideCount = try await transRepo.lookupCount(forNormalizedQuery: "idempotent")
    expect(afterHideCount == 1, "soft-deleted record excluded from lookupCount")
    let afterHideSignals = try await transRepo.highFrequencySignals(minCount: 2, limit: 10)
    expect(afterHideSignals.isEmpty, "soft-deleted record drops blind spot below threshold")
    let afterHideSearch = try await transRepo.search("幂等", limit: 10)
    expect(afterHideSearch.count == 1, "soft-deleted record removed from FTS5")
    let hiddenTrans = try await transRepo.hidden(limit: 10)
    expect(hiddenTrans.map(\.id) == ["tr-2"], "hidden() returns tr-2")

    try await transRepo.restore(id: "tr-2", at: "2026-12-12T10:11:00Z")
    let afterRestoreCount = try await transRepo.lookupCount(forNormalizedQuery: "idempotent")
    expect(afterRestoreCount == 2, "restored record increments lookupCount back to 2")

    // 3. SavedExpression idempotent saveOrUpdate, FTS5, and soft-delete/restore
    let e1 = SavedExpression(
        id: "expr-1",
        translationRecordID: "tr-1",
        kind: .vocabulary,
        expressionText: "idempotent",
        normalizedText: "idempotent",
        meaningOrTranslation: "幂等的",
        examples: ["Make retries idempotent."],
        sourceContext: "Initial context",
        sourceAppName: "Safari",
        lookupCountSnapshot: 1,
        createdAt: now1,
        updatedAt: now1
    )
    let saved1 = try await exprRepo.saveOrUpdate(e1)
    expect(saved1.id == "expr-1", "first save inserts expr-1")

    let e2 = SavedExpression(
        id: "expr-2-dup",
        translationRecordID: "tr-2",
        kind: .vocabulary,
        expressionText: "Idempotent.",
        normalizedText: "idempotent",
        meaningOrTranslation: "adj. 幂等的（重复执行结果一致）",
        examples: ["Idempotent API design"],
        sourceContext: "Updated Slack context",
        sourceAppName: "Slack",
        lookupCountSnapshot: 2,
        createdAt: now2,
        updatedAt: now2
    )
    let saved2 = try await exprRepo.saveOrUpdate(e2)
    expect(saved2.id == "expr-1", "duplicate normalizedText + kind updates existing row instead of inserting")
    expect(saved2.lookupCountSnapshot == 2, "lookupCountSnapshot bumped to 2")
    expect(saved2.sourceContext == "Updated Slack context", "sourceContext updated")

    let allExprs = try await exprRepo.list(kindFilter: nil, limit: 20)
    expect(allExprs.count == 1, "only 1 active saved expression exists")
    let exprSearch = try await exprRepo.search("Slack", kindFilter: .vocabulary, limit: 10)
    expect(exprSearch.count == 1, "saved_expressions_fts finds updated context")

    try await exprRepo.softDelete(id: "expr-1", at: "2026-12-12T10:12:00Z")
    expect(try await exprRepo.list(kindFilter: nil, limit: 20).isEmpty, "soft-deleted expression excluded from list")
    expect(try await !exprRepo.isSaved(normalizedText: "idempotent", kind: .vocabulary), "soft-deleted expression reports not saved")
    expect(try await exprRepo.hidden(limit: 10).map(\.id) == ["expr-1"], "hidden() returns expr-1")
    try await exprRepo.restore(id: "expr-1", at: "2026-12-12T10:13:00Z")
    expect(try await exprRepo.isSaved(normalizedText: "idempotent", kind: .vocabulary), "restored expression reports saved")
}

private func v11WeaknessArchiveAndMicroLearning() async throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("refine-v11-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let dbURL = tempDir.appendingPathComponent("refine.sqlite")
    _ = try DatabaseManager(databaseURL: dbURL, targetMigration: "v10_translation_history_and_corpus_vault")
    let db = try DatabaseManager(databaseURL: dbURL)

    try await db.pool.read { conn in
        let columns = try Row.fetchAll(conn, sql: "PRAGMA table_info(knowledge_points)")
        let names = Set(columns.compactMap { $0["name"] as String? })
        expect(names.contains("error_category"), "v11 adds error_category")
        expect(names.contains("pattern_key"), "v11 adds pattern_key")
        expect(names.contains("pattern_title"), "v11 adds pattern_title")
        expect(names.contains("micro_tip"), "v11 adds micro_tip")

        let ddl = try String.fetchOne(conn, sql: "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'knowledge_points'") ?? ""
        expect(!ddl.uppercased().contains("WITHOUT ROWID"), "knowledge_points stays without WITHOUT ROWID")
        expect(!ddl.uppercased().contains("FOREIGN KEY"), "knowledge_points has no FOREIGN KEY")
        expect(!ddl.uppercased().contains("CHECK"), "knowledge_points has no CHECK")

        let indexes = try String.fetchAll(
            conn,
            sql: "SELECT sql FROM sqlite_master WHERE type = 'index' AND tbl_name = 'knowledge_points' AND sql IS NOT NULL"
        )
        expect(indexes.contains(where: { $0.contains("knowledge_points_error_category_idx") }), "error_category ordinary index exists")
        expect(indexes.contains(where: { $0.contains("knowledge_points_pattern_key_idx") }), "pattern_key ordinary index exists")
        for idx in indexes {
            expect(!idx.uppercased().contains("UNIQUE"), "knowledge_points indexes stay non-unique")
        }
    }

    let records = GRDBPolishRecordRepository(pool: db.pool)
    let knowledge = GRDBKnowledgePointRepository(pool: db.pool)
    let voiceRepo = GRDBUserVoiceProfileRepository(pool: db.pool)

    let adopted = try await records.insertAdopted(
        PolishRecord.pendingDraft(
            sourceText: "Please discuss about the timeline.",
            polishedText: "Please discuss the timeline.",
            tone: .technical,
            targetLocale: nil,
            provider: .openai,
            model: "gpt-test",
            sourceAppBundleID: "com.tinyspeck.slackmacgap",
            sourceAppName: "Slack"
        ),
        at: "2026-12-12T10:00:00Z",
        startExtraction: false
    )
    let point = KnowledgePoint(
        id: "kp-v11-1",
        polishRecordID: adopted.id,
        kind: "phrasing",
        title: "Discuss",
        sourceSpan: "discuss about",
        preferredText: "discuss",
        rationale: "No about",
        rationaleZh: "discuss 后不加 about",
        confidence: 0.9,
        schemaVersion: "2",
        extractorProvider: "openai",
        extractorModel: "gpt-test",
        createdAt: "2026-12-12T10:00:00Z",
        updatedAt: "2026-12-12T10:00:00Z",
        deletedAt: nil,
        errorCategory: "preposition",
        patternKey: "discuss-without-about",
        patternTitle: "discuss 后不加 about",
        microTip: "discuss + 宾语"
    )
    try await knowledge.insert([point])
    let stored = try await knowledge.points(recordID: adopted.id)
    expect(stored.first?.errorCategory == "preposition", "errorCategory round-trips")
    expect(stored.first?.patternKey == "discuss-without-about", "patternKey round-trips")
    expect(stored.first?.patternTitle == "discuss 后不加 about", "patternTitle round-trips")
    expect(stored.first?.microTip == "discuss + 宾语", "microTip round-trips")

    let entries = try await knowledge.fetchKnowledgeArchiveEntries()
    expect(entries.map(\.point.id) == ["kp-v11-1"], "archive join returns live adopted point")
    expect(entries.first?.sourceAppName == "Slack", "archive join includes source app")

    _ = try await records.hideRecord(id: adopted.id, at: "2026-12-12T10:05:00Z")
    expect(try await knowledge.fetchKnowledgeArchiveEntries().isEmpty, "hidden record leaves archive join")
    _ = try await records.restoreRecord(id: adopted.id, at: "2026-12-12T10:06:00Z")
    expect(try await knowledge.fetchKnowledgeArchiveEntries().map(\.point.id) == ["kp-v11-1"], "restore returns archive join row")

    _ = try await knowledge.hidePoint(id: "kp-v11-1", at: "2026-12-12T10:07:00Z")
    expect(try await knowledge.fetchKnowledgeArchiveEntries().isEmpty, "hidden point leaves archive join")
    _ = try await knowledge.restorePoint(id: "kp-v11-1", at: "2026-12-12T10:08:00Z")
    expect(try await knowledge.fetchKnowledgeArchiveEntries().count == 1, "restored point returns to archive join")

    let termPositive = KnowledgePoint(
        id: "kp-v11-term",
        polishRecordID: adopted.id,
        kind: "term",
        title: "SLO",
        sourceSpan: "SLO",
        preferredText: "SLO",
        rationale: "Keep abbreviation",
        confidence: 0.9,
        schemaVersion: "2",
        extractorProvider: "openai",
        extractorModel: "gpt-test",
        createdAt: "2026-12-12T10:00:00Z",
        updatedAt: "2026-12-12T10:00:00Z",
        deletedAt: nil
    )
    let termError = KnowledgePoint(
        id: "kp-v11-term-error",
        polishRecordID: adopted.id,
        kind: "term",
        title: "Discuss term",
        sourceSpan: "discuss about",
        preferredText: "discuss",
        rationale: "Correction",
        confidence: 0.9,
        schemaVersion: "2",
        extractorProvider: "openai",
        extractorModel: "gpt-test",
        createdAt: "2026-12-12T10:00:00Z",
        updatedAt: "2026-12-12T10:00:00Z",
        deletedAt: nil,
        errorCategory: "tech_terminology"
    )
    try await knowledge.insert([termPositive, termError])
    let samples = try await voiceRepo.adoptedSynthesisSamples(limit: 20)
    expect(samples.positiveKnowledge.contains(where: { $0.title == "SLO" }), "empty-category term remains a voice sample")
    expect(!samples.positiveKnowledge.contains(where: { $0.preferredText == "discuss" && $0.kind == "term" }), "error-category term stays out of voice samples")

    let beforeReset = try await knowledge.fetchKnowledgeArchiveEntries()
    _ = try await voiceRepo.resetProfile(at: "2026-12-12T10:09:00Z")
    let afterReset = try await knowledge.fetchKnowledgeArchiveEntries()
    expect(afterReset.map(\.point.id) == beforeReset.map(\.point.id), "profile reset leaves weakness archive rows intact")
    expect(try await records.record(id: adopted.id) != nil, "profile reset leaves polish records intact")
}

private func v12ReadWriteFSRSReview() async throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("refine-v12-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let dbURL = tempDir.appendingPathComponent("refine.sqlite")
    _ = try DatabaseManager(databaseURL: dbURL, targetMigration: "v11_weakness_archive_and_micro_learning")
    let db = try DatabaseManager(databaseURL: dbURL)

    try await db.pool.read { conn in
        for table in ["review_cards", "review_logs"] {
            let ddl = try String.fetchOne(
                conn,
                sql: "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = ?",
                arguments: [table]
            ) ?? ""
            expect(!ddl.isEmpty, "\(table) exists after v12")
            expect(!ddl.uppercased().contains("WITHOUT ROWID"), "\(table) must not use WITHOUT ROWID")
            expect(!ddl.uppercased().contains("FOREIGN KEY"), "\(table) must not declare FOREIGN KEY")
            expect(!ddl.uppercased().contains("CHECK"), "\(table) must not declare CHECK")
            let indexSQLs = try String.fetchAll(
                conn,
                sql: "SELECT sql FROM sqlite_master WHERE type = 'index' AND tbl_name = ? AND sql IS NOT NULL",
                arguments: [table]
            )
            for idxSQL in indexSQLs {
                expect(!idxSQL.uppercased().contains("UNIQUE"), "\(table) must not have non-PK UNIQUE index")
            }
        }
        let cardIndexes = try String.fetchAll(
            conn,
            sql: "SELECT name FROM sqlite_master WHERE type = 'index' AND tbl_name = 'review_cards'"
        )
        expect(cardIndexes.contains("review_cards_due_at_idx"), "due_at ordinary index exists")
        expect(cardIndexes.contains("review_cards_source_idx"), "source ordinary index exists")
    }

    let records = GRDBPolishRecordRepository(pool: db.pool)
    let knowledge = GRDBKnowledgePointRepository(pool: db.pool)
    let translations = GRDBTranslationRecordRepository(pool: db.pool)
    let expressions = GRDBSavedExpressionRepository(pool: db.pool)
    let diagnosis = GRDBReadWriteDiagnosisRepository(pool: db.pool)
    let review = GRDBReviewCardRepository(pool: db.pool)

    let adopted = try await records.insertAdopted(
        PolishRecord.pendingDraft(
            sourceText: "Please discuss about the timeline.",
            polishedText: "Please discuss the timeline.",
            tone: .technical,
            targetLocale: nil,
            provider: .openai,
            model: "gpt-test",
            sourceAppBundleID: "com.tinyspeck.slackmacgap",
            sourceAppName: "Slack"
        ),
        at: "2026-12-12T10:00:00Z",
        startExtraction: false
    )
    try await knowledge.insert([
        KnowledgePoint(
            id: "kp-v12-1",
            polishRecordID: adopted.id,
            kind: "phrasing",
            title: "discuss",
            sourceSpan: "discuss about",
            preferredText: "discuss",
            rationale: "drop about",
            confidence: 0.9,
            schemaVersion: "2",
            extractorProvider: "openai",
            extractorModel: "gpt-test",
            createdAt: "2026-12-12T10:00:00Z",
            updatedAt: "2026-12-12T10:00:00Z",
            deletedAt: nil,
            errorCategory: "preposition"
        ),
    ])
    try await translations.insert(
        TranslationRecord(
            id: "tr-v12-1",
            queryText: "mitigate",
            normalizedQuery: "mitigate",
            inputMode: .wordOrPhrase,
            targetLocale: "zh-Hans",
            translatedText: "缓解",
            sourceAppName: "Slack",
            createdAt: "2026-12-12T10:00:00Z",
            updatedAt: "2026-12-12T10:00:00Z"
        )
    )
    try await translations.insert(
        TranslationRecord(
            id: "tr-v12-2",
            queryText: "mitigate",
            normalizedQuery: "mitigate",
            inputMode: .wordOrPhrase,
            targetLocale: "zh-Hans",
            translatedText: "缓解",
            sourceAppName: "Slack",
            createdAt: "2026-12-12T10:01:00Z",
            updatedAt: "2026-12-12T10:01:00Z"
        )
    )
    _ = try await expressions.saveOrUpdate(
        SavedExpression(
            id: "expr-v12-1",
            kind: .sentence,
            expressionText: "Happy to jump on a quick call.",
            normalizedText: "happy to jump on a quick call.",
            meaningOrTranslation: "方便的话可以快速通个电话",
            sourceAppName: "Slack",
            createdAt: "2026-12-12T10:00:00Z",
            updatedAt: "2026-12-12T10:00:00Z"
        )
    )

    let inputs = try await diagnosis.fetchReadWriteDiagnosisInputs()
    expect(inputs.lookupSignals.contains(where: { $0.normalizedQuery == "mitigate" && $0.lookupCount >= 2 }), "diagnosis inputs include high-frequency lookups")
    expect(inputs.savedExpressions.contains(where: { $0.id == "expr-v12-1" }), "diagnosis inputs include unhidden saved expressions")
    expect(inputs.polishRecords.contains(where: { $0.id == adopted.id }), "diagnosis inputs include unhidden polish source text")
    expect(inputs.knowledgeEntries.contains(where: { $0.point.id == "kp-v12-1" }), "diagnosis inputs include archive join rows")

    _ = try await records.hideRecord(id: adopted.id, at: "2026-12-12T10:05:00Z")
    let hiddenInputs = try await diagnosis.fetchReadWriteDiagnosisInputs()
    expect(!hiddenInputs.polishRecords.contains(where: { $0.id == adopted.id }), "hidden polish record leaves diagnosis inputs")
    expect(hiddenInputs.knowledgeEntries.isEmpty, "hidden parent record leaves knowledge entries")
    _ = try await records.restoreRecord(id: adopted.id, at: "2026-12-12T10:06:00Z")
    let restoredInputs = try await diagnosis.fetchReadWriteDiagnosisInputs()
    expect(restoredInputs.polishRecords.contains(where: { $0.id == adopted.id }), "restore returns polish source text")

    let payload = ReviewPromptPayload(
        cardType: .spotFix,
        promptText: "Please discuss about the timeline.",
        hintZh: "介词搭配",
        answerText: "Please discuss the timeline.",
        contrastText: "Please discuss the timeline."
    )
    let first = try await review.enqueue(
        sourceKind: .knowledgePoint,
        sourceID: "kp-v12-1",
        cardType: .spotFix,
        payload: payload,
        at: "2026-12-12T11:00:00Z"
    )
    expect(!first.alreadyEnrolled, "first enqueue creates a card")
    let second = try await review.enqueue(
        sourceKind: .knowledgePoint,
        sourceID: "kp-v12-1",
        cardType: .spotFix,
        payload: payload,
        at: "2026-12-12T11:01:00Z"
    )
    expect(second.alreadyEnrolled && second.card.id == first.card.id, "duplicate enqueue keeps the same active card")

    let dueBeforeHide = try await review.dueCount(now: "2026-12-12T11:02:00Z")
    expect(dueBeforeHide == 1, "new card is immediately due")
    _ = try await records.hideRecord(id: adopted.id, at: "2026-12-12T11:03:00Z")
    expect(try await review.dueCount(now: "2026-12-12T11:04:00Z") == 0, "hidden source drops dueCount")
    expect(try await review.dueCards(now: "2026-12-12T11:04:00Z", limit: 8).isEmpty, "hidden source drops dueCards")
    let stillThere = try await review.card(id: first.card.id)
    expect(stillThere?.deletedAt == nil, "hiding a source does not change the card deleted_at")
    _ = try await records.restoreRecord(id: adopted.id, at: "2026-12-12T11:05:00Z")
    expect(try await review.dueCount(now: "2026-12-12T11:06:00Z") == 1, "restore returns the due card")

    let scheduled = try ReviewScheduler.apply(
        card: first.card,
        rating: .good,
        reviewedAt: Timestamp.date(from: "2026-12-12T11:07:00Z") ?? Date(),
        durationMs: 900,
        ratingMode: .four
    )
    try await review.commitReview(scheduled)
    let updated = try await review.card(id: first.card.id)
    let logs = try await review.logs(cardID: first.card.id)
    expect(updated?.reps == 1, "commitReview updates the card")
    expect(logs.count == 1 && logs.first?.rating == .good, "commitReview appends the review log")

    expect(try await review.removeFromPlan(cardID: first.card.id, at: "2026-12-12T11:08:00Z"), "removeFromPlan soft-deletes the card")
    expect(try await review.dueCount(now: "2026-12-12T11:09:00Z") == 0, "removed card leaves the due queue")
    expect(try await review.logs(cardID: first.card.id).count == 1, "remove keeps answer history")
    let rejoined = try await review.enqueue(
        sourceKind: .knowledgePoint,
        sourceID: "kp-v12-1",
        cardType: .spotFix,
        payload: payload,
        at: "2026-12-12T11:10:00Z"
    )
    expect(!rejoined.alreadyEnrolled && rejoined.card.id == first.card.id, "re-join restores the removed card")
    expect(try await review.logs(cardID: first.card.id).count == 1, "re-join keeps previous logs")

    let beforeResetCards = try await review.card(id: first.card.id)
    let voiceRepo = GRDBUserVoiceProfileRepository(pool: db.pool)
    _ = try await voiceRepo.resetProfile(at: "2026-12-12T11:11:00Z")
    expect(try await review.card(id: first.card.id)?.id == beforeResetCards?.id, "voice reset leaves review cards intact")
    expect(try await review.logs(cardID: first.card.id).count == 1, "voice reset leaves review logs intact")
}

private func v13CustomModelPrices() async throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("refine-v13-tests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let db = try DatabaseManager(databaseURL: tempDir.appendingPathComponent("refine.sqlite"))

    let columns = try await db.pool.read { db in
        try String.fetchAll(db, sql: "SELECT name FROM pragma_table_info('custom_model_prices')")
    }
    expect(columns.contains("deleted_at"), "custom_model_prices includes deleted_at")
    expect(columns.contains("ck_system_fields"), "custom_model_prices includes ck_system_fields")

    let ddl = try await db.pool.read { db in
        try String.fetchOne(db, sql: "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'custom_model_prices'")
    } ?? ""
    expect(!ddl.uppercased().contains("UNIQUE"), "custom_model_prices has no non-PK UNIQUE")
    expect(!ddl.uppercased().contains("FOREIGN KEY"), "custom_model_prices has no FOREIGN KEY")
    expect(!ddl.uppercased().contains("CHECK"), "custom_model_prices has no CHECK")

    let repo = GRDBCustomModelPriceRepository(pool: db.pool)
    let entry = CustomModelPrice(
        providerID: "openai",
        modelPattern: "gpt-4o-mini",
        currency: .usd,
        inputPer1M: 0.25,
        outputPer1M: 1.0,
        cachedInputPer1M: 0.05,
        reasoningPer1M: nil
    )
    try await repo.upsert(entry)
    let active1 = try await repo.fetchActive()
    expect(active1.count == 1 && active1.first?.id == entry.id, "upsert stores custom model price")

    try await repo.softDelete(id: entry.id, at: "2026-12-15T12:05:00Z")
    let active2 = try await repo.fetchActive()
    expect(active2.isEmpty, "softDelete hides custom model price from fetchActive")
}

private func v14CustomProviders() async throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("refine-v14-tests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let db = try DatabaseManager(databaseURL: tempDir.appendingPathComponent("refine.sqlite"))

    let columns = try await db.pool.read { db in
        try String.fetchAll(db, sql: "SELECT name FROM pragma_table_info('custom_providers')")
    }
    expect(columns.contains("deleted_at"), "custom_providers includes deleted_at")
    expect(columns.contains("ck_system_fields"), "custom_providers includes ck_system_fields")

    let ddl = try await db.pool.read { db in
        try String.fetchOne(db, sql: "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'custom_providers'")
    } ?? ""
    expect(!ddl.uppercased().contains("UNIQUE"), "custom_providers has no non-PK UNIQUE")
    expect(!ddl.uppercased().contains("FOREIGN KEY"), "custom_providers has no FOREIGN KEY")
    expect(!ddl.uppercased().contains("CHECK"), "custom_providers has no CHECK")
    expect(!ddl.uppercased().contains("WITHOUT ROWID"), "custom_providers does not use WITHOUT ROWID")

    let repo = GRDBCustomProviderRepository(pool: db.pool)
    let first = CustomProviderDefinition.makeNew(
        displayName: "Gateway A",
        wireProtocol: .openaiCompatible,
        baseURLString: "https://gateway-a.example.com/v1",
        defaultModel: "gpt-4o-mini",
        requiresAPIKey: true,
        structuredOutputMode: .auto,
        extraHeaders: ["X-Title": "Refine"],
        isEnabled: true,
        sortOrder: 2
    )
    let second = CustomProviderDefinition.makeNew(
        displayName: "Gateway B (Anthropic)",
        wireProtocol: .anthropic,
        baseURLString: "https://gateway-b.example.com",
        defaultModel: "claude-sonnet-4-5",
        requiresAPIKey: false,
        structuredOutputMode: .strictJsonSchema,
        extraHeaders: [:],
        isEnabled: true,
        sortOrder: 1
    )
    try repo.upsert(first)
    try repo.upsert(second)

    let active = try repo.fetchAllActive()
    expect(active.map(\.id) == [second.id, first.id], "fetchAllActive orders by sort_order ASC")
    expect(try repo.fetch(providerID: first.providerID)?.extraHeaders["X-Title"] == "Refine", "extraHeaders persisted")

    try repo.softDelete(id: first.id, deletedAt: "2026-12-16T12:00:00Z")
    let afterDelete = try repo.fetchAllActive()
    expect(afterDelete.map(\.id) == [second.id], "softDelete hides deleted provider")
    expect(try repo.fetch(providerID: first.providerID) == nil, "fetch(providerID:) ignores soft-deleted")
}

private func v15PerfIndexesAnd20kBenchmark() async throws {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("refine-v15-bench-\(UUID().uuidString)", isDirectory: true)
    let url = dir.appendingPathComponent("refine.sqlite")
    defer { try? FileManager.default.removeItem(at: dir) }

    // 1. Upgrade from v14 -> v15 and confirm non-unique indexes only.
    _ = try DatabaseManager(databaseURL: url, targetMigration: "v14_custom_providers")
    let manager = try DatabaseManager(databaseURL: url)

    let indexDDLs = try await manager.pool.read { db in
        try String.fetchAll(
            db,
            sql: """
                SELECT sql FROM sqlite_master
                WHERE type = 'index'
                  AND name IN (
                    'idx_polish_records_active_adopted',
                    'idx_polish_records_active_created',
                    'idx_llm_usage_events_active_created',
                    'idx_knowledge_points_active_record'
                  )
                """
        )
    }
    expect(indexDDLs.count == 4, "all 4 v15 composite indexes must exist")
    for ddl in indexDDLs {
        let upper = ddl.uppercased()
        expect(!upper.contains("UNIQUE"), "v15 index must not be UNIQUE: \(ddl)")
        expect(!upper.contains("FOREIGN KEY"), "v15 index must not declare FOREIGN KEY")
        expect(!upper.contains("CHECK"), "v15 index must not declare CHECK")
    }

    // 2. Seed 20,000 mixed polish_records, knowledge_points, and llm_usage_events.
    let totalRows = 20_000
    let baseDate = Date(timeIntervalSince1970: 1_798_000_000)
    let providers = ["openai", "anthropic", "deepseek", "ollama"]
    let models = ["gpt-4o-mini", "claude-sonnet-4-5", "deepseek-chat", "qwen2.5:7b"]
    let styles = ["natural", "concise", "professional", "casual"]

    try await manager.pool.write { db in
        for i in 0..<totalRows {
            let id = String(format: "00000000-0000-4000-8000-%012x", i)
            let ts = Timestamp.string(for: baseDate.addingTimeInterval(Double(-i * 30)))
            let isDeleted = (i % 50 == 0)
            let deletedAt: String? = isDeleted ? ts : nil
            let pIdx = i % providers.count
            let style = styles[i % styles.count]
            let source = i % 10 == 0
                ? "Please refine this benchmark paragraph containing latencytoken\(i % 25) carefully."
                : "Regular benchmark message number \(i) for pagination and storage checks."
            let polished = "Polished benchmark message number \(i) with clear tone."
            try db.execute(
                sql: """
                    INSERT INTO polish_records (
                        id, source_text, polished_text, source_app_bundle_id, source_app_name,
                        tone, style_id, provider, model, prompt_version, adoption_state, adopted_at,
                        extraction_state, created_at, updated_at, deleted_at
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, 'fast-loop-v7', 'adopted', ?, 'succeeded', ?, ?, ?)
                    """,
                arguments: [
                    id, source, polished, "com.apple.TextEdit", "TextEdit",
                    style, style, providers[pIdx], models[pIdx], ts, ts, ts, deletedAt
                ]
            )
            if i % 4 == 0 {
                let kpID = String(format: "10000000-0000-4000-8000-%012x", i)
                try db.execute(
                    sql: """
                        INSERT INTO knowledge_points (
                            id, polish_record_id, kind, title, source_span, preferred_text,
                            rationale, schema_version, created_at, updated_at, deleted_at
                        ) VALUES (?, ?, 'wording', 'Prefer concise phrasing', 'very good', 'excellent', 'More natural', 'v1', ?, ?, ?)
                        """,
                    arguments: [kpID, id, ts, ts, deletedAt]
                )
            }
            let eventID = String(format: "20000000-0000-4000-8000-%012x", i)
            let billing = (providers[pIdx] == "ollama") ? "local_free" : "byok"
            let loop = (i % 3 == 0) ? "slow" : "fast"
            let linkedRecord: String? = (loop == "fast" && i % 2 == 0) ? id : nil
            let cached: Int? = (i % 2 == 0) ? 40 : nil
            let reasoning: Int? = (i % 5 == 0) ? 20 : nil
            try db.execute(
                sql: """
                    INSERT INTO llm_usage_events (
                        id, request_id, polish_record_id, loop_type, provider, model, style_id,
                        outcome, ttft_ms, duration_ms, prompt_tokens, completion_tokens, total_tokens,
                        cached_tokens, reasoning_tokens, usage_source, billing_mode, idempotency_key,
                        created_at, updated_at, deleted_at
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, 'succeeded', ?, ?, 120, 80, 200, ?, ?, 'provider_reported', ?, ?, ?, ?, ?)
                    """,
                arguments: [
                    eventID, "req-\(i)", linkedRecord, loop, providers[pIdx], models[pIdx],
                    loop == "fast" ? style : nil, 90 + (i % 150), 300 + (i % 600),
                    cached, reasoning, billing, "idem-\(i)", ts, ts, deletedAt
                ]
            )
        }
    }

    let recordsRepo = GRDBPolishRecordRepository(pool: manager.pool)
    let usageRepo = GRDBUsageEventRepository(pool: manager.pool)

    // 3. Measure SQL-pushed usage summary aggregation (< 20 ms target).
    let clock = ContinuousClock()
    var buckets: [UsageAggregateBucket] = []
    let summaryDuration = try await clock.measure {
        buckets = try await usageRepo.fetchAggregatedBuckets(since: nil, until: nil)
        _ = UsageAggregator.summarize(buckets: buckets)
        _ = DynamicPricingEngine.summarizeInsights(buckets: buckets)
        _ = UsageAggregator.breakdownByModel(buckets: buckets)
        _ = UsageAggregator.breakdownByLoopType(buckets: buckets)
        _ = UsageAggregator.breakdownByStyle(buckets: buckets)
    }
    let summaryMs = durationMilliseconds(summaryDuration)
    expect(buckets.count < 100, "20k events should collapse to <100 SQL buckets, got \(buckets.count)")

    // Verify parity against raw full-scan Swift aggregation.
    let allActiveEvents = try await usageRepo.fetchEvents(since: nil, until: nil, includeDeleted: false)
    let bucketSummary = UsageAggregator.summarize(buckets: buckets)
    let rawSummary = UsageAggregator.summarize(allActiveEvents)
    expect(bucketSummary.totalEvents == rawSummary.totalEvents, "20k bucket totalEvents parity")
    expect(bucketSummary.totalTokens == rawSummary.totalTokens, "20k bucket totalTokens parity")
    expect(abs(bucketSummary.estimatedCostUSD - rawSummary.estimatedCostUSD) < 1e-9, "20k bucket cost parity")

    // 4. Measure FTS5 keyword search (< 15 ms target).
    var ftsHits: [PolishRecord] = []
    let ftsDuration = try await clock.measure {
        ftsHits = try await recordsRepo.search("latencytoken10", limit: 50)
    }
    let ftsMs = durationMilliseconds(ftsDuration)
    expect(!ftsHits.isEmpty, "FTS5 search must return matches")

    // Verify safe FTS5 fast-path in searchPage.
    let ftsPage = try await recordsRepo.searchPage(
        filter: HistorySearchFilter(query: "latencytoken10", scope: .sourceText),
        now: baseDate,
        calendar: .current,
        after: nil,
        limit: 50
    )
    expect(!ftsPage.items.isEmpty, "searchPage FTS5 fast-path must return matches")

    // 5. Measure first-page timeline pagination (< 15 ms target) and cursor progression.
    var firstPage: PolishRecordPage = .empty
    let pageDuration = try await clock.measure {
        firstPage = try await recordsRepo.searchPage(
            filter: HistorySearchFilter(),
            now: baseDate,
            calendar: .current,
            after: nil,
            limit: 50
        )
    }
    let pageMs = durationMilliseconds(pageDuration)
    expect(firstPage.items.count == 50 && firstPage.hasMore && firstPage.nextCursor != nil, "first page returns 50 items with cursor")
    let secondPage = try await recordsRepo.searchPage(
        filter: HistorySearchFilter(),
        now: baseDate,
        calendar: .current,
        after: firstPage.nextCursor,
        limit: 50
    )
    let overlap = Set(firstPage.items.map(\.id)).intersection(Set(secondPage.items.map(\.id)))
    expect(overlap.isEmpty && secondPage.items.count == 50, "second page has 50 disjoint items")

    // 6. Verify batched usage export cursor pagination.
    let usagePage1 = try await usageRepo.fetchEventsPage(since: nil, until: nil, after: nil, limit: 500)
    expect(usagePage1.items.count == 500 && usagePage1.hasMore && usagePage1.nextCursor != nil, "usage export batch 1 has 500 items")
    let usagePage2 = try await usageRepo.fetchEventsPage(since: nil, until: nil, after: usagePage1.nextCursor, limit: 500)
    let usageOverlap = Set(usagePage1.items.map(\.id)).intersection(Set(usagePage2.items.map(\.id)))
    expect(usageOverlap.isEmpty && usagePage2.items.count == 500, "usage export batch 2 is disjoint")

    // 7. Verify non-blocking PASSIVE WAL checkpoint succeeds.
    let checkpointOK = await manager.checkpointPassive()
    expect(checkpointOK, "PRAGMA wal_checkpoint(PASSIVE) should succeed without blocking")

    print(String(format: "BENCH_20K summary=%.2fms fts=%.2fms page1=%.2fms buckets=%d", summaryMs, ftsMs, pageMs, buckets.count))
    expect(summaryMs < 200.0, "debug build summary latency sanity bound (actual \(summaryMs)ms)")
    expect(ftsMs < 200.0, "debug build FTS latency sanity bound (actual \(ftsMs)ms)")
    expect(pageMs < 200.0, "debug build page1 latency sanity bound (actual \(pageMs)ms)")
}

private func durationMilliseconds(_ duration: Duration) -> Double {
    let c = duration.components
    return Double(c.seconds) * 1000.0 + Double(c.attoseconds) / 1_000_000_000_000_000.0
}

private func v16WritingCoachAndVocabSRS() async throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("refine-v16-tests-\(UUID().uuidString)", isDirectory: true)
    let databaseURL = directory.appendingPathComponent("refine.sqlite")
    let manager = try DatabaseManager(databaseURL: databaseURL)
    defer { try? FileManager.default.removeItem(at: directory) }

    let now = Timestamp.string(for: Date())
    let termRepo = GRDBProtectedTermRepository(pool: manager.pool)
    let manual = try await termRepo.upsertManual(term: "KubeFlowX", at: now)
    expect(manual.isEnabled && manual.sourceKind == .manual, "manual protected term enabled")

    let firstReject = try await termRepo.recordRejection(term: "AutoAcronym", at: now)
    expect(!firstReject.isEnabled && firstReject.rejectionCount == 1, "first rejection does not force protection")
    let secondReject = try await termRepo.recordRejection(term: "AutoAcronym", at: now)
    expect(secondReject.isEnabled && secondReject.rejectionCount == 2, "second rejection auto-enables protection")

    try await termRepo.softDelete(id: manual.id, at: now)
    let active = try await termRepo.listActive()
    expect(active.map(\.normalizedTerm) == ["autoacronym"], "soft-deleted term excluded from active list")

    let feedbackRepo = GRDBHunkFeedbackRepository(pool: manager.pool)
    try await feedbackRepo.record([
        HunkFeedbackEvent(
            sourceSpan: "KubeFlowX",
            suggestedSpan: "Kubeflow",
            decision: .rejected,
            reasonCategory: .vocabularyUpgrade,
            createdAt: now,
            updatedAt: now
        ),
    ])
    let rejections = try await feedbackRepo.recentRejections(limit: 10)
    expect(rejections.count == 1 && rejections[0].sourceSpan == "KubeFlowX", "hunk rejection stored")

    let familiarityRepo = GRDBFamiliarityOverrideRepository(pool: manager.pool)
    try await familiarityRepo.setOverride(targetKind: "saved_expression", targetID: "expr-1", level: .mastered, at: now)
    let level = try await familiarityRepo.override(targetKind: "saved_expression", targetID: "expr-1")
    expect(level == .mastered, "familiarity override stored")
    try await familiarityRepo.clearOverride(targetKind: "saved_expression", targetID: "expr-1", at: now)
    let cleared = try await familiarityRepo.override(targetKind: "saved_expression", targetID: "expr-1")
    expect(cleared == nil, "cleared familiarity override returns nil")
}
