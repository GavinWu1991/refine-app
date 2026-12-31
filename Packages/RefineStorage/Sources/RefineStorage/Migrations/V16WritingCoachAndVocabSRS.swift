import Foundation
import GRDB

enum V16WritingCoachAndVocabSRS {
    static func register(on migrator: inout DatabaseMigrator) {
        migrator.registerMigration("v16_writing_coach_and_vocab_srs") { db in
            try db.execute(sql: """
                CREATE TABLE protected_terms (
                  id TEXT PRIMARY KEY NOT NULL,
                  term TEXT NOT NULL,
                  normalized_term TEXT NOT NULL,
                  source_kind TEXT NOT NULL DEFAULT 'manual',
                  is_enabled INTEGER NOT NULL DEFAULT 1,
                  rejection_count INTEGER NOT NULL DEFAULT 0,
                  created_at TEXT NOT NULL,
                  updated_at TEXT NOT NULL,
                  deleted_at TEXT,
                  ck_system_fields TEXT
                )
                """)
            try db.execute(sql: "CREATE INDEX protected_terms_normalized_idx ON protected_terms(normalized_term)")
            try db.execute(sql: "CREATE INDEX protected_terms_deleted_at_idx ON protected_terms(deleted_at)")

            try db.execute(sql: """
                CREATE TABLE hunk_feedback_events (
                  id TEXT PRIMARY KEY NOT NULL,
                  polish_record_id TEXT,
                  source_span TEXT NOT NULL,
                  suggested_span TEXT NOT NULL,
                  decision TEXT NOT NULL,
                  reason_category TEXT,
                  source_app_bundle_id TEXT,
                  created_at TEXT NOT NULL,
                  updated_at TEXT NOT NULL,
                  deleted_at TEXT,
                  ck_system_fields TEXT
                )
                """)
            try db.execute(sql: "CREATE INDEX hunk_feedback_polish_record_idx ON hunk_feedback_events(polish_record_id)")
            try db.execute(sql: "CREATE INDEX hunk_feedback_source_span_idx ON hunk_feedback_events(source_span)")
            try db.execute(sql: "CREATE INDEX hunk_feedback_deleted_at_idx ON hunk_feedback_events(deleted_at)")

            try db.execute(sql: """
                CREATE TABLE familiarity_overrides (
                  id TEXT PRIMARY KEY NOT NULL,
                  target_kind TEXT NOT NULL,
                  target_id TEXT NOT NULL,
                  familiarity_level TEXT NOT NULL,
                  created_at TEXT NOT NULL,
                  updated_at TEXT NOT NULL,
                  deleted_at TEXT,
                  ck_system_fields TEXT
                )
                """)
            try db.execute(sql: "CREATE INDEX familiarity_overrides_target_idx ON familiarity_overrides(target_kind, target_id)")
            try db.execute(sql: "CREATE INDEX familiarity_overrides_deleted_at_idx ON familiarity_overrides(deleted_at)")
        }
    }
}
