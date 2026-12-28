import Foundation
import SQLite3

extension SQLiteTimelineStore: ExperimentStore {
    /// Additive PA-17 tables: opening archives from earlier tickets creates empty
    /// `experiment_caffeine_free_days` and `experiment_coffee_evidence_links` tables without
    /// altering existing tables. PA-17 NEVER writes to `space_entries` or `space_sources`.
    func createExperimentTablesIfNeeded() throws {
        try exec("""
            CREATE TABLE IF NOT EXISTS experiment_caffeine_free_days (
                day TEXT PRIMARY KEY NOT NULL CHECK (length(trim(day)) > 0),
                note TEXT NOT NULL DEFAULT '',
                created_at_ms INTEGER NOT NULL,
                updated_at_ms INTEGER NOT NULL
            );
            CREATE TABLE IF NOT EXISTS experiment_coffee_evidence_links (
                id TEXT PRIMARY KEY NOT NULL,
                local_kind TEXT NOT NULL CHECK (local_kind IN ('local_result', 'quick_coffee')),
                local_id TEXT NOT NULL CHECK (length(trim(local_id)) > 0),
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
            CREATE UNIQUE INDEX IF NOT EXISTS idx_exp_coffee_links_active_local
                ON experiment_coffee_evidence_links(local_kind, local_id)
                WHERE state = 'linked';
            CREATE UNIQUE INDEX IF NOT EXISTS idx_exp_coffee_links_active_source
                ON experiment_coffee_evidence_links(source_id, source_entry_id)
                WHERE state = 'linked';
            CREATE INDEX IF NOT EXISTS idx_exp_coffee_links_source
                ON experiment_coffee_evidence_links(source_id);
            """)
    }

    public func fetchExperimentHealthSources() throws -> [ImportedSpaceSource] {
        let allSources = try fetchSources()
        return allSources.filter { ExperimentComparisonEngine.isHealthSource($0) }
    }

    public func fetchExperimentSourceEntries() throws -> [ExperimentSourceEntryRecord] {
        let sources = try fetchSources()
        var fieldsBySourceAndCategory: [String: Set<String>] = [:]
        for source in sources {
            for cat in source.categories {
                let key = "\(source.id)|\(cat.categoryKey.lowercased())"
                fieldsBySourceAndCategory[key] = Set(cat.fields.map { $0.lowercased() })
            }
        }

        lock.lock()
        defer { lock.unlock() }
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        let sql = """
            SELECT e.source_id, e.entry_id, e.category_key, e.category_name, e.title, e.status, e.phase,
                   e.values_json, e.fingerprint, e.observed_at_text,
                   s.source_instance, s.space_id, s.scope_id, s.space_name
            FROM space_entries e
            JOIN space_sources s ON s.id = e.source_id
            WHERE lower(e.category_key) IN ('meal_drink', 'diet', 'caffeine', 'coffee', 'drink', 'sleep', 'sleep_log', 'body_metric', 'health_sleep')
            ORDER BY e.source_id ASC, e.seq ASC;
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }

        var records: [ExperimentSourceEntryRecord] = []
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_ROW {
                guard let sourceId = columnText(stmt, 0),
                      let entryId = columnText(stmt, 1),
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
                guard let values = Self.fastDecodeExperimentValues(Data(valuesJSON.utf8)) else {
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
                let lookupKey = "\(sourceId)|\(categoryKey.lowercased())"
                records.append(ExperimentSourceEntryRecord(
                    spaceName: spaceName,
                    declaredCategoryFields: fieldsBySourceAndCategory[lookupKey] ?? [],
                    entry: entry
                ))
            } else if step == SQLITE_DONE {
                break
            } else {
                throw TimelineStoreError.storageUnavailable(lastErrorMessage())
            }
        }
        return records
    }

    public func fetchExperimentCaffeineFreeDays() throws -> [ExperimentCaffeineFreeDay] {
        lock.lock()
        defer { lock.unlock() }
        return try queryCaffeineFreeDaysLocked()
    }

    public func setExperimentCaffeineFreeDay(_ day: EventCalendarDay, note: String = "") throws -> ExperimentCaffeineFreeDay {
        let trimmedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        lock.lock()
        defer { lock.unlock() }
        return try withTransaction {
            let nowMs = Self.toEpochMs(clock.now())
            try runStatement(
                """
                INSERT INTO experiment_caffeine_free_days (day, note, created_at_ms, updated_at_ms)
                VALUES (?, ?, ?, ?)
                ON CONFLICT(day) DO UPDATE SET note = excluded.note, updated_at_ms = excluded.updated_at_ms;
                """
            ) { stmt in
                sqlite3_bind_text(stmt, 1, day.isoString, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 2, trimmedNote, -1, sqliteTransient)
                sqlite3_bind_int64(stmt, 3, nowMs)
                sqlite3_bind_int64(stmt, 4, nowMs)
            }
            if faultInjector.consumeFailureIfArmed() {
                throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
            }
            guard let saved = try queryCaffeineFreeDayLocked(day: day) else {
                throw TimelineStoreError.storageUnavailable("Corrupt experiment caffeine-free day row")
            }
            return saved
        }
    }

    public func removeExperimentCaffeineFreeDay(_ day: EventCalendarDay) throws {
        lock.lock()
        defer { lock.unlock() }
        try withTransaction {
            try runStatement("DELETE FROM experiment_caffeine_free_days WHERE day = ?;") { stmt in
                sqlite3_bind_text(stmt, 1, day.isoString, -1, sqliteTransient)
            }
            if faultInjector.consumeFailureIfArmed() {
                throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
            }
        }
    }

    public func fetchExperimentCoffeeEvidenceLinks() throws -> [ExperimentCoffeeEvidenceLink] {
        lock.lock()
        defer { lock.unlock() }
        return try queryExperimentCoffeeLinksLocked(whereClause: nil, bind: nil)
    }

    public func linkExperimentCoffeeEvidence(
        localKind: ExperimentLocalCoffeeKind,
        localId: UUID,
        sourceId: String,
        sourceEntryId: String
    ) throws -> ExperimentCoffeeEvidenceLink {
        let trimmedSourceId = sourceId.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedEntryId = sourceEntryId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedSourceId.isEmpty, !trimmedEntryId.isEmpty else {
            throw TimelineStoreError.invalidExperimentRecord("必须指定明确的来源与饮食条目 ID")
        }

        lock.lock()
        defer { lock.unlock() }
        return try withTransaction {
            // Verify local target exists and is confirmed coffee
            switch localKind {
            case .localResult:
                guard let result = try localResultLocked(id: localId),
                      result.category == .coffee,
                      result.state == .confirmed else {
                    throw TimelineStoreError.invalidExperimentRecord("只能关联已确认的本机咖啡记录")
                }
            case .quickCoffee:
                guard try quickCoffeeExistsConfirmedLocked(id: localId) else {
                    throw TimelineStoreError.invalidExperimentRecord("只能关联已确认的本机一键咖啡记录")
                }
            }

            // Verify imported diet entry exists
            guard try importedDietEntryExistsLocked(sourceId: trimmedSourceId, entryId: trimmedEntryId) else {
                throw TimelineStoreError.invalidExperimentRecord("找不到对应的已授权饮食条目")
            }

            // Enforce 1-to-1 link on imported entry
            if let existingForSource = try activeExperimentLinkForSourceLocked(
                sourceId: trimmedSourceId,
                sourceEntryId: trimmedEntryId
            ) {
                if existingForSource.localKind == localKind && existingForSource.localId == localId {
                    return existingForSource
                }
                throw TimelineStoreError.experimentLinkConflict("该外来饮食条目已关联另一条本机咖啡记录")
            }

            let nowMs = Self.toEpochMs(clock.now())
            let linkId: UUID
            if let existingForLocal = try experimentLinkForLocalLocked(localKind: localKind, localId: localId) {
                linkId = existingForLocal.id
                try runStatement(
                    """
                    UPDATE experiment_coffee_evidence_links
                    SET source_id = ?, source_entry_id = ?, state = 'linked',
                        revision = revision + 1, updated_at_ms = ?
                    WHERE id = ?;
                    """
                ) { stmt in
                    sqlite3_bind_text(stmt, 1, trimmedSourceId, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 2, trimmedEntryId, -1, sqliteTransient)
                    sqlite3_bind_int64(stmt, 3, nowMs)
                    sqlite3_bind_text(stmt, 4, linkId.uuidString, -1, sqliteTransient)
                }
            } else {
                linkId = UUID()
                try runStatement(
                    """
                    INSERT INTO experiment_coffee_evidence_links
                        (id, local_kind, local_id, source_id, source_entry_id, state, revision, updated_at_ms)
                    VALUES (?, ?, ?, ?, ?, 'linked', 1, ?);
                    """
                ) { stmt in
                    sqlite3_bind_text(stmt, 1, linkId.uuidString, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 2, localKind.rawValue, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 3, localId.uuidString, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 4, trimmedSourceId, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 5, trimmedEntryId, -1, sqliteTransient)
                    sqlite3_bind_int64(stmt, 6, nowMs)
                }
            }

            if faultInjector.consumeFailureIfArmed() {
                throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
            }
            guard let updated = try experimentLinkLocked(id: linkId) else {
                throw TimelineStoreError.storageUnavailable("Corrupt experiment coffee evidence link row")
            }
            return updated
        }
    }

    public func detachExperimentCoffeeEvidence(id: UUID) throws -> ExperimentCoffeeEvidenceLink {
        lock.lock()
        defer { lock.unlock() }
        return try withTransaction {
            guard let existing = try experimentLinkLocked(id: id) else {
                throw TimelineStoreError.experimentLinkNotFound
            }
            if existing.state == .detached {
                return existing
            }
            let nowMs = Self.toEpochMs(clock.now())
            try runStatement(
                """
                UPDATE experiment_coffee_evidence_links
                SET source_id = NULL, source_entry_id = NULL, state = 'detached',
                    revision = revision + 1, updated_at_ms = ?
                WHERE id = ?;
                """
            ) { stmt in
                sqlite3_bind_int64(stmt, 1, nowMs)
                sqlite3_bind_text(stmt, 2, id.uuidString, -1, sqliteTransient)
            }
            if faultInjector.consumeFailureIfArmed() {
                throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
            }
            guard let updated = try experimentLinkLocked(id: id) else {
                throw TimelineStoreError.storageUnavailable("Corrupt experiment coffee evidence link row")
            }
            return updated
        }
    }

    /// Called inside `revokeSource` transaction so revoked source references are cleared immediately.
    func detachExperimentCoffeeLinksForRevokedSourcesLocked(sourceIds: [String], nowMs: Int64) throws {
        for sourceId in sourceIds {
            try runStatement(
                """
                UPDATE experiment_coffee_evidence_links
                SET source_id = NULL, source_entry_id = NULL, state = 'detached',
                    revision = revision + 1, updated_at_ms = ?
                WHERE source_id = ? AND state = 'linked';
                """
            ) { stmt in
                sqlite3_bind_int64(stmt, 1, nowMs)
                sqlite3_bind_text(stmt, 2, sourceId, -1, sqliteTransient)
            }
        }
    }

    // MARK: - Private Locked Helpers

    private func quickCoffeeExistsConfirmedLocked(id: UUID) throws -> Bool {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(
            db,
            "SELECT 1 FROM quick_coffee_logs WHERE id = ? AND state = 'confirmed' LIMIT 1;",
            -1,
            &stmt,
            nil
        ) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, id.uuidString, -1, sqliteTransient)
        return sqlite3_step(stmt) == SQLITE_ROW
    }

    private func importedDietEntryExistsLocked(sourceId: String, entryId: String) throws -> Bool {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(
            db,
            """
            SELECT 1 FROM space_entries
            WHERE source_id = ? AND entry_id = ?
              AND lower(category_key) IN ('meal_drink', 'diet', 'caffeine', 'coffee', 'drink')
            LIMIT 1;
            """,
            -1,
            &stmt,
            nil
        ) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, sourceId, -1, sqliteTransient)
        sqlite3_bind_text(stmt, 2, entryId, -1, sqliteTransient)
        return sqlite3_step(stmt) == SQLITE_ROW
    }

    private func queryCaffeineFreeDayLocked(day: EventCalendarDay) throws -> ExperimentCaffeineFreeDay? {
        try queryCaffeineFreeDaysLocked(whereClause: "WHERE day = ?") { stmt in
            sqlite3_bind_text(stmt, 1, day.isoString, -1, sqliteTransient)
        }.first
    }

    private func queryCaffeineFreeDaysLocked(
        whereClause: String? = nil,
        bind: ((OpaquePointer) -> Void)? = nil
    ) throws -> [ExperimentCaffeineFreeDay] {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        let sql = """
            SELECT day, note, created_at_ms, updated_at_ms
            FROM experiment_caffeine_free_days
            \(whereClause ?? "")
            ORDER BY day DESC;
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        bind?(stmt)

        var days: [ExperimentCaffeineFreeDay] = []
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_ROW {
                guard let dayText = columnText(stmt, 0),
                      let parsedDay = EventCalendarDay(isoString: dayText),
                      let note = columnText(stmt, 1) else {
                    throw TimelineStoreError.storageUnavailable("Corrupt experiment caffeine-free day row")
                }
                days.append(ExperimentCaffeineFreeDay(
                    day: parsedDay,
                    note: note,
                    createdAt: Self.fromEpochMs(sqlite3_column_int64(stmt, 2)),
                    updatedAt: Self.fromEpochMs(sqlite3_column_int64(stmt, 3))
                ))
            } else if step == SQLITE_DONE {
                break
            } else {
                throw TimelineStoreError.storageUnavailable(lastErrorMessage())
            }
        }
        return days
    }

    private func experimentLinkLocked(id: UUID) throws -> ExperimentCoffeeEvidenceLink? {
        try queryExperimentCoffeeLinksLocked(whereClause: "WHERE id = ?") { stmt in
            sqlite3_bind_text(stmt, 1, id.uuidString, -1, sqliteTransient)
        }.first
    }

    private func experimentLinkForLocalLocked(
        localKind: ExperimentLocalCoffeeKind,
        localId: UUID
    ) throws -> ExperimentCoffeeEvidenceLink? {
        try queryExperimentCoffeeLinksLocked(whereClause: "WHERE local_kind = ? AND local_id = ?") { stmt in
            sqlite3_bind_text(stmt, 1, localKind.rawValue, -1, sqliteTransient)
            sqlite3_bind_text(stmt, 2, localId.uuidString, -1, sqliteTransient)
        }.first
    }

    private func activeExperimentLinkForSourceLocked(
        sourceId: String,
        sourceEntryId: String
    ) throws -> ExperimentCoffeeEvidenceLink? {
        try queryExperimentCoffeeLinksLocked(
            whereClause: "WHERE source_id = ? AND source_entry_id = ? AND state = 'linked'"
        ) { stmt in
            sqlite3_bind_text(stmt, 1, sourceId, -1, sqliteTransient)
            sqlite3_bind_text(stmt, 2, sourceEntryId, -1, sqliteTransient)
        }.first
    }

    private func queryExperimentCoffeeLinksLocked(
        whereClause: String?,
        bind: ((OpaquePointer) -> Void)?
    ) throws -> [ExperimentCoffeeEvidenceLink] {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        let sql = """
            SELECT id, local_kind, local_id, source_id, source_entry_id, state, revision, updated_at_ms
            FROM experiment_coffee_evidence_links
            \(whereClause ?? "")
            ORDER BY updated_at_ms DESC, id ASC;
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        bind?(stmt)

        var links: [ExperimentCoffeeEvidenceLink] = []
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_ROW {
                guard let idText = columnText(stmt, 0),
                      let id = UUID(uuidString: idText),
                      let kindRaw = columnText(stmt, 1),
                      let kind = ExperimentLocalCoffeeKind(rawValue: kindRaw),
                      let localIdText = columnText(stmt, 2),
                      let localId = UUID(uuidString: localIdText),
                      let stateRaw = columnText(stmt, 5),
                      let state = ExperimentEvidenceLinkState(rawValue: stateRaw) else {
                    throw TimelineStoreError.storageUnavailable("Corrupt experiment coffee evidence link row")
                }
                links.append(ExperimentCoffeeEvidenceLink(
                    id: id,
                    localKind: kind,
                    localId: localId,
                    sourceId: columnText(stmt, 3),
                    sourceEntryId: columnText(stmt, 4),
                    state: state,
                    revision: Int(sqlite3_column_int64(stmt, 6)),
                    updatedAt: Self.fromEpochMs(sqlite3_column_int64(stmt, 7))
                ))
            } else if step == SQLITE_DONE {
                break
            } else {
                throw TimelineStoreError.storageUnavailable(lastErrorMessage())
            }
        }
        return links
    }

    /// Fast zero-throw JSON object decoder for `[String: PackageValue]`.
    private static func fastDecodeExperimentValues(_ data: Data) -> [String: PackageValue]? {
        guard let raw = try? JSONSerialization.jsonObject(with: data, options: []),
              let dict = raw as? [String: Any] else {
            return nil
        }
        var out: [String: PackageValue] = [:]
        out.reserveCapacity(dict.count)
        for (key, value) in dict {
            guard let converted = convertExperimentJSONValue(value) else { return nil }
            out[key] = converted
        }
        return out
    }

    private static func convertExperimentJSONValue(_ raw: Any) -> PackageValue? {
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
                guard let item = convertExperimentJSONValue(elem) else { return nil }
                converted.append(item)
            }
            return .array(converted)
        }
        if let obj = raw as? [String: Any] {
            var converted: [String: PackageValue] = [:]
            converted.reserveCapacity(obj.count)
            for (k, v) in obj {
                guard let item = convertExperimentJSONValue(v) else { return nil }
                converted[k] = item
            }
            return .object(converted)
        }
        return nil
    }
}
