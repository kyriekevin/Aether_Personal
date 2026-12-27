import XCTest
import SQLite3
import Observation
import PersonalCore

private final class QuickCoffeeTestClock: TimelineClock, @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date
    private var timeZone: TimeZone

    init(date: Date, timeZone: TimeZone) {
        self.current = date
        self.timeZone = timeZone
    }

    func now() -> Date {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    func currentTimeZone() -> TimeZone {
        lock.lock()
        defer { lock.unlock() }
        return timeZone
    }

    func set(date: Date, timeZone: TimeZone? = nil) {
        lock.lock()
        defer { lock.unlock() }
        self.current = date
        if let timeZone {
            self.timeZone = timeZone
        }
    }
}

private func quickCoffeeDate(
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

private final class QuickCoffeeObservationProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    func increment() {
        lock.lock()
        value += 1
        lock.unlock()
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

/// Store decorator that forwards to a real SQLite store and fails the next configured
/// `fetchQuickCoffeeLogs` calls, simulating a tap commit that succeeded followed by a failed refresh.
private final class QuickCoffeePostCommitRefreshFailingStore: QuickCoffeeStore, @unchecked Sendable {
    private let underlying: SQLiteTimelineStore
    private let lock = NSLock()
    private var remainingRefreshFailures: Int

    init(underlying: SQLiteTimelineStore, refreshFailures: Int = 0) {
        self.underlying = underlying
        self.remainingRefreshFailures = refreshFailures
    }

    func armRefreshFailures(_ count: Int) {
        lock.lock()
        remainingRefreshFailures = count
        lock.unlock()
    }

    private func consumeRefreshFailure() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard remainingRefreshFailures > 0 else { return false }
        remainingRefreshFailures -= 1
        return true
    }

    func recordQuickCoffee(requestId: String, caffeineMg: Int?) throws -> QuickCoffeeRecordReceipt {
        try underlying.recordQuickCoffee(requestId: requestId, caffeineMg: caffeineMg)
    }

    func undoQuickCoffee(id: UUID) throws -> QuickCoffeeLog {
        try underlying.undoQuickCoffee(id: id)
    }

    func fetchQuickCoffeeLogs() throws -> [QuickCoffeeLog] {
        if consumeRefreshFailure() {
            throw TimelineStoreError.storageUnavailable("Simulated post-commit quick coffee refresh failure")
        }
        return try underlying.fetchQuickCoffeeLogs()
    }
}

final class QuickCoffeeTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("personal-pa06-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    private func makeStoreURL(_ name: String = "personal.sqlite") -> URL {
        tempDir.appendingPathComponent(name)
    }

    /// First behavior: two independent taps are two gestures even though both record the same
    /// "coffee" action; replaying the same request id stays one.
    @MainActor
    func testTwoIndependentTapsEachCountAndReplayOfSameRequestStaysOne() throws {
        let tz = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let base = try quickCoffeeDate(2026, 12, 26, 12, 34, timeZone: tz)
        let clock = QuickCoffeeTestClock(date: base, timeZone: tz)
        let store = try SQLiteTimelineStore(storageURL: makeStoreURL(), clock: clock)
        let viewModel = QuickCoffeeViewModel(store: store, clock: clock)

        let first = viewModel.recordTap()
        XCTAssertNotNil(first)
        let second = viewModel.recordTap()
        XCTAssertNotNil(second)

        let logs = try store.fetchQuickCoffeeLogs()
        XCTAssertEqual(logs.count, 2, "Two independent taps with the same coffee text must each count")
        guard logs.count == 2 else { return }
        XCTAssertNotEqual(logs[0].id, logs[1].id)
        XCTAssertEqual(
            QuickCoffeeSummary.snapshot(on: viewModel.today, logs: logs, entries: [], localResults: []).totalCups,
            2
        )

        // Replaying the same operation request id is idempotent and stays at two cups.
        let firstRequestId = try XCTUnwrap(first?.log.requestId)
        let replay = try store.recordQuickCoffee(requestId: firstRequestId, caffeineMg: nil)
        XCTAssertTrue(replay.wasDeduplicated)
        XCTAssertEqual(replay.log.id, first?.log.id)
        XCTAssertEqual(try store.fetchQuickCoffeeLogs().count, 2)
    }

    /// AC1: offline isolated store, one tap records today's first cup, dose is shown as unknown
    /// (never invented), detail is readable, and a cold restart reads back the same cup.
    @MainActor
    func testAC1_SingleTapShowsTodayOneCupUnknownDoseAndSurvivesRestart() throws {
        let tz = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let base = try quickCoffeeDate(2026, 12, 26, 12, 34, timeZone: tz)
        let clock = QuickCoffeeTestClock(date: base, timeZone: tz)
        let storeURL = makeStoreURL("ac1.sqlite")
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let viewModel = QuickCoffeeViewModel(store: store, clock: clock)
        XCTAssertTrue(viewModel.loadLogs())

        let today = EventCalendarDay(year: 2026, month: 12, day: 26)
        XCTAssertEqual(viewModel.today, today)
        XCTAssertEqual(
            QuickCoffeeSummary.snapshot(on: today, logs: viewModel.logs, entries: [], localResults: []).totalCups,
            0
        )

        let receipt = try XCTUnwrap(viewModel.recordTap())
        XCTAssertFalse(receipt.wasDeduplicated)
        XCTAssertEqual(receipt.log.state, .confirmed)
        XCTAssertEqual(receipt.log.occurredDay, today)
        XCTAssertEqual(receipt.log.occurredAt, base)
        XCTAssertEqual(receipt.log.caffeineMg, nil, "A plain tap must never invent a dose")
        XCTAssertEqual(receipt.log.doseText, "未知")

        let logsAfterTap = try store.fetchQuickCoffeeLogs()
        XCTAssertEqual(logsAfterTap.count, 1)
        XCTAssertEqual(
            QuickCoffeeSummary.snapshot(on: today, logs: logsAfterTap, entries: [], localResults: []).totalCups,
            1
        )
        XCTAssertEqual(
            QuickCoffeeSummary.snapshot(on: today, logs: logsAfterTap, entries: [], localResults: []).doseSummaryText,
            "剂量未知"
        )
        let details = QuickCoffeeSummary.snapshot(on: today, logs: logsAfterTap, entries: [], localResults: []).detailItems
        XCTAssertEqual(details.count, 1)
        XCTAssertEqual(details.first?.source, .quickTap)
        XCTAssertEqual(details.first?.cups, 1)
        XCTAssertEqual(details.first?.doseText, "未知")
        XCTAssertEqual(details.first?.summaryText, "一点记 12:34 · 1 杯 · 剂量 未知")

        // Cold restart: reopen the same archive on disk with a fresh store and view model.
        let restartedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let restartedLogs = try restartedStore.fetchQuickCoffeeLogs()
        XCTAssertEqual(restartedLogs.count, 1)
        XCTAssertEqual(restartedLogs.first?.id, receipt.log.id)
        XCTAssertEqual(restartedLogs.first?.requestId, receipt.log.requestId)
        XCTAssertEqual(restartedLogs.first?.occurredDay, today)
        XCTAssertEqual(restartedLogs.first?.caffeineMg, nil)
        XCTAssertEqual(restartedLogs.first?.state, .confirmed)
        XCTAssertEqual(
            QuickCoffeeSummary.snapshot(on: today, logs: restartedLogs, entries: [], localResults: []).totalCups,
            1
        )
        let restartedViewModel = QuickCoffeeViewModel(store: restartedStore, clock: clock)
        XCTAssertTrue(restartedViewModel.loadLogs())
        XCTAssertEqual(restartedViewModel.logs.count, 1)
        XCTAssertEqual(restartedViewModel.logs.last?.id, receipt.log.id)
        XCTAssertEqual(restartedViewModel.today, today)
    }

    /// AC2: replaying the same operation request stays one; a second active tap reaches two;
    /// undoing the second returns to one; repeated undo does not remove the first cup.
    @MainActor
    func testAC2_ReplayStaysOneSecondTapCountsTwoAndUndoSecondReturnsToOne() throws {
        let tz = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let base = try quickCoffeeDate(2026, 12, 26, 12, 34, timeZone: tz)
        let clock = QuickCoffeeTestClock(date: base, timeZone: tz)
        let storeURL = makeStoreURL("ac2.sqlite")
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let viewModel = QuickCoffeeViewModel(store: store, clock: clock)
        XCTAssertTrue(viewModel.loadLogs())
        let today = EventCalendarDay(year: 2026, month: 12, day: 26)

        let first = try XCTUnwrap(viewModel.recordTap(requestId: "pa06-replay-request"))
        let replay = try XCTUnwrap(viewModel.recordTap(requestId: "pa06-replay-request"))
        XCTAssertTrue(replay.wasDeduplicated)
        XCTAssertEqual(replay.log.id, first.log.id)
        XCTAssertEqual(try store.fetchQuickCoffeeLogs().count, 1)
        XCTAssertEqual(
            QuickCoffeeSummary.snapshot(on: today, logs: try store.fetchQuickCoffeeLogs(), entries: [], localResults: []).totalCups,
            1
        )

        // Second active gesture generates its own operation identity and counts once more.
        clock.set(date: try quickCoffeeDate(2026, 12, 26, 12, 36, timeZone: tz))
        let second = try XCTUnwrap(viewModel.recordTap())
        XCTAssertFalse(second.wasDeduplicated)
        XCTAssertNotEqual(second.log.requestId, first.log.requestId)
        XCTAssertNotEqual(second.log.id, first.log.id)
        let twoLogs = try store.fetchQuickCoffeeLogs()
        XCTAssertEqual(twoLogs.count, 2)
        XCTAssertEqual(
            QuickCoffeeSummary.snapshot(on: today, logs: twoLogs, entries: [], localResults: []).totalCups,
            2
        )
        XCTAssertTrue(viewModel.canUndoLatestTap)

        // Undo the second tap: total returns to one, the first tap stays confirmed.
        let undone = try XCTUnwrap(viewModel.undoLastTap())
        XCTAssertEqual(undone.id, second.log.id)
        XCTAssertEqual(undone.state, .undone)
        XCTAssertEqual(undone.revision, 2)
        let afterUndo = try store.fetchQuickCoffeeLogs()
        XCTAssertEqual(afterUndo.count, 2)
        XCTAssertEqual(afterUndo.first(where: { $0.id == first.log.id })?.state, .confirmed)
        XCTAssertEqual(afterUndo.first(where: { $0.id == second.log.id })?.state, .undone)
        XCTAssertEqual(
            QuickCoffeeSummary.snapshot(on: today, logs: afterUndo, entries: [], localResults: []).totalCups,
            1
        )
        XCTAssertFalse(viewModel.canUndoLatestTap)

        // Repeating undo on the already undone latest tap is idempotent and never removes cup one.
        let repeatedUndo = try XCTUnwrap(viewModel.undoLastTap())
        XCTAssertEqual(repeatedUndo.id, second.log.id)
        XCTAssertEqual(repeatedUndo.state, .undone)
        XCTAssertEqual(repeatedUndo.revision, 2)
        let afterRepeatedUndo = try store.fetchQuickCoffeeLogs()
        XCTAssertEqual(afterRepeatedUndo.filter { $0.state == .confirmed }.count, 1)
        XCTAssertEqual(
            QuickCoffeeSummary.snapshot(on: today, logs: afterRepeatedUndo, entries: [], localResults: []).totalCups,
            1
        )

        // Cold restart keeps the first confirmed and the second undone.
        let restartedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let restartedLogs = try restartedStore.fetchQuickCoffeeLogs()
        XCTAssertEqual(restartedLogs.first(where: { $0.id == first.log.id })?.state, .confirmed)
        XCTAssertEqual(restartedLogs.first(where: { $0.id == second.log.id })?.state, .undone)
        XCTAssertEqual(
            QuickCoffeeSummary.snapshot(on: today, logs: restartedLogs, entries: [], localResults: []).totalCups,
            1
        )
        // Replaying the undone tap's request id still stays deduplicated at two recorded logs.
        let replayAfterUndo = try restartedStore.recordQuickCoffee(requestId: second.log.requestId, caffeineMg: nil)
        XCTAssertTrue(replayAfterUndo.wasDeduplicated)
        XCTAssertEqual(replayAfterUndo.log.state, .undone)
        XCTAssertEqual(try restartedStore.fetchQuickCoffeeLogs().count, 2)
    }

    /// AC3: taps on either side of local midnight belong to their own occurrence days, and a
    /// confirmed coffee inside a manual lunch entry is counted exactly once alongside quick taps.
    @MainActor
    func testAC3_CrossLocalMidnightTapsCountByOccurrenceDayAndManualLunchCoffeeCountsOnce() throws {
        let tz = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let day1 = EventCalendarDay(year: 2026, month: 12, day: 26)
        let day2 = EventCalendarDay(year: 2026, month: 12, day: 27)
        let early = try quickCoffeeDate(2026, 12, 26, 12, 34, timeZone: tz)
        let late = try quickCoffeeDate(2026, 12, 26, 23, 59, timeZone: tz)
        let afterMidnight = try quickCoffeeDate(2026, 12, 27, 0, 1, timeZone: tz)
        let clock = QuickCoffeeTestClock(date: early, timeZone: tz)
        let storeURL = makeStoreURL("ac3.sqlite")
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let viewModel = QuickCoffeeViewModel(store: store, clock: clock)
        XCTAssertTrue(viewModel.loadLogs())

        // A manual lunch note on day1 with one coffee from PA-05 local results (suggested first).
        let lunch = try store.saveCapture(
            rawText: "午饭我付了 268，另喝一杯冰美式",
            requestId: "pa06-lunch",
            occurrence: .instant(early)
        ).entry
        let added = try store.addLocalResults(
            entryId: lunch.id,
            drafts: [
                LocalResultDraft(kind: .expenseCandidate(amountCents: 26800)),
                LocalResultDraft(kind: .coffee(cups: 1))
            ],
            requestId: "pa06-lunch-add"
        )
        let coffeeResult = try XCTUnwrap(added.results.first(where: { $0.category == .coffee }))
        let confirmed = try store.confirmLocalResults(
            entryId: lunch.id,
            items: [LocalResultGuard(coffeeResult)],
            requestId: "pa06-lunch-confirm"
        )
        XCTAssertEqual(confirmed.confirmedCount, 1)

        // Cross local midnight taps: 23:59 belongs to day1, 00:01 belongs to day2.
        clock.set(date: late)
        let lateTap = try XCTUnwrap(viewModel.recordTap())
        clock.set(date: afterMidnight)
        let nextDayTap = try XCTUnwrap(viewModel.recordTap())
        XCTAssertEqual(lateTap.log.occurredDay, day1)
        XCTAssertEqual(nextDayTap.log.occurredDay, day2)
        XCTAssertEqual(lateTap.log.occurredTimeText, "23:59")
        XCTAssertEqual(nextDayTap.log.occurredTimeText, "00:01")

        let logs = try store.fetchQuickCoffeeLogs()
        let entries = try store.fetchEntries()
        let localResults = try store.fetchAllLocalResults()
        XCTAssertEqual(logs.count, 2)
        XCTAssertEqual(
            QuickCoffeeSummary.snapshot(on: day1, logs: logs, entries: entries, localResults: localResults).totalCups,
            2,
            "day1 has one quick tap plus one confirmed manual-lunch coffee"
        )
        XCTAssertEqual(
            QuickCoffeeSummary.snapshot(on: day1, logs: logs, entries: entries, localResults: localResults).manualCupCount,
            1
        )
        XCTAssertEqual(
            QuickCoffeeSummary.snapshot(on: day1, logs: logs, entries: [], localResults: []).quickCupCount,
            1
        )
        XCTAssertEqual(
            QuickCoffeeSummary.snapshot(on: day2, logs: logs, entries: entries, localResults: localResults).totalCups,
            1,
            "day2 has only its own quick tap"
        )
        XCTAssertEqual(
            QuickCoffeeSummary.snapshot(on: day2, logs: logs, entries: entries, localResults: localResults).manualCupCount,
            0
        )

        // Detail rows list each confirmed cup once: manual lunch coffee is not duplicated by quick taps.
        let day1Details = QuickCoffeeSummary.snapshot(
            on: day1,
            logs: logs,
            entries: entries,
            localResults: localResults
        ).detailItems
        XCTAssertEqual(day1Details.count, 2)
        XCTAssertEqual(day1Details.filter { $0.source == .quickTap }.count, 1)
        XCTAssertEqual(day1Details.filter { $0.source == .manualEntry }.count, 1)
        XCTAssertEqual(day1Details.first(where: { $0.source == .manualEntry })?.cups, 1)
        XCTAssertEqual(day1Details.first(where: { $0.source == .manualEntry })?.doseText, "未知")
        XCTAssertEqual(Set(day1Details.map(\.id)).count, 2)
        let day2Details = QuickCoffeeSummary.snapshot(
            on: day2,
            logs: logs,
            entries: entries,
            localResults: localResults
        ).detailItems
        XCTAssertEqual(day2Details.count, 1)
        XCTAssertEqual(day2Details.first?.timeText, "00:01")

        // Undoing the manual coffee removes only that contribution; the day1 quick tap remains.
        let confirmedCoffee = try XCTUnwrap(
            try store.fetchLocalResults(entryId: lunch.id).first(where: { $0.category == .coffee })
        )
        let undoneManual = try store.undoLocalResult(LocalResultGuard(confirmedCoffee))
        XCTAssertEqual(undoneManual.state, .undone)
        let afterManualUndo = try store.fetchAllLocalResults()
        XCTAssertEqual(
            QuickCoffeeSummary.snapshot(on: day1, logs: logs, entries: entries, localResults: afterManualUndo).totalCups,
            1
        )
        XCTAssertEqual(
            QuickCoffeeSummary.snapshot(on: day1, logs: logs, entries: entries, localResults: afterManualUndo).detailItems.count,
            1
        )

        // Restart readback keeps the occurrence days intact.
        let restartedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let restartedLogs = try restartedStore.fetchQuickCoffeeLogs()
        XCTAssertEqual(restartedLogs.map(\.occurredDay), [day1, day2])
        XCTAssertEqual(
            QuickCoffeeSummary.snapshot(
                on: day1,
                logs: restartedLogs,
                entries: try restartedStore.fetchEntries(),
                localResults: try restartedStore.fetchAllLocalResults()
            ).totalCups,
            1
        )
    }

    /// Explicit dose rule: mg is stored and summed only when explicitly provided; plain taps and
    /// manual-entry coffee stay unknown and never get an invented value.
    @MainActor
    func testExplicitDoseOnlyWhenProvidedAndNeverInvented() throws {
        let tz = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let day = EventCalendarDay(year: 2026, month: 12, day: 26)
        let clock = QuickCoffeeTestClock(
            date: try quickCoffeeDate(2026, 12, 26, 9, 0, timeZone: tz),
            timeZone: tz
        )
        let storeURL = makeStoreURL("dose.sqlite")
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let viewModel = QuickCoffeeViewModel(store: store, clock: clock)
        XCTAssertTrue(viewModel.loadLogs())

        let plain = try XCTUnwrap(viewModel.recordTap())
        XCTAssertNil(plain.log.caffeineMg)
        XCTAssertEqual(plain.log.doseText, "未知")

        clock.set(date: try quickCoffeeDate(2026, 12, 26, 9, 30, timeZone: tz))
        let explicit = try XCTUnwrap(viewModel.recordTap(caffeineMg: 150))
        XCTAssertEqual(explicit.log.caffeineMg, 150)
        XCTAssertEqual(explicit.log.doseText, "150 毫克")

        var logs = try store.fetchQuickCoffeeLogs()
        XCTAssertEqual(logs.map(\.caffeineMg), [nil, 150])
        XCTAssertEqual(
            QuickCoffeeSummary.snapshot(on: day, logs: logs, entries: [], localResults: []).totalCups,
            2
        )
        XCTAssertEqual(
            QuickCoffeeSummary.snapshot(on: day, logs: logs, entries: [], localResults: []).doseSummaryText,
            "已记录剂量 150 毫克 · 其余 1 杯未知"
        )
        let details = QuickCoffeeSummary.snapshot(on: day, logs: logs, entries: [], localResults: []).detailItems
        XCTAssertEqual(details.map(\.doseText), ["未知", "150 毫克"])

        // Invalid explicit doses are rejected without creating a cup (no invented value).
        XCTAssertThrowsError(try store.recordQuickCoffee(requestId: "pa06-bad-dose-zero", caffeineMg: 0)) { error in
            XCTAssertEqual(error as? TimelineStoreError, .invalidQuickCoffee("剂量需要填写大于 0 的整数"))
        }
        XCTAssertThrowsError(try store.recordQuickCoffee(requestId: "pa06-bad-dose-negative", caffeineMg: -5)) { error in
            XCTAssertEqual(error as? TimelineStoreError, .invalidQuickCoffee("剂量需要填写大于 0 的整数"))
        }
        XCTAssertThrowsError(try store.recordQuickCoffee(requestId: "   ", caffeineMg: nil)) { error in
            XCTAssertEqual(error as? TimelineStoreError, .invalidQuickCoffee("这次记录没有准备好，请再试一次"))
        }
        logs = try store.fetchQuickCoffeeLogs()
        XCTAssertEqual(logs.count, 2)

        // Restart preserves the explicit dose only on the one cup that provided it.
        let restartedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let restartedLogs = try restartedStore.fetchQuickCoffeeLogs()
        XCTAssertEqual(restartedLogs.first(where: { $0.id == plain.log.id })?.caffeineMg, nil)
        XCTAssertEqual(restartedLogs.first(where: { $0.id == explicit.log.id })?.caffeineMg, 150)

        // Undoing the explicit-dose cup removes its mg contribution; the remaining unknown cup
        // still displays unknown, and the undone cup is not counted in detail.
        let undone = try XCTUnwrap(viewModel.undoQuickCoffee(id: explicit.log.id))
        XCTAssertEqual(undone.state, .undone)
        let afterUndo = try store.fetchQuickCoffeeLogs()
        XCTAssertEqual(
            QuickCoffeeSummary.snapshot(on: day, logs: afterUndo, entries: [], localResults: []).totalCups,
            1
        )
        XCTAssertEqual(
            QuickCoffeeSummary.snapshot(on: day, logs: afterUndo, entries: [], localResults: []).doseSummaryText,
            "剂量未知"
        )
        let detailsAfterUndo = QuickCoffeeSummary.snapshot(on: day, logs: afterUndo, entries: [], localResults: []).detailItems
        XCTAssertEqual(detailsAfterUndo.map(\.doseText), ["未知"])
    }

    /// Error and recovery receipts: a failed tap write rolls back and shows a retryable Chinese
    /// message; retrying the same pending operation persists exactly one cup; a post-commit
    /// refresh failure retries onto the same durable log; a failed undo keeps the cup confirmed.
    @MainActor
    func testErrorsShowReceiptsAndRetriesRecoverWithoutDuplicateOrLostCups() throws {
        let tz = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let day = EventCalendarDay(year: 2026, month: 12, day: 26)
        let clock = QuickCoffeeTestClock(
            date: try quickCoffeeDate(2026, 12, 26, 12, 34, timeZone: tz),
            timeZone: tz
        )
        let storeURL = makeStoreURL("errors.sqlite")

        // 1) Injected write failure during the tap transaction: nothing persisted, message shown.
        let faultStore = try SQLiteTimelineStore(
            storageURL: storeURL,
            clock: clock,
            faultInjector: WriteFaultInjector(remainingFailures: 1)
        )
        let faultViewModel = QuickCoffeeViewModel(store: faultStore, clock: clock)
        XCTAssertTrue(faultViewModel.loadLogs())
        XCTAssertNil(faultViewModel.recordTap())
        XCTAssertEqual(faultViewModel.errorMessage, "未能保存这一杯，请重试")
        XCTAssertTrue(faultViewModel.logs.isEmpty)
        XCTAssertEqual(try faultStore.fetchQuickCoffeeLogs().count, 0)

        // Retry without the fault succeeds once, reusing the pending operation identity.
        let retried = try XCTUnwrap(faultViewModel.recordTap())
        XCTAssertFalse(retried.wasDeduplicated)
        XCTAssertNil(faultViewModel.errorMessage)
        XCTAssertEqual(try faultStore.fetchQuickCoffeeLogs().count, 1)
        XCTAssertEqual(
            QuickCoffeeSummary.snapshot(
                on: day,
                logs: try faultStore.fetchQuickCoffeeLogs(),
                entries: [],
                localResults: []
            ).totalCups,
            1
        )

        // 2) Invalid explicit dose surfaces the validation reason and creates no cup.
        XCTAssertNil(faultViewModel.recordTap(caffeineMg: 0))
        XCTAssertEqual(faultViewModel.errorMessage, "剂量需要填写大于 0 的整数")
        XCTAssertEqual(try faultStore.fetchQuickCoffeeLogs().count, 1)

        // 3) Commit succeeds but refresh fails: retry replays the same durable operation once.
        let refreshFailingStore = QuickCoffeePostCommitRefreshFailingStore(underlying: faultStore)
        let refreshViewModel = QuickCoffeeViewModel(store: refreshFailingStore, clock: clock)
        XCTAssertTrue(refreshViewModel.loadLogs())
        refreshFailingStore.armRefreshFailures(1)
        XCTAssertNil(refreshViewModel.recordTap())
        XCTAssertEqual(refreshViewModel.errorMessage, "未能保存这一杯，请重试")
        // The durable log already exists on disk even though the refresh failed.
        XCTAssertEqual(try faultStore.fetchQuickCoffeeLogs().count, 2)
        let recovered = try XCTUnwrap(refreshViewModel.recordTap())
        XCTAssertTrue(recovered.wasDeduplicated)
        XCTAssertNil(refreshViewModel.errorMessage)
        XCTAssertEqual(try faultStore.fetchQuickCoffeeLogs().count, 2)
        XCTAssertEqual(refreshViewModel.logs.count, 2)

        // 4) Undo write failure rolls back and shows a retryable message; retry undoes exactly once.
        let undoFaultStore = try SQLiteTimelineStore(
            storageURL: storeURL,
            clock: clock,
            faultInjector: WriteFaultInjector(remainingFailures: 1)
        )
        let undoViewModel = QuickCoffeeViewModel(store: undoFaultStore, clock: clock)
        XCTAssertTrue(undoViewModel.loadLogs())
        XCTAssertEqual(undoViewModel.logs.last?.id, recovered.log.id)
        XCTAssertTrue(undoViewModel.canUndoLatestTap)
        XCTAssertNil(undoViewModel.undoLastTap())
        XCTAssertEqual(undoViewModel.errorMessage, "未能撤回这一杯，请重试")
        XCTAssertEqual(try faultStore.fetchQuickCoffeeLogs().last?.state, .confirmed)
        XCTAssertTrue(undoViewModel.canUndoLatestTap)
        let undone = try XCTUnwrap(undoViewModel.undoLastTap())
        XCTAssertEqual(undone.id, recovered.log.id)
        XCTAssertEqual(undone.state, .undone)
        XCTAssertNil(undoViewModel.errorMessage)
        XCTAssertEqual(
            QuickCoffeeSummary.snapshot(
                on: day,
                logs: try faultStore.fetchQuickCoffeeLogs(),
                entries: [],
                localResults: []
            ).totalCups,
            1
        )

        // 5) Undoing an unknown cup reports not found without changing existing cups.
        XCTAssertNil(undoViewModel.undoQuickCoffee(id: UUID()))
        XCTAssertEqual(undoViewModel.errorMessage, "未找到这一杯记录")
        XCTAssertEqual(try faultStore.fetchQuickCoffeeLogs().count, 2)
        XCTAssertEqual(
            QuickCoffeeSummary.snapshot(
                on: day,
                logs: try faultStore.fetchQuickCoffeeLogs(),
                entries: [],
                localResults: []
            ).totalCups,
            1
        )
    }

    /// C1: after a commit succeeds but the post-commit refresh fails, undo must never target a
    /// stale earlier cup. Undo stays disabled while the pending identity exists, the retry replays
    /// the same durable cup, and only then does undo affect that newest cup.
    @MainActor
    func testC1_PostCommitRefreshFailureNeverUndoesStaleCup() throws {
        let tz = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let day = EventCalendarDay(year: 2026, month: 12, day: 26)
        let clock = QuickCoffeeTestClock(
            date: try quickCoffeeDate(2026, 12, 26, 12, 34, timeZone: tz),
            timeZone: tz
        )
        let storeURL = makeStoreURL("c1.sqlite")
        let underlyingStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let refreshFailingStore = QuickCoffeePostCommitRefreshFailingStore(underlying: underlyingStore)
        let viewModel = QuickCoffeeViewModel(store: refreshFailingStore, clock: clock)
        XCTAssertTrue(viewModel.loadLogs())

        let first = try XCTUnwrap(viewModel.recordTap())
        XCTAssertEqual(viewModel.logs.map(\.id), [first.log.id])

        // Commit cup2, then fail both the in-action refresh and the catch-path reload so the
        // view model's display logs are stale and still only contain cup1.
        refreshFailingStore.armRefreshFailures(2)
        XCTAssertNil(viewModel.recordTap())
        XCTAssertEqual(viewModel.errorMessage, "未能保存这一杯，请重试")
        XCTAssertEqual(viewModel.logs.map(\.id), [first.log.id], "Display logs are still stale after both fetches fail")
        XCTAssertFalse(viewModel.canUndoLatestTap, "Undo must be disabled while a pending tap identity exists")
        XCTAssertNil(viewModel.undoLastTap(), "Undo must not run against stale logs while a tap is pending")

        let afterFailedRefresh = try underlyingStore.fetchQuickCoffeeLogs()
        XCTAssertEqual(afterFailedRefresh.count, 2)
        XCTAssertEqual(
            afterFailedRefresh.first(where: { $0.id == first.log.id })?.state,
            .confirmed,
            "The stale cup1 must remain confirmed; a pending cup2 must not cause undo of cup1"
        )
        XCTAssertEqual(
            QuickCoffeeSummary.snapshot(on: day, logs: afterFailedRefresh, entries: [], localResults: []).totalCups,
            2
        )

        // Retrying replays the same pending operation identity: same durable cup2, no duplicate.
        let recovered = try XCTUnwrap(viewModel.recordTap())
        XCTAssertTrue(recovered.wasDeduplicated)
        XCTAssertEqual(try underlyingStore.fetchQuickCoffeeLogs().count, 2)
        XCTAssertEqual(viewModel.logs.count, 2)
        XCTAssertNil(viewModel.errorMessage)
        XCTAssertTrue(viewModel.canUndoLatestTap)
        let undone = try XCTUnwrap(viewModel.undoLastTap())
        XCTAssertEqual(undone.id, recovered.log.id, "Undo after recovery targets cup2, never cup1")
        XCTAssertEqual(undone.state, .undone)
        XCTAssertEqual(
            try underlyingStore.fetchQuickCoffeeLogs().first(where: { $0.id == first.log.id })?.state,
            .confirmed
        )

        // If only the in-action refresh fails, the catch-path reload can refresh display logs, but
        // undo still waits for the pending identity to be resolved by retry.
        refreshFailingStore.armRefreshFailures(1)
        XCTAssertNil(viewModel.recordTap())
        XCTAssertEqual(viewModel.logs.count, 3, "Catch-path reload brought the durable cup3 into display logs")
        XCTAssertFalse(viewModel.canUndoLatestTap)
        XCTAssertNil(viewModel.undoLastTap())
        let confirmedBeforeRetry = try underlyingStore.fetchQuickCoffeeLogs().filter { $0.state == .confirmed }
        XCTAssertEqual(confirmedBeforeRetry.count, 2, "cup1 and cup3 stay confirmed while undo is suppressed")
        let recoveredThird = try XCTUnwrap(viewModel.recordTap())
        XCTAssertTrue(recoveredThird.wasDeduplicated)
        XCTAssertEqual(viewModel.logs.count, 3)
        XCTAssertTrue(viewModel.canUndoLatestTap)
        let undoneThird = try XCTUnwrap(viewModel.undoLastTap())
        XCTAssertEqual(undoneThird.id, recoveredThird.log.id)
        XCTAssertEqual(
            try underlyingStore.fetchQuickCoffeeLogs().filter { $0.state == .confirmed }.count,
            1,
            "Only cup1 stays confirmed on disk after undoing cup3"
        )
    }

    /// C2: without relaunching, a local-midnight rollover publishes a new day, resets the card's
    /// today count/undo state to the new day, and keeps the previous day's cup on its own day.
    @MainActor
    func testC2_InSessionLocalMidnightRefreshMovesTodayWithoutRelaunch() throws {
        let tz = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let day1 = EventCalendarDay(year: 2026, month: 12, day: 26)
        let day2 = EventCalendarDay(year: 2026, month: 12, day: 27)
        let clock = QuickCoffeeTestClock(
            date: try quickCoffeeDate(2026, 12, 26, 23, 59, timeZone: tz),
            timeZone: tz
        )
        let store = try SQLiteTimelineStore(storageURL: makeStoreURL("c2.sqlite"), clock: clock)
        let viewModel = QuickCoffeeViewModel(store: store, clock: clock)
        XCTAssertTrue(viewModel.loadLogs())
        XCTAssertEqual(viewModel.today, day1)

        let first = try XCTUnwrap(viewModel.recordTap())
        XCTAssertEqual(first.log.occurredDay, day1)
        XCTAssertEqual(
            QuickCoffeeSummary.snapshot(on: viewModel.today, logs: viewModel.logs, entries: [], localResults: []).totalCups,
            1
        )

        let observationChanges = QuickCoffeeObservationProbe()
        withObservationTracking {
            _ = viewModel.today
        } onChange: {
            observationChanges.increment()
        }

        // Same local day: refreshing publishes nothing.
        XCTAssertFalse(viewModel.refreshToday())

        // Local midnight passes while the app stays running; the foreground/midnight refresh runs.
        clock.set(date: try quickCoffeeDate(2026, 12, 27, 0, 1, timeZone: tz))
        XCTAssertTrue(viewModel.refreshToday(), "Local midnight must move today without relaunch")
        XCTAssertEqual(observationChanges.count, 1, "SwiftUI observation must be notified of the day rollover")
        XCTAssertEqual(viewModel.today, day2)
        XCTAssertFalse(viewModel.refreshToday(), "A second refresh on the same local day is a no-op")
        XCTAssertNil(viewModel.latestTodayLog)
        XCTAssertFalse(viewModel.canUndoLatestTap)
        XCTAssertEqual(
            QuickCoffeeSummary.snapshot(on: viewModel.today, logs: viewModel.logs, entries: [], localResults: []).totalCups,
            0,
            "Today's count resets to zero on the new local day without relaunching"
        )

        let second = try XCTUnwrap(viewModel.recordTap())
        XCTAssertEqual(second.log.occurredDay, day2)
        XCTAssertEqual(
            QuickCoffeeSummary.snapshot(on: day2, logs: viewModel.logs, entries: [], localResults: []).totalCups,
            1
        )
        XCTAssertEqual(
            QuickCoffeeSummary.snapshot(on: day1, logs: viewModel.logs, entries: [], localResults: []).totalCups,
            1,
            "The previous day keeps its own cup"
        )
        // Undo right after midnight targets only the new day's cup.
        let undone = try XCTUnwrap(viewModel.undoLastTap())
        XCTAssertEqual(undone.id, second.log.id)
        XCTAssertEqual(
            QuickCoffeeSummary.snapshot(on: day2, logs: viewModel.logs, entries: [], localResults: []).totalCups,
            0
        )
        XCTAssertEqual(
            QuickCoffeeSummary.snapshot(on: day1, logs: viewModel.logs, entries: [], localResults: []).totalCups,
            1
        )
    }

    /// Free exploration with a different synthetic dataset: New York time zone, three taps across
    /// midnight, mixed explicit/unknown doses, per-id undo, a 2-cup manual coffee on another day
    /// and an unconfirmed suggestion that must not count; everything read back after restart.
    @MainActor
    func testFreeExploration_DifferentTimezoneMultiTapUndoDoseAndManualCoffeeAcrossRestart() throws {
        let tz = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let day1 = EventCalendarDay(year: 2026, month: 3, day: 1)
        let day2 = EventCalendarDay(year: 2026, month: 3, day: 2)
        let clock = QuickCoffeeTestClock(
            date: try quickCoffeeDate(2026, 3, 1, 22, 45, timeZone: tz),
            timeZone: tz
        )
        let storeURL = makeStoreURL("explore.sqlite")
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let viewModel = QuickCoffeeViewModel(store: store, clock: clock)
        XCTAssertTrue(viewModel.loadLogs())

        let first = try XCTUnwrap(viewModel.recordTap())
        clock.set(date: try quickCoffeeDate(2026, 3, 1, 23, 10, timeZone: tz))
        let second = try XCTUnwrap(viewModel.recordTap(caffeineMg: 95))
        clock.set(date: try quickCoffeeDate(2026, 3, 2, 0, 5, timeZone: tz))
        let third = try XCTUnwrap(viewModel.recordTap())

        var logs = try store.fetchQuickCoffeeLogs()
        XCTAssertEqual(logs.map(\.occurredDay), [day1, day1, day2])
        XCTAssertEqual(
            QuickCoffeeSummary.snapshot(on: day1, logs: logs, entries: [], localResults: []).totalCups,
            2
        )
        XCTAssertEqual(
            QuickCoffeeSummary.snapshot(on: day2, logs: logs, entries: [], localResults: []).totalCups,
            1
        )
        XCTAssertEqual(
            QuickCoffeeSummary.snapshot(on: day1, logs: logs, entries: [], localResults: []).doseSummaryText,
            "已记录剂量 95 毫克 · 其余 1 杯未知"
        )
        XCTAssertEqual(
            QuickCoffeeSummary.snapshot(on: day2, logs: logs, entries: [], localResults: []).doseSummaryText,
            "剂量未知"
        )

        // Undo the just-tapped day2 cup immediately; day1 is untouched.
        let undoneThird = try XCTUnwrap(viewModel.undoLastTap())
        XCTAssertEqual(undoneThird.id, third.log.id)
        XCTAssertEqual(undoneThird.state, .undone)
        XCTAssertEqual(
            QuickCoffeeSummary.snapshot(
                on: day2,
                logs: try store.fetchQuickCoffeeLogs(),
                entries: [],
                localResults: []
            ).totalCups,
            0
        )
        XCTAssertEqual(
            QuickCoffeeSummary.snapshot(
                on: day1,
                logs: try store.fetchQuickCoffeeLogs(),
                entries: [],
                localResults: []
            ).totalCups,
            2
        )

        // Tap again on day2 with an explicit dose.
        clock.set(date: try quickCoffeeDate(2026, 3, 2, 0, 20, timeZone: tz))
        let fourth = try XCTUnwrap(viewModel.recordTap(caffeineMg: 200))
        XCTAssertEqual(fourth.log.occurredDay, day2)

        // Manual lunch note on day2 with 2 cups confirmed, plus an unconfirmed 3-cup suggestion on day1.
        let day2Lunch = try store.saveCapture(
            rawText: "夜宵午饭两杯咖啡",
            requestId: "pa06-explore-day2-lunch",
            occurrence: .instant(try quickCoffeeDate(2026, 3, 2, 0, 10, timeZone: tz))
        ).entry
        let day2Coffee = try XCTUnwrap(
            try store.addLocalResults(
                entryId: day2Lunch.id,
                drafts: [LocalResultDraft(kind: .coffee(cups: 2))],
                requestId: "pa06-explore-day2-add"
            ).results.first
        )
        _ = try store.confirmLocalResults(
            entryId: day2Lunch.id,
            items: [LocalResultGuard(day2Coffee)],
            requestId: "pa06-explore-day2-confirm"
        )
        let day1Lunch = try store.saveCapture(
            rawText: "未确认的咖啡建议",
            requestId: "pa06-explore-day1-lunch",
            occurrence: .instant(try quickCoffeeDate(2026, 3, 1, 12, 0, timeZone: tz))
        ).entry
        _ = try store.addLocalResults(
            entryId: day1Lunch.id,
            drafts: [LocalResultDraft(kind: .coffee(cups: 3))],
            requestId: "pa06-explore-day1-add"
        )

        var entries = try store.fetchEntries()
        var localResults = try store.fetchAllLocalResults()
        logs = try store.fetchQuickCoffeeLogs()
        XCTAssertEqual(
            QuickCoffeeSummary.snapshot(on: day1, logs: logs, entries: entries, localResults: localResults).totalCups,
            2,
            "Unconfirmed manual suggestion must not count"
        )
        XCTAssertEqual(
            QuickCoffeeSummary.snapshot(on: day2, logs: logs, entries: entries, localResults: localResults).totalCups,
            3,
            "One quick cup plus two confirmed manual cups"
        )
        XCTAssertEqual(
            QuickCoffeeSummary.snapshot(on: day2, logs: logs, entries: entries, localResults: localResults).doseSummaryText,
            "已记录剂量 200 毫克 · 其余 2 杯未知"
        )
        let day2Details = QuickCoffeeSummary.snapshot(
            on: day2,
            logs: logs,
            entries: entries,
            localResults: localResults
        ).detailItems
        XCTAssertEqual(day2Details.count, 2)
        XCTAssertEqual(day2Details.reduce(0) { $0 + $1.cups }, 3)
        XCTAssertEqual(day2Details.first(where: { $0.source == .quickTap })?.doseText, "200 毫克")
        XCTAssertEqual(day2Details.first(where: { $0.source == .manualEntry })?.cups, 2)
        XCTAssertEqual(day2Details.first(where: { $0.source == .manualEntry })?.doseText, "未知")

        // Per-id undo of the explicit day1 dose returns day1 to one unknown cup.
        let undoneSecond = try XCTUnwrap(viewModel.undoQuickCoffee(id: second.log.id))
        XCTAssertEqual(undoneSecond.state, .undone)
        logs = try store.fetchQuickCoffeeLogs()
        XCTAssertEqual(logs.first(where: { $0.id == first.log.id })?.state, .confirmed)
        XCTAssertEqual(
            QuickCoffeeSummary.snapshot(on: day1, logs: logs, entries: entries, localResults: localResults).totalCups,
            1
        )
        XCTAssertEqual(
            QuickCoffeeSummary.snapshot(on: day1, logs: logs, entries: entries, localResults: localResults).doseSummaryText,
            "剂量未知"
        )

        // Cold restart on the same archive preserves all days, states, doses and manual coffee.
        let restartedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let restartedLogs = try restartedStore.fetchQuickCoffeeLogs()
        entries = try restartedStore.fetchEntries()
        localResults = try restartedStore.fetchAllLocalResults()
        XCTAssertEqual(restartedLogs.count, 4)
        XCTAssertEqual(restartedLogs.filter { $0.occurredDay == day1 && $0.state == .confirmed }.count, 1)
        XCTAssertEqual(restartedLogs.filter { $0.occurredDay == day2 && $0.state == .confirmed }.count, 1)
        XCTAssertEqual(
            QuickCoffeeSummary.snapshot(on: day1, logs: restartedLogs, entries: entries, localResults: localResults).totalCups,
            1
        )
        XCTAssertEqual(
            QuickCoffeeSummary.snapshot(on: day2, logs: restartedLogs, entries: entries, localResults: localResults).totalCups,
            3
        )
        XCTAssertEqual(
            QuickCoffeeSummary.snapshot(on: day2, logs: restartedLogs, entries: entries, localResults: localResults).detailItems.count,
            2
        )

        // Undo on day1 targets only day1's latest tap, never day2's cup.
        let restartedViewModel = QuickCoffeeViewModel(store: restartedStore, clock: clock)
        XCTAssertTrue(restartedViewModel.loadLogs())
        clock.set(date: try quickCoffeeDate(2026, 3, 1, 23, 30, timeZone: tz))
        XCTAssertTrue(restartedViewModel.refreshToday(), "In-session day change must be republished before targeting day1")
        XCTAssertEqual(restartedViewModel.today, day1)
        XCTAssertEqual(restartedViewModel.latestTodayLog?.id, second.log.id)
        let day1NewTap = try XCTUnwrap(restartedViewModel.recordTap())
        XCTAssertEqual(day1NewTap.log.occurredDay, day1)
        let undoneDay1 = try XCTUnwrap(restartedViewModel.undoLastTap())
        XCTAssertEqual(undoneDay1.id, day1NewTap.log.id)
        XCTAssertEqual(undoneDay1.state, .undone)
        let finalLogs = try restartedStore.fetchQuickCoffeeLogs()
        XCTAssertEqual(finalLogs.first(where: { $0.id == first.log.id })?.state, .confirmed)
        XCTAssertEqual(finalLogs.first(where: { $0.id == fourth.log.id })?.state, .confirmed)
        entries = try restartedStore.fetchEntries()
        localResults = try restartedStore.fetchAllLocalResults()
        XCTAssertEqual(
            QuickCoffeeSummary.snapshot(on: day1, logs: finalLogs, entries: entries, localResults: localResults).totalCups,
            1
        )
        XCTAssertEqual(
            QuickCoffeeSummary.snapshot(on: day2, logs: finalLogs, entries: entries, localResults: localResults).totalCups,
            3
        )
    }

    /// A PA-04-era archive without any quick coffee table opens with the additive quick coffee
    /// table and keeps its existing entry readable while supporting quick coffee across restart.
    @MainActor
    func testMigration_PriorArchiveWithoutQuickCoffeeTableOpensAndSupportsQuickCoffee() throws {
        let tz = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let base = try quickCoffeeDate(2026, 12, 26, 12, 34, timeZone: tz)
        let day = EventCalendarDay(year: 2026, month: 12, day: 26)
        let clock = QuickCoffeeTestClock(date: base, timeZone: tz)
        let storeURL = makeStoreURL("legacy-pa04.sqlite")
        let baseMs = Int64((base.timeIntervalSince1970 * 1000).rounded())
        let captureId = UUID().uuidString
        let eventId = UUID().uuidString
        let versionId = UUID().uuidString
        let receiptId = UUID().uuidString
        let legacySQL = legacyDiskSchemaSQL(
            nullableOccurredAt: true,
            includesSpaceTables: false,
            includesVersionHistory: true
        ) + """
            INSERT INTO captures (id, request_id, raw_text, occurred_at_ms, original_tz_id, original_utc_offset_s, received_at_ms)
            VALUES ('\(captureId)', 'legacy-capture', '旧档案原文', \(baseMs), 'Asia/Shanghai', 28800, \(baseMs));
            INSERT INTO events (id, capture_id, summary, occurred_at_ms, original_tz_id, original_utc_offset_s, received_at_ms, seq, current_version)
            VALUES ('\(eventId)', '\(captureId)', '旧档案原文', \(baseMs), 'Asia/Shanghai', 28800, \(baseMs), 1, 1);
            INSERT INTO event_versions (id, event_id, version_number, occurred_at_ms, original_tz_id, original_utc_offset_s, date_precision, occurred_day, created_at_ms)
            VALUES ('\(versionId)', '\(eventId)', 1, \(baseMs), 'Asia/Shanghai', 28800, 'instant', NULL, \(baseMs));
            INSERT INTO receipts (id, capture_id, event_id, request_id, status, saved_at_ms)
            VALUES ('\(receiptId)', '\(captureId)', '\(eventId)', 'legacy-receipt', 'saved_locally', \(baseMs));
            """
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(storeURL.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        var errorMessage: UnsafeMutablePointer<CChar>?
        XCTAssertEqual(sqlite3_exec(db, legacySQL, nil, nil, &errorMessage), SQLITE_OK, errorMessage.map { String(cString: $0) } ?? "")
        sqlite3_free(errorMessage)

        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let entries = try store.fetchEntries()
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.rawText, "旧档案原文")
        XCTAssertTrue(try store.fetchQuickCoffeeLogs().isEmpty)

        let viewModel = QuickCoffeeViewModel(store: store, clock: clock)
        XCTAssertTrue(viewModel.loadLogs())
        let receipt = try XCTUnwrap(viewModel.recordTap())
        XCTAssertEqual(receipt.log.occurredDay, day)
        XCTAssertEqual(try store.fetchQuickCoffeeLogs().count, 1)
        XCTAssertEqual(try store.fetchEntries().count, 1)

        let restartedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        XCTAssertEqual(try restartedStore.fetchEntries().map(\.rawText), ["旧档案原文"])
        let restartedLogs = try restartedStore.fetchQuickCoffeeLogs()
        XCTAssertEqual(restartedLogs.count, 1)
        XCTAssertEqual(restartedLogs.first?.id, receipt.log.id)
    }

    @MainActor
    func testReviewGuards_ValidationErrorKeepsUndoMidnightClearsPendingAndManualOrderIsDeterministic() throws {
        let tz = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let day1Date = try quickCoffeeDate(2026, 12, 26, 23, 59, timeZone: tz)
        let day2Date = try quickCoffeeDate(2026, 12, 27, 0, 1, timeZone: tz)
        let day1 = EventCalendarDay(year: 2026, month: 12, day: 26)
        let day2 = EventCalendarDay(year: 2026, month: 12, day: 27)
        let clock = QuickCoffeeTestClock(date: day1Date, timeZone: tz)
        let storeURL = makeStoreURL("review-guards.sqlite")
        let fault = WriteFaultInjector()
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock, faultInjector: fault)
        let viewModel = QuickCoffeeViewModel(store: store, clock: clock)
        XCTAssertTrue(viewModel.loadLogs())

        // 1. Pre-write validation error must NOT suppress undo on an existing confirmed cup.
        let validTap = try XCTUnwrap(viewModel.recordTap())
        XCTAssertTrue(viewModel.canUndoLatestTap)
        XCTAssertNil(viewModel.recordTap(caffeineMg: 0))
        XCTAssertNotNil(viewModel.errorMessage)
        XCTAssertTrue(viewModel.canUndoLatestTap, "Pre-write validation failure must not lock undo")
        let undoneValid = try XCTUnwrap(viewModel.undoLastTap())
        XCTAssertEqual(undoneValid.id, validTap.log.id)
        XCTAssertEqual(undoneValid.state, .undone)

        // 2. Pending request identity from Day 1 must clear on midnight rollover so Day 2 tap counts.
        let failingStore = try SQLiteTimelineStore(
            storageURL: storeURL,
            clock: clock,
            faultInjector: WriteFaultInjector(remainingFailures: 1)
        )
        let rolloverViewModel = QuickCoffeeViewModel(store: failingStore, clock: clock)
        XCTAssertTrue(rolloverViewModel.loadLogs())
        XCTAssertNil(rolloverViewModel.recordTap())
        XCTAssertNotNil(rolloverViewModel.errorMessage)
        clock.set(date: day2Date)
        XCTAssertTrue(rolloverViewModel.refreshToday())
        let day2Tap = try XCTUnwrap(rolloverViewModel.recordTap())
        XCTAssertEqual(day2Tap.log.occurredDay, day2)
        XCTAssertFalse(day2Tap.wasDeduplicated)

        // 3. Multiple manual coffee entries on the same day keep deterministic entry-order rows.
        clock.set(date: try quickCoffeeDate(2026, 12, 26, 9, 0, timeZone: tz))
        let morning = try store.saveCapture(rawText: "早上一杯拿铁", requestId: "det-morning").entry
        let morningAdded = try store.addLocalResults(
            entryId: morning.id,
            drafts: [LocalResultDraft(kind: .coffee(cups: 1))],
            requestId: "det-morning-add"
        )
        _ = try store.confirmLocalResults(
            entryId: morning.id,
            items: morningAdded.results.map(LocalResultGuard.init),
            requestId: "det-morning-confirm"
        )
        clock.set(date: try quickCoffeeDate(2026, 12, 26, 15, 0, timeZone: tz))
        let afternoon = try store.saveCapture(rawText: "下午一杯美式", requestId: "det-afternoon").entry
        let afternoonAdded = try store.addLocalResults(
            entryId: afternoon.id,
            drafts: [LocalResultDraft(kind: .coffee(cups: 1))],
            requestId: "det-afternoon-add"
        )
        _ = try store.confirmLocalResults(
            entryId: afternoon.id,
            items: afternoonAdded.results.map(LocalResultGuard.init),
            requestId: "det-afternoon-confirm"
        )
        let entries = try store.fetchEntries()
        let results = try store.fetchAllLocalResults()
        let order1 = QuickCoffeeSnapshot(day: day1, logs: [], entries: entries, localResults: results).detailItems.map(\.timeText)
        let order2 = QuickCoffeeSnapshot(day: day1, logs: [], entries: entries, localResults: results.reversed()).detailItems.map(\.timeText)
        XCTAssertEqual(order1, order2, "Manual coffee detail order must be deterministic regardless of input result order")
        XCTAssertEqual(order1, ["15:00", "09:00"])
    }
}
