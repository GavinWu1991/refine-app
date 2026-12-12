import Foundation
import GRDB

enum V12ReadWriteFSRSReview {
    static func register(on migrator: inout DatabaseMigrator) {
        migrator.registerMigration("v12_read_write_fsrs_review") { db in
            try db.execute(sql: """
                CREATE TABLE review_cards (
                  id TEXT PRIMARY KEY NOT NULL,
                  source_kind TEXT NOT NULL,
                  source_id TEXT NOT NULL,
                  card_type TEXT NOT NULL,
                  prompt_payload_json TEXT NOT NULL,
                  fsrs_state TEXT NOT NULL DEFAULT 'new',
                  stability REAL NOT NULL DEFAULT 0,
                  difficulty REAL NOT NULL DEFAULT 0,
                  reps INTEGER NOT NULL DEFAULT 0,
                  lapses INTEGER NOT NULL DEFAULT 0,
                  due_at TEXT NOT NULL,
                  last_reviewed_at TEXT,
                  sync_state TEXT NOT NULL DEFAULT 'local',
                  created_at TEXT NOT NULL,
                  updated_at TEXT NOT NULL,
                  deleted_at TEXT,
                  ck_system_fields TEXT
                )
                """)
            try db.execute(sql: """
                CREATE TABLE review_logs (
                  id TEXT PRIMARY KEY NOT NULL,
                  card_id TEXT NOT NULL,
                  rating TEXT NOT NULL,
                  duration_ms INTEGER,
                  reviewed_at TEXT NOT NULL,
                  sync_state TEXT NOT NULL DEFAULT 'local',
                  created_at TEXT NOT NULL,
                  updated_at TEXT NOT NULL,
                  deleted_at TEXT,
                  ck_system_fields TEXT
                )
                """)
            try db.execute(sql: "CREATE INDEX review_cards_due_at_idx ON review_cards(due_at)")
            try db.execute(sql: "CREATE INDEX review_cards_source_idx ON review_cards(source_kind, source_id)")
            try db.execute(sql: "CREATE INDEX review_cards_deleted_at_idx ON review_cards(deleted_at)")
            try db.execute(sql: "CREATE INDEX review_logs_card_id_idx ON review_logs(card_id)")
            try db.execute(sql: "CREATE INDEX review_logs_reviewed_at_idx ON review_logs(reviewed_at)")
            try db.execute(sql: "CREATE INDEX review_logs_deleted_at_idx ON review_logs(deleted_at)")
        }
    }
}
