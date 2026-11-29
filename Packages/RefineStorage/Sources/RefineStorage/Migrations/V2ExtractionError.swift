import Foundation
import GRDB

enum V2ExtractionError {
    static func register(on migrator: inout DatabaseMigrator) {
        migrator.registerMigration("v2_extraction_error") { db in
            try db.execute(sql: "ALTER TABLE polish_records ADD COLUMN extraction_error TEXT")
        }
    }
}
