import Foundation
import SQLite3

extension SQLiteTimelineStore: TodayStore {
    /// Additive PA-09 tables: opening archives from earlier tickets creates empty Today preference
    /// and daily-dismissal tables without altering any existing table or row.
    func createTodayTablesIfNeeded() throws {
        try exec("""
            CREATE TABLE IF NOT EXISTS today_pinned_cards (
                card_key TEXT PRIMARY KEY NOT NULL CHECK (card_key IN (
                    'quick_coffee', 'matters_summary', 'spend_summary',
                    'places_summary', 'saved_links_summary', 'weekly_review_summary'
                )),
                position INTEGER NOT NULL CHECK (position >= 0),
                is_hidden INTEGER NOT NULL DEFAULT 0 CHECK (is_hidden IN (0, 1)),
                updated_at_ms INTEGER NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_today_pinned_cards_position
                ON today_pinned_cards(position ASC, card_key ASC);

            CREATE TABLE IF NOT EXISTS today_dismissed_matters (
                matter_id TEXT NOT NULL REFERENCES matters(id),
                dismissed_day TEXT NOT NULL CHECK (length(trim(dismissed_day)) = 10),
                created_at_ms INTEGER NOT NULL,
                PRIMARY KEY (matter_id, dismissed_day)
            );
            CREATE INDEX IF NOT EXISTS idx_today_dismissed_day
                ON today_dismissed_matters(dismissed_day);

            CREATE TABLE IF NOT EXISTS today_on_this_day_settings (
                singleton_id INTEGER PRIMARY KEY NOT NULL CHECK (singleton_id = 1),
                is_enabled INTEGER NOT NULL DEFAULT 1 CHECK (is_enabled IN (0, 1)),
                updated_at_ms INTEGER NOT NULL
            );

            CREATE TABLE IF NOT EXISTS today_on_this_day_mutes (
                id TEXT PRIMARY KEY NOT NULL,
                start_day TEXT NOT NULL CHECK (length(trim(start_day)) = 10),
                end_day TEXT NOT NULL CHECK (length(trim(end_day)) = 10 AND end_day >= start_day),
                label TEXT,
                created_at_ms INTEGER NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_today_on_this_day_mutes_range
                ON today_on_this_day_mutes(start_day, end_day);
            """)
    }

    public func fetchTodayPinnedCards() throws -> [TodayPinnedCardConfig] {
        try lock.withLock {
            try fetchTodayPinnedCardsLocked()
        }
    }

    public func saveTodayPinnedCards(_ cards: [TodayPinnedCardConfig]) throws -> [TodayPinnedCardConfig] {
        lock.lock()
        defer { lock.unlock() }
        return try withTransaction {
            let normalized = Self.normalizePinnedCards(cards)
            let nowMs = Self.toEpochMs(clock.now())
            for item in normalized {
                try runStatement(
                    """
                    INSERT INTO today_pinned_cards (card_key, position, is_hidden, updated_at_ms)
                    VALUES (?, ?, ?, ?)
                    ON CONFLICT(card_key) DO UPDATE SET
                        position = excluded.position,
                        is_hidden = excluded.is_hidden,
                        updated_at_ms = excluded.updated_at_ms;
                    """
                ) { stmt in
                    sqlite3_bind_text(stmt, 1, item.kind.rawValue, -1, sqliteTransient)
                    sqlite3_bind_int64(stmt, 2, Int64(item.position))
                    sqlite3_bind_int64(stmt, 3, item.isHidden ? 1 : 0)
                    sqlite3_bind_int64(stmt, 4, nowMs)
                }
            }
            if faultInjector.consumeFailureIfArmed() {
                throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
            }
            return try fetchTodayPinnedCardsLocked()
        }
    }

    public func dismissMatterForToday(matterId: UUID, on day: EventCalendarDay) throws {
        lock.lock()
        defer { lock.unlock() }
        try withTransaction {
            guard try matterLocked(id: matterId) != nil else {
                throw TimelineStoreError.matterNotFound
            }
            let nowMs = Self.toEpochMs(clock.now())
            try runStatement(
                """
                INSERT OR IGNORE INTO today_dismissed_matters (matter_id, dismissed_day, created_at_ms)
                VALUES (?, ?, ?);
                """
            ) { stmt in
                sqlite3_bind_text(stmt, 1, matterId.uuidString, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 2, day.isoString, -1, sqliteTransient)
                sqlite3_bind_int64(stmt, 3, nowMs)
            }
            if faultInjector.consumeFailureIfArmed() {
                throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
            }
        }
    }

    public func fetchDismissedMatterIds(on day: EventCalendarDay) throws -> Set<UUID> {
        try lock.withLock {
            try fetchDismissedMatterIdsLocked(on: day)
        }
    }

    public func fetchOnThisDaySettings() throws -> TodayOnThisDaySettings {
        try lock.withLock {
            try fetchOnThisDaySettingsLocked()
        }
    }

    public func setOnThisDayEnabled(_ enabled: Bool) throws -> TodayOnThisDaySettings {
        lock.lock()
        defer { lock.unlock() }
        return try withTransaction {
            let nowMs = Self.toEpochMs(clock.now())
            try runStatement(
                """
                INSERT INTO today_on_this_day_settings (singleton_id, is_enabled, updated_at_ms)
                VALUES (1, ?, ?)
                ON CONFLICT(singleton_id) DO UPDATE SET
                    is_enabled = excluded.is_enabled,
                    updated_at_ms = excluded.updated_at_ms;
                """
            ) { stmt in
                sqlite3_bind_int64(stmt, 1, enabled ? 1 : 0)
                sqlite3_bind_int64(stmt, 2, nowMs)
            }
            if faultInjector.consumeFailureIfArmed() {
                throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
            }
            return try fetchOnThisDaySettingsLocked()
        }
    }

    public func addOnThisDayMuteRange(
        startDay: EventCalendarDay,
        endDay: EventCalendarDay,
        label: String? = nil
    ) throws -> TodayOnThisDayMuteRange {
        guard startDay <= endDay else {
            throw TimelineStoreError.invalidTodayPreference("屏蔽结束日期不能早于开始日期")
        }
        lock.lock()
        defer { lock.unlock() }
        return try withTransaction {
            let id = UUID()
            let now = clock.now()
            let nowMs = Self.toEpochMs(now)
            let trimmedLabel = label?.trimmingCharacters(in: .whitespacesAndNewlines)
            let finalLabel = (trimmedLabel?.isEmpty == false) ? trimmedLabel : nil
            try runStatement(
                """
                INSERT INTO today_on_this_day_mutes (id, start_day, end_day, label, created_at_ms)
                VALUES (?, ?, ?, ?, ?);
                """
            ) { stmt in
                sqlite3_bind_text(stmt, 1, id.uuidString, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 2, startDay.isoString, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 3, endDay.isoString, -1, sqliteTransient)
                if let finalLabel {
                    sqlite3_bind_text(stmt, 4, finalLabel, -1, sqliteTransient)
                } else {
                    sqlite3_bind_null(stmt, 4)
                }
                sqlite3_bind_int64(stmt, 5, nowMs)
            }
            if faultInjector.consumeFailureIfArmed() {
                throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
            }
            return TodayOnThisDayMuteRange(
                id: id,
                startDay: startDay,
                endDay: endDay,
                label: finalLabel,
                createdAt: now
            )
        }
    }

    public func removeOnThisDayMuteRange(id: UUID) throws {
        lock.lock()
        defer { lock.unlock() }
        try withTransaction {
            try runStatement("DELETE FROM today_on_this_day_mutes WHERE id = ?;") { stmt in
                sqlite3_bind_text(stmt, 1, id.uuidString, -1, sqliteTransient)
            }
            if faultInjector.consumeFailureIfArmed() {
                throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
            }
        }
    }

    public func fetchOnThisDayEntries(for today: EventCalendarDay) throws -> [TodayOnThisDayEntry] {
        try lock.withLock {
            try fetchOnThisDayEntriesLocked(for: today)
        }
    }

    public func fetchTodaySnapshot(at referenceDate: Date, timeZone: TimeZone) throws -> TodaySnapshot {
        try lock.withLock {
            let today = EventCalendarDay(date: referenceDate, timeZone: timeZone)
            let dismissedIds = try fetchDismissedMatterIdsLocked(on: today)
            let dueItems = try fetchDueMatterItemsLocked(
                at: referenceDate,
                timeZone: timeZone,
                today: today,
                dismissedIds: dismissedIds
            )
            let pinnedCards = try fetchTodayPinnedCardsLocked()
            let onThisDaySettings = try fetchOnThisDaySettingsLocked()
            let onThisDayEntries: [TodayOnThisDayEntry]
            if onThisDaySettings.isEnabled && !onThisDaySettings.isMuted(on: today) {
                onThisDayEntries = try fetchOnThisDayEntriesLocked(for: today)
            } else {
                onThisDayEntries = []
            }
            return TodaySnapshot(
                today: today,
                evaluationDate: referenceDate,
                allDueMatters: dueItems,
                pinnedCards: pinnedCards,
                onThisDaySettings: onThisDaySettings,
                onThisDayEntries: onThisDayEntries
            )
        }
    }

    // MARK: - Internal Locked Helpers

    private static func normalizePinnedCards(_ cards: [TodayPinnedCardConfig]) -> [TodayPinnedCardConfig] {
        var seen: Set<TodayPinnedCardKind> = []
        var ordered: [TodayPinnedCardConfig] = []
        for card in cards where !seen.contains(card.kind) {
            seen.insert(card.kind)
            ordered.append(card)
        }
        for kind in TodayPinnedCardKind.defaultOrder where !seen.contains(kind) {
            seen.insert(kind)
            ordered.append(TodayPinnedCardConfig(kind: kind, position: ordered.count, isHidden: false, updatedAt: nil))
        }
        return ordered.enumerated().map { idx, card in
            TodayPinnedCardConfig(
                kind: card.kind,
                position: idx,
                isHidden: card.isHidden,
                updatedAt: card.updatedAt
            )
        }
    }

    private func fetchTodayPinnedCardsLocked() throws -> [TodayPinnedCardConfig] {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        let sql = """
            SELECT card_key, position, is_hidden, updated_at_ms
            FROM today_pinned_cards
            ORDER BY position ASC, card_key ASC;
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        var loaded: [TodayPinnedCardConfig] = []
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_ROW {
                guard let keyRaw = columnText(stmt, 0),
                      let kind = TodayPinnedCardKind(rawValue: keyRaw) else {
                    continue
                }
                loaded.append(
                    TodayPinnedCardConfig(
                        kind: kind,
                        position: Int(sqlite3_column_int64(stmt, 1)),
                        isHidden: sqlite3_column_int64(stmt, 2) != 0,
                        updatedAt: Self.fromEpochMs(sqlite3_column_int64(stmt, 3))
                    )
                )
            } else if step == SQLITE_DONE {
                break
            } else {
                throw TimelineStoreError.storageUnavailable(lastErrorMessage())
            }
        }
        guard !loaded.isEmpty else {
            return TodayPinnedCardConfig.defaults()
        }
        return Self.normalizePinnedCards(loaded)
    }

    private func fetchDismissedMatterIdsLocked(on day: EventCalendarDay) throws -> Set<UUID> {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        let sql = "SELECT matter_id FROM today_dismissed_matters WHERE dismissed_day = ?;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, day.isoString, -1, sqliteTransient)
        var ids: Set<UUID> = []
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_ROW {
                if let str = columnText(stmt, 0), let uuid = UUID(uuidString: str) {
                    ids.insert(uuid)
                }
            } else if step == SQLITE_DONE {
                break
            } else {
                throw TimelineStoreError.storageUnavailable(lastErrorMessage())
            }
        }
        return ids
    }

    private func fetchOnThisDaySettingsLocked() throws -> TodayOnThisDaySettings {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        var isEnabled = true
        do {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(
                db,
                "SELECT is_enabled FROM today_on_this_day_settings WHERE singleton_id = 1 LIMIT 1;",
                -1,
                &stmt,
                nil
            ) == SQLITE_OK, let stmt else {
                throw TimelineStoreError.storageUnavailable(lastErrorMessage())
            }
            defer { sqlite3_finalize(stmt) }
            if sqlite3_step(stmt) == SQLITE_ROW {
                isEnabled = sqlite3_column_int64(stmt, 0) != 0
            }
        }

        var ranges: [TodayOnThisDayMuteRange] = []
        do {
            var stmt: OpaquePointer?
            let sql = """
                SELECT id, start_day, end_day, label, created_at_ms
                FROM today_on_this_day_mutes
                ORDER BY start_day ASC, end_day ASC, id ASC;
                """
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw TimelineStoreError.storageUnavailable(lastErrorMessage())
            }
            defer { sqlite3_finalize(stmt) }
            while true {
                let step = sqlite3_step(stmt)
                if step == SQLITE_ROW {
                    guard let idStr = columnText(stmt, 0), let id = UUID(uuidString: idStr),
                          let startStr = columnText(stmt, 1), let startDay = EventCalendarDay(isoString: startStr),
                          let endStr = columnText(stmt, 2), let endDay = EventCalendarDay(isoString: endStr) else {
                        continue
                    }
                    ranges.append(
                        TodayOnThisDayMuteRange(
                            id: id,
                            startDay: startDay,
                            endDay: endDay,
                            label: columnText(stmt, 3),
                            createdAt: Self.fromEpochMs(sqlite3_column_int64(stmt, 4))
                        )
                    )
                } else if step == SQLITE_DONE {
                    break
                } else {
                    throw TimelineStoreError.storageUnavailable(lastErrorMessage())
                }
            }
        }
        return TodayOnThisDaySettings(isEnabled: isEnabled, mutedRanges: ranges)
    }

    private func fetchDueMatterItemsLocked(
        at referenceDate: Date,
        timeZone: TimeZone,
        today: EventCalendarDay,
        dismissedIds: Set<UUID>
    ) throws -> [TodayDueMatterItem] {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }

        // Next local midnight in `timeZone` (exclusive upper bound for "due today").
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let startOfToday = calendar.startOfDay(for: referenceDate)
        let nextMidnight = calendar.date(byAdding: .day, value: 1, to: startOfToday)
            ?? referenceDate.addingTimeInterval(86_400)
        let refMs = Self.toEpochMs(referenceDate)
        let nextMidnightMs = Self.toEpochMs(nextMidnight)

        let sql = """
            SELECT id, source_local_result_id, source_entry_id, source_version_number, title, next_step,
                   state, trigger_at_ms, original_tz_id, original_utc_offset_s, waiting_on,
                   terminal_reason, paused_reason, revision, created_at_ms, updated_at_ms
            FROM matters
            WHERE (
                (state = 'pending' AND (trigger_at_ms IS NULL OR trigger_at_ms < ?))
                OR (state IN ('waiting_for_reply', 'snoozed') AND trigger_at_ms IS NOT NULL AND trigger_at_ms <= ?)
            );
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, nextMidnightMs)
        sqlite3_bind_int64(stmt, 2, refMs)

        let displayTZ = EventTimeZone(timeZone: timeZone, at: referenceDate)
        var items: [TodayDueMatterItem] = []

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
                if dismissedIds.contains(id) {
                    continue
                }
                let triggerAt: Date? = sqlite3_column_type(stmt, 7) == SQLITE_NULL
                    ? nil
                    : Self.fromEpochMs(sqlite3_column_int64(stmt, 7))
                let tz = EventTimeZone(identifier: tzId, utcOffsetSeconds: Int(sqlite3_column_int64(stmt, 9)))
                let matter = Matter(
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

                let urgency: TodayDueUrgency
                if matter.isActionable(at: referenceDate) {
                    urgency = .overdue
                } else if matter.state == .pending,
                          let triggerAt,
                          EventCalendarDay(date: triggerAt, timeZone: timeZone) == today {
                    urgency = .dueToday
                } else {
                    continue
                }

                let dueTimeText: String
                if let triggerAt {
                    let triggerDay = EventCalendarDay(date: triggerAt, timeZone: timeZone)
                    if triggerDay == today {
                        dueTimeText = "今天 \(displayTZ.format(triggerAt, pattern: "HH:mm"))"
                    } else {
                        dueTimeText = displayTZ.format(triggerAt, pattern: MatterTimeHelper.dateTimeFormatPattern)
                    }
                } else {
                    dueTimeText = "待立即处理"
                }

                let reasonText = Self.buildReasonText(
                    for: matter,
                    urgency: urgency,
                    dueTimeText: dueTimeText
                )
                items.append(
                    TodayDueMatterItem(
                        matter: matter,
                        urgency: urgency,
                        reasonText: reasonText,
                        dueTimeText: dueTimeText
                    )
                )
            } else if step == SQLITE_DONE {
                break
            } else {
                throw TimelineStoreError.storageUnavailable(lastErrorMessage())
            }
        }

        // Deterministic priority ordering:
        // 1) Overdue before due-today
        // 2) Earliest trigger time (or creation time if nil) first
        // 3) Stable persistent UUID string ascending for tie-break
        items.sort { lhs, rhs in
            if lhs.urgency.sortRank != rhs.urgency.sortRank {
                return lhs.urgency.sortRank < rhs.urgency.sortRank
            }
            let lTime = lhs.matter.triggerAt ?? lhs.matter.createdAt
            let rTime = rhs.matter.triggerAt ?? rhs.matter.createdAt
            if lTime != rTime {
                return lTime < rTime
            }
            return lhs.matter.id.uuidString < rhs.matter.id.uuidString
        }
        return items
    }

    private static func buildReasonText(
        for matter: Matter,
        urgency: TodayDueUrgency,
        dueTimeText: String
    ) -> String {
        let origin = "来自原承诺（第 \(matter.sourceVersionNumber) 版）"
        switch (matter.state, urgency) {
        case (.waitingForReply, .overdue):
            let person = matter.waitingOn ?? "对方"
            return "\(origin)，等待「\(person)」回复已过最迟时间（\(dueTimeText)）"
        case (.snoozed, .overdue):
            return "\(origin)，稍后处理时间已到（\(dueTimeText)）"
        case (.pending, .overdue):
            return "\(origin)，原定 \(dueTimeText) 处理，已到期"
        case (_, .dueToday):
            return "\(origin)，计划 \(dueTimeText) 到期"
        default:
            return "\(origin)，\(dueTimeText)"
        }
    }

    private func fetchOnThisDayEntriesLocked(for today: EventCalendarDay) throws -> [TodayOnThisDayEntry] {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }

        let monthDaySuffix = String(format: "-%02d-%02d", today.month, today.day)
        let currentYearStart = EventCalendarDay(year: today.year, month: 1, day: 1)
        let yearBoundaryUTC = currentYearStart.gmtCalendarDate ?? Date(timeIntervalSince1970: 0)
        // +16h buffer covers UTC-12..UTC+14 timezone edges before exact local-day filtering.
        let coarseUpperMs = Self.toEpochMs(yearBoundaryUTC) + 16 * 3600 * 1000

        let sql = """
            SELECT e.id, c.raw_text, v.occurred_at_ms, v.original_tz_id, v.original_utc_offset_s,
                   v.date_precision, v.occurred_day, m.curation
            FROM events e
            JOIN event_versions v
                ON v.event_id = e.id AND v.version_number = e.current_version
            JOIN captures c
                ON c.id = e.capture_id
            LEFT JOIN entry_review_metadata m
                ON m.entry_id = e.id
            WHERE (m.curation IS NULL OR m.curation != 'hidden')
              AND (
                  (v.date_precision = 'date_only' AND v.occurred_day LIKE ?)
                  OR
                  (v.date_precision = 'instant' AND v.occurred_at_ms < ?)
              );
            """

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, "%\(monthDaySuffix)", -1, sqliteTransient)
        sqlite3_bind_int64(stmt, 2, coarseUpperMs)

        var matched: [TodayOnThisDayEntry] = []
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_ROW {
                guard let idStr = columnText(stmt, 0), let id = UUID(uuidString: idStr),
                      let rawText = columnText(stmt, 1),
                      let tzId = columnText(stmt, 3),
                      let precisionRaw = columnText(stmt, 5),
                      let precision = EventDatePrecision(rawValue: precisionRaw) else {
                    continue
                }
                let tz = EventTimeZone(identifier: tzId, utcOffsetSeconds: Int(sqlite3_column_int64(stmt, 4)))
                let occurredDay: EventCalendarDay?
                let timeText: String
                switch precision {
                case .instant:
                    guard sqlite3_column_type(stmt, 2) != SQLITE_NULL else { continue }
                    let date = Self.fromEpochMs(sqlite3_column_int64(stmt, 2))
                    occurredDay = EventCalendarDay(date: date, timeZone: tz.resolved)
                    timeText = tz.format(date, pattern: "HH:mm")
                case .dateOnly:
                    guard let dayStr = columnText(stmt, 6),
                          let parsedDay = EventCalendarDay(isoString: dayStr) else { continue }
                    occurredDay = parsedDay
                    timeText = "仅日期"
                case .undated:
                    continue
                }
                guard let day = occurredDay,
                      day.year < today.year,
                      day.month == today.month,
                      day.day == today.day else {
                    continue
                }
                matched.append(
                    TodayOnThisDayEntry(
                        id: id,
                        occurredDay: day,
                        yearsAgo: today.year - day.year,
                        timeText: timeText,
                        rawText: rawText
                    )
                )
            } else if step == SQLITE_DONE {
                break
            } else {
                throw TimelineStoreError.storageUnavailable(lastErrorMessage())
            }
        }

        matched.sort { lhs, rhs in
            if lhs.occurredDay.year != rhs.occurredDay.year {
                return lhs.occurredDay.year > rhs.occurredDay.year
            }
            return lhs.id.uuidString < rhs.id.uuidString
        }
        return matched
    }
}
