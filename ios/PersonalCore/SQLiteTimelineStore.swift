import Foundation
import SQLite3

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public final class SQLiteTimelineStore: TimelineStore, @unchecked Sendable {
    public let storageURL: URL
    public let configuredFileProtection: FileProtectionType = .complete
    private let clock: any TimelineClock
    private let faultInjector: WriteFaultInjector
    private let lock = NSLock()
    private var db: OpaquePointer?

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

    private func applyFileProtection() {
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
            CREATE TABLE IF NOT EXISTS captures (
                id TEXT PRIMARY KEY NOT NULL,
                request_id TEXT NOT NULL UNIQUE,
                raw_text TEXT NOT NULL,
                occurred_at_ms INTEGER NOT NULL,
                original_tz_id TEXT NOT NULL,
                original_utc_offset_s INTEGER NOT NULL,
                received_at_ms INTEGER NOT NULL
            );
            CREATE TABLE IF NOT EXISTS events (
                id TEXT PRIMARY KEY NOT NULL,
                capture_id TEXT NOT NULL REFERENCES captures(id),
                summary TEXT NOT NULL,
                occurred_at_ms INTEGER NOT NULL,
                original_tz_id TEXT NOT NULL,
                original_utc_offset_s INTEGER NOT NULL,
                received_at_ms INTEGER NOT NULL,
                seq INTEGER NOT NULL
            );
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
        """)
    }

    public func saveCapture(rawText: String, requestId: String) throws -> SaveReceipt {
        guard !rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw TimelineStoreError.emptyInput
        }

        lock.lock()
        defer { lock.unlock() }

        let now = clock.now()
        let tz = clock.currentTimeZone()
        let utcOffset = tz.secondsFromGMT(for: now)
        let occurredAtMs = Int64((now.timeIntervalSince1970 * 1000.0).rounded())
        let receivedAtMs = occurredAtMs
        let captureId = UUID()
        let eventId = UUID()
        let receiptId = UUID()
        let summary = Self.makeSummary(from: rawText)

        try exec("BEGIN IMMEDIATE TRANSACTION;")
        do {
            if let existing = try queryExistingReceipt(requestId: requestId) {
                try exec("COMMIT TRANSACTION;")
                return existing
            }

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
                    sqlite3_bind_int64(stmt, 4, occurredAtMs)
                    sqlite3_bind_text(stmt, 5, tz.identifier, -1, sqliteTransient)
                    sqlite3_bind_int64(stmt, 6, Int64(utcOffset))
                    sqlite3_bind_int64(stmt, 7, receivedAtMs)
                }
            )

            try runStatement(
                """
                INSERT INTO events (id, capture_id, summary, occurred_at_ms, original_tz_id, original_utc_offset_s, received_at_ms, seq)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?);
                """,
                bind: { stmt in
                    sqlite3_bind_text(stmt, 1, eventId.uuidString, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 2, captureId.uuidString, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 3, summary, -1, sqliteTransient)
                    sqlite3_bind_int64(stmt, 4, occurredAtMs)
                    sqlite3_bind_text(stmt, 5, tz.identifier, -1, sqliteTransient)
                    sqlite3_bind_int64(stmt, 6, Int64(utcOffset))
                    sqlite3_bind_int64(stmt, 7, receivedAtMs)
                    sqlite3_bind_int64(stmt, 8, nextSeq)
                }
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

            if faultInjector.consumeFailureIfArmed() {
                throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
            }

            try exec("COMMIT TRANSACTION;")
            applyFileProtection()

            let entry = TimelineEntry(
                id: eventId,
                captureId: captureId,
                requestId: requestId,
                rawText: rawText,
                summary: summary,
                occurredAt: Date(timeIntervalSince1970: Double(occurredAtMs) / 1000.0),
                originalTimeZoneId: tz.identifier,
                originalUtcOffsetSeconds: utcOffset,
                receivedAt: Date(timeIntervalSince1970: Double(receivedAtMs) / 1000.0),
                receiptStatus: .savedLocally
            )
            return SaveReceipt(receiptId: receiptId, entry: entry, wasDeduplicated: false)
        } catch {
            try? exec("ROLLBACK TRANSACTION;")
            throw error
        }
    }

    public func fetchEntries() throws -> [TimelineEntry] {
        lock.lock()
        defer { lock.unlock() }
        return try queryEntries(whereClause: nil, bind: nil)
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
                   e.occurred_at_ms, e.original_tz_id, e.original_utc_offset_s,
                   e.received_at_ms, r.status
            FROM events e
            JOIN captures c ON c.id = e.capture_id
            JOIN receipts r ON r.event_id = e.id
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
                guard
                    let idStr = columnText(stmt, 0), let id = UUID(uuidString: idStr),
                    let captureIdStr = columnText(stmt, 1), let captureId = UUID(uuidString: captureIdStr),
                    let requestId = columnText(stmt, 2),
                    let rawText = columnText(stmt, 3),
                    let summary = columnText(stmt, 4),
                    let tzId = columnText(stmt, 6),
                    let statusRaw = columnText(stmt, 9),
                    let status = ReceiptStatus(rawValue: statusRaw)
                else {
                    continue
                }
                let occurredAtMs = sqlite3_column_int64(stmt, 5)
                let utcOffset = Int(sqlite3_column_int64(stmt, 7))
                let receivedAtMs = sqlite3_column_int64(stmt, 8)
                result.append(TimelineEntry(
                    id: id,
                    captureId: captureId,
                    requestId: requestId,
                    rawText: rawText,
                    summary: summary,
                    occurredAt: Date(timeIntervalSince1970: Double(occurredAtMs) / 1000.0),
                    originalTimeZoneId: tzId,
                    originalUtcOffsetSeconds: utcOffset,
                    receivedAt: Date(timeIntervalSince1970: Double(receivedAtMs) / 1000.0),
                    receiptStatus: status
                ))
            } else if step == SQLITE_DONE {
                break
            } else {
                throw TimelineStoreError.storageUnavailable(lastErrorMessage())
            }
        }
        return result
    }

    private func queryExistingReceipt(requestId: String) throws -> SaveReceipt? {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        let sql = """
            SELECT r.id, e.id, e.capture_id, c.request_id, c.raw_text, e.summary,
                   e.occurred_at_ms, e.original_tz_id, e.original_utc_offset_s,
                   e.received_at_ms, r.status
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
        guard
            let receiptIdStr = columnText(stmt, 0), let receiptId = UUID(uuidString: receiptIdStr),
            let eventIdStr = columnText(stmt, 1), let eventId = UUID(uuidString: eventIdStr),
            let captureIdStr = columnText(stmt, 2), let captureId = UUID(uuidString: captureIdStr),
            let reqId = columnText(stmt, 3),
            let rawText = columnText(stmt, 4),
            let summary = columnText(stmt, 5),
            let tzId = columnText(stmt, 7),
            let statusRaw = columnText(stmt, 10),
            let status = ReceiptStatus(rawValue: statusRaw)
        else {
            return nil
        }
        let occurredAtMs = sqlite3_column_int64(stmt, 6)
        let utcOffset = Int(sqlite3_column_int64(stmt, 8))
        let receivedAtMs = sqlite3_column_int64(stmt, 9)
        let entry = TimelineEntry(
            id: eventId,
            captureId: captureId,
            requestId: reqId,
            rawText: rawText,
            summary: summary,
            occurredAt: Date(timeIntervalSince1970: Double(occurredAtMs) / 1000.0),
            originalTimeZoneId: tzId,
            originalUtcOffsetSeconds: utcOffset,
            receivedAt: Date(timeIntervalSince1970: Double(receivedAtMs) / 1000.0),
            receiptStatus: status
        )
        return SaveReceipt(receiptId: receiptId, entry: entry, wasDeduplicated: true)
    }

    private func queryNextSequence() throws -> Int64 {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT COALESCE(MAX(seq), 0) + 1 FROM events;", -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.diskWriteFailed(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else {
            throw TimelineStoreError.diskWriteFailed(lastErrorMessage())
        }
        return sqlite3_column_int64(stmt, 0)
    }

    private func exec(_ sql: String) throws {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        var errMsg: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &errMsg)
        if rc != SQLITE_OK {
            let msg = errMsg.map { String(cString: $0) } ?? lastErrorMessage()
            if let errMsg { sqlite3_free(errMsg) }
            throw TimelineStoreError.diskWriteFailed(msg)
        }
    }

    private func runStatement(_ sql: String, bind: (OpaquePointer) -> Void) throws {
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

    private func columnText(_ stmt: OpaquePointer, _ index: Int32) -> String? {
        guard let cString = sqlite3_column_text(stmt, index) else { return nil }
        return String(cString: cString)
    }

    private func lastErrorMessage() -> String {
        guard let db else { return "Database closed" }
        return String(cString: sqlite3_errmsg(db))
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
