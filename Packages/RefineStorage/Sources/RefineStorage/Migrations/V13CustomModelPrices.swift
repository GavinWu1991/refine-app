import Foundation
import GRDB

public enum V13CustomModelPrices {
    public static func register(on migrator: inout DatabaseMigrator) {
        migrator.registerMigration("v13_custom_model_prices") { db in
            try db.execute(sql: """
                CREATE TABLE custom_model_prices (
                    id TEXT PRIMARY KEY NOT NULL,
                    provider_id TEXT NOT NULL,
                    model_pattern TEXT NOT NULL,
                    currency TEXT NOT NULL,
                    input_per_1m REAL NOT NULL,
                    output_per_1m REAL NOT NULL,
                    cached_input_per_1m REAL,
                    reasoning_per_1m REAL,
                    created_at TEXT NOT NULL,
                    updated_at TEXT NOT NULL,
                    deleted_at TEXT,
                    ck_system_fields TEXT
                );

                CREATE INDEX idx_custom_model_prices_provider_active
                    ON custom_model_prices(provider_id, deleted_at);
                """)
        }
    }
}
