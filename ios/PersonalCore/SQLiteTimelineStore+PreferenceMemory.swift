import Foundation
import SQLite3

extension SQLiteTimelineStore: PreferenceMemoryStore {
    func createPreferenceMemoryTablesIfNeeded() throws {
        try exec("""
            CREATE TABLE IF NOT EXISTS personal_preferences (
                id TEXT PRIMARY KEY NOT NULL,
                request_id TEXT NOT NULL UNIQUE,
                value_text TEXT NOT NULL CHECK (length(trim(value_text)) > 0),
                normalized_fingerprint TEXT NOT NULL CHECK (length(trim(normalized_fingerprint)) > 0),
                scope TEXT NOT NULL CHECK (scope IN ('travel', 'dining', 'work', 'spend', 'general')),
                status TEXT NOT NULL CHECK (status IN ('pending', 'approved')),
                source_origin TEXT NOT NULL CHECK (source_origin IN ('note_candidate', 'manual')),
                source_entry_id TEXT REFERENCES events(id) ON DELETE SET NULL,
                source_quote TEXT,
                expires_on_day TEXT CHECK (expires_on_day IS NULL OR length(trim(expires_on_day)) = 10),
                revision INTEGER NOT NULL DEFAULT 1 CHECK (revision >= 1),
                seq INTEGER NOT NULL DEFAULT 0,
                created_at_ms INTEGER NOT NULL,
                updated_at_ms INTEGER NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_personal_preferences_status_scope
                ON personal_preferences(status, scope, expires_on_day, updated_at_ms DESC);
            CREATE INDEX IF NOT EXISTS idx_personal_preferences_source_entry
                ON personal_preferences(source_entry_id);

            CREATE TABLE IF NOT EXISTS preference_revisions (
                id TEXT PRIMARY KEY NOT NULL,
                preference_id TEXT NOT NULL REFERENCES personal_preferences(id) ON DELETE CASCADE,
                revision_number INTEGER NOT NULL CHECK (revision_number >= 1),
                kind TEXT NOT NULL CHECK (kind IN ('proposed', 'approved', 'edited', 'scope_changed', 'expiry_changed')),
                previous_value TEXT,
                new_value TEXT,
                previous_scope TEXT,
                new_scope TEXT,
                previous_expires_on_day TEXT,
                new_expires_on_day TEXT,
                note TEXT NOT NULL,
                created_at_ms INTEGER NOT NULL,
                UNIQUE(preference_id, revision_number)
            );
            CREATE INDEX IF NOT EXISTS idx_preference_revisions_pref
                ON preference_revisions(preference_id, revision_number DESC);

            CREATE TABLE IF NOT EXISTS preference_scope_index (
                preference_id TEXT PRIMARY KEY NOT NULL REFERENCES personal_preferences(id) ON DELETE CASCADE,
                scope TEXT NOT NULL CHECK (scope IN ('travel', 'dining', 'work', 'spend', 'general')),
                value_text TEXT NOT NULL CHECK (length(trim(value_text)) > 0),
                expires_on_day TEXT CHECK (expires_on_day IS NULL OR length(trim(expires_on_day)) = 10),
                revision INTEGER NOT NULL CHECK (revision >= 1),
                updated_at_ms INTEGER NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_preference_scope_index_lookup
                ON preference_scope_index(scope, expires_on_day, updated_at_ms DESC, preference_id ASC);

            CREATE TABLE IF NOT EXISTS preference_suppressions (
                id TEXT PRIMARY KEY NOT NULL,
                source_entry_id TEXT REFERENCES events(id) ON DELETE CASCADE,
                value_sha256 TEXT NOT NULL CHECK (length(trim(value_sha256)) = 64),
                quote_sha256 TEXT,
                created_at_ms INTEGER NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_preference_suppressions_lookup
                ON preference_suppressions(source_entry_id, value_sha256);
            CREATE INDEX IF NOT EXISTS idx_preference_suppressions_value
                ON preference_suppressions(value_sha256);

            CREATE TABLE IF NOT EXISTS preference_context_cache (
                id TEXT PRIMARY KEY NOT NULL,
                request_id TEXT NOT NULL UNIQUE,
                stage_label TEXT NOT NULL,
                scope TEXT NOT NULL CHECK (scope IN ('travel', 'dining', 'work', 'spend', 'general')),
                prompt TEXT NOT NULL,
                applied_preferences_json TEXT NOT NULL,
                sanitized_payload_json TEXT NOT NULL,
                suggestion_text TEXT,
                channel_status TEXT NOT NULL,
                channel_version TEXT NOT NULL,
                memory_epoch INTEGER NOT NULL,
                seq INTEGER NOT NULL DEFAULT 0,
                created_at_ms INTEGER NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_preference_context_cache_created
                ON preference_context_cache(created_at_ms DESC, seq DESC, id ASC);
            """)
    }

    public func fetchPreferenceMemoryEpoch() throws -> Int64 {
        try lock.withLock {
            try currentPreferenceMemoryEpochLocked()
        }
    }

    func currentPreferenceMemoryEpochLocked() throws -> Int64 {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(
            db,
            "SELECT int_value FROM privacy_meta WHERE key = 'preference_memory_epoch' LIMIT 1;",
            -1,
            &stmt,
            nil
        ) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else { return 0 }
        return sqlite3_column_int64(stmt, 0)
    }

    @discardableResult
    func bumpPreferenceMemoryEpochLocked() throws -> Int64 {
        try runStatement(
            """
            INSERT INTO privacy_meta (key, int_value) VALUES ('preference_memory_epoch', 1)
            ON CONFLICT(key) DO UPDATE SET int_value = int_value + 1;
            """,
            bind: { _ in }
        )
        return try currentPreferenceMemoryEpochLocked()
    }

    private func currentLocalTodayLocked() -> EventCalendarDay {
        EventCalendarDay(date: clock.now(), timeZone: clock.currentTimeZone())
    }

    public func fetchPreferenceInjectionEnabled() throws -> Bool {
        try lock.withLock {
            try currentPreferenceInjectionEnabledLocked()
        }
    }

    private func currentPreferenceInjectionEnabledLocked() throws -> Bool {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(
            db,
            "SELECT int_value FROM privacy_meta WHERE key = 'preference_injection_enabled' LIMIT 1;",
            -1,
            &stmt,
            nil
        ) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else { return true }
        return sqlite3_column_int64(stmt, 0) != 0
    }

    public func setPreferenceInjectionEnabled(_ enabled: Bool) throws {
        try lock.withLock {
            try withTransaction {
                try runStatement(
                    """
                    INSERT INTO privacy_meta (key, int_value) VALUES ('preference_injection_enabled', ?)
                    ON CONFLICT(key) DO UPDATE SET int_value = excluded.int_value;
                    """
                ) { stmt in
                    sqlite3_bind_int64(stmt, 1, enabled ? 1 : 0)
                }
                try bumpPreferenceMemoryEpochLocked()
                if !enabled {
                    try runStatement("DELETE FROM preference_context_cache;", bind: { _ in })
                }
            }
        }
    }

    @discardableResult
    public func pruneExpiredPreferencesAndCaches(on localToday: EventCalendarDay) throws -> Int {
        try lock.withLock {
            try pruneExpiredPreferencesAndCachesLocked(on: localToday)
        }
    }

    public func areAppliedPreferencesStillActive(
        _ items: [PreferenceContextItem],
        on localToday: EventCalendarDay
    ) throws -> Bool {
        try lock.withLock {
            try areAppliedPreferencesStillActiveLocked(items, on: localToday)
        }
    }

    public func proposePreferenceCandidate(
        valueText: String,
        suggestedScope: PreferenceScope,
        sourceOrigin: PreferenceSourceOrigin,
        sourceEntryId: UUID?,
        sourceQuote: String?,
        expiresOnDay: EventCalendarDay?,
        requestId: String
    ) throws -> PreferenceProposalResult {
        let trimmedValue = valueText.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedReqId = requestId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedValue.isEmpty, !trimmedReqId.isEmpty else {
            throw TimelineStoreError.invalidPreference("偏好内容与请求标识不能为空")
        }
        if let expiresOnDay, !expiresOnDay.isValidCalendarDate {
            throw TimelineStoreError.invalidPreference("有效期不是有效的日历日期")
        }

        let normalized = PreferenceContextAssembler.normalizedFingerprint(for: trimmedValue)
        let valueHash = PreferenceContextAssembler.sha256Hex(normalized)
        let trimmedQuote = sourceQuote?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanQuote = (trimmedQuote?.isEmpty == false) ? trimmedQuote : nil
        let quoteHash = cleanQuote.map { PreferenceContextAssembler.sha256Hex(PreferenceContextAssembler.normalizedFingerprint(for: $0)) }

        return try lock.withLock {
            try withTransaction {
                if let existingByReq = try queryPreferencesLocked(
                    whereClause: "WHERE request_id = ?",
                    bind: { sqlite3_bind_text($0, 1, trimmedReqId, -1, sqliteTransient) }
                ).first {
                    return .existing(existingByReq)
                }

                if sourceOrigin == .noteCandidate {
                    if try isSuppressedLocked(sourceEntryId: sourceEntryId, valueSha256: valueHash, quoteSha256: quoteHash) {
                        return .suppressed
                    }
                    if let sourceEntryId,
                       let existingForNote = try queryPreferencesLocked(
                        whereClause: "WHERE source_entry_id = ? AND normalized_fingerprint = ?",
                        bind: { stmt in
                            sqlite3_bind_text(stmt, 1, sourceEntryId.uuidString, -1, sqliteTransient)
                            sqlite3_bind_text(stmt, 2, normalized, -1, sqliteTransient)
                        }
                       ).first {
                        return .existing(existingForNote)
                    }
                }

                let nowMs = Self.toEpochMs(clock.now())
                let prefId = UUID()
                let nextSeq = try nextPreferenceSeqLocked()

                try runStatement(
                    """
                    INSERT INTO personal_preferences (
                        id, request_id, value_text, normalized_fingerprint, scope, status,
                        source_origin, source_entry_id, source_quote, expires_on_day,
                        revision, seq, created_at_ms, updated_at_ms
                    ) VALUES (?, ?, ?, ?, ?, 'pending', ?, ?, ?, ?, 1, ?, ?, ?);
                    """
                ) { stmt in
                    sqlite3_bind_text(stmt, 1, prefId.uuidString, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 2, trimmedReqId, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 3, trimmedValue, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 4, normalized, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 5, suggestedScope.rawValue, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 6, sourceOrigin.rawValue, -1, sqliteTransient)
                    if let sourceEntryId {
                        sqlite3_bind_text(stmt, 7, sourceEntryId.uuidString, -1, sqliteTransient)
                    } else {
                        sqlite3_bind_null(stmt, 7)
                    }
                    if let cleanQuote {
                        sqlite3_bind_text(stmt, 8, cleanQuote, -1, sqliteTransient)
                    } else {
                        sqlite3_bind_null(stmt, 8)
                    }
                    if let expiresOnDay {
                        sqlite3_bind_text(stmt, 9, expiresOnDay.isoString, -1, sqliteTransient)
                    } else {
                        sqlite3_bind_null(stmt, 9)
                    }
                    sqlite3_bind_int64(stmt, 10, nextSeq)
                    sqlite3_bind_int64(stmt, 11, nowMs)
                    sqlite3_bind_int64(stmt, 12, nowMs)
                }

                try insertPreferenceRevisionLocked(
                    preferenceId: prefId,
                    revisionNumber: 1,
                    kind: .proposed,
                    previousValue: nil,
                    newValue: trimmedValue,
                    previousScope: nil,
                    newScope: suggestedScope,
                    previousExpiresOnDayISO: nil,
                    newExpiresOnDayISO: expiresOnDay?.isoString,
                    note: sourceOrigin == .noteCandidate ? "从随手记发现候选，等待你确认" : "已添加待确认偏好",
                    createdAtMs: nowMs
                )

                if faultInjector.consumeFailureIfArmed() {
                    throw TimelineStoreError.diskWriteFailed("保存偏好候选失败（模拟故障）")
                }

                guard let created = try queryPreferencesLocked(
                    whereClause: "WHERE id = ?",
                    bind: { sqlite3_bind_text($0, 1, prefId.uuidString, -1, sqliteTransient) }
                ).first else {
                    throw TimelineStoreError.storageUnavailable("Corrupt personal preference row")
                }
                return .created(created)
            }
        }
    }

    public func scanNoteForPreferenceCandidates(entryId: UUID) throws -> [PersonalPreference] {
        guard let entry = try fetchEntry(id: entryId) else {
            throw TimelineStoreError.entryNotFound
        }
        let detected = PreferenceContextAssembler.detectCandidates(in: entry.rawText)
        var discovered: [PersonalPreference] = []
        for (idx, item) in detected.enumerated() {
            let reqId = "note-cand-\(entryId.uuidString)-\(idx)-\(PreferenceContextAssembler.sha256Hex(item.valueText).prefix(12))"
            let result = try proposePreferenceCandidate(
                valueText: item.valueText,
                suggestedScope: item.suggestedScope,
                sourceOrigin: .noteCandidate,
                sourceEntryId: entryId,
                sourceQuote: item.sourceQuote,
                expiresOnDay: nil,
                requestId: reqId
            )
            switch result {
            case .created(let pref), .existing(let pref):
                discovered.append(pref)
            case .suppressed:
                break
            }
        }
        return discovered
    }

    public func approvePreference(
        id: UUID,
        expectedRevision: Int,
        scope: PreferenceScope,
        valueText: String?,
        expiresOnDay: EventCalendarDay?
    ) throws -> PersonalPreference {
        if let expiresOnDay, !expiresOnDay.isValidCalendarDate {
            throw TimelineStoreError.invalidPreference("有效期不是有效的日历日期")
        }
        return try lock.withLock {
            try withTransaction {
                guard let existing = try queryPreferencesLocked(
                    whereClause: "WHERE id = ?",
                    bind: { sqlite3_bind_text($0, 1, id.uuidString, -1, sqliteTransient) }
                ).first else {
                    throw TimelineStoreError.preferenceNotFound
                }
                guard existing.revision == expectedRevision else {
                    throw TimelineStoreError.stalePreferenceRevision
                }
                guard existing.status == .pending else {
                    throw TimelineStoreError.invalidPreference("该偏好已确认，如需调整请使用修改功能")
                }

                let effectiveValue = (valueText?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? existing.valueText
                let normalized = PreferenceContextAssembler.normalizedFingerprint(for: effectiveValue)
                let newRevision = existing.revision + 1
                let nowMs = Self.toEpochMs(clock.now())
                let localToday = currentLocalTodayLocked()

                try runStatement(
                    """
                    UPDATE personal_preferences
                    SET value_text = ?, normalized_fingerprint = ?, scope = ?, status = 'approved',
                        expires_on_day = ?, revision = ?, updated_at_ms = ?
                    WHERE id = ? AND revision = ?;
                    """
                ) { stmt in
                    sqlite3_bind_text(stmt, 1, effectiveValue, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 2, normalized, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 3, scope.rawValue, -1, sqliteTransient)
                    if let expiresOnDay {
                        sqlite3_bind_text(stmt, 4, expiresOnDay.isoString, -1, sqliteTransient)
                    } else {
                        sqlite3_bind_null(stmt, 4)
                    }
                    sqlite3_bind_int64(stmt, 5, Int64(newRevision))
                    sqlite3_bind_int64(stmt, 6, nowMs)
                    sqlite3_bind_text(stmt, 7, id.uuidString, -1, sqliteTransient)
                    sqlite3_bind_int64(stmt, 8, Int64(expectedRevision))
                }

                if expiresOnDay == nil || expiresOnDay! >= localToday {
                    try upsertScopeIndexLocked(
                        preferenceId: id,
                        scope: scope,
                        valueText: effectiveValue,
                        expiresOnDayISO: expiresOnDay?.isoString,
                        revision: newRevision,
                        updatedAtMs: nowMs
                    )
                } else {
                    try deleteScopeIndexLocked(preferenceId: id)
                }

                let expiryNote = expiresOnDay.map { "，有效期至 \($0.isoString)" } ?? "，长期有效"
                try insertPreferenceRevisionLocked(
                    preferenceId: id,
                    revisionNumber: newRevision,
                    kind: .approved,
                    previousValue: existing.valueText,
                    newValue: effectiveValue,
                    previousScope: existing.scope,
                    newScope: scope,
                    previousExpiresOnDayISO: existing.expiresOnDay?.isoString,
                    newExpiresOnDayISO: expiresOnDay?.isoString,
                    note: "确认生效，仅用于「\(scope.displayTitle)」范围\(expiryNote)",
                    createdAtMs: nowMs
                )

                try bumpPreferenceMemoryEpochLocked()

                if faultInjector.consumeFailureIfArmed() {
                    throw TimelineStoreError.diskWriteFailed("确认偏好失败（模拟故障）")
                }

                guard let updated = try queryPreferencesLocked(
                    whereClause: "WHERE id = ?",
                    bind: { sqlite3_bind_text($0, 1, id.uuidString, -1, sqliteTransient) }
                ).first else {
                    throw TimelineStoreError.storageUnavailable("Corrupt personal preference row")
                }
                return updated
            }
        }
    }

    public func updatePreference(
        id: UUID,
        expectedRevision: Int,
        valueText: String,
        scope: PreferenceScope,
        expiresOnDay: EventCalendarDay?
    ) throws -> PersonalPreference {
        let trimmedValue = valueText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedValue.isEmpty else {
            throw TimelineStoreError.invalidPreference("偏好内容不能为空")
        }
        if let expiresOnDay, !expiresOnDay.isValidCalendarDate {
            throw TimelineStoreError.invalidPreference("有效期不是有效的日历日期")
        }
        return try lock.withLock {
            try withTransaction {
                guard let existing = try queryPreferencesLocked(
                    whereClause: "WHERE id = ?",
                    bind: { sqlite3_bind_text($0, 1, id.uuidString, -1, sqliteTransient) }
                ).first else {
                    throw TimelineStoreError.preferenceNotFound
                }
                guard existing.revision == expectedRevision else {
                    throw TimelineStoreError.stalePreferenceRevision
                }
                if existing.valueText == trimmedValue
                    && existing.scope == scope
                    && existing.expiresOnDay == expiresOnDay {
                    return existing
                }

                let normalized = PreferenceContextAssembler.normalizedFingerprint(for: trimmedValue)
                let newRevision = existing.revision + 1
                let nowMs = Self.toEpochMs(clock.now())
                let localToday = currentLocalTodayLocked()

                try runStatement(
                    """
                    UPDATE personal_preferences
                    SET value_text = ?, normalized_fingerprint = ?, scope = ?,
                        expires_on_day = ?, revision = ?, updated_at_ms = ?
                    WHERE id = ? AND revision = ?;
                    """
                ) { stmt in
                    sqlite3_bind_text(stmt, 1, trimmedValue, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 2, normalized, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 3, scope.rawValue, -1, sqliteTransient)
                    if let expiresOnDay {
                        sqlite3_bind_text(stmt, 4, expiresOnDay.isoString, -1, sqliteTransient)
                    } else {
                        sqlite3_bind_null(stmt, 4)
                    }
                    sqlite3_bind_int64(stmt, 5, Int64(newRevision))
                    sqlite3_bind_int64(stmt, 6, nowMs)
                    sqlite3_bind_text(stmt, 7, id.uuidString, -1, sqliteTransient)
                    sqlite3_bind_int64(stmt, 8, Int64(expectedRevision))
                }

                if existing.status == .approved {
                    if expiresOnDay == nil || expiresOnDay! >= localToday {
                        try upsertScopeIndexLocked(
                            preferenceId: id,
                            scope: scope,
                            valueText: trimmedValue,
                            expiresOnDayISO: expiresOnDay?.isoString,
                            revision: newRevision,
                            updatedAtMs: nowMs
                        )
                    } else {
                        try deleteScopeIndexLocked(preferenceId: id)
                    }
                }

                let kind: PreferenceRevisionKind
                var notes: [String] = []
                if existing.valueText != trimmedValue {
                    kind = .edited
                    notes.append("内容从「\(existing.valueText)」改为「\(trimmedValue)」")
                } else if existing.scope != scope {
                    kind = .scopeChanged
                } else {
                    kind = .expiryChanged
                }
                if existing.scope != scope {
                    notes.append("范围从「\(existing.scope.displayTitle)」改为「\(scope.displayTitle)」")
                }
                if existing.expiresOnDay != expiresOnDay {
                    let oldExp = existing.expiresOnDay?.isoString ?? "长期有效"
                    let newExp = expiresOnDay?.isoString ?? "长期有效"
                    notes.append("有效期从「\(oldExp)」改为「\(newExp)」")
                }
                let summaryNote = notes.isEmpty ? "已更新偏好设置" : notes.joined(separator: "；")

                try insertPreferenceRevisionLocked(
                    preferenceId: id,
                    revisionNumber: newRevision,
                    kind: kind,
                    previousValue: existing.valueText,
                    newValue: trimmedValue,
                    previousScope: existing.scope,
                    newScope: scope,
                    previousExpiresOnDayISO: existing.expiresOnDay?.isoString,
                    newExpiresOnDayISO: expiresOnDay?.isoString,
                    note: summaryNote,
                    createdAtMs: nowMs
                )

                try bumpPreferenceMemoryEpochLocked()

                // Purge cached suggestion payloads that may contain pre-edit preference values.
                try runStatement("DELETE FROM preference_context_cache;", bind: { _ in })

                if faultInjector.consumeFailureIfArmed() {
                    throw TimelineStoreError.diskWriteFailed("修改偏好失败（模拟故障）")
                }

                guard let updated = try queryPreferencesLocked(
                    whereClause: "WHERE id = ?",
                    bind: { sqlite3_bind_text($0, 1, id.uuidString, -1, sqliteTransient) }
                ).first else {
                    throw TimelineStoreError.storageUnavailable("Corrupt personal preference row")
                }
                return updated
            }
        }
    }

    public func forgetPreference(id: UUID, expectedRevision: Int) throws -> ForgottenPreferenceReceipt {
        try lock.withLock {
            try withTransaction {
                guard let existing = try queryPreferencesLocked(
                    whereClause: "WHERE id = ?",
                    bind: { sqlite3_bind_text($0, 1, id.uuidString, -1, sqliteTransient) }
                ).first else {
                    throw TimelineStoreError.preferenceNotFound
                }
                guard existing.revision == expectedRevision else {
                    throw TimelineStoreError.stalePreferenceRevision
                }

                let now = clock.now()
                let nowMs = Self.toEpochMs(now)

                // Record non-plaintext SHA-256 suppression tombstones for BOTH the current value and
                // every historical value in revisions + sourceQuote so re-scanning the original note
                // can NEVER resurrect either the original phrasing or any edited version across restart.
                var normalizedValues: Set<String> = [existing.normalizedFingerprint]
                for rev in existing.revisions {
                    if let prev = rev.previousValue?.trimmingCharacters(in: .whitespacesAndNewlines), !prev.isEmpty {
                        normalizedValues.insert(PreferenceContextAssembler.normalizedFingerprint(for: prev))
                    }
                    if let next = rev.newValue?.trimmingCharacters(in: .whitespacesAndNewlines), !next.isEmpty {
                        normalizedValues.insert(PreferenceContextAssembler.normalizedFingerprint(for: next))
                    }
                }
                let quoteHash = existing.sourceQuote
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .flatMap { $0.isEmpty ? nil : $0 }
                    .map { PreferenceContextAssembler.sha256Hex(PreferenceContextAssembler.normalizedFingerprint(for: $0)) }

                for norm in normalizedValues.sorted() {
                    let valueHash = PreferenceContextAssembler.sha256Hex(norm)
                    try runStatement(
                        """
                        INSERT INTO preference_suppressions (
                            id, source_entry_id, value_sha256, quote_sha256, created_at_ms
                        ) VALUES (?, ?, ?, ?, ?);
                        """
                    ) { stmt in
                        sqlite3_bind_text(stmt, 1, UUID().uuidString, -1, sqliteTransient)
                        if let entryId = existing.sourceEntryId {
                            sqlite3_bind_text(stmt, 2, entryId.uuidString, -1, sqliteTransient)
                        } else {
                            sqlite3_bind_null(stmt, 2)
                        }
                        sqlite3_bind_text(stmt, 3, valueHash, -1, sqliteTransient)
                        if let quoteHash {
                            sqlite3_bind_text(stmt, 4, quoteHash, -1, sqliteTransient)
                        } else {
                            sqlite3_bind_null(stmt, 4)
                        }
                        sqlite3_bind_int64(stmt, 5, nowMs)
                    }
                }

                // Atomically purge scope index, context cache, revisions, and preference row.
                // Original note (`captures` / `events`) is NEVER touched and stays independently viewable.
                let purgedCacheCount = try queryPreferenceCacheCountLocked()
                try runStatement("DELETE FROM preference_scope_index WHERE preference_id = ?;") { stmt in
                    sqlite3_bind_text(stmt, 1, id.uuidString, -1, sqliteTransient)
                }
                try runStatement("DELETE FROM preference_context_cache;", bind: { _ in })
                try runStatement("DELETE FROM preference_revisions WHERE preference_id = ?;") { stmt in
                    sqlite3_bind_text(stmt, 1, id.uuidString, -1, sqliteTransient)
                }
                try runStatement("DELETE FROM personal_preferences WHERE id = ?;") { stmt in
                    sqlite3_bind_text(stmt, 1, id.uuidString, -1, sqliteTransient)
                }

                let newEpoch = try bumpPreferenceMemoryEpochLocked()

                if faultInjector.consumeFailureIfArmed() {
                    throw TimelineStoreError.diskWriteFailed("忘记偏好失败（模拟故障），原状态未受影响，请重试")
                }

                return ForgottenPreferenceReceipt(
                    preferenceId: id,
                    sourceEntryId: existing.sourceEntryId,
                    purgedCacheCount: purgedCacheCount,
                    newMemoryEpoch: newEpoch,
                    forgottenAt: now
                )
            }
        }
    }

    private func queryPreferenceCacheCountLocked() throws -> Int {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM preference_context_cache;", -1, &stmt, nil) == SQLITE_OK,
              let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else { return 0 }
        return Int(sqlite3_column_int64(stmt, 0))
    }

    public func fetchAllPreferences() throws -> [PersonalPreference] {
        try lock.withLock {
            try queryPreferencesLocked(whereClause: nil, bind: nil)
        }
    }

    public func fetchPreference(id: UUID) throws -> PersonalPreference? {
        try lock.withLock {
            try queryPreferencesLocked(
                whereClause: "WHERE id = ?",
                bind: { sqlite3_bind_text($0, 1, id.uuidString, -1, sqliteTransient) }
            ).first
        }
    }

    public func fetchActivePreferences(
        scope: PreferenceScope,
        on localToday: EventCalendarDay
    ) throws -> [PreferenceContextItem] {
        try lock.withLock {
            _ = try pruneExpiredPreferencesAndCachesLocked(on: localToday)
            guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
            let sql = """
                SELECT preference_id, scope, value_text, expires_on_day, revision
                FROM preference_scope_index
                WHERE scope = ? AND (expires_on_day IS NULL OR expires_on_day >= ?)
                ORDER BY updated_at_ms DESC, preference_id ASC;
                """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw TimelineStoreError.storageUnavailable(lastErrorMessage())
            }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, scope.rawValue, -1, sqliteTransient)
            sqlite3_bind_text(stmt, 2, localToday.isoString, -1, sqliteTransient)

            var items: [PreferenceContextItem] = []
            while true {
                let step = sqlite3_step(stmt)
                if step == SQLITE_ROW {
                    guard let idStr = columnText(stmt, 0),
                          let uuid = UUID(uuidString: idStr),
                          let scopeRaw = columnText(stmt, 1),
                          let parsedScope = PreferenceScope(rawValue: scopeRaw),
                          let valueText = columnText(stmt, 2) else {
                        continue
                    }
                    let expISO = columnText(stmt, 3)
                    let rev = Int(sqlite3_column_int64(stmt, 4))
                    items.append(
                        PreferenceContextItem(
                            preferenceId: uuid,
                            scope: parsedScope,
                            valueText: valueText,
                            expiresOnDayISO: expISO,
                            revision: rev
                        )
                    )
                } else if step == SQLITE_DONE {
                    break
                } else {
                    throw TimelineStoreError.storageUnavailable(lastErrorMessage())
                }
            }
            return items
        }
    }

    public func countAllPreferences() throws -> Int {
        try lock.withLock {
            guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM personal_preferences;", -1, &stmt, nil) == SQLITE_OK,
                  let stmt else {
                throw TimelineStoreError.storageUnavailable(lastErrorMessage())
            }
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_step(stmt) == SQLITE_ROW else { return 0 }
            return Int(sqlite3_column_int64(stmt, 0))
        }
    }

    public func saveSuggestionRun(
        _ run: PreferenceSuggestionRun,
        expectedMemoryEpoch: Int64,
        expectedPrivacyWipeEpoch: Int64,
        localToday: EventCalendarDay? = nil
    ) throws -> PreferenceSuggestionRun {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]

        return try lock.withLock {
            try withTransaction {
                let currentWipe = try currentPrivacyWipeEpochLocked()
                guard currentWipe == expectedPrivacyWipeEpoch else {
                    throw TimelineStoreError.stalePrivacyWipeEpoch
                }
                let currentMem = try currentPreferenceMemoryEpochLocked()
                guard currentMem == expectedMemoryEpoch else {
                    throw TimelineStoreError.stalePreferenceMemoryEpoch
                }

                let effectiveToday = localToday ?? currentLocalTodayLocked()
                guard try areAppliedPreferencesStillActiveLocked(run.appliedPreferences, on: effectiveToday) else {
                    throw TimelineStoreError.stalePreferenceMemoryEpoch
                }

                if let existing = try querySuggestionRunsLocked(
                    whereClause: "WHERE request_id = ?",
                    limit: 1,
                    bind: { sqlite3_bind_text($0, 1, run.requestId, -1, sqliteTransient) }
                ).first {
                    return existing
                }

                let appliedJSON = String(decoding: try encoder.encode(run.appliedPreferences), as: UTF8.self)
                let nextSeq = try nextSuggestionRunSeqLocked()
                let createdMs = Self.toEpochMs(run.createdAt)

                try runStatement(
                    """
                    INSERT INTO preference_context_cache (
                        id, request_id, stage_label, scope, prompt,
                        applied_preferences_json, sanitized_payload_json,
                        suggestion_text, channel_status, channel_version,
                        memory_epoch, seq, created_at_ms
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
                    """
                ) { stmt in
                    sqlite3_bind_text(stmt, 1, run.id.uuidString, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 2, run.requestId, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 3, run.stageLabel, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 4, run.scope.rawValue, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 5, run.prompt, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 6, appliedJSON, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 7, run.sanitizedPayloadJSON, -1, sqliteTransient)
                    if let suggestionText = run.suggestionText {
                        sqlite3_bind_text(stmt, 8, suggestionText, -1, sqliteTransient)
                    } else {
                        sqlite3_bind_null(stmt, 8)
                    }
                    sqlite3_bind_text(stmt, 9, run.channelStatus.rawValue, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 10, run.channelVersion, -1, sqliteTransient)
                    sqlite3_bind_int64(stmt, 11, run.memoryEpoch)
                    sqlite3_bind_int64(stmt, 12, nextSeq)
                    sqlite3_bind_int64(stmt, 13, createdMs)
                }

                if faultInjector.consumeFailureIfArmed() {
                    throw TimelineStoreError.diskWriteFailed("保存脱敏请求对比记录失败（模拟故障）")
                }
                return run
            }
        }
    }

    public func fetchSuggestionRuns(limit: Int = 20, on localToday: EventCalendarDay? = nil) throws -> [PreferenceSuggestionRun] {
        try lock.withLock {
            let effectiveToday = localToday ?? currentLocalTodayLocked()
            _ = try pruneExpiredPreferencesAndCachesLocked(on: effectiveToday)
            return try querySuggestionRunsLocked(whereClause: nil, limit: limit, bind: nil)
        }
    }

    public func fetchSuppressionCount() throws -> Int {
        try lock.withLock {
            guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM preference_suppressions;", -1, &stmt, nil) == SQLITE_OK,
                  let stmt else {
                throw TimelineStoreError.storageUnavailable(lastErrorMessage())
            }
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_step(stmt) == SQLITE_ROW else { return 0 }
            return Int(sqlite3_column_int64(stmt, 0))
        }
    }

    // MARK: - Private Locked Helpers

    private func upsertScopeIndexLocked(
        preferenceId: UUID,
        scope: PreferenceScope,
        valueText: String,
        expiresOnDayISO: String?,
        revision: Int,
        updatedAtMs: Int64
    ) throws {
        try runStatement(
            """
            INSERT INTO preference_scope_index (
                preference_id, scope, value_text, expires_on_day, revision, updated_at_ms
            ) VALUES (?, ?, ?, ?, ?, ?)
            ON CONFLICT(preference_id) DO UPDATE SET
                scope = excluded.scope,
                value_text = excluded.value_text,
                expires_on_day = excluded.expires_on_day,
                revision = excluded.revision,
                updated_at_ms = excluded.updated_at_ms;
            """
        ) { stmt in
            sqlite3_bind_text(stmt, 1, preferenceId.uuidString, -1, sqliteTransient)
            sqlite3_bind_text(stmt, 2, scope.rawValue, -1, sqliteTransient)
            sqlite3_bind_text(stmt, 3, valueText, -1, sqliteTransient)
            if let expiresOnDayISO {
                sqlite3_bind_text(stmt, 4, expiresOnDayISO, -1, sqliteTransient)
            } else {
                sqlite3_bind_null(stmt, 4)
            }
            sqlite3_bind_int64(stmt, 5, Int64(revision))
            sqlite3_bind_int64(stmt, 6, updatedAtMs)
        }
    }

    private func insertPreferenceRevisionLocked(
        preferenceId: UUID,
        revisionNumber: Int,
        kind: PreferenceRevisionKind,
        previousValue: String?,
        newValue: String?,
        previousScope: PreferenceScope?,
        newScope: PreferenceScope?,
        previousExpiresOnDayISO: String?,
        newExpiresOnDayISO: String?,
        note: String,
        createdAtMs: Int64
    ) throws {
        try runStatement(
            """
            INSERT INTO preference_revisions (
                id, preference_id, revision_number, kind,
                previous_value, new_value, previous_scope, new_scope,
                previous_expires_on_day, new_expires_on_day, note, created_at_ms
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
            """
        ) { stmt in
            sqlite3_bind_text(stmt, 1, UUID().uuidString, -1, sqliteTransient)
            sqlite3_bind_text(stmt, 2, preferenceId.uuidString, -1, sqliteTransient)
            sqlite3_bind_int64(stmt, 3, Int64(revisionNumber))
            sqlite3_bind_text(stmt, 4, kind.rawValue, -1, sqliteTransient)
            if let previousValue { sqlite3_bind_text(stmt, 5, previousValue, -1, sqliteTransient) } else { sqlite3_bind_null(stmt, 5) }
            if let newValue { sqlite3_bind_text(stmt, 6, newValue, -1, sqliteTransient) } else { sqlite3_bind_null(stmt, 6) }
            if let previousScope { sqlite3_bind_text(stmt, 7, previousScope.rawValue, -1, sqliteTransient) } else { sqlite3_bind_null(stmt, 7) }
            if let newScope { sqlite3_bind_text(stmt, 8, newScope.rawValue, -1, sqliteTransient) } else { sqlite3_bind_null(stmt, 8) }
            if let previousExpiresOnDayISO { sqlite3_bind_text(stmt, 9, previousExpiresOnDayISO, -1, sqliteTransient) } else { sqlite3_bind_null(stmt, 9) }
            if let newExpiresOnDayISO { sqlite3_bind_text(stmt, 10, newExpiresOnDayISO, -1, sqliteTransient) } else { sqlite3_bind_null(stmt, 10) }
            sqlite3_bind_text(stmt, 11, note, -1, sqliteTransient)
            sqlite3_bind_int64(stmt, 12, createdAtMs)
        }
    }

    private func deleteScopeIndexLocked(preferenceId: UUID) throws {
        try runStatement("DELETE FROM preference_scope_index WHERE preference_id = ?;") { stmt in
            sqlite3_bind_text(stmt, 1, preferenceId.uuidString, -1, sqliteTransient)
        }
    }

    private func hasExpiredScopeIndexRowsLocked(on localToday: EventCalendarDay) throws -> Bool {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(
            db,
            "SELECT 1 FROM preference_scope_index WHERE expires_on_day IS NOT NULL AND expires_on_day < ? LIMIT 1;",
            -1,
            &stmt,
            nil
        ) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, localToday.isoString, -1, sqliteTransient)
        return sqlite3_step(stmt) == SQLITE_ROW
    }

    private func pruneExpiredPreferencesAndCachesLocked(on localToday: EventCalendarDay) throws -> Int {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        let needScopePrune = try hasExpiredScopeIndexRowsLocked(on: localToday)
        let cacheCount = try queryPreferenceCacheCountLocked()

        var staleRunIds: [UUID] = []
        if cacheCount > 0 {
            let cachedRuns = try querySuggestionRunsLocked(whereClause: nil, limit: cacheCount, bind: nil)
            for run in cachedRuns where !run.appliedPreferences.isEmpty {
                let stillActive = try areAppliedPreferencesStillActiveLocked(run.appliedPreferences, on: localToday)
                if !stillActive {
                    staleRunIds.append(run.id)
                }
            }
        }

        guard needScopePrune || !staleRunIds.isEmpty else {
            return 0
        }

        var prunedTotal = 0
        if needScopePrune {
            try runStatement(
                "DELETE FROM preference_scope_index WHERE expires_on_day IS NOT NULL AND expires_on_day < ?;"
            ) { stmt in
                sqlite3_bind_text(stmt, 1, localToday.isoString, -1, sqliteTransient)
            }
            prunedTotal += Int(sqlite3_changes(db))
        }
        for runId in staleRunIds {
            try runStatement("DELETE FROM preference_context_cache WHERE id = ?;") { stmt in
                sqlite3_bind_text(stmt, 1, runId.uuidString, -1, sqliteTransient)
            }
            prunedTotal += Int(sqlite3_changes(db))
        }
        return prunedTotal
    }

    private func areAppliedPreferencesStillActiveLocked(
        _ items: [PreferenceContextItem],
        on localToday: EventCalendarDay
    ) throws -> Bool {
        guard !items.isEmpty else { return true }
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }

        let sql = """
            SELECT status, scope, value_text, expires_on_day, revision
            FROM personal_preferences
            WHERE id = ?
            LIMIT 1;
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }

        for item in items {
            if let expISO = item.expiresOnDayISO {
                guard let expDay = EventCalendarDay(strictISOString: expISO),
                      expDay >= localToday else {
                    return false
                }
            }
            sqlite3_reset(stmt)
            sqlite3_clear_bindings(stmt)
            sqlite3_bind_text(stmt, 1, item.preferenceId.uuidString, -1, sqliteTransient)
            guard sqlite3_step(stmt) == SQLITE_ROW else {
                return false
            }
            guard let status = columnText(stmt, 0), status == PreferenceStatus.approved.rawValue,
                  let scopeRaw = columnText(stmt, 1), scopeRaw == item.scope.rawValue,
                  let valueText = columnText(stmt, 2), valueText == item.valueText else {
                return false
            }
            let dbRevision = Int(sqlite3_column_int64(stmt, 4))
            guard dbRevision == item.revision else {
                return false
            }
            if let dbExpISO = columnText(stmt, 3) {
                guard let dbExpDay = EventCalendarDay(strictISOString: dbExpISO),
                      dbExpDay >= localToday else {
                    return false
                }
            }
        }
        return true
    }

    private func lookupEventReceivedAtMsLocked(entryId: UUID) throws -> Int64? {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT received_at_ms FROM events WHERE id = ? LIMIT 1;", -1, &stmt, nil) == SQLITE_OK,
              let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, entryId.uuidString, -1, sqliteTransient)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return sqlite3_column_int64(stmt, 0)
    }

    private func isSuppressedLocked(
        sourceEntryId: UUID?,
        valueSha256: String,
        quoteSha256: String?
    ) throws -> Bool {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        let sql: String
        if let sourceEntryId {
            let noteReceivedAtMs = try lookupEventReceivedAtMsLocked(entryId: sourceEntryId)
                ?? Self.toEpochMs(clock.now())
            sql = """
                SELECT 1 FROM preference_suppressions
                WHERE (source_entry_id = ? AND (value_sha256 = ? OR (quote_sha256 IS NOT NULL AND quote_sha256 = ?)))
                   OR (source_entry_id IS NULL AND value_sha256 = ?)
                   OR (value_sha256 = ? AND ? <= created_at_ms)
                LIMIT 1;
                """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw TimelineStoreError.storageUnavailable(lastErrorMessage())
            }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, sourceEntryId.uuidString, -1, sqliteTransient)
            sqlite3_bind_text(stmt, 2, valueSha256, -1, sqliteTransient)
            if let quoteSha256 {
                sqlite3_bind_text(stmt, 3, quoteSha256, -1, sqliteTransient)
            } else {
                sqlite3_bind_null(stmt, 3)
            }
            sqlite3_bind_text(stmt, 4, valueSha256, -1, sqliteTransient)
            sqlite3_bind_text(stmt, 5, valueSha256, -1, sqliteTransient)
            sqlite3_bind_int64(stmt, 6, noteReceivedAtMs)
            return sqlite3_step(stmt) == SQLITE_ROW
        } else {
            sql = "SELECT 1 FROM preference_suppressions WHERE value_sha256 = ? LIMIT 1;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw TimelineStoreError.storageUnavailable(lastErrorMessage())
            }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, valueSha256, -1, sqliteTransient)
            return sqlite3_step(stmt) == SQLITE_ROW
        }
    }

    private func nextPreferenceSeqLocked() throws -> Int64 {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT COALESCE(MAX(seq), 0) + 1 FROM personal_preferences;", -1, &stmt, nil) == SQLITE_OK,
              let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else { return 1 }
        return sqlite3_column_int64(stmt, 0)
    }

    private func nextSuggestionRunSeqLocked() throws -> Int64 {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT COALESCE(MAX(seq), 0) + 1 FROM preference_context_cache;", -1, &stmt, nil) == SQLITE_OK,
              let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else { return 1 }
        return sqlite3_column_int64(stmt, 0)
    }

    private func queryPreferencesLocked(
        whereClause: String?,
        bind: ((OpaquePointer) -> Void)?
    ) throws -> [PersonalPreference] {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        let sql = """
            SELECT id, request_id, value_text, normalized_fingerprint, scope, status,
                   source_origin, source_entry_id, source_quote, expires_on_day,
                   revision, created_at_ms, updated_at_ms
            FROM personal_preferences
            \(whereClause ?? "")
            ORDER BY updated_at_ms DESC, seq DESC, id ASC;
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        bind?(stmt)

        struct RawRow {
            let id: UUID
            let requestId: String
            let valueText: String
            let normalizedFingerprint: String
            let scope: PreferenceScope
            let status: PreferenceStatus
            let sourceOrigin: PreferenceSourceOrigin
            let sourceEntryId: UUID?
            let sourceQuote: String?
            let expiresOnDay: EventCalendarDay?
            let revision: Int
            let createdAt: Date
            let updatedAt: Date
        }

        var rawRows: [RawRow] = []
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_ROW {
                guard let idStr = columnText(stmt, 0),
                      let uuid = UUID(uuidString: idStr),
                      let reqId = columnText(stmt, 1),
                      let valueText = columnText(stmt, 2),
                      let norm = columnText(stmt, 3),
                      let scopeRaw = columnText(stmt, 4),
                      let scope = PreferenceScope(rawValue: scopeRaw),
                      let statusRaw = columnText(stmt, 5),
                      let status = PreferenceStatus(rawValue: statusRaw),
                      let originRaw = columnText(stmt, 6),
                      let origin = PreferenceSourceOrigin(rawValue: originRaw) else {
                    continue
                }
                rawRows.append(
                    RawRow(
                        id: uuid,
                        requestId: reqId,
                        valueText: valueText,
                        normalizedFingerprint: norm,
                        scope: scope,
                        status: status,
                        sourceOrigin: origin,
                        sourceEntryId: columnText(stmt, 7).flatMap(UUID.init(uuidString:)),
                        sourceQuote: columnText(stmt, 8),
                        expiresOnDay: columnText(stmt, 9).flatMap { EventCalendarDay(strictISOString: $0) },
                        revision: Int(sqlite3_column_int64(stmt, 10)),
                        createdAt: Self.fromEpochMs(sqlite3_column_int64(stmt, 11)),
                        updatedAt: Self.fromEpochMs(sqlite3_column_int64(stmt, 12))
                    )
                )
            } else if step == SQLITE_DONE {
                break
            } else {
                throw TimelineStoreError.storageUnavailable(lastErrorMessage())
            }
        }

        guard !rawRows.isEmpty else { return [] }
        let revisionsByPref: [UUID: [PreferenceRevision]]
        if whereClause == nil {
            revisionsByPref = try fetchPreferenceRevisionsGroupedLocked(for: nil)
        } else {
            revisionsByPref = try fetchPreferenceRevisionsGroupedLocked(for: rawRows.map(\.id))
        }

        return rawRows.map { row in
            PersonalPreference(
                id: row.id,
                requestId: row.requestId,
                valueText: row.valueText,
                normalizedFingerprint: row.normalizedFingerprint,
                scope: row.scope,
                status: row.status,
                sourceOrigin: row.sourceOrigin,
                sourceEntryId: row.sourceEntryId,
                sourceQuote: row.sourceQuote,
                expiresOnDay: row.expiresOnDay,
                revision: row.revision,
                createdAt: row.createdAt,
                updatedAt: row.updatedAt,
                revisions: revisionsByPref[row.id] ?? []
            )
        }
    }

    private func fetchPreferenceRevisionsGroupedLocked(
        for preferenceIds: [UUID]?
    ) throws -> [UUID: [PreferenceRevision]] {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        var grouped: [UUID: [PreferenceRevision]] = [:]

        func executeBatch(_ batch: [UUID]?) throws {
            let sql: String
            if let batch {
                guard !batch.isEmpty else { return }
                let placeholders = Array(repeating: "?", count: batch.count).joined(separator: ",")
                sql = """
                    SELECT id, preference_id, revision_number, kind,
                           previous_value, new_value, previous_scope, new_scope,
                           previous_expires_on_day, new_expires_on_day, note, created_at_ms
                    FROM preference_revisions
                    WHERE preference_id IN (\(placeholders))
                    ORDER BY preference_id ASC, revision_number DESC;
                    """
            } else {
                sql = """
                    SELECT id, preference_id, revision_number, kind,
                           previous_value, new_value, previous_scope, new_scope,
                           previous_expires_on_day, new_expires_on_day, note, created_at_ms
                    FROM preference_revisions
                    ORDER BY preference_id ASC, revision_number DESC;
                    """
            }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw TimelineStoreError.storageUnavailable(lastErrorMessage())
            }
            defer { sqlite3_finalize(stmt) }
            if let batch {
                for (index, prefId) in batch.enumerated() {
                    sqlite3_bind_text(stmt, Int32(index + 1), prefId.uuidString, -1, sqliteTransient)
                }
            }

            while true {
                let step = sqlite3_step(stmt)
                if step == SQLITE_ROW {
                    guard let idStr = columnText(stmt, 0),
                          let uuid = UUID(uuidString: idStr),
                          let prefIdStr = columnText(stmt, 1),
                          let prefId = UUID(uuidString: prefIdStr),
                          let kindRaw = columnText(stmt, 3),
                          let kind = PreferenceRevisionKind(rawValue: kindRaw),
                          let note = columnText(stmt, 10) else {
                        continue
                    }
                    let rev = PreferenceRevision(
                        id: uuid,
                        preferenceId: prefId,
                        revisionNumber: Int(sqlite3_column_int64(stmt, 2)),
                        kind: kind,
                        previousValue: columnText(stmt, 4),
                        newValue: columnText(stmt, 5),
                        previousScope: columnText(stmt, 6).flatMap(PreferenceScope.init(rawValue:)),
                        newScope: columnText(stmt, 7).flatMap(PreferenceScope.init(rawValue:)),
                        previousExpiresOnDayISO: columnText(stmt, 8),
                        newExpiresOnDayISO: columnText(stmt, 9),
                        note: note,
                        createdAt: Self.fromEpochMs(sqlite3_column_int64(stmt, 11))
                    )
                    grouped[prefId, default: []].append(rev)
                } else if step == SQLITE_DONE {
                    break
                } else {
                    throw TimelineStoreError.storageUnavailable(lastErrorMessage())
                }
            }
        }

        if let preferenceIds {
            let chunkSize = 500
            var offset = 0
            while offset < preferenceIds.count {
                let end = min(offset + chunkSize, preferenceIds.count)
                try executeBatch(Array(preferenceIds[offset..<end]))
                offset = end
            }
        } else {
            try executeBatch(nil)
        }
        return grouped
    }

    private func querySuggestionRunsLocked(
        whereClause: String?,
        limit: Int,
        bind: ((OpaquePointer) -> Void)?
    ) throws -> [PreferenceSuggestionRun] {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        let sql = """
            SELECT id, request_id, stage_label, scope, prompt,
                   applied_preferences_json, sanitized_payload_json,
                   suggestion_text, channel_status, channel_version,
                   memory_epoch, created_at_ms
            FROM preference_context_cache
            \(whereClause ?? "")
            ORDER BY created_at_ms DESC, seq DESC, id ASC
            LIMIT ?;
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        bind?(stmt)
        let limitParamIndex = sqlite3_bind_parameter_count(stmt)
        sqlite3_bind_int64(stmt, limitParamIndex, Int64(max(1, limit)))

        let decoder = JSONDecoder()
        var rows: [PreferenceSuggestionRun] = []
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_ROW {
                guard let idStr = columnText(stmt, 0),
                      let uuid = UUID(uuidString: idStr),
                      let reqId = columnText(stmt, 1),
                      let stage = columnText(stmt, 2),
                      let scopeRaw = columnText(stmt, 3),
                      let scope = PreferenceScope(rawValue: scopeRaw),
                      let prompt = columnText(stmt, 4),
                      let appliedJSON = columnText(stmt, 5),
                      let payloadJSON = columnText(stmt, 6),
                      let statusRaw = columnText(stmt, 8),
                      let status = PreferenceSuggestionChannelStatus(rawValue: statusRaw),
                      let channelVer = columnText(stmt, 9) else {
                    continue
                }
                let applied = (try? decoder.decode([PreferenceContextItem].self, from: Data(appliedJSON.utf8))) ?? []
                rows.append(
                    PreferenceSuggestionRun(
                        id: uuid,
                        requestId: reqId,
                        stageLabel: stage,
                        scope: scope,
                        prompt: prompt,
                        appliedPreferences: applied,
                        sanitizedPayloadJSON: payloadJSON,
                        suggestionText: columnText(stmt, 7),
                        channelStatus: status,
                        channelVersion: channelVer,
                        memoryEpoch: sqlite3_column_int64(stmt, 10),
                        createdAt: Self.fromEpochMs(sqlite3_column_int64(stmt, 11))
                    )
                )
            } else if step == SQLITE_DONE {
                break
            } else {
                throw TimelineStoreError.storageUnavailable(lastErrorMessage())
            }
        }
        return rows
    }
}
