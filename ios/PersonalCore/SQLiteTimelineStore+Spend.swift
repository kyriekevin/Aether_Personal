import Foundation
import SQLite3

extension SQLiteTimelineStore: SpendStore {
    /// Additive PA-10 table: opening archives from PA-01..PA-08 creates an empty
    /// `spend_candidate_links` table without altering existing captures, events, local results,
    /// space sources or space entries. PA-10 NEVER writes to `space_entries` or `space_sources`.
    func createSpendTablesIfNeeded() throws {
        try exec("""
            CREATE TABLE IF NOT EXISTS spend_candidate_links (
                local_result_id TEXT PRIMARY KEY NOT NULL REFERENCES local_results(id),
                source_id TEXT,
                source_entry_id TEXT,
                state TEXT NOT NULL CHECK (state IN ('linked', 'detached')),
                revision INTEGER NOT NULL CHECK (revision >= 1),
                updated_at_ms INTEGER NOT NULL,
                CHECK (
                    (state = 'linked' AND source_id IS NOT NULL AND length(trim(source_id)) > 0
                        AND source_entry_id IS NOT NULL AND length(trim(source_entry_id)) > 0)
                    OR
                    (state = 'detached' AND source_id IS NULL AND source_entry_id IS NULL)
                )
            );
            CREATE UNIQUE INDEX IF NOT EXISTS idx_spend_links_active_source_entry
                ON spend_candidate_links(source_id, source_entry_id)
                WHERE state = 'linked';
            CREATE INDEX IF NOT EXISTS idx_spend_links_source
                ON spend_candidate_links(source_id);
            """)
    }

    public func fetchSpendSourceEntries() throws -> [SpendSourceEntryRecord] {
        lock.lock()
        defer { lock.unlock() }
        return try querySpendSourceEntriesLocked(
            whereClause: "WHERE lower(e.category_key) IN ('expense', 'budget')",
            orderByClause: "ORDER BY e.source_id ASC, e.seq ASC",
            bind: nil
        )
    }

    public func fetchSpendCandidateLinks() throws -> [SpendCandidateLink] {
        lock.lock()
        defer { lock.unlock() }
        return try querySpendLinksLocked(whereClause: nil, bind: nil)
    }

    public func linkExpenseCandidate(
        localResultId: UUID,
        sourceId: String,
        sourceEntryId: String
    ) throws -> SpendCandidateLink {
        let trimmedSourceId = sourceId.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedEntryId = sourceEntryId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedSourceId.isEmpty, !trimmedEntryId.isEmpty else {
            throw TimelineStoreError.invalidSpendLink("必须指定明确的来源与支出条目 ID")
        }

        lock.lock()
        defer { lock.unlock() }
        return try withTransaction {
            guard let localResult = try localResultLocked(id: localResultId) else {
                throw TimelineStoreError.localResultNotFound
            }
            guard localResult.category == .expenseCandidate, localResult.state == .confirmed else {
                throw TimelineStoreError.invalidSpendLink("只能关联已确认的本机支出候选")
            }

            guard let targetRecord = try fetchSpendExpenseEntryLocked(
                sourceId: trimmedSourceId,
                entryId: trimmedEntryId
            ) else {
                throw TimelineStoreError.invalidSpendLink("找不到对应的已导入来源支出条目")
            }

            // Enforce same-currency match and eligible actual classification at the persistence boundary.
            let eligibility = SpendReconciliationEngine.evaluateLinkEligibility(for: targetRecord)
            guard eligibility.currency == SpendMoney.defaultCurrency else {
                throw TimelineStoreError.invalidSpendLink(
                    "仅可关联同币种（\(SpendMoney.defaultCurrency)）的来源支出条目，当前来源为 \(eligibility.currency)"
                )
            }
            guard eligibility.classification == .includedActual else {
                throw TimelineStoreError.invalidSpendLink(
                    "只能关联已核实且计入实际的来源支出条目（不可关联作废、他付、计划、报销或待核对条目）"
                )
            }

            if let existingForSource = try activeSpendLinkForSourceEntryLocked(
                sourceId: trimmedSourceId,
                sourceEntryId: trimmedEntryId
            ) {
                if existingForSource.localResultId == localResultId {
                    return existingForSource
                }
                throw TimelineStoreError.spendLinkConflict("该来源支出已关联另一条本机候选，请先取消原关联")
            }

            let nowMs = Self.toEpochMs(clock.now())
            if let existingForCandidate = try spendLinkLocked(localResultId: localResultId) {
                try runStatement(
                    """
                    UPDATE spend_candidate_links
                    SET source_id = ?, source_entry_id = ?, state = 'linked',
                        revision = revision + 1, updated_at_ms = ?
                    WHERE local_result_id = ?;
                    """
                ) { stmt in
                    sqlite3_bind_text(stmt, 1, trimmedSourceId, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 2, trimmedEntryId, -1, sqliteTransient)
                    sqlite3_bind_int64(stmt, 3, nowMs)
                    sqlite3_bind_text(stmt, 4, existingForCandidate.localResultId.uuidString, -1, sqliteTransient)
                }
            } else {
                try runStatement(
                    """
                    INSERT INTO spend_candidate_links
                        (local_result_id, source_id, source_entry_id, state, revision, updated_at_ms)
                    VALUES (?, ?, ?, 'linked', 1, ?);
                    """
                ) { stmt in
                    sqlite3_bind_text(stmt, 1, localResultId.uuidString, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 2, trimmedSourceId, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 3, trimmedEntryId, -1, sqliteTransient)
                    sqlite3_bind_int64(stmt, 4, nowMs)
                }
            }

            if faultInjector.consumeFailureIfArmed() {
                throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
            }
            guard let updated = try spendLinkLocked(localResultId: localResultId) else {
                throw TimelineStoreError.storageUnavailable("Corrupt spend candidate link row")
            }
            return updated
        }
    }

    public func detachExpenseCandidate(localResultId: UUID) throws -> SpendCandidateLink {
        lock.lock()
        defer { lock.unlock() }
        return try withTransaction {
            guard let existing = try spendLinkLocked(localResultId: localResultId) else {
                throw TimelineStoreError.spendLinkNotFound
            }
            if existing.state == .detached {
                return existing
            }
            let nowMs = Self.toEpochMs(clock.now())
            try detachSpendLinksLocked(
                whereClause: "local_result_id = ? AND state = 'linked'",
                nowMs: nowMs
            ) { stmt in
                sqlite3_bind_text(stmt, 2, localResultId.uuidString, -1, sqliteTransient)
            }
            if faultInjector.consumeFailureIfArmed() {
                throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
            }
            guard let updated = try spendLinkLocked(localResultId: localResultId) else {
                throw TimelineStoreError.storageUnavailable("Corrupt spend candidate link row")
            }
            return updated
        }
    }

    /// Called inside `undoLocalResult` transaction when a PA-05 expense candidate is undone.
    /// Detaches any active candidate link without touching `space_entries`.
    func detachSpendLinkForUndoneCandidateLocked(localResultId: UUID, nowMs: Int64) throws {
        try detachSpendLinksLocked(
            whereClause: "local_result_id = ? AND state = 'linked'",
            nowMs: nowMs
        ) { stmt in
            sqlite3_bind_text(stmt, 2, localResultId.uuidString, -1, sqliteTransient)
        }
    }

    /// Called inside `revokeSource` transaction so revoked source references are cleared immediately
    /// and local candidates never secretly re-bind to another source entry.
    func detachSpendLinksForRevokedSourcesLocked(sourceIds: [String], nowMs: Int64) throws {
        for sourceId in sourceIds {
            try detachSpendLinksLocked(
                whereClause: "source_id = ? AND state = 'linked'",
                nowMs: nowMs
            ) { stmt in
                sqlite3_bind_text(stmt, 2, sourceId, -1, sqliteTransient)
            }
        }
    }

    // MARK: - Private Locked Helpers

    private func detachSpendLinksLocked(
        whereClause: String,
        nowMs: Int64,
        bindPredicate: (OpaquePointer) -> Void
    ) throws {
        try runStatement(
            """
            UPDATE spend_candidate_links
            SET source_id = NULL, source_entry_id = NULL, state = 'detached',
                revision = revision + 1, updated_at_ms = ?
            WHERE \(whereClause);
            """
        ) { stmt in
            sqlite3_bind_int64(stmt, 1, nowMs)
            bindPredicate(stmt)
        }
    }

    private func fetchSpendExpenseEntryLocked(
        sourceId: String,
        entryId: String
    ) throws -> SpendSourceEntryRecord? {
        try querySpendSourceEntriesLocked(
            whereClause: "WHERE e.source_id = ? AND e.entry_id = ? AND lower(e.category_key) = 'expense'",
            orderByClause: "LIMIT 1"
        ) { stmt in
            sqlite3_bind_text(stmt, 1, sourceId, -1, sqliteTransient)
            sqlite3_bind_text(stmt, 2, entryId, -1, sqliteTransient)
        }.first
    }

    private func querySpendSourceEntriesLocked(
        whereClause: String,
        orderByClause: String,
        bind: ((OpaquePointer) -> Void)?
    ) throws -> [SpendSourceEntryRecord] {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        let sql = """
            SELECT e.source_id, e.entry_id, e.category_key, e.category_name, e.title, e.status, e.phase,
                   e.values_json, e.fingerprint, e.observed_at_text,
                   s.source_instance, s.space_id, s.scope_id, s.space_name
            FROM space_entries e
            JOIN space_sources s ON s.id = e.source_id
            \(whereClause)
            \(orderByClause);
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        bind?(stmt)

        var records: [SpendSourceEntryRecord] = []
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_ROW {
                guard let entryId = columnText(stmt, 1),
                      let categoryKey = columnText(stmt, 2),
                      let categoryName = columnText(stmt, 3),
                      let title = columnText(stmt, 4),
                      let status = columnText(stmt, 5),
                      let phase = columnText(stmt, 6),
                      let valuesJSON = columnText(stmt, 7),
                      let fingerprint = columnText(stmt, 8),
                      let observedAtText = columnText(stmt, 9),
                      let sourceInstance = columnText(stmt, 10),
                      let spaceId = columnText(stmt, 11),
                      let scopeId = columnText(stmt, 12),
                      let spaceName = columnText(stmt, 13) else {
                    throw TimelineStoreError.storageUnavailable("Corrupt space entry row in local archive")
                }
                let valuesData = Data(valuesJSON.utf8)
                guard let values = Self.fastDecodePackageValues(valuesData) else {
                    throw TimelineStoreError.storageUnavailable("Corrupt space entry values in local archive")
                }
                let entry = StoredSpaceEntry(
                    id: entryId,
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
                        entryId: entryId,
                        fingerprint: fingerprint,
                        observedAt: observedAtText
                    )
                )
                records.append(SpendSourceEntryRecord(spaceName: spaceName, entry: entry))
            } else if step == SQLITE_DONE {
                break
            } else {
                throw TimelineStoreError.storageUnavailable(lastErrorMessage())
            }
        }
        return records
    }

    private func spendLinkLocked(localResultId: UUID) throws -> SpendCandidateLink? {
        try querySpendLinksLocked(whereClause: "WHERE local_result_id = ?") { stmt in
            sqlite3_bind_text(stmt, 1, localResultId.uuidString, -1, sqliteTransient)
        }.first
    }

    private func activeSpendLinkForSourceEntryLocked(
        sourceId: String,
        sourceEntryId: String
    ) throws -> SpendCandidateLink? {
        try querySpendLinksLocked(
            whereClause: "WHERE source_id = ? AND source_entry_id = ? AND state = 'linked'"
        ) { stmt in
            sqlite3_bind_text(stmt, 1, sourceId, -1, sqliteTransient)
            sqlite3_bind_text(stmt, 2, sourceEntryId, -1, sqliteTransient)
        }.first
    }

    private func querySpendLinksLocked(
        whereClause: String?,
        bind: ((OpaquePointer) -> Void)?
    ) throws -> [SpendCandidateLink] {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        let sql = """
            SELECT local_result_id, source_id, source_entry_id, state, revision, updated_at_ms
            FROM spend_candidate_links
            \(whereClause ?? "")
            ORDER BY updated_at_ms DESC, local_result_id ASC;
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        bind?(stmt)

        var links: [SpendCandidateLink] = []
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_ROW {
                guard let idText = columnText(stmt, 0),
                      let localResultId = UUID(uuidString: idText),
                      let stateRaw = columnText(stmt, 3),
                      let state = SpendCandidateLinkState(rawValue: stateRaw) else {
                    throw TimelineStoreError.storageUnavailable("Corrupt spend candidate link row")
                }
                let sourceId = columnText(stmt, 1)
                let sourceEntryId = columnText(stmt, 2)
                let revision = Int(sqlite3_column_int64(stmt, 4))
                let updatedAtMs = sqlite3_column_int64(stmt, 5)
                links.append(SpendCandidateLink(
                    localResultId: localResultId,
                    sourceId: sourceId,
                    sourceEntryId: sourceEntryId,
                    state: state,
                    revision: revision,
                    updatedAt: Self.fromEpochMs(updatedAtMs)
                ))
            } else if step == SQLITE_DONE {
                break
            } else {
                throw TimelineStoreError.storageUnavailable(lastErrorMessage())
            }
        }
        return links
    }

    /// Fast, zero-throw JSON object decoder for `[String: PackageValue]`, avoiding `JSONDecoder`'s
    /// repeated `try?` single-value-container probes when loading thousands of expense rows.
    private static func fastDecodePackageValues(_ data: Data) -> [String: PackageValue]? {
        guard let raw = try? JSONSerialization.jsonObject(with: data, options: []),
              let dict = raw as? [String: Any] else {
            return nil
        }
        var out: [String: PackageValue] = [:]
        out.reserveCapacity(dict.count)
        for (key, value) in dict {
            guard let converted = convertJSONValue(value) else { return nil }
            out[key] = converted
        }
        return out
    }

    private static func convertJSONValue(_ raw: Any) -> PackageValue? {
        if raw is NSNull {
            return .null
        }
        if let str = raw as? String {
            return .string(str)
        }
        if let num = raw as? NSNumber {
            if CFGetTypeID(num) == CFBooleanGetTypeID() {
                return .bool(num.boolValue)
            }
            let objCType = num.objCType.pointee
            if objCType == CChar(UnicodeScalar("d").value) || objCType == CChar(UnicodeScalar("f").value) {
                return .double(num.doubleValue)
            }
            return .int(num.int64Value)
        }
        if let arr = raw as? [Any] {
            var converted: [PackageValue] = []
            converted.reserveCapacity(arr.count)
            for elem in arr {
                guard let item = convertJSONValue(elem) else { return nil }
                converted.append(item)
            }
            return .array(converted)
        }
        if let obj = raw as? [String: Any] {
            var converted: [String: PackageValue] = [:]
            converted.reserveCapacity(obj.count)
            for (k, v) in obj {
                guard let item = convertJSONValue(v) else { return nil }
                converted[k] = item
            }
            return .object(converted)
        }
        return nil
    }
}
