import Foundation
import GRDB

enum V3DeletionCause {
    static func register(on migrator: inout DatabaseMigrator) {
        migrator.registerMigration("v3_deletion_cause") { db in
            try db.execute(sql: "ALTER TABLE polish_records ADD COLUMN deletion_cause TEXT")
            try db.execute(sql: "ALTER TABLE knowledge_points ADD COLUMN deletion_cause TEXT")
            try db.execute(sql: """
                UPDATE polish_records
                SET deletion_cause = 'user'
                WHERE deleted_at IS NOT NULL AND deletion_cause IS NULL
                """)
            try db.execute(sql: """
                UPDATE knowledge_points
                SET deletion_cause = 'replaced'
                WHERE deleted_at IS NOT NULL AND deletion_cause IS NULL
                """)
        }
    }
}
