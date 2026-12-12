import Foundation
import GRDB

enum V9KnowledgeAndVoiceConsolidation {
    static func register(on migrator: inout DatabaseMigrator) {
        migrator.registerMigration("v9_knowledge_and_voice_consolidation") { db in
            try db.execute(sql: """
                CREATE TABLE knowledge_concepts (
                  id TEXT PRIMARY KEY NOT NULL,
                  kind TEXT NOT NULL,
                  canonical_key TEXT NOT NULL,
                  title TEXT NOT NULL,
                  title_zh TEXT,
                  canonical_expression TEXT NOT NULL,
                  canonical_expression_zh TEXT,
                  rule_summary TEXT,
                  rule_summary_zh TEXT,
                  source TEXT NOT NULL DEFAULT 'auto_rule',
                  is_pinned INTEGER NOT NULL DEFAULT 0,
                  created_at TEXT NOT NULL,
                  updated_at TEXT NOT NULL,
                  deleted_at TEXT,
                  ck_system_fields TEXT
                );

                CREATE INDEX knowledge_concepts_kind_idx ON knowledge_concepts(kind);
                CREATE INDEX knowledge_concepts_canonical_key_idx ON knowledge_concepts(canonical_key);
                CREATE INDEX knowledge_concepts_deleted_at_idx ON knowledge_concepts(deleted_at);

                ALTER TABLE knowledge_points ADD COLUMN concept_id TEXT;
                ALTER TABLE knowledge_points ADD COLUMN canonical_key TEXT;
                ALTER TABLE knowledge_points ADD COLUMN assignment_source TEXT;

                CREATE INDEX knowledge_points_concept_id_idx ON knowledge_points(concept_id);
                CREATE INDEX knowledge_points_canonical_key_idx ON knowledge_points(canonical_key);

                ALTER TABLE user_voice_traits ADD COLUMN canonical_topic TEXT;
                ALTER TABLE user_voice_traits ADD COLUMN merged_into_trait_id TEXT;
                ALTER TABLE user_voice_traits ADD COLUMN consolidation_source TEXT;

                CREATE INDEX user_voice_traits_canonical_topic_idx ON user_voice_traits(canonical_topic);
                CREATE INDEX user_voice_traits_merged_into_trait_id_idx ON user_voice_traits(merged_into_trait_id);
                """)
        }
    }
}
