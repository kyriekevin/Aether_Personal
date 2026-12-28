import XCTest
import PersonalCore

private struct StageReviewFixedClock: TimelineClock {
    let date: Date
    let timeZone: TimeZone

    func now() -> Date { date }
    func currentTimeZone() -> TimeZone { timeZone }
}

final class StageReviewTests: XCTestCase {
    private var tempDir: URL!
    private var shanghaiTZ: TimeZone!
    private var baseDate: Date!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("personal-pa31-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        shanghaiTZ = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        baseDate = try makeDate(2026, 12, 26, 12, 34)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    private func makeDate(
        _ year: Int,
        _ month: Int,
        _ day: Int,
        _ hour: Int,
        _ minute: Int,
        timeZone: TimeZone? = nil
    ) throws -> Date {
        var comps = DateComponents()
        comps.calendar = Calendar(identifier: .gregorian)
        comps.timeZone = timeZone ?? shanghaiTZ
        comps.year = year
        comps.month = month
        comps.day = day
        comps.hour = hour
        comps.minute = minute
        return try XCTUnwrap(comps.date)
    }

    private func makeClock(at date: Date? = nil, timeZone: TimeZone? = nil) -> StageReviewFixedClock {
        StageReviewFixedClock(date: date ?? baseDate, timeZone: timeZone ?? shanghaiTZ)
    }

    private func makeStore(
        fileName: String = "pa31.sqlite",
        clock: StageReviewFixedClock? = nil,
        faultInjector: WriteFaultInjector = WriteFaultInjector()
    ) throws -> SQLiteTimelineStore {
        try SQLiteTimelineStore(
            storageURL: tempDir.appendingPathComponent(fileName),
            clock: clock ?? makeClock(),
            faultInjector: faultInjector
        )
    }

    // MARK: - AC1 & AC2: Weekly review deterministic totals, source drill-down, live edit/undo & revert restore

    @MainActor
    func testSlice0_WeeklyReviewDrillsDownToSourcesUpdatesOnEditOrUndoAndRestoresOnRevert() throws {
        let store = try makeStore(fileName: "slice0-ac1-ac2.sqlite")

        // Day 2026-12-26 (Sat, inside Mon–Sun week 2026-12-21..2026-12-27):
        // Lunch ¥286.00 (28600 fen) + 1 cup coffee + completed promise matter
        let lunchReceipt = try store.saveCapture(
            rawText: "午饭我付了 286，另喝一杯冰美式，今晚把照片发给朋友",
            requestId: "pa31-lunch-26",
            occurrence: .instant(try makeDate(2026, 12, 26, 12, 34))
        )
        let lunchAdded = try store.addLocalResults(
            entryId: lunchReceipt.entry.id,
            drafts: [
                LocalResultDraft(kind: .expenseCandidate(amountCents: 28600)),
                LocalResultDraft(kind: .coffee(cups: 1)),
                LocalResultDraft(kind: .promise(text: "今晚把照片发给朋友"))
            ],
            requestId: "pa31-lunch-add"
        )
        let lunchConfirm = try store.confirmLocalResults(
            entryId: lunchReceipt.entry.id,
            items: lunchAdded.results.map(LocalResultGuard.init),
            requestId: "pa31-lunch-confirm"
        )
        let coffeeResult = try XCTUnwrap(lunchConfirm.confirmedResults.first { $0.category == .coffee })
        let promiseResult = try XCTUnwrap(lunchConfirm.confirmedResults.first { $0.category == .promise })
        let promoted = try store.promotePromise(localResultId: promiseResult.id)
        let completedMatter = try store.completeMatter(MatterGuard(promoted.matter), note: "照片已发给朋友")

        // Day 2026-12-24 (Thu, inside the same week): ¥79.00 (7900 fen) book expense
        let bookReceipt = try store.saveCapture(
            rawText: "圣诞前买了一本设计书 79 元",
            requestId: "pa31-book-24",
            occurrence: .dateOnly(EventCalendarDay(year: 2026, month: 12, day: 24))
        )
        let bookAdded = try store.addLocalResults(
            entryId: bookReceipt.entry.id,
            drafts: [LocalResultDraft(kind: .expenseCandidate(amountCents: 7900))],
            requestId: "pa31-book-add"
        )
        _ = try store.confirmLocalResults(
            entryId: bookReceipt.entry.id,
            items: bookAdded.results.map(LocalResultGuard.init),
            requestId: "pa31-book-confirm"
        )

        // Unconfirmed suggestion on 2026-12-23 must NOT be counted in spend or coffee!
        let draftOnlyReceipt = try store.saveCapture(
            rawText: "路过书店看中一本画册 120 元（尚未确认）",
            requestId: "pa31-draft-23",
            occurrence: .dateOnly(EventCalendarDay(year: 2026, month: 12, day: 23))
        )
        _ = try store.addLocalResults(
            entryId: draftOnlyReceipt.entry.id,
            drafts: [
                LocalResultDraft(kind: .expenseCandidate(amountCents: 12000)),
                LocalResultDraft(kind: .coffee(cups: 2))
            ],
            requestId: "pa31-draft-add"
        )

        let reviewVM = StageReviewViewModel(store: store, clock: makeClock())
        XCTAssertTrue(reviewVM.reload())
        let summary = try XCTUnwrap(reviewVM.summary)

        // Exact weekly window [2026-12-21, 2026-12-28)
        XCTAssertEqual(summary.range.startDay, EventCalendarDay(year: 2026, month: 12, day: 21))
        XCTAssertEqual(summary.range.endDay, EventCalendarDay(year: 2026, month: 12, day: 28))
        XCTAssertEqual(summary.range.displayTitle(for: .weekly), "2026-12-21 至 2026-12-27")

        // AC1: exact deterministic metrics (unconfirmed suggestions excluded from spend/coffee, entry still counts as a recorded day)
        let spendMetric = summary.metric(for: .spendCandidateTotal)
        XCTAssertEqual(spendMetric.valueCents, 36500, "28600 + 7900 = 36500 CNY fen")
        XCTAssertEqual(spendMetric.formattedValue, "¥365.00")
        XCTAssertEqual(Set(spendMetric.sourceRecords.compactMap(\.entryId)), Set([lunchReceipt.entry.id, bookReceipt.entry.id]))
        XCTAssertTrue(spendMetric.basisDescription.contains("整数分"))

        let coffeeMetric = summary.metric(for: .coffeeCups)
        XCTAssertEqual(coffeeMetric.countValue, 1)
        XCTAssertEqual(coffeeMetric.sourceRecords.map(\.entryId), [lunchReceipt.entry.id])

        let commitmentsMetric = summary.metric(for: .completedCommitments)
        XCTAssertEqual(commitmentsMetric.countValue, 1)
        XCTAssertEqual(commitmentsMetric.sourceRecords.map(\.entryId), [lunchReceipt.entry.id])

        let daysMetric = summary.metric(for: .recordedDays)
        XCTAssertEqual(daysMetric.countValue, 3)
        XCTAssertEqual(
            Set(daysMetric.sourceRecords.compactMap(\.entryId)),
            Set([lunchReceipt.entry.id, bookReceipt.entry.id, draftOnlyReceipt.entry.id])
        )

        // AC2: Undo coffee -> coffee drops to missing (nil, never 0); move book out of week -> spend drops to 28600 & days to 2;
        // reopen matter -> completed commitments drops to nil
        _ = try store.undoLocalResult(LocalResultGuard(coffeeResult))
        _ = try store.correctEntryDate(
            id: bookReceipt.entry.id,
            occurrence: .dateOnly(EventCalendarDay(year: 2026, month: 12, day: 10))
        )
        let reopenedMatter = try store.reopenMatter(MatterGuard(completedMatter))

        XCTAssertTrue(reviewVM.reload())
        let updated = try XCTUnwrap(reviewVM.summary)
        XCTAssertEqual(updated.metric(for: .spendCandidateTotal).valueCents, 28600)
        XCTAssertNil(updated.metric(for: .coffeeCups).countValue, "Missing coffee must be nil (缺值不等于零)")
        XCTAssertEqual(updated.metric(for: .coffeeCups).formattedValue, "暂无记录")
        XCTAssertNil(updated.metric(for: .completedCommitments).countValue)
        XCTAssertEqual(updated.metric(for: .completedCommitments).formattedValue, "暂无记录")
        XCTAssertEqual(updated.metric(for: .recordedDays).countValue, 2)

        // AC2: Revert date correction & re-complete matter -> spend, commitments & recorded days restore immediately
        _ = try store.undoCorrection(id: bookReceipt.entry.id)
        _ = try store.completeMatter(MatterGuard(reopenedMatter), note: "再次确认已完成")
        XCTAssertTrue(reviewVM.reload())
        let reverted = try XCTUnwrap(reviewVM.summary)
        XCTAssertEqual(reverted.metric(for: .spendCandidateTotal).valueCents, 36500)
        XCTAssertEqual(reverted.metric(for: .completedCommitments).countValue, 1)
        XCTAssertEqual(reverted.metric(for: .recordedDays).countValue, 3)
    }

    // MARK: - AC1 + Quick Coffee: Quick coffee + manual coffee counted cleanly without double-counting; undone excluded

    @MainActor
    func testAC1_QuickCoffeeAndManualCoffeeCombinedWithoutDoubleCounting() throws {
        let coffeeClock = makeClock(at: try makeDate(2026, 12, 25, 9, 15))
        let store = try makeStore(fileName: "ac1-coffee.sqlite", clock: coffeeClock)

        // 2 quick coffee logs on 2026-12-25 (1 kept confirmed, 1 undone)
        let quick1 = try store.recordQuickCoffee(requestId: "pa31-qc-1", caffeineMg: 95)
        let quick2 = try store.recordQuickCoffee(requestId: "pa31-qc-2", caffeineMg: nil)
        _ = try store.undoQuickCoffee(id: quick2.log.id)

        // 1 manual entry with 2 confirmed cups on 2026-12-26
        let entry = try store.saveCapture(
            rawText: "和朋友喝了两杯手冲",
            requestId: "pa31-manual-coffee-26",
            occurrence: .instant(try makeDate(2026, 12, 26, 15, 0))
        )
        let added = try store.addLocalResults(
            entryId: entry.entry.id,
            drafts: [LocalResultDraft(kind: .coffee(cups: 2))],
            requestId: "pa31-manual-coffee-add"
        )
        _ = try store.confirmLocalResults(
            entryId: entry.entry.id,
            items: added.results.map(LocalResultGuard.init),
            requestId: "pa31-manual-coffee-confirm"
        )

        let reviewVM = StageReviewViewModel(store: store, clock: makeClock())
        XCTAssertTrue(reviewVM.reload())
        let personal = try XCTUnwrap(reviewVM.summary)

        // Personal mode: 1 confirmed quick + 2 confirmed manual = 3 cups, 2 recorded days (Dec 25 & Dec 26)
        XCTAssertEqual(personal.metric(for: .coffeeCups).countValue, 3)
        XCTAssertEqual(personal.metric(for: .coffeeCups).sourceRecords.count, 2)
        XCTAssertTrue(personal.metric(for: .coffeeCups).sourceRecords.contains { $0.id == "quick-coffee-\(quick1.log.id.uuidString)" })
        XCTAssertEqual(personal.metric(for: .recordedDays).countValue, 2)

        // Undoing quick1 drops coffee count to 2 cups and recorded days to 1 immediately
        _ = try store.undoQuickCoffee(id: quick1.log.id)
        XCTAssertTrue(reviewVM.reload())
        let afterUndo = try XCTUnwrap(reviewVM.summary)
        XCTAssertEqual(afterUndo.metric(for: .coffeeCups).countValue, 2)
        XCTAssertEqual(afterUndo.metric(for: .recordedDays).countValue, 1)
    }

    // MARK: - AC3: Half-open custom range [2026-12-24, 2026-12-26), hidden & privateOnly excluded in shareable mode, persists across cold restart

    @MainActor
    func testAC3_CustomHalfOpenRangeAndHiddenOrPrivateExcludedFromShareableVersionAcrossRestart() throws {
        let dbFile = "ac3-custom-visibility.sqlite"
        let store = try makeStore(fileName: dbFile)

        func addConfirmedSpendEntry(
            day: EventCalendarDay,
            text: String,
            cents: Int,
            cups: Int? = nil,
            requestPrefix: String
        ) throws -> UUID {
            let receipt = try store.saveCapture(
                rawText: text,
                requestId: "\(requestPrefix)-cap",
                occurrence: .dateOnly(day)
            )
            var drafts = [LocalResultDraft(kind: .expenseCandidate(amountCents: cents))]
            if let cups {
                drafts.append(LocalResultDraft(kind: .coffee(cups: cups)))
            }
            let added = try store.addLocalResults(
                entryId: receipt.entry.id,
                drafts: drafts,
                requestId: "\(requestPrefix)-add"
            )
            _ = try store.confirmLocalResults(
                entryId: receipt.entry.id,
                items: added.results.map(LocalResultGuard.init),
                requestId: "\(requestPrefix)-confirm"
            )
            return receipt.entry.id
        }

        // Before start boundary: 2026-12-23 -> MUST BE EXCLUDED from [2026-12-24, 2026-12-26)
        let dec23Id = try addConfirmedSpendEntry(
            day: EventCalendarDay(year: 2026, month: 12, day: 23),
            text: "12月23日记录（区间前边界外）",
            cents: 5000,
            cups: 1,
            requestPrefix: "dec23"
        )
        _ = try store.setEntryReviewMetadata(entryId: dec23Id, visibility: .shareable, curation: .featured)

        // Inside range: 2026-12-24 Shareable + Featured
        let dec24ShareableId = try addConfirmedSpendEntry(
            day: EventCalendarDay(year: 2026, month: 12, day: 24),
            text: "12月24日平安夜晚餐（可分享精选）",
            cents: 18000,
            cups: 1,
            requestPrefix: "dec24-share"
        )
        _ = try store.setEntryReviewMetadata(entryId: dec24ShareableId, visibility: .shareable, curation: .featured)

        // Inside range: 2026-12-25 PrivateOnly (explicitly private)
        let dec25PrivateId = try addConfirmedSpendEntry(
            day: EventCalendarDay(year: 2026, month: 12, day: 25),
            text: "12月25日私密支出（仅自己看）",
            cents: 9900,
            cups: 2,
            requestPrefix: "dec25-priv"
        )
        _ = try store.setEntryReviewMetadata(entryId: dec25PrivateId, visibility: .privateOnly, curation: .featured)

        // Inside range: 2026-12-25 Hidden (even though marked shareable, hidden MUST ALWAYS be excluded!)
        let dec25HiddenId = try addConfirmedSpendEntry(
            day: EventCalendarDay(year: 2026, month: 12, day: 25),
            text: "12月25日已隐藏记录",
            cents: 4200,
            cups: 1,
            requestPrefix: "dec25-hidden"
        )
        _ = try store.setEntryReviewMetadata(entryId: dec25HiddenId, visibility: .shareable, curation: .hidden)

        // Right boundary: 2026-12-26 -> MUST BE STRICTLY EXCLUDED because range is half-open [2026-12-24, 2026-12-26)
        let dec26RightBoundaryId = try addConfirmedSpendEntry(
            day: EventCalendarDay(year: 2026, month: 12, day: 26),
            text: "12月26日记录（右开边界外）",
            cents: 28600,
            cups: 1,
            requestPrefix: "dec26-right"
        )
        _ = try store.setEntryReviewMetadata(entryId: dec26RightBoundaryId, visibility: .shareable, curation: .featured)

        let reviewVM = StageReviewViewModel(store: store, clock: makeClock())

        // Invalid custom range (start >= end) must be rejected cleanly
        XCTAssertFalse(
            reviewVM.applyCustomRange(
                startDay: EventCalendarDay(year: 2026, month: 12, day: 26),
                endDay: EventCalendarDay(year: 2026, month: 12, day: 26)
            )
        )
        XCTAssertNotNil(reviewVM.errorMessage)

        // Valid custom range [2026-12-24, 2026-12-26) in personal mode:
        // Includes dec24Shareable (18000, 1 cup) + dec25Private (9900, 2 cups);
        // Excludes dec23, dec26 (out of half-open range), and dec25Hidden (hidden)!
        XCTAssertTrue(
            reviewVM.applyCustomRange(
                startDay: EventCalendarDay(year: 2026, month: 12, day: 24),
                endDay: EventCalendarDay(year: 2026, month: 12, day: 26)
            )
        )
        let personalSummary = try XCTUnwrap(reviewVM.summary)
        XCTAssertEqual(personalSummary.range.halfOpenNotation, "[2026-12-24, 2026-12-26)")
        XCTAssertEqual(personalSummary.metric(for: .spendCandidateTotal).valueCents, 27900)
        XCTAssertEqual(personalSummary.metric(for: .coffeeCups).countValue, 3)
        XCTAssertEqual(personalSummary.metric(for: .recordedDays).countValue, 2)
        XCTAssertEqual(personalSummary.excludedHiddenCount, 1)
        XCTAssertEqual(personalSummary.excludedPrivateCount, 0)
        XCTAssertEqual(Set(personalSummary.featuredEntries.map(\.entryId)), Set([dec24ShareableId, dec25PrivateId]))

        // Switch to shareable mode: excludes BOTH dec25Hidden AND dec25Private!
        reviewVM.selectMode(.shareable)
        let shareableSummary = try XCTUnwrap(reviewVM.summary)
        XCTAssertEqual(shareableSummary.metric(for: .spendCandidateTotal).valueCents, 18000)
        XCTAssertEqual(shareableSummary.metric(for: .coffeeCups).countValue, 1)
        XCTAssertEqual(shareableSummary.metric(for: .recordedDays).countValue, 1)
        XCTAssertEqual(shareableSummary.excludedHiddenCount, 1)
        XCTAssertEqual(shareableSummary.excludedPrivateCount, 1)
        XCTAssertEqual(shareableSummary.featuredEntries.map(\.entryId), [dec24ShareableId])
        XCTAssertEqual(shareableSummary.metric(for: .spendCandidateTotal).sourceRecords.map(\.entryId), [dec24ShareableId])
        XCTAssertFalse(
            shareableSummary.metric(for: .recordedDays).sourceRecords.contains { $0.entryId == dec25PrivateId || $0.entryId == dec25HiddenId }
        )

        // Cold restart: reopen fresh SQLiteTimelineStore and verify visibility & curation persisted!
        let reopened = try makeStore(fileName: dbFile)
        XCTAssertEqual(try reopened.fetchEntryReviewMetadata(entryId: dec24ShareableId).visibility, .shareable)
        XCTAssertEqual(try reopened.fetchEntryReviewMetadata(entryId: dec24ShareableId).curation, .featured)
        XCTAssertEqual(try reopened.fetchEntryReviewMetadata(entryId: dec25PrivateId).visibility, .privateOnly)
        XCTAssertEqual(try reopened.fetchEntryReviewMetadata(entryId: dec25HiddenId).curation, .hidden)

        let relaunchedVM = StageReviewViewModel(store: reopened, clock: makeClock())
        XCTAssertTrue(
            relaunchedVM.applyCustomRange(
                startDay: EventCalendarDay(year: 2026, month: 12, day: 24),
                endDay: EventCalendarDay(year: 2026, month: 12, day: 26)
            )
        )
        relaunchedVM.selectMode(.shareable)
        let postRestartSummary = try XCTUnwrap(relaunchedVM.summary)
        XCTAssertEqual(postRestartSummary.metric(for: .spendCandidateTotal).valueCents, 18000)
        XCTAssertEqual(postRestartSummary.metric(for: .recordedDays).countValue, 1)
    }

    // MARK: - Free-Exploration Counterexample:
    // Cross-year range, original occurrence timezone boundary, missing values never zero,
    // monthly preset, write-fault rollback, and PA-21 export/deletion completeness.

    @MainActor
    func testFreeExploration_CrossYearTimezoneAttributionMissingValuesNotZeroAndPrivacyRoundTrip() throws {
        let dbFile = "free-exploration.sqlite"
        let store = try makeStore(fileName: dbFile)

        // Entry captured in America/Los_Angeles (UTC-8) at 2026-12-31 22:30 -> UTC is 2027-01-01 06:30,
        // Shanghai is 2027-01-01 14:30, BUT occurrence local day MUST be 2026-12-31!
        let laTZ = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let laClock = StageReviewFixedClock(date: try makeDate(2026, 12, 31, 22, 30, timeZone: laTZ), timeZone: laTZ)
        let laStore = try SQLiteTimelineStore(storageURL: tempDir.appendingPathComponent(dbFile), clock: laClock)
        let laEntry = try laStore.saveCapture(
            rawText: "洛杉矶跨年夜晚餐 320 元",
            requestId: "la-nye-2026",
            occurrence: .instant(try makeDate(2026, 12, 31, 22, 30, timeZone: laTZ))
        )
        let laAdd = try laStore.addLocalResults(
            entryId: laEntry.entry.id,
            drafts: [LocalResultDraft(kind: .expenseCandidate(amountCents: 32000))],
            requestId: "la-nye-add"
        )
        _ = try laStore.confirmLocalResults(
            entryId: laEntry.entry.id,
            items: laAdd.results.map(LocalResultGuard.init),
            requestId: "la-nye-confirm"
        )
        _ = try laStore.setEntryReviewMetadata(entryId: laEntry.entry.id, visibility: .shareable, curation: .featured)

        // Entry on 2027-01-01 in Asia/Shanghai (no spend/coffee/commitments, pure text)
        let nyDayEntry = try store.saveCapture(
            rawText: "2027年元旦晨跑",
            requestId: "sh-ny-2027",
            occurrence: .dateOnly(EventCalendarDay(year: 2027, month: 1, day: 1))
        )
        // Undated entry must never be fabricated into any date range!
        _ = try store.saveCapture(
            rawText: "一条无日期的备忘",
            requestId: "undated-memo",
            occurrence: .undated
        )

        // Monthly preset for 2026-12 ([2026-12-01, 2027-01-01)) MUST include LA's 2026-12-31 entry
        // and EXCLUDE Shanghai's 2027-01-01 entry and the undated memo!
        let reviewVM = StageReviewViewModel(store: store, clock: makeClock())
        reviewVM.selectPreset(.monthly)
        let decSummary = try XCTUnwrap(reviewVM.summary)
        XCTAssertEqual(decSummary.range.halfOpenNotation, "[2026-12-01, 2027-01-01)")
        XCTAssertEqual(decSummary.metric(for: .spendCandidateTotal).valueCents, 32000)
        XCTAssertEqual(decSummary.metric(for: .recordedDays).countValue, 1)
        XCTAssertNil(decSummary.metric(for: .coffeeCups).countValue, "Missing coffee must be nil, not 0")
        XCTAssertNil(decSummary.metric(for: .completedCommitments).countValue, "Missing commitments must be nil, not 0")

        // Cross-year custom range [2026-12-31, 2027-01-02) includes BOTH LA Dec 31 and Shanghai Jan 1
        XCTAssertTrue(
            reviewVM.applyCustomRange(
                startDay: EventCalendarDay(year: 2026, month: 12, day: 31),
                endDay: EventCalendarDay(year: 2027, month: 1, day: 2)
            )
        )
        let crossYear = try XCTUnwrap(reviewVM.summary)
        XCTAssertEqual(crossYear.metric(for: .spendCandidateTotal).valueCents, 32000)
        XCTAssertEqual(crossYear.metric(for: .recordedDays).countValue, 2)
        XCTAssertEqual(
            Set(crossYear.metric(for: .recordedDays).sourceRecords.compactMap(\.entryId)),
            Set([laEntry.entry.id, nyDayEntry.entry.id])
        )

        // Empty range [2026-11-01, 2026-11-08): EVERY metric must be nil ("缺值不等于零")
        XCTAssertTrue(
            reviewVM.applyCustomRange(
                startDay: EventCalendarDay(year: 2026, month: 11, day: 1),
                endDay: EventCalendarDay(year: 2026, month: 11, day: 8)
            )
        )
        let emptySummary = try XCTUnwrap(reviewVM.summary)
        for metric in emptySummary.metrics {
            XCTAssertFalse(metric.hasData, "\(metric.kind) must have hasData == false on empty range")
            XCTAssertNil(metric.valueCents)
            XCTAssertNil(metric.countValue)
            XCTAssertTrue(metric.sourceRecords.isEmpty)
        }
        XCTAssertEqual(emptySummary.metric(for: .spendCandidateTotal).formattedValue, "暂无支出记录")
        XCTAssertEqual(emptySummary.metric(for: .coffeeCups).formattedValue, "暂无记录")

        // Write-fault rollback preserves previous metadata
        let faultStore = try makeStore(fileName: dbFile, faultInjector: WriteFaultInjector(remainingFailures: 1))
        XCTAssertThrowsError(
            try faultStore.setEntryReviewMetadata(entryId: laEntry.entry.id, visibility: .privateOnly, curation: .hidden)
        )
        let stillIntact = try store.fetchEntryReviewMetadata(entryId: laEntry.entry.id)
        XCTAssertEqual(stillIntact.visibility, .shareable)
        XCTAssertEqual(stillIntact.curation, .featured)

        // PA-21 Privacy Export & Deletion completeness for entry_review_metadata
        let exported = try store.buildPersonalArchiveExport()
        XCTAssertEqual(exported.entryReviewMetadata.count, 1)
        XCTAssertEqual(exported.entryReviewMetadata.first?.entryId, laEntry.entry.id.uuidString)
        XCTAssertEqual(exported.entryReviewMetadata.first?.visibility, "shareable")
        XCTAssertEqual(exported.entryReviewMetadata.first?.curation, "featured")

        _ = try store.confirmDeletion(scope: .ownPersonalData)
        XCTAssertTrue(try store.fetchAllEntryReviewMetadata().isEmpty)
    }
}
