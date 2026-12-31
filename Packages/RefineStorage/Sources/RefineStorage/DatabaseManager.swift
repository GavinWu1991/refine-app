import Foundation
import GRDB
import RefineCore

public final class DatabaseManager: Sendable {
    public let pool: DatabasePool
    public let databaseURL: URL

    public init(databaseURL: URL, targetMigration: String? = nil) throws {
        try Self.validate(databaseURL)
        let directory = databaseURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var configuration = Configuration()
        configuration.prepareDatabase { db in
            let mode = try String.fetchOne(db, sql: "PRAGMA journal_mode = WAL")
            guard mode == "wal" else {
                throw StorageError.walRequired(mode ?? "unknown")
            }
            try db.execute(sql: "PRAGMA busy_timeout = 5000")
        }
        self.databaseURL = databaseURL
        pool = try DatabasePool(path: databaseURL.path, configuration: configuration)
        var migrator = DatabaseMigrator()
        V1InitialSchema.register(on: &migrator)
        V2ExtractionError.register(on: &migrator)
        V3DeletionCause.register(on: &migrator)
        V4CustomRedactionRules.register(on: &migrator)
        V5CustomPolishStyles.register(on: &migrator)
        V6UserVoiceProfile.register(on: &migrator)
        V7UsageTelemetry.register(on: &migrator)
        V8BilingualKnowledgePoints.register(on: &migrator)
        V9KnowledgeAndVoiceConsolidation.register(on: &migrator)
        V10TranslationHistoryAndCorpusVault.register(on: &migrator)
        V11WeaknessArchiveAndMicroLearning.register(on: &migrator)
        V12ReadWriteFSRSReview.register(on: &migrator)
        V13CustomModelPrices.register(on: &migrator)
        V14CustomProviders.register(on: &migrator)
        V15PerfIndexes.register(on: &migrator)
        V16WritingCoachAndVocabSRS.register(on: &migrator)
        if let targetMigration {
            try migrator.migrate(pool, upTo: targetMigration)
        } else {
            try migrator.migrate(pool)
        }
    }

    /// Runs a gentle non-blocking `PRAGMA wal_checkpoint(PASSIVE)` to keep the `-wal` file bounded.
    @discardableResult
    public func checkpointPassive() async -> Bool {
        do {
            try await pool.writeWithoutTransaction { db in
                _ = try Row.fetchOne(db, sql: "PRAGMA wal_checkpoint(PASSIVE)")
            }
            return true
        } catch {
            return false
        }
    }

    public static func live() throws -> DatabaseManager {
        try DatabaseManager(databaseURL: try liveURL())
    }

    public static func liveURL() throws -> URL {
        let base = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        return base
            .appendingPathComponent(AppIdentity.bundleIdentifier, isDirectory: true)
            .appendingPathComponent("refine.sqlite")
    }

    public static func validate(_ url: URL) throws {
        let path = url.standardizedFileURL.path
        let forbidden = ["Mobile Documents", "com~apple~CloudDocs", "iCloud", "/Documents/", "/Desktop/"]
        if let hit = forbidden.first(where: { path.contains($0) }) {
            throw StorageError.forbiddenLocation(hit)
        }
    }
}
