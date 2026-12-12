import Foundation
import GRDB

enum V10TranslationHistoryAndCorpusVault {
    static func register(on migrator: inout DatabaseMigrator) {
        migrator.registerMigration("v10_translation_history_and_corpus_vault") { db in
            for sql in statements {
                try db.execute(sql: sql)
            }
        }
    }

    private static let statements: [String] = [
        """
        CREATE TABLE translation_records (
          id TEXT PRIMARY KEY NOT NULL,
          query_text TEXT NOT NULL,
          normalized_query TEXT NOT NULL,
          input_mode TEXT NOT NULL,
          source_locale TEXT,
          target_locale TEXT NOT NULL,
          translated_text TEXT NOT NULL,
          structured_payload_json TEXT,
          source_app_bundle_id TEXT,
          source_app_name TEXT,
          provider TEXT,
          model TEXT,
          prompt_version TEXT,
          sync_state TEXT NOT NULL DEFAULT 'local',
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          deleted_at TEXT,
          ck_system_fields TEXT
        )
        """,
        "CREATE INDEX translation_records_created_at_idx ON translation_records(created_at)",
        "CREATE INDEX translation_records_normalized_query_idx ON translation_records(normalized_query)",
        "CREATE INDEX translation_records_source_app_idx ON translation_records(source_app_bundle_id)",
        "CREATE INDEX translation_records_deleted_at_idx ON translation_records(deleted_at)",
        """
        CREATE TABLE saved_expressions (
          id TEXT PRIMARY KEY NOT NULL,
          translation_record_id TEXT,
          expression_kind TEXT NOT NULL,
          expression_text TEXT NOT NULL,
          normalized_text TEXT NOT NULL,
          meaning_or_translation TEXT NOT NULL,
          phonetic TEXT,
          usage_note TEXT,
          examples_json TEXT,
          source_context TEXT,
          source_app_bundle_id TEXT,
          source_app_name TEXT,
          lookup_count_snapshot INTEGER NOT NULL DEFAULT 1,
          sync_state TEXT NOT NULL DEFAULT 'local',
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          deleted_at TEXT,
          ck_system_fields TEXT
        )
        """,
        "CREATE INDEX saved_expressions_kind_idx ON saved_expressions(expression_kind)",
        "CREATE INDEX saved_expressions_normalized_text_idx ON saved_expressions(normalized_text)",
        "CREATE INDEX saved_expressions_created_at_idx ON saved_expressions(created_at)",
        "CREATE INDEX saved_expressions_deleted_at_idx ON saved_expressions(deleted_at)",
        """
        CREATE VIRTUAL TABLE translation_records_fts USING fts5(
          query_text,
          translated_text,
          content='translation_records',
          content_rowid='rowid',
          tokenize='unicode61 remove_diacritics 2'
        )
        """,
        """
        CREATE TRIGGER translation_records_fts_ai AFTER INSERT ON translation_records
        WHEN new.deleted_at IS NULL
        BEGIN
          INSERT INTO translation_records_fts(rowid, query_text, translated_text)
          VALUES (new.rowid, new.query_text, new.translated_text);
        END
        """,
        """
        CREATE TRIGGER translation_records_fts_ad AFTER DELETE ON translation_records
        WHEN old.deleted_at IS NULL
        BEGIN
          INSERT INTO translation_records_fts(translation_records_fts, rowid, query_text, translated_text)
          VALUES ('delete', old.rowid, old.query_text, old.translated_text);
        END
        """,
        """
        CREATE TRIGGER translation_records_fts_au AFTER UPDATE ON translation_records
        WHEN old.deleted_at IS NULL OR new.deleted_at IS NULL
        BEGIN
          INSERT INTO translation_records_fts(translation_records_fts, rowid, query_text, translated_text)
          SELECT 'delete', old.rowid, old.query_text, old.translated_text
          WHERE old.deleted_at IS NULL;

          INSERT INTO translation_records_fts(rowid, query_text, translated_text)
          SELECT new.rowid, new.query_text, new.translated_text
          WHERE new.deleted_at IS NULL;
        END
        """,
        """
        CREATE VIRTUAL TABLE saved_expressions_fts USING fts5(
          expression_text,
          meaning_or_translation,
          usage_note,
          source_context,
          content='saved_expressions',
          content_rowid='rowid',
          tokenize='unicode61 remove_diacritics 2'
        )
        """,
        """
        CREATE TRIGGER saved_expressions_fts_ai AFTER INSERT ON saved_expressions
        WHEN new.deleted_at IS NULL
        BEGIN
          INSERT INTO saved_expressions_fts(rowid, expression_text, meaning_or_translation, usage_note, source_context)
          VALUES (new.rowid, new.expression_text, new.meaning_or_translation, new.usage_note, new.source_context);
        END
        """,
        """
        CREATE TRIGGER saved_expressions_fts_ad AFTER DELETE ON saved_expressions
        WHEN old.deleted_at IS NULL
        BEGIN
          INSERT INTO saved_expressions_fts(saved_expressions_fts, rowid, expression_text, meaning_or_translation, usage_note, source_context)
          VALUES ('delete', old.rowid, old.expression_text, old.meaning_or_translation, old.usage_note, old.source_context);
        END
        """,
        """
        CREATE TRIGGER saved_expressions_fts_au AFTER UPDATE ON saved_expressions
        WHEN old.deleted_at IS NULL OR new.deleted_at IS NULL
        BEGIN
          INSERT INTO saved_expressions_fts(saved_expressions_fts, rowid, expression_text, meaning_or_translation, usage_note, source_context)
          SELECT 'delete', old.rowid, old.expression_text, old.meaning_or_translation, old.usage_note, old.source_context
          WHERE old.deleted_at IS NULL;

          INSERT INTO saved_expressions_fts(rowid, expression_text, meaning_or_translation, usage_note, source_context)
          SELECT new.rowid, new.expression_text, new.meaning_or_translation, new.usage_note, new.source_context
          WHERE new.deleted_at IS NULL;
        END
        """,
    ]
}
