import Foundation
import SQLite3

extension SQLiteTimelineStore: StageReviewStore {
    /// Additive PA-31 table and indexes: opening archives from PA-01..PA-30 creates
    /// `entry_review_metadata` and range indexes without altering any existing table or row.
    func createStageReviewTablesIfNeeded() throws {
        try exec("""
            CREATE TABLE IF NOT EXISTS entry_review_metadata (
                entry_id TEXT PRIMARY KEY NOT NULL REFERENCES events(id),
                visibility TEXT NOT NULL CHECK (visibility IN ('private_only', 'shareable')),
                curation TEXT NOT NULL CHECK (curation IN ('normal', 'featured', 'hidden')),
                updated_at_ms INTEGER NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_entry_review_metadata_filter
                ON entry_review_metadata(curation, visibility);
            CREATE INDEX IF NOT EXISTS idx_event_versions_occurred_day
                ON event_versions(occurred_day);
            CREATE INDEX IF NOT EXISTS idx_event_versions_occurred_at
                ON event_versions(occurred_at_ms);
            CREATE INDEX IF NOT EXISTS idx_local_results_state_entry
                ON local_results(state, entry_id);
            CREATE INDEX IF NOT EXISTS idx_matters_state_entry
                ON matters(state, source_entry_id);
            """)
    }

    public func fetchEntryReviewMetadata(entryId: UUID) throws -> EntryReviewMetadata {
        try lock.withLock {
            guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
            var stmt: OpaquePointer?
            let sql = """
                SELECT visibility, curation, updated_at_ms
                FROM entry_review_metadata
                WHERE entry_id = ?
                LIMIT 1;
                """
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw TimelineStoreError.storageUnavailable(lastErrorMessage())
            }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, entryId.uuidString, -1, sqliteTransient)
            guard sqlite3_step(stmt) == SQLITE_ROW,
                  let visRaw = columnText(stmt, 0),
                  let visibility = EntryReviewVisibility(rawValue: visRaw),
                  let curRaw = columnText(stmt, 1),
                  let curation = EntryReviewCuration(rawValue: curRaw) else {
                return EntryReviewMetadata.default(for: entryId)
            }
            return EntryReviewMetadata(
                entryId: entryId,
                visibility: visibility,
                curation: curation,
                updatedAt: Self.fromEpochMs(sqlite3_column_int64(stmt, 2))
            )
        }
    }

    public func fetchAllEntryReviewMetadata() throws -> [UUID: EntryReviewMetadata] {
        try lock.withLock {
            guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
            var stmt: OpaquePointer?
            let sql = "SELECT entry_id, visibility, curation, updated_at_ms FROM entry_review_metadata;"
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw TimelineStoreError.storageUnavailable(lastErrorMessage())
            }
            defer { sqlite3_finalize(stmt) }
            var result: [UUID: EntryReviewMetadata] = [:]
            while true {
                let step = sqlite3_step(stmt)
                if step == SQLITE_ROW {
                    guard let idStr = columnText(stmt, 0), let id = UUID(uuidString: idStr),
                          let visRaw = columnText(stmt, 1), let visibility = EntryReviewVisibility(rawValue: visRaw),
                          let curRaw = columnText(stmt, 2), let curation = EntryReviewCuration(rawValue: curRaw) else {
                        throw TimelineStoreError.storageUnavailable("Corrupt entry_review_metadata row")
                    }
                    result[id] = EntryReviewMetadata(
                        entryId: id,
                        visibility: visibility,
                        curation: curation,
                        updatedAt: Self.fromEpochMs(sqlite3_column_int64(stmt, 3))
                    )
                } else if step == SQLITE_DONE {
                    break
                } else {
                    throw TimelineStoreError.storageUnavailable(lastErrorMessage())
                }
            }
            return result
        }
    }

    public func setEntryReviewMetadata(
        entryId: UUID,
        visibility: EntryReviewVisibility,
        curation: EntryReviewCuration
    ) throws -> EntryReviewMetadata {
        lock.lock()
        defer { lock.unlock() }
        return try withTransaction {
            guard try currentEntryLocked(id: entryId) != nil else {
                throw TimelineStoreError.entryNotFound
            }
            let now = clock.now()
            let nowMs = Self.toEpochMs(now)
            try runStatement(
                """
                INSERT INTO entry_review_metadata (entry_id, visibility, curation, updated_at_ms)
                VALUES (?, ?, ?, ?)
                ON CONFLICT(entry_id) DO UPDATE SET
                    visibility = excluded.visibility,
                    curation = excluded.curation,
                    updated_at_ms = excluded.updated_at_ms;
                """
            ) { stmt in
                sqlite3_bind_text(stmt, 1, entryId.uuidString, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 2, visibility.rawValue, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 3, curation.rawValue, -1, sqliteTransient)
                sqlite3_bind_int64(stmt, 4, nowMs)
            }
            if faultInjector.consumeFailureIfArmed() {
                throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
            }
            return EntryReviewMetadata(
                entryId: entryId,
                visibility: visibility,
                curation: curation,
                updatedAt: now
            )
        }
    }

    public func buildStageReviewSummary(
        preset: StageReviewPreset,
        range: StageReviewRange,
        mode: StageReviewMode
    ) throws -> StageReviewSummary {
        try lock.withLock {
            guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }

            let startISO = range.startDay.isoString
            let endISO = range.endDay.isoString
            let (coarseStartMs, coarseEndMs) = Self.coarseUtcBoundsMs(for: range)

            struct MatchedEntry {
                let id: UUID
                let rawText: String
                let occurredDay: EventCalendarDay
                let occurredAt: Date?
                let timeText: String
                let visibility: EntryReviewVisibility
                let curation: EntryReviewCuration
            }

            // Step 1: Single range-indexed query for events whose current version falls within
            // the coarse date/instant envelope, then exact local-day attribution in the entry's
            // original time zone (identical to `TimelineEntry.eventDay`).
            let entrySQL = """
                SELECT e.id, c.raw_text, v.occurred_at_ms, v.original_tz_id, v.original_utc_offset_s,
                       v.date_precision, v.occurred_day, m.visibility, m.curation
                FROM events e
                JOIN event_versions v
                    ON v.event_id = e.id AND v.version_number = e.current_version
                JOIN captures c
                    ON c.id = e.capture_id
                LEFT JOIN entry_review_metadata m
                    ON m.entry_id = e.id
                WHERE (
                    (v.date_precision = 'date_only' AND v.occurred_day >= ? AND v.occurred_day < ?)
                    OR
                    (v.date_precision = 'instant' AND v.occurred_at_ms >= ? AND v.occurred_at_ms < ?)
                );
                """

            var includedEntries: [MatchedEntry] = []
            var includedById: [UUID: MatchedEntry] = [:]
            var includedEntryIdsByDay: [EventCalendarDay: Set<UUID>] = [:]
            var excludedHiddenCount = 0
            var excludedPrivateCount = 0

            var entryStmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, entrySQL, -1, &entryStmt, nil) == SQLITE_OK, let entryStmt else {
                throw TimelineStoreError.storageUnavailable(lastErrorMessage())
            }
            defer { sqlite3_finalize(entryStmt) }
            sqlite3_bind_text(entryStmt, 1, startISO, -1, sqliteTransient)
            sqlite3_bind_text(entryStmt, 2, endISO, -1, sqliteTransient)
            sqlite3_bind_int64(entryStmt, 3, coarseStartMs)
            sqlite3_bind_int64(entryStmt, 4, coarseEndMs)

            while true {
                let step = sqlite3_step(entryStmt)
                if step == SQLITE_ROW {
                    guard let idStr = columnText(entryStmt, 0), let id = UUID(uuidString: idStr),
                          let rawText = columnText(entryStmt, 1),
                          let tzId = columnText(entryStmt, 3),
                          let precisionRaw = columnText(entryStmt, 5),
                          let precision = EventDatePrecision(rawValue: precisionRaw) else {
                        throw TimelineStoreError.storageUnavailable("Corrupt event row during stage review")
                    }
                    let tz = EventTimeZone(identifier: tzId, utcOffsetSeconds: Int(sqlite3_column_int64(entryStmt, 4)))
                    let occurredDay: EventCalendarDay?
                    let occurredAt: Date?
                    let timeText: String
                    switch precision {
                    case .instant:
                        guard sqlite3_column_type(entryStmt, 2) != SQLITE_NULL else { continue }
                        let date = Self.fromEpochMs(sqlite3_column_int64(entryStmt, 2))
                        occurredAt = date
                        occurredDay = EventCalendarDay(date: date, timeZone: tz.resolved)
                        timeText = tz.format(date, pattern: "HH:mm")
                    case .dateOnly:
                        guard let dayStr = columnText(entryStmt, 6),
                              let parsedDay = EventCalendarDay(isoString: dayStr) else { continue }
                        occurredAt = nil
                        occurredDay = parsedDay
                        timeText = "仅日期"
                    case .undated:
                        continue
                    }
                    guard let day = occurredDay, range.contains(day) else { continue }

                    let visibility = columnText(entryStmt, 7).flatMap(EntryReviewVisibility.init(rawValue:)) ?? .privateOnly
                    let curation = columnText(entryStmt, 8).flatMap(EntryReviewCuration.init(rawValue:)) ?? .normal

                    if curation == .hidden {
                        excludedHiddenCount += 1
                        continue
                    }
                    if mode == .shareable && visibility != .shareable {
                        excludedPrivateCount += 1
                        continue
                    }

                    let matched = MatchedEntry(
                        id: id,
                        rawText: rawText,
                        occurredDay: day,
                        occurredAt: occurredAt,
                        timeText: timeText,
                        visibility: visibility,
                        curation: curation
                    )
                    includedEntries.append(matched)
                    includedById[id] = matched
                    includedEntryIdsByDay[day, default: []].insert(id)
                } else if step == SQLITE_DONE {
                    break
                } else {
                    throw TimelineStoreError.storageUnavailable(lastErrorMessage())
                }
            }

            // Deterministic ordering: newest day first, then newest instant, then date-only, then stable ID.
            includedEntries.sort { lhs, rhs in
                if lhs.occurredDay != rhs.occurredDay { return lhs.occurredDay > rhs.occurredDay }
                switch (lhs.occurredAt, rhs.occurredAt) {
                case (let l?, let r?):
                    if l != r { return l > r }
                case (_?, nil):
                    return true
                case (nil, _?):
                    return false
                case (nil, nil):
                    break
                }
                return lhs.id.uuidString < rhs.id.uuidString
            }

            // Step 2: Query confirmed local_results (expense_candidate & coffee) joined to events
            // in the same coarse envelope, filtering strictly by `includedById`.
            var spendTotalCents = 0
            var spendSources: [StageReviewSourceRecord] = []
            var coffeeTotalCups = 0
            var coffeeSources: [StageReviewSourceRecord] = []

            if !includedById.isEmpty {
                let resultsSQL = """
                    SELECT r.id, r.entry_id, r.category, r.value_cents, r.cups
                    FROM local_results r
                    JOIN events e ON e.id = r.entry_id
                    JOIN event_versions v ON v.event_id = e.id AND v.version_number = e.current_version
                    WHERE r.state = 'confirmed'
                      AND r.category IN ('expense_candidate', 'coffee')
                      AND (
                        (v.date_precision = 'date_only' AND v.occurred_day >= ? AND v.occurred_day < ?)
                        OR
                        (v.date_precision = 'instant' AND v.occurred_at_ms >= ? AND v.occurred_at_ms < ?)
                      )
                    ORDER BY r.seq DESC;
                    """
                var resStmt: OpaquePointer?
                guard sqlite3_prepare_v2(db, resultsSQL, -1, &resStmt, nil) == SQLITE_OK, let resStmt else {
                    throw TimelineStoreError.storageUnavailable(lastErrorMessage())
                }
                defer { sqlite3_finalize(resStmt) }
                sqlite3_bind_text(resStmt, 1, startISO, -1, sqliteTransient)
                sqlite3_bind_text(resStmt, 2, endISO, -1, sqliteTransient)
                sqlite3_bind_int64(resStmt, 3, coarseStartMs)
                sqlite3_bind_int64(resStmt, 4, coarseEndMs)

                while true {
                    let step = sqlite3_step(resStmt)
                    if step == SQLITE_ROW {
                        guard let resIdStr = columnText(resStmt, 0), let resId = UUID(uuidString: resIdStr),
                              let entryIdStr = columnText(resStmt, 1), let entryId = UUID(uuidString: entryIdStr),
                              let entry = includedById[entryId],
                              let categoryRaw = columnText(resStmt, 2) else {
                            continue
                        }
                        if categoryRaw == LocalResultCategory.expenseCandidate.rawValue,
                           sqlite3_column_type(resStmt, 3) != SQLITE_NULL {
                            let cents = Int(sqlite3_column_int64(resStmt, 3))
                            guard cents > 0 else { continue }
                            spendTotalCents += cents
                            spendSources.append(
                                StageReviewSourceRecord(
                                    id: "expense-\(resId.uuidString)",
                                    entryId: entry.id,
                                    occurredDay: entry.occurredDay,
                                    timeText: entry.timeText,
                                    title: entry.rawText,
                                    valueText: "\(LocalResultKind.formatCNY(cents: cents))（\(cents) 分）",
                                    subtitle: "来自已确认支出候选 · \(entry.occurredDay.isoString)",
                                    visibility: entry.visibility,
                                    curation: entry.curation,
                                    kind: .expenseCandidate(resultId: resId, amountCents: cents)
                                )
                            )
                        } else if categoryRaw == LocalResultCategory.coffee.rawValue,
                                  sqlite3_column_type(resStmt, 4) != SQLITE_NULL {
                            let cups = Int(sqlite3_column_int64(resStmt, 4))
                            guard cups > 0 else { continue }
                            coffeeTotalCups += cups
                            coffeeSources.append(
                                StageReviewSourceRecord(
                                    id: "manual-coffee-\(resId.uuidString)",
                                    entryId: entry.id,
                                    occurredDay: entry.occurredDay,
                                    timeText: entry.timeText,
                                    title: entry.rawText,
                                    valueText: "\(cups) 杯",
                                    subtitle: "来自记录咖啡 · \(entry.occurredDay.isoString)",
                                    visibility: entry.visibility,
                                    curation: entry.curation,
                                    kind: .manualCoffee(resultId: resId, cups: cups)
                                )
                            )
                        }
                    } else if step == SQLITE_DONE {
                        break
                    } else {
                        throw TimelineStoreError.storageUnavailable(lastErrorMessage())
                    }
                }
            }

            // Step 3: Query completed matters (`state = 'done'`) linked to included entries.
            var completedMatterSources: [StageReviewSourceRecord] = []
            if !includedById.isEmpty {
                let mattersSQL = """
                    SELECT m.id, m.source_local_result_id, m.source_entry_id, m.title, m.terminal_reason
                    FROM matters m
                    JOIN events e ON e.id = m.source_entry_id
                    JOIN event_versions v ON v.event_id = e.id AND v.version_number = e.current_version
                    WHERE m.state = 'done'
                      AND (
                        (v.date_precision = 'date_only' AND v.occurred_day >= ? AND v.occurred_day < ?)
                        OR
                        (v.date_precision = 'instant' AND v.occurred_at_ms >= ? AND v.occurred_at_ms < ?)
                      )
                    ORDER BY m.seq DESC;
                    """
                var matterStmt: OpaquePointer?
                guard sqlite3_prepare_v2(db, mattersSQL, -1, &matterStmt, nil) == SQLITE_OK, let matterStmt else {
                    throw TimelineStoreError.storageUnavailable(lastErrorMessage())
                }
                defer { sqlite3_finalize(matterStmt) }
                sqlite3_bind_text(matterStmt, 1, startISO, -1, sqliteTransient)
                sqlite3_bind_text(matterStmt, 2, endISO, -1, sqliteTransient)
                sqlite3_bind_int64(matterStmt, 3, coarseStartMs)
                sqlite3_bind_int64(matterStmt, 4, coarseEndMs)

                while true {
                    let step = sqlite3_step(matterStmt)
                    if step == SQLITE_ROW {
                        guard let matterIdStr = columnText(matterStmt, 0), let matterId = UUID(uuidString: matterIdStr),
                              let srcResStr = columnText(matterStmt, 1), let srcResId = UUID(uuidString: srcResStr),
                              let entryIdStr = columnText(matterStmt, 2), let entryId = UUID(uuidString: entryIdStr),
                              let entry = includedById[entryId],
                              let title = columnText(matterStmt, 3) else {
                            continue
                        }
                        let note = columnText(matterStmt, 4)
                        let subtitle = note.map { "已完成（\($0)）· \(entry.occurredDay.isoString)" }
                            ?? "已完成承诺 · \(entry.occurredDay.isoString)"
                        completedMatterSources.append(
                            StageReviewSourceRecord(
                                id: "matter-\(matterId.uuidString)",
                                entryId: entry.id,
                                occurredDay: entry.occurredDay,
                                timeText: entry.timeText,
                                title: title,
                                valueText: "已完成",
                                subtitle: subtitle,
                                visibility: entry.visibility,
                                curation: entry.curation,
                                kind: .completedMatter(
                                    matterId: matterId,
                                    sourceLocalResultId: srcResId,
                                    title: title
                                )
                            )
                        )
                    } else if step == SQLITE_DONE {
                        break
                    } else {
                        throw TimelineStoreError.storageUnavailable(lastErrorMessage())
                    }
                }
            }

            // Step 4: In `.personal` mode, include confirmed quick coffee logs in `[startDay, endDay)`.
            var recordedDaysSet = Set(includedEntries.map(\.occurredDay))
            var quickCoffeeDaySources: [StageReviewSourceRecord] = []

            if mode == .personal {
                let quickSQL = """
                    SELECT id, occurred_at_ms, original_tz_id, original_utc_offset_s, occurred_day, caffeine_mg
                    FROM quick_coffee_logs
                    WHERE state = 'confirmed' AND occurred_day >= ? AND occurred_day < ?
                    ORDER BY occurred_day DESC, occurred_at_ms DESC, seq DESC;
                    """
                var quickStmt: OpaquePointer?
                guard sqlite3_prepare_v2(db, quickSQL, -1, &quickStmt, nil) == SQLITE_OK, let quickStmt else {
                    throw TimelineStoreError.storageUnavailable(lastErrorMessage())
                }
                defer { sqlite3_finalize(quickStmt) }
                sqlite3_bind_text(quickStmt, 1, startISO, -1, sqliteTransient)
                sqlite3_bind_text(quickStmt, 2, endISO, -1, sqliteTransient)

                while true {
                    let step = sqlite3_step(quickStmt)
                    if step == SQLITE_ROW {
                        guard let idStr = columnText(quickStmt, 0), let logId = UUID(uuidString: idStr),
                              let tzId = columnText(quickStmt, 2),
                              let dayStr = columnText(quickStmt, 4),
                              let day = EventCalendarDay(isoString: dayStr),
                              range.contains(day) else {
                            continue
                        }
                        let tz = EventTimeZone(identifier: tzId, utcOffsetSeconds: Int(sqlite3_column_int64(quickStmt, 3)))
                        let date = Self.fromEpochMs(sqlite3_column_int64(quickStmt, 1))
                        let timeText = tz.format(date, pattern: "HH:mm")
                        let caffeineMg: Int? = sqlite3_column_type(quickStmt, 5) == SQLITE_NULL
                            ? nil
                            : Int(sqlite3_column_int64(quickStmt, 5))
                        let doseSuffix = caffeineMg.map { " · 剂量 \($0) 毫克" } ?? " · 剂量未知"

                        coffeeTotalCups += 1
                        recordedDaysSet.insert(day)
                        let record = StageReviewSourceRecord(
                            id: "quick-coffee-\(logId.uuidString)",
                            entryId: nil,
                            occurredDay: day,
                            timeText: timeText,
                            title: "快捷咖啡记录（一点记）",
                            valueText: "1 杯",
                            subtitle: "快捷记录 · \(day.isoString)\(doseSuffix)",
                            visibility: .privateOnly,
                            curation: .normal,
                            kind: .quickCoffee(logId: logId, cups: 1, caffeineMg: caffeineMg)
                        )
                        coffeeSources.append(record)
                        quickCoffeeDaySources.append(record)
                    } else if step == SQLITE_DONE {
                        break
                    } else {
                        throw TimelineStoreError.storageUnavailable(lastErrorMessage())
                    }
                }
            }

            // Sort sources deterministically (newest day first, then time/id).
            let sortSources: (StageReviewSourceRecord, StageReviewSourceRecord) -> Bool = { lhs, rhs in
                if lhs.occurredDay != rhs.occurredDay { return lhs.occurredDay > rhs.occurredDay }
                if lhs.timeText != rhs.timeText { return lhs.timeText > rhs.timeText }
                return lhs.id < rhs.id
            }
            spendSources.sort(by: sortSources)
            coffeeSources.sort(by: sortSources)
            completedMatterSources.sort(by: sortSources)

            var recordedDaySources: [StageReviewSourceRecord] = includedEntries.map { entry in
                StageReviewSourceRecord(
                    id: "entry-\(entry.id.uuidString)",
                    entryId: entry.id,
                    occurredDay: entry.occurredDay,
                    timeText: entry.timeText,
                    title: entry.rawText,
                    valueText: entry.occurredDay.isoString,
                    subtitle: "\(entry.visibility.displayTitle) · \(entry.curation.displayTitle)",
                    visibility: entry.visibility,
                    curation: entry.curation,
                    kind: .timelineEntry
                )
            }
            recordedDaySources.append(contentsOf: quickCoffeeDaySources)
            recordedDaySources.sort(by: sortSources)

            let featuredEntries: [StageReviewFeaturedEntry] = includedEntries
                .filter { $0.curation == .featured }
                .map { entry in
                    StageReviewFeaturedEntry(
                        entryId: entry.id,
                        occurredDay: entry.occurredDay,
                        timeText: entry.timeText,
                        rawText: entry.rawText,
                        visibility: entry.visibility
                    )
                }

            let metrics: [StageReviewMetric] = [
                StageReviewMetric(
                    kind: .spendCandidateTotal,
                    valueCents: spendSources.isEmpty ? nil : spendTotalCents,
                    sourceRecords: spendSources
                ),
                StageReviewMetric(
                    kind: .coffeeCups,
                    countValue: coffeeSources.isEmpty ? nil : coffeeTotalCups,
                    sourceRecords: coffeeSources
                ),
                StageReviewMetric(
                    kind: .completedCommitments,
                    countValue: completedMatterSources.isEmpty ? nil : completedMatterSources.count,
                    sourceRecords: completedMatterSources
                ),
                StageReviewMetric(
                    kind: .recordedDays,
                    countValue: recordedDaysSet.isEmpty ? nil : recordedDaysSet.count,
                    sourceRecords: recordedDaySources
                )
            ]

            return StageReviewSummary(
                preset: preset,
                range: range,
                mode: mode,
                metrics: metrics,
                featuredEntries: featuredEntries,
                includedEntryCount: includedEntries.count,
                excludedHiddenCount: excludedHiddenCount,
                excludedPrivateCount: excludedPrivateCount,
                includedEntryIdsByDay: includedEntryIdsByDay
            )
        }
    }

    /// Computes a ±16-hour UTC millisecond envelope around `[startDay, endDay)` so any valid IANA
    /// timezone offset (UTC-12 to UTC+14) is guaranteed to be included before exact local-day filtering.
    private static func coarseUtcBoundsMs(for range: StageReviewRange) -> (Int64, Int64) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let startComps = DateComponents(year: range.startDay.year, month: range.startDay.month, day: range.startDay.day)
        let endComps = DateComponents(year: range.endDay.year, month: range.endDay.month, day: range.endDay.day)
        let startUTC = calendar.date(from: startComps) ?? Date(timeIntervalSince1970: 0)
        let endUTC = calendar.date(from: endComps) ?? Date(timeIntervalSince1970: 0)
        let bufferMs: Int64 = 16 * 3600 * 1000
        return (toEpochMs(startUTC) - bufferMs, toEpochMs(endUTC) + bufferMs)
    }
}
