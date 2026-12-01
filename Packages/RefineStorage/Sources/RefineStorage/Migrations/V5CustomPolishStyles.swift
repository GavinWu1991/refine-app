import Foundation
import GRDB

enum V5CustomPolishStyles {
    static func register(on migrator: inout DatabaseMigrator) {
        migrator.registerMigration("v5") { db in
            try db.execute(sql: """
                CREATE TABLE polish_styles (
                  id TEXT PRIMARY KEY NOT NULL,
                  name TEXT NOT NULL,
                  summary TEXT,
                  instruction TEXT NOT NULL,
                  target_locale TEXT,
                  advanced_config_json TEXT,
                  created_at TEXT NOT NULL,
                  updated_at TEXT NOT NULL,
                  deleted_at TEXT,
                  ck_system_fields TEXT
                );

                CREATE INDEX polish_styles_deleted_at_idx ON polish_styles(deleted_at);
                CREATE INDEX polish_styles_created_at_idx ON polish_styles(created_at);

                CREATE TABLE polish_style_order (
                  id TEXT PRIMARY KEY NOT NULL,
                  sort_rank REAL NOT NULL,
                  updated_at TEXT NOT NULL,
                  deleted_at TEXT,
                  ck_system_fields TEXT
                );

                CREATE INDEX polish_style_order_sort_rank_idx ON polish_style_order(sort_rank);
                CREATE INDEX polish_style_order_deleted_at_idx ON polish_style_order(deleted_at);

                ALTER TABLE polish_records ADD COLUMN style_id TEXT;
                ALTER TABLE polish_records ADD COLUMN style_name_snapshot TEXT;

                CREATE INDEX polish_records_style_id_idx ON polish_records(style_id);
                """)
        }
    }
}
