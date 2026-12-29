import Foundation
import SQLite3

let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public final class SQLiteTimelineStore: TimelineStore, @unchecked Sendable {
    public let storageURL: URL
    let clock: any TimelineClock
    let faultInjector: WriteFaultInjector
    let lock = NSLock()
    var db: OpaquePointer?

    public init(
        storageURL: URL,
        clock: any TimelineClock = SystemTimelineClock(),
        faultInjector: WriteFaultInjector = WriteFaultInjector()
    ) throws {
        self.storageURL = storageURL
        self.clock = clock
        self.faultInjector = faultInjector

        let directory = storageURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.complete]
        )

        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE
            | SQLITE_OPEN_CREATE
            | SQLITE_OPEN_FULLMUTEX
            | SQLITE_OPEN_FILEPROTECTION_COMPLETE
        let rc = sqlite3_open_v2(storageURL.path, &handle, flags, nil)
        guard rc == SQLITE_OK, let openedDB = handle else {
            let message = handle.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "sqlite3_open_v2 failed (\(rc))"
            if let handle { sqlite3_close(handle) }
            throw TimelineStoreError.storageUnavailable(message)
        }
        self.db = openedDB
        try configureAndMigrate()
        applyFileProtection()
    }

    deinit {
        if let db {
            sqlite3_close_v2(db)
        }
    }

    static func toEpochMs(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1000.0).rounded())
    }

    static func fromEpochMs(_ ms: Int64) -> Date {
        Date(timeIntervalSince1970: Double(ms) / 1000.0)
    }

    func applyFileProtection() {
        let fm = FileManager.default
        let paths = [storageURL.path, storageURL.path + "-wal", storageURL.path + "-shm"]
        for path in paths where fm.fileExists(atPath: path) {
            try? fm.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: path)
        }
    }

    private func configureAndMigrate() throws {
        try exec("""
            PRAGMA journal_mode = WAL;
            PRAGMA synchronous = FULL;
            PRAGMA foreign_keys = ON;
            PRAGMA busy_timeout = 5000;
            PRAGMA secure_delete = ON;
            CREATE TABLE IF NOT EXISTS captures (
                id TEXT PRIMARY KEY NOT NULL,
                request_id TEXT NOT NULL UNIQUE,
                raw_text TEXT NOT NULL,
                occurred_at_ms INTEGER,
                original_tz_id TEXT NOT NULL,
                original_utc_offset_s INTEGER NOT NULL,
                received_at_ms INTEGER NOT NULL
            );
            CREATE TABLE IF NOT EXISTS events (
                id TEXT PRIMARY KEY NOT NULL,
                capture_id TEXT NOT NULL REFERENCES captures(id),
                summary TEXT NOT NULL,
                occurred_at_ms INTEGER,
                original_tz_id TEXT NOT NULL,
                original_utc_offset_s INTEGER NOT NULL,
                received_at_ms INTEGER NOT NULL,
                seq INTEGER NOT NULL,
                current_version INTEGER NOT NULL DEFAULT 1
            );
            CREATE TABLE IF NOT EXISTS event_versions (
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
            CREATE INDEX IF NOT EXISTS idx_event_versions_event ON event_versions(event_id, version_number);
            CREATE TABLE IF NOT EXISTS receipts (
                id TEXT PRIMARY KEY NOT NULL,
                capture_id TEXT NOT NULL REFERENCES captures(id),
                event_id TEXT NOT NULL REFERENCES events(id),
                request_id TEXT NOT NULL,
                status TEXT NOT NULL,
                saved_at_ms INTEGER NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_events_order ON events(occurred_at_ms DESC, seq DESC);
            CREATE INDEX IF NOT EXISTS idx_events_seq ON events(seq DESC);
            CREATE INDEX IF NOT EXISTS idx_captures_request_id ON captures(request_id);
            CREATE TABLE IF NOT EXISTS space_sources (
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
            CREATE TABLE IF NOT EXISTS space_entries (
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
            CREATE TABLE IF NOT EXISTS space_search_index (
                source_id TEXT NOT NULL,
                entry_id TEXT NOT NULL,
                haystack TEXT NOT NULL,
                PRIMARY KEY (source_id, entry_id)
            );
            CREATE INDEX IF NOT EXISTS idx_space_entries_source ON space_entries(source_id, seq);
            CREATE INDEX IF NOT EXISTS idx_space_search_source ON space_search_index(source_id);
        """)
        try migrateEventVersionsIfNeeded()
        try createLocalResultTablesIfNeeded()
        try createSavedLinkTablesIfNeeded()
        try createPhotoReviewTablesIfNeeded()
        try createQuickCoffeeTablesIfNeeded()
        try createNoteParseTablesIfNeeded()
        try createMatterTablesIfNeeded()
        try createSpendTablesIfNeeded()
        try createScreenshotTablesIfNeeded()
        try createPlaceTablesIfNeeded()
        try createStageReviewTablesIfNeeded()
        try createTodayTablesIfNeeded()
        try createExperimentTablesIfNeeded()
        try createDeviceAssetsTablesIfNeeded()
        try createSpendAskTablesIfNeeded()
        try createPreferenceMemoryTablesIfNeeded()
        try createResearchBriefTablesIfNeeded()
        try createPairedExchangeTablesIfNeeded()
        try createPrivacyMetaTablesIfNeeded()
    }

    /// Quick coffee tables are additive: archives from earlier tickets gain an empty table on open
    /// without touching captures, events, local results, sources, saved links or photo cache.
    private func createQuickCoffeeTablesIfNeeded() throws {
        try exec("""
            CREATE TABLE IF NOT EXISTS quick_coffee_logs (
                id TEXT PRIMARY KEY NOT NULL,
                request_id TEXT NOT NULL UNIQUE,
                occurred_at_ms INTEGER NOT NULL,
                original_tz_id TEXT NOT NULL,
                original_utc_offset_s INTEGER NOT NULL,
                occurred_day TEXT NOT NULL CHECK (length(trim(occurred_day)) > 0),
                received_at_ms INTEGER NOT NULL,
                caffeine_mg INTEGER CHECK (caffeine_mg IS NULL OR caffeine_mg > 0),
                state TEXT NOT NULL CHECK (state IN ('confirmed', 'undone')),
                revision INTEGER NOT NULL CHECK (revision >= 1),
                seq INTEGER NOT NULL,
                created_at_ms INTEGER NOT NULL,
                updated_at_ms INTEGER NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_quick_coffee_logs_day ON quick_coffee_logs(occurred_day, state);
            """)
    }

    /// Photo review tables are additive: archives from earlier tickets gain empty tables on open
    /// without touching existing captures, events, local results, sources or saved links.
    private func createPhotoReviewTablesIfNeeded() throws {
        try exec("""
            CREATE TABLE IF NOT EXISTS photo_recommendations (
                day TEXT PRIMARY KEY NOT NULL,
                photo_local_identifier TEXT NOT NULL CHECK (length(trim(photo_local_identifier)) > 0),
                reason_code TEXT NOT NULL CHECK (length(trim(reason_code)) > 0),
                source TEXT NOT NULL CHECK (source IN ('automatic', 'user_replaced'))
            );
            CREATE TABLE IF NOT EXISTS photo_hidden_days (
                day TEXT PRIMARY KEY NOT NULL
            );
            """)
    }

    /// Saved-link tables are additive: archives created by PA-01/03/04/05 gain empty tables on
    /// open without touching existing captures, events, versions, receipts, local results or sources.
    private func createSavedLinkTablesIfNeeded() throws {
        try exec("""
            CREATE TABLE IF NOT EXISTS saved_links (
                id TEXT PRIMARY KEY NOT NULL,
                url TEXT NOT NULL,
                source TEXT NOT NULL,
                received_at_ms INTEGER NOT NULL,
                imported_at_ms INTEGER NOT NULL,
                seq INTEGER NOT NULL,
                excerpt_version INTEGER NOT NULL DEFAULT 1,
                brief_sendable INTEGER NOT NULL DEFAULT 1,
                CHECK (length(trim(url)) > 0)
            );
            CREATE TABLE IF NOT EXISTS saved_link_excerpts (
                id TEXT PRIMARY KEY NOT NULL,
                link_id TEXT NOT NULL REFERENCES saved_links(id),
                request_id TEXT NOT NULL,
                text TEXT NOT NULL,
                received_at_ms INTEGER NOT NULL,
                seq INTEGER NOT NULL,
                CHECK (length(trim(text)) > 0)
            );
            CREATE INDEX IF NOT EXISTS idx_saved_link_excerpts_link ON saved_link_excerpts(link_id, seq);
            CREATE TABLE IF NOT EXISTS saved_link_requests (
                request_id TEXT PRIMARY KEY NOT NULL,
                link_id TEXT NOT NULL REFERENCES saved_links(id),
                mode TEXT NOT NULL,
                imported_at_ms INTEGER NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_saved_links_url ON saved_links(url);
            CREATE INDEX IF NOT EXISTS idx_saved_links_seq ON saved_links(seq DESC);
            """)
        if try !tableColumnNames("saved_links").contains("excerpt_version") {
            try exec("ALTER TABLE saved_links ADD COLUMN excerpt_version INTEGER NOT NULL DEFAULT 1;")
        }
        if try !tableColumnNames("saved_links").contains("brief_sendable") {
            try exec("ALTER TABLE saved_links ADD COLUMN brief_sendable INTEGER NOT NULL DEFAULT 1;")
        }
    }

    /// Local result tables are additive: databases created by PA-01/PA-03/PA-04 gain empty tables on
    /// open without touching existing captures, events, versions, receipts or space sources.
    private func createLocalResultTablesIfNeeded() throws {
        try exec("""
            CREATE TABLE IF NOT EXISTS local_results (
                id TEXT PRIMARY KEY NOT NULL,
                entry_id TEXT NOT NULL REFERENCES events(id),
                add_request_id TEXT NOT NULL,
                source_version_number INTEGER NOT NULL,
                category TEXT NOT NULL,
                value_cents INTEGER,
                cups INTEGER,
                promise_text TEXT,
                state TEXT NOT NULL,
                revision INTEGER NOT NULL,
                seq INTEGER NOT NULL,
                created_at_ms INTEGER NOT NULL,
                updated_at_ms INTEGER NOT NULL,
                CHECK (
                    (category = 'expense_candidate' AND value_cents IS NOT NULL AND value_cents > 0 AND cups IS NULL AND promise_text IS NULL) OR
                    (category = 'coffee' AND cups IS NOT NULL AND cups > 0 AND value_cents IS NULL AND promise_text IS NULL) OR
                    (category = 'promise' AND promise_text IS NOT NULL AND length(trim(promise_text)) > 0 AND value_cents IS NULL AND cups IS NULL)
                ),
                CHECK (state IN ('suggested', 'confirmed', 'undone')),
                CHECK (revision >= 1),
                CHECK (source_version_number >= 1)
            );
            CREATE INDEX IF NOT EXISTS idx_local_results_entry ON local_results(entry_id, seq);
            CREATE INDEX IF NOT EXISTS idx_local_results_add_request ON local_results(add_request_id);
            CREATE TABLE IF NOT EXISTS local_result_receipts (
                id TEXT PRIMARY KEY NOT NULL,
                entry_id TEXT NOT NULL REFERENCES events(id),
                request_id TEXT NOT NULL UNIQUE,
                confirmed_at_ms INTEGER NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_local_result_receipts_entry ON local_result_receipts(entry_id, confirmed_at_ms DESC);
            CREATE TABLE IF NOT EXISTS local_result_receipt_items (
                receipt_id TEXT NOT NULL REFERENCES local_result_receipts(id),
                result_id TEXT NOT NULL REFERENCES local_results(id),
                seq INTEGER NOT NULL,
                PRIMARY KEY (receipt_id, result_id)
            );
            """)
        // Development archives built by an earlier PA-05 build carried a redundant confirmed_count
        // column that was written but never read; confirmedCount is derived from the receipt items.
        if try tableColumnNames("local_result_receipts").contains("confirmed_count") {
            try exec("ALTER TABLE local_result_receipts DROP COLUMN confirmed_count;")
        }
    }

    /// PA-01/PA-03 databases already contain `events` rows without `current_version` or version history.
    /// Their legacy shadow columns also declare `occurred_at_ms NOT NULL`, which would force a fabricated
    /// instant for pure-date/undated saves. Rebuild those tables with a nullable column, add
    /// `current_version`, and backfill version 1 from each legacy event row.
    private func migrateEventVersionsIfNeeded() throws {
        try migrateNullableOccurredAtIfNeeded()
        let columns = try tableColumnNames("events")
        if !columns.contains("current_version") {
            try exec("ALTER TABLE events ADD COLUMN current_version INTEGER NOT NULL DEFAULT 1;")
        }
        let missingVersionIds = try eventIdsMissingVersionOne()
        guard !missingVersionIds.isEmpty else { return }
        try withTransaction {
            for eventId in missingVersionIds {
                guard let legacy = try legacyEventFields(id: eventId) else { continue }
                let values = OccurrenceRowValues(
                    occurredAtMs: legacy.occurredAtMs,
                    timeZone: EventTimeZone(identifier: legacy.timeZoneId, utcOffsetSeconds: legacy.utcOffsetSeconds),
                    precision: .instant,
                    occurredDay: nil
                )
                try insertVersionRow(
                    versionId: UUID().uuidString,
                    eventId: eventId,
                    versionNumber: 1,
                    values: values,
                    createdAtMs: legacy.receivedAtMs
                )
            }
        }
    }

    private struct ColumnInfo {
        let name: String
        let notNull: Bool
    }

    private func tableColumnInfo(_ table: String) throws -> [ColumnInfo] {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA table_info(\(table));", -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        var columns: [ColumnInfo] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let name = columnText(stmt, 1) {
                columns.append(ColumnInfo(name: name, notNull: sqlite3_column_int64(stmt, 3) != 0))
            }
        }
        return columns
    }

    private func migrateNullableOccurredAtIfNeeded() throws {
        let captureColumns = try tableColumnInfo("captures")
        let eventColumns = try tableColumnInfo("events")
        let rebuildCaptures = captureColumns.first(where: { $0.name == "occurred_at_ms" })?.notNull ?? false
        let rebuildEvents = eventColumns.first(where: { $0.name == "occurred_at_ms" })?.notNull ?? false
        guard rebuildCaptures || rebuildEvents else { return }
        let hasCurrentVersion = eventColumns.contains { $0.name == "current_version" }

        // Table rebuild follows SQLite's recommended procedure: foreign keys off outside the transaction,
        // copy into a new table, drop the old one, rename, and recreate indexes.
        try exec("PRAGMA foreign_keys = OFF;")
        try exec("PRAGMA legacy_alter_table = ON;")
        do {
            try withTransaction {
                if rebuildCaptures {
                    try exec("""
                        CREATE TABLE captures_migrated (
                            id TEXT PRIMARY KEY NOT NULL,
                            request_id TEXT NOT NULL UNIQUE,
                            raw_text TEXT NOT NULL,
                            occurred_at_ms INTEGER,
                            original_tz_id TEXT NOT NULL,
                            original_utc_offset_s INTEGER NOT NULL,
                            received_at_ms INTEGER NOT NULL
                        );
                        INSERT INTO captures_migrated
                            (id, request_id, raw_text, occurred_at_ms, original_tz_id, original_utc_offset_s, received_at_ms)
                            SELECT id, request_id, raw_text, occurred_at_ms, original_tz_id, original_utc_offset_s, received_at_ms
                            FROM captures;
                        DROP TABLE captures;
                        ALTER TABLE captures_migrated RENAME TO captures;
                        CREATE INDEX IF NOT EXISTS idx_captures_request_id ON captures(request_id);
                        """)
                }
                if rebuildEvents {
                    let columns = hasCurrentVersion
                        ? "id, capture_id, summary, occurred_at_ms, original_tz_id, original_utc_offset_s, received_at_ms, seq, current_version"
                        : "id, capture_id, summary, occurred_at_ms, original_tz_id, original_utc_offset_s, received_at_ms, seq"
                    try exec("""
                        CREATE TABLE events_migrated (
                            id TEXT PRIMARY KEY NOT NULL,
                            capture_id TEXT NOT NULL REFERENCES captures(id),
                            summary TEXT NOT NULL,
                            occurred_at_ms INTEGER,
                            original_tz_id TEXT NOT NULL,
                            original_utc_offset_s INTEGER NOT NULL,
                            received_at_ms INTEGER NOT NULL,
                            seq INTEGER NOT NULL,
                            current_version INTEGER NOT NULL DEFAULT 1
                        );
                        INSERT INTO events_migrated (\(columns))
                            SELECT \(columns) FROM events;
                        DROP TABLE events;
                        ALTER TABLE events_migrated RENAME TO events;
                        CREATE INDEX IF NOT EXISTS idx_events_order ON events(occurred_at_ms DESC, seq DESC);
                        CREATE INDEX IF NOT EXISTS idx_events_seq ON events(seq DESC);
                        """)
                }
            }
        } catch {
            try? exec("PRAGMA legacy_alter_table = OFF;")
            try? exec("PRAGMA foreign_keys = ON;")
            throw error
        }
        try exec("PRAGMA legacy_alter_table = OFF;")
        try exec("PRAGMA foreign_keys = ON;")
    }

    func tableColumnNames(_ table: String) throws -> [String] {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA table_info(\(table));", -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        var names: [String] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let name = columnText(stmt, 1) {
                names.append(name)
            }
        }
        return names
    }

    private func eventIdsMissingVersionOne() throws -> [String] {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        let sql = """
            SELECT e.id
            FROM events e
            WHERE NOT EXISTS (
                SELECT 1 FROM event_versions v WHERE v.event_id = e.id AND v.version_number = 1
            );
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        var ids: [String] = []
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_ROW {
                if let id = columnText(stmt, 0) {
                    ids.append(id)
                }
            } else if step == SQLITE_DONE {
                break
            } else {
                throw TimelineStoreError.storageUnavailable(lastErrorMessage())
            }
        }
        return ids
    }

    private func legacyEventFields(id: String) throws -> (occurredAtMs: Int64, timeZoneId: String, utcOffsetSeconds: Int, receivedAtMs: Int64)? {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        let sql = """
            SELECT occurred_at_ms, original_tz_id, original_utc_offset_s, received_at_ms
            FROM events WHERE id = ? LIMIT 1;
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, id, -1, sqliteTransient)
        let step = sqlite3_step(stmt)
        guard step == SQLITE_ROW,
              let timeZoneId = columnText(stmt, 1) else {
            return nil
        }
        return (
            occurredAtMs: sqlite3_column_int64(stmt, 0),
            timeZoneId: timeZoneId,
            utcOffsetSeconds: Int(sqlite3_column_int64(stmt, 2)),
            receivedAtMs: sqlite3_column_int64(stmt, 3)
        )
    }

    public func saveCapture(rawText: String, requestId: String) throws -> SaveReceipt {
        let now = clock.now()
        return try saveCapture(rawText: rawText, requestId: requestId, occurrence: .instant(now))
    }

    public func saveCapture(rawText: String, requestId: String, occurrence: EventOccurrence) throws -> SaveReceipt {
        guard !rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw TimelineStoreError.emptyInput
        }

        lock.lock()
        defer { lock.unlock() }
        return try withTransaction {
            try saveCaptureLocked(rawText: rawText, requestId: requestId, occurrence: occurrence, consumeFault: true)
        }
    }

    func saveCaptureLocked(
        rawText: String,
        requestId: String,
        occurrence: EventOccurrence,
        consumeFault: Bool = true
    ) throws -> SaveReceipt {
        guard !rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw TimelineStoreError.emptyInput
        }
        if let existing = try queryExistingReceipt(requestId: requestId) {
            return existing
        }

        let now = clock.now()
        let tz = clock.currentTimeZone()
        let receivedAtMs = Self.toEpochMs(now)
        let values = Self.occurrenceRowValues(occurrence, timeZone: tz, referenceDate: now)
        let captureId = UUID()
        let eventId = UUID()
        let versionId = UUID()
        let receiptId = UUID()
        let summary = Self.makeSummary(from: rawText)
        let nextSeq = try queryNextSequence()

        try runStatement(
            """
            INSERT INTO captures (id, request_id, raw_text, occurred_at_ms, original_tz_id, original_utc_offset_s, received_at_ms)
            VALUES (?, ?, ?, ?, ?, ?, ?);
            """,
            bind: { stmt in
                sqlite3_bind_text(stmt, 1, captureId.uuidString, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 2, requestId, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 3, rawText, -1, sqliteTransient)
                bindOptionalInt64(stmt, 4, values.occurredAtMs)
                sqlite3_bind_text(stmt, 5, values.timeZone.identifier, -1, sqliteTransient)
                sqlite3_bind_int64(stmt, 6, Int64(values.timeZone.utcOffsetSeconds))
                sqlite3_bind_int64(stmt, 7, receivedAtMs)
            }
        )

        try runStatement(
            """
            INSERT INTO events (id, capture_id, summary, occurred_at_ms, original_tz_id, original_utc_offset_s, received_at_ms, seq, current_version)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, 1);
            """,
            bind: { stmt in
                sqlite3_bind_text(stmt, 1, eventId.uuidString, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 2, captureId.uuidString, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 3, summary, -1, sqliteTransient)
                bindOptionalInt64(stmt, 4, values.occurredAtMs)
                sqlite3_bind_text(stmt, 5, values.timeZone.identifier, -1, sqliteTransient)
                sqlite3_bind_int64(stmt, 6, Int64(values.timeZone.utcOffsetSeconds))
                sqlite3_bind_int64(stmt, 7, receivedAtMs)
                sqlite3_bind_int64(stmt, 8, nextSeq)
            }
        )

        try insertVersionRow(
            versionId: versionId.uuidString,
            eventId: eventId.uuidString,
            versionNumber: 1,
            values: values,
            createdAtMs: receivedAtMs
        )

        try runStatement(
            """
            INSERT INTO receipts (id, capture_id, event_id, request_id, status, saved_at_ms)
            VALUES (?, ?, ?, ?, ?, ?);
            """,
            bind: { stmt in
                sqlite3_bind_text(stmt, 1, receiptId.uuidString, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 2, captureId.uuidString, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 3, eventId.uuidString, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 4, requestId, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 5, ReceiptStatus.savedLocally.rawValue, -1, sqliteTransient)
                sqlite3_bind_int64(stmt, 6, receivedAtMs)
            }
        )

        if consumeFault, faultInjector.consumeFailureIfArmed() {
            throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
        }

        let entry = TimelineEntry(
            id: eventId,
            captureId: captureId,
            requestId: requestId,
            rawText: rawText,
            summary: summary,
            occurrence: occurrence,
            originalOccurrence: occurrence,
            originalTimeZone: values.timeZone,
            receivedAt: Self.fromEpochMs(receivedAtMs),
            receiptStatus: .savedLocally,
            currentVersionNumber: 1,
            highestVersionNumber: 1
        )
        return SaveReceipt(receiptId: receiptId, entry: entry, wasDeduplicated: false)
    }

    public func correctEntryDate(id: UUID, occurrence: EventOccurrence) throws -> TimelineEntry {
        lock.lock()
        defer { lock.unlock() }
        return try withTransaction {
            guard let existing = try currentEntryLocked(id: id) else {
                throw TimelineStoreError.entryNotFound
            }
            let now = clock.now()
            let nowMs = Self.toEpochMs(now)
            var values = Self.occurrenceRowValues(occurrence, timeZone: existing.resolvedTimeZone, referenceDate: now)
            // Corrections keep the original captured time zone and pure date precision per version.
            values.timeZone = occurrence.precision == .instant
                ? EventTimeZone(identifier: existing.originalTimeZoneId, utcOffsetSeconds: values.timeZone.utcOffsetSeconds)
                : existing.originalTimeZone
            let nextVersion = try maxVersionNumberLocked(eventId: id) + 1
            try insertVersionRow(
                versionId: UUID().uuidString,
                eventId: id.uuidString,
                versionNumber: nextVersion,
                values: values,
                createdAtMs: nowMs
            )
            try runStatement("UPDATE events SET current_version = ? WHERE id = ?;") { stmt in
                sqlite3_bind_int64(stmt, 1, Int64(nextVersion))
                sqlite3_bind_text(stmt, 2, id.uuidString, -1, sqliteTransient)
            }
            if faultInjector.consumeFailureIfArmed() {
                throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
            }
            guard let updated = try currentEntryLocked(id: id) else {
                throw TimelineStoreError.storageUnavailable("Corrupt timeline entry row in local archive")
            }
            return updated
        }
    }

    public func undoCorrection(id: UUID) throws -> TimelineEntry {
        lock.lock()
        defer { lock.unlock() }
        return try withTransaction {
            guard try currentEntryLocked(id: id) != nil else {
                throw TimelineStoreError.entryNotFound
            }
            // Undo only points back to version 1; it never creates a second event or another version row.
            try runStatement("UPDATE events SET current_version = 1 WHERE id = ?;") { stmt in
                sqlite3_bind_text(stmt, 1, id.uuidString, -1, sqliteTransient)
            }
            if faultInjector.consumeFailureIfArmed() {
                throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
            }
            guard let updated = try currentEntryLocked(id: id) else {
                throw TimelineStoreError.storageUnavailable("Corrupt timeline entry row in local archive")
            }
            return updated
        }
    }

    func validateLocalResultKind(_ kind: LocalResultKind) throws -> LocalResultKind {
        switch kind {
        case .expenseCandidate(let amountCents):
            guard amountCents > 0 else {
                throw TimelineStoreError.invalidLocalResult(kind.category.storageValidationMessage)
            }
            return kind
        case .coffee(let cups):
            guard cups > 0 else {
                throw TimelineStoreError.invalidLocalResult(kind.category.storageValidationMessage)
            }
            return kind
        case .promise(let text):
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                throw TimelineStoreError.invalidLocalResult(kind.category.storageValidationMessage)
            }
            return .promise(text: trimmed)
        }
    }

    public func addLocalResults(entryId: UUID, drafts: [LocalResultDraft], requestId: String) throws -> LocalResultsAddReceipt {
        lock.lock()
        defer { lock.unlock() }
        return try withTransaction {
            try addLocalResultsLocked(entryId: entryId, drafts: drafts, requestId: requestId, consumeFault: true)
        }
    }

    func addLocalResultsLocked(
        entryId: UUID,
        drafts: [LocalResultDraft],
        requestId: String,
        consumeFault: Bool = true
    ) throws -> LocalResultsAddReceipt {
        guard !drafts.isEmpty else {
            throw TimelineStoreError.emptyLocalResultBatch
        }
        var normalizedKinds: [LocalResultKind] = []
        var seenCategories = Set<LocalResultCategory>()
        for draft in drafts {
            let normalized = try validateLocalResultKind(draft.kind)
            guard seenCategories.insert(normalized.category).inserted else {
                throw TimelineStoreError.invalidLocalResult("同一批不能重复添加同类结果")
            }
            normalizedKinds.append(normalized)
        }

        if let existing = try localResultsByAddRequestLocked(requestId: requestId) {
            return LocalResultsAddReceipt(results: existing, wasDeduplicated: true)
        }
        guard let entry = try currentEntryLocked(id: entryId) else {
            throw TimelineStoreError.entryNotFound
        }
        let now = clock.now()
        let nowMs = Self.toEpochMs(now)
        var nextSeq = try queryNextLocalResultSequenceLocked()
        var created: [LocalResult] = []
        created.reserveCapacity(normalizedKinds.count)
        for kind in normalizedKinds {
            let id = UUID()
            let columns = kind.storageColumns
            try runStatement(
                """
                INSERT INTO local_results
                    (id, entry_id, add_request_id, source_version_number, category, value_cents, cups, promise_text, state, revision, seq, created_at_ms, updated_at_ms)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
                """,
                bind: { stmt in
                    sqlite3_bind_text(stmt, 1, id.uuidString, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 2, entryId.uuidString, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 3, requestId, -1, sqliteTransient)
                    sqlite3_bind_int64(stmt, 4, Int64(entry.currentVersionNumber))
                    sqlite3_bind_text(stmt, 5, columns.category.rawValue, -1, sqliteTransient)
                    self.bindOptionalInt64(stmt, 6, columns.valueCents)
                    self.bindOptionalInt64(stmt, 7, columns.cups)
                    if let promiseText = columns.promiseText {
                        sqlite3_bind_text(stmt, 8, promiseText, -1, sqliteTransient)
                    } else {
                        sqlite3_bind_null(stmt, 8)
                    }
                    sqlite3_bind_text(stmt, 9, LocalResultState.suggested.rawValue, -1, sqliteTransient)
                    sqlite3_bind_int64(stmt, 10, 1)
                    sqlite3_bind_int64(stmt, 11, nextSeq)
                    sqlite3_bind_int64(stmt, 12, nowMs)
                    sqlite3_bind_int64(stmt, 13, nowMs)
                }
            )
            nextSeq += 1
            created.append(
                LocalResult(
                    id: id,
                    entryId: entryId,
                    sourceVersionNumber: entry.currentVersionNumber,
                    kind: kind,
                    state: .suggested,
                    revision: 1,
                    createdAt: now,
                    updatedAt: now
                )
            )
        }
        if consumeFault, faultInjector.consumeFailureIfArmed() {
            throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
        }
        return LocalResultsAddReceipt(results: created, wasDeduplicated: false)
    }

    public func editLocalResult(_ guardToken: LocalResultGuard, kind: LocalResultKind) throws -> LocalResult {
        let normalized = try validateLocalResultKind(kind)
        let id = guardToken.id
        lock.lock()
        defer { lock.unlock() }
        return try withTransaction {
            guard let existing = try localResultLocked(id: id) else {
                throw TimelineStoreError.localResultNotFound
            }
            guard existing.state == .suggested else {
                throw TimelineStoreError.localResultNotEditable
            }
            guard existing.revision == guardToken.expectedRevision else {
                throw TimelineStoreError.staleLocalResultRevision
            }
            guard normalized.category == existing.category else {
                throw TimelineStoreError.invalidLocalResult("不能改变结果类别")
            }
            let nowMs = Self.toEpochMs(clock.now())
            let columns = normalized.storageColumns
            try runStatement(
                """
                UPDATE local_results
                SET category = ?, value_cents = ?, cups = ?, promise_text = ?, revision = revision + 1, updated_at_ms = ?
                WHERE id = ?;
                """,
                bind: { stmt in
                    sqlite3_bind_text(stmt, 1, columns.category.rawValue, -1, sqliteTransient)
                    self.bindOptionalInt64(stmt, 2, columns.valueCents)
                    self.bindOptionalInt64(stmt, 3, columns.cups)
                    if let promiseText = columns.promiseText {
                        sqlite3_bind_text(stmt, 4, promiseText, -1, sqliteTransient)
                    } else {
                        sqlite3_bind_null(stmt, 4)
                    }
                    sqlite3_bind_int64(stmt, 5, nowMs)
                    sqlite3_bind_text(stmt, 6, id.uuidString, -1, sqliteTransient)
                }
            )
            if faultInjector.consumeFailureIfArmed() {
                throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
            }
            guard let updated = try localResultLocked(id: id) else {
                throw TimelineStoreError.storageUnavailable("Corrupt local result row in local archive")
            }
            return updated
        }
    }

    public func rejectLocalResult(_ guardToken: LocalResultGuard) throws {
        let id = guardToken.id
        lock.lock()
        defer { lock.unlock() }
        try withTransaction {
            guard let existing = try localResultLocked(id: id) else {
                throw TimelineStoreError.localResultNotFound
            }
            guard existing.state == .suggested else {
                throw TimelineStoreError.localResultNotEditable
            }
            guard existing.revision == guardToken.expectedRevision else {
                throw TimelineStoreError.staleLocalResultRevision
            }
            try runStatement("DELETE FROM local_results WHERE id = ?;") { stmt in
                sqlite3_bind_text(stmt, 1, id.uuidString, -1, sqliteTransient)
            }
            if faultInjector.consumeFailureIfArmed() {
                throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
            }
        }
    }

    public func confirmLocalResults(entryId: UUID, items: [LocalResultGuard], requestId: String) throws -> LocalConfirmationReceipt {
        lock.lock()
        defer { lock.unlock() }
        return try withTransaction {
            try confirmLocalResultsLocked(entryId: entryId, items: items, requestId: requestId, consumeFault: true)
        }
    }

    func confirmLocalResultsLocked(
        entryId: UUID,
        items: [LocalResultGuard],
        requestId: String,
        consumeFault: Bool = true
    ) throws -> LocalConfirmationReceipt {
        guard !items.isEmpty else {
            throw TimelineStoreError.emptyLocalResultBatch
        }
        guard Set(items.map(\.id)).count == items.count else {
            throw TimelineStoreError.invalidLocalResult("确认项不能重复")
        }

        if let existing = try existingReceiptByRequestLocked(requestId: requestId) {
            return existing
        }
        guard try currentEntryLocked(id: entryId) != nil else {
            throw TimelineStoreError.entryNotFound
        }
        var pending: [LocalResult] = []
        pending.reserveCapacity(items.count)
        for item in items {
            guard let result = try localResultLocked(id: item.id), result.entryId == entryId else {
                throw TimelineStoreError.localResultNotFound
            }
            guard result.state == .suggested else {
                throw TimelineStoreError.localResultNotEditable
            }
            guard result.revision == item.expectedRevision else {
                throw TimelineStoreError.staleLocalResultRevision
            }
            pending.append(result)
        }
        let now = clock.now()
        let nowMs = Self.toEpochMs(now)
        let receiptId = UUID()
        for result in pending {
            try runStatement(
                "UPDATE local_results SET state = ?, revision = revision + 1, updated_at_ms = ? WHERE id = ?;"
            ) { stmt in
                sqlite3_bind_text(stmt, 1, LocalResultState.confirmed.rawValue, -1, sqliteTransient)
                sqlite3_bind_int64(stmt, 2, nowMs)
                sqlite3_bind_text(stmt, 3, result.id.uuidString, -1, sqliteTransient)
            }
        }
        try runStatement(
            "INSERT INTO local_result_receipts (id, entry_id, request_id, confirmed_at_ms) VALUES (?, ?, ?, ?);"
        ) { stmt in
            sqlite3_bind_text(stmt, 1, receiptId.uuidString, -1, sqliteTransient)
            sqlite3_bind_text(stmt, 2, entryId.uuidString, -1, sqliteTransient)
            sqlite3_bind_text(stmt, 3, requestId, -1, sqliteTransient)
            sqlite3_bind_int64(stmt, 4, nowMs)
        }
        for (index, result) in pending.enumerated() {
            try runStatement(
                "INSERT INTO local_result_receipt_items (receipt_id, result_id, seq) VALUES (?, ?, ?);"
            ) { stmt in
                sqlite3_bind_text(stmt, 1, receiptId.uuidString, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 2, result.id.uuidString, -1, sqliteTransient)
                sqlite3_bind_int64(stmt, 3, Int64(index))
            }
        }
        if consumeFault, faultInjector.consumeFailureIfArmed() {
            throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
        }
        let confirmed = try receiptResultsLocked(receiptId: receiptId.uuidString)
        return LocalConfirmationReceipt(
            id: receiptId,
            entryId: entryId,
            requestId: requestId,
            confirmedAt: now,
            confirmedResults: confirmed,
            wasDeduplicated: false
        )
    }

    public func undoLocalResult(_ guardToken: LocalResultGuard) throws -> LocalResult {
        let id = guardToken.id
        lock.lock()
        defer { lock.unlock() }
        return try withTransaction {
            guard let existing = try localResultLocked(id: id) else {
                throw TimelineStoreError.localResultNotFound
            }
            // Undo is idempotent: a result that is already undone converges to the same state and
            // never subtracts counts or pending-review value a second time.
            if existing.state == .undone {
                return existing
            }
            guard existing.state == .confirmed else {
                throw TimelineStoreError.localResultNotEditable
            }
            guard existing.revision == guardToken.expectedRevision else {
                throw TimelineStoreError.staleLocalResultRevision
            }
            let nowMs = Self.toEpochMs(clock.now())
            try runStatement(
                "UPDATE local_results SET state = ?, revision = revision + 1, updated_at_ms = ? WHERE id = ?;"
            ) { stmt in
                sqlite3_bind_text(stmt, 1, LocalResultState.undone.rawValue, -1, sqliteTransient)
                sqlite3_bind_int64(stmt, 2, nowMs)
                sqlite3_bind_text(stmt, 3, id.uuidString, -1, sqliteTransient)
            }
            if existing.category == .promise {
                try pauseLinkedMatterForUndoneSourceLocked(localResultId: id, nowMs: nowMs)
            } else if existing.category == .expenseCandidate {
                try detachSpendLinkForUndoneCandidateLocked(localResultId: id, nowMs: nowMs)
            }
            if faultInjector.consumeFailureIfArmed() {
                throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
            }
            guard let updated = try localResultLocked(id: id) else {
                throw TimelineStoreError.storageUnavailable("Corrupt local result row in local archive")
            }
            return updated
        }
    }

    public func fetchLocalResults(entryId: UUID) throws -> [LocalResult] {
        lock.lock()
        defer { lock.unlock() }
        return try queryLocalResultsLocked(whereClause: "WHERE entry_id = ?") { stmt in
            sqlite3_bind_text(stmt, 1, entryId.uuidString, -1, sqliteTransient)
        }
    }

    public func fetchAllLocalResults() throws -> [LocalResult] {
        lock.lock()
        defer { lock.unlock() }
        return try queryLocalResultsLocked(whereClause: nil, bind: nil)
    }

    public func fetchReceipts(entryId: UUID) throws -> [LocalConfirmationReceipt] {
        lock.lock()
        defer { lock.unlock() }
        return try queryReceiptsLocked(whereClause: "WHERE entry_id = ?") { stmt in
            sqlite3_bind_text(stmt, 1, entryId.uuidString, -1, sqliteTransient)
        }
    }

    public func fetchAllReceipts() throws -> [LocalConfirmationReceipt] {
        lock.lock()
        defer { lock.unlock() }
        return try queryReceiptsLocked(whereClause: nil, bind: nil)
    }

    // MARK: - Saved links (PA-12)

    public func importSharedLink(_ handoff: SharedLinkHandoff) throws -> SavedLinkImportOutcome {
        guard handoff.version == SharedLinkHandoff.currentVersion else {
            throw TimelineStoreError.invalidSharedLink(ShareHandoffError.unsupportedVersion.displayMessage)
        }
        let validatedURL: String
        do {
            validatedURL = try SharedLinkValidator.validate(urlText: handoff.url)
        } catch let error as ShareHandoffError {
            throw TimelineStoreError.invalidSharedLink(error.displayMessage)
        }
        let resolvedSource = SharedLinkPresentation.resolvedSource(from: handoff.source, for: validatedURL)
        let excerpt = handoff.excerpt.trimmingCharacters(in: .whitespacesAndNewlines)
        let nowMs = Self.toEpochMs(clock.now())

        lock.lock()
        defer { lock.unlock() }
        return try withTransaction {
            if let existingLinkId = try savedLinkRequestLinkIdLocked(requestId: handoff.requestId) {
                guard let existing = try savedLinkLocked(id: existingLinkId) else {
                    throw TimelineStoreError.storageUnavailable("Corrupt saved link request row")
                }
                return SavedLinkImportOutcome(link: existing, wasReplay: true)
            }

            var targetLinkId: UUID?

            if handoff.mode == .appendExisting {
                var existing: SavedLink?
                if let rawId = handoff.existingLinkId,
                   let uuid = UUID(uuidString: rawId),
                   let candidate = try savedLinkLocked(id: uuid),
                   candidate.url == validatedURL {
                    existing = candidate
                } else {
                    existing = try latestSavedLinkLocked(url: validatedURL)
                }
                if let existing {
                    if !excerpt.isEmpty {
                        let nextExcerptSeq = try nextSavedLinkExcerptSequenceLocked(linkId: existing.id.uuidString)
                        try insertSavedLinkExcerptLocked(
                            linkId: existing.id.uuidString,
                            requestId: handoff.requestId,
                            text: excerpt,
                            receivedAtMs: handoff.createdAtMs,
                            seq: nextExcerptSeq
                        )
                        try runStatement(
                            "UPDATE saved_links SET excerpt_version = excerpt_version + 1 WHERE id = ?;"
                        ) { stmt in
                            sqlite3_bind_text(stmt, 1, existing.id.uuidString, -1, sqliteTransient)
                        }
                        try bumpBriefSourceEpochLocked()
                    }
                    try insertSavedLinkRequestLocked(
                        requestId: handoff.requestId,
                        linkId: existing.id.uuidString,
                        mode: handoff.mode,
                        importedAtMs: nowMs
                    )
                    targetLinkId = existing.id
                }
            }

            if targetLinkId == nil {
                let newId = UUID()
                let nextSeq = try nextSavedLinkSequenceLocked()
                try insertSavedLinkLocked(
                    id: newId,
                    url: validatedURL,
                    source: resolvedSource,
                    receivedAtMs: handoff.createdAtMs,
                    importedAtMs: nowMs,
                    seq: nextSeq
                )
                if !excerpt.isEmpty {
                    try insertSavedLinkExcerptLocked(
                        linkId: newId.uuidString,
                        requestId: handoff.requestId,
                        text: excerpt,
                        receivedAtMs: handoff.createdAtMs,
                        seq: 1
                    )
                }
                try insertSavedLinkRequestLocked(
                    requestId: handoff.requestId,
                    linkId: newId.uuidString,
                    mode: handoff.mode,
                    importedAtMs: nowMs
                )
                targetLinkId = newId
            }

            if faultInjector.consumeFailureIfArmed() {
                throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
            }

            guard let linkId = targetLinkId, let saved = try savedLinkLocked(id: linkId) else {
                throw TimelineStoreError.storageUnavailable("Corrupt saved link row")
            }
            return SavedLinkImportOutcome(link: saved, wasReplay: false)
        }
    }

    public func fetchSavedLinks() throws -> [SavedLink] {
        lock.lock()
        defer { lock.unlock() }
        return try querySavedLinksLocked(whereClause: nil, bind: nil)
    }

    public func fetchSavedLink(id: UUID) throws -> SavedLink? {
        lock.lock()
        defer { lock.unlock() }
        return try savedLinkLocked(id: id)
    }

    public func searchSavedLinks(query: String) throws -> [SavedLink] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let all = try fetchSavedLinks()
        guard !trimmed.isEmpty else { return all }
        return all.filter { link in
            link.url.localizedCaseInsensitiveContains(trimmed)
                || link.source.localizedCaseInsensitiveContains(trimmed)
                || link.excerpts.contains { $0.text.localizedCaseInsensitiveContains(trimmed) }
        }
    }

    private func savedLinkRequestLinkIdLocked(requestId: String) throws -> UUID? {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT link_id FROM saved_link_requests WHERE request_id = ?;", -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, requestId, -1, sqliteTransient)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        guard let text = columnText(stmt, 0) else { return nil }
        return UUID(uuidString: text)
    }

    func savedLinkLocked(id: UUID) throws -> SavedLink? {
        try querySavedLinksLocked(whereClause: "WHERE id = ?") { stmt in
            sqlite3_bind_text(stmt, 1, id.uuidString, -1, sqliteTransient)
        }.first
    }

    private func latestSavedLinkLocked(url: String) throws -> SavedLink? {
        try querySavedLinksLocked(
            whereClause: "WHERE url = ? ORDER BY seq DESC LIMIT 1",
            bind: { stmt in
                sqlite3_bind_text(stmt, 1, url, -1, sqliteTransient)
            }
        ).first
    }

    private func querySavedLinksLocked(
        whereClause: String?,
        bind: ((OpaquePointer) -> Void)?
    ) throws -> [SavedLink] {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        let sql = """
            SELECT id, url, source, received_at_ms, imported_at_ms, seq, excerpt_version, brief_sendable
            FROM saved_links
            \(whereClause ?? "ORDER BY seq DESC")
            ;
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        bind?(stmt)

        var partials: [(id: UUID, url: String, source: String, receivedAt: Date, excerptVersion: Int, isSendableByUser: Bool)] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let idText = columnText(stmt, 0),
                  let id = UUID(uuidString: idText),
                  let url = columnText(stmt, 1),
                  let source = columnText(stmt, 2) else {
                throw TimelineStoreError.storageUnavailable("Corrupt saved link row in local archive")
            }
            let receivedAt = Self.fromEpochMs(sqlite3_column_int64(stmt, 3))
            let excerptVersion = max(1, Int(sqlite3_column_int64(stmt, 6)))
            let isSendableByUser = sqlite3_column_int64(stmt, 7) != 0
            partials.append((id, url, source, receivedAt, excerptVersion, isSendableByUser))
        }
        return try partials.map { partial in
            let excerpts = try savedLinkExcerptsLocked(linkId: partial.id.uuidString)
            return SavedLink(
                id: partial.id,
                url: partial.url,
                source: partial.source,
                receivedAt: partial.receivedAt,
                excerpts: excerpts,
                excerptVersion: partial.excerptVersion,
                isSendableByUser: partial.isSendableByUser
            )
        }
    }

    private func savedLinkExcerptsLocked(linkId: String) throws -> [SavedLinkExcerpt] {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        let sql = """
            SELECT id, text, received_at_ms
            FROM saved_link_excerpts
            WHERE link_id = ?
            ORDER BY seq ASC;
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, linkId, -1, sqliteTransient)
        var excerpts: [SavedLinkExcerpt] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let idText = columnText(stmt, 0),
                  let id = UUID(uuidString: idText),
                  let text = columnText(stmt, 1) else {
                throw TimelineStoreError.storageUnavailable("Corrupt saved link excerpt row in local archive")
            }
            let receivedAt = Self.fromEpochMs(sqlite3_column_int64(stmt, 2))
            excerpts.append(SavedLinkExcerpt(id: id, text: text, receivedAt: receivedAt))
        }
        return excerpts
    }

    private func nextSavedLinkSequenceLocked() throws -> Int64 {
        try nextSequenceLocked(table: "saved_links") { .storageUnavailable($0) }
    }

    private func nextSavedLinkExcerptSequenceLocked(linkId: String) throws -> Int64 {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT COALESCE(MAX(seq), 0) + 1 FROM saved_link_excerpts WHERE link_id = ?;", -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, linkId, -1, sqliteTransient)
        guard sqlite3_step(stmt) == SQLITE_ROW else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        return sqlite3_column_int64(stmt, 0)
    }

    private func insertSavedLinkLocked(
        id: UUID,
        url: String,
        source: String,
        receivedAtMs: Int64,
        importedAtMs: Int64,
        seq: Int64
    ) throws {
        try runStatement(
            """
            INSERT INTO saved_links (id, url, source, received_at_ms, imported_at_ms, seq)
            VALUES (?, ?, ?, ?, ?, ?);
            """,
            bind: { stmt in
                sqlite3_bind_text(stmt, 1, id.uuidString, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 2, url, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 3, source, -1, sqliteTransient)
                sqlite3_bind_int64(stmt, 4, receivedAtMs)
                sqlite3_bind_int64(stmt, 5, importedAtMs)
                sqlite3_bind_int64(stmt, 6, seq)
            }
        )
    }

    private func insertSavedLinkExcerptLocked(
        linkId: String,
        requestId: String,
        text: String,
        receivedAtMs: Int64,
        seq: Int64
    ) throws {
        try runStatement(
            """
            INSERT INTO saved_link_excerpts (id, link_id, request_id, text, received_at_ms, seq)
            VALUES (?, ?, ?, ?, ?, ?);
            """,
            bind: { stmt in
                sqlite3_bind_text(stmt, 1, UUID().uuidString, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 2, linkId, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 3, requestId, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 4, text, -1, sqliteTransient)
                sqlite3_bind_int64(stmt, 5, receivedAtMs)
                sqlite3_bind_int64(stmt, 6, seq)
            }
        )
    }

    private func insertSavedLinkRequestLocked(
        requestId: String,
        linkId: String,
        mode: SharedLinkReshareMode,
        importedAtMs: Int64
    ) throws {
        try runStatement(
            """
            INSERT INTO saved_link_requests (request_id, link_id, mode, imported_at_ms)
            VALUES (?, ?, ?, ?);
            """,
            bind: { stmt in
                sqlite3_bind_text(stmt, 1, requestId, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 2, linkId, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 3, mode.rawValue, -1, sqliteTransient)
                sqlite3_bind_int64(stmt, 4, importedAtMs)
            }
        )
    }

    func queryNextLocalResultSequenceLocked() throws -> Int64 {
        try nextSequenceLocked(table: "local_results") { .diskWriteFailed($0) }
    }

    func localResultsByAddRequestLocked(requestId: String) throws -> [LocalResult]? {
        let matches = try queryLocalResultsLocked(whereClause: "WHERE add_request_id = ?") { stmt in
            sqlite3_bind_text(stmt, 1, requestId, -1, sqliteTransient)
        }
        return matches.isEmpty ? nil : matches
    }

    func localResultLocked(id: UUID) throws -> LocalResult? {
        try queryLocalResultsLocked(whereClause: "WHERE id = ?") { stmt in
            sqlite3_bind_text(stmt, 1, id.uuidString, -1, sqliteTransient)
        }.first
    }

    func queryLocalResultsLocked(
        whereClause: String?,
        bind: ((OpaquePointer) -> Void)?
    ) throws -> [LocalResult] {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        let sql = """
            SELECT id, entry_id, source_version_number, category, value_cents, cups, promise_text, state, revision, created_at_ms, updated_at_ms
            FROM local_results
            \(whereClause ?? "")
            ORDER BY seq ASC;
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        bind?(stmt)
        var results: [LocalResult] = []
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_ROW {
                results.append(try decodeLocalResult(from: stmt, startColumn: 0))
            } else if step == SQLITE_DONE {
                break
            } else {
                throw TimelineStoreError.storageUnavailable(lastErrorMessage())
            }
        }
        return results
    }

    private func queryReceiptsLocked(
        whereClause: String?,
        bind: ((OpaquePointer) -> Void)?
    ) throws -> [LocalConfirmationReceipt] {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        let sql = """
            SELECT id, entry_id, request_id, confirmed_at_ms
            FROM local_result_receipts
            \(whereClause ?? "")
            ORDER BY confirmed_at_ms DESC, rowid DESC;
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        bind?(stmt)
        var rows: [(id: String, entryId: UUID, requestId: String, confirmedAt: Date)] = []
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_ROW {
                guard let idString = columnText(stmt, 0),
                      let entryString = columnText(stmt, 1),
                      let entryId = UUID(uuidString: entryString),
                      let requestId = columnText(stmt, 2) else {
                    throw TimelineStoreError.storageUnavailable("Corrupt local receipt row in local archive")
                }
                let atMs = sqlite3_column_int64(stmt, 3)
                rows.append((idString, entryId, requestId, Self.fromEpochMs(atMs)))
            } else if step == SQLITE_DONE {
                break
            } else {
                throw TimelineStoreError.storageUnavailable(lastErrorMessage())
            }
        }
        var receipts: [LocalConfirmationReceipt] = []
        receipts.reserveCapacity(rows.count)
        for row in rows {
            guard let receiptId = UUID(uuidString: row.id) else {
                throw TimelineStoreError.storageUnavailable("Corrupt local receipt row in local archive")
            }
            receipts.append(
                LocalConfirmationReceipt(
                    id: receiptId,
                    entryId: row.entryId,
                    requestId: row.requestId,
                    confirmedAt: row.confirmedAt,
                    confirmedResults: try receiptResultsLocked(receiptId: row.id),
                    wasDeduplicated: false
                )
            )
        }
        return receipts
    }

    func existingReceiptByRequestLocked(requestId: String) throws -> LocalConfirmationReceipt? {
        guard let existing = try queryReceiptsLocked(whereClause: "WHERE request_id = ?", bind: { stmt in
            sqlite3_bind_text(stmt, 1, requestId, -1, sqliteTransient)
        }).first else {
            return nil
        }
        return LocalConfirmationReceipt(
            id: existing.id,
            entryId: existing.entryId,
            requestId: existing.requestId,
            confirmedAt: existing.confirmedAt,
            confirmedResults: existing.confirmedResults,
            wasDeduplicated: true
        )
    }

    func receiptResultsLocked(receiptId: String) throws -> [LocalResult] {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        let sql = """
            SELECT r.id, r.entry_id, r.source_version_number, r.category, r.value_cents, r.cups, r.promise_text,
                   r.state, r.revision, r.created_at_ms, r.updated_at_ms
            FROM local_result_receipt_items i
            JOIN local_results r ON r.id = i.result_id
            WHERE i.receipt_id = ?
            ORDER BY i.seq ASC;
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, receiptId, -1, sqliteTransient)
        var results: [LocalResult] = []
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_ROW {
                results.append(try decodeLocalResult(from: stmt, startColumn: 0))
            } else if step == SQLITE_DONE {
                break
            } else {
                throw TimelineStoreError.storageUnavailable(lastErrorMessage())
            }
        }
        return results
    }

    private func decodeLocalResult(from stmt: OpaquePointer, startColumn: Int32) throws -> LocalResult {
        guard
            let idString = columnText(stmt, startColumn), let id = UUID(uuidString: idString),
            let entryString = columnText(stmt, startColumn + 1), let entryId = UUID(uuidString: entryString),
            let categoryRaw = columnText(stmt, startColumn + 3),
            let stateRaw = columnText(stmt, startColumn + 7),
            let state = LocalResultState(rawValue: stateRaw)
        else {
            throw TimelineStoreError.storageUnavailable("Corrupt local result row in local archive")
        }
        let valueCents: Int64? = sqlite3_column_type(stmt, startColumn + 4) == SQLITE_NULL
            ? nil
            : sqlite3_column_int64(stmt, startColumn + 4)
        let cups: Int64? = sqlite3_column_type(stmt, startColumn + 5) == SQLITE_NULL
            ? nil
            : sqlite3_column_int64(stmt, startColumn + 5)
        let promiseText = columnText(stmt, startColumn + 6)
        guard let kind = LocalResultKind.fromStorageColumns(
            categoryRaw: categoryRaw,
            valueCents: valueCents,
            cups: cups,
            promiseText: promiseText
        ) else {
            throw TimelineStoreError.storageUnavailable("Corrupt local result row in local archive")
        }
        let sourceVersion = Int(sqlite3_column_int64(stmt, startColumn + 2))
        let revision = Int(sqlite3_column_int64(stmt, startColumn + 8))
        let createdAtMs = sqlite3_column_int64(stmt, startColumn + 9)
        let updatedAtMs = sqlite3_column_int64(stmt, startColumn + 10)
        return LocalResult(
            id: id,
            entryId: entryId,
            sourceVersionNumber: sourceVersion,
            kind: kind,
            state: state,
            revision: revision,
            createdAt: Self.fromEpochMs(createdAtMs),
            updatedAt: Self.fromEpochMs(updatedAtMs)
        )
    }

    /// Runs `body` inside an immediate transaction, commits on success, rolls back on any error, and
    /// reapplies file protection after the commit.
    func withTransaction<T>(_ body: () throws -> T) throws -> T {
        try exec("BEGIN IMMEDIATE TRANSACTION;")
        do {
            let result = try body()
            try exec("COMMIT TRANSACTION;")
            applyFileProtection()
            return result
        } catch {
            try? exec("ROLLBACK TRANSACTION;")
            throw error
        }
    }

    func bindOptionalInt64(_ stmt: OpaquePointer, _ index: Int32, _ value: Int64?) {
        if let value {
            sqlite3_bind_int64(stmt, index, value)
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }

    struct OccurrenceRowValues {
        var occurredAtMs: Int64?
        var timeZone: EventTimeZone
        var precision: EventDatePrecision
        var occurredDay: String?
    }

    static func occurrenceRowValues(
        _ occurrence: EventOccurrence,
        timeZone: TimeZone,
        referenceDate: Date
    ) -> OccurrenceRowValues {
        switch occurrence {
        case .instant(let date):
            return OccurrenceRowValues(
                occurredAtMs: Self.toEpochMs(date),
                timeZone: EventTimeZone(timeZone: timeZone, at: date),
                precision: .instant,
                occurredDay: nil
            )
        case .dateOnly(let day):
            return OccurrenceRowValues(
                occurredAtMs: nil,
                timeZone: EventTimeZone(timeZone: timeZone, at: referenceDate),
                precision: .dateOnly,
                occurredDay: day.isoString
            )
        case .undated:
            return OccurrenceRowValues(
                occurredAtMs: nil,
                timeZone: EventTimeZone(timeZone: timeZone, at: referenceDate),
                precision: .undated,
                occurredDay: nil
            )
        }
    }

    func insertVersionRow(
        versionId: String,
        eventId: String,
        versionNumber: Int,
        values: OccurrenceRowValues,
        createdAtMs: Int64
    ) throws {
        try runStatement(
            """
            INSERT INTO event_versions
                (id, event_id, version_number, occurred_at_ms, original_tz_id, original_utc_offset_s, date_precision, occurred_day, created_at_ms)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);
            """,
            bind: { stmt in
                sqlite3_bind_text(stmt, 1, versionId, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 2, eventId, -1, sqliteTransient)
                sqlite3_bind_int64(stmt, 3, Int64(versionNumber))
                bindOptionalInt64(stmt, 4, values.occurredAtMs)
                sqlite3_bind_text(stmt, 5, values.timeZone.identifier, -1, sqliteTransient)
                sqlite3_bind_int64(stmt, 6, Int64(values.timeZone.utcOffsetSeconds))
                sqlite3_bind_text(stmt, 7, values.precision.rawValue, -1, sqliteTransient)
                if let occurredDay = values.occurredDay {
                    sqlite3_bind_text(stmt, 8, occurredDay, -1, sqliteTransient)
                } else {
                    sqlite3_bind_null(stmt, 8)
                }
                sqlite3_bind_int64(stmt, 9, createdAtMs)
            }
        )
    }

    private func maxVersionNumberLocked(eventId: UUID) throws -> Int {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT COALESCE(MAX(version_number), 1) FROM event_versions WHERE event_id = ?;", -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, eventId.uuidString, -1, sqliteTransient)
        guard sqlite3_step(stmt) == SQLITE_ROW else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        return Int(sqlite3_column_int64(stmt, 0))
    }

    func currentEntryLocked(id: UUID) throws -> TimelineEntry? {
        try queryEntries(whereClause: "WHERE e.id = ?") { stmt in
            sqlite3_bind_text(stmt, 1, id.uuidString, -1, sqliteTransient)
        }.first
    }

    public func fetchEntries() throws -> [TimelineEntry] {
        lock.lock()
        defer { lock.unlock() }
        return TimelineOrdering.sorted(try queryEntries(whereClause: nil, bind: nil))
    }

    public func fetchEntry(id: UUID) throws -> TimelineEntry? {
        lock.lock()
        defer { lock.unlock() }
        return try queryEntries(whereClause: "WHERE e.id = ?") { stmt in
            sqlite3_bind_text(stmt, 1, id.uuidString, -1, sqliteTransient)
        }.first
    }

    private func queryEntries(whereClause: String?, bind: ((OpaquePointer) -> Void)?) throws -> [TimelineEntry] {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        let sql = """
            SELECT e.id, e.capture_id, c.request_id, c.raw_text, e.summary,
                   v.occurred_at_ms, v.date_precision, v.occurred_day,
                   v1.original_tz_id, v1.original_utc_offset_s,
                   e.received_at_ms, r.status,
                   e.current_version,
                   (SELECT COALESCE(MAX(v2.version_number), 1) FROM event_versions v2 WHERE v2.event_id = e.id),
                   v1.occurred_at_ms, v1.date_precision, v1.occurred_day
            FROM events e
            JOIN captures c ON c.id = e.capture_id
            JOIN receipts r ON r.event_id = e.id
            JOIN event_versions v ON v.event_id = e.id AND v.version_number = e.current_version
            JOIN event_versions v1 ON v1.event_id = e.id AND v1.version_number = 1
            \(whereClause ?? "")
            ORDER BY e.occurred_at_ms DESC, e.seq DESC;
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        bind?(stmt)

        var result: [TimelineEntry] = []
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_ROW {
                result.append(try decodeEntry(from: stmt, startColumn: 0))
            } else if step == SQLITE_DONE {
                break
            } else {
                throw TimelineStoreError.storageUnavailable(lastErrorMessage())
            }
        }
        return result
    }

    func queryExistingReceipt(requestId: String) throws -> SaveReceipt? {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        let sql = """
            SELECT r.id, e.id
            FROM receipts r
            JOIN events e ON e.id = r.event_id
            JOIN captures c ON c.id = r.capture_id
            WHERE c.request_id = ?
            LIMIT 1;
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, requestId, -1, sqliteTransient)

        let step = sqlite3_step(stmt)
        guard step == SQLITE_ROW else {
            if step == SQLITE_DONE { return nil }
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        guard let receiptIdStr = columnText(stmt, 0), let receiptId = UUID(uuidString: receiptIdStr),
              let eventIdStr = columnText(stmt, 1), let eventId = UUID(uuidString: eventIdStr) else {
            throw TimelineStoreError.storageUnavailable("Corrupt receipt row in local archive")
        }
        guard let entry = try currentEntryLocked(id: eventId) else {
            throw TimelineStoreError.storageUnavailable("Corrupt receipt row in local archive")
        }
        return SaveReceipt(receiptId: receiptId, entry: entry, wasDeduplicated: true)
    }

    private func decodeEntry(from stmt: OpaquePointer, startColumn: Int32) throws -> TimelineEntry {
        guard
            let idStr = columnText(stmt, startColumn), let id = UUID(uuidString: idStr),
            let captureIdStr = columnText(stmt, startColumn + 1), let captureId = UUID(uuidString: captureIdStr),
            let requestId = columnText(stmt, startColumn + 2),
            let rawText = columnText(stmt, startColumn + 3),
            let summary = columnText(stmt, startColumn + 4),
            let tzId = columnText(stmt, startColumn + 8),
            let statusRaw = columnText(stmt, startColumn + 11),
            let status = ReceiptStatus(rawValue: statusRaw)
        else {
            throw TimelineStoreError.storageUnavailable("Corrupt timeline entry row in local archive")
        }
        let occurrence = try decodeOccurrence(from: stmt, atMsColumn: startColumn + 5, precisionColumn: startColumn + 6, dayColumn: startColumn + 7)
        let originalOccurrence = try decodeOccurrence(from: stmt, atMsColumn: startColumn + 14, precisionColumn: startColumn + 15, dayColumn: startColumn + 16)
        let utcOffset = Int(sqlite3_column_int64(stmt, startColumn + 9))
        let receivedAtMs = sqlite3_column_int64(stmt, startColumn + 10)
        let currentVersion = Int(sqlite3_column_int64(stmt, startColumn + 12))
        let highestVersion = Int(sqlite3_column_int64(stmt, startColumn + 13))
        return TimelineEntry(
            id: id,
            captureId: captureId,
            requestId: requestId,
            rawText: rawText,
            summary: summary,
            occurrence: occurrence,
            originalOccurrence: originalOccurrence,
            originalTimeZone: EventTimeZone(identifier: tzId, utcOffsetSeconds: utcOffset),
            receivedAt: Self.fromEpochMs(receivedAtMs),
            receiptStatus: status,
            currentVersionNumber: currentVersion,
            highestVersionNumber: highestVersion
        )
    }

    private func decodeOccurrence(
        from stmt: OpaquePointer,
        atMsColumn: Int32,
        precisionColumn: Int32,
        dayColumn: Int32
    ) throws -> EventOccurrence {
        guard let rawPrecision = columnText(stmt, precisionColumn),
              let precision = EventDatePrecision(rawValue: rawPrecision) else {
            throw TimelineStoreError.storageUnavailable("Corrupt timeline entry version in local archive")
        }
        switch precision {
        case .instant:
            guard sqlite3_column_type(stmt, atMsColumn) != SQLITE_NULL else {
                throw TimelineStoreError.storageUnavailable("Corrupt timeline entry version in local archive")
            }
            let ms = sqlite3_column_int64(stmt, atMsColumn)
            return .instant(Self.fromEpochMs(ms))
        case .dateOnly:
            guard let dayString = columnText(stmt, dayColumn),
                  let day = EventCalendarDay(isoString: dayString) else {
                throw TimelineStoreError.storageUnavailable("Corrupt timeline entry version in local archive")
            }
            return .dateOnly(day)
        case .undated:
            return .undated
        }
    }

    /// Shared `MAX(seq) + 1` lookup for append-ordered tables. `onError` preserves each table's
    /// error mapping while keeping the query in one place.
    func nextSequenceLocked(
        table: String,
        onError: (String) -> TimelineStoreError
    ) throws -> Int64 {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT COALESCE(MAX(seq), 0) + 1 FROM \(table);", -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw onError(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else {
            throw onError(lastErrorMessage())
        }
        return sqlite3_column_int64(stmt, 0)
    }

    func queryNextSequence() throws -> Int64 {
        try nextSequenceLocked(table: "events") { .diskWriteFailed($0) }
    }

    func exec(_ sql: String) throws {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        var errMsg: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &errMsg)
        if rc != SQLITE_OK {
            let msg = errMsg.map { String(cString: $0) } ?? lastErrorMessage()
            if let errMsg { sqlite3_free(errMsg) }
            throw TimelineStoreError.diskWriteFailed(msg)
        }
    }

    func runStatement(_ sql: String, bind: (OpaquePointer) -> Void) throws {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.diskWriteFailed(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        bind(stmt)
        let rc = sqlite3_step(stmt)
        guard rc == SQLITE_DONE else {
            throw TimelineStoreError.diskWriteFailed(lastErrorMessage())
        }
    }

    func columnText(_ stmt: OpaquePointer, _ index: Int32) -> String? {
        guard let cString = sqlite3_column_text(stmt, index) else { return nil }
        return String(cString: cString)
    }

    func lastErrorMessage() -> String {
        guard let db else { return "Database closed" }
        return String(cString: sqlite3_errmsg(db))
    }

    public func fetchPhotoRecommendations() throws -> [PhotoRecommendation] {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        let sql = """
            SELECT day, photo_local_identifier, reason_code, source
            FROM photo_recommendations
            ORDER BY day;
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        var results: [PhotoRecommendation] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let dayText = columnText(stmt, 0),
                  let day = EventCalendarDay(isoString: dayText),
                  let identifier = columnText(stmt, 1),
                  let reasonCodeText = columnText(stmt, 2),
                  let reasonCode = PhotoRecommendationReasonCode(rawValue: reasonCodeText),
                  let sourceText = columnText(stmt, 3),
                  let source = PhotoRecommendationSource(rawValue: sourceText) else {
                throw TimelineStoreError.storageUnavailable("Invalid photo recommendation row")
            }
            results.append(
                PhotoRecommendation(
                    day: day,
                    photoLocalIdentifier: identifier,
                    reason: reasonCode,
                    source: source
                )
            )
        }
        return results
    }

    public func savePhotoRecommendation(_ recommendation: PhotoRecommendation) throws {
        try savePhotoRecommendation(recommendation, expectedPrivacyWipeEpoch: nil)
    }

    public func savePhotoRecommendation(
        _ recommendation: PhotoRecommendation,
        expectedPrivacyWipeEpoch: Int64?
    ) throws {
        guard !recommendation.photoLocalIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw TimelineStoreError.invalidPhotoRecommendation("缺少本地照片标识")
        }
        lock.lock()
        defer { lock.unlock() }
        try withTransaction {
            if let expectedEpoch = expectedPrivacyWipeEpoch {
                let currentEpoch = try currentPrivacyWipeEpochLocked()
                guard currentEpoch == expectedEpoch else {
                    throw TimelineStoreError.stalePrivacyWipeEpoch
                }
            }
            try runStatement(
                """
                INSERT OR REPLACE INTO photo_recommendations
                    (day, photo_local_identifier, reason_code, source)
                VALUES (?, ?, ?, ?);
                """,
                bind: { stmt in
                    sqlite3_bind_text(stmt, 1, recommendation.day.isoString, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 2, recommendation.photoLocalIdentifier, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 3, recommendation.reason.rawValue, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 4, recommendation.source.rawValue, -1, sqliteTransient)
                }
            )
        }
    }

    public func fetchHiddenPhotoDays() throws -> Set<EventCalendarDay> {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT day FROM photo_hidden_days ORDER BY day;", -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        var days = Set<EventCalendarDay>()
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let dayText = columnText(stmt, 0), let day = EventCalendarDay(isoString: dayText) {
                days.insert(day)
            }
        }
        return days
    }

    public func hidePhotoDay(_ day: EventCalendarDay) throws {
        lock.lock()
        defer { lock.unlock() }
        try withTransaction {
            try runStatement(
                "INSERT OR REPLACE INTO photo_hidden_days (day) VALUES (?);",
                bind: { stmt in
                    sqlite3_bind_text(stmt, 1, day.isoString, -1, sqliteTransient)
                }
            )
            try runStatement(
                "DELETE FROM photo_recommendations WHERE day = ?;",
                bind: { stmt in
                    sqlite3_bind_text(stmt, 1, day.isoString, -1, sqliteTransient)
                }
            )
        }
    }

    public func clearPhotoRecommendationCache() throws {
        lock.lock()
        defer { lock.unlock() }
        try withTransaction {
            try runStatement("DELETE FROM photo_recommendations;", bind: { _ in })
        }
        // `secure_delete` zeroes deleted pages in the main database, but old page images can remain
        // in the WAL until checkpointed. Truncate the WAL so revoked identifiers/reasons do not
        // linger on disk (AC3).
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA wal_checkpoint(TRUNCATE);", -1, &stmt, nil) == SQLITE_OK,
              let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        if sqlite3_column_int(stmt, 0) != 0 {
            throw TimelineStoreError.diskWriteFailed("WAL checkpoint busy while clearing photo cache")
        }
    }

    // MARK: - Quick coffee (PA-06) & Watch intake (PA-25)

    public func recordQuickCoffee(requestId: String, caffeineMg: Int?) throws -> QuickCoffeeRecordReceipt {
        let now = clock.now()
        let timeZone = clock.currentTimeZone()
        let occurredZone = EventTimeZone(timeZone: timeZone, at: now)
        let day = EventCalendarDay(date: now, timeZone: timeZone)
        return try recordQuickCoffee(
            requestId: requestId,
            caffeineMg: caffeineMg,
            occurredAt: now,
            originalTimeZone: occurredZone,
            occurredDay: day
        )
    }

    public func recordQuickCoffee(
        requestId: String,
        caffeineMg: Int?,
        occurredAt: Date,
        originalTimeZone: EventTimeZone,
        occurredDay: EventCalendarDay
    ) throws -> QuickCoffeeRecordReceipt {
        let trimmedRequestId = requestId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedRequestId.isEmpty else {
            throw TimelineStoreError.invalidQuickCoffee("这次记录没有准备好，请再试一次")
        }
        if let caffeineMg, caffeineMg <= 0 {
            throw TimelineStoreError.invalidQuickCoffee("剂量需要填写大于 0 的整数")
        }
        lock.lock()
        defer { lock.unlock() }
        return try withTransaction {
            if let existing = try quickCoffeeByRequestLocked(requestId: trimmedRequestId) {
                return QuickCoffeeRecordReceipt(log: existing, wasDeduplicated: true)
            }
            let receivedNow = clock.now()
            let occurredMs = Self.toEpochMs(occurredAt)
            let receivedMs = Self.toEpochMs(receivedNow)
            let nextSeq = try queryNextQuickCoffeeSequenceLocked()
            let id = UUID()
            try runStatement(
                """
                INSERT INTO quick_coffee_logs
                    (id, request_id, occurred_at_ms, original_tz_id, original_utc_offset_s, occurred_day, received_at_ms, caffeine_mg, state, revision, seq, created_at_ms, updated_at_ms)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
                """,
                bind: { stmt in
                    sqlite3_bind_text(stmt, 1, id.uuidString, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 2, trimmedRequestId, -1, sqliteTransient)
                    sqlite3_bind_int64(stmt, 3, occurredMs)
                    sqlite3_bind_text(stmt, 4, originalTimeZone.identifier, -1, sqliteTransient)
                    sqlite3_bind_int64(stmt, 5, Int64(originalTimeZone.utcOffsetSeconds))
                    sqlite3_bind_text(stmt, 6, occurredDay.isoString, -1, sqliteTransient)
                    sqlite3_bind_int64(stmt, 7, receivedMs)
                    self.bindOptionalInt64(stmt, 8, caffeineMg.map(Int64.init))
                    sqlite3_bind_text(stmt, 9, QuickCoffeeState.confirmed.rawValue, -1, sqliteTransient)
                    sqlite3_bind_int64(stmt, 10, 1)
                    sqlite3_bind_int64(stmt, 11, nextSeq)
                    sqlite3_bind_int64(stmt, 12, receivedMs)
                    sqlite3_bind_int64(stmt, 13, receivedMs)
                }
            )
            if faultInjector.consumeFailureIfArmed() {
                throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
            }
            let log = QuickCoffeeLog(
                id: id,
                requestId: trimmedRequestId,
                occurredAt: Self.fromEpochMs(occurredMs),
                originalTimeZone: originalTimeZone,
                occurredDay: occurredDay,
                receivedAt: Self.fromEpochMs(receivedMs),
                caffeineMg: caffeineMg,
                state: .confirmed,
                revision: 1,
                createdAt: Self.fromEpochMs(receivedMs),
                updatedAt: Self.fromEpochMs(receivedMs)
            )
            return QuickCoffeeRecordReceipt(log: log, wasDeduplicated: false)
        }
    }

    public func undoQuickCoffee(id: UUID) throws -> QuickCoffeeLog {
        lock.lock()
        defer { lock.unlock() }
        return try withTransaction {
            guard let existing = try quickCoffeeLocked(id: id) else {
                throw TimelineStoreError.quickCoffeeNotFound
            }
            if existing.state == .undone {
                return existing
            }
            return try undoQuickCoffeeLocked(existing)
        }
    }

    private func undoQuickCoffeeLocked(_ existing: QuickCoffeeLog) throws -> QuickCoffeeLog {
        let nowMs = Self.toEpochMs(clock.now())
        try runStatement(
            "UPDATE quick_coffee_logs SET state = ?, revision = revision + 1, updated_at_ms = ? WHERE id = ?;"
        ) { stmt in
            sqlite3_bind_text(stmt, 1, QuickCoffeeState.undone.rawValue, -1, sqliteTransient)
            sqlite3_bind_int64(stmt, 2, nowMs)
            sqlite3_bind_text(stmt, 3, existing.id.uuidString, -1, sqliteTransient)
        }
        if faultInjector.consumeFailureIfArmed() {
            throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
        }
        guard let updated = try quickCoffeeLocked(id: existing.id) else {
            throw TimelineStoreError.storageUnavailable("Corrupt quick coffee row in local archive")
        }
        return updated
    }

    public func fetchQuickCoffeeLogs() throws -> [QuickCoffeeLog] {
        lock.lock()
        defer { lock.unlock() }
        return try queryQuickCoffeeLogsLocked(whereClause: nil, bind: nil)
    }

    private func queryNextQuickCoffeeSequenceLocked() throws -> Int64 {
        try nextSequenceLocked(table: "quick_coffee_logs") { .diskWriteFailed($0) }
    }

    private func quickCoffeeByRequestLocked(requestId: String) throws -> QuickCoffeeLog? {
        try queryQuickCoffeeLogsLocked(whereClause: "WHERE request_id = ?") { stmt in
            sqlite3_bind_text(stmt, 1, requestId, -1, sqliteTransient)
        }.first
    }

    private func quickCoffeeLocked(id: UUID) throws -> QuickCoffeeLog? {
        try queryQuickCoffeeLogsLocked(whereClause: "WHERE id = ?") { stmt in
            sqlite3_bind_text(stmt, 1, id.uuidString, -1, sqliteTransient)
        }.first
    }

    private func queryQuickCoffeeLogsLocked(
        whereClause: String?,
        bind: ((OpaquePointer) -> Void)?
    ) throws -> [QuickCoffeeLog] {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        let sql = """
            SELECT id, request_id, occurred_at_ms, original_tz_id, original_utc_offset_s, occurred_day,
                   received_at_ms, caffeine_mg, state, revision, created_at_ms, updated_at_ms
            FROM quick_coffee_logs
            \(whereClause ?? "")
            ORDER BY seq ASC;
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        bind?(stmt)
        var logs: [QuickCoffeeLog] = []
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_ROW {
                logs.append(try decodeQuickCoffeeLog(from: stmt))
            } else if step == SQLITE_DONE {
                break
            } else {
                throw TimelineStoreError.storageUnavailable(lastErrorMessage())
            }
        }
        return logs
    }

    private func decodeQuickCoffeeLog(from stmt: OpaquePointer) throws -> QuickCoffeeLog {
        guard
            let idString = columnText(stmt, 0), let id = UUID(uuidString: idString),
            let requestId = columnText(stmt, 1),
            let tzId = columnText(stmt, 3),
            let dayText = columnText(stmt, 5), let day = EventCalendarDay(isoString: dayText),
            let stateText = columnText(stmt, 8), let state = QuickCoffeeState(rawValue: stateText)
        else {
            throw TimelineStoreError.storageUnavailable("Corrupt quick coffee row in local archive")
        }
        let occurredAt = Self.fromEpochMs(sqlite3_column_int64(stmt, 2))
        let timeZone = EventTimeZone(identifier: tzId, utcOffsetSeconds: Int(sqlite3_column_int64(stmt, 4)))
        let receivedAt = Self.fromEpochMs(sqlite3_column_int64(stmt, 6))
        let caffeineMg: Int? = sqlite3_column_type(stmt, 7) == SQLITE_NULL
            ? nil
            : Int(sqlite3_column_int64(stmt, 7))
        return QuickCoffeeLog(
            id: id,
            requestId: requestId,
            occurredAt: occurredAt,
            originalTimeZone: timeZone,
            occurredDay: day,
            receivedAt: receivedAt,
            caffeineMg: caffeineMg,
            state: state,
            revision: Int(sqlite3_column_int64(stmt, 9)),
            createdAt: Self.fromEpochMs(sqlite3_column_int64(stmt, 10)),
            updatedAt: Self.fromEpochMs(sqlite3_column_int64(stmt, 11))
        )
    }

    public static func makeSummary(from rawText: String) -> String {
        let lines = rawText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let joined = lines.joined(separator: " ")
        if joined.count <= 60 {
            return joined
        }
        let endIdx = joined.index(joined.startIndex, offsetBy: 60)
        return String(joined[..<endIdx]) + "…"
    }
}

extension SQLiteTimelineStore: PersonalStore {
    public func applyPackage(_ package: SpacePackage) throws -> SpaceImportOutcome {
        lock.lock()
        defer { lock.unlock() }

        let nowMs = Self.toEpochMs(clock.now())
        let observedAtMs = Self.toEpochMs(package.observedAtDate)
        let categoriesJSON = String(decoding: try JSONEncoder().encode(package.categories), as: UTF8.self)

        var categoryNames: [String: String] = [:]
        for category in package.categories {
            categoryNames[category.categoryKey] = category.categoryName
        }

        let replacedExisting: Bool
        let contentChanged: Bool
        if let existing = try querySourceObservedAt(id: package.sourceId) {
            if observedAtMs < existing.observedAtMs {
                return .rejectedOlderVersion(sourceId: package.sourceId, existingObservedAt: existing.observedAtText)
            }
            replacedExisting = true
            contentChanged = existing.contentFingerprint != package.contentFingerprint
        } else {
            replacedExisting = false
            contentChanged = false
        }

        try exec("BEGIN IMMEDIATE TRANSACTION;")
        do {
            try deleteSourceRows(ids: [package.sourceId])
            try runStatement(
                """
                INSERT INTO space_sources (id, source_instance, space_id, space_name, observed_at_text, observed_at_ms, scope_id, categories_json, content_fingerprint, entry_count, is_stale, stale_reason, imported_at_ms)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0, NULL, ?);
                """,
                bind: { stmt in
                    sqlite3_bind_text(stmt, 1, package.sourceId, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 2, package.sourceInstance, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 3, package.spaceId, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 4, package.spaceName, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 5, package.observedAt, -1, sqliteTransient)
                    sqlite3_bind_int64(stmt, 6, observedAtMs)
                    sqlite3_bind_text(stmt, 7, package.scopeId, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 8, categoriesJSON, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 9, package.contentFingerprint, -1, sqliteTransient)
                    sqlite3_bind_int64(stmt, 10, Int64(package.entries.count))
                    sqlite3_bind_int64(stmt, 11, nowMs)
                }
            )

            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            for (index, entry) in package.entries.enumerated() {
                let valuesData = try encoder.encode(entry.values)
                let valuesJSON = String(decoding: valuesData, as: UTF8.self)
                let categoryName = categoryNames[entry.categoryKey] ?? entry.categoryKey
                try runStatement(
                    """
                    INSERT INTO space_entries (source_id, entry_id, category_key, category_name, title, status, phase, values_json, fingerprint, observed_at_text, seq)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
                    """,
                    bind: { stmt in
                        sqlite3_bind_text(stmt, 1, package.sourceId, -1, sqliteTransient)
                        sqlite3_bind_text(stmt, 2, entry.id, -1, sqliteTransient)
                        sqlite3_bind_text(stmt, 3, entry.categoryKey, -1, sqliteTransient)
                        sqlite3_bind_text(stmt, 4, categoryName, -1, sqliteTransient)
                        sqlite3_bind_text(stmt, 5, entry.title, -1, sqliteTransient)
                        sqlite3_bind_text(stmt, 6, entry.status, -1, sqliteTransient)
                        sqlite3_bind_text(stmt, 7, entry.phase, -1, sqliteTransient)
                        sqlite3_bind_text(stmt, 8, valuesJSON, -1, sqliteTransient)
                        sqlite3_bind_text(stmt, 9, entry.fingerprint, -1, sqliteTransient)
                        sqlite3_bind_text(stmt, 10, entry.observedAt, -1, sqliteTransient)
                        sqlite3_bind_int64(stmt, 11, Int64(index))
                    }
                )
                let haystack = Self.makeSearchHaystack(entry: entry)
                try runStatement(
                    "INSERT INTO space_search_index (source_id, entry_id, haystack) VALUES (?, ?, ?);",
                    bind: { stmt in
                        sqlite3_bind_text(stmt, 1, package.sourceId, -1, sqliteTransient)
                        sqlite3_bind_text(stmt, 2, entry.id, -1, sqliteTransient)
                        sqlite3_bind_text(stmt, 3, haystack, -1, sqliteTransient)
                    }
                )
            }
            if replacedExisting {
                try reconcileDeviceAssetsAfterSourceRefreshLocked(sourceId: package.sourceId, nowMs: nowMs)
                if contentChanged {
                    try reconcileSpendAskRecordsAfterSourceRefreshLocked(sourceId: package.sourceId, nowMs: nowMs)
                }
            }
            try exec("COMMIT TRANSACTION;")
        } catch {
            try? exec("ROLLBACK TRANSACTION;")
            if let spaceError = error as? SpaceStoreError {
                throw spaceError
            }
            throw SpaceStoreError.storageFailed(lastErrorMessage())
        }
        applyFileProtection()
        return .imported(sourceId: package.sourceId, entryCount: package.entries.count, replacedExisting: replacedExisting)
    }

    private func querySourceObservedAt(id: String) throws -> (observedAtMs: Int64, observedAtText: String, contentFingerprint: String)? {
        guard let db else { throw SpaceStoreError.storageFailed("Database closed") }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT observed_at_ms, observed_at_text, content_fingerprint FROM space_sources WHERE id = ? LIMIT 1;", -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw SpaceStoreError.storageFailed(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, id, -1, sqliteTransient)
        let step = sqlite3_step(stmt)
        if step == SQLITE_ROW {
            return (sqlite3_column_int64(stmt, 0), columnText(stmt, 1) ?? "", columnText(stmt, 2) ?? "")
        }
        if step == SQLITE_DONE {
            return nil
        }
        throw SpaceStoreError.storageFailed(lastErrorMessage())
    }

    public func fetchSources() throws -> [ImportedSpaceSource] {
        lock.lock()
        defer { lock.unlock() }
        return try querySources(whereClause: "ORDER BY imported_at_ms ASC, id ASC", bind: nil)
    }

    public func fetchSource(id: String) throws -> ImportedSpaceSource? {
        lock.lock()
        defer { lock.unlock() }
        return try querySources(whereClause: "WHERE id = ?", bind: { stmt in
            sqlite3_bind_text(stmt, 1, id, -1, sqliteTransient)
        }).first
    }

    public func fetchEntries(sourceId: String) throws -> [StoredSpaceEntry] {
        lock.lock()
        defer { lock.unlock() }
        return try querySpaceEntries(sourceId: sourceId)
    }

    public func markSourceStale(id: String, reason: String) throws {
        lock.lock()
        defer { lock.unlock() }
        try runStatement("UPDATE space_sources SET is_stale = 1, stale_reason = ? WHERE id = ?;") { stmt in
            sqlite3_bind_text(stmt, 1, reason, -1, sqliteTransient)
            sqlite3_bind_text(stmt, 2, id, -1, sqliteTransient)
        }
        applyFileProtection()
    }

    func deleteSourceRows(ids: [String]) throws {
        for id in ids {
            try runStatement("DELETE FROM space_search_index WHERE source_id = ?;") { stmt in
                sqlite3_bind_text(stmt, 1, id, -1, sqliteTransient)
            }
            try runStatement("DELETE FROM space_entries WHERE source_id = ?;") { stmt in
                sqlite3_bind_text(stmt, 1, id, -1, sqliteTransient)
            }
            try runStatement("DELETE FROM space_sources WHERE id = ?;") { stmt in
                sqlite3_bind_text(stmt, 1, id, -1, sqliteTransient)
            }
        }
    }

    /// All scope rows sharing the underlying source instance + space of `id`.
    private func sourceScopeRowIds(for id: String) throws -> [String] {
        guard let db else { throw SpaceStoreError.storageFailed("Database closed") }
        var lookupStmt: OpaquePointer?
        guard sqlite3_prepare_v2(
            db,
            "SELECT source_instance, space_id FROM space_sources WHERE id = ? LIMIT 1;",
            -1,
            &lookupStmt,
            nil
        ) == SQLITE_OK, let lookupStmt else {
            throw SpaceStoreError.storageFailed(lastErrorMessage())
        }
        defer { sqlite3_finalize(lookupStmt) }
        sqlite3_bind_text(lookupStmt, 1, id, -1, sqliteTransient)
        let lookupStep = sqlite3_step(lookupStmt)
        if lookupStep == SQLITE_DONE {
            return [id]
        }
        guard lookupStep == SQLITE_ROW,
              let sourceInstance = columnText(lookupStmt, 0),
              let spaceId = columnText(lookupStmt, 1) else {
            throw SpaceStoreError.storageFailed(lastErrorMessage())
        }

        var listStmt: OpaquePointer?
        guard sqlite3_prepare_v2(
            db,
            "SELECT id FROM space_sources WHERE source_instance = ? AND space_id = ?;",
            -1,
            &listStmt,
            nil
        ) == SQLITE_OK, let listStmt else {
            throw SpaceStoreError.storageFailed(lastErrorMessage())
        }
        defer { sqlite3_finalize(listStmt) }
        sqlite3_bind_text(listStmt, 1, sourceInstance, -1, sqliteTransient)
        sqlite3_bind_text(listStmt, 2, spaceId, -1, sqliteTransient)
        var ids: [String] = []
        while true {
            let step = sqlite3_step(listStmt)
            if step == SQLITE_ROW {
                if let rowId = columnText(listStmt, 0) {
                    ids.append(rowId)
                }
            } else if step == SQLITE_DONE {
                break
            } else {
                throw SpaceStoreError.storageFailed(lastErrorMessage())
            }
        }
        return ids.isEmpty ? [id] : ids
    }

    public func revokeSource(id: String) throws {
        lock.lock()
        defer { lock.unlock() }
        try exec("BEGIN IMMEDIATE TRANSACTION;")
        do {
            // Revoking any scope row removes every scope of that source instance + space.
            let ids = try sourceScopeRowIds(for: id)
            let revokeNowMs = Self.toEpochMs(clock.now())
            try detachSpendLinksForRevokedSourcesLocked(sourceIds: ids, nowMs: revokeNowMs)
            try detachExperimentCoffeeLinksForRevokedSourcesLocked(sourceIds: ids, nowMs: revokeNowMs)
            try detachDeviceRepairBindingsForRevokedSourcesLocked(sourceIds: ids, nowMs: revokeNowMs)
            try invalidateSpendAskRecordsForSourcesLocked(
                sourceIds: ids,
                reason: "对应外部账源已撤权，历史金额与凭证已清除",
                nowMs: revokeNowMs
            )
            try deleteSourceRows(ids: ids)
            for sid in ids {
                try runStatement("DELETE FROM paired_exchange_transfers WHERE source_id = ?;") { stmt in
                    sqlite3_bind_text(stmt, 1, sid, -1, sqliteTransient)
                }
            }
            try exec("COMMIT TRANSACTION;")
        } catch {
            try? exec("ROLLBACK TRANSACTION;")
            if let spaceError = error as? SpaceStoreError {
                throw spaceError
            }
            throw SpaceStoreError.storageFailed(lastErrorMessage())
        }
        applyFileProtection()
    }

    public func searchSourceEntries(query: String) throws -> [SpaceSearchHit] {
        let lowered = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lowered.isEmpty else { return [] }
        lock.lock()
        defer { lock.unlock() }
        guard let db else { throw SpaceStoreError.storageFailed("Database closed") }
        let sql = """
            SELECT e.source_id, e.entry_id, e.category_key, e.category_name, e.title, e.status, e.phase,
                   e.values_json, e.fingerprint, e.observed_at_text, s.source_instance, s.space_id,
                   s.scope_id, i.haystack
            FROM space_search_index i
            JOIN space_entries e ON e.source_id = i.source_id AND e.entry_id = i.entry_id
            JOIN space_sources s ON s.id = e.source_id
            ORDER BY e.source_id ASC, e.seq ASC;
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw SpaceStoreError.storageFailed(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }

        var hits: [SpaceSearchHit] = []
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_ROW {
                let haystack = columnText(stmt, 13) ?? ""
                guard haystack.contains(lowered) else { continue }
                let entry = try decodeSpaceEntry(
                    from: stmt,
                    sourceInstanceColumn: 10,
                    spaceIdColumn: 11,
                    scopeIdColumn: 12
                )
                let sourceId = columnText(stmt, 0) ?? entry.sourceId
                hits.append(.sourceEntry(sourceId: sourceId, entry: entry))
            } else if step == SQLITE_DONE {
                break
            } else {
                throw SpaceStoreError.storageFailed(lastErrorMessage())
            }
        }
        return hits
    }

    private func querySources(whereClause: String, bind: ((OpaquePointer) -> Void)?) throws -> [ImportedSpaceSource] {
        guard let db else { throw SpaceStoreError.storageFailed("Database closed") }
        let sql = """
            SELECT id, source_instance, space_id, space_name, observed_at_text, observed_at_ms,
                   scope_id, categories_json, content_fingerprint, entry_count, is_stale, stale_reason,
                   imported_at_ms
            FROM space_sources
            \(whereClause);
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw SpaceStoreError.storageFailed(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        bind?(stmt)

        var sources: [ImportedSpaceSource] = []
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_ROW {
                guard let id = columnText(stmt, 0),
                      let sourceInstance = columnText(stmt, 1),
                      let spaceId = columnText(stmt, 2),
                      let spaceName = columnText(stmt, 3),
                      let observedAtText = columnText(stmt, 4),
                      let scopeId = columnText(stmt, 6),
                      let categoriesJSON = columnText(stmt, 7),
                      let contentFingerprint = columnText(stmt, 8) else {
                    throw SpaceStoreError.storageFailed("Corrupt space source row in local archive")
                }
                let observedAtMs = sqlite3_column_int64(stmt, 5)
                let categoriesData = Data(categoriesJSON.utf8)
                guard let categories = try? JSONDecoder().decode([SpacePackageCategory].self, from: categoriesData) else {
                    throw SpaceStoreError.storageFailed("Corrupt space categories in local archive")
                }
                let entryCount = Int(sqlite3_column_int64(stmt, 9))
                let isStale = sqlite3_column_int64(stmt, 10) != 0
                let staleReason = columnText(stmt, 11)
                let importedAtMs = sqlite3_column_int64(stmt, 12)
                sources.append(ImportedSpaceSource(
                    id: id,
                    sourceInstance: sourceInstance,
                    spaceId: spaceId,
                    spaceName: spaceName,
                    scopeId: scopeId,
                    observedAt: observedAtText,
                    observedAtDate: Self.fromEpochMs(observedAtMs),
                    categories: categories,
                    contentFingerprint: contentFingerprint,
                    entryCount: entryCount,
                    isStale: isStale,
                    staleReason: staleReason,
                    importedAt: Self.fromEpochMs(importedAtMs)
                ))
            } else if step == SQLITE_DONE {
                break
            } else {
                throw SpaceStoreError.storageFailed(lastErrorMessage())
            }
        }
        return sources
    }

    private func querySpaceEntries(sourceId: String) throws -> [StoredSpaceEntry] {
        guard let db else { throw SpaceStoreError.storageFailed("Database closed") }
        let sql = """
            SELECT e.source_id, e.entry_id, e.category_key, e.category_name, e.title, e.status, e.phase,
                   e.values_json, e.fingerprint, e.observed_at_text, s.source_instance, s.space_id,
                   s.scope_id
            FROM space_entries e
            JOIN space_sources s ON s.id = e.source_id
            WHERE e.source_id = ?
            ORDER BY e.seq ASC;
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw SpaceStoreError.storageFailed(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, sourceId, -1, sqliteTransient)

        var entries: [StoredSpaceEntry] = []
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_ROW {
                entries.append(try decodeSpaceEntry(
                    from: stmt,
                    sourceInstanceColumn: 10,
                    spaceIdColumn: 11,
                    scopeIdColumn: 12
                ))
            } else if step == SQLITE_DONE {
                break
            } else {
                throw SpaceStoreError.storageFailed(lastErrorMessage())
            }
        }
        return entries
    }

    private func decodeSpaceEntry(
        from stmt: OpaquePointer,
        sourceInstanceColumn: Int32,
        spaceIdColumn: Int32,
        scopeIdColumn: Int32
    ) throws -> StoredSpaceEntry {
        guard let id = columnText(stmt, 1),
              let categoryKey = columnText(stmt, 2),
              let categoryName = columnText(stmt, 3),
              let title = columnText(stmt, 4),
              let status = columnText(stmt, 5),
              let phase = columnText(stmt, 6),
              let valuesJSON = columnText(stmt, 7),
              let fingerprint = columnText(stmt, 8),
              let observedAtText = columnText(stmt, 9),
              let sourceInstance = columnText(stmt, sourceInstanceColumn),
              let spaceId = columnText(stmt, spaceIdColumn),
              let scopeId = columnText(stmt, scopeIdColumn) else {
            throw SpaceStoreError.storageFailed("Corrupt space entry row in local archive")
        }
        let valuesData = Data(valuesJSON.utf8)
        guard let values = try? JSONDecoder().decode([String: PackageValue].self, from: valuesData) else {
            throw SpaceStoreError.storageFailed("Corrupt space entry values in local archive")
        }
        return StoredSpaceEntry(
            id: id,
            categoryKey: categoryKey,
            categoryName: categoryName,
            title: title,
            status: status,
            phase: phase,
            values: values,
            provenance: SpaceProvenance(
                sourceInstance: sourceInstance,
                spaceId: spaceId,
                scopeId: scopeId,
                categoryKey: categoryKey,
                entryId: id,
                fingerprint: fingerprint,
                observedAt: observedAtText
            )
        )
    }

    static func makeSearchHaystack(entry: SpacePackageEntry) -> String {
        var parts: [String] = [entry.title, entry.status]
        for key in entry.values.keys.sorted() {
            parts.append(key)
            parts.append(entry.values[key]?.displayString ?? "")
        }
        return parts.joined(separator: " ").lowercased()
    }
}

extension SQLiteTimelineStore: SavedLinksStore {
    /// Deletes a saved link while keeping every tagged `Place` and its offline excerpt/URL snapshot
    /// completely independent. Linked places are detached from the deleted `saved_link_id` and
    /// marked `link_marked_unavailable = 1`.
    public func deleteSavedLink(id: UUID) throws {
        lock.lock()
        defer { lock.unlock() }
        try withTransaction {
            let nowMs = Self.toEpochMs(clock.now())
            try runStatement(
                """
                UPDATE places
                SET saved_link_id = NULL,
                    link_marked_unavailable = 1,
                    revision = revision + 1,
                    updated_at_ms = ?
                WHERE saved_link_id = ?;
                """
            ) { stmt in
                sqlite3_bind_int64(stmt, 1, nowMs)
                sqlite3_bind_text(stmt, 2, id.uuidString, -1, sqliteTransient)
            }
            try revokeResearchBriefReferencesLocked(forSavedLinkId: id)
            try runStatement("DELETE FROM saved_link_excerpts WHERE link_id = ?;") { stmt in
                sqlite3_bind_text(stmt, 1, id.uuidString, -1, sqliteTransient)
            }
            try runStatement("DELETE FROM saved_link_requests WHERE link_id = ?;") { stmt in
                sqlite3_bind_text(stmt, 1, id.uuidString, -1, sqliteTransient)
            }
            try runStatement("DELETE FROM saved_links WHERE id = ?;") { stmt in
                sqlite3_bind_text(stmt, 1, id.uuidString, -1, sqliteTransient)
            }
            if faultInjector.consumeFailureIfArmed() {
                throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
            }
        }
    }
}
extension SQLiteTimelineStore: PhotoReviewStore {}
extension SQLiteTimelineStore: QuickCoffeeStore {}
extension SQLiteTimelineStore: WatchCoffeeIntakeStore {}
