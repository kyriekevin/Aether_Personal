import XCTest
import PersonalCore

private struct TodayFixedClock: TimelineClock {
    let date: Date
    let timeZone: TimeZone

    func now() -> Date { date }
    func currentTimeZone() -> TimeZone { timeZone }
}

final class TodayScreenTests: XCTestCase {
    private var tempDir: URL!
    private var shanghaiTZ: TimeZone!
    private var fixedDate: Date!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("personal-pa09-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        shanghaiTZ = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        fixedDate = try makeDate(year: 2026, month: 12, day: 26, hour: 12, minute: 34, tz: shanghaiTZ)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    private func makeDate(
        year: Int,
        month: Int,
        day: Int,
        hour: Int,
        minute: Int,
        tz: TimeZone
    ) throws -> Date {
        var comps = DateComponents()
        comps.calendar = Calendar(identifier: .gregorian)
        comps.timeZone = tz
        comps.year = year
        comps.month = month
        comps.day = day
        comps.hour = hour
        comps.minute = minute
        return try XCTUnwrap(comps.date)
    }

    private func makeStore(
        fileName: String = "today.sqlite",
        date: Date? = nil,
        tz: TimeZone? = nil
    ) throws -> SQLiteTimelineStore {
        try SQLiteTimelineStore(
            storageURL: tempDir.appendingPathComponent(fileName),
            clock: TodayFixedClock(date: date ?? fixedDate, timeZone: tz ?? shanghaiTZ)
        )
    }

    @discardableResult
    private func createDueMatter(
        in store: SQLiteTimelineStore,
        title: String,
        triggerAt: Date,
        requestPrefix: String
    ) throws -> Matter {
        let entry = try store.saveCapture(rawText: "原记录：\(title)", requestId: "\(requestPrefix)-cap").entry
        let added = try store.addLocalResults(
            entryId: entry.id,
            drafts: [LocalResultDraft(kind: .promise(text: title))],
            requestId: "\(requestPrefix)-add"
        )
        let promise = try XCTUnwrap(added.results.first)
        let confirmed = try XCTUnwrap(
            store.confirmLocalResults(
                entryId: entry.id,
                items: [LocalResultGuard(promise)],
                requestId: "\(requestPrefix)-cfm"
            ).confirmedResults.first
        )
        return try store.promotePromise(
            localResultId: confirmed.id,
            nextStep: "处理：\(title)",
            triggerAt: triggerAt
        ).matter
    }

    // MARK: - Slice 0 & AC3: Pinned card order immune to new due matters/suggestions & persists across cold restart

    @MainActor
    func testSlice0_PinnedCardOrderNotOverwrittenByNewDueMattersAndPersistsAcrossRestart() throws {
        let fileName = "slice0-pinned-order.sqlite"
        let store = try makeStore(fileName: fileName)
        let vm = TodayViewModel(store: store, clock: TodayFixedClock(date: fixedDate, timeZone: shanghaiTZ))
        XCTAssertTrue(vm.reload())

        XCTAssertTrue(vm.movePinnedCard(.weeklyReviewSummary, direction: .up))
        XCTAssertTrue(vm.movePinnedCard(.weeklyReviewSummary, direction: .up))
        let expectedOrder: [TodayPinnedCardKind] = [
            .quickCoffee,
            .mattersSummary,
            .spendSummary,
            .weeklyReviewSummary,
            .placesSummary,
            .savedLinksSummary
        ]
        XCTAssertEqual(vm.snapshot.pinnedCards.map(\.kind), expectedOrder)

        // New due matter arrives -> must NOT overwrite or reorder user pinned cards!
        let overdueTrigger = fixedDate.addingTimeInterval(-3600)
        _ = try createDueMatter(
            in: store,
            title: "发聚餐照片给朋友",
            triggerAt: overdueTrigger,
            requestPrefix: "slice0-m1"
        )

        XCTAssertTrue(vm.reload())
        XCTAssertEqual(vm.snapshot.topThreeMatters.count, 1)
        XCTAssertEqual(vm.snapshot.pinnedCards.map(\.kind), expectedOrder)

        // Cold restart -> reopened store preserves exact user order!
        let reopenedStore = try makeStore(fileName: fileName)
        let reopenedVM = TodayViewModel(store: reopenedStore, clock: TodayFixedClock(date: fixedDate, timeZone: shanghaiTZ))
        XCTAssertTrue(reopenedVM.reload())
        XCTAssertEqual(reopenedVM.snapshot.pinnedCards.map(\.kind), expectedOrder)
    }

    // MARK: - AC1: Top-3 ordering (overdue before due today, earliest first, stable ID tie-break) + overflow expansion

    @MainActor
    func testAC1_TopThreeOrderingOverdueBeforeDueTodayStableIdTieBreakAndOverflow() throws {
        let store = try makeStore(fileName: "ac1-ordering.sqlite")

        let overdueEarly = try makeDate(year: 2026, month: 12, day: 25, hour: 18, minute: 0, tz: shanghaiTZ)
        let overdueTied = try makeDate(year: 2026, month: 12, day: 26, hour: 9, minute: 0, tz: shanghaiTZ)
        let dueTodayEarlier = try makeDate(year: 2026, month: 12, day: 26, hour: 16, minute: 0, tz: shanghaiTZ)
        let dueTodayLater = try makeDate(year: 2026, month: 12, day: 26, hour: 20, minute: 0, tz: shanghaiTZ)
        let tomorrowFuture = try makeDate(year: 2026, month: 12, day: 27, hour: 9, minute: 0, tz: shanghaiTZ)

        let mOverdueEarly = try createDueMatter(in: store, title: "补发昨晚照片", triggerAt: overdueEarly, requestPrefix: "m1")
        let mTieA = try createDueMatter(in: store, title: "九点回消息A", triggerAt: overdueTied, requestPrefix: "m2")
        let mTieB = try createDueMatter(in: store, title: "九点回消息B", triggerAt: overdueTied, requestPrefix: "m3")
        let mDueToday1 = try createDueMatter(in: store, title: "下午四点寄快递", triggerAt: dueTodayEarlier, requestPrefix: "m4")
        let mDueToday2 = try createDueMatter(in: store, title: "今晚八点发相册", triggerAt: dueTodayLater, requestPrefix: "m5")
        // Out-of-window future waiting matter & done matter must NOT appear in Today due matters.
        let mFuture = try createDueMatter(in: store, title: "明早确认行程", triggerAt: tomorrowFuture, requestPrefix: "m6")
        let mDone = try createDueMatter(in: store, title: "已完成的承诺", triggerAt: overdueEarly, requestPrefix: "m7")
        _ = try store.completeMatter(MatterGuard(mDone), note: "已完成")

        let vm = TodayViewModel(store: store, clock: TodayFixedClock(date: fixedDate, timeZone: shanghaiTZ))
        XCTAssertTrue(vm.reload())

        let expectedTieOrder = [mTieA, mTieB].sorted { $0.id.uuidString < $1.id.uuidString }
        let expectedAllIds = [
            mOverdueEarly.id,
            expectedTieOrder[0].id,
            expectedTieOrder[1].id,
            mDueToday1.id,
            mDueToday2.id
        ]

        XCTAssertEqual(vm.snapshot.allDueMatters.map(\.id), expectedAllIds)
        XCTAssertEqual(vm.snapshot.topThreeMatters.map(\.id), Array(expectedAllIds.prefix(3)))
        XCTAssertTrue(vm.snapshot.hasOverflowDueMatters)
        XCTAssertEqual(vm.snapshot.overflowDueMatterCount, 2)
        XCTAssertFalse(vm.snapshot.allDueMatters.contains { $0.id == mFuture.id || $0.id == mDone.id })

        // Verify urgency labels and explainable reason + source commitment link
        XCTAssertEqual(vm.snapshot.topThreeMatters[0].urgency, .overdue)
        XCTAssertEqual(vm.snapshot.allDueMatters[3].urgency, .dueToday)
        XCTAssertTrue(vm.snapshot.topThreeMatters[0].reasonText.contains("来自原承诺"))
        XCTAssertEqual(vm.snapshot.topThreeMatters[0].matter.sourceEntryId, mOverdueEarly.sourceEntryId)
    }

    // MARK: - AC1: Inline Complete promotes #4, Snooze recalculates, Dismiss hides today ONLY without completing matter

    @MainActor
    func testAC1_CompletePromotesFourthSnoozeRecalculatesAndDismissPreservesMatterAcrossRestart() throws {
        let fileName = "ac1-actions.sqlite"
        let store = try makeStore(fileName: fileName)
        let t1 = try makeDate(year: 2026, month: 12, day: 26, hour: 8, minute: 0, tz: shanghaiTZ)
        let t2 = try makeDate(year: 2026, month: 12, day: 26, hour: 9, minute: 0, tz: shanghaiTZ)
        let t3 = try makeDate(year: 2026, month: 12, day: 26, hour: 10, minute: 0, tz: shanghaiTZ)
        let t4 = try makeDate(year: 2026, month: 12, day: 26, hour: 15, minute: 0, tz: shanghaiTZ)
        let t5 = try makeDate(year: 2026, month: 12, day: 26, hour: 19, minute: 0, tz: shanghaiTZ)

        let m1 = try createDueMatter(in: store, title: "事项一", triggerAt: t1, requestPrefix: "a1")
        let m2 = try createDueMatter(in: store, title: "事项二", triggerAt: t2, requestPrefix: "a2")
        let m3 = try createDueMatter(in: store, title: "事项三", triggerAt: t3, requestPrefix: "a3")
        let m4 = try createDueMatter(in: store, title: "事项四", triggerAt: t4, requestPrefix: "a4")
        let m5 = try createDueMatter(in: store, title: "事项五", triggerAt: t5, requestPrefix: "a5")

        let matterVM = MatterViewModel(store: store, clock: TodayFixedClock(date: fixedDate, timeZone: shanghaiTZ))
        let todayVM = TodayViewModel(store: store, clock: TodayFixedClock(date: fixedDate, timeZone: shanghaiTZ))
        XCTAssertTrue(matterVM.loadMatters())
        XCTAssertTrue(todayVM.reload())
        XCTAssertEqual(todayVM.snapshot.topThreeMatters.map(\.id), [m1.id, m2.id, m3.id])

        // 1. Complete m1 -> m4 immediately promotes into top 3!
        XCTAssertNotNil(matterVM.complete(matterId: m1.id, note: "首页内联完成"))
        XCTAssertTrue(todayVM.reload())
        XCTAssertEqual(todayVM.snapshot.allDueMatters.count, 4)
        XCTAssertEqual(todayVM.snapshot.topThreeMatters.map(\.id), [m2.id, m3.id, m4.id])

        // 2. Snooze m2 for 2 hours -> leaves Today immediately, m5 promotes into top 3!
        XCTAssertNotNil(matterVM.snooze(matterId: m2.id, until: fixedDate.addingTimeInterval(7200)))
        XCTAssertTrue(todayVM.reload())
        XCTAssertEqual(todayVM.snapshot.allDueMatters.count, 3)
        XCTAssertEqual(todayVM.snapshot.topThreeMatters.map(\.id), [m3.id, m4.id, m5.id])
        XCTAssertFalse(todayVM.snapshot.hasOverflowDueMatters)

        // 3. Dismiss m3 ("今天先不看") -> disappears from Today, STILL pending in matters store!
        XCTAssertTrue(todayVM.dismissMatterForToday(matterId: m3.id))
        XCTAssertEqual(todayVM.snapshot.allDueMatters.map(\.id), [m4.id, m5.id])
        let persistedM3 = try XCTUnwrap(store.fetchMatter(id: m3.id))
        XCTAssertEqual(persistedM3.state, .pending, "Dismissing from Today must NEVER complete or alter underlying matter")

        // Cold restart on SAME day -> m3 stays hidden from Today while remaining pending in Matters!
        let reopenedSameDay = try makeStore(fileName: fileName, date: fixedDate)
        let vmSameDay = TodayViewModel(store: reopenedSameDay, clock: TodayFixedClock(date: fixedDate, timeZone: shanghaiTZ))
        XCTAssertTrue(vmSameDay.reload())
        XCTAssertEqual(vmSameDay.snapshot.allDueMatters.map(\.id), [m4.id, m5.id])
        XCTAssertEqual(try reopenedSameDay.fetchMatter(id: m3.id)?.state, .pending)

        // Next local day -> yesterday's dismissal expires, m3 returns as overdue!
        let nextDay = try makeDate(year: 2026, month: 12, day: 27, hour: 9, minute: 0, tz: shanghaiTZ)
        let reopenedNextDay = try makeStore(fileName: fileName, date: nextDay)
        let vmNextDay = TodayViewModel(store: reopenedNextDay, clock: TodayFixedClock(date: nextDay, timeZone: shanghaiTZ))
        XCTAssertTrue(vmNextDay.reload())
        XCTAssertTrue(vmNextDay.snapshot.allDueMatters.contains { $0.id == m3.id })
    }

    // MARK: - AC2: Quiet empty state, Quick Coffee works, Hide/Restore card preserves all underlying data

    @MainActor
    func testAC2_QuietEmptyStateQuickCoffeeAndHideRestoreCardPreservesUnderlyingData() throws {
        let fileName = "ac2-empty-hide.sqlite"
        let store = try makeStore(fileName: fileName)
        let clock = TodayFixedClock(date: fixedDate, timeZone: shanghaiTZ)

        // Seed 1 quick coffee + 1 place to verify hiding cards NEVER loses underlying data.
        let coffeeVM = QuickCoffeeViewModel(store: store, clock: clock)
        XCTAssertNotNil(coffeeVM.recordTap(requestId: "ac2-coffee-1"))
        _ = try store.createPlace(name: "蓝瓶咖啡", city: "上海", source: .empty)

        let todayVM = TodayViewModel(store: store, clock: clock)
        XCTAssertTrue(todayVM.reload())
        XCTAssertTrue(todayVM.snapshot.allDueMatters.isEmpty)
        XCTAssertTrue(todayVM.snapshot.topThreeMatters.isEmpty)
        XCTAssertEqual(todayVM.snapshot.visiblePinnedCards.count, 6)

        // Hide quickCoffee & placesSummary cards -> persisted across cold restart, underlying data untouched!
        XCTAssertTrue(todayVM.setPinnedCardHidden(.quickCoffee, isHidden: true))
        XCTAssertTrue(todayVM.setPinnedCardHidden(.placesSummary, isHidden: true))
        XCTAssertEqual(todayVM.snapshot.visiblePinnedCards.count, 4)
        XCTAssertEqual(Set(todayVM.snapshot.hiddenPinnedCards.map(\.kind)), Set([.quickCoffee, .placesSummary]))

        let reopened = try makeStore(fileName: fileName)
        let reopenedVM = TodayViewModel(store: reopened, clock: clock)
        XCTAssertTrue(reopenedVM.reload())
        XCTAssertEqual(reopenedVM.snapshot.visiblePinnedCards.count, 4)
        XCTAssertEqual(try reopened.fetchQuickCoffeeLogs().count, 1, "Hiding quick coffee card must NEVER delete coffee logs")
        XCTAssertEqual(try reopened.fetchPlaces().count, 1, "Hiding places card must NEVER delete places")

        // Restore hidden cards -> reappear in original positions
        XCTAssertTrue(reopenedVM.setPinnedCardHidden(.quickCoffee, isHidden: false))
        XCTAssertEqual(reopenedVM.snapshot.visiblePinnedCards.first?.kind, .quickCoffee)
    }

    // MARK: - AC6: Low-frequency 「那年今日」 matches past years, excludes hidden, disable & mute range persist across restart

    @MainActor
    func testAC6_OnThisDayMatchesPastYearExcludesHiddenDisableAndMuteRangePersistAcrossRestart() throws {
        let fileName = "ac6-on-this-day.sqlite"
        let store = try makeStore(fileName: fileName)
        let clock = TodayFixedClock(date: fixedDate, timeZone: shanghaiTZ)

        // Seed past-year entries on Dec 26 (2025 & 2024), one hidden entry on 2025-12-26,
        // one current-year entry on 2026-12-26, and one different-day entry on 2025-12-25.
        let y2025 = try makeDate(year: 2025, month: 12, day: 26, hour: 10, minute: 15, tz: shanghaiTZ)
        let y2024 = try makeDate(year: 2024, month: 12, day: 26, hour: 19, minute: 30, tz: shanghaiTZ)
        let y2025Hidden = try makeDate(year: 2025, month: 12, day: 26, hour: 21, minute: 0, tz: shanghaiTZ)
        let y2025OtherDay = try makeDate(year: 2025, month: 12, day: 25, hour: 12, minute: 0, tz: shanghaiTZ)

        let e2025 = try store.saveCapture(rawText: "去年今天在海边散步", requestId: "otd-2025", occurrence: .instant(y2025)).entry
        let e2024 = try store.saveCapture(rawText: "两年前今天去吃了火锅", requestId: "otd-2024", occurrence: .instant(y2024)).entry
        let eHidden = try store.saveCapture(rawText: "去年今天被隐藏的记录", requestId: "otd-hidden", occurrence: .instant(y2025Hidden)).entry
        _ = try store.setEntryReviewMetadata(entryId: eHidden.id, visibility: .privateOnly, curation: .hidden)
        _ = try store.saveCapture(rawText: "今年今天的记录", requestId: "otd-2026", occurrence: .instant(fixedDate))
        _ = try store.saveCapture(rawText: "去年昨天的记录", requestId: "otd-other", occurrence: .instant(y2025OtherDay))

        // Also create 4 due matters + customize pinned card order to prove 「那年今日」 does NOT touch either!
        for i in 1...4 {
            _ = try createDueMatter(
                in: store,
                title: "到期事项 \(i)",
                triggerAt: fixedDate.addingTimeInterval(TimeInterval(-600 * i)),
                requestPrefix: "ac6-m\(i)"
            )
        }

        let todayVM = TodayViewModel(store: store, clock: clock)
        XCTAssertTrue(todayVM.reload())
        XCTAssertTrue(todayVM.movePinnedCard(.placesSummary, direction: .up))
        let customOrder = todayVM.snapshot.pinnedCards.map(\.kind)

        XCTAssertTrue(todayVM.snapshot.isOnThisDayVisible)
        XCTAssertEqual(todayVM.snapshot.onThisDayEntries.map(\.id), [e2025.id, e2024.id])
        XCTAssertEqual(todayVM.snapshot.onThisDayEntries.map(\.yearsAgo), [1, 2])
        XCTAssertEqual(todayVM.snapshot.topThreeMatters.count, 3, "On This Day must NEVER consume Top-3 priority slots")
        XCTAssertEqual(todayVM.snapshot.pinnedCards.map(\.kind), customOrder, "On This Day must NEVER change pinned card order")

        // Invalid mute range (end < start) rejected!
        XCTAssertNil(
            todayVM.addOnThisDayMuteRange(
                startDay: EventCalendarDay(year: 2026, month: 12, day: 31),
                endDay: EventCalendarDay(year: 2026, month: 12, day: 20)
            )
        )
        XCTAssertNotNil(todayVM.errorMessage)

        // Add mute range covering 2026-12-20..2026-12-31 -> hidden immediately & across cold restart!
        let muteRange = try XCTUnwrap(
            todayVM.addOnThisDayMuteRange(
                startDay: EventCalendarDay(year: 2026, month: 12, day: 20),
                endDay: EventCalendarDay(year: 2026, month: 12, day: 31),
                label: "年底静默"
            )
        )
        XCTAssertFalse(todayVM.snapshot.isOnThisDayVisible)
        XCTAssertTrue(todayVM.snapshot.onThisDayEntries.isEmpty)

        // Cold restart inside mute window -> still muted!
        let reopenedMuted = try makeStore(fileName: fileName)
        let vmMuted = TodayViewModel(store: reopenedMuted, clock: clock)
        XCTAssertTrue(vmMuted.reload())
        XCTAssertFalse(vmMuted.snapshot.isOnThisDayVisible)
        XCTAssertEqual(vmMuted.snapshot.onThisDaySettings.mutedRanges.count, 1)

        // Remove mute range -> visible again!
        XCTAssertTrue(vmMuted.removeOnThisDayMuteRange(id: muteRange.id))
        XCTAssertTrue(vmMuted.snapshot.isOnThisDayVisible)
        XCTAssertEqual(vmMuted.snapshot.onThisDayEntries.count, 2)

        // Disable 「那年今日」 -> hidden & persists across cold restart!
        XCTAssertTrue(vmMuted.setOnThisDayEnabled(false))
        XCTAssertFalse(vmMuted.snapshot.isOnThisDayVisible)

        let reopenedDisabled = try makeStore(fileName: fileName)
        let vmDisabled = TodayViewModel(store: reopenedDisabled, clock: clock)
        XCTAssertTrue(vmDisabled.reload())
        XCTAssertFalse(vmDisabled.snapshot.onThisDaySettings.isEnabled)
        XCTAssertFalse(vmDisabled.snapshot.isOnThisDayVisible)
    }

    // MARK: - Free-Exploration Counterexample: Leap Day (02-29), Cross-Timezone Original Local Day & PA-21 Privacy Round-Trip

    @MainActor
    func testFreeExploration_LeapDayTimezoneBoundaryAndPrivacyExportDeletionRoundTrip() throws {
        let store = try makeStore(fileName: "free-exploration.sqlite")

        // 1. Leap day 2024-02-29 must NOT fabricate matches on 2026-02-28 or 2026-03-01, MUST match 2028-02-29!
        _ = try store.saveCapture(
            rawText: "闰年特别的一天",
            requestId: "leap-2024",
            occurrence: .dateOnly(EventCalendarDay(year: 2024, month: 2, day: 29))
        )
        XCTAssertTrue(try store.fetchOnThisDayEntries(for: EventCalendarDay(year: 2026, month: 2, day: 28)).isEmpty)
        XCTAssertTrue(try store.fetchOnThisDayEntries(for: EventCalendarDay(year: 2026, month: 3, day: 1)).isEmpty)
        let leapMatch = try store.fetchOnThisDayEntries(for: EventCalendarDay(year: 2028, month: 2, day: 29))
        XCTAssertEqual(leapMatch.count, 1)
        XCTAssertEqual(leapMatch.first?.yearsAgo, 4)

        // 2. Original timezone local day preserved: 2025-12-26 22:30 America/Los_Angeles
        //    is 2025-12-27 14:30 in Asia/Shanghai, yet its original local day is 2025-12-26!
        let laTZ = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let laNight = try makeDate(year: 2025, month: 12, day: 26, hour: 22, minute: 30, tz: laTZ)
        let laStore = try SQLiteTimelineStore(
            storageURL: tempDir.appendingPathComponent("free-exploration.sqlite"),
            clock: TodayFixedClock(date: laNight, timeZone: laTZ)
        )
        _ = try laStore.saveCapture(rawText: "洛杉矶夜晚散步", requestId: "la-night-2025", occurrence: .instant(laNight))
        let dec26Match = try store.fetchOnThisDayEntries(for: EventCalendarDay(year: 2026, month: 12, day: 26))
        XCTAssertEqual(dec26Match.map(\.rawText), ["洛杉矶夜晚散步"])
        XCTAssertTrue(try store.fetchOnThisDayEntries(for: EventCalendarDay(year: 2026, month: 12, day: 27)).isEmpty)

        // 3. PA-21 Privacy export & deletion round-trip with all 4 PA-09 tables populated
        let m = try createDueMatter(
            in: store,
            title: "隐私测试事项",
            triggerAt: fixedDate.addingTimeInterval(-300),
            requestPrefix: "priv-m"
        )
        let todayVM = TodayViewModel(store: store, clock: TodayFixedClock(date: fixedDate, timeZone: shanghaiTZ))
        XCTAssertTrue(todayVM.reload())
        XCTAssertTrue(todayVM.movePinnedCard(.spendSummary, direction: .up))
        XCTAssertTrue(todayVM.dismissMatterForToday(matterId: m.id))
        XCTAssertTrue(todayVM.setOnThisDayEnabled(false))
        XCTAssertNotNil(
            todayVM.addOnThisDayMuteRange(
                startDay: EventCalendarDay(year: 2026, month: 12, day: 20),
                endDay: EventCalendarDay(year: 2026, month: 12, day: 31)
            )
        )

        let inventory = try store.fetchPrivacyInventory()
        XCTAssertFalse(inventory.hasUnregisteredTables, "All PA-09 tables must be registered in PrivacyDataRegistry")

        let exported = try store.buildPersonalArchiveExport()
        XCTAssertEqual(exported.completeness, "complete")
        XCTAssertEqual(exported.todayPreferences.pinnedCards.count, 6)
        XCTAssertEqual(exported.todayPreferences.dismissedMatters.count, 1)
        XCTAssertEqual(exported.todayPreferences.onThisDayEnabled, false)
        XCTAssertEqual(exported.todayPreferences.onThisDayMuteRanges.count, 1)

        // Clearing importedSourcesAndCaches preserves Today preferences & discloses it in preview!
        let importedPreview = try store.previewDeletion(scope: .importedSourcesAndCaches)
        XCTAssertTrue(
            importedPreview.preservedSummary.contains("今日页布局与那年今日偏好"),
            "PA-21 importedSourcesAndCaches preview must disclose preserving Today preferences"
        )
        _ = try store.confirmDeletion(scope: .importedSourcesAndCaches)
        XCTAssertEqual(try store.fetchOnThisDaySettings().isEnabled, false)
        XCTAssertEqual(try store.fetchOnThisDaySettings().mutedRanges.count, 1)

        // Clearing allLocalData cleanly wipes all 4 PA-09 tables with foreign_keys = ON!
        _ = try store.confirmDeletion(scope: .allLocalData)
        XCTAssertEqual(try store.fetchTodayPinnedCards(), TodayPinnedCardConfig.defaults())
        XCTAssertTrue(try store.fetchDismissedMatterIds(on: EventCalendarDay(year: 2026, month: 12, day: 26)).isEmpty)
        XCTAssertEqual(try store.fetchOnThisDaySettings(), TodayOnThisDaySettings(isEnabled: true, mutedRanges: []))
    }

    // MARK: - Review Fix #4: Matters Summary Does Not Double-Count Due-Today Pending as Waiting/Snoozed

    @MainActor
    func testReviewFix4_MattersSummaryDoesNotDoubleCountDueTodayPendingAsWaitingOrSnoozed() throws {
        let store = try makeStore(fileName: "review-fix-4-matters.sqlite")
        let clock = TodayFixedClock(date: fixedDate, timeZone: shanghaiTZ)

        // 3 overdue pending + 2 due-later-today pending, 0 waiting/snoozed
        _ = try createDueMatter(in: store, title: "已到期一", triggerAt: fixedDate.addingTimeInterval(-7200), requestPrefix: "rf4-o1")
        _ = try createDueMatter(in: store, title: "已到期二", triggerAt: fixedDate.addingTimeInterval(-3600), requestPrefix: "rf4-o2")
        _ = try createDueMatter(in: store, title: "已到期三", triggerAt: fixedDate.addingTimeInterval(-1800), requestPrefix: "rf4-o3")
        _ = try createDueMatter(in: store, title: "今午到期一", triggerAt: fixedDate.addingTimeInterval(3600 * 3), requestPrefix: "rf4-d1")
        _ = try createDueMatter(in: store, title: "今晚到期二", triggerAt: fixedDate.addingTimeInterval(3600 * 7), requestPrefix: "rf4-d2")

        let todayVM = TodayViewModel(store: store, clock: clock)
        XCTAssertTrue(todayVM.reload())
        XCTAssertEqual(todayVM.snapshot.allDueMatters.count, 5)
        XCTAssertEqual(
            todayVM.snapshot.waitingAndSnoozedCount,
            0,
            "Due-later-today pending matters must NEVER be double-counted as waiting/snoozed"
        )

        // Add 1 future waiting, 1 future snoozed, and 1 already-overdue waiting -> only the 2 future ones count!
        let mWaitingFuture = try createDueMatter(in: store, title: "等回复未来", triggerAt: fixedDate.addingTimeInterval(-600), requestPrefix: "rf4-wf")
        _ = try store.setMatterWaiting(MatterGuard(mWaitingFuture), waitingOn: "小王", triggerAt: fixedDate.addingTimeInterval(86_400))

        let mSnoozedFuture = try createDueMatter(in: store, title: "稍后处理", triggerAt: fixedDate.addingTimeInterval(-600), requestPrefix: "rf4-sf")
        _ = try store.snoozeMatter(MatterGuard(mSnoozedFuture), until: fixedDate.addingTimeInterval(7200))

        let mWaitingOverdue = try createDueMatter(in: store, title: "等回复已超期", triggerAt: fixedDate.addingTimeInterval(-7200), requestPrefix: "rf4-wo")
        let pastStore = try SQLiteTimelineStore(
            storageURL: tempDir.appendingPathComponent("review-fix-4-matters.sqlite"),
            clock: TodayFixedClock(date: fixedDate.addingTimeInterval(-7200), timeZone: shanghaiTZ)
        )
        _ = try pastStore.setMatterWaiting(
            MatterGuard(mWaitingOverdue),
            waitingOn: "客服",
            triggerAt: fixedDate.addingTimeInterval(-3600)
        )

        XCTAssertTrue(todayVM.reload())
        XCTAssertEqual(todayVM.snapshot.allDueMatters.count, 6, "5 pending due + 1 overdue waiting")
        XCTAssertEqual(todayVM.snapshot.waitingAndSnoozedCount, 2, "Only the 1 future waiting + 1 future snoozed should count")
    }

    // MARK: - Review Fix #5: Weekly Review Pinned Card Isolated from Mutable ReviewScreen Period/Mode

    @MainActor
    func testReviewFix5_WeeklyReviewPinnedCardSummaryIsolatedFromMutableReviewScreenPeriodAndMode() throws {
        let store = try makeStore(fileName: "review-fix-5-weekly.sqlite")
        let clock = TodayFixedClock(date: fixedDate, timeZone: shanghaiTZ)

        // Seed 2 days inside current week (2026-12-21..2026-12-27):
        // - 2026-12-24 (private only)
        // - 2026-12-26 (shareable) + 1 quick coffee
        // Plus 1 entry earlier in December (2026-12-05, outside current week!)
        let thisWeekPrivateDay = try makeDate(year: 2026, month: 12, day: 24, hour: 11, minute: 0, tz: shanghaiTZ)
        let earlierMonthDay = try makeDate(year: 2026, month: 12, day: 5, hour: 14, minute: 0, tz: shanghaiTZ)

        _ = try store.saveCapture(rawText: "本周私密记录", requestId: "rf5-w1", occurrence: .instant(thisWeekPrivateDay))
        let shareableEntry = try store.saveCapture(rawText: "本周可分享记录", requestId: "rf5-w2", occurrence: .instant(fixedDate)).entry
        _ = try store.setEntryReviewMetadata(entryId: shareableEntry.id, visibility: .shareable, curation: .normal)
        _ = try store.recordQuickCoffee(requestId: "rf5-coffee-1", caffeineMg: nil)
        _ = try store.saveCapture(rawText: "本月初的旧记录", requestId: "rf5-m1", occurrence: .instant(earlierMonthDay))

        // Switch StageReviewViewModel to monthly + shareable (simulating user browsing ReviewScreen).
        let stageVM = StageReviewViewModel(store: store, clock: clock)
        stageVM.selectPreset(.monthly)
        stageVM.selectMode(.shareable)
        XCTAssertEqual(stageVM.preset, .monthly)
        XCTAssertEqual(stageVM.mode, .shareable)
        XCTAssertEqual(stageVM.summary?.metric(for: .recordedDays).countValue, 1, "Shareable monthly only sees the 1 shareable entry")
        XCTAssertNil(stageVM.summary?.metric(for: .coffeeCups).countValue, "Shareable mode excludes private quick coffee")

        // TodaySnapshot MUST compute its own immutable current-week .personal StageReviewSummary!
        let todayVM = TodayViewModel(store: store, clock: clock)
        XCTAssertTrue(todayVM.reload())
        let weekly = try XCTUnwrap(todayVM.snapshot.currentWeekSummary, "TodaySnapshot must provide dedicated current-week summary")
        XCTAssertEqual(weekly.preset, .weekly)
        XCTAssertEqual(weekly.mode, .personal)
        XCTAssertEqual(weekly.range, StageReviewRange.week(containing: EventCalendarDay(year: 2026, month: 12, day: 26)))
        XCTAssertEqual(weekly.metric(for: .recordedDays).countValue, 2, "Current week personal has 2 days (Dec 24 & Dec 26), NOT Dec 5 and NOT shareable-only 1 day")
        XCTAssertEqual(weekly.metric(for: .coffeeCups).countValue, 1, "Current week personal includes quick coffee")
    }

    // MARK: - Review Fix #2: Today Quick-Capture Stable Client requestId Retry Idempotency

    @MainActor
    func testReviewFix2_DirectNoteRetryWithStableRequestIdIsIdempotentAndFreshIdCreatesNewEntry() throws {
        let faultInjector = WriteFaultInjector(remainingFailures: 1)
        let clock = TodayFixedClock(date: fixedDate, timeZone: shanghaiTZ)
        let store = try SQLiteTimelineStore(
            storageURL: tempDir.appendingPathComponent("review-fix-2-idempotency.sqlite"),
            clock: clock,
            faultInjector: faultInjector
        )
        let timelineVM = TimelineViewModel(store: store, clock: clock)
        timelineVM.draftText = "时光页未提交草稿"

        let stableRequestId = "today-quick-\(UUID().uuidString)"

        // 1. First attempt hits injected disk write failure -> returns nil, leaves Timeline draft intact.
        XCTAssertNil(timelineVM.submitDirectNote("地铁口买了一杯美式", requestId: stableRequestId))
        XCTAssertNotNil(timelineVM.saveErrorMessage)
        XCTAssertEqual(timelineVM.entries.count, 0)
        XCTAssertEqual(timelineVM.draftText, "时光页未提交草稿")

        // 2. Retry with the SAME stable client requestId -> succeeds cleanly with 1 entry.
        let firstSuccess = try XCTUnwrap(timelineVM.submitDirectNote("地铁口买了一杯美式", requestId: stableRequestId))
        XCTAssertFalse(firstSuccess.wasDeduplicated)
        XCTAssertNil(timelineVM.saveErrorMessage)
        XCTAssertEqual(timelineVM.entries.count, 1)

        // 3. Replaying the SAME requestId again -> deduplicated, never duplicates!
        let replayed = try XCTUnwrap(timelineVM.submitDirectNote("地铁口买了一杯美式", requestId: stableRequestId))
        XCTAssertTrue(replayed.wasDeduplicated)
        XCTAssertEqual(replayed.entry.id, firstSuccess.entry.id)
        XCTAssertEqual(timelineVM.entries.count, 1)

        // 4. Rotated fresh requestId after success -> deliberate second note creates a distinct entry!
        let nextRequestId = "today-quick-\(UUID().uuidString)"
        let secondNote = try XCTUnwrap(timelineVM.submitDirectNote("地铁口买了一杯美式", requestId: nextRequestId))
        XCTAssertFalse(secondNote.wasDeduplicated)
        XCTAssertNotEqual(secondNote.entry.id, firstSuccess.entry.id)
        XCTAssertEqual(timelineVM.entries.count, 2)
    }

    // MARK: - Review Fix #7: Spend Summary Pinned Card Multi-Currency & Collection Timestamp

    func testReviewFix7_SpendSummaryCardRendersAllCurrenciesAndObservedAtTimestamp() {
        let provenance = SpaceProvenance(
            sourceInstance: "spaces-mcp/0.8.0/synth",
            spaceId: "finance",
            scopeId: "expense",
            categoryKey: "expense",
            entryId: "exp-1",
            fingerprint: "abc1234567890",
            observedAt: "2026-12-26T04:34:00Z"
        )
        let rowCNY = SpendAuditRow(
            provenance: provenance,
            spaceName: "财务",
            title: "午饭",
            category: "餐饮",
            date: EventCalendarDay(year: 2026, month: 12, day: 26),
            currency: "CNY",
            rawAmountCents: 28600,
            effectiveAmountCents: 28600,
            classification: .includedActual,
            reasonText: "已核"
        )
        let rowUSD = SpendAuditRow(
            provenance: SpaceProvenance(
                sourceInstance: "spaces-mcp/0.8.0/synth",
                spaceId: "finance",
                scopeId: "expense",
                categoryKey: "expense",
                entryId: "exp-2",
                fingerprint: "def1234567890",
                observedAt: "2026-12-26T05:10:00Z"
            ),
            spaceName: "财务",
            title: "云服务",
            category: "工具",
            date: EventCalendarDay(year: 2026, month: 12, day: 26),
            currency: "USD",
            rawAmountCents: 1250,
            effectiveAmountCents: 1250,
            classification: .includedActual,
            reasonText: "已核"
        )
        let cnySummary = SpendCurrencySummary(
            currency: "CNY",
            effectiveActualCents: 28600,
            includedRowCount: 1,
            linkedRowCount: 0,
            excludedRowCount: 0,
            anomalyRowCount: 0,
            unlinkedCandidateCents: 0,
            unlinkedCandidateCount: 0,
            rows: [rowCNY]
        )
        let usdSummary = SpendCurrencySummary(
            currency: "USD",
            effectiveActualCents: 1250,
            includedRowCount: 1,
            linkedRowCount: 0,
            excludedRowCount: 0,
            anomalyRowCount: 0,
            unlinkedCandidateCents: 0,
            unlinkedCandidateCount: 0,
            rows: [rowUSD]
        )
        let snapshot = SpendReconciliationSnapshot(
            coverage: SpendCoverageWindow(
                startDay: EventCalendarDay(year: 2026, month: 12, day: 26),
                endDay: EventCalendarDay(year: 2026, month: 12, day: 26),
                distinctDayCount: 1,
                undatedRowCount: 0,
                hasEntriesBeforeBoundary: false
            ),
            currencySummaries: [cnySummary, usdSummary],
            allRows: [rowCNY, rowUSD],
            availableCurrencies: ["CNY", "USD"],
            availableCategories: ["餐饮", "工具"],
            unlinkedCandidates: [],
            linkedCandidates: [],
            anomalies: [],
            budgetRollups: [],
            totalSourceExpenseCount: 2
        )

        let copy = TodayPinnedCardCopy.spendSummary(snapshot: snapshot, timeZone: shanghaiTZ)
        XCTAssertTrue(copy.mainValue.contains("¥286.00"), "Must display CNY total: \(copy.mainValue)")
        XCTAssertTrue(copy.mainValue.contains("$12.50"), "Must display USD total without truncating: \(copy.mainValue)")
        XCTAssertTrue(copy.sourceNote.contains("已导入范围 2 条"), "Must disclose imported scope: \(copy.sourceNote)")
        XCTAssertTrue(copy.sourceNote.contains("采集时间"), "Must display collection timestamp label: \(copy.sourceNote)")
        XCTAssertTrue(copy.sourceNote.contains("2026-12-26 13:10"), "Must format latest observedAt in local TZ: \(copy.sourceNote)")
    }
}
