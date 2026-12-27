import XCTest
import SQLite3
import PersonalCore

private struct HistoryFixedClock: TimelineClock {
    let date: Date
    let timeZone: TimeZone

    func now() -> Date { date }
    func currentTimeZone() -> TimeZone { timeZone }
}

private func makeDate(
    _ year: Int,
    _ month: Int,
    _ day: Int,
    _ hour: Int,
    _ minute: Int,
    _ second: Int = 0,
    timeZone: TimeZone
) throws -> Date {
    var components = DateComponents()
    components.calendar = Calendar(identifier: .gregorian)
    components.timeZone = timeZone
    components.year = year
    components.month = month
    components.day = day
    components.hour = hour
    components.minute = minute
    components.second = second
    return try XCTUnwrap(components.date)
}

final class TimelineHistoryTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("personal-pa04-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    private func shanghaiClock() throws -> (clock: HistoryFixedClock, tz: TimeZone) {
        let tz = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let today = try makeDate(2026, 12, 26, 12, 34, timeZone: tz)
        return (HistoryFixedClock(date: today, timeZone: tz), tz)
    }

    // AC1: Today's backfill for yesterday 23:55 appears only under yesterday, never under the receive day.
    @MainActor
    func testAC1_BackfilledYesterday2355AppearsOnlyUnderYesterdayAndTodayStaysEmpty() throws {
        let (clock, tz) = try shanghaiClock()
        let yesterday2355 = try makeDate(2026, 12, 25, 23, 55, timeZone: tz)
        let storeURL = tempDir.appendingPathComponent("pa04-ac1-backfill.sqlite")
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let vm = TimelineViewModel(store: store, clock: clock)
        XCTAssertTrue(vm.loadEntries())
        XCTAssertEqual(vm.selectedDay, EventCalendarDay(year: 2026, month: 12, day: 26))

        vm.draftOccurrence = .instant(yesterday2355)
        vm.draftText = "昨天 23:55 补记的事情"
        let receipt = try XCTUnwrap(vm.submitDraft())
        let entry = receipt.entry

        XCTAssertEqual(entry.datePrecision, .instant)
        XCTAssertEqual(entry.occurredAt, yesterday2355)
        XCTAssertEqual(entry.receivedAt, clock.date)
        XCTAssertEqual(entry.originalTimeZoneId, "Asia/Shanghai")
        XCTAssertEqual(entry.eventDay, EventCalendarDay(year: 2026, month: 12, day: 25))
        XCTAssertEqual(vm.selectedDay, EventCalendarDay(year: 2026, month: 12, day: 25))
        XCTAssertEqual(vm.dayEntries.map(\.id), [entry.id])
        XCTAssertEqual(vm.count(for: EventCalendarDay(year: 2026, month: 12, day: 25)), 1)
        XCTAssertEqual(vm.count(for: EventCalendarDay(year: 2026, month: 12, day: 26)), 0)
        XCTAssertEqual(TimelinePresentation.timeText(for: entry), "23:55")

        // The receive day (today) must not show the backfilled record.
        vm.selectDay(EventCalendarDay(year: 2026, month: 12, day: 26))
        XCTAssertTrue(vm.dayEntries.isEmpty)
        XCTAssertEqual(vm.count(for: EventCalendarDay(year: 2026, month: 12, day: 26)), 0)

        // Restart keeps the record only under yesterday.
        let restartedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let restarted = TimelineViewModel(store: restartedStore, clock: clock)
        XCTAssertTrue(restarted.loadEntries())
        XCTAssertEqual(restarted.count(for: EventCalendarDay(year: 2026, month: 12, day: 26)), 0)
        restarted.selectDay(EventCalendarDay(year: 2026, month: 12, day: 25))
        XCTAssertEqual(restarted.dayEntries.map(\.id), [entry.id])
        XCTAssertEqual(restarted.dayEntries.first?.rawText, "昨天 23:55 补记的事情")
    }

    // AC1: Pure-date entries never display a fabricated 00:00; undated entries are listed separately.
    @MainActor
    func testAC1_PureDateNeverShowsFabricatedMidnightAndUndatedIsListedSeparately() throws {
        let (clock, _) = try shanghaiClock()
        let storeURL = tempDir.appendingPathComponent("pa04-ac1-precision.sqlite")
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let vm = TimelineViewModel(store: store, clock: clock)
        XCTAssertTrue(vm.loadEntries())

        vm.draftOccurrence = .dateOnly(EventCalendarDay(year: 2026, month: 12, day: 20))
        vm.draftText = "纯日期：去看展"
        let dateOnlyEntry = try XCTUnwrap(vm.submitDraft()).entry
        XCTAssertEqual(dateOnlyEntry.datePrecision, .dateOnly)
        XCTAssertEqual(dateOnlyEntry.eventDay, EventCalendarDay(year: 2026, month: 12, day: 20))
        XCTAssertEqual(TimelinePresentation.fullOccurredText(for: dateOnlyEntry), "2026-12-20")
        XCTAssertFalse(TimelinePresentation.fullOccurredText(for: dateOnlyEntry).contains("00:00"))
        XCTAssertEqual(TimelinePresentation.timeText(for: dateOnlyEntry), "仅日期")

        vm.draftOccurrence = .undated
        vm.draftText = "无日期：想起一件事"
        let undatedEntry = try XCTUnwrap(vm.submitDraft()).entry
        XCTAssertEqual(undatedEntry.datePrecision, .undated)
        XCTAssertNil(undatedEntry.eventDay)
        XCTAssertEqual(TimelinePresentation.fullOccurredText(for: undatedEntry), "无日期")
        XCTAssertEqual(TimelinePresentation.timeText(for: undatedEntry), "无日期")
        XCTAssertEqual(vm.undatedEntriesForDisplay.map(\.id), [undatedEntry.id])
        XCTAssertEqual(vm.dayCounts.values.reduce(0, +), 1, "Undated records must not be counted into any calendar day")
        XCTAssertEqual(vm.count(for: EventCalendarDay(year: 2026, month: 12, day: 20)), 1)

        let restartedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let restarted = TimelineViewModel(store: restartedStore, clock: clock)
        XCTAssertTrue(restarted.loadEntries())
        XCTAssertEqual(restarted.undatedEntriesForDisplay.map(\.id), [undatedEntry.id])
        restarted.selectDay(EventCalendarDay(year: 2026, month: 12, day: 20))
        let restoredDateOnly = try XCTUnwrap(restarted.dayEntries.first)
        XCTAssertEqual(restoredDateOnly.datePrecision, .dateOnly)
        XCTAssertEqual(TimelinePresentation.fullOccurredText(for: restoredDateOnly), "2026-12-20")
        XCTAssertFalse(TimelinePresentation.fullOccurredText(for: restoredDateOnly).contains(":"))
    }

    // AC2: Changing the event day updates calendar counts, creates a version without a second event,
    // points undo back to the original version, and restart keeps the original raw text.
    @MainActor
    func testAC2_CorrectDateUpdatesCalendarCountsCreatesVersionAndUndoRestoresWithoutSecondEvent() throws {
        let (clock, tz) = try shanghaiClock()
        let yesterday2355 = try makeDate(2026, 12, 25, 23, 55, timeZone: tz)
        let today0930 = try makeDate(2026, 12, 26, 9, 30, timeZone: tz)
        let day25 = EventCalendarDay(year: 2026, month: 12, day: 25)
        let day26 = EventCalendarDay(year: 2026, month: 12, day: 26)
        let day28 = EventCalendarDay(year: 2026, month: 12, day: 28)
        let storeURL = tempDir.appendingPathComponent("pa04-ac2-correct.sqlite")
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let vm = TimelineViewModel(store: store, clock: clock)
        XCTAssertTrue(vm.loadEntries())

        vm.draftOccurrence = .instant(yesterday2355)
        vm.draftText = "补记：昨天 23:55 的晚饭"
        let original = try XCTUnwrap(vm.submitDraft()).entry
        XCTAssertEqual(vm.count(for: day25), 1)
        XCTAssertEqual(vm.count(for: day26), 0)

        // Correct to today: calendar counts follow, original raw text stays untouched, version increments.
        XCTAssertTrue(vm.correctEntryDate(id: original.id, occurrence: .instant(today0930)))
        var updated = try XCTUnwrap(vm.entry(id: original.id))
        XCTAssertEqual(updated.id, original.id)
        XCTAssertEqual(updated.currentVersionNumber, 2)
        XCTAssertEqual(updated.latestVersionNumber, 2)
        XCTAssertEqual(updated.occurredAt, today0930)
        XCTAssertEqual(updated.rawText, "补记：昨天 23:55 的晚饭")
        XCTAssertEqual(updated.originalOccurrence, .instant(yesterday2355))
        XCTAssertEqual(updated.originalTimeZoneId, "Asia/Shanghai")
        XCTAssertEqual(vm.entries.count, 1)
        XCTAssertEqual(vm.count(for: day25), 0)
        XCTAssertEqual(vm.count(for: day26), 1)
        XCTAssertEqual(vm.selectedDay, day25, "Correction must not move the user's selected day")

        // Corrected state persists across restart with the original raw text.
        do {
            let restartedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
            let restartedEntry = try XCTUnwrap(restartedStore.fetchEntry(id: original.id))
            XCTAssertEqual(restartedEntry.currentVersionNumber, 2)
            XCTAssertEqual(restartedEntry.occurredAt, today0930)
            XCTAssertEqual(restartedEntry.rawText, original.rawText)
            XCTAssertEqual(try restartedStore.fetchEntries().count, 1, "A correction must not create a second event")
        }

        // A second correction to a pure date creates version 3 and moves the calendar count again.
        XCTAssertTrue(vm.correctEntryDate(id: original.id, occurrence: .dateOnly(day28)))
        updated = try XCTUnwrap(vm.entry(id: original.id))
        XCTAssertEqual(updated.currentVersionNumber, 3)
        XCTAssertEqual(updated.datePrecision, .dateOnly)
        XCTAssertEqual(updated.eventDay, day28)
        XCTAssertEqual(vm.count(for: day26), 0)
        XCTAssertEqual(vm.count(for: day28), 1)
        XCTAssertEqual(TimelinePresentation.fullOccurredText(for: updated), "2026-12-28")

        // Undo on a fresh store points back to the original version without adding an event.
        let undoStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let undoneOnFreshStore = try undoStore.undoCorrection(id: original.id)
        XCTAssertEqual(undoneOnFreshStore.currentVersionNumber, 1)
        XCTAssertEqual(undoneOnFreshStore.latestVersionNumber, 3)
        XCTAssertEqual(undoneOnFreshStore.occurrence, .instant(yesterday2355))
        XCTAssertEqual(undoneOnFreshStore.rawText, original.rawText)
        XCTAssertEqual(try undoStore.fetchEntries().count, 1)

        // View-model undo restores counts too.
        XCTAssertTrue(vm.undoCorrection(id: original.id))
        XCTAssertEqual(vm.count(for: day25), 1)
        XCTAssertEqual(vm.count(for: day26), 0)
        XCTAssertEqual(vm.count(for: day28), 0)
        let undoneEntry = try XCTUnwrap(vm.entry(id: original.id))
        XCTAssertEqual(undoneEntry.currentVersionNumber, 1)
        XCTAssertEqual(undoneEntry.latestVersionNumber, 3)

        // Restart after undo: detail still shows the original raw text and original occurrence.
        let finalStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let finalEntry = try XCTUnwrap(finalStore.fetchEntry(id: original.id))
        XCTAssertEqual(finalEntry.rawText, original.rawText)
        XCTAssertEqual(finalEntry.occurrence, .instant(yesterday2355))
        XCTAssertEqual(finalEntry.currentVersionNumber, 1)
        XCTAssertEqual(try finalStore.fetchEntries().count, 1)
    }

    // AC3: Records saved in the same second keep a stable order across reloads and restarts.
    @MainActor
    func testAC3_SameSecondRecordsKeepStableOrderByPersistentIDAcrossRestarts() throws {
        let (clock, _) = try shanghaiClock()
        let storeURL = tempDir.appendingPathComponent("pa04-ac3-order.sqlite")
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let vm = TimelineViewModel(store: store, clock: clock)
        XCTAssertTrue(vm.loadEntries())

        vm.draftText = "同秒记录一"
        let first = try XCTUnwrap(vm.submitDraft()).entry
        vm.draftText = "同秒记录二"
        let second = try XCTUnwrap(vm.submitDraft()).entry
        vm.draftText = "同秒记录三"
        let third = try XCTUnwrap(vm.submitDraft()).entry
        XCTAssertEqual(first.occurredAt, second.occurredAt)
        XCTAssertEqual(second.occurredAt, third.occurredAt)

        let expected = [first, second, third]
            .sorted { $0.id.uuidString < $1.id.uuidString }
            .map(\.id)
        XCTAssertEqual(vm.dayEntries.map(\.id), expected)
        XCTAssertEqual(TimelineOrdering.sorted([third, first, second]).map(\.id), expected)
        XCTAssertEqual(try store.fetchEntries().map(\.id), expected)

        let restartedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let restarted = TimelineViewModel(store: restartedStore, clock: clock)
        XCTAssertTrue(restarted.loadEntries())
        XCTAssertEqual(restarted.dayEntries.map(\.id), expected)
        XCTAssertEqual(try restartedStore.fetchEntries().map(\.id), expected)
    }

    // AC3: An empty day is selectable, shows no entries, and the user can return to another day.
    @MainActor
    func testAC3_EmptyDayIsSelectableAndReturnableAndCalendarMonthsComputeDays() throws {
        let (clock, _) = try shanghaiClock()
        let storeURL = tempDir.appendingPathComponent("pa04-ac3-empty.sqlite")
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let vm = TimelineViewModel(store: store, clock: clock)
        XCTAssertTrue(vm.loadEntries())

        let emptyDay = EventCalendarDay(year: 2026, month: 12, day: 18)
        vm.selectDay(emptyDay)
        XCTAssertEqual(vm.selectedDay, emptyDay)
        XCTAssertTrue(vm.dayEntries.isEmpty)
        XCTAssertEqual(vm.count(for: emptyDay), 0)

        // Calendar navigation across month and year boundaries.
        vm.shiftVisibleMonth(by: 1)
        XCTAssertEqual(vm.visibleMonth, EventMonth(year: 2027, month: 1))
        XCTAssertEqual(vm.visibleMonth.days.count, 31)
        XCTAssertEqual(vm.visibleMonth.days.first?.isoString, "2027-01-01")
        XCTAssertEqual(vm.visibleMonth.days.last?.isoString, "2027-01-31")
        vm.shiftVisibleMonth(by: -2)
        XCTAssertEqual(vm.visibleMonth, EventMonth(year: 2026, month: 11))
        XCTAssertEqual(vm.visibleMonth.days.count, 30)
        XCTAssertEqual(EventMonth(year: 2028, month: 2).days.count, 29)
        XCTAssertEqual(EventMonth(year: 2026, month: 2).days.count, 28)
        XCTAssertEqual(EventCalendarDay(year: 2026, month: 12, day: 26).weekdayMondayFirst, 6)

        // Returning to today restores the default day and month.
        vm.goToToday()
        XCTAssertEqual(vm.selectedDay, EventCalendarDay(year: 2026, month: 12, day: 26))
        XCTAssertEqual(vm.visibleMonth, EventMonth(year: 2026, month: 12))

        vm.draftText = "今天的记录"
        let saved = try XCTUnwrap(vm.submitDraft()).entry
        let tomorrow = EventCalendarDay(year: 2026, month: 12, day: 27)
        vm.selectDay(tomorrow)
        XCTAssertTrue(vm.dayEntries.isEmpty)
        vm.selectDay(EventCalendarDay(year: 2026, month: 12, day: 26))
        XCTAssertEqual(vm.dayEntries.map(\.id), [saved.id])
    }

    // Filters: only implemented filters exist and each matches its documented behavior.
    @MainActor
    func testFilter_OnlyImplementedFiltersShownAndEachMatchesItsBehavior() throws {
        XCTAssertEqual(TimelineFilter.allCases.map(\.title), ["全部", "含时间", "仅日期", "已修正"])
        let (clock, tz) = try shanghaiClock()
        let day26 = EventCalendarDay(year: 2026, month: 12, day: 26)
        let storeURL = tempDir.appendingPathComponent("pa04-filters.sqlite")
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let vm = TimelineViewModel(store: store, clock: clock)
        XCTAssertTrue(vm.loadEntries())

        vm.draftOccurrence = .instant(try makeDate(2026, 12, 26, 10, 0, timeZone: tz))
        vm.draftText = "定时记录"
        let timed = try XCTUnwrap(vm.submitDraft()).entry
        vm.draftOccurrence = .instant(try makeDate(2026, 12, 26, 8, 0, timeZone: tz))
        vm.draftText = "会被修正的记录"
        let toCorrect = try XCTUnwrap(vm.submitDraft()).entry
        vm.draftOccurrence = .dateOnly(day26)
        vm.draftText = "纯日期记录"
        let dateOnly = try XCTUnwrap(vm.submitDraft()).entry
        vm.draftOccurrence = .undated
        vm.draftText = "无日期记录"
        let undated = try XCTUnwrap(vm.submitDraft()).entry

        XCTAssertTrue(vm.correctEntryDate(id: toCorrect.id, occurrence: .instant(try makeDate(2026, 12, 26, 9, 0, timeZone: tz))))

        vm.selectDay(day26)
        vm.selectFilter(.all)
        XCTAssertEqual(Set(vm.dayEntries.map(\.id)), Set([timed.id, toCorrect.id, dateOnly.id]))
        XCTAssertEqual(vm.undatedEntriesForDisplay.map(\.id), [undated.id])

        vm.selectFilter(.timed)
        XCTAssertEqual(Set(vm.dayEntries.map(\.id)), Set([timed.id, toCorrect.id]))
        XCTAssertTrue(vm.undatedEntriesForDisplay.isEmpty)

        vm.selectFilter(.dateOnly)
        XCTAssertEqual(vm.dayEntries.map(\.id), [dateOnly.id])
        XCTAssertTrue(vm.undatedEntriesForDisplay.isEmpty)

        vm.selectFilter(.corrected)
        XCTAssertEqual(vm.dayEntries.map(\.id), [toCorrect.id])
        XCTAssertTrue(vm.undatedEntriesForDisplay.isEmpty)
    }

    // Selection, filter, and expanded state survive corrections, reloads, and detail round trips.
    @MainActor
    func testSelectionFilterAndExpandedStateSurviveCorrectionReloadAndDetailRoundTrip() throws {
        let (clock, tz) = try shanghaiClock()
        let day25 = EventCalendarDay(year: 2026, month: 12, day: 25)
        let day26 = EventCalendarDay(year: 2026, month: 12, day: 26)
        let storeURL = tempDir.appendingPathComponent("pa04-preserve.sqlite")
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let vm = TimelineViewModel(store: store, clock: clock)
        XCTAssertTrue(vm.loadEntries())

        vm.draftOccurrence = .instant(try makeDate(2026, 12, 25, 23, 55, timeZone: tz))
        vm.draftText = "昨天的记录"
        let yesterdayEntry = try XCTUnwrap(vm.submitDraft()).entry
        vm.draftOccurrence = .instant(try makeDate(2026, 12, 26, 10, 0, timeZone: tz))
        vm.draftText = "今天的记录"
        let todayEntry = try XCTUnwrap(vm.submitDraft()).entry

        vm.selectDay(day26)
        vm.selectFilter(.timed)
        vm.toggleExpanded(todayEntry.id)
        XCTAssertTrue(vm.isExpanded(todayEntry.id))

        // Correcting another day's entry keeps the current selection, filter, and expansion.
        XCTAssertTrue(vm.correctEntryDate(id: yesterdayEntry.id, occurrence: .instant(try makeDate(2026, 12, 27, 8, 0, timeZone: tz))))
        XCTAssertEqual(vm.selectedDay, day26)
        XCTAssertEqual(vm.selectedFilter, .timed)
        XCTAssertTrue(vm.isExpanded(todayEntry.id))

        // Reloading and month browsing preserve the same user position.
        XCTAssertTrue(vm.loadEntries())
        XCTAssertEqual(vm.selectedDay, day26)
        XCTAssertEqual(vm.selectedFilter, .timed)
        XCTAssertTrue(vm.isExpanded(todayEntry.id))
        XCTAssertEqual(vm.dayEntries.map(\.id), [todayEntry.id])
        vm.shiftVisibleMonth(by: 1)
        XCTAssertEqual(vm.selectedDay, day26)
        XCTAssertEqual(vm.selectedFilter, .timed)
        vm.selectDay(day25)
        XCTAssertEqual(vm.selectedFilter, .timed)
        XCTAssertEqual(vm.visibleMonth, EventMonth(year: 2026, month: 12))
    }

    // Migration: a database created by the PA-01/PA-03 schema opens safely, keeps old records and
    // PA-03 read-only sources, and supports new corrections and undo after migration.
    func testMigration_LegacyPA01AndPA03DatabaseMigratesSafelyAndSupportsCorrections() throws {
        let tz = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let occurred = try makeDate(2026, 12, 26, 12, 34, timeZone: tz)
        let occurredMs = Int64((occurred.timeIntervalSince1970 * 1000.0).rounded())
        let storeURL = tempDir.appendingPathComponent("pa04-legacy.sqlite")
        let eventId = UUID().uuidString
        let captureId = UUID().uuidString
        let receiptId = UUID().uuidString

        // Build a legacy database with exactly the pre-PA-04 (PA-01 + PA-03) schema and synthetic rows.
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(storeURL.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil), SQLITE_OK)
        let legacySQL = """
            PRAGMA journal_mode = WAL;
            CREATE TABLE captures (
                id TEXT PRIMARY KEY NOT NULL,
                request_id TEXT NOT NULL UNIQUE,
                raw_text TEXT NOT NULL,
                occurred_at_ms INTEGER NOT NULL,
                original_tz_id TEXT NOT NULL,
                original_utc_offset_s INTEGER NOT NULL,
                received_at_ms INTEGER NOT NULL
            );
            CREATE TABLE events (
                id TEXT PRIMARY KEY NOT NULL,
                capture_id TEXT NOT NULL REFERENCES captures(id),
                summary TEXT NOT NULL,
                occurred_at_ms INTEGER NOT NULL,
                original_tz_id TEXT NOT NULL,
                original_utc_offset_s INTEGER NOT NULL,
                received_at_ms INTEGER NOT NULL,
                seq INTEGER NOT NULL
            );
            CREATE TABLE receipts (
                id TEXT PRIMARY KEY NOT NULL,
                capture_id TEXT NOT NULL REFERENCES captures(id),
                event_id TEXT NOT NULL REFERENCES events(id),
                request_id TEXT NOT NULL,
                status TEXT NOT NULL,
                saved_at_ms INTEGER NOT NULL
            );
            CREATE TABLE space_sources (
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
            CREATE TABLE space_entries (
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
            CREATE TABLE space_search_index (
                source_id TEXT NOT NULL,
                entry_id TEXT NOT NULL,
                haystack TEXT NOT NULL,
                PRIMARY KEY (source_id, entry_id)
            );
            INSERT INTO captures (id, request_id, raw_text, occurred_at_ms, original_tz_id, original_utc_offset_s, received_at_ms)
                VALUES ('\(captureId)', 'legacy-req-1', '旧版本保存的午饭', \(occurredMs), 'Asia/Shanghai', 28800, \(occurredMs));
            INSERT INTO events (id, capture_id, summary, occurred_at_ms, original_tz_id, original_utc_offset_s, received_at_ms, seq)
                VALUES ('\(eventId)', '\(captureId)', '旧版本保存的午饭', \(occurredMs), 'Asia/Shanghai', 28800, \(occurredMs), 1);
            INSERT INTO receipts (id, capture_id, event_id, request_id, status, saved_at_ms)
                VALUES ('\(receiptId)', '\(captureId)', '\(eventId)', 'legacy-req-1', 'saved_locally', \(occurredMs));
            INSERT INTO space_sources (id, source_instance, space_id, space_name, observed_at_text, observed_at_ms, scope_id, categories_json, content_fingerprint, entry_count, is_stale, stale_reason, imported_at_ms)
                VALUES ('legacy-source', 'legacy-spaces/0.8.0', 's1', '旧空间', '2026-12-26T04:34:00Z', \(occurredMs), 'legacy-scope', '[]', 'fp-legacy', 1, 0, NULL, \(occurredMs));
            INSERT INTO space_entries (source_id, entry_id, category_key, category_name, title, status, phase, values_json, fingerprint, observed_at_text, seq)
                VALUES ('legacy-source', 'e1', 'expense', '支出', '旧来源午饭', '已核', 'done', '{"amount":268}', 'fp-e1', '2026-12-26T04:34:00Z', 0);
            INSERT INTO space_search_index (source_id, entry_id, haystack)
                VALUES ('legacy-source', 'e1', '旧来源午饭 expense amount 268');
            """
        var errorMessage: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, legacySQL, nil, nil, &errorMessage)
        if rc != SQLITE_OK, let errorMessage {
            XCTFail("Legacy fixture setup failed: \(String(cString: errorMessage))")
        }
        if let errorMessage { sqlite3_free(errorMessage) }
        sqlite3_close(db)

        let clock = HistoryFixedClock(date: occurred, timeZone: tz)
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let entries = try store.fetchEntries()
        XCTAssertEqual(entries.count, 1)
        let migrated = try XCTUnwrap(entries.first)
        XCTAssertEqual(migrated.id.uuidString, eventId)
        XCTAssertEqual(migrated.rawText, "旧版本保存的午饭")
        XCTAssertEqual(migrated.datePrecision, .instant)
        XCTAssertEqual(migrated.occurredAt, occurred)
        XCTAssertEqual(migrated.receivedAt, occurred)
        XCTAssertEqual(migrated.originalTimeZoneId, "Asia/Shanghai")
        XCTAssertEqual(migrated.originalUtcOffsetSeconds, 8 * 3600)
        XCTAssertEqual(migrated.currentVersionNumber, 1)
        XCTAssertEqual(migrated.latestVersionNumber, 1)
        XCTAssertEqual(migrated.receiptStatus, .savedLocally)

        // PA-03 read-only sources remain readable after migration.
        let sources = try store.fetchSources()
        XCTAssertEqual(sources.count, 1)
        XCTAssertEqual(sources.first?.id, "legacy-source")
        XCTAssertEqual(try store.fetchEntries(sourceId: "legacy-source").map(\.id), ["e1"])
        XCTAssertEqual(try store.searchSourceEntries(query: "旧来源午饭").count, 1)

        // New corrections and undo work on the migrated event and survive restart.
        let corrected = try store.correctEntryDate(id: migrated.id, occurrence: .instant(try makeDate(2026, 12, 27, 9, 0, timeZone: tz)))
        XCTAssertEqual(corrected.currentVersionNumber, 2)
        XCTAssertEqual(corrected.rawText, "旧版本保存的午饭")
        let undone = try store.undoCorrection(id: migrated.id)
        XCTAssertEqual(undone.currentVersionNumber, 1)
        XCTAssertEqual(undone.occurrence, .instant(occurred))

        let restarted = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        XCTAssertEqual(try restarted.fetchEntries().first?.rawText, "旧版本保存的午饭")
        XCTAssertEqual(try restarted.fetchSources().count, 1)
        XCTAssertEqual(try restarted.fetchEntry(id: migrated.id)?.currentVersionNumber, 1)
    }

    // Free-exploration counterexample: a different time zone, month/year boundaries, leap day,
    // pure dates, undated input, repeated corrections, and a device time zone change on reopen.
    @MainActor
    func testFreeExploration_DifferentTimeZoneMonthBoundaryMultiCorrectionUndatedLeapDayAndReopen() throws {
        let ny = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let nyClockDate = try makeDate(2026, 12, 31, 23, 30, timeZone: ny)
        let storeURL = tempDir.appendingPathComponent("pa04-explore.sqlite")
        let dayNov30 = EventCalendarDay(year: 2026, month: 11, day: 30)
        let dayJan1 = EventCalendarDay(year: 2027, month: 1, day: 1)
        let dayDec1 = EventCalendarDay(year: 2026, month: 12, day: 1)
        let dayDec2 = EventCalendarDay(year: 2026, month: 12, day: 2)
        let leapDay = EventCalendarDay(year: 2028, month: 2, day: 29)

        do {
            let clock = HistoryFixedClock(date: nyClockDate, timeZone: ny)
            let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
            let vm = TimelineViewModel(store: store, clock: clock)
            XCTAssertTrue(vm.loadEntries())

            vm.draftOccurrence = .instant(try makeDate(2026, 11, 30, 23, 55, timeZone: ny))
            vm.draftText = "纽约月底深夜记录"
            let a = try XCTUnwrap(vm.submitDraft()).entry
            vm.draftOccurrence = .dateOnly(dayDec1)
            vm.draftText = "纯日期 12 月 1 日"
            let b = try XCTUnwrap(vm.submitDraft()).entry
            vm.draftOccurrence = .dateOnly(leapDay)
            vm.draftText = "闰日纯日期"
            let c = try XCTUnwrap(vm.submitDraft()).entry
            vm.draftOccurrence = .undated
            vm.draftText = "没有日期的纪念"
            let d = try XCTUnwrap(vm.submitDraft()).entry

            XCTAssertEqual(a.eventDay, dayNov30)
            XCTAssertEqual(b.eventDay, dayDec1)
            XCTAssertEqual(c.eventDay, leapDay)
            XCTAssertNil(d.eventDay)
            XCTAssertEqual(a.originalTimeZoneId, "America/New_York")
            XCTAssertEqual(vm.count(for: dayNov30), 1)
            XCTAssertEqual(vm.count(for: dayDec1), 1)
            XCTAssertEqual(TimelinePresentation.fullOccurredText(for: c), "2028-02-29")

            // Correct across the year boundary while preserving the original New York time zone.
            let newYears = try makeDate(2027, 1, 1, 0, 5, timeZone: ny)
            XCTAssertTrue(vm.correctEntryDate(id: a.id, occurrence: .instant(newYears)))
            var updatedA = try XCTUnwrap(vm.entry(id: a.id))
            XCTAssertEqual(updatedA.eventDay, dayJan1)
            XCTAssertEqual(updatedA.originalTimeZoneId, "America/New_York")
            XCTAssertEqual(vm.count(for: dayNov30), 0)
            XCTAssertEqual(vm.count(for: dayJan1), 1)
            XCTAssertEqual(TimelinePresentation.timeText(for: updatedA), "00:05")

            // Undo restores the original day; correcting again to a pure date makes version 3.
            XCTAssertTrue(vm.undoCorrection(id: a.id))
            updatedA = try XCTUnwrap(vm.entry(id: a.id))
            XCTAssertEqual(updatedA.occurrence, .instant(try makeDate(2026, 11, 30, 23, 55, timeZone: ny)))
            XCTAssertTrue(vm.correctEntryDate(id: a.id, occurrence: .dateOnly(dayDec2)))
            updatedA = try XCTUnwrap(vm.entry(id: a.id))
            XCTAssertEqual(updatedA.currentVersionNumber, 3)
            XCTAssertEqual(TimelinePresentation.timeText(for: updatedA), "仅日期")
            XCTAssertEqual(TimelinePresentation.fullOccurredText(for: updatedA), "2026-12-02")
            XCTAssertEqual(vm.count(for: dayDec2), 1)
        }

        // Reopen the same archive in a different device time zone: original day grouping is preserved.
        let shanghai = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let reopenedClock = HistoryFixedClock(date: try makeDate(2027, 1, 2, 8, 0, timeZone: shanghai), timeZone: shanghai)
        let reopenedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: reopenedClock)
        let reopened = TimelineViewModel(store: reopenedStore, clock: reopenedClock)
        XCTAssertTrue(reopened.loadEntries())
        XCTAssertEqual(reopened.count(for: dayDec2), 1)
        XCTAssertEqual(reopened.count(for: dayDec1), 1)
        XCTAssertEqual(reopened.count(for: leapDay), 1)
        XCTAssertEqual(reopened.undatedEntriesForDisplay.count, 1)
        reopened.selectDay(dayDec2)
        let reopenedEntry = try XCTUnwrap(reopened.dayEntries.first)
        XCTAssertEqual(reopenedEntry.originalTimeZoneId, "America/New_York")
        XCTAssertEqual(reopenedEntry.currentVersionNumber, 3)
        XCTAssertEqual(TimelinePresentation.timeText(for: reopenedEntry), "仅日期")
    }
}
