import Foundation
import GRDB

public enum V15PerfIndexes {
    public static let migrationID = "v15_perf_indexes"

    public static func register(on migrator: inout DatabaseMigrator) {
        migrator.registerMigration(migrationID) { db in
            try db.execute(sql: """
                CREATE INDEX IF NOT EXISTS idx_polish_records_active_adopted
                    ON polish_records(deleted_at, adoption_state, adopted_at DESC, id DESC);

                CREATE INDEX IF NOT EXISTS idx_polish_records_active_created
                    ON polish_records(deleted_at, created_at DESC, id DESC);

                CREATE INDEX IF NOT EXISTS idx_llm_usage_events_active_created
                    ON llm_usage_events(deleted_at, created_at DESC, id DESC);

                CREATE INDEX IF NOT EXISTS idx_knowledge_points_active_record
                    ON knowledge_points(deleted_at, polish_record_id, created_at);
                """)
        }
    }
}
