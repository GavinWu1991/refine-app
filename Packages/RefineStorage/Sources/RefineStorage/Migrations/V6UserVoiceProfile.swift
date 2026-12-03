import Foundation
import GRDB

enum V6UserVoiceProfile {
    static func register(on migrator: inout DatabaseMigrator) {
        migrator.registerMigration("v6") { db in
            try db.execute(sql: """
                CREATE TABLE user_voice_profiles (
                  id TEXT PRIMARY KEY NOT NULL,
                  summary_text TEXT NOT NULL,
                  is_enabled INTEGER NOT NULL DEFAULT 1,
                  last_synthesized_record_count INTEGER NOT NULL DEFAULT 0,
                  last_synthesized_at TEXT,
                  synthesizer_provider TEXT,
                  synthesizer_model TEXT,
                  schema_version TEXT NOT NULL,
                  created_at TEXT NOT NULL,
                  updated_at TEXT NOT NULL,
                  deleted_at TEXT,
                  ck_system_fields TEXT
                );

                CREATE TABLE user_voice_traits (
                  id TEXT PRIMARY KEY NOT NULL,
                  profile_id TEXT NOT NULL,
                  category TEXT NOT NULL,
                  trait_key TEXT NOT NULL,
                  title TEXT NOT NULL,
                  guidance TEXT NOT NULL,
                  evidence_count INTEGER NOT NULL DEFAULT 1,
                  confidence REAL,
                  source_origin TEXT NOT NULL,
                  state TEXT NOT NULL DEFAULT 'active',
                  created_at TEXT NOT NULL,
                  updated_at TEXT NOT NULL,
                  deleted_at TEXT,
                  ck_system_fields TEXT
                );

                CREATE INDEX user_voice_profiles_deleted_at_idx ON user_voice_profiles(deleted_at);
                CREATE INDEX user_voice_traits_profile_id_idx ON user_voice_traits(profile_id);
                CREATE INDEX user_voice_traits_state_idx ON user_voice_traits(state);
                CREATE INDEX user_voice_traits_deleted_at_idx ON user_voice_traits(deleted_at);
                CREATE INDEX user_voice_traits_trait_key_idx ON user_voice_traits(trait_key);
                """)
        }
    }
}
