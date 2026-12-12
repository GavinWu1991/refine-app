import Foundation
import GRDB

enum V11WeaknessArchiveAndMicroLearning {
    static func register(on migrator: inout DatabaseMigrator) {
        migrator.registerMigration("v11_weakness_archive_and_micro_learning") { db in
            try db.execute(sql: "ALTER TABLE knowledge_points ADD COLUMN error_category TEXT")
            try db.execute(sql: "ALTER TABLE knowledge_points ADD COLUMN pattern_key TEXT")
            try db.execute(sql: "ALTER TABLE knowledge_points ADD COLUMN pattern_title TEXT")
            try db.execute(sql: "ALTER TABLE knowledge_points ADD COLUMN micro_tip TEXT")
            try db.execute(sql: "CREATE INDEX knowledge_points_error_category_idx ON knowledge_points(error_category)")
            try db.execute(sql: "CREATE INDEX knowledge_points_pattern_key_idx ON knowledge_points(pattern_key)")
        }
    }
}
