import XCTest
import SQLite3
import PersonalCore

private final class MatterTestClock: TimelineClock, @unchecked Sendable {
    private let lock = NSLock()
    private var currentDate: Date
    private var tz: TimeZone

    init(date: Date, timeZone: TimeZone) {
        self.currentDate = date
        self.tz = timeZone
    }

    func now() -> Date {
        lock.lock()
        defer { lock.unlock() }
        return currentDate
    }

    func currentTimeZone() -> TimeZone {
        lock.lock()
        defer { lock.unlock() }
        return tz
    }

    func set(_ date: Date, timeZone: TimeZone? = nil) {
        lock.lock()
        defer { lock.unlock() }
        currentDate = date
        if let timeZone {
            tz = timeZone
        }
    }
}

final class MatterTests: XCTestCase {
    private var tempDir: URL!
    private var shanghaiTZ: TimeZone!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("personal-pa08-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        shanghaiTZ = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    private func makeDate(
        _ year: Int, _ month: Int, _ day: Int,
        _ hour: Int, _ minute: Int, _ second: Int = 0,
        in tz: TimeZone? = nil
    ) throws -> Date {
        var comps = DateComponents()
        comps.calendar = Calendar(identifier: .gregorian)
        comps.timeZone = tz ?? shanghaiTZ
        comps.year = year
        comps.month = month
        comps.day = day
        comps.hour = hour
        comps.minute = minute
        comps.second = second
        return try XCTUnwrap(comps.date)
    }

    private func seedConfirmedPromise(
        in store: SQLiteTimelineStore,
        rawText: String = "午饭我付了 268，另喝一杯冰美式，今晚把照片发给朋友",
        promiseText: String = "今晚把照片发给朋友",
        requestPrefix: String = "pa08-seed"
    ) throws -> (entry: TimelineEntry, promise: LocalResult) {
        let entry = try store.saveCapture(rawText: rawText, requestId: "\(requestPrefix)-capture").entry
        let added = try store.addLocalResults(
            entryId: entry.id,
            drafts: [LocalResultDraft(kind: .promise(text: promiseText))],
            requestId: "\(requestPrefix)-add"
        )
        let suggested = try XCTUnwrap(added.results.first)
        let receipt = try store.confirmLocalResults(
            entryId: entry.id,
            items: [LocalResultGuard(suggested)],
            requestId: "\(requestPrefix)-confirm"
        )
        let confirmed = try XCTUnwrap(receipt.confirmedResults.first)
        return (entry, confirmed)
    }

    // Slice 0 RED -> GREEN:
    // After completing a matter, a previously scheduled / delayed trigger MUST NOT cause the
    // completed matter to reappear in the actionable/due list.
    func testSlice0_CompletedMatterNeverResurfacesFromPreviouslyScheduledDelayedTrigger() throws {
        let storeURL = tempDir.appendingPathComponent("slice0.sqlite")
        let noon = try makeDate(2026, 12, 26, 12, 34)
        let tonightDue = try makeDate(2026, 12, 26, 20, 0)
        let sixPM = try makeDate(2026, 12, 26, 18, 0)
        let afterDue = try makeDate(2026, 12, 26, 20, 5)
        let clock = MatterTestClock(date: noon, timeZone: shanghaiTZ)

        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let (_, promise) = try seedConfirmedPromise(in: store)

        let promoted = try store.promotePromise(
            localResultId: promise.id,
            nextStep: "今晚把午饭照片发给朋友",
            triggerAt: tonightDue
        )
        XCTAssertFalse(promoted.wasDeduplicated)
        XCTAssertEqual(promoted.matter.state, .pending)

        // Complete the matter early at 18:00 while a 20:00 delayed trigger was already scheduled.
        clock.set(sixPM)
        let completed = try store.completeMatter(MatterGuard(promoted.matter), note: "提前发完了")
        XCTAssertEqual(completed.state, .done)
        XCTAssertNil(completed.triggerAt)

        // Clock crosses the previously scheduled 20:00 trigger boundary.
        clock.set(afterDue)
        let actionable = try store.fetchActionableMatters(at: afterDue)
        XCTAssertTrue(
            actionable.isEmpty,
            "Completed matter must NOT reappear in actionable list when its previously scheduled 20:00 trigger becomes due"
        )
    }

    // AC1: Repeated promotion of the same confirmed promise yields one single matter;
    // due tonight once; tapping complete removes it from actionable list while history stays visible.
    func testAC1_IdempotentPromotionTonightDueOnceCompleteVanishesAndHistoryPersists() throws {
        let storeURL = tempDir.appendingPathComponent("ac1.sqlite")
        let noon = try makeDate(2026, 12, 26, 12, 34)
        let beforeDue = try makeDate(2026, 12, 26, 19, 59, 59)
        let exactDue = try makeDate(2026, 12, 26, 20, 0, 0)
        let afterDue = try makeDate(2026, 12, 26, 20, 15, 0)
        let clock = MatterTestClock(date: noon, timeZone: shanghaiTZ)

        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let (entry, promise) = try seedConfirmedPromise(in: store)

        // Promote first time (default triggerAt = tonight 20:00 Asia/Shanghai).
        let first = try store.promotePromise(localResultId: promise.id)
        XCTAssertFalse(first.wasDeduplicated)
        XCTAssertEqual(first.matter.sourceLocalResultId, promise.id)
        XCTAssertEqual(first.matter.sourceEntryId, entry.id)
        XCTAssertEqual(first.matter.title, "今晚把照片发给朋友")
        XCTAssertEqual(first.matter.triggerAt, exactDue)

        // Repeated promotions return the exact same single matter without duplicating rows or history.
        let second = try store.promotePromise(localResultId: promise.id, nextStep: "不同文案不应覆盖")
        XCTAssertTrue(second.wasDeduplicated)
        XCTAssertEqual(second.matter.id, first.matter.id)
        XCTAssertEqual(try store.fetchMatters().count, 1)
        XCTAssertEqual(try store.fetchMatterHistory(matterId: first.matter.id).count, 1)

        // Non-promise and unconfirmed promise cannot be promoted.
        let nonPromiseAdd = try store.addLocalResults(
            entryId: entry.id,
            drafts: [LocalResultDraft(kind: .coffee(cups: 1))],
            requestId: "ac1-coffee-add"
        )
        let coffee = try XCTUnwrap(nonPromiseAdd.results.first)
        _ = try store.confirmLocalResults(entryId: entry.id, items: [LocalResultGuard(coffee)], requestId: "ac1-coffee-confirm")
        XCTAssertThrowsError(try store.promotePromise(localResultId: coffee.id)) { error in
            XCTAssertEqual(error as? TimelineStoreError, .invalidMatter("只能将已确认的承诺转为跟进事项"))
        }

        let unconfirmedEntry = try store.saveCapture(rawText: "未确认承诺", requestId: "ac1-unconfirmed").entry
        let unconfirmedPromise = try XCTUnwrap(
            store.addLocalResults(
                entryId: unconfirmedEntry.id,
                drafts: [LocalResultDraft(kind: .promise(text: "还没确认的承诺"))],
                requestId: "ac1-unconfirmed-add"
            ).results.first
        )
        XCTAssertThrowsError(try store.promotePromise(localResultId: unconfirmedPromise.id)) { error in
            XCTAssertEqual(error as? TimelineStoreError, .invalidMatter("只能将已确认的承诺转为跟进事项"))
        }

        // Before 20:00: not actionable.
        XCTAssertTrue(try store.fetchActionableMatters(at: beforeDue).isEmpty)

        // At 20:00: appears exactly ONCE.
        let dueAtEight = try store.fetchActionableMatters(at: exactDue)
        XCTAssertEqual(dueAtEight.map(\.id), [first.matter.id])

        // Tap complete at 20:15 -> immediately vanishes from actionable list.
        clock.set(afterDue)
        let completed = try store.completeMatter(MatterGuard(first.matter), note: "照片已发给朋友")
        XCTAssertEqual(completed.state, .done)
        XCTAssertEqual(completed.terminalReason, "照片已发给朋友")
        XCTAssertTrue(try store.fetchActionableMatters(at: afterDue).isEmpty)

        // Cold restart: still gone from actionable list, and full process history stays visible.
        let restarted = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        XCTAssertTrue(try restarted.fetchActionableMatters(at: afterDue).isEmpty)
        let history = try restarted.fetchMatterHistory(matterId: first.matter.id)
        XCTAssertEqual(history.map(\.kind), [.promoted, .completed])
        XCTAssertEqual(history.last?.detail, "照片已发给朋友")
    }

    // AC2: Waiting 3-5 days never prompts before the latest agreed deadline, surfaces ONCE after;
    // snoozed matter survives cold restart before deadline without surfacing early.
    func testAC2_WaitThreeToFiveDaysAndSnoozeAcrossColdRestart() throws {
        let storeURL = tempDir.appendingPathComponent("ac2.sqlite")
        let saturdayNoon = try makeDate(2026, 12, 26, 12, 34)
        let deadline3Days = MatterTimeHelper.waitingDeadline(from: saturdayNoon, days: 3, in: shanghaiTZ) // 12-29 12:34
        let day2 = try makeDate(2026, 12, 28, 18, 0)
        let oneSecondBeforeDeadline = deadline3Days.addingTimeInterval(-1)
        let afterDeadline = deadline3Days.addingTimeInterval(60) // 12-29 12:35
        let snoozeUntil = try makeDate(2026, 12, 30, 9, 0)
        let beforeSnoozeRestart = try makeDate(2026, 12, 29, 22, 0)
        let afterSnooze = try makeDate(2026, 12, 30, 9, 0)

        let clock = MatterTestClock(date: saturdayNoon, timeZone: shanghaiTZ)
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let (_, promise) = try seedConfirmedPromise(in: store)
        let promoted = try store.promotePromise(localResultId: promise.id)

        // Reject invalid waiting inputs.
        XCTAssertThrowsError(
            try store.setMatterWaiting(MatterGuard(promoted.matter), waitingOn: "   ", triggerAt: deadline3Days)
        )
        XCTAssertThrowsError(
            try store.setMatterWaiting(MatterGuard(promoted.matter), waitingOn: "朋友", triggerAt: saturdayNoon)
        )

        // Wait 3 days for "朋友".
        let waiting = try store.setMatterWaiting(
            MatterGuard(promoted.matter),
            waitingOn: "朋友",
            triggerAt: deadline3Days,
            nextStep: "等朋友确认要哪几张原图"
        )
        XCTAssertEqual(waiting.state, .waitingForReply)
        XCTAssertEqual(waiting.waitingOn, "朋友")
        XCTAssertEqual(waiting.triggerAt, deadline3Days)

        // Before latest agreed deadline: never surfaces.
        XCTAssertTrue(try store.fetchActionableMatters(at: day2).isEmpty)
        XCTAssertTrue(try store.fetchActionableMatters(at: oneSecondBeforeDeadline).isEmpty)

        // At and after deadline: surfaces exactly ONCE.
        let dueOnce = try store.fetchActionableMatters(at: afterDeadline)
        XCTAssertEqual(dueOnce.count, 1)
        XCTAssertEqual(dueOnce.first?.id, waiting.id)
        XCTAssertEqual(dueOnce.first?.waitingOn, "朋友")

        // Snooze until tomorrow morning 09:00.
        clock.set(afterDeadline)
        let snoozed = try store.snoozeMatter(MatterGuard(waiting), until: snoozeUntil)
        XCTAssertEqual(snoozed.state, .snoozed)
        XCTAssertEqual(snoozed.triggerAt, snoozeUntil)

        // Cold restart BEFORE snooze deadline -> MUST NOT surface early.
        clock.set(beforeSnoozeRestart)
        let restartedEarly = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        XCTAssertTrue(try restartedEarly.fetchActionableMatters(at: beforeSnoozeRestart).isEmpty)
        let persistedSnoozed = try XCTUnwrap(restartedEarly.fetchMatter(id: snoozed.id))
        XCTAssertEqual(persistedSnoozed.state, .snoozed)
        XCTAssertEqual(persistedSnoozed.triggerAt, snoozeUntil)

        // Cold restart AT snooze deadline -> surfaces ONCE.
        clock.set(afterSnooze)
        let restartedDue = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let actionableAfterSnooze = try restartedDue.fetchActionableMatters(at: afterSnooze)
        XCTAssertEqual(actionableAfterSnooze.map(\.id), [snoozed.id])

        // 5-day waiting boundary also works cleanly.
        let deadline5Days = MatterTimeHelper.waitingDeadline(from: afterSnooze, days: 5, in: shanghaiTZ)
        let waiting5 = try restartedDue.setMatterWaiting(
            MatterGuard(persistedSnoozed),
            waitingOn: "修图师",
            triggerAt: deadline5Days
        )
        XCTAssertTrue(try restartedDue.fetchActionableMatters(at: deadline5Days.addingTimeInterval(-60)).isEmpty)
        XCTAssertEqual(try restartedDue.fetchActionableMatters(at: deadline5Days).map(\.id), [waiting5.id])
    }

    // AC3: Abandon cancels old triggers permanently; explicit reopen required; illegal transitions rejected;
    // undoing source promise pauses linked non-terminal matter with explanation (and is atomic on write fault).
    func testAC3_AbandonIllegalTransitionsExplicitReopenAndSourcePromiseUndoPause() throws {
        let storeURL = tempDir.appendingPathComponent("ac3.sqlite")
        let noon = try makeDate(2026, 12, 26, 12, 34)
        let futureTrigger = try makeDate(2026, 12, 29, 20, 0)
        let pastTrigger = try makeDate(2026, 12, 30, 10, 0)
        let clock = MatterTestClock(date: noon, timeZone: shanghaiTZ)
        let faultInjector = WriteFaultInjector()

        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock, faultInjector: faultInjector)
        let (_, promise1) = try seedConfirmedPromise(in: store, requestPrefix: "ac3-p1")
        let promoted1 = try store.promotePromise(localResultId: promise1.id, triggerAt: futureTrigger)

        // Cannot reopen an already active matter.
        XCTAssertThrowsError(try store.reopenMatter(MatterGuard(promoted1.matter))) { error in
            guard case TimelineStoreError.illegalMatterTransition = error else {
                return XCTFail("Expected illegalMatterTransition, got \(error)")
            }
        }

        // Abandon requires non-empty reason.
        XCTAssertThrowsError(try store.abandonMatter(MatterGuard(promoted1.matter), reason: "  "))

        // Abandon matter -> old trigger cancelled, crossing old trigger NEVER resurrects it.
        let abandoned = try store.abandonMatter(MatterGuard(promoted1.matter), reason: "朋友说不需要原图了")
        XCTAssertEqual(abandoned.state, .abandoned)
        XCTAssertEqual(abandoned.terminalReason, "朋友说不需要原图了")
        XCTAssertNil(abandoned.triggerAt)
        XCTAssertTrue(try store.fetchActionableMatters(at: pastTrigger).isEmpty)

        // Illegal transitions on abandoned matter (snooze / wait / complete / abandon again) are all rejected.
        XCTAssertThrowsError(try store.snoozeMatter(MatterGuard(abandoned), until: pastTrigger)) { error in
            guard case TimelineStoreError.illegalMatterTransition = error else {
                return XCTFail("Expected illegalMatterTransition, got \(error)")
            }
        }
        XCTAssertThrowsError(try store.setMatterWaiting(MatterGuard(abandoned), waitingOn: "朋友", triggerAt: pastTrigger)) { error in
            guard case TimelineStoreError.illegalMatterTransition = error else {
                return XCTFail("Expected illegalMatterTransition, got \(error)")
            }
        }
        XCTAssertThrowsError(try store.completeMatter(MatterGuard(abandoned))) { error in
            guard case TimelineStoreError.illegalMatterTransition = error else {
                return XCTFail("Expected illegalMatterTransition, got \(error)")
            }
        }
        // Stale revision rejected.
        XCTAssertThrowsError(try store.reopenMatter(MatterGuard(promoted1.matter))) { error in
            XCTAssertEqual(error as? TimelineStoreError, .staleMatterRevision)
        }

        // Explicit reopen transitions abandoned -> pending and becomes actionable at new trigger time.
        clock.set(pastTrigger)
        let reopened = try store.reopenMatter(
            MatterGuard(abandoned),
            nextStep: "朋友改主意了，重新发照片",
            triggerAt: pastTrigger
        )
        XCTAssertEqual(reopened.state, .pending)
        XCTAssertNil(reopened.terminalReason)
        XCTAssertEqual(reopened.nextStep, "朋友改主意了，重新发照片")
        XCTAssertEqual(try store.fetchActionableMatters(at: pastTrigger).map(\.id), [reopened.id])

        // Complete reopened matter; later undoing source promise does NOT overwrite already terminal state.
        let completed1 = try store.completeMatter(MatterGuard(reopened), note: "已补发")
        XCTAssertEqual(completed1.state, .done)
        _ = try store.undoLocalResult(LocalResultGuard(promise1))
        let stillDone = try XCTUnwrap(store.fetchMatter(id: completed1.id))
        XCTAssertEqual(stillDone.state, .done)
        // Reopening a done matter whose source promise was undone is rejected.
        XCTAssertThrowsError(try store.reopenMatter(MatterGuard(stillDone))) { error in
            guard case TimelineStoreError.illegalMatterTransition = error else {
                return XCTFail("Expected illegalMatterTransition, got \(error)")
            }
        }

        // Source-promise undo pauses a linked non-terminal matter with clear explanation & history.
        let (_, promise2) = try seedConfirmedPromise(
            in: store,
            rawText: "明晚发合同给同事",
            promiseText: "明晚发合同给同事",
            requestPrefix: "ac3-p2"
        )
        let promoted2 = try store.promotePromise(localResultId: promise2.id, triggerAt: pastTrigger)
        XCTAssertEqual(try store.fetchActionableMatters(at: pastTrigger).map(\.id), [promoted2.matter.id])

        // Fault injection during undoLocalResult rolls back BOTH undo and pause atomically.
        let armFaultStore = try SQLiteTimelineStore(
            storageURL: storeURL,
            clock: clock,
            faultInjector: WriteFaultInjector(remainingFailures: 1)
        )
        XCTAssertThrowsError(try armFaultStore.undoLocalResult(LocalResultGuard(promise2)))
        XCTAssertEqual(try store.fetchMatter(id: promoted2.matter.id)?.state, .pending)

        // Real undo succeeds and atomically pauses linked matter.
        let undone2 = try store.undoLocalResult(LocalResultGuard(promise2))
        XCTAssertEqual(undone2.state, .undone)
        let paused2 = try XCTUnwrap(store.fetchMatter(id: promoted2.matter.id))
        XCTAssertEqual(paused2.state, .paused)
        XCTAssertEqual(paused2.pausedReason, Matter.sourceUndonePausedMessage)
        XCTAssertNil(paused2.triggerAt)
        XCTAssertTrue(try store.fetchActionableMatters(at: pastTrigger.addingTimeInterval(3600)).isEmpty)

        // Paused matter cannot be snoozed or completed directly, and full history survives restart.
        XCTAssertThrowsError(try store.completeMatter(MatterGuard(paused2)))
        let restarted = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let history2 = try restarted.fetchMatterHistory(matterId: paused2.id)
        XCTAssertEqual(history2.map(\.kind), [.promoted, .sourceUndonePaused])
        XCTAssertEqual(history2.last?.detail, Matter.sourceUndonePausedMessage)
    }

    // Free-exploration counterexample:
    // Different timezone (America/Los_Angeles -> Asia/Tokyo), multi-transition lifecycle across
    // cold restarts verifying exact boundary arithmetic and full chronological history.
    func testCounterexample_CrossTimezoneMultiTransitionLifecycleAcrossRestarts() throws {
        let storeURL = tempDir.appendingPathComponent("counterexample-tz.sqlite")
        let laTZ = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles")) // UTC-8 in Dec
        let tokyoTZ = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))      // UTC+9

        // 2026-12-26 10:00 PST (= 2026-12-27 03:00 JST)
        let t0 = try makeDate(2026, 12, 26, 10, 0, in: laTZ)
        let laTonight = try makeDate(2026, 12, 26, 20, 0, in: laTZ) // = 2026-12-27 13:00 JST
        let clock = MatterTestClock(date: t0, timeZone: laTZ)

        var store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let (_, promise) = try seedConfirmedPromise(
            in: store,
            rawText: "旧金山出差回来把报销单发给财务",
            promiseText: "把报销单发给财务",
            requestPrefix: "tz-counterexample"
        )

        let promoted = try store.promotePromise(localResultId: promise.id)
        XCTAssertEqual(promoted.matter.timeZone.identifier, "America/Los_Angeles")
        XCTAssertEqual(promoted.matter.triggerAt, laTonight)

        // Traveler lands in Tokyo before LA 20:00 (2026-12-27 12:59 JST = 19:59 PST -> NOT due yet!)
        let tokyoBeforeDue = try makeDate(2026, 12, 27, 12, 59, in: tokyoTZ)
        clock.set(tokyoBeforeDue, timeZone: tokyoTZ)
        store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        XCTAssertTrue(try store.fetchActionableMatters(at: tokyoBeforeDue).isEmpty)

        // 1 minute later (13:00 JST == 20:00 PST) -> due ONCE!
        let tokyoExactDue = try makeDate(2026, 12, 27, 13, 0, in: tokyoTZ)
        clock.set(tokyoExactDue, timeZone: tokyoTZ)
        XCTAssertEqual(try store.fetchActionableMatters(at: tokyoExactDue).map(\.id), [promoted.matter.id])

        // Wait 4 days in Tokyo timezone -> snooze -> abandon -> reopen -> complete across restarts.
        let waitDeadline = MatterTimeHelper.waitingDeadline(from: tokyoExactDue, days: 4, in: tokyoTZ)
        let mWaiting = try store.setMatterWaiting(MatterGuard(promoted.matter), waitingOn: "财务", triggerAt: waitDeadline)
        XCTAssertEqual(mWaiting.timeZone.identifier, "Asia/Tokyo")

        let afterWait = waitDeadline.addingTimeInterval(120)
        clock.set(afterWait, timeZone: tokyoTZ)
        store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let snoozeTarget = MatterTimeHelper.snoozeHours(from: afterWait, hours: 2)
        let mSnoozed = try store.snoozeMatter(MatterGuard(mWaiting), until: snoozeTarget)

        let mAbandoned = try store.abandonMatter(MatterGuard(mSnoozed), reason: "行程改期")
        clock.set(snoozeTarget.addingTimeInterval(3600), timeZone: tokyoTZ)
        store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        XCTAssertTrue(try store.fetchActionableMatters(at: clock.now()).isEmpty)

        let mReopened = try store.reopenMatter(MatterGuard(mAbandoned), nextStep: "补交电子发票", triggerAt: clock.now())
        XCTAssertEqual(try store.fetchActionableMatters(at: clock.now()).map(\.id), [mReopened.id])

        let mDone = try store.completeMatter(MatterGuard(mReopened), note: "财务已确认收妥")
        store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        XCTAssertTrue(try store.fetchActionableMatters(at: clock.now().addingTimeInterval(86_400)).isEmpty)

        let history = try store.fetchMatterHistory(matterId: mDone.id)
        XCTAssertEqual(
            history.map(\.kind),
            [.promoted, .waitingSet, .snoozed, .abandoned, .reopened, .completed]
        )
        XCTAssertEqual(history.first?.timeZone.identifier, "America/Los_Angeles")
        XCTAssertEqual(history.last?.timeZone.identifier, "Asia/Tokyo")
    }

    // ViewModel integration: partitioning, lookup, clock refresh, and error messaging.
    @MainActor
    func testViewModel_PartitionsActionableUpcomingClosedAndTracksCounts() throws {
        let storeURL = tempDir.appendingPathComponent("vm.sqlite")
        let noon = try makeDate(2026, 12, 26, 12, 34)
        let evening = try makeDate(2026, 12, 26, 20, 5)
        let clock = MatterTestClock(date: noon, timeZone: shanghaiTZ)

        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let (_, p1) = try seedConfirmedPromise(in: store, promiseText: "发照片", requestPrefix: "vm-1")
        let (_, p2) = try seedConfirmedPromise(in: store, promiseText: "寄快递", requestPrefix: "vm-2")

        let vm = MatterViewModel(store: store, clock: clock)
        XCTAssertTrue(vm.loadMatters())
        XCTAssertEqual(vm.actionableCount, 0)

        let r1 = try XCTUnwrap(vm.promotePromise(localResultId: p1.id))
        let r2 = try XCTUnwrap(vm.promotePromise(localResultId: p2.id))
        XCTAssertEqual(vm.matter(forSourceLocalResultId: p1.id)?.id, r1.matter.id)
        XCTAssertEqual(vm.actionableCount, 0)
        XCTAssertEqual(vm.upcomingMatters.count, 2)

        // Advance clock past tonight 20:00 -> both become actionable.
        clock.set(evening)
        XCTAssertTrue(vm.refreshActionableMatters())
        XCTAssertEqual(vm.actionableCount, 2)
        XCTAssertEqual(vm.upcomingMatters.count, 0)

        // Complete p1 -> actionableCount drops to 1, closedOrPausedMatters becomes 1.
        XCTAssertNotNil(vm.complete(matterId: r1.matter.id, note: "已完成发图"))
        XCTAssertEqual(vm.actionableCount, 1)
        XCTAssertEqual(vm.closedOrPausedMatters.map(\.id), [r1.matter.id])
        XCTAssertEqual(vm.history(for: r1.matter.id).map(\.kind), [.promoted, .completed])

        // Wait p2 -> actionableCount drops to 0, upcomingMatters becomes 1.
        let waitUntil = MatterTimeHelper.waitingDeadline(from: evening, days: 3, in: shanghaiTZ)
        XCTAssertNotNil(vm.setWaiting(matterId: r2.matter.id, waitingOn: "快递员", triggerAt: waitUntil))
        XCTAssertEqual(vm.actionableCount, 0)
        XCTAssertEqual(vm.upcomingMatters.map(\.id), [r2.matter.id])
    }

    // Legacy archive additive migration: pre-PA-08 SQLite archive upgrades cleanly without losing data.
    func testMigration_LegacyPrePA08ArchiveOpensCleanlyAndSupportsMatters() throws {
        let storeURL = tempDir.appendingPathComponent("legacy-pre-pa08.sqlite")
        let ddl = legacyDiskSchemaSQL(
            nullableOccurredAt: true,
            includesSpaceTables: true,
            includesVersionHistory: true
        )
        var rawDB: OpaquePointer?
        XCTAssertEqual(sqlite3_open(storeURL.path, &rawDB), SQLITE_OK)
        defer { if let rawDB { sqlite3_close(rawDB) } }
        var errMsg: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(rawDB, ddl, nil, nil, &errMsg)
        if let errMsg { sqlite3_free(errMsg) }
        XCTAssertEqual(rc, SQLITE_OK)

        let noon = try makeDate(2026, 12, 26, 12, 34)
        let clock = MatterTestClock(date: noon, timeZone: shanghaiTZ)
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        XCTAssertTrue(try store.fetchMatters().isEmpty)

        let (_, promise) = try seedConfirmedPromise(in: store, requestPrefix: "legacy-mig")
        let promoted = try store.promotePromise(localResultId: promise.id)
        XCTAssertEqual(try store.fetchMatters().map(\.id), [promoted.matter.id])
    }
}
