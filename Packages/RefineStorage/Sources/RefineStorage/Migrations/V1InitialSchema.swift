import Foundation
import GRDB

enum V1InitialSchema {
    static func register(on migrator: inout DatabaseMigrator) {
        migrator.registerMigration("v1_initial") { db in
            for statement in statements {
                try db.execute(sql: statement)
            }
        }
    }

    static let statements: [String] = [
        """
        CREATE TABLE polish_records (
          id TEXT PRIMARY KEY NOT NULL,
          source_text TEXT NOT NULL,
          polished_text TEXT,
          source_app_bundle_id TEXT,
          source_app_name TEXT,
          tone TEXT,
          target_locale TEXT,
          provider TEXT,
          model TEXT,
          prompt_version TEXT,
          adoption_state TEXT NOT NULL DEFAULT 'pending',
          adopted_at TEXT,
          extraction_state TEXT NOT NULL DEFAULT 'not_started',
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          deleted_at TEXT,
          ck_system_fields TEXT
        )
        """,
        """
        CREATE TABLE knowledge_points (
          id TEXT PRIMARY KEY NOT NULL,
          polish_record_id TEXT,
          kind TEXT NOT NULL,
          title TEXT NOT NULL,
          source_span TEXT,
          preferred_text TEXT NOT NULL,
          rationale TEXT,
          confidence REAL,
          schema_version TEXT NOT NULL,
          extractor_provider TEXT,
          extractor_model TEXT,
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          deleted_at TEXT,
          ck_system_fields TEXT
        )
        """,
        "CREATE INDEX polish_records_created_at_idx ON polish_records(created_at)",
        "CREATE INDEX polish_records_adoption_state_idx ON polish_records(adoption_state)",
        "CREATE INDEX polish_records_deleted_at_idx ON polish_records(deleted_at)",
        "CREATE INDEX knowledge_points_polish_record_id_idx ON knowledge_points(polish_record_id)",
        "CREATE INDEX knowledge_points_kind_idx ON knowledge_points(kind)",
        "CREATE INDEX knowledge_points_deleted_at_idx ON knowledge_points(deleted_at)",
        """
        CREATE VIRTUAL TABLE polish_records_fts USING fts5(
          source_text,
          polished_text,
          content='polish_records',
          content_rowid='rowid',
          tokenize='unicode61 remove_diacritics 2'
        )
        """,
        """
        CREATE TRIGGER polish_records_fts_ai AFTER INSERT ON polish_records
        WHEN new.deleted_at IS NULL
        BEGIN
          INSERT INTO polish_records_fts(rowid, source_text, polished_text)
          VALUES (new.rowid, new.source_text, new.polished_text);
        END
        """,
        """
        CREATE TRIGGER polish_records_fts_ad AFTER DELETE ON polish_records
        WHEN old.deleted_at IS NULL
        BEGIN
          INSERT INTO polish_records_fts(polish_records_fts, rowid, source_text, polished_text)
          VALUES ('delete', old.rowid, old.source_text, old.polished_text);
        END
        """,
        """
        CREATE TRIGGER polish_records_fts_au AFTER UPDATE ON polish_records
        WHEN old.deleted_at IS NULL OR new.deleted_at IS NULL
        BEGIN
          INSERT INTO polish_records_fts(polish_records_fts, rowid, source_text, polished_text)
          SELECT 'delete', old.rowid, old.source_text, old.polished_text
          WHERE old.deleted_at IS NULL;

          INSERT INTO polish_records_fts(rowid, source_text, polished_text)
          SELECT new.rowid, new.source_text, new.polished_text
          WHERE new.deleted_at IS NULL;
        END
        """,
    ]
}
