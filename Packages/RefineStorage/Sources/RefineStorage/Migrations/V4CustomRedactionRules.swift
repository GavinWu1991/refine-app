import Foundation
import GRDB

enum V4CustomRedactionRules {
    static func register(on migrator: inout DatabaseMigrator) {
        migrator.registerMigration("v4") { db in
            try db.execute(sql: """
                CREATE TABLE custom_redaction_rules (
                  id TEXT PRIMARY KEY NOT NULL,
                  pattern TEXT NOT NULL,
                  match_mode TEXT NOT NULL DEFAULT 'literal',
                  case_insensitive INTEGER NOT NULL DEFAULT 1,
                  whole_word INTEGER NOT NULL DEFAULT 1,
                  semantic_tag TEXT NOT NULL DEFAULT 'term',
                  redact_in_history INTEGER NOT NULL DEFAULT 0,
                  is_enabled INTEGER NOT NULL DEFAULT 1,
                  note TEXT,
                  created_at TEXT NOT NULL,
                  updated_at TEXT NOT NULL,
                  deleted_at TEXT,
                  ck_system_fields TEXT
                );

                CREATE INDEX custom_redaction_rules_deleted_at_idx ON custom_redaction_rules(deleted_at);
                CREATE INDEX custom_redaction_rules_created_at_idx ON custom_redaction_rules(created_at);
                """)
        }
    }
}
