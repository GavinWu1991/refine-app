import Foundation
import GRDB
import RefineCore
import RefineStorage

@main
enum RefineStorageChecks {
    static func main() async {
        do {
            try await migrationRoundTripAndSoftDelete()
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
        polishedText: "Hello team,",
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

    let found = try await records.search("hello", limit: 10)
    expect(found.map(\.id) == [record.id], "search hit")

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
    expect(afterDelete.isEmpty, "soft delete leaves search")
    let hidden = try await records.record(id: record.id)
    expect(hidden == nil, "soft delete hides record")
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
