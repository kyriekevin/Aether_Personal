import Foundation
import SQLite3

extension SQLiteTimelineStore: SpendAskStore {
    /// Additive PA-15 tables: opening archives from earlier tickets creates empty
    /// `spend_ask_records` and `spend_ask_source_refs` tables without altering existing
    /// captures, events, local results, or space tables.
    ///
    /// Schema-level security invariant:
    /// Once `status = 'invalidated_source_revoked'`, SQLite's CHECK constraint guarantees
    /// `currency_totals_json IS NULL AND coverage_json IS NULL` so no revoked amounts,
    /// merchant titles, or voucher citations can persist on disk across cold restarts.
    func createSpendAskTablesIfNeeded() throws {
        try exec("""
            CREATE TABLE IF NOT EXISTS spend_ask_records (
                id TEXT PRIMARY KEY NOT NULL,
                request_id TEXT NOT NULL UNIQUE,
                question TEXT NOT NULL CHECK (length(trim(question)) > 0),
                window_kind TEXT NOT NULL CHECK (window_kind IN ('this_week', 'last_week', 'this_month', 'custom_range')),
                window_start_day TEXT NOT NULL CHECK (length(trim(window_start_day)) = 10),
                window_end_day_exclusive TEXT NOT NULL CHECK (length(trim(window_end_day_exclusive)) = 10),
                window_tz_id TEXT NOT NULL CHECK (length(trim(window_tz_id)) > 0),
                window_label TEXT NOT NULL CHECK (length(trim(window_label)) > 0),
                status TEXT NOT NULL CHECK (status IN ('answered', 'empty_no_data', 'invalidated_source_revoked')),
                channel_version TEXT NOT NULL CHECK (length(trim(channel_version)) > 0),
                currency_totals_json TEXT,
                coverage_json TEXT,
                invalidation_reason TEXT,
                seq INTEGER NOT NULL DEFAULT 0,
                created_at_ms INTEGER NOT NULL,
                updated_at_ms INTEGER NOT NULL,
                CHECK (
                    status != 'invalidated_source_revoked'
                    OR (currency_totals_json IS NULL AND coverage_json IS NULL)
                )
            );
            CREATE INDEX IF NOT EXISTS idx_spend_ask_records_created
                ON spend_ask_records(created_at_ms DESC, seq DESC, id ASC);

            CREATE TABLE IF NOT EXISTS spend_ask_source_refs (
                ask_id TEXT NOT NULL REFERENCES spend_ask_records(id) ON DELETE CASCADE,
                source_id TEXT NOT NULL CHECK (length(trim(source_id)) > 0),
                PRIMARY KEY (ask_id, source_id)
            );
            CREATE INDEX IF NOT EXISTS idx_spend_ask_source_refs_source
                ON spend_ask_source_refs(source_id);
            """)
    }

    public func saveSpendAskRecord(_ record: SpendAskRecord) throws -> SpendAskRecord {
        let trimmedQuestion = record.question.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedRequestId = record.requestId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuestion.isEmpty, !trimmedRequestId.isEmpty else {
            throw TimelineStoreError.invalidSpendAsk("提问内容与请求标识不能为空")
        }
        guard record.status != .answered || record.areAllCurrencyTotalsConsistentWithCitations else {
            throw TimelineStoreError.invalidSpendAsk("引用合计与答案不同，拒绝保存不一致结果")
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]

        return try lock.withLock {
            try withTransaction {
                // Idempotent replay by requestId: return persisted record without duplicating.
                if let existing = try querySpendAskRecordsLocked(
                    whereClause: "WHERE request_id = ?",
                    bind: { stmt in
                        sqlite3_bind_text(stmt, 1, trimmedRequestId, -1, sqliteTransient)
                    }
                ).first {
                    return existing
                }

                // Verify all referenced sources are still authorized inside the transaction.
                let uniqueSourceIds = Array(Set(record.referencedSourceIds)).sorted()
                if record.status == .answered {
                    for sourceId in uniqueSourceIds {
                        let exists = try sourceExistsLocked(id: sourceId)
                        if !exists {
                            throw TimelineStoreError.spendAskSourceRevoked
                        }
                    }
                }

                let totalsJSON: String?
                let coverageJSON: String?
                let persistedSourceIds: [String]
                if record.status == .invalidatedSourceRevoked {
                    totalsJSON = nil
                    coverageJSON = nil
                    persistedSourceIds = []
                } else {
                    totalsJSON = String(decoding: try encoder.encode(record.currencyTotals), as: UTF8.self)
                    coverageJSON = try record.coverage.map {
                        String(decoding: try encoder.encode($0), as: UTF8.self)
                    }
                    persistedSourceIds = uniqueSourceIds
                }

                let createdMs = Self.toEpochMs(record.createdAt)
                let updatedMs = Self.toEpochMs(record.updatedAt)
                let nextSeq = try nextSpendAskSeqLocked()

                try runStatement(
                    """
                    INSERT INTO spend_ask_records (
                        id, request_id, question,
                        window_kind, window_start_day, window_end_day_exclusive, window_tz_id, window_label,
                        status, channel_version, currency_totals_json, coverage_json, invalidation_reason,
                        seq, created_at_ms, updated_at_ms
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
                    """
                ) { stmt in
                    sqlite3_bind_text(stmt, 1, record.id.uuidString, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 2, trimmedRequestId, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 3, trimmedQuestion, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 4, record.window.kind.rawValue, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 5, record.window.startDayISO, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 6, record.window.endDayExclusiveISO, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 7, record.window.timeZoneId, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 8, record.window.displayLabel, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 9, record.status.rawValue, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 10, record.channelVersion, -1, sqliteTransient)
                    if let totalsJSON {
                        sqlite3_bind_text(stmt, 11, totalsJSON, -1, sqliteTransient)
                    } else {
                        sqlite3_bind_null(stmt, 11)
                    }
                    if let coverageJSON {
                        sqlite3_bind_text(stmt, 12, coverageJSON, -1, sqliteTransient)
                    } else {
                        sqlite3_bind_null(stmt, 12)
                    }
                    if let reason = record.invalidationReason {
                        sqlite3_bind_text(stmt, 13, reason, -1, sqliteTransient)
                    } else {
                        sqlite3_bind_null(stmt, 13)
                    }
                    sqlite3_bind_int64(stmt, 14, nextSeq)
                    sqlite3_bind_int64(stmt, 15, createdMs)
                    sqlite3_bind_int64(stmt, 16, updatedMs)
                }

                for sourceId in persistedSourceIds {
                    try runStatement(
                        "INSERT INTO spend_ask_source_refs (ask_id, source_id) VALUES (?, ?);"
                    ) { stmt in
                        sqlite3_bind_text(stmt, 1, record.id.uuidString, -1, sqliteTransient)
                        sqlite3_bind_text(stmt, 2, sourceId, -1, sqliteTransient)
                    }
                }

                if faultInjector.consumeFailureIfArmed() {
                    throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
                }

                guard let persisted = try querySpendAskRecordsLocked(
                    whereClause: "WHERE id = ?",
                    bind: { stmt in
                        sqlite3_bind_text(stmt, 1, record.id.uuidString, -1, sqliteTransient)
                    }
                ).first else {
                    throw TimelineStoreError.storageUnavailable("Corrupt spend ask record row")
                }
                return persisted
            }
        }
    }

    public func fetchSpendAskRecords() throws -> [SpendAskRecord] {
        try lock.withLock {
            try querySpendAskRecordsLocked(whereClause: nil, bind: nil)
        }
    }

    public func fetchSpendAskRecord(id: UUID) throws -> SpendAskRecord? {
        try lock.withLock {
            try querySpendAskRecordsLocked(whereClause: "WHERE id = ?") { stmt in
                sqlite3_bind_text(stmt, 1, id.uuidString, -1, sqliteTransient)
            }.first
        }
    }

    // MARK: - Revocation, Refresh & Privacy Invalidation Hooks (Called Inside Existing Transactions)

    /// Immediately invalidates every persisted ask card referencing any of `sourceIds`, wiping
    /// all persisted amounts, currency totals, coverage summaries, merchant titles, and voucher rows.
    func invalidateSpendAskRecordsForSourcesLocked(
        sourceIds: [String],
        reason: String,
        nowMs: Int64
    ) throws {
        guard !sourceIds.isEmpty else { return }
        let affectedAskIds = try askIdsReferencingSourcesLocked(sourceIds: sourceIds)
        guard !affectedAskIds.isEmpty else { return }

        for askId in affectedAskIds {
            try runStatement(
                """
                UPDATE spend_ask_records
                SET status = 'invalidated_source_revoked',
                    currency_totals_json = NULL,
                    coverage_json = NULL,
                    invalidation_reason = ?,
                    updated_at_ms = ?
                WHERE id = ?;
                """
            ) { stmt in
                sqlite3_bind_text(stmt, 1, reason, -1, sqliteTransient)
                sqlite3_bind_int64(stmt, 2, nowMs)
                sqlite3_bind_text(stmt, 3, askId, -1, sqliteTransient)
            }
            try runStatement(
                "DELETE FROM spend_ask_source_refs WHERE ask_id = ?;"
            ) { stmt in
                sqlite3_bind_text(stmt, 1, askId, -1, sqliteTransient)
            }
        }
    }

    /// Called inside `applyPackage` when replacing an existing source snapshot.
    /// If any previously cited entry from `sourceId` was removed or modified in the new snapshot,
    /// immediately invalidates the ask card and wipes cached totals/titles/citations.
    func reconcileSpendAskRecordsAfterSourceRefreshLocked(sourceId: String, nowMs: Int64) throws {
        let affectedAskIds = try askIdsReferencingSourcesLocked(sourceIds: [sourceId])
        guard !affectedAskIds.isEmpty else { return }

        let currentFingerprints = try currentExpenseEntryFingerprintsLocked(sourceId: sourceId)
        for askId in affectedAskIds {
            guard let record = try querySpendAskRecordsLocked(whereClause: "WHERE id = ?", bind: { stmt in
                sqlite3_bind_text(stmt, 1, askId, -1, sqliteTransient)
            }).first else {
                continue
            }
            let citationsFromSource = record.allCitations.filter { $0.sourceId == sourceId }
            let mustInvalidate: Bool
            if record.status == .emptyNoData {
                mustInvalidate = true
            } else if citationsFromSource.isEmpty {
                mustInvalidate = true
            } else {
                mustInvalidate = citationsFromSource.contains { citation in
                    guard let currentFP = currentFingerprints[citation.entryId] else {
                        return true // entry dropped / access narrowed
                    }
                    return currentFP != citation.fingerprint
                }
            }
            if mustInvalidate {
                try runStatement(
                    """
                    UPDATE spend_ask_records
                    SET status = 'invalidated_source_revoked',
                        currency_totals_json = NULL,
                        coverage_json = NULL,
                        invalidation_reason = ?,
                        updated_at_ms = ?
                    WHERE id = ?;
                    """
                ) { stmt in
                    sqlite3_bind_text(stmt, 1, "对应来源已更新且原凭证发生变化，历史结果已失效，请重新提问", -1, sqliteTransient)
                    sqlite3_bind_int64(stmt, 2, nowMs)
                    sqlite3_bind_text(stmt, 3, askId, -1, sqliteTransient)
                }
                try runStatement(
                    "DELETE FROM spend_ask_source_refs WHERE ask_id = ?;"
                ) { stmt in
                    sqlite3_bind_text(stmt, 1, askId, -1, sqliteTransient)
                }
            }
        }
    }

    /// Called inside `confirmDeletion(scope: .importedSourcesAndCaches)`.
    /// Invalidates all non-invalidated spend ask records and wipes every cached total, title, and citation,
    /// while preserving only metadata-only invalidated history records.
    func invalidateAllSpendAskRecordsForPrivacyWipeLocked(nowMs: Int64) throws {
        try runStatement(
            """
            UPDATE spend_ask_records
            SET status = 'invalidated_source_revoked',
                currency_totals_json = NULL,
                coverage_json = NULL,
                invalidation_reason = '外来来源已清除，历史金额与凭证已失效',
                updated_at_ms = ?
            WHERE status != 'invalidated_source_revoked';
            """
        ) { stmt in
            sqlite3_bind_int64(stmt, 1, nowMs)
        }
        try runStatement("DELETE FROM spend_ask_source_refs;", bind: { _ in })
    }

    // MARK: - Private Locked Helpers

    private func nextSpendAskSeqLocked() throws -> Int64 {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(
            db,
            "SELECT COALESCE(MAX(seq), 0) + 1 FROM spend_ask_records;",
            -1,
            &stmt,
            nil
        ) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else {
            return 1
        }
        return sqlite3_column_int64(stmt, 0)
    }

    private func sourceExistsLocked(id: String) throws -> Bool {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(
            db,
            "SELECT 1 FROM space_sources WHERE id = ? LIMIT 1;",
            -1,
            &stmt,
            nil
        ) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, id, -1, sqliteTransient)
        return sqlite3_step(stmt) == SQLITE_ROW
    }

    private func askIdsReferencingSourcesLocked(sourceIds: [String]) throws -> [String] {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        let placeholders = Array(repeating: "?", count: sourceIds.count).joined(separator: ", ")
        let sql = "SELECT DISTINCT ask_id FROM spend_ask_source_refs WHERE source_id IN (\(placeholders));"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        for (idx, sourceId) in sourceIds.enumerated() {
            sqlite3_bind_text(stmt, Int32(idx + 1), sourceId, -1, sqliteTransient)
        }
        var ids: [String] = []
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_ROW {
                if let askId = columnText(stmt, 0) {
                    ids.append(askId)
                }
            } else if step == SQLITE_DONE {
                break
            } else {
                throw TimelineStoreError.storageUnavailable(lastErrorMessage())
            }
        }
        return ids
    }

    private func currentExpenseEntryFingerprintsLocked(sourceId: String) throws -> [String: String] {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        let sql = """
            SELECT entry_id, fingerprint
            FROM space_entries
            WHERE source_id = ? AND lower(category_key) = 'expense';
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, sourceId, -1, sqliteTransient)
        var map: [String: String] = [:]
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_ROW {
                if let entryId = columnText(stmt, 0), let fp = columnText(stmt, 1) {
                    map[entryId] = fp
                }
            } else if step == SQLITE_DONE {
                break
            } else {
                throw TimelineStoreError.storageUnavailable(lastErrorMessage())
            }
        }
        return map
    }

    private func sourceIdsForAskLocked(askId: String) throws -> [String] {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        let sql = "SELECT source_id FROM spend_ask_source_refs WHERE ask_id = ? ORDER BY source_id ASC;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, askId, -1, sqliteTransient)
        var out: [String] = []
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_ROW {
                if let sid = columnText(stmt, 0) {
                    out.append(sid)
                }
            } else if step == SQLITE_DONE {
                break
            } else {
                throw TimelineStoreError.storageUnavailable(lastErrorMessage())
            }
        }
        return out
    }

    private func querySpendAskRecordsLocked(
        whereClause: String?,
        bind: ((OpaquePointer) -> Void)?
    ) throws -> [SpendAskRecord] {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        let sql = """
            SELECT id, request_id, question,
                   window_kind, window_start_day, window_end_day_exclusive, window_tz_id, window_label,
                   status, channel_version, currency_totals_json, coverage_json, invalidation_reason,
                   created_at_ms, updated_at_ms
            FROM spend_ask_records
            \(whereClause ?? "")
            ORDER BY created_at_ms DESC, seq DESC, id ASC;
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        bind?(stmt)

        let decoder = JSONDecoder()
        var records: [SpendAskRecord] = []
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_ROW {
                guard let idText = columnText(stmt, 0),
                      let id = UUID(uuidString: idText),
                      let requestId = columnText(stmt, 1),
                      let question = columnText(stmt, 2),
                      let windowKindRaw = columnText(stmt, 3),
                      let windowKind = SpendAskWindowKind(rawValue: windowKindRaw),
                      let startDayText = columnText(stmt, 4),
                      let startDay = EventCalendarDay(strictISOString: startDayText),
                      let endDayExclText = columnText(stmt, 5),
                      let endDayExcl = EventCalendarDay(strictISOString: endDayExclText),
                      let tzId = columnText(stmt, 6),
                      let windowLabel = columnText(stmt, 7),
                      let statusRaw = columnText(stmt, 8),
                      let status = SpendAskAnswerStatus(rawValue: statusRaw),
                      let channelVersion = columnText(stmt, 9) else {
                    throw TimelineStoreError.storageUnavailable("Corrupt spend ask record row")
                }

                let totalsJSON = columnText(stmt, 10)
                let coverageJSON = columnText(stmt, 11)
                let invalidationReason = columnText(stmt, 12)
                let createdAt = Self.fromEpochMs(sqlite3_column_int64(stmt, 13))
                let updatedAt = Self.fromEpochMs(sqlite3_column_int64(stmt, 14))

                let totals: [SpendAskCurrencyTotal]
                let coverage: SpendAskCoverageInfo?
                let referencedSources: [String]
                if status == .invalidatedSourceRevoked {
                    totals = []
                    coverage = nil
                    referencedSources = []
                } else {
                    if let totalsJSON, let data = totalsJSON.data(using: .utf8) {
                        totals = try decoder.decode([SpendAskCurrencyTotal].self, from: data)
                    } else {
                        totals = []
                    }
                    if let coverageJSON, let data = coverageJSON.data(using: .utf8) {
                        coverage = try decoder.decode(SpendAskCoverageInfo.self, from: data)
                    } else {
                        coverage = nil
                    }
                    referencedSources = try sourceIdsForAskLocked(askId: idText)
                }

                let window = SpendAskResolvedWindow(
                    kind: windowKind,
                    startDay: startDay,
                    endDayExclusive: endDayExcl,
                    timeZoneId: tzId,
                    displayLabel: windowLabel
                )
                records.append(
                    SpendAskRecord(
                        id: id,
                        requestId: requestId,
                        question: question,
                        window: window,
                        status: status,
                        channelVersion: channelVersion,
                        referencedSourceIds: referencedSources,
                        currencyTotals: totals,
                        coverage: coverage,
                        invalidationReason: invalidationReason,
                        createdAt: createdAt,
                        updatedAt: updatedAt
                    )
                )
            } else if step == SQLITE_DONE {
                break
            } else {
                throw TimelineStoreError.storageUnavailable(lastErrorMessage())
            }
        }
        return records
    }
}
