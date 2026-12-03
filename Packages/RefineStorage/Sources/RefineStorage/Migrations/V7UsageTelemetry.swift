import Foundation
import GRDB

enum V7UsageTelemetry {
    static func register(on migrator: inout DatabaseMigrator) {
        migrator.registerMigration("v7_usage_telemetry") { db in
            try db.execute(sql: """
                CREATE TABLE llm_usage_events (
                  id TEXT PRIMARY KEY NOT NULL,
                  request_id TEXT NOT NULL,
                  server_request_id TEXT,
                  polish_record_id TEXT,
                  loop_type TEXT NOT NULL,
                  provider TEXT NOT NULL,
                  model TEXT NOT NULL,
                  style_id TEXT,
                  outcome TEXT NOT NULL,
                  ttft_ms INTEGER,
                  duration_ms INTEGER NOT NULL,
                  prompt_tokens INTEGER NOT NULL,
                  completion_tokens INTEGER NOT NULL,
                  total_tokens INTEGER NOT NULL,
                  cached_tokens INTEGER,
                  reasoning_tokens INTEGER,
                  usage_source TEXT NOT NULL,
                  billing_mode TEXT NOT NULL,
                  idempotency_key TEXT NOT NULL,
                  credits_charged INTEGER,
                  pricing_snapshot_json TEXT,
                  account_id TEXT,
                  created_at TEXT NOT NULL,
                  updated_at TEXT NOT NULL,
                  deleted_at TEXT,
                  ck_system_fields TEXT
                );

                CREATE INDEX idx_llm_usage_events_created_at ON llm_usage_events(created_at);
                CREATE INDEX idx_llm_usage_events_polish_record_id ON llm_usage_events(polish_record_id);
                CREATE INDEX idx_llm_usage_events_provider ON llm_usage_events(provider);
                CREATE INDEX idx_llm_usage_events_model ON llm_usage_events(model);
                CREATE INDEX idx_llm_usage_events_loop_type ON llm_usage_events(loop_type);
                CREATE INDEX idx_llm_usage_events_deleted_at ON llm_usage_events(deleted_at);
                """)
        }
    }
}
