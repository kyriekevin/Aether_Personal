import Foundation

/// Fixture setup only: raw DDL reproduces the old on-disk schema shared by PA-01/PA-03
///(legacy NOT NULL occurred_at_ms) and PA-04 (nullable occurred_at_ms + version history) so
/// the additive local-result migration can be opened by the current store. All assertions go
/// through the public store/view-model API.
func legacyDiskSchemaSQL(
    nullableOccurredAt: Bool,
    includesSpaceTables: Bool,
    includesVersionHistory: Bool
) -> String {
    let occurredColumn = nullableOccurredAt ? "occurred_at_ms INTEGER" : "occurred_at_ms INTEGER NOT NULL"
    let eventVersionColumn = includesVersionHistory ? ",\n    current_version INTEGER NOT NULL DEFAULT 1" : ""
    var sql = """
        PRAGMA journal_mode = WAL;
        CREATE TABLE captures (
            id TEXT PRIMARY KEY NOT NULL,
            request_id TEXT NOT NULL UNIQUE,
            raw_text TEXT NOT NULL,
            \(occurredColumn),
            original_tz_id TEXT NOT NULL,
            original_utc_offset_s INTEGER NOT NULL,
            received_at_ms INTEGER NOT NULL
        );
        CREATE TABLE events (
            id TEXT PRIMARY KEY NOT NULL,
            capture_id TEXT NOT NULL REFERENCES captures(id),
            summary TEXT NOT NULL,
            \(occurredColumn),
            original_tz_id TEXT NOT NULL,
            original_utc_offset_s INTEGER NOT NULL,
            received_at_ms INTEGER NOT NULL,
            seq INTEGER NOT NULL\(eventVersionColumn)
        );
        CREATE TABLE receipts (
            id TEXT PRIMARY KEY NOT NULL,
            capture_id TEXT NOT NULL REFERENCES captures(id),
            event_id TEXT NOT NULL REFERENCES events(id),
            request_id TEXT NOT NULL,
            status TEXT NOT NULL,
            saved_at_ms INTEGER NOT NULL
        );
        """
    if includesVersionHistory {
        sql += """

            CREATE TABLE event_versions (
                id TEXT PRIMARY KEY NOT NULL,
                event_id TEXT NOT NULL REFERENCES events(id),
                version_number INTEGER NOT NULL,
                occurred_at_ms INTEGER,
                original_tz_id TEXT NOT NULL,
                original_utc_offset_s INTEGER NOT NULL,
                date_precision TEXT NOT NULL,
                occurred_day TEXT,
                created_at_ms INTEGER NOT NULL,
                UNIQUE(event_id, version_number)
            );
            CREATE INDEX idx_event_versions_event ON event_versions(event_id, version_number);
            """
    }
    if includesSpaceTables {
        sql += """

            CREATE TABLE space_sources (
                id TEXT PRIMARY KEY NOT NULL,
                source_instance TEXT NOT NULL,
                space_id TEXT NOT NULL,
                space_name TEXT NOT NULL,
                observed_at_text TEXT NOT NULL,
                observed_at_ms INTEGER NOT NULL,
                scope_id TEXT NOT NULL,
                categories_json TEXT NOT NULL,
                content_fingerprint TEXT NOT NULL,
                entry_count INTEGER NOT NULL,
                is_stale INTEGER NOT NULL DEFAULT 0,
                stale_reason TEXT,
                imported_at_ms INTEGER NOT NULL
            );
            CREATE TABLE space_entries (
                source_id TEXT NOT NULL,
                entry_id TEXT NOT NULL,
                category_key TEXT NOT NULL,
                category_name TEXT NOT NULL,
                title TEXT NOT NULL,
                status TEXT NOT NULL,
                phase TEXT NOT NULL,
                values_json TEXT NOT NULL,
                fingerprint TEXT NOT NULL,
                observed_at_text TEXT NOT NULL,
                seq INTEGER NOT NULL,
                PRIMARY KEY (source_id, entry_id)
            );
            CREATE TABLE space_search_index (
                source_id TEXT NOT NULL,
                entry_id TEXT NOT NULL,
                haystack TEXT NOT NULL,
                PRIMARY KEY (source_id, entry_id)
            );
            """
    }
    return sql
}
