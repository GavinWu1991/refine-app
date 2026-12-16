import Foundation
import GRDB

public enum V14CustomProviders {
    public static func register(on migrator: inout DatabaseMigrator) {
        migrator.registerMigration("v14_custom_providers") { db in
            try db.execute(sql: """
                CREATE TABLE custom_providers (
                    id TEXT PRIMARY KEY NOT NULL,
                    provider_id TEXT NOT NULL,
                    display_name TEXT NOT NULL,
                    wire_protocol TEXT NOT NULL,
                    base_url TEXT NOT NULL,
                    default_model TEXT NOT NULL,
                    requires_api_key INTEGER NOT NULL,
                    structured_output_mode TEXT NOT NULL,
                    extra_headers_json TEXT NOT NULL,
                    is_enabled INTEGER NOT NULL,
                    sort_order INTEGER NOT NULL,
                    created_at TEXT NOT NULL,
                    updated_at TEXT NOT NULL,
                    deleted_at TEXT,
                    ck_system_fields TEXT
                );

                CREATE INDEX idx_custom_providers_active_order
                    ON custom_providers(deleted_at, sort_order, created_at);

                CREATE INDEX idx_custom_providers_provider_id
                    ON custom_providers(provider_id, deleted_at);
                """)
        }
    }
}
