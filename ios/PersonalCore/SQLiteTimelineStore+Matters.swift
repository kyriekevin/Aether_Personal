import Foundation
import SQLite3

extension SQLiteTimelineStore: MatterStore {
    /// Additive PA-08 tables: opening archives from PA-01..PA-07 creates empty matter tables
    /// without altering existing captures, events, local results, receipts, sources, links, photos or parses.
    func createMatterTablesIfNeeded() throws {
        try exec("""
            CREATE TABLE IF NOT EXISTS matters (
                id TEXT PRIMARY KEY NOT NULL,
                source_local_result_id TEXT NOT NULL UNIQUE REFERENCES local_results(id),
                source_entry_id TEXT NOT NULL REFERENCES events(id),
                source_version_number INTEGER NOT NULL CHECK (source_version_number >= 1),
                title TEXT NOT NULL CHECK (length(trim(title)) > 0),
                next_step TEXT NOT NULL CHECK (length(trim(next_step)) > 0),
                state TEXT NOT NULL CHECK (state IN ('pending', 'waiting_for_reply', 'snoozed', 'paused', 'done', 'abandoned')),
                trigger_at_ms INTEGER,
                original_tz_id TEXT NOT NULL,
                original_utc_offset_s INTEGER NOT NULL,
                waiting_on TEXT,
                terminal_reason TEXT,
                paused_reason TEXT,
                revision INTEGER NOT NULL CHECK (revision >= 1),
                seq INTEGER NOT NULL,
                created_at_ms INTEGER NOT NULL,
                updated_at_ms INTEGER NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_matters_state_trigger
                ON matters(state, trigger_at_ms, seq);
            CREATE INDEX IF NOT EXISTS idx_matters_source_entry
                ON matters(source_entry_id);

            CREATE TABLE IF NOT EXISTS matter_scheduled_triggers (
                id TEXT PRIMARY KEY NOT NULL,
                matter_id TEXT NOT NULL REFERENCES matters(id),
                trigger_at_ms INTEGER NOT NULL,
                status TEXT NOT NULL CHECK (status IN ('scheduled', 'cancelled')),
                created_at_ms INTEGER NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_matter_triggers_status_time
                ON matter_scheduled_triggers(status, trigger_at_ms);
            CREATE INDEX IF NOT EXISTS idx_matter_triggers_matter
                ON matter_scheduled_triggers(matter_id, status);

            CREATE TABLE IF NOT EXISTS matter_history (
                id TEXT PRIMARY KEY NOT NULL,
                matter_id TEXT NOT NULL REFERENCES matters(id),
                kind TEXT NOT NULL CHECK (kind IN ('promoted', 'waiting_set', 'snoozed', 'completed', 'abandoned', 'reopened', 'source_undone_paused')),
                from_state TEXT,
                to_state TEXT NOT NULL,
                detail TEXT NOT NULL,
                trigger_at_ms INTEGER,
                waiting_on TEXT,
                occurred_at_ms INTEGER NOT NULL,
                original_tz_id TEXT NOT NULL,
                original_utc_offset_s INTEGER NOT NULL,
                seq INTEGER NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_matter_history_matter
                ON matter_history(matter_id, seq ASC);
            """)
    }

    public func promotePromise(
        localResultId: UUID,
        nextStep: String? = nil,
        triggerAt: Date? = nil
    ) throws -> MatterPromotionReceipt {
        lock.lock()
        defer { lock.unlock() }
        return try withTransaction {
            if let existing = try matterBySourceLocalResultLocked(localResultId: localResultId) {
                return MatterPromotionReceipt(matter: existing, wasDeduplicated: true)
            }
            guard let source = try localResultLocked(id: localResultId) else {
                throw TimelineStoreError.localResultNotFound
            }
            guard case .promise(let promiseText) = source.kind, source.state == .confirmed else {
                throw TimelineStoreError.invalidMatter("只能将已确认的承诺转为跟进事项")
            }

            let now = clock.now()
            let nowMs = Self.toEpochMs(now)
            let tz = EventTimeZone(timeZone: clock.currentTimeZone(), at: now)
            let trimmedNext = nextStep?.trimmingCharacters(in: .whitespacesAndNewlines)
            let finalNextStep = (trimmedNext?.isEmpty == false) ? trimmedNext! : promiseText
            let resolvedTrigger = triggerAt ?? MatterTimeHelper.defaultTonightTrigger(from: now, in: tz.resolved)
            let triggerMs = Self.toEpochMs(resolvedTrigger)
            let matterId = UUID()
            let nextSeq = try nextSequenceLocked(table: "matters") { .diskWriteFailed($0) }

            try runStatement(
                """
                INSERT INTO matters
                    (id, source_local_result_id, source_entry_id, source_version_number, title, next_step, state,
                     trigger_at_ms, original_tz_id, original_utc_offset_s, waiting_on, terminal_reason, paused_reason,
                     revision, seq, created_at_ms, updated_at_ms)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL, NULL, NULL, 1, ?, ?, ?);
                """
            ) { stmt in
                sqlite3_bind_text(stmt, 1, matterId.uuidString, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 2, localResultId.uuidString, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 3, source.entryId.uuidString, -1, sqliteTransient)
                sqlite3_bind_int64(stmt, 4, Int64(source.sourceVersionNumber))
                sqlite3_bind_text(stmt, 5, promiseText, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 6, finalNextStep, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 7, MatterState.pending.rawValue, -1, sqliteTransient)
                sqlite3_bind_int64(stmt, 8, triggerMs)
                sqlite3_bind_text(stmt, 9, tz.identifier, -1, sqliteTransient)
                sqlite3_bind_int64(stmt, 10, Int64(tz.utcOffsetSeconds))
                sqlite3_bind_int64(stmt, 11, nextSeq)
                sqlite3_bind_int64(stmt, 12, nowMs)
                sqlite3_bind_int64(stmt, 13, nowMs)
            }

            try scheduleTriggerLocked(matterId: matterId, triggerAtMs: triggerMs, nowMs: nowMs)
            try appendMatterHistoryLocked(
                matterId: matterId,
                kind: .promoted,
                fromState: nil,
                toState: .pending,
                detail: "计划 \(tz.format(resolvedTrigger, pattern: "yyyy-MM-dd HH:mm")) 到时可处理",
                triggerAtMs: triggerMs,
                waitingOn: nil,
                occurredAtMs: nowMs,
                timeZone: tz
            )

            if faultInjector.consumeFailureIfArmed() {
                throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
            }
            guard let created = try matterLocked(id: matterId) else {
                throw TimelineStoreError.storageUnavailable("Corrupt matter row")
            }
            return MatterPromotionReceipt(matter: created, wasDeduplicated: false)
        }
    }

    public func setMatterWaiting(
        _ guardToken: MatterGuard,
        waitingOn: String,
        triggerAt: Date,
        nextStep: String? = nil
    ) throws -> Matter {
        let trimmedTarget = waitingOn.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTarget.isEmpty else {
            throw TimelineStoreError.invalidMatter("请填写等待对象")
        }

        lock.lock()
        defer { lock.unlock() }
        return try withTransaction {
            guard let existing = try matterLocked(id: guardToken.id) else {
                throw TimelineStoreError.matterNotFound
            }
            guard existing.revision == guardToken.expectedRevision else {
                throw TimelineStoreError.staleMatterRevision
            }
            guard existing.state.canTransition(to: .waitingForReply) else {
                throw TimelineStoreError.illegalMatterTransition("当前状态不能设置为等回复，请先手动重新打开")
            }

            let now = clock.now()
            guard triggerAt > now else {
                throw TimelineStoreError.invalidMatter("最迟约定时间必须晚于当前时间")
            }

            let nowMs = Self.toEpochMs(now)
            let triggerMs = Self.toEpochMs(triggerAt)
            let tz = EventTimeZone(timeZone: clock.currentTimeZone(), at: triggerAt)
            let trimmedNext = nextStep?.trimmingCharacters(in: .whitespacesAndNewlines)
            let finalNextStep = (trimmedNext?.isEmpty == false) ? trimmedNext! : existing.nextStep

            try runStatement(
                """
                UPDATE matters
                SET state = ?, next_step = ?, trigger_at_ms = ?, original_tz_id = ?, original_utc_offset_s = ?,
                    waiting_on = ?, terminal_reason = NULL, paused_reason = NULL,
                    revision = revision + 1, updated_at_ms = ?
                WHERE id = ?;
                """
            ) { stmt in
                sqlite3_bind_text(stmt, 1, MatterState.waitingForReply.rawValue, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 2, finalNextStep, -1, sqliteTransient)
                sqlite3_bind_int64(stmt, 3, triggerMs)
                sqlite3_bind_text(stmt, 4, tz.identifier, -1, sqliteTransient)
                sqlite3_bind_int64(stmt, 5, Int64(tz.utcOffsetSeconds))
                sqlite3_bind_text(stmt, 6, trimmedTarget, -1, sqliteTransient)
                sqlite3_bind_int64(stmt, 7, nowMs)
                sqlite3_bind_text(stmt, 8, existing.id.uuidString, -1, sqliteTransient)
            }

            try cancelScheduledTriggersLocked(matterId: existing.id)
            try scheduleTriggerLocked(matterId: existing.id, triggerAtMs: triggerMs, nowMs: nowMs)
            try appendMatterHistoryLocked(
                matterId: existing.id,
                kind: .waitingSet,
                fromState: existing.state,
                toState: .waitingForReply,
                detail: "等待「\(trimmedTarget)」回复，最迟 \(tz.format(triggerAt, pattern: "yyyy-MM-dd HH:mm"))",
                triggerAtMs: triggerMs,
                waitingOn: trimmedTarget,
                occurredAtMs: nowMs,
                timeZone: tz
            )

            if faultInjector.consumeFailureIfArmed() {
                throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
            }
            guard let updated = try matterLocked(id: existing.id) else {
                throw TimelineStoreError.storageUnavailable("Corrupt matter row")
            }
            return updated
        }
    }

    public func snoozeMatter(
        _ guardToken: MatterGuard,
        until triggerAt: Date,
        nextStep: String? = nil
    ) throws -> Matter {
        lock.lock()
        defer { lock.unlock() }
        return try withTransaction {
            guard let existing = try matterLocked(id: guardToken.id) else {
                throw TimelineStoreError.matterNotFound
            }
            guard existing.revision == guardToken.expectedRevision else {
                throw TimelineStoreError.staleMatterRevision
            }
            guard existing.state.canTransition(to: .snoozed) else {
                throw TimelineStoreError.illegalMatterTransition("当前状态不能稍后处理，请先手动重新打开")
            }

            let now = clock.now()
            guard triggerAt > now else {
                throw TimelineStoreError.invalidMatter("稍后时间必须晚于当前时间")
            }

            let nowMs = Self.toEpochMs(now)
            let triggerMs = Self.toEpochMs(triggerAt)
            let tz = EventTimeZone(timeZone: clock.currentTimeZone(), at: triggerAt)
            let trimmedNext = nextStep?.trimmingCharacters(in: .whitespacesAndNewlines)
            let finalNextStep = (trimmedNext?.isEmpty == false) ? trimmedNext! : existing.nextStep

            try runStatement(
                """
                UPDATE matters
                SET state = ?, next_step = ?, trigger_at_ms = ?, original_tz_id = ?, original_utc_offset_s = ?,
                    waiting_on = NULL, terminal_reason = NULL, paused_reason = NULL,
                    revision = revision + 1, updated_at_ms = ?
                WHERE id = ?;
                """
            ) { stmt in
                sqlite3_bind_text(stmt, 1, MatterState.snoozed.rawValue, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 2, finalNextStep, -1, sqliteTransient)
                sqlite3_bind_int64(stmt, 3, triggerMs)
                sqlite3_bind_text(stmt, 4, tz.identifier, -1, sqliteTransient)
                sqlite3_bind_int64(stmt, 5, Int64(tz.utcOffsetSeconds))
                sqlite3_bind_int64(stmt, 6, nowMs)
                sqlite3_bind_text(stmt, 7, existing.id.uuidString, -1, sqliteTransient)
            }

            try cancelScheduledTriggersLocked(matterId: existing.id)
            try scheduleTriggerLocked(matterId: existing.id, triggerAtMs: triggerMs, nowMs: nowMs)
            try appendMatterHistoryLocked(
                matterId: existing.id,
                kind: .snoozed,
                fromState: existing.state,
                toState: .snoozed,
                detail: "延后至 \(tz.format(triggerAt, pattern: "yyyy-MM-dd HH:mm")) 再处理",
                triggerAtMs: triggerMs,
                waitingOn: nil,
                occurredAtMs: nowMs,
                timeZone: tz
            )

            if faultInjector.consumeFailureIfArmed() {
                throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
            }
            guard let updated = try matterLocked(id: existing.id) else {
                throw TimelineStoreError.storageUnavailable("Corrupt matter row")
            }
            return updated
        }
    }

    public func completeMatter(_ guardToken: MatterGuard, note: String? = nil) throws -> Matter {
        lock.lock()
        defer { lock.unlock() }
        return try withTransaction {
            guard let existing = try matterLocked(id: guardToken.id) else {
                throw TimelineStoreError.matterNotFound
            }
            guard existing.revision == guardToken.expectedRevision else {
                throw TimelineStoreError.staleMatterRevision
            }
            guard existing.state.canTransition(to: .done) else {
                throw TimelineStoreError.illegalMatterTransition("当前状态不能标记完成")
            }

            let now = clock.now()
            let nowMs = Self.toEpochMs(now)
            let tz = EventTimeZone(timeZone: clock.currentTimeZone(), at: now)
            let trimmedNote = note?.trimmingCharacters(in: .whitespacesAndNewlines)
            let reason = (trimmedNote?.isEmpty == false) ? trimmedNote : nil

            try runStatement(
                """
                UPDATE matters
                SET state = ?, trigger_at_ms = NULL, waiting_on = NULL, terminal_reason = ?,
                    paused_reason = NULL, revision = revision + 1, updated_at_ms = ?
                WHERE id = ?;
                """
            ) { stmt in
                sqlite3_bind_text(stmt, 1, MatterState.done.rawValue, -1, sqliteTransient)
                if let reason {
                    sqlite3_bind_text(stmt, 2, reason, -1, sqliteTransient)
                } else {
                    sqlite3_bind_null(stmt, 2)
                }
                sqlite3_bind_int64(stmt, 3, nowMs)
                sqlite3_bind_text(stmt, 4, existing.id.uuidString, -1, sqliteTransient)
            }

            try cancelScheduledTriggersLocked(matterId: existing.id)
            try appendMatterHistoryLocked(
                matterId: existing.id,
                kind: .completed,
                fromState: existing.state,
                toState: .done,
                detail: reason ?? "已完成",
                triggerAtMs: nil,
                waitingOn: nil,
                occurredAtMs: nowMs,
                timeZone: tz
            )

            if faultInjector.consumeFailureIfArmed() {
                throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
            }
            guard let updated = try matterLocked(id: existing.id) else {
                throw TimelineStoreError.storageUnavailable("Corrupt matter row")
            }
            return updated
        }
    }

    public func abandonMatter(_ guardToken: MatterGuard, reason: String) throws -> Matter {
        let trimmedReason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedReason.isEmpty else {
            throw TimelineStoreError.invalidMatter("请填写放弃原因")
        }

        lock.lock()
        defer { lock.unlock() }
        return try withTransaction {
            guard let existing = try matterLocked(id: guardToken.id) else {
                throw TimelineStoreError.matterNotFound
            }
            guard existing.revision == guardToken.expectedRevision else {
                throw TimelineStoreError.staleMatterRevision
            }
            guard existing.state.canTransition(to: .abandoned) else {
                throw TimelineStoreError.illegalMatterTransition("当前状态不能放弃")
            }

            let now = clock.now()
            let nowMs = Self.toEpochMs(now)
            let tz = EventTimeZone(timeZone: clock.currentTimeZone(), at: now)

            try runStatement(
                """
                UPDATE matters
                SET state = ?, trigger_at_ms = NULL, waiting_on = NULL, terminal_reason = ?,
                    paused_reason = NULL, revision = revision + 1, updated_at_ms = ?
                WHERE id = ?;
                """
            ) { stmt in
                sqlite3_bind_text(stmt, 1, MatterState.abandoned.rawValue, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 2, trimmedReason, -1, sqliteTransient)
                sqlite3_bind_int64(stmt, 3, nowMs)
                sqlite3_bind_text(stmt, 4, existing.id.uuidString, -1, sqliteTransient)
            }

            try cancelScheduledTriggersLocked(matterId: existing.id)
            try appendMatterHistoryLocked(
                matterId: existing.id,
                kind: .abandoned,
                fromState: existing.state,
                toState: .abandoned,
                detail: "放弃原因：\(trimmedReason)",
                triggerAtMs: nil,
                waitingOn: nil,
                occurredAtMs: nowMs,
                timeZone: tz
            )

            if faultInjector.consumeFailureIfArmed() {
                throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
            }
            guard let updated = try matterLocked(id: existing.id) else {
                throw TimelineStoreError.storageUnavailable("Corrupt matter row")
            }
            return updated
        }
    }

    public func reopenMatter(
        _ guardToken: MatterGuard,
        nextStep: String? = nil,
        triggerAt: Date? = nil
    ) throws -> Matter {
        lock.lock()
        defer { lock.unlock() }
        return try withTransaction {
            guard let existing = try matterLocked(id: guardToken.id) else {
                throw TimelineStoreError.matterNotFound
            }
            guard existing.revision == guardToken.expectedRevision else {
                throw TimelineStoreError.staleMatterRevision
            }
            guard existing.state.canTransition(to: .pending, viaReopen: true) else {
                throw TimelineStoreError.illegalMatterTransition("只有已完成或已放弃的事项可以重新打开")
            }
            if let source = try localResultLocked(id: existing.sourceLocalResultId), source.state != .confirmed {
                throw TimelineStoreError.illegalMatterTransition("原承诺已撤回，不能重新打开事项")
            }

            let now = clock.now()
            let nowMs = Self.toEpochMs(now)
            let resolvedTrigger = triggerAt ?? now
            let triggerMs = Self.toEpochMs(resolvedTrigger)
            let tz = EventTimeZone(timeZone: clock.currentTimeZone(), at: resolvedTrigger)
            let trimmedNext = nextStep?.trimmingCharacters(in: .whitespacesAndNewlines)
            let finalNextStep = (trimmedNext?.isEmpty == false) ? trimmedNext! : existing.nextStep

            try runStatement(
                """
                UPDATE matters
                SET state = ?, next_step = ?, trigger_at_ms = ?, original_tz_id = ?, original_utc_offset_s = ?,
                    waiting_on = NULL, terminal_reason = NULL, paused_reason = NULL,
                    revision = revision + 1, updated_at_ms = ?
                WHERE id = ?;
                """
            ) { stmt in
                sqlite3_bind_text(stmt, 1, MatterState.pending.rawValue, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 2, finalNextStep, -1, sqliteTransient)
                sqlite3_bind_int64(stmt, 3, triggerMs)
                sqlite3_bind_text(stmt, 4, tz.identifier, -1, sqliteTransient)
                sqlite3_bind_int64(stmt, 5, Int64(tz.utcOffsetSeconds))
                sqlite3_bind_int64(stmt, 6, nowMs)
                sqlite3_bind_text(stmt, 7, existing.id.uuidString, -1, sqliteTransient)
            }

            try cancelScheduledTriggersLocked(matterId: existing.id)
            try scheduleTriggerLocked(matterId: existing.id, triggerAtMs: triggerMs, nowMs: nowMs)
            try appendMatterHistoryLocked(
                matterId: existing.id,
                kind: .reopened,
                fromState: existing.state,
                toState: .pending,
                detail: "手动重新打开，计划 \(tz.format(resolvedTrigger, pattern: "yyyy-MM-dd HH:mm")) 处理",
                triggerAtMs: triggerMs,
                waitingOn: nil,
                occurredAtMs: nowMs,
                timeZone: tz
            )

            if faultInjector.consumeFailureIfArmed() {
                throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
            }
            guard let updated = try matterLocked(id: existing.id) else {
                throw TimelineStoreError.storageUnavailable("Corrupt matter row")
            }
            return updated
        }
    }

    /// Called atomically inside `undoLocalResult` when a confirmed `.promise` is undone.
    /// Non-terminal linked matters transition to `.paused` with clear explanation and cancelled triggers;
    /// already terminal (`done` / `abandoned`) matters keep their closed state.
    func pauseLinkedMatterForUndoneSourceLocked(localResultId: UUID, nowMs: Int64) throws {
        guard let linked = try matterBySourceLocalResultLocked(localResultId: localResultId) else {
            return
        }
        guard !linked.state.isTerminal && linked.state != .paused else {
            return
        }
        let now = Self.fromEpochMs(nowMs)
        let tz = EventTimeZone(timeZone: clock.currentTimeZone(), at: now)
        try runStatement(
            """
            UPDATE matters
            SET state = ?, trigger_at_ms = NULL, waiting_on = NULL, paused_reason = ?,
                revision = revision + 1, updated_at_ms = ?
            WHERE id = ?;
            """
        ) { stmt in
            sqlite3_bind_text(stmt, 1, MatterState.paused.rawValue, -1, sqliteTransient)
            sqlite3_bind_text(stmt, 2, Matter.sourceUndonePausedMessage, -1, sqliteTransient)
            sqlite3_bind_int64(stmt, 3, nowMs)
            sqlite3_bind_text(stmt, 4, linked.id.uuidString, -1, sqliteTransient)
        }
        try cancelScheduledTriggersLocked(matterId: linked.id)
        try appendMatterHistoryLocked(
            matterId: linked.id,
            kind: .sourceUndonePaused,
            fromState: linked.state,
            toState: .paused,
            detail: Matter.sourceUndonePausedMessage,
            triggerAtMs: nil,
            waitingOn: nil,
            occurredAtMs: nowMs,
            timeZone: tz
        )
    }

    public func fetchMatter(id: UUID) throws -> Matter? {
        lock.lock()
        defer { lock.unlock() }
        return try matterLocked(id: id)
    }

    public func fetchMatter(bySourceLocalResultId localResultId: UUID) throws -> Matter? {
        lock.lock()
        defer { lock.unlock() }
        return try matterBySourceLocalResultLocked(localResultId: localResultId)
    }

    public func fetchMatters() throws -> [Matter] {
        lock.lock()
        defer { lock.unlock() }
        return try queryMattersLocked(whereClause: nil, orderClause: "ORDER BY seq DESC", bind: nil)
    }

    public func fetchActionableMatters(at referenceDate: Date) throws -> [Matter] {
        lock.lock()
        defer { lock.unlock() }
        let refMs = Self.toEpochMs(referenceDate)
        return try queryMattersLocked(
            whereClause: """
                WHERE (
                    (state = 'pending' AND (trigger_at_ms IS NULL OR trigger_at_ms <= ?))
                    OR (state IN ('waiting_for_reply', 'snoozed') AND trigger_at_ms IS NOT NULL AND trigger_at_ms <= ?)
                )
                """,
            orderClause: "ORDER BY COALESCE(trigger_at_ms, created_at_ms) ASC, seq ASC"
        ) { stmt in
            sqlite3_bind_int64(stmt, 1, refMs)
            sqlite3_bind_int64(stmt, 2, refMs)
        }
    }

    public func fetchMatterHistory(matterId: UUID) throws -> [MatterHistoryEvent] {
        lock.lock()
        defer { lock.unlock() }
        return try queryMatterHistoryLocked(matterId: matterId)
    }

    // MARK: - Internal helpers

    func cancelScheduledTriggersLocked(matterId: UUID) throws {
        try runStatement(
            "UPDATE matter_scheduled_triggers SET status = 'cancelled' WHERE matter_id = ? AND status = 'scheduled';"
        ) { stmt in
            sqlite3_bind_text(stmt, 1, matterId.uuidString, -1, sqliteTransient)
        }
    }

    func scheduleTriggerLocked(matterId: UUID, triggerAtMs: Int64, nowMs: Int64) throws {
        try runStatement(
            """
            INSERT INTO matter_scheduled_triggers (id, matter_id, trigger_at_ms, status, created_at_ms)
            VALUES (?, ?, ?, 'scheduled', ?);
            """
        ) { stmt in
            sqlite3_bind_text(stmt, 1, UUID().uuidString, -1, sqliteTransient)
            sqlite3_bind_text(stmt, 2, matterId.uuidString, -1, sqliteTransient)
            sqlite3_bind_int64(stmt, 3, triggerAtMs)
            sqlite3_bind_int64(stmt, 4, nowMs)
        }
    }

    func appendMatterHistoryLocked(
        matterId: UUID,
        kind: MatterHistoryKind,
        fromState: MatterState?,
        toState: MatterState,
        detail: String,
        triggerAtMs: Int64?,
        waitingOn: String?,
        occurredAtMs: Int64,
        timeZone: EventTimeZone
    ) throws {
        let nextSeq = try nextHistorySeqLocked(matterId: matterId)
        try runStatement(
            """
            INSERT INTO matter_history
                (id, matter_id, kind, from_state, to_state, detail, trigger_at_ms, waiting_on,
                 occurred_at_ms, original_tz_id, original_utc_offset_s, seq)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
            """
        ) { stmt in
            sqlite3_bind_text(stmt, 1, UUID().uuidString, -1, sqliteTransient)
            sqlite3_bind_text(stmt, 2, matterId.uuidString, -1, sqliteTransient)
            sqlite3_bind_text(stmt, 3, kind.rawValue, -1, sqliteTransient)
            if let fromState {
                sqlite3_bind_text(stmt, 4, fromState.rawValue, -1, sqliteTransient)
            } else {
                sqlite3_bind_null(stmt, 4)
            }
            sqlite3_bind_text(stmt, 5, toState.rawValue, -1, sqliteTransient)
            sqlite3_bind_text(stmt, 6, detail, -1, sqliteTransient)
            self.bindOptionalInt64(stmt, 7, triggerAtMs)
            if let waitingOn {
                sqlite3_bind_text(stmt, 8, waitingOn, -1, sqliteTransient)
            } else {
                sqlite3_bind_null(stmt, 8)
            }
            sqlite3_bind_int64(stmt, 9, occurredAtMs)
            sqlite3_bind_text(stmt, 10, timeZone.identifier, -1, sqliteTransient)
            sqlite3_bind_int64(stmt, 11, Int64(timeZone.utcOffsetSeconds))
            sqlite3_bind_int64(stmt, 12, nextSeq)
        }
    }

    private func nextHistorySeqLocked(matterId: UUID) throws -> Int64 {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        var stmt: OpaquePointer?
        let sql = "SELECT COALESCE(MAX(seq), 0) + 1 FROM matter_history WHERE matter_id = ?;"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, matterId.uuidString, -1, sqliteTransient)
        guard sqlite3_step(stmt) == SQLITE_ROW else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        return sqlite3_column_int64(stmt, 0)
    }

    func matterLocked(id: UUID) throws -> Matter? {
        try queryMattersLocked(whereClause: "WHERE id = ?", orderClause: "LIMIT 1") { stmt in
            sqlite3_bind_text(stmt, 1, id.uuidString, -1, sqliteTransient)
        }.first
    }

    func matterBySourceLocalResultLocked(localResultId: UUID) throws -> Matter? {
        try queryMattersLocked(whereClause: "WHERE source_local_result_id = ?", orderClause: "LIMIT 1") { stmt in
            sqlite3_bind_text(stmt, 1, localResultId.uuidString, -1, sqliteTransient)
        }.first
    }

    private func queryMattersLocked(
        whereClause: String?,
        orderClause: String,
        bind: ((OpaquePointer) -> Void)?
    ) throws -> [Matter] {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        let sql = """
            SELECT id, source_local_result_id, source_entry_id, source_version_number, title, next_step,
                   state, trigger_at_ms, original_tz_id, original_utc_offset_s, waiting_on,
                   terminal_reason, paused_reason, revision, created_at_ms, updated_at_ms
            FROM matters
            \(whereClause ?? "")
            \(orderClause);
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        bind?(stmt)

        var items: [Matter] = []
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_ROW {
                guard let idStr = columnText(stmt, 0), let id = UUID(uuidString: idStr),
                      let srcResStr = columnText(stmt, 1), let srcResId = UUID(uuidString: srcResStr),
                      let srcEntStr = columnText(stmt, 2), let srcEntId = UUID(uuidString: srcEntStr),
                      let title = columnText(stmt, 4),
                      let nextStep = columnText(stmt, 5),
                      let stateRaw = columnText(stmt, 6), let state = MatterState(rawValue: stateRaw),
                      let tzId = columnText(stmt, 8) else {
                    throw TimelineStoreError.storageUnavailable("Corrupt matter row")
                }
                let triggerAt: Date? = sqlite3_column_type(stmt, 7) == SQLITE_NULL
                    ? nil
                    : Self.fromEpochMs(sqlite3_column_int64(stmt, 7))
                let tz = EventTimeZone(identifier: tzId, utcOffsetSeconds: Int(sqlite3_column_int64(stmt, 9)))
                items.append(
                    Matter(
                        id: id,
                        sourceLocalResultId: srcResId,
                        sourceEntryId: srcEntId,
                        sourceVersionNumber: Int(sqlite3_column_int64(stmt, 3)),
                        title: title,
                        nextStep: nextStep,
                        state: state,
                        triggerAt: triggerAt,
                        timeZone: tz,
                        waitingOn: columnText(stmt, 10),
                        terminalReason: columnText(stmt, 11),
                        pausedReason: columnText(stmt, 12),
                        revision: Int(sqlite3_column_int64(stmt, 13)),
                        createdAt: Self.fromEpochMs(sqlite3_column_int64(stmt, 14)),
                        updatedAt: Self.fromEpochMs(sqlite3_column_int64(stmt, 15))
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

    private func queryMatterHistoryLocked(matterId: UUID) throws -> [MatterHistoryEvent] {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        let sql = """
            SELECT id, matter_id, kind, from_state, to_state, detail, trigger_at_ms, waiting_on,
                   occurred_at_ms, original_tz_id, original_utc_offset_s, seq
            FROM matter_history
            WHERE matter_id = ?
            ORDER BY seq ASC;
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, matterId.uuidString, -1, sqliteTransient)

        var events: [MatterHistoryEvent] = []
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_ROW {
                guard let idStr = columnText(stmt, 0), let id = UUID(uuidString: idStr),
                      let mIdStr = columnText(stmt, 1), let mId = UUID(uuidString: mIdStr),
                      let kindRaw = columnText(stmt, 2), let kind = MatterHistoryKind(rawValue: kindRaw),
                      let toRaw = columnText(stmt, 4), let toState = MatterState(rawValue: toRaw),
                      let detail = columnText(stmt, 5),
                      let tzId = columnText(stmt, 9) else {
                    throw TimelineStoreError.storageUnavailable("Corrupt matter_history row")
                }
                let fromState = columnText(stmt, 3).flatMap(MatterState.init(rawValue:))
                let triggerAt: Date? = sqlite3_column_type(stmt, 6) == SQLITE_NULL
                    ? nil
                    : Self.fromEpochMs(sqlite3_column_int64(stmt, 6))
                let tz = EventTimeZone(identifier: tzId, utcOffsetSeconds: Int(sqlite3_column_int64(stmt, 10)))
                events.append(
                    MatterHistoryEvent(
                        id: id,
                        matterId: mId,
                        kind: kind,
                        fromState: fromState,
                        toState: toState,
                        detail: detail,
                        triggerAt: triggerAt,
                        waitingOn: columnText(stmt, 7),
                        occurredAt: Self.fromEpochMs(sqlite3_column_int64(stmt, 8)),
                        timeZone: tz,
                        seq: sqlite3_column_int64(stmt, 11)
                    )
                )
            } else if step == SQLITE_DONE {
                break
            } else {
                throw TimelineStoreError.storageUnavailable(lastErrorMessage())
            }
        }
        return events
    }
}
