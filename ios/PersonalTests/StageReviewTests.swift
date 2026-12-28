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

    private func addConfirmedEntry(
        store: SQLiteTimelineStore,
        day: EventCalendarDay,
        text: String,
        cents: Int? = nil,
        cups: Int? = nil,
        promise: String? = nil,
        prefix: String
    ) throws -> (entryId: UUID, results: [LocalResult]) {
        let receipt = try store.saveCapture(
            rawText: text,
            requestId: "\(prefix)-cap",
            occurrence: .dateOnly(day)
        )
        var drafts: [LocalResultDraft] = []
        if let cents { drafts.append(LocalResultDraft(kind: .expenseCandidate(amountCents: cents))) }
        if let cups { drafts.append(LocalResultDraft(kind: .coffee(cups: cups))) }
        if let promise { drafts.append(LocalResultDraft(kind: .promise(text: promise))) }
        guard !drafts.isEmpty else {
            return (receipt.entry.id, [])
        }
        let added = try store.addLocalResults(
            entryId: receipt.entry.id,
            drafts: drafts,
            requestId: "\(prefix)-add"
        )
        let confirmed = try store.confirmLocalResults(
            entryId: receipt.entry.id,
            items: added.results.map(LocalResultGuard.init),
            requestId: "\(prefix)-confirm"
        )
        return (receipt.entry.id, confirmed.confirmedResults)
    }

    // MARK: - AC1: Weekly Deterministic Metrics & Sources

    @MainActor
    func testWeeklyReviewComputesFourDeterministicMetricsAndExcludesUnconfirmedSuggestions() throws {
        let store = try makeStore(fileName: "ac1-weekly.sqlite")

        let lunch = try addConfirmedEntry(
            store: store,
            day: EventCalendarDay(year: 2026, month: 12, day: 26),
            text: "午饭我付了 286，另喝一杯冰美式，今晚把照片发给朋友",
            cents: 28600,
            cups: 1,
            promise: "今晚把照片发给朋友",
            prefix: "lunch"
        )
        let promiseResult = try XCTUnwrap(lunch.results.first { $0.category == .promise })
        let promoted = try store.promotePromise(localResultId: promiseResult.id)
        _ = try store.completeMatter(MatterGuard(promoted.matter), note: "照片已发给朋友")

        let book = try addConfirmedEntry(
            store: store,
            day: EventCalendarDay(year: 2026, month: 12, day: 24),
            text: "圣诞前买了一本设计书 79 元",
            cents: 7900,
            prefix: "book"
        )

        // Unconfirmed suggestion on 2026-12-23 must NOT count in spend or coffee, while entry still counts as a recorded day
        let draftOnly = try store.saveCapture(
            rawText: "路过书店看中一本画册 120 元（尚未确认）",
            requestId: "draft-cap",
            occurrence: .dateOnly(EventCalendarDay(year: 2026, month: 12, day: 23))
        )
        _ = try store.addLocalResults(
            entryId: draftOnly.entry.id,
            drafts: [
                LocalResultDraft(kind: .expenseCandidate(amountCents: 12000)),
                LocalResultDraft(kind: .coffee(cups: 2))
            ],
            requestId: "draft-add"
        )

        let reviewVM = StageReviewViewModel(store: store, clock: makeClock())
        XCTAssertTrue(reviewVM.reload())
        let summary = try XCTUnwrap(reviewVM.summary)

        XCTAssertEqual(summary.range.startDay, EventCalendarDay(year: 2026, month: 12, day: 21))
        XCTAssertEqual(summary.range.endDay, EventCalendarDay(year: 2026, month: 12, day: 28))
        XCTAssertEqual(summary.range.displayTitle(for: .weekly), "2026-12-21 至 2026-12-27")

        let spend = summary.metric(for: .spendCandidateTotal)
        XCTAssertEqual(spend.value, .cnyCents(36500))
        XCTAssertEqual(spend.formattedValue, "¥365.00")
        XCTAssertEqual(Set(spend.sourceRecords.compactMap(\.entryId)), Set([lunch.entryId, book.entryId]))
        XCTAssertTrue(spend.basisDescription.contains("整数分"))

        let coffee = summary.metric(for: .coffeeCups)
        XCTAssertEqual(coffee.value, .count(1))
        XCTAssertEqual(coffee.sourceRecords.map(\.entryId), [lunch.entryId])

        let commitments = summary.metric(for: .completedCommitments)
        XCTAssertEqual(commitments.value, .count(1))
        XCTAssertEqual(commitments.sourceRecords.map(\.entryId), [lunch.entryId])

        let days = summary.metric(for: .recordedDays)
        XCTAssertEqual(days.value, .count(3))
        XCTAssertEqual(
            Set(days.sourceRecords.compactMap(\.entryId)),
            Set([lunch.entryId, book.entryId, draftOnly.entry.id])
        )
    }

    // MARK: - AC2: Live Updates on Edit/Undo & Restore on Revert

    @MainActor
    func testWeeklyReviewUpdatesOnEditOrUndoAndRestoresOnRevert() throws {
        let store = try makeStore(fileName: "ac2-edit-revert.sqlite")

        let lunch = try addConfirmedEntry(
            store: store,
            day: EventCalendarDay(year: 2026, month: 12, day: 26),
            text: "午饭 286 喝美式",
            cents: 28600,
            cups: 1,
            promise: "发照片",
            prefix: "lunch"
        )
        let coffeeResult = try XCTUnwrap(lunch.results.first { $0.category == .coffee })
        let promiseResult = try XCTUnwrap(lunch.results.first { $0.category == .promise })
        let promoted = try store.promotePromise(localResultId: promiseResult.id)
        let completedMatter = try store.completeMatter(MatterGuard(promoted.matter), note: "已发")

        let book = try addConfirmedEntry(
            store: store,
            day: EventCalendarDay(year: 2026, month: 12, day: 24),
            text: "买书 79 元",
            cents: 7900,
            prefix: "book"
        )

        let reviewVM = StageReviewViewModel(store: store, clock: makeClock())
        XCTAssertTrue(reviewVM.reload())
        XCTAssertEqual(reviewVM.summary?.metric(for: .spendCandidateTotal).valueCents, 36500)

        // Undo coffee, move book out of week, reopen matter -> metrics immediately drop
        _ = try store.undoLocalResult(LocalResultGuard(coffeeResult))
        _ = try store.correctEntryDate(
            id: book.entryId,
            occurrence: .dateOnly(EventCalendarDay(year: 2026, month: 12, day: 10))
        )
        let reopened = try store.reopenMatter(MatterGuard(completedMatter))

        XCTAssertTrue(reviewVM.reload())
        let updated = try XCTUnwrap(reviewVM.summary)
        XCTAssertEqual(updated.metric(for: .spendCandidateTotal).valueCents, 28600)
        XCTAssertNil(updated.metric(for: .coffeeCups).value, "Missing coffee must be nil (缺值不等于零)")
        XCTAssertEqual(updated.metric(for: .coffeeCups).formattedValue, "暂无记录")
        XCTAssertNil(updated.metric(for: .completedCommitments).value)
        XCTAssertEqual(updated.metric(for: .recordedDays).countValue, 1)

        // Revert date correction & re-complete matter -> restore immediately
        _ = try store.undoCorrection(id: book.entryId)
        _ = try store.completeMatter(MatterGuard(reopened), note: "再次确认")
        XCTAssertTrue(reviewVM.reload())
        let reverted = try XCTUnwrap(reviewVM.summary)
        XCTAssertEqual(reverted.metric(for: .spendCandidateTotal).valueCents, 36500)
        XCTAssertEqual(reverted.metric(for: .completedCommitments).countValue, 1)
        XCTAssertEqual(reverted.metric(for: .recordedDays).countValue, 2)
    }

    @MainActor
    func testUndoingConfirmedPromiseRemovesCompletedMatterFromCommitments() throws {
        let store = try makeStore(fileName: "ac2-undo-promise-matter.sqlite")
        let entry = try addConfirmedEntry(
            store: store,
            day: EventCalendarDay(year: 2026, month: 12, day: 26),
            text: "今晚把照片发给朋友",
            promise: "今晚把照片发给朋友",
            prefix: "undo-promise"
        )
        let promiseResult = try XCTUnwrap(entry.results.first { $0.category == .promise })
        let promoted = try store.promotePromise(localResultId: promiseResult.id)
        _ = try store.completeMatter(MatterGuard(promoted.matter), note: "已发出")

        let reviewVM = StageReviewViewModel(store: store, clock: makeClock())
        XCTAssertTrue(reviewVM.reload())
        XCTAssertEqual(reviewVM.summary?.metric(for: .completedCommitments).countValue, 1)
        XCTAssertEqual(reviewVM.summary?.metric(for: .completedCommitments).sourceRecords.count, 1)

        // Undo backing confirmed promise -> completed matter must immediately leave 承诺完成数
        _ = try store.undoLocalResult(LocalResultGuard(promiseResult))
        XCTAssertTrue(reviewVM.reload())
        let afterUndo = try XCTUnwrap(reviewVM.summary).metric(for: .completedCommitments)
        XCTAssertNil(afterUndo.value, "Undoing backing promise must remove completed commitment from 承诺完成数")
        XCTAssertFalse(afterUndo.hasData)
        XCTAssertTrue(afterUndo.sourceRecords.isEmpty)
        XCTAssertEqual(afterUndo.formattedValue, "暂无记录")
    }

    // MARK: - AC1 + Shareable Accounting: Quick Coffee & Manual Coffee

    @MainActor
    func testQuickCoffeeCombinesWithManualCoffeeExcludesUndoneAndAccountsForShareableExclusion() throws {
        let coffeeClock = makeClock(at: try makeDate(2026, 12, 25, 9, 15))
        let store = try makeStore(fileName: "ac1-coffee.sqlite", clock: coffeeClock)

        // 2 quick coffee logs on 2026-12-25 (1 confirmed, 1 undone)
        let quick1 = try store.recordQuickCoffee(requestId: "qc-1", caffeineMg: 95)
        let quick2 = try store.recordQuickCoffee(requestId: "qc-2", caffeineMg: nil)
        _ = try store.undoQuickCoffee(id: quick2.log.id)

        // 1 shareable manual entry with 2 confirmed cups on 2026-12-26
        let manual = try addConfirmedEntry(
            store: store,
            day: EventCalendarDay(year: 2026, month: 12, day: 26),
            text: "和朋友喝了两杯手冲",
            cups: 2,
            prefix: "manual-coffee"
        )
        _ = try store.setEntryReviewMetadata(entryId: manual.entryId, visibility: .shareable, curation: .normal)

        let reviewVM = StageReviewViewModel(store: store, clock: makeClock())
        XCTAssertTrue(reviewVM.reload())
        let personal = try XCTUnwrap(reviewVM.summary)
        XCTAssertEqual(personal.metric(for: .coffeeCups).countValue, 3)
        XCTAssertEqual(personal.metric(for: .coffeeCups).sourceRecords.count, 2)
        XCTAssertTrue(personal.metric(for: .coffeeCups).sourceRecords.contains { $0.id == "quick-coffee-\(quick1.log.id.uuidString)" })
        XCTAssertEqual(personal.metric(for: .recordedDays).countValue, 2)

        // Shareable mode excludes default-private quick coffee and accounts for it in excludedPrivateCount
        reviewVM.selectMode(.shareable)
        let shareable = try XCTUnwrap(reviewVM.summary)
        XCTAssertEqual(shareable.metric(for: .coffeeCups).countValue, 2)
        XCTAssertEqual(shareable.metric(for: .recordedDays).countValue, 1)
        XCTAssertEqual(shareable.excludedPrivateCount, 1)

        // Switching back to personal and undoing quick1 drops coffee to 2 cups & recorded days to 1
        reviewVM.selectMode(.personal)
        _ = try store.undoQuickCoffee(id: quick1.log.id)
        XCTAssertTrue(reviewVM.reload())
        let afterUndo = try XCTUnwrap(reviewVM.summary)
        XCTAssertEqual(afterUndo.metric(for: .coffeeCups).countValue, 2)
        XCTAssertEqual(afterUndo.metric(for: .recordedDays).countValue, 1)
    }

    // MARK: - AC3: Half-Open Custom Range, Validation, Visibility & Cold Restart

    @MainActor
    func testCustomHalfOpenRangeExcludesBeforeStartAndRightOpenBoundary() throws {
        let store = try makeStore(fileName: "ac3-half-open.sqlite")
        _ = try addConfirmedEntry(
            store: store,
            day: EventCalendarDay(year: 2026, month: 12, day: 23),
            text: "区间前边界外",
            cents: 5000,
            prefix: "dec23"
        )
        let dec24 = try addConfirmedEntry(
            store: store,
            day: EventCalendarDay(year: 2026, month: 12, day: 24),
            text: "平安夜",
            cents: 18000,
            prefix: "dec24"
        )
        let dec25 = try addConfirmedEntry(
            store: store,
            day: EventCalendarDay(year: 2026, month: 12, day: 25),
            text: "圣诞节",
            cents: 9900,
            prefix: "dec25"
        )
        _ = try addConfirmedEntry(
            store: store,
            day: EventCalendarDay(year: 2026, month: 12, day: 26),
            text: "右开边界外",
            cents: 28600,
            prefix: "dec26"
        )

        let reviewVM = StageReviewViewModel(store: store, clock: makeClock())
        XCTAssertTrue(
            reviewVM.applyCustomRange(
                startDay: EventCalendarDay(year: 2026, month: 12, day: 24),
                endDay: EventCalendarDay(year: 2026, month: 12, day: 26)
            )
        )
        let summary = try XCTUnwrap(reviewVM.summary)
        XCTAssertEqual(summary.range.halfOpenNotation, "[2026-12-24, 2026-12-26)")
        XCTAssertEqual(summary.range.dayCount, 2)
        XCTAssertEqual(summary.metric(for: .spendCandidateTotal).valueCents, 27900)
        XCTAssertEqual(
            Set(summary.metric(for: .recordedDays).sourceRecords.compactMap(\.entryId)),
            Set([dec24.entryId, dec25.entryId])
        )
    }

    @MainActor
    func testCustomRangeRejectsInvalidBoundsAndClearErrorResetsMessage() throws {
        let store = try makeStore(fileName: "ac3-invalid-range.sqlite")
        let reviewVM = StageReviewViewModel(store: store, clock: makeClock())
        XCTAssertTrue(reviewVM.reload())

        let dec26 = EventCalendarDay(year: 2026, month: 12, day: 26)
        XCTAssertFalse(reviewVM.applyCustomRange(startDay: dec26, endDay: dec26))
        XCTAssertEqual(reviewVM.errorMessage, StageReviewRange.invalidRangeMessage)

        reviewVM.clearError()
        XCTAssertNil(reviewVM.errorMessage)
    }

    @MainActor
    func testShareableModeExcludesPrivateOnlyAndHiddenAndPersistsAcrossColdRestart() throws {
        let dbFile = "ac3-visibility-restart.sqlite"
        let store = try makeStore(fileName: dbFile)
        let dec24 = EventCalendarDay(year: 2026, month: 12, day: 24)
        let dec25 = EventCalendarDay(year: 2026, month: 12, day: 25)

        let shareableEntry = try addConfirmedEntry(
            store: store,
            day: dec24,
            text: "平安夜晚餐（可分享精选）",
            cents: 18000,
            cups: 1,
            prefix: "share"
        )
        _ = try store.setEntryReviewMetadata(entryId: shareableEntry.entryId, visibility: .shareable, curation: .featured)

        let privateEntry = try addConfirmedEntry(
            store: store,
            day: dec25,
            text: "私密支出（仅自己看）",
            cents: 9900,
            cups: 2,
            prefix: "priv"
        )
        _ = try store.setEntryReviewMetadata(entryId: privateEntry.entryId, visibility: .privateOnly, curation: .featured)

        let hiddenEntry = try addConfirmedEntry(
            store: store,
            day: dec25,
            text: "已隐藏记录",
            cents: 4200,
            cups: 1,
            prefix: "hidden"
        )
        _ = try store.setEntryReviewMetadata(entryId: hiddenEntry.entryId, visibility: .shareable, curation: .hidden)

        let reviewVM = StageReviewViewModel(store: store, clock: makeClock())
        XCTAssertTrue(reviewVM.applyCustomRange(startDay: dec24, endDay: EventCalendarDay(year: 2026, month: 12, day: 26)))
        let personal = try XCTUnwrap(reviewVM.summary)
        XCTAssertEqual(personal.metric(for: .spendCandidateTotal).valueCents, 27900)
        XCTAssertEqual(personal.excludedHiddenCount, 1)
        XCTAssertEqual(personal.excludedPrivateCount, 0)

        reviewVM.selectMode(.shareable)
        let shareable = try XCTUnwrap(reviewVM.summary)
        XCTAssertEqual(shareable.metric(for: .spendCandidateTotal).valueCents, 18000)
        XCTAssertEqual(shareable.metric(for: .coffeeCups).countValue, 1)
        XCTAssertEqual(shareable.excludedHiddenCount, 1)
        XCTAssertEqual(shareable.excludedPrivateCount, 1)
        XCTAssertEqual(shareable.featuredEntries.map(\.entryId), [shareableEntry.entryId])

        // Cold restart verifies persistence
        let reopened = try makeStore(fileName: dbFile)
        XCTAssertEqual(try reopened.fetchEntryReviewMetadata(entryId: shareableEntry.entryId).visibility, .shareable)
        XCTAssertEqual(try reopened.fetchEntryReviewMetadata(entryId: shareableEntry.entryId).curation, .featured)
        XCTAssertEqual(try reopened.fetchEntryReviewMetadata(entryId: hiddenEntry.entryId).curation, .hidden)

        let relaunchedVM = StageReviewViewModel(store: reopened, clock: makeClock())
        XCTAssertTrue(relaunchedVM.applyCustomRange(startDay: dec24, endDay: EventCalendarDay(year: 2026, month: 12, day: 26)))
        relaunchedVM.selectMode(.shareable)
        XCTAssertEqual(relaunchedVM.summary?.metric(for: .spendCandidateTotal).valueCents, 18000)
        XCTAssertEqual(relaunchedVM.summary?.metric(for: .recordedDays).countValue, 1)
    }

    // MARK: - Privacy Day-Card Filtering (Major #1)

    @MainActor
    func testFilteredDayCardsExcludesHiddenOnlyTextDaysAcrossAllTextOnlyReasons() throws {
        let store = try makeStore(fileName: "filtered-hidden-day-cards.sqlite")
        let dec23 = EventCalendarDay(year: 2026, month: 12, day: 23)
        let dec24 = EventCalendarDay(year: 2026, month: 12, day: 24)
        let dec25 = EventCalendarDay(year: 2026, month: 12, day: 25)
        let dec26 = EventCalendarDay(year: 2026, month: 12, day: 26)

        let hiddenDec23 = try store.saveCapture(rawText: "无照片隐藏日", requestId: "h23", occurrence: .dateOnly(dec23))
        _ = try store.setEntryReviewMetadata(entryId: hiddenDec23.entry.id, visibility: .privateOnly, curation: .hidden)

        let hiddenDec24 = try store.saveCapture(rawText: "未授权相册隐藏日", requestId: "h24", occurrence: .dateOnly(dec24))
        _ = try store.setEntryReviewMetadata(entryId: hiddenDec24.entry.id, visibility: .privateOnly, curation: .hidden)

        let hiddenDec25 = try store.saveCapture(rawText: "照片已隐藏日", requestId: "h25", occurrence: .dateOnly(dec25))
        _ = try store.setEntryReviewMetadata(entryId: hiddenDec25.entry.id, visibility: .privateOnly, curation: .hidden)

        let hiddenDec26 = try store.saveCapture(rawText: "有代表照片的隐藏记录", requestId: "h26", occurrence: .dateOnly(dec26))
        _ = try store.setEntryReviewMetadata(entryId: hiddenDec26.entry.id, visibility: .privateOnly, curation: .hidden)

        let reviewVM = StageReviewViewModel(store: store, clock: makeClock())
        XCTAssertTrue(reviewVM.reload())

        let photoRec = PhotoRecommendation(
            day: dec26,
            photoLocalIdentifier: "photo-26",
            reason: .singlePhoto,
            source: .automatic
        )
        let inputCards: [PhotoReviewDayCard] = [
            PhotoReviewDayCard(
                day: dec26,
                entries: [ReviewDayTextEntry(id: hiddenDec26.entry.id, timeText: "仅日期", rawText: "有代表照片的隐藏记录")],
                photoState: .recommended(photoRec, thumbnailData: nil)
            ),
            PhotoReviewDayCard(
                day: dec25,
                entries: [ReviewDayTextEntry(id: hiddenDec25.entry.id, timeText: "仅日期", rawText: "照片已隐藏日")],
                photoState: .textOnly(.hidden)
            ),
            PhotoReviewDayCard(
                day: dec24,
                entries: [ReviewDayTextEntry(id: hiddenDec24.entry.id, timeText: "仅日期", rawText: "未授权相册隐藏日")],
                photoState: .textOnly(.unauthorized(.denied))
            ),
            PhotoReviewDayCard(
                day: dec23,
                entries: [ReviewDayTextEntry(id: hiddenDec23.entry.id, timeText: "仅日期", rawText: "无照片隐藏日")],
                photoState: .textOnly(.noPhotos)
            )
        ]

        // Personal mode: ALL .textOnly hidden-only days excluded; visible photo day keeps photo with hidden text stripped
        let personalCards = reviewVM.filteredDayCards(from: inputCards)
        XCTAssertEqual(personalCards.map(\.day), [dec26])
        XCTAssertTrue(personalCards.first?.entries.isEmpty == true)

        // Shareable mode: every hidden-only day excluded
        reviewVM.selectMode(.shareable)
        XCTAssertTrue(reviewVM.filteredDayCards(from: inputCards).isEmpty)
    }

    // MARK: - Monthly / Weekly Period Shifting

    @MainActor
    func testWeeklyAndMonthlyPresetPeriodShiftingUpdatesRangeDeterministically() throws {
        let store = try makeStore(fileName: "period-shift.sqlite")
        let reviewVM = StageReviewViewModel(store: store, clock: makeClock())
        XCTAssertTrue(reviewVM.reload())
        XCTAssertEqual(reviewVM.activeRange.halfOpenNotation, "[2026-12-21, 2026-12-28)")

        reviewVM.shiftPeriod(by: -1)
        XCTAssertEqual(reviewVM.activeRange.halfOpenNotation, "[2026-12-14, 2026-12-21)")
        reviewVM.shiftPeriod(by: 1)
        XCTAssertEqual(reviewVM.activeRange.halfOpenNotation, "[2026-12-21, 2026-12-28)")

        reviewVM.selectPreset(.monthly)
        XCTAssertEqual(reviewVM.activeRange.halfOpenNotation, "[2026-12-01, 2027-01-01)")
        reviewVM.shiftPeriod(by: -1)
        XCTAssertEqual(reviewVM.activeRange.halfOpenNotation, "[2026-11-01, 2026-12-01)")
        reviewVM.shiftPeriod(by: 1)
        XCTAssertEqual(reviewVM.activeRange.halfOpenNotation, "[2026-12-01, 2027-01-01)")
    }

    // MARK: - Free-Exploration Counterexamples

    @MainActor
    func testOccurrenceOriginalTimeZoneAttributionAcrossYearBoundaryExcludesUndated() throws {
        let dbFile = "free-tz-year.sqlite"
        let store = try makeStore(fileName: dbFile)

        // LA UTC-8 2026-12-31 22:30 -> UTC/Shanghai is already 2027-01-01, but local occurrence day MUST be 2026-12-31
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

        let nyDayEntry = try store.saveCapture(
            rawText: "2027年元旦晨跑",
            requestId: "sh-ny-2027",
            occurrence: .dateOnly(EventCalendarDay(year: 2027, month: 1, day: 1))
        )
        _ = try store.saveCapture(rawText: "一条无日期的备忘", requestId: "undated-memo", occurrence: .undated)

        let reviewVM = StageReviewViewModel(store: store, clock: makeClock())
        reviewVM.selectPreset(.monthly)
        let decSummary = try XCTUnwrap(reviewVM.summary)
        XCTAssertEqual(decSummary.metric(for: .spendCandidateTotal).valueCents, 32000)
        XCTAssertEqual(decSummary.metric(for: .recordedDays).countValue, 1)

        XCTAssertTrue(
            reviewVM.applyCustomRange(
                startDay: EventCalendarDay(year: 2026, month: 12, day: 31),
                endDay: EventCalendarDay(year: 2027, month: 1, day: 2)
            )
        )
        let crossYear = try XCTUnwrap(reviewVM.summary)
        XCTAssertEqual(crossYear.metric(for: .recordedDays).countValue, 2)
        XCTAssertEqual(
            Set(crossYear.metric(for: .recordedDays).sourceRecords.compactMap(\.entryId)),
            Set([laEntry.entry.id, nyDayEntry.entry.id])
        )
    }

    @MainActor
    func testEmptyRangeReturnsMissingValuesNeverZero() throws {
        let store = try makeStore(fileName: "empty-range.sqlite")
        let reviewVM = StageReviewViewModel(store: store, clock: makeClock())
        XCTAssertTrue(
            reviewVM.applyCustomRange(
                startDay: EventCalendarDay(year: 2026, month: 11, day: 1),
                endDay: EventCalendarDay(year: 2026, month: 11, day: 8)
            )
        )
        let emptySummary = try XCTUnwrap(reviewVM.summary)
        for metric in emptySummary.metrics {
            XCTAssertFalse(metric.hasData, "\(metric.kind) must have hasData == false on empty range")
            XCTAssertNil(metric.value)
            XCTAssertTrue(metric.sourceRecords.isEmpty)
        }
        XCTAssertEqual(emptySummary.metric(for: .spendCandidateTotal).formattedValue, "暂无支出记录")
        XCTAssertEqual(emptySummary.metric(for: .coffeeCups).formattedValue, "暂无记录")
    }

    func testMetadataWriteFaultRollsBackPreservingPreviousState() throws {
        let dbFile = "fault-rollback.sqlite"
        let store = try makeStore(fileName: dbFile)
        let entry = try store.saveCapture(
            rawText: "写故障回滚测试",
            requestId: "fault-cap",
            occurrence: .dateOnly(EventCalendarDay(year: 2026, month: 12, day: 26))
        )
        _ = try store.setEntryReviewMetadata(entryId: entry.entry.id, visibility: .shareable, curation: .featured)

        let faultStore = try makeStore(fileName: dbFile, faultInjector: WriteFaultInjector(remainingFailures: 1))
        XCTAssertThrowsError(
            try faultStore.setEntryReviewMetadata(entryId: entry.entry.id, visibility: .privateOnly, curation: .hidden)
        )
        let intact = try store.fetchEntryReviewMetadata(entryId: entry.entry.id)
        XCTAssertEqual(intact.visibility, .shareable)
        XCTAssertEqual(intact.curation, .featured)
    }

    func testPrivacyExportIncludesAndDeletionClearsReviewMetadataAndPreservedSummaryMentionsIt() throws {
        let store = try makeStore(fileName: "privacy-roundtrip.sqlite")
        let entry = try store.saveCapture(
            rawText: "隐私闭环测试",
            requestId: "privacy-cap",
            occurrence: .dateOnly(EventCalendarDay(year: 2026, month: 12, day: 26))
        )
        _ = try store.setEntryReviewMetadata(entryId: entry.entry.id, visibility: .shareable, curation: .featured)

        let previewImported = try store.previewDeletion(scope: .importedSourcesAndCaches)
        XCTAssertTrue(previewImported.preservedSummary.contains("回顾可见性与精选标记"))

        let exported = try store.buildPersonalArchiveExport()
        XCTAssertEqual(exported.entryReviewMetadata.count, 1)
        XCTAssertEqual(exported.entryReviewMetadata.first?.entryId, entry.entry.id.uuidString)
        XCTAssertEqual(exported.entryReviewMetadata.first?.visibility, "shareable")
        XCTAssertEqual(exported.entryReviewMetadata.first?.curation, "featured")

        _ = try store.confirmDeletion(scope: .ownPersonalData)
        let afterWipeExport = try store.buildPersonalArchiveExport()
        XCTAssertTrue(afterWipeExport.entryReviewMetadata.isEmpty)
        let resetMeta = try store.fetchEntryReviewMetadata(entryId: entry.entry.id)
        XCTAssertEqual(resetMeta.visibility, .privateOnly)
        XCTAssertEqual(resetMeta.curation, .normal)
        XCTAssertNil(resetMeta.updatedAt)
    }
}
