import Foundation
import SQLite3

extension SQLiteTimelineStore: DeviceAssetsStore {
    /// Additive PA-18 tables: opening archives from earlier tickets creates empty
    /// `device_repair_bindings` and `device_lifecycle_dates` tables without altering existing
    /// captures, events, local results, matters, or space tables.
    /// PA-18 NEVER writes to `space_entries` or `space_sources`.
    func createDeviceAssetsTablesIfNeeded() throws {
        try exec("""
            CREATE TABLE IF NOT EXISTS device_repair_bindings (
                matter_id TEXT PRIMARY KEY NOT NULL REFERENCES matters(id),
                source_id TEXT,
                source_entry_id TEXT,
                derived_device_title TEXT,
                state TEXT NOT NULL CHECK (state IN ('bound', 'source_revoked', 'unbound')),
                revision INTEGER NOT NULL CHECK (revision >= 1),
                created_at_ms INTEGER NOT NULL,
                updated_at_ms INTEGER NOT NULL,
                CHECK (
                    (state = 'bound' AND source_id IS NOT NULL AND length(trim(source_id)) > 0
                        AND source_entry_id IS NOT NULL AND length(trim(source_entry_id)) > 0)
                    OR
                    (state IN ('source_revoked', 'unbound')
                        AND source_id IS NULL
                        AND source_entry_id IS NULL
                        AND derived_device_title IS NULL)
                )
            );
            CREATE INDEX IF NOT EXISTS idx_device_repair_bindings_source_entry
                ON device_repair_bindings(source_id, source_entry_id)
                WHERE state = 'bound';
            CREATE INDEX IF NOT EXISTS idx_device_repair_bindings_source
                ON device_repair_bindings(source_id);

            CREATE TABLE IF NOT EXISTS device_lifecycle_dates (
                source_id TEXT NOT NULL CHECK (length(trim(source_id)) > 0),
                source_entry_id TEXT NOT NULL CHECK (length(trim(source_entry_id)) > 0),
                start_day TEXT CHECK (start_day IS NULL OR length(trim(start_day)) = 10),
                retired_day TEXT CHECK (retired_day IS NULL OR length(trim(retired_day)) = 10),
                updated_at_ms INTEGER NOT NULL,
                PRIMARY KEY (source_id, source_entry_id),
                CHECK (start_day IS NULL OR retired_day IS NULL OR retired_day >= start_day)
            );
            CREATE INDEX IF NOT EXISTS idx_device_lifecycle_dates_source
                ON device_lifecycle_dates(source_id);
            """)
    }

    public func fetchDeviceSources() throws -> [ImportedSpaceSource] {
        let allSources = try fetchSources()
        return allSources.filter { DeviceAssetsEngine.isDeviceSource($0) }
    }

    public func fetchDeviceSourceEntries() throws -> [DeviceSourceEntryRecord] {
        let allowedKeys = DeviceAssetsEngine.relevantCategoryKeys.sorted()
        let placeholders = Array(repeating: "?", count: allowedKeys.count).joined(separator: ", ")

        lock.lock()
        defer { lock.unlock() }
        return try queryDeviceSourceEntriesLocked(
            whereClause: "WHERE lower(e.category_key) IN (\(placeholders))",
            orderByClause: "ORDER BY e.source_id ASC, e.seq ASC"
        ) { stmt in
            for (idx, key) in allowedKeys.enumerated() {
                sqlite3_bind_text(stmt, Int32(idx + 1), key, -1, sqliteTransient)
            }
        }
    }

    public func fetchDeviceRepairBindings() throws -> [DeviceRepairBinding] {
        lock.lock()
        defer { lock.unlock() }
        return try queryDeviceRepairBindingsLocked(whereClause: nil, bind: nil)
    }

    public func fetchDeviceLifecycleDates() throws -> [DeviceLifecycleDates] {
        lock.lock()
        defer { lock.unlock() }
        return try queryDeviceLifecycleDatesLocked(whereClause: nil, bind: nil)
    }

    public func startDeviceRepair(
        sourceId: String,
        sourceEntryId: String,
        repairNote: String,
        nextStep: String? = nil,
        triggerAt: Date? = nil,
        waitingOn: String? = nil,
        requestId: String = UUID().uuidString
    ) throws -> DeviceRepairFollowUpReceipt {
        let trimmedSourceId = sourceId.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedEntryId = sourceEntryId.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedNote = repairNote.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedNextStep = nextStep?.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedWaitingOn = waitingOn?.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmedSourceId.isEmpty, !trimmedEntryId.isEmpty else {
            throw TimelineStoreError.invalidDeviceAsset("必须指定明确的设备来源 ID")
        }
        guard !trimmedNote.isEmpty else {
            throw TimelineStoreError.invalidDeviceAsset("请写下本机维修说明")
        }
        if let waitTarget = trimmedWaitingOn, !waitTarget.isEmpty, triggerAt == nil {
            throw TimelineStoreError.invalidDeviceAsset("设置等回复时必须提供最迟约定时间")
        }

        let captureRequestId = "\(requestId)-capture"
        let addPromiseRequestId = "\(requestId)-add-promise"
        let confirmPromiseRequestId = "\(requestId)-confirm-promise"

        // Execute the ENTIRE repair creation & device binding inside ONE locked `BEGIN IMMEDIATE`
        // transaction so any error (fault injection, concurrent revoke, invalid waiting deadline)
        // rolls back completely with ZERO orphaned capture/promise/matter/binding rows.
        return try lock.withLock {
            try withTransaction {
                // Idempotent `requestId` replay: if this request already created a repair,
                // cleanly return the existing receipt without duplicating rows or violating PK.
                if let existingCapture = try queryExistingReceipt(requestId: captureRequestId),
                   let existingPromise = try localResultsByAddRequestLocked(requestId: addPromiseRequestId)?.first,
                   let existingMatter = try matterBySourceLocalResultLocked(localResultId: existingPromise.id),
                   let existingBinding = try deviceRepairBindingLocked(matterId: existingMatter.id) {
                    return DeviceRepairFollowUpReceipt(
                        binding: existingBinding,
                        matter: existingMatter,
                        entry: existingCapture.entry,
                        localResult: existingPromise
                    )
                }

                // Verify the exact imported device exists by `(sourceId, sourceEntryId)` inside the transaction.
                guard let currentDevice = try fetchDeviceSourceEntryLocked(
                    sourceId: trimmedSourceId,
                    entryId: trimmedEntryId
                ) else {
                    throw TimelineStoreError.deviceNotFound
                }

                // Strictly store ONLY the owner's own written `trimmedNote` in capture/promise/matter —
                // NEVER copy the imported device title into own text so source revocation cannot leak it.
                let now = clock.now()
                let captureReceipt = try saveCaptureLocked(
                    rawText: trimmedNote,
                    requestId: captureRequestId,
                    occurrence: .instant(now),
                    consumeFault: false
                )
                let addedResults = try addLocalResultsLocked(
                    entryId: captureReceipt.entry.id,
                    drafts: [LocalResultDraft(kind: .promise(text: trimmedNote))],
                    requestId: addPromiseRequestId,
                    consumeFault: false
                )
                guard let promiseDraft = addedResults.results.first else {
                    throw TimelineStoreError.storageUnavailable("Failed to create promise draft for device repair")
                }
                let confirmedReceipt = try confirmLocalResultsLocked(
                    entryId: captureReceipt.entry.id,
                    items: [LocalResultGuard(promiseDraft)],
                    requestId: confirmPromiseRequestId,
                    consumeFault: false
                )
                guard let confirmedPromise = confirmedReceipt.confirmedResults.first else {
                    throw TimelineStoreError.storageUnavailable("Failed to confirm promise for device repair")
                }

                let resolvedNextStep = (trimmedNextStep?.isEmpty == false) ? trimmedNextStep : trimmedNote
                let promoted = try promotePromiseLocked(
                    localResultId: confirmedPromise.id,
                    nextStep: resolvedNextStep,
                    triggerAt: triggerAt,
                    consumeFault: false
                )

                var finalMatter = promoted.matter
                if let waitTarget = trimmedWaitingOn, !waitTarget.isEmpty, let deadline = triggerAt {
                    finalMatter = try setMatterWaitingLocked(
                        MatterGuard(finalMatter),
                        waitingOn: waitTarget,
                        triggerAt: deadline,
                        nextStep: resolvedNextStep,
                        consumeFault: false
                    )
                }

                let nowMs = Self.toEpochMs(clock.now())
                try runStatement(
                    """
                    INSERT INTO device_repair_bindings
                        (matter_id, source_id, source_entry_id, derived_device_title, state, revision, created_at_ms, updated_at_ms)
                    VALUES (?, ?, ?, ?, 'bound', 1, ?, ?);
                    """
                ) { stmt in
                    sqlite3_bind_text(stmt, 1, finalMatter.id.uuidString, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 2, currentDevice.sourceId, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 3, currentDevice.sourceEntryId, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 4, currentDevice.title, -1, sqliteTransient)
                    sqlite3_bind_int64(stmt, 5, nowMs)
                    sqlite3_bind_int64(stmt, 6, nowMs)
                }

                if faultInjector.consumeFailureIfArmed() {
                    throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
                }

                guard let savedBinding = try deviceRepairBindingLocked(matterId: finalMatter.id) else {
                    throw TimelineStoreError.storageUnavailable("Corrupt device repair binding row")
                }
                return DeviceRepairFollowUpReceipt(
                    binding: savedBinding,
                    matter: finalMatter,
                    entry: captureReceipt.entry,
                    localResult: confirmedPromise
                )
            }
        }
    }

    public func unbindDeviceRepair(matterId: UUID) throws -> DeviceRepairBinding {
        lock.lock()
        defer { lock.unlock() }
        return try withTransaction {
            guard let existing = try deviceRepairBindingLocked(matterId: matterId) else {
                throw TimelineStoreError.deviceBindingNotFound
            }
            if existing.state == .unbound {
                return existing
            }
            let nowMs = Self.toEpochMs(clock.now())
            try runStatement(
                """
                UPDATE device_repair_bindings
                SET source_id = NULL, source_entry_id = NULL, derived_device_title = NULL,
                    state = 'unbound', revision = revision + 1, updated_at_ms = ?
                WHERE matter_id = ?;
                """
            ) { stmt in
                sqlite3_bind_int64(stmt, 1, nowMs)
                sqlite3_bind_text(stmt, 2, matterId.uuidString, -1, sqliteTransient)
            }
            if faultInjector.consumeFailureIfArmed() {
                throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
            }
            guard let updated = try deviceRepairBindingLocked(matterId: matterId) else {
                throw TimelineStoreError.storageUnavailable("Corrupt device repair binding row")
            }
            return updated
        }
    }

    public func setDeviceLifecycleDates(
        sourceId: String,
        sourceEntryId: String,
        startDay: EventCalendarDay?,
        retiredDay: EventCalendarDay?
    ) throws -> DeviceLifecycleDates {
        let trimmedSourceId = sourceId.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedEntryId = sourceEntryId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedSourceId.isEmpty, !trimmedEntryId.isEmpty else {
            throw TimelineStoreError.invalidDeviceAsset("必须指定明确的设备来源 ID")
        }
        if let startDay {
            guard EventCalendarDay(strictISOString: startDay.isoString) != nil else {
                throw TimelineStoreError.invalidDeviceAsset("启用日期不是有效的公历日期")
            }
        }
        if let retiredDay {
            guard EventCalendarDay(strictISOString: retiredDay.isoString) != nil else {
                throw TimelineStoreError.invalidDeviceAsset("停用日期不是有效的公历日期")
            }
        }
        if let startDay, let retiredDay, retiredDay < startDay {
            throw TimelineStoreError.invalidDeviceAsset("停用日期不能早于启用日期")
        }

        lock.lock()
        defer { lock.unlock() }
        return try withTransaction {
            let now = clock.now()
            let today = EventCalendarDay(date: now, timeZone: clock.currentTimeZone())
            if let retiredDay, retiredDay > today {
                throw TimelineStoreError.invalidDeviceAsset("停用日期不能晚于今天（\(today.isoString)）")
            }
            guard try fetchDeviceSourceEntryLocked(
                sourceId: trimmedSourceId,
                entryId: trimmedEntryId
            ) != nil else {
                throw TimelineStoreError.deviceNotFound
            }

            let nowMs = Self.toEpochMs(now)
            try runStatement(
                """
                INSERT INTO device_lifecycle_dates
                    (source_id, source_entry_id, start_day, retired_day, updated_at_ms)
                VALUES (?, ?, ?, ?, ?)
                ON CONFLICT(source_id, source_entry_id) DO UPDATE SET
                    start_day = excluded.start_day,
                    retired_day = excluded.retired_day,
                    updated_at_ms = excluded.updated_at_ms;
                """
            ) { stmt in
                sqlite3_bind_text(stmt, 1, trimmedSourceId, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 2, trimmedEntryId, -1, sqliteTransient)
                if let startDay {
                    sqlite3_bind_text(stmt, 3, startDay.isoString, -1, sqliteTransient)
                } else {
                    sqlite3_bind_null(stmt, 3)
                }
                if let retiredDay {
                    sqlite3_bind_text(stmt, 4, retiredDay.isoString, -1, sqliteTransient)
                } else {
                    sqlite3_bind_null(stmt, 4)
                }
                sqlite3_bind_int64(stmt, 5, nowMs)
            }
            if faultInjector.consumeFailureIfArmed() {
                throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
            }
            guard let saved = try deviceLifecycleDatesLocked(
                sourceId: trimmedSourceId,
                sourceEntryId: trimmedEntryId
            ) else {
                throw TimelineStoreError.storageUnavailable("Corrupt device lifecycle dates row")
            }
            return saved
        }
    }

    /// Called atomically inside `revokeSource` so revoked device sources IMMEDIATELY clear
    /// `source_id`, `source_entry_id`, and `derived_device_title`, delete `device_lifecycle_dates`
    /// referencing revoked external `(source_id, source_entry_id)` identifiers, and preserve the
    /// owner's own local `matters` & `matter_history` intact while preventing same-name re-binding.
    func detachDeviceRepairBindingsForRevokedSourcesLocked(sourceIds: [String], nowMs: Int64) throws {
        for sourceId in sourceIds {
            try runStatement(
                """
                UPDATE device_repair_bindings
                SET source_id = NULL, source_entry_id = NULL, derived_device_title = NULL,
                    state = 'source_revoked', revision = revision + 1, updated_at_ms = ?
                WHERE source_id = ? AND state = 'bound';
                """
            ) { stmt in
                sqlite3_bind_int64(stmt, 1, nowMs)
                sqlite3_bind_text(stmt, 2, sourceId, -1, sqliteTransient)
            }
            try runStatement("DELETE FROM device_lifecycle_dates WHERE source_id = ?;") { stmt in
                sqlite3_bind_text(stmt, 1, sourceId, -1, sqliteTransient)
            }
        }
    }

    /// Detaches every `.bound` device repair binding when all imported sources are wiped (PA-21).
    func detachAllBoundDeviceRepairBindingsLocked(nowMs: Int64) throws {
        try runStatement(
            """
            UPDATE device_repair_bindings
            SET source_id = NULL, source_entry_id = NULL, derived_device_title = NULL,
                state = 'source_revoked', revision = revision + 1, updated_at_ms = ?
            WHERE state = 'bound';
            """
        ) { stmt in
            sqlite3_bind_int64(stmt, 1, nowMs)
        }
    }

    /// Clears all `device_lifecycle_dates` rows referencing external sources (PA-21 imported wipe).
    func deleteAllDeviceLifecycleDatesLocked() throws {
        try runStatement("DELETE FROM device_lifecycle_dates;", bind: { _ in })
    }

    /// Called atomically inside `applyPackage` when replacing an existing source so any device
    /// entry removed by the refreshed snapshot detaches its bound repairs (clearing derived title)
    /// and cleans up orphaned `device_lifecycle_dates` rows.
    func reconcileDeviceAssetsAfterSourceRefreshLocked(sourceId: String, nowMs: Int64) throws {
        let allowedKeys = DeviceAssetsEngine.relevantCategoryKeys.sorted()
        let placeholders = Array(repeating: "?", count: allowedKeys.count).joined(separator: ", ")

        try runStatement(
            """
            UPDATE device_repair_bindings
            SET source_id = NULL, source_entry_id = NULL, derived_device_title = NULL,
                state = 'source_revoked', revision = revision + 1, updated_at_ms = ?
            WHERE source_id = ? AND state = 'bound'
              AND NOT EXISTS (
                  SELECT 1 FROM space_entries e
                  WHERE e.source_id = device_repair_bindings.source_id
                    AND e.entry_id = device_repair_bindings.source_entry_id
                    AND lower(e.category_key) IN (\(placeholders))
              );
            """
        ) { stmt in
            sqlite3_bind_int64(stmt, 1, nowMs)
            sqlite3_bind_text(stmt, 2, sourceId, -1, sqliteTransient)
            for (idx, key) in allowedKeys.enumerated() {
                sqlite3_bind_text(stmt, Int32(idx + 3), key, -1, sqliteTransient)
            }
        }

        try runStatement(
            """
            DELETE FROM device_lifecycle_dates
            WHERE source_id = ?
              AND NOT EXISTS (
                  SELECT 1 FROM space_entries e
                  WHERE e.source_id = device_lifecycle_dates.source_id
                    AND e.entry_id = device_lifecycle_dates.source_entry_id
                    AND lower(e.category_key) IN (\(placeholders))
              );
            """
        ) { stmt in
            sqlite3_bind_text(stmt, 1, sourceId, -1, sqliteTransient)
            for (idx, key) in allowedKeys.enumerated() {
                sqlite3_bind_text(stmt, Int32(idx + 2), key, -1, sqliteTransient)
            }
        }
    }

    // MARK: - Private Locked Helpers

    private func fetchDeviceSourceEntryLocked(
        sourceId: String,
        entryId: String
    ) throws -> DeviceSourceEntryRecord? {
        let allowedKeys = DeviceAssetsEngine.relevantCategoryKeys.sorted()
        let placeholders = Array(repeating: "?", count: allowedKeys.count).joined(separator: ", ")
        return try queryDeviceSourceEntriesLocked(
            whereClause: "WHERE e.source_id = ? AND e.entry_id = ? AND lower(e.category_key) IN (\(placeholders))",
            orderByClause: "LIMIT 1"
        ) { stmt in
            sqlite3_bind_text(stmt, 1, sourceId, -1, sqliteTransient)
            sqlite3_bind_text(stmt, 2, entryId, -1, sqliteTransient)
            for (idx, key) in allowedKeys.enumerated() {
                sqlite3_bind_text(stmt, Int32(idx + 3), key, -1, sqliteTransient)
            }
        }.first
    }

    private func queryDeviceSourceEntriesLocked(
        whereClause: String,
        orderByClause: String,
        bind: ((OpaquePointer) -> Void)?
    ) throws -> [DeviceSourceEntryRecord] {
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

        var records: [DeviceSourceEntryRecord] = []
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
                guard let values = Self.fastDecodePackageValues(Data(valuesJSON.utf8)) else {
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
                records.append(DeviceSourceEntryRecord(spaceName: spaceName, entry: entry))
            } else if step == SQLITE_DONE {
                break
            } else {
                throw TimelineStoreError.storageUnavailable(lastErrorMessage())
            }
        }
        return records
    }

    private func deviceRepairBindingLocked(matterId: UUID) throws -> DeviceRepairBinding? {
        try queryDeviceRepairBindingsLocked(whereClause: "WHERE matter_id = ?") { stmt in
            sqlite3_bind_text(stmt, 1, matterId.uuidString, -1, sqliteTransient)
        }.first
    }

    private func queryDeviceRepairBindingsLocked(
        whereClause: String?,
        bind: ((OpaquePointer) -> Void)?
    ) throws -> [DeviceRepairBinding] {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        let sql = """
            SELECT matter_id, source_id, source_entry_id, derived_device_title, state, revision,
                   created_at_ms, updated_at_ms
            FROM device_repair_bindings
            \(whereClause ?? "")
            ORDER BY updated_at_ms DESC, matter_id ASC;
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        bind?(stmt)

        var bindings: [DeviceRepairBinding] = []
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_ROW {
                guard let matterIdStr = columnText(stmt, 0),
                      let matterId = UUID(uuidString: matterIdStr),
                      let stateRaw = columnText(stmt, 4),
                      let state = DeviceRepairBindingState(rawValue: stateRaw) else {
                    throw TimelineStoreError.storageUnavailable("Corrupt device repair binding row")
                }
                bindings.append(DeviceRepairBinding(
                    matterId: matterId,
                    sourceId: columnText(stmt, 1),
                    sourceEntryId: columnText(stmt, 2),
                    derivedDeviceTitle: columnText(stmt, 3),
                    state: state,
                    revision: Int(sqlite3_column_int64(stmt, 5)),
                    createdAt: Self.fromEpochMs(sqlite3_column_int64(stmt, 6)),
                    updatedAt: Self.fromEpochMs(sqlite3_column_int64(stmt, 7))
                ))
            } else if step == SQLITE_DONE {
                break
            } else {
                throw TimelineStoreError.storageUnavailable(lastErrorMessage())
            }
        }
        return bindings
    }

    private func deviceLifecycleDatesLocked(
        sourceId: String,
        sourceEntryId: String
    ) throws -> DeviceLifecycleDates? {
        try queryDeviceLifecycleDatesLocked(
            whereClause: "WHERE source_id = ? AND source_entry_id = ?"
        ) { stmt in
            sqlite3_bind_text(stmt, 1, sourceId, -1, sqliteTransient)
            sqlite3_bind_text(stmt, 2, sourceEntryId, -1, sqliteTransient)
        }.first
    }

    private func queryDeviceLifecycleDatesLocked(
        whereClause: String?,
        bind: ((OpaquePointer) -> Void)?
    ) throws -> [DeviceLifecycleDates] {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        let sql = """
            SELECT source_id, source_entry_id, start_day, retired_day, updated_at_ms
            FROM device_lifecycle_dates
            \(whereClause ?? "")
            ORDER BY source_id ASC, source_entry_id ASC;
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        bind?(stmt)

        var rows: [DeviceLifecycleDates] = []
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_ROW {
                guard let sourceId = columnText(stmt, 0),
                      let sourceEntryId = columnText(stmt, 1) else {
                    throw TimelineStoreError.storageUnavailable("Corrupt device lifecycle dates row")
                }
                let startDay = columnText(stmt, 2).flatMap(EventCalendarDay.init(strictISOString:))
                let retiredDay = columnText(stmt, 3).flatMap(EventCalendarDay.init(strictISOString:))
                rows.append(DeviceLifecycleDates(
                    sourceId: sourceId,
                    sourceEntryId: sourceEntryId,
                    startDay: startDay,
                    retiredDay: retiredDay,
                    updatedAt: Self.fromEpochMs(sqlite3_column_int64(stmt, 4))
                ))
            } else if step == SQLITE_DONE {
                break
            } else {
                throw TimelineStoreError.storageUnavailable(lastErrorMessage())
            }
        }
        return rows
    }
}
