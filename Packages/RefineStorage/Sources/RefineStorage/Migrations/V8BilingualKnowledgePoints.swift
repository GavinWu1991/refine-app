import Foundation
import GRDB

enum V8BilingualKnowledgePoints {
    static func register(on migrator: inout DatabaseMigrator) {
        migrator.registerMigration("v8_bilingual_knowledge_points") { db in
            try db.execute(sql: """
                ALTER TABLE knowledge_points ADD COLUMN title_zh TEXT;
                ALTER TABLE knowledge_points ADD COLUMN preferred_zh TEXT;
                ALTER TABLE knowledge_points ADD COLUMN rationale_zh TEXT;
                """)
        }
    }
}
