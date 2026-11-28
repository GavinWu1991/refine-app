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
