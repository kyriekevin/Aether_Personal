import XCTest
import SQLite3
import PersonalCore

private struct LocalResultsFixedClock: TimelineClock {
    let date: Date
    let timeZone: TimeZone

    func now() -> Date { date }
    func currentTimeZone() -> TimeZone { timeZone }
}

private func makeLocalDate(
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

/// Store decorator that forwards to a real SQLite store and fails the next configured
/// `fetchLocalResults` calls, simulating a commit that succeeded followed by a failed refresh.
private final class RefreshFailingTimelineStore: TimelineStore, @unchecked Sendable {
    private let underlying: SQLiteTimelineStore
    private let lock = NSLock()
    private var failingRefreshesRemaining: Int

    init(underlying: SQLiteTimelineStore, failingRefreshes: Int = 0) {
        self.underlying = underlying
        self.failingRefreshesRemaining = failingRefreshes
    }

    func armFailingRefreshes(_ count: Int) {
        lock.lock()
        failingRefreshesRemaining = count
        lock.unlock()
    }

    private func consumeRefreshFailure() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard failingRefreshesRemaining > 0 else { return false }
        failingRefreshesRemaining -= 1
        return true
    }

    func saveCapture(rawText: String, requestId: String) throws -> SaveReceipt {
        try underlying.saveCapture(rawText: rawText, requestId: requestId)
    }

    func saveCapture(rawText: String, requestId: String, occurrence: EventOccurrence) throws -> SaveReceipt {
        try underlying.saveCapture(rawText: rawText, requestId: requestId, occurrence: occurrence)
    }

    func fetchEntries() throws -> [TimelineEntry] {
        try underlying.fetchEntries()
    }

    func fetchEntry(id: UUID) throws -> TimelineEntry? {
        try underlying.fetchEntry(id: id)
    }

    func correctEntryDate(id: UUID, occurrence: EventOccurrence) throws -> TimelineEntry {
        try underlying.correctEntryDate(id: id, occurrence: occurrence)
    }

    func undoCorrection(id: UUID) throws -> TimelineEntry {
        try underlying.undoCorrection(id: id)
    }

    func addLocalResults(entryId: UUID, drafts: [LocalResultDraft], requestId: String) throws -> LocalResultsAddReceipt {
        try underlying.addLocalResults(entryId: entryId, drafts: drafts, requestId: requestId)
    }

    func editLocalResult(_ guardToken: LocalResultGuard, kind: LocalResultKind) throws -> LocalResult {
        try underlying.editLocalResult(guardToken, kind: kind)
    }

    func rejectLocalResult(_ guardToken: LocalResultGuard) throws {
        try underlying.rejectLocalResult(guardToken)
    }

    func confirmLocalResults(entryId: UUID, items: [LocalResultGuard], requestId: String) throws -> LocalConfirmationReceipt {
        try underlying.confirmLocalResults(entryId: entryId, items: items, requestId: requestId)
    }

    func undoLocalResult(_ guardToken: LocalResultGuard) throws -> LocalResult {
        try underlying.undoLocalResult(guardToken)
    }

    func fetchLocalResults(entryId: UUID) throws -> [LocalResult] {
        if consumeRefreshFailure() {
            throw TimelineStoreError.storageUnavailable("Simulated post-commit refresh failure")
        }
        return try underlying.fetchLocalResults(entryId: entryId)
    }

    func fetchAllLocalResults() throws -> [LocalResult] {
        try underlying.fetchAllLocalResults()
    }

    func fetchReceipts(entryId: UUID) throws -> [LocalConfirmationReceipt] {
        try underlying.fetchReceipts(entryId: entryId)
    }

    func fetchAllReceipts() throws -> [LocalConfirmationReceipt] {
        try underlying.fetchAllReceipts()
    }
}

/// Fixture setup only: raw DDL reproduces the old on-disk schema shared by PA-01/PA-03
///(legacy NOT NULL occurred_at_ms) and PA-04 (nullable occurred_at_ms + version history) so
/// the additive local-result migration can be opened by the current store. All assertions go
/// through the public store/view-model API.
private func legacyDiskSchemaSQL(
    nullableOccurredAt: Bool,
    includesSpaceTables: Bool,
    includesVersionHistory: Bool
) -> String {
    let occurredColumn = nullableOccurredAt ? "occurred_at_ms INTEGER" : "occurred_at_ms INTEGER NOT NULL"
    let eventVersionColumn = includesVersionHistory ? ",\n    current_version INTEGER NOT NULL DEFAULT 1" : ""
    var sql = """
        PRAGMA journal_mode = WAL;
        CREATE TABLE captures (
            id TEXT PRIMARY KEY NOT NULL,
            request_id TEXT NOT NULL UNIQUE,
            raw_text TEXT NOT NULL,
            \(occurredColumn),
            original_tz_id TEXT NOT NULL,
            original_utc_offset_s INTEGER NOT NULL,
            received_at_ms INTEGER NOT NULL
        );
        CREATE TABLE events (
            id TEXT PRIMARY KEY NOT NULL,
            capture_id TEXT NOT NULL REFERENCES captures(id),
            summary TEXT NOT NULL,
            \(occurredColumn),
            original_tz_id TEXT NOT NULL,
            original_utc_offset_s INTEGER NOT NULL,
            received_at_ms INTEGER NOT NULL,
            seq INTEGER NOT NULL\(eventVersionColumn)
        );
        CREATE TABLE receipts (
            id TEXT PRIMARY KEY NOT NULL,
            capture_id TEXT NOT NULL REFERENCES captures(id),
            event_id TEXT NOT NULL REFERENCES events(id),
            request_id TEXT NOT NULL,
            status TEXT NOT NULL,
            saved_at_ms INTEGER NOT NULL
        );
        """
    if includesVersionHistory {
        sql += """

            CREATE TABLE event_versions (
                id TEXT PRIMARY KEY NOT NULL,
                event_id TEXT NOT NULL REFERENCES events(id),
                version_number INTEGER NOT NULL,
                occurred_at_ms INTEGER,
                original_tz_id TEXT NOT NULL,
                original_utc_offset_s INTEGER NOT NULL,
                date_precision TEXT NOT NULL,
                occurred_day TEXT,
                created_at_ms INTEGER NOT NULL,
                UNIQUE(event_id, version_number)
            );
            CREATE INDEX idx_event_versions_event ON event_versions(event_id, version_number);
            """
    }
    if includesSpaceTables {
        sql += """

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
            """
    }
    return sql
}

final class LocalResultsTests: XCTestCase {
    private var tempDir: URL!

    private let lunchRawText = "午饭我付了 268，另喝一杯冰美式，今晚把照片发给朋友"
    private let lunchPromise = "今晚把照片发给朋友"

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("personal-pa05-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    private func shanghaiClock() throws -> (clock: LocalResultsFixedClock, tz: TimeZone) {
        let tz = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let today = try makeLocalDate(2026, 12, 26, 12, 34, timeZone: tz)
        return (LocalResultsFixedClock(date: today, timeZone: tz), tz)
    }

    private func lunchDrafts(amountCents: Int = 26800) -> [LocalResultDraft] {
        [
            LocalResultDraft(kind: .expenseCandidate(amountCents: amountCents)),
            LocalResultDraft(kind: .coffee(cups: 1)),
            LocalResultDraft(kind: .promise(text: lunchPromise))
        ]
    }

    @MainActor
    @discardableResult
    private func saveLunchEntry(
        in vm: TimelineViewModel,
        rawText: String? = nil
    ) throws -> TimelineEntry {
        vm.draftText = rawText ?? lunchRawText
        return try XCTUnwrap(vm.submitDraft()).entry
    }

    // AC1: For the same raw text, manually add an expense candidate, one coffee and one promise.
    // Confirming them keeps a single timeline main card/event, one coffee count, one promise and
    // an expense that only stays pending review; the raw text and its version stay untouched.
    @MainActor
    func testAC1_AddThreeItemsConfirmKeepsOneEntryOneCoffeeOnePromiseAndPendingExpense() throws {
        let (clock, _) = try shanghaiClock()
        let storeURL = tempDir.appendingPathComponent("pa05-ac1-add-confirm.sqlite")
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let vm = TimelineViewModel(store: store, clock: clock)
        XCTAssertTrue(vm.loadEntries())

        let entry = try saveLunchEntry(in: vm)
        XCTAssertEqual(vm.entries.count, 1)

        // Add three local results to the same raw text in one manual commit.
        let added = try XCTUnwrap(vm.addLocalResults(entryId: entry.id, drafts: lunchDrafts(), requestId: "pa05-ac1-add"))
        XCTAssertFalse(added.wasDeduplicated)
        XCTAssertEqual(added.results.count, 3)
        XCTAssertEqual(added.results.map(\.category), [.expenseCandidate, .coffee, .promise])
        XCTAssertEqual(added.results.map(\.unit), ["CNY 分", "杯", "条"])
        XCTAssertEqual(Set(added.results.map(\.id)).count, 3, "Each local result has its own stable sub-id")
        XCTAssertTrue(added.results.allSatisfy { $0.entryId == entry.id })
        XCTAssertTrue(added.results.allSatisfy { $0.sourceVersionNumber == 1 })
        XCTAssertTrue(added.results.allSatisfy { $0.state == .suggested })
        XCTAssertTrue(added.results.allSatisfy { $0.revision == 1 })
        XCTAssertEqual(added.results.map(\.valueText), ["¥268.00", "1 杯", lunchPromise])
        XCTAssertTrue(added.results[0].noteText.contains("待核对"))
        XCTAssertTrue(added.results[2].noteText.contains("本地意图"))
        XCTAssertFalse(added.results[1].valueText.contains("mg"))
        XCTAssertFalse(added.results[1].noteText.contains("毫克咖啡因"))
        XCTAssertEqual(added.results[1].noteText, "只计杯数，不推算毫克")

        // Nothing counted as confirmed while still suggested.
        XCTAssertEqual(LocalResultSummary.coffeeCupCount(in: vm.localResults(for: entry.id)), 0)
        XCTAssertEqual(LocalResultSummary.confirmedPromiseCount(in: vm.localResults(for: entry.id)), 0)
        XCTAssertEqual(LocalResultSummary.pendingReviewExpenseCents(in: vm.localResults(for: entry.id)), 0)
        XCTAssertNil(vm.latestLocalReceipt(for: entry.id))

        // One atomic confirmation commit produces the local receipt.
        let receipt = try XCTUnwrap(vm.confirmSuggestedResults(entryId: entry.id, requestId: "pa05-ac1-confirm"))
        XCTAssertFalse(receipt.wasDeduplicated)
        XCTAssertEqual(receipt.entryId, entry.id)
        XCTAssertEqual(receipt.requestId, "pa05-ac1-confirm")
        XCTAssertEqual(receipt.confirmedAt, clock.date)
        XCTAssertEqual(receipt.confirmedCount, 3)
        XCTAssertEqual(Set(receipt.confirmedResults.map(\.id)), Set(added.results.map(\.id)))

        let confirmed = vm.localResults(for: entry.id)
        XCTAssertEqual(confirmed.count, 3)
        XCTAssertEqual(confirmed.map(\.id), added.results.map(\.id), "Stable sub-ids survive confirmation")
        XCTAssertTrue(confirmed.allSatisfy { $0.state == .confirmed })
        XCTAssertTrue(confirmed.allSatisfy { $0.revision == 2 })

        // After confirm: one main card, one coffee count, one promise; expense only pending review.
        XCTAssertEqual(vm.entries.count, 1)
        XCTAssertEqual(vm.dayEntries.map(\.id), [entry.id])
        XCTAssertEqual(try store.fetchEntries().count, 1)
        XCTAssertEqual(LocalResultSummary.coffeeCupCount(in: vm.localResults(for: entry.id)), 1)
        XCTAssertEqual(LocalResultSummary.confirmedPromiseCount(in: vm.localResults(for: entry.id)), 1)
        XCTAssertEqual(LocalResultSummary.pendingReviewExpenseCents(in: vm.localResults(for: entry.id)), 26800)
        XCTAssertEqual(
            LocalResultSummary.detailSummaryText(for: confirmed),
            "支出候选待核对 ¥268.00 · 咖啡 1 杯 · 承诺 1 条"
        )
        XCTAssertEqual(
            LocalResultSummary.cardSummaryText(for: confirmed),
            "支出候选待核对 · 咖啡 1 杯 · 承诺 1 条"
        )
        let receiptText = LocalResultSummary.receiptItemsText(for: receipt)
        XCTAssertTrue(receiptText.contains("支出候选 ¥268.00"))
        XCTAssertTrue(receiptText.contains("咖啡 1 杯"))
        XCTAssertTrue(receiptText.contains(lunchPromise))

        // Raw text and its version are separate from local results and stay untouched.
        let afterConfirm = try XCTUnwrap(vm.entry(id: entry.id))
        XCTAssertEqual(afterConfirm.rawText, lunchRawText)
        XCTAssertEqual(afterConfirm.currentVersionNumber, 1)
        XCTAssertEqual(afterConfirm.highestVersionNumber, 1)
        XCTAssertEqual(try store.fetchEntry(id: entry.id)?.rawText, lunchRawText)

        // Restart reads back the same sub-ids, confirmed states, counts and receipt.
        let restartedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let restarted = TimelineViewModel(store: restartedStore, clock: clock)
        XCTAssertTrue(restarted.loadEntries())
        XCTAssertEqual(restarted.entries.count, 1)
        XCTAssertEqual(restarted.localResults(for: entry.id).map(\.id), added.results.map(\.id))
        XCTAssertTrue(restarted.localResults(for: entry.id).allSatisfy { $0.state == .confirmed })
        XCTAssertEqual(LocalResultSummary.coffeeCupCount(in: restarted.localResults(for: entry.id)), 1)
        XCTAssertEqual(LocalResultSummary.confirmedPromiseCount(in: restarted.localResults(for: entry.id)), 1)
        XCTAssertEqual(LocalResultSummary.pendingReviewExpenseCents(in: restarted.localResults(for: entry.id)), 26800)
        let restoredReceipt = try XCTUnwrap(restarted.latestLocalReceipt(for: entry.id))
        XCTAssertEqual(restoredReceipt.id, receipt.id)
        XCTAssertEqual(restoredReceipt.requestId, "pa05-ac1-confirm")
        XCTAssertEqual(restoredReceipt.confirmedCount, 3)
        XCTAssertEqual(Set(restoredReceipt.confirmedResults.map(\.id)), Set(added.results.map(\.id)))
        XCTAssertEqual(restarted.entry(id: entry.id)?.rawText, lunchRawText)
        XCTAssertEqual(restarted.entry(id: entry.id)?.currentVersionNumber, 1)
    }

    // AC2 (edit): Correcting the expense suggestion from 268 to 286 updates the same candidate in
    // place (still exactly one 286 candidate), leaves the other results untouched, and never
    // rewrites the raw text that still says 268.
    @MainActor
    func testAC2_EditExpenseReplacesCandidateInPlaceKeepsRawTextAndOtherResults() throws {
        let (clock, _) = try shanghaiClock()
        let storeURL = tempDir.appendingPathComponent("pa05-ac2-edit.sqlite")
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let vm = TimelineViewModel(store: store, clock: clock)
        XCTAssertTrue(vm.loadEntries())
        let entry = try saveLunchEntry(in: vm)
        let added = try XCTUnwrap(vm.addLocalResults(entryId: entry.id, drafts: lunchDrafts(amountCents: 26800), requestId: "pa05-ac2-add"))
        let expense = try XCTUnwrap(added.results.first { $0.category == .expenseCandidate })
        let coffee = try XCTUnwrap(added.results.first { $0.category == .coffee })
        let promise = try XCTUnwrap(added.results.first { $0.category == .promise })
        XCTAssertEqual(expense.valueText, "¥268.00")

        XCTAssertTrue(
            vm.editLocalResult(entryId: entry.id, LocalResultGuard(id: expense.id, expectedRevision: expense.revision), kind: .expenseCandidate(amountCents: 28600)
            )
        )
        XCTAssertNil(vm.localResultErrorMessage)

        let afterEdit = vm.localResults(for: entry.id)
        XCTAssertEqual(afterEdit.count, 3, "Editing must not add a second candidate")
        let expenseCandidates = afterEdit.filter { $0.category == .expenseCandidate }
        XCTAssertEqual(expenseCandidates.count, 1, "Only one expense candidate may remain after the correction")
        let editedExpense = try XCTUnwrap(expenseCandidates.first)
        XCTAssertEqual(editedExpense.id, expense.id, "Stable sub-id survives the edit")
        XCTAssertEqual(editedExpense.valueText, "¥286.00")
        XCTAssertEqual(editedExpense.kind, .expenseCandidate(amountCents: 28600))
        XCTAssertEqual(editedExpense.revision, expense.revision + 1)
        XCTAssertEqual(editedExpense.unit, "CNY 分")
        XCTAssertEqual(editedExpense.state, .suggested)
        XCTAssertEqual(editedExpense.sourceVersionNumber, 1)

        let untouchedCoffee = try XCTUnwrap(afterEdit.first { $0.category == .coffee })
        let untouchedPromise = try XCTUnwrap(afterEdit.first { $0.category == .promise })
        XCTAssertEqual(untouchedCoffee, coffee, "Editing the expense must not change the coffee")
        XCTAssertEqual(untouchedPromise, promise, "Editing the expense must not change the promise")
        XCTAssertTrue(afterEdit.allSatisfy { $0.valueText != "¥268.00" }, "No stale 268 candidate remains")

        // Raw text and version are separate: still 268 and still version 1.
        XCTAssertEqual(vm.entry(id: entry.id)?.rawText, lunchRawText)
        XCTAssertTrue(vm.entry(id: entry.id)?.rawText.contains("268") == true)
        XCTAssertEqual(vm.entry(id: entry.id)?.currentVersionNumber, 1)
        XCTAssertEqual(try store.fetchEntry(id: entry.id)?.rawText, lunchRawText)
        XCTAssertEqual(try store.fetchEntries().count, 1)

        // Restart keeps the single 286 candidate and the raw text.
        let restartedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let restarted = TimelineViewModel(store: restartedStore, clock: clock)
        XCTAssertTrue(restarted.loadEntries())
        let restored = restarted.localResults(for: entry.id)
        XCTAssertEqual(restored.filter { $0.category == .expenseCandidate }.map(\.valueText), ["¥286.00"])
        XCTAssertEqual(restored.map(\.id), [expense.id, coffee.id, promise.id])
        XCTAssertEqual(restarted.entry(id: entry.id)?.rawText, lunchRawText)
    }

    // AC2 (undo): Undoing the confirmed coffee removes only the coffee count; the promise stays
    // confirmed, the expense stays pending review, the receipt and raw text remain.
    @MainActor
    func testAC2_UndoCoffeeDoesNotDeletePromise() throws {
        let (clock, _) = try shanghaiClock()
        let storeURL = tempDir.appendingPathComponent("pa05-ac2-undo-coffee.sqlite")
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let vm = TimelineViewModel(store: store, clock: clock)
        XCTAssertTrue(vm.loadEntries())
        let entry = try saveLunchEntry(in: vm)
        let added = try XCTUnwrap(vm.addLocalResults(entryId: entry.id, drafts: lunchDrafts(), requestId: "pa05-ac2b-add"))
        let receipt = try XCTUnwrap(vm.confirmSuggestedResults(entryId: entry.id, requestId: "pa05-ac2b-confirm"))
        let confirmed = vm.localResults(for: entry.id)
        let expense = try XCTUnwrap(confirmed.first { $0.category == .expenseCandidate })
        let coffee = try XCTUnwrap(confirmed.first { $0.category == .coffee })
        let promise = try XCTUnwrap(confirmed.first { $0.category == .promise })

        XCTAssertTrue(
            vm.undoLocalResult(entryId: entry.id, LocalResultGuard(id: coffee.id, expectedRevision: coffee.revision))
        )
        XCTAssertNil(vm.localResultErrorMessage)

        let afterUndo = vm.localResults(for: entry.id)
        XCTAssertEqual(afterUndo.count, 3, "Undo keeps every local result record; it does not delete it")
        XCTAssertEqual(afterUndo.map(\.id), [expense.id, coffee.id, promise.id])
        let undoneCoffee = try XCTUnwrap(afterUndo.first { $0.category == .coffee })
        XCTAssertEqual(undoneCoffee.state, .undone)
        XCTAssertEqual(undoneCoffee.revision, coffee.revision + 1)
        XCTAssertEqual(undoneCoffee.kind, .coffee(cups: 1), "The recorded cup count stays readable after undo")
        XCTAssertEqual(undoneCoffee.sourceVersionNumber, 1)

        let untouchedPromise = try XCTUnwrap(afterUndo.first { $0.category == .promise })
        let untouchedExpense = try XCTUnwrap(afterUndo.first { $0.category == .expenseCandidate })
        XCTAssertEqual(untouchedPromise.state, .confirmed, "Undoing coffee must not delete or undo the promise")
        XCTAssertEqual(untouchedPromise.revision, promise.revision)
        XCTAssertEqual(untouchedPromise.kind, promise.kind)
        XCTAssertEqual(untouchedExpense.state, .confirmed)
        XCTAssertEqual(untouchedExpense.revision, expense.revision)

        XCTAssertEqual(LocalResultSummary.coffeeCupCount(in: vm.localResults(for: entry.id)), 0)
        XCTAssertEqual(LocalResultSummary.confirmedPromiseCount(in: vm.localResults(for: entry.id)), 1)
        XCTAssertEqual(LocalResultSummary.pendingReviewExpenseCents(in: vm.localResults(for: entry.id)), 26800)
        XCTAssertEqual(
            LocalResultSummary.detailSummaryText(for: afterUndo),
            "支出候选待核对 ¥268.00 · 咖啡 0 杯 · 承诺 1 条"
        )
        XCTAssertEqual(
            LocalResultSummary.cardSummaryText(for: afterUndo),
            "支出候选待核对 · 承诺 1 条",
            "The timeline main card only counts confirmed positive facts"
        )

        let receiptAfterUndo = try XCTUnwrap(vm.latestLocalReceipt(for: entry.id))
        XCTAssertEqual(receiptAfterUndo.id, receipt.id)
        XCTAssertEqual(receiptAfterUndo.confirmedCount, 3)
        XCTAssertTrue(LocalResultSummary.receiptItemsText(for: receiptAfterUndo).contains("咖啡 1 杯（已撤销确认）"))
        XCTAssertTrue(LocalResultSummary.receiptItemsText(for: receiptAfterUndo).contains(lunchPromise))

        XCTAssertEqual(vm.entry(id: entry.id)?.rawText, lunchRawText)
        XCTAssertEqual(try store.fetchEntries().count, 1)

        // Restart reads back the undone coffee and the still-confirmed promise and receipt.
        let restartedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let restarted = TimelineViewModel(store: restartedStore, clock: clock)
        XCTAssertTrue(restarted.loadEntries())
        let restored = restarted.localResults(for: entry.id)
        XCTAssertEqual(restored.first { $0.category == .coffee }?.state, .undone)
        XCTAssertEqual(restored.first { $0.category == .promise }?.state, .confirmed)
        XCTAssertEqual(restored.first { $0.category == .expenseCandidate }?.state, .confirmed)
        XCTAssertEqual(LocalResultSummary.coffeeCupCount(in: restarted.localResults(for: entry.id)), 0)
        XCTAssertEqual(LocalResultSummary.confirmedPromiseCount(in: restarted.localResults(for: entry.id)), 1)
        XCTAssertEqual(LocalResultSummary.pendingReviewExpenseCents(in: restarted.localResults(for: entry.id)), 26800)
        XCTAssertEqual(restarted.latestLocalReceipt(for: entry.id)?.id, receipt.id)
        XCTAssertEqual(restarted.entry(id: entry.id)?.rawText, lunchRawText)
    }

    // AC3 (atomic): An interrupted add or confirm commit rolls back completely; after restart only
    // the complete old version or the complete new version is observable, never a partial commit.
    @MainActor
    func testAC3_InterruptedCommitShowsOnlyCompleteOldOrNewVersionAfterRestart() throws {
        let (clock, _) = try shanghaiClock()
        let storeURL = tempDir.appendingPathComponent("pa05-ac3-atomic.sqlite")

        // Fail the add commit after SQL writes were issued: nothing may become visible.
        do {
            let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
            let vm = TimelineViewModel(store: store, clock: clock)
            XCTAssertTrue(vm.loadEntries())
            let entry = try saveLunchEntry(in: vm)
            let faultStore = try SQLiteTimelineStore(
                storageURL: storeURL,
                clock: clock,
                faultInjector: WriteFaultInjector(remainingFailures: 1)
            )
            let faultVM = TimelineViewModel(store: faultStore, clock: clock)
            XCTAssertTrue(faultVM.loadEntries())
            XCTAssertNil(faultVM.addLocalResults(entryId: entry.id, drafts: lunchDrafts(), requestId: "pa05-ac3-add"))
            XCTAssertNotNil(faultVM.localResultErrorMessage)
            XCTAssertTrue(faultVM.localResults(for: entry.id).isEmpty)
        }

        // Restart: complete old version (zero local results, zero receipts).
        do {
            let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
            let vm = TimelineViewModel(store: store, clock: clock)
            XCTAssertTrue(vm.loadEntries())
            let entry = try XCTUnwrap(vm.entries.first)
            XCTAssertTrue(vm.localResults(for: entry.id).isEmpty, "Interrupted add must leave no partial suggestions")
            XCTAssertNil(vm.latestLocalReceipt(for: entry.id))
            XCTAssertTrue(try store.fetchAllLocalResults().isEmpty)

            // Retry with the same request identity succeeds once; replaying it deduplicates.
            let added = try XCTUnwrap(vm.addLocalResults(entryId: entry.id, drafts: lunchDrafts(), requestId: "pa05-ac3-add"))
            XCTAssertFalse(added.wasDeduplicated)
            XCTAssertEqual(added.results.count, 3)
            let replay = try XCTUnwrap(vm.addLocalResults(entryId: entry.id, drafts: lunchDrafts(), requestId: "pa05-ac3-add"))
            XCTAssertTrue(replay.wasDeduplicated)
            XCTAssertEqual(replay.results.map(\.id), added.results.map(\.id))
            XCTAssertEqual(vm.localResults(for: entry.id).count, 3)
        }

        // Fail the confirmation commit after SQL writes were issued.
        do {
            let faultStore = try SQLiteTimelineStore(
                storageURL: storeURL,
                clock: clock,
                faultInjector: WriteFaultInjector(remainingFailures: 1)
            )
            let vm = TimelineViewModel(store: faultStore, clock: clock)
            XCTAssertTrue(vm.loadEntries())
            let entry = try XCTUnwrap(vm.entries.first)
            XCTAssertNil(vm.confirmSuggestedResults(entryId: entry.id, requestId: "pa05-ac3-confirm"))
            XCTAssertNotNil(vm.localResultErrorMessage)
            XCTAssertTrue(vm.localResults(for: entry.id).allSatisfy { $0.state == .suggested })
            XCTAssertNil(vm.latestLocalReceipt(for: entry.id))
        }

        // Restart after the interrupted confirm: complete old version only.
        do {
            let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
            let vm = TimelineViewModel(store: store, clock: clock)
            XCTAssertTrue(vm.loadEntries())
            let entry = try XCTUnwrap(vm.entries.first)
            let results = vm.localResults(for: entry.id)
            XCTAssertEqual(results.count, 3)
            XCTAssertTrue(results.allSatisfy { $0.state == .suggested }, "No partial confirmation may survive")
            XCTAssertTrue(results.allSatisfy { $0.revision == 1 })
            XCTAssertNil(vm.latestLocalReceipt(for: entry.id))
            XCTAssertTrue(try store.fetchAllReceipts().isEmpty)
            XCTAssertEqual(LocalResultSummary.coffeeCupCount(in: vm.localResults(for: entry.id)), 0)
            XCTAssertEqual(LocalResultSummary.confirmedPromiseCount(in: vm.localResults(for: entry.id)), 0)
            XCTAssertEqual(LocalResultSummary.pendingReviewExpenseCents(in: vm.localResults(for: entry.id)), 0)

            // Retry the same request -> complete new version; replay returns the same receipt.
            let receipt = try XCTUnwrap(vm.confirmSuggestedResults(entryId: entry.id, requestId: "pa05-ac3-confirm"))
            XCTAssertFalse(receipt.wasDeduplicated)
            XCTAssertEqual(receipt.confirmedCount, 3)
            XCTAssertEqual(LocalResultSummary.coffeeCupCount(in: vm.localResults(for: entry.id)), 1)
            let originalItems = results.map { LocalResultGuard(id: $0.id, expectedRevision: $0.revision) }
            let replayed = try store.confirmLocalResults(entryId: entry.id, items: originalItems, requestId: "pa05-ac3-confirm")
            XCTAssertTrue(replayed.wasDeduplicated)
            XCTAssertEqual(replayed.id, receipt.id)
            XCTAssertEqual(try store.fetchAllReceipts().count, 1)
        }

        // Final restart: complete new version with a single receipt.
        do {
            let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
            XCTAssertEqual(try store.fetchEntries().count, 1)
            let results = try store.fetchAllLocalResults()
            XCTAssertEqual(results.count, 3)
            XCTAssertTrue(results.allSatisfy { $0.state == .confirmed })
            XCTAssertTrue(results.allSatisfy { $0.revision == 2 })
            let receipts = try store.fetchAllReceipts()
            XCTAssertEqual(receipts.count, 1)
            XCTAssertEqual(receipts.first?.confirmedCount, 3)
            let finalEntryId = try XCTUnwrap(store.fetchEntries().first).id
            XCTAssertEqual(try store.fetchEntry(id: finalEntryId)?.rawText, lunchRawText)
        }
    }

    // AC3 (stale edit): An edit carrying an outdated revision is rejected and never overwrites the
    // newer value; a confirmation carrying an outdated revision changes nothing at all.
    @MainActor
    func testAC3_StaleEditAndConfirmationAreRejectedWithoutOverwriting() throws {
        let (clock, _) = try shanghaiClock()
        let storeURL = tempDir.appendingPathComponent("pa05-ac3-stale.sqlite")
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let vm = TimelineViewModel(store: store, clock: clock)
        XCTAssertTrue(vm.loadEntries())
        let entry = try saveLunchEntry(in: vm)
        let added = try XCTUnwrap(vm.addLocalResults(entryId: entry.id, drafts: lunchDrafts(amountCents: 26800), requestId: "pa05-ac3-stale-add"))
        let expense = try XCTUnwrap(added.results.first { $0.category == .expenseCandidate })
        let coffee = try XCTUnwrap(added.results.first { $0.category == .coffee })
        let promise = try XCTUnwrap(added.results.first { $0.category == .promise })

        XCTAssertTrue(
            vm.editLocalResult(entryId: entry.id, LocalResultGuard(id: expense.id, expectedRevision: 1), kind: .expenseCandidate(amountCents: 28600)
            )
        )
        XCTAssertEqual(vm.localResults(for: entry.id).first { $0.id == expense.id }?.revision, 2)

        // Stale edit based on revision 1 is rejected and keeps the newer 286 value.
        XCTAssertFalse(
            vm.editLocalResult(entryId: entry.id, LocalResultGuard(id: expense.id, expectedRevision: 1), kind: .expenseCandidate(amountCents: 99900)
            )
        )
        XCTAssertEqual(vm.localResultErrorMessage, "内容已过期，请重新查看后再试")
        let afterStaleEdit = vm.localResults(for: entry.id)
        XCTAssertEqual(afterStaleEdit.filter { $0.category == .expenseCandidate }.count, 1)
        XCTAssertEqual(afterStaleEdit.first { $0.id == expense.id }?.kind, .expenseCandidate(amountCents: 28600))
        XCTAssertEqual(afterStaleEdit.first { $0.id == expense.id }?.revision, 2)
        XCTAssertThrowsError(
            try store.editLocalResult(LocalResultGuard(id: expense.id, expectedRevision: 1), kind: .expenseCandidate(amountCents: 99900))
        ) { error in
            XCTAssertEqual(error as? TimelineStoreError, .staleLocalResultRevision)
        }

        // Edit the coffee to 2 cups so the earlier promise/coffee revisions become stale for confirm.
        XCTAssertTrue(vm.editLocalResult(entryId: entry.id, LocalResultGuard(id: coffee.id, expectedRevision: 1), kind: .coffee(cups: 2)))
        let staleItems = [
            LocalResultGuard(id: expense.id, expectedRevision: 2),
            LocalResultGuard(id: coffee.id, expectedRevision: 1),
            LocalResultGuard(id: promise.id, expectedRevision: 1)
        ]
        XCTAssertThrowsError(
            try store.confirmLocalResults(entryId: entry.id, items: staleItems, requestId: "pa05-ac3-stale-confirm")
        ) { error in
            XCTAssertEqual(error as? TimelineStoreError, .staleLocalResultRevision)
        }
        let afterStaleConfirm = try store.fetchLocalResults(entryId: entry.id)
        XCTAssertEqual(afterStaleConfirm.count, 3)
        XCTAssertTrue(afterStaleConfirm.allSatisfy { $0.state == .suggested }, "A rejected confirm must change nothing")
        XCTAssertEqual(afterStaleConfirm.first { $0.id == coffee.id }?.kind, .coffee(cups: 2))
        XCTAssertEqual(afterStaleConfirm.first { $0.id == coffee.id }?.revision, 2)
        XCTAssertTrue(try store.fetchReceipts(entryId: entry.id).isEmpty)

        // The normal view-model confirm uses the fresh revisions and succeeds.
        let receipt = try XCTUnwrap(vm.confirmSuggestedResults(entryId: entry.id, requestId: "pa05-ac3-fresh-confirm"))
        XCTAssertEqual(receipt.confirmedCount, 3)
        XCTAssertEqual(LocalResultSummary.coffeeCupCount(in: vm.localResults(for: entry.id)), 2)
        XCTAssertEqual(LocalResultSummary.pendingReviewExpenseCents(in: vm.localResults(for: entry.id)), 28600)
        XCTAssertEqual(vm.entry(id: entry.id)?.rawText, lunchRawText)

        let restartedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        XCTAssertEqual(try restartedStore.fetchLocalResults(entryId: entry.id).first { $0.category == .expenseCandidate }?.valueText, "¥286.00")
        XCTAssertEqual(try restartedStore.fetchLocalResults(entryId: entry.id).first { $0.category == .coffee }?.valueText, "2 杯")
    }

    // AC3 (idempotent undo): Undoing the same item a second time converges to the same state and
    // never subtracts or counts extra; other results are unaffected.
    @MainActor
    func testAC3_SecondUndoDoesNotSubtractOrCountExtra() throws {
        let (clock, _) = try shanghaiClock()
        let storeURL = tempDir.appendingPathComponent("pa05-ac3-second-undo.sqlite")
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let vm = TimelineViewModel(store: store, clock: clock)
        XCTAssertTrue(vm.loadEntries())
        let entry = try saveLunchEntry(in: vm)
        let added = try XCTUnwrap(vm.addLocalResults(entryId: entry.id, drafts: lunchDrafts(), requestId: "pa05-ac3c-add"))
        _ = try XCTUnwrap(vm.confirmSuggestedResults(entryId: entry.id, requestId: "pa05-ac3c-confirm"))
        let confirmed = vm.localResults(for: entry.id)
        let coffee = try XCTUnwrap(confirmed.first { $0.category == .coffee })
        let expense = try XCTUnwrap(confirmed.first { $0.category == .expenseCandidate })
        let promise = try XCTUnwrap(confirmed.first { $0.category == .promise })
        XCTAssertEqual(confirmed.map(\.id), added.results.map(\.id))
        XCTAssertTrue(confirmed.allSatisfy { $0.revision == 2 })

        XCTAssertTrue(vm.undoLocalResult(entryId: entry.id, LocalResultGuard(id: coffee.id, expectedRevision: 2)))
        let afterFirstUndo = try XCTUnwrap(vm.localResults(for: entry.id).first { $0.id == coffee.id })
        XCTAssertEqual(afterFirstUndo.state, .undone)
        XCTAssertEqual(afterFirstUndo.revision, 3)
        XCTAssertEqual(LocalResultSummary.coffeeCupCount(in: vm.localResults(for: entry.id)), 0)

        // Second undo with the current revision and a replayed undo with the old revision: both no-op.
        XCTAssertTrue(vm.undoLocalResult(entryId: entry.id, LocalResultGuard(id: coffee.id, expectedRevision: 3)))
        XCTAssertTrue(vm.undoLocalResult(entryId: entry.id, LocalResultGuard(id: coffee.id, expectedRevision: 2)))
        let afterSecondUndo = try XCTUnwrap(vm.localResults(for: entry.id).first { $0.id == coffee.id })
        XCTAssertEqual(afterSecondUndo.state, .undone)
        XCTAssertEqual(afterSecondUndo.revision, 3, "A repeated undo must not bump revision or subtract again")
        XCTAssertEqual(afterSecondUndo.updatedAt, afterFirstUndo.updatedAt)
        XCTAssertEqual(LocalResultSummary.coffeeCupCount(in: vm.localResults(for: entry.id)), 0, "Coffee count stays at zero, never negative")
        XCTAssertEqual(LocalResultSummary.confirmedPromiseCount(in: vm.localResults(for: entry.id)), 1)
        XCTAssertEqual(LocalResultSummary.pendingReviewExpenseCents(in: vm.localResults(for: entry.id)), 26800)

        // Undo the expense twice: pending-review amount drops once to zero, never below zero.
        XCTAssertTrue(vm.undoLocalResult(entryId: entry.id, LocalResultGuard(id: expense.id, expectedRevision: 2)))
        XCTAssertEqual(LocalResultSummary.pendingReviewExpenseCents(in: vm.localResults(for: entry.id)), 0)
        XCTAssertTrue(vm.undoLocalResult(entryId: entry.id, LocalResultGuard(id: expense.id, expectedRevision: 3)))
        XCTAssertEqual(LocalResultSummary.pendingReviewExpenseCents(in: vm.localResults(for: entry.id)), 0, "Second expense undo must not subtract extra value")
        let expenseAfterUndo = try XCTUnwrap(vm.localResults(for: entry.id).first { $0.id == expense.id })
        XCTAssertEqual(expenseAfterUndo.state, .undone)
        XCTAssertEqual(expenseAfterUndo.revision, 3)
        XCTAssertEqual(LocalResultSummary.confirmedPromiseCount(in: vm.localResults(for: entry.id)), 1)

        let untouchedPromise = try XCTUnwrap(vm.localResults(for: entry.id).first { $0.id == promise.id })
        XCTAssertEqual(untouchedPromise.state, .confirmed)
        XCTAssertEqual(untouchedPromise.revision, 2)

        // Restart keeps the converged state.
        let restartedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let restarted = TimelineViewModel(store: restartedStore, clock: clock)
        XCTAssertTrue(restarted.loadEntries())
        let restored = restarted.localResults(for: entry.id)
        XCTAssertEqual(restored.first { $0.id == coffee.id }?.state, .undone)
        XCTAssertEqual(restored.first { $0.id == coffee.id }?.revision, 3)
        XCTAssertEqual(restored.first { $0.id == expense.id }?.state, .undone)
        XCTAssertEqual(restored.first { $0.id == expense.id }?.revision, 3)
        XCTAssertEqual(restored.first { $0.id == promise.id }?.state, .confirmed)
        XCTAssertEqual(LocalResultSummary.coffeeCupCount(in: restarted.localResults(for: entry.id)), 0)
        XCTAssertEqual(LocalResultSummary.pendingReviewExpenseCents(in: restarted.localResults(for: entry.id)), 0)
        XCTAssertEqual(LocalResultSummary.confirmedPromiseCount(in: restarted.localResults(for: entry.id)), 1)
        XCTAssertEqual(restarted.latestLocalReceipt(for: entry.id)?.confirmedCount, 3)
        XCTAssertEqual(restarted.entry(id: entry.id)?.rawText, lunchRawText)
        XCTAssertEqual(try restartedStore.fetchEntries().count, 1)
    }

    // User story 3 + domain validation: rejecting a suggestion removes only that suggestion so the
    // estimate stays private, invalid drafts change nothing, and CNY cents never go through floats.
    @MainActor
    func testS1_RejectSuggestionValidatesDraftsAndCNYCentsAreExact() throws {
        let (clock, _) = try shanghaiClock()
        let storeURL = tempDir.appendingPathComponent("pa05-s1-reject-validate.sqlite")
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let vm = TimelineViewModel(store: store, clock: clock)
        XCTAssertTrue(vm.loadEntries())
        let entry = try saveLunchEntry(in: vm)

        // Exact integer-cent parsing and formatting (no binary floating point).
        XCTAssertEqual(LocalResultKind.parseCNYToCents("268"), 26800)
        XCTAssertEqual(LocalResultKind.parseCNYToCents("286.5"), 28650)
        XCTAssertEqual(LocalResultKind.parseCNYToCents("286.05"), 28605)
        XCTAssertEqual(LocalResultKind.parseCNYToCents("0.01"), 1)
        XCTAssertNil(LocalResultKind.parseCNYToCents("0"))
        XCTAssertNil(LocalResultKind.parseCNYToCents("0.00"))
        XCTAssertNil(LocalResultKind.parseCNYToCents("-5"))
        XCTAssertNil(LocalResultKind.parseCNYToCents("1.234"))
        XCTAssertNil(LocalResultKind.parseCNYToCents("abc"))
        XCTAssertNil(LocalResultKind.parseCNYToCents(""))
        XCTAssertEqual(LocalResultKind.formatCNY(cents: 28600), "¥286.00")
        XCTAssertEqual(LocalResultKind.formatCNY(cents: 1), "¥0.01")
        XCTAssertEqual(LocalResultKind.yuanInputText(cents: 26800), "268")
        XCTAssertEqual(LocalResultKind.yuanInputText(cents: 26850), "268.5")
        XCTAssertEqual(LocalResultKind.yuanInputText(cents: 26805), "268.05")

        // Invalid drafts are rejected before any row is written.
        XCTAssertNil(vm.addLocalResults(entryId: entry.id, drafts: [LocalResultDraft(kind: .expenseCandidate(amountCents: 0))], requestId: "bad-zero-cents"))
        XCTAssertEqual(vm.localResultErrorMessage, "金额必须大于 0")
        XCTAssertNil(vm.addLocalResults(entryId: entry.id, drafts: [LocalResultDraft(kind: .coffee(cups: 0))], requestId: "bad-zero-cups"))
        XCTAssertEqual(vm.localResultErrorMessage, "杯数必须大于 0")
        XCTAssertNil(vm.addLocalResults(entryId: entry.id, drafts: [LocalResultDraft(kind: .promise(text: "   \n"))], requestId: "bad-blank-promise"))
        XCTAssertEqual(vm.localResultErrorMessage, "承诺内容不能为空")
        XCTAssertNil(vm.addLocalResults(entryId: entry.id, drafts: [], requestId: "bad-empty-batch"))
        XCTAssertNil(
            vm.addLocalResults(
                entryId: entry.id,
                drafts: [
                    LocalResultDraft(kind: .coffee(cups: 1)),
                    LocalResultDraft(kind: .coffee(cups: 2))
                ],
                requestId: "bad-duplicate-categories"
            )
        )
        XCTAssertTrue(vm.localResults(for: entry.id).isEmpty, "Rejected drafts must not leave partial results")
        XCTAssertTrue(try store.fetchAllLocalResults().isEmpty)

        // Add three, reject the promise suggestion only.
        let added = try XCTUnwrap(vm.addLocalResults(entryId: entry.id, drafts: lunchDrafts(), requestId: "pa05-s1-add"))
        let expense = try XCTUnwrap(added.results.first { $0.category == .expenseCandidate })
        let coffee = try XCTUnwrap(added.results.first { $0.category == .coffee })
        let promise = try XCTUnwrap(added.results.first { $0.category == .promise })

        // Stale reject (wrong revision) leaves the suggestion in place.
        XCTAssertFalse(vm.rejectLocalResult(entryId: entry.id, LocalResultGuard(id: promise.id, expectedRevision: 0)))
        XCTAssertEqual(vm.localResultErrorMessage, "内容已过期，请重新查看后再试")
        XCTAssertEqual(vm.localResults(for: entry.id).count, 3)

        XCTAssertTrue(vm.rejectLocalResult(entryId: entry.id, LocalResultGuard(id: promise.id, expectedRevision: promise.revision)))
        let afterReject = vm.localResults(for: entry.id)
        XCTAssertEqual(afterReject.map(\.id), [expense.id, coffee.id])
        XCTAssertFalse(afterReject.contains { $0.id == promise.id })
        XCTAssertEqual(afterReject.first { $0.id == expense.id }, expense)
        XCTAssertEqual(afterReject.first { $0.id == coffee.id }, coffee)
        XCTAssertEqual(vm.entry(id: entry.id)?.rawText, lunchRawText)
        XCTAssertEqual(try store.fetchEntries().count, 1)

        // Confirmed results cannot be rejected (they are undone instead).
        let receipt = try XCTUnwrap(vm.confirmSuggestedResults(entryId: entry.id, requestId: "pa05-s1-confirm"))
        XCTAssertEqual(receipt.confirmedCount, 2)
        let confirmedCoffee = try XCTUnwrap(vm.localResults(for: entry.id).first { $0.category == .coffee })
        XCTAssertFalse(vm.rejectLocalResult(entryId: entry.id, LocalResultGuard(id: confirmedCoffee.id, expectedRevision: confirmedCoffee.revision)))
        XCTAssertEqual(vm.localResultErrorMessage, "当前状态不能执行操作")
        XCTAssertEqual(vm.localResults(for: entry.id).first { $0.category == .coffee }?.state, .confirmed)

        // Restart: rejected suggestion stays gone, confirmed ones remain.
        let restartedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let restarted = TimelineViewModel(store: restartedStore, clock: clock)
        XCTAssertTrue(restarted.loadEntries())
        XCTAssertEqual(restarted.localResults(for: entry.id).map(\.id), [expense.id, coffee.id])
        XCTAssertEqual(LocalResultSummary.coffeeCupCount(in: restarted.localResults(for: entry.id)), 1)
        XCTAssertEqual(LocalResultSummary.confirmedPromiseCount(in: restarted.localResults(for: entry.id)), 0)
        XCTAssertEqual(LocalResultSummary.pendingReviewExpenseCents(in: restarted.localResults(for: entry.id)), 26800)
        XCTAssertEqual(restarted.entry(id: entry.id)?.rawText, lunchRawText)
    }

    // Free-exploration counterexample: a different synthetic brunch note, decimal cents, two cups,
    // a second add batch under a later source version, rejection, a date correction, repeated
    // undo, and readback after reopening in another device time zone.
    @MainActor
    func testFreeExploration_DifferentInputDecimalCentsMultiCupRejectSourceBindingAndReopen() throws {
        let (clock, tz) = try shanghaiClock()
        let rawText = "周六早午餐花了 88.5 元，两杯拿铁，答应妈妈周日打电话"
        let storeURL = tempDir.appendingPathComponent("pa05-explore-brunch.sqlite")
        let yesterday2355 = try makeLocalDate(2026, 12, 25, 23, 55, timeZone: tz)

        do {
            let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
            let vm = TimelineViewModel(store: store, clock: clock)
            XCTAssertTrue(vm.loadEntries())
            let entry = try saveLunchEntry(in: vm, rawText: rawText)

            let added = try XCTUnwrap(
                vm.addLocalResults(
                    entryId: entry.id,
                    drafts: [
                        LocalResultDraft(kind: .expenseCandidate(amountCents: 8850)),
                        LocalResultDraft(kind: .coffee(cups: 2)),
                        LocalResultDraft(kind: .promise(text: "  周日给妈妈打电话  "))
                    ],
                    requestId: "explore-add"
                )
            )
            XCTAssertEqual(added.results.map(\.valueText), ["¥88.50", "2 杯", "周日给妈妈打电话"], "Promise text is trimmed")
            XCTAssertTrue(added.results.allSatisfy { $0.sourceVersionNumber == 1 })
            let expense = try XCTUnwrap(added.results.first { $0.category == .expenseCandidate })
            let coffee = try XCTUnwrap(added.results.first { $0.category == .coffee })
            let promise = try XCTUnwrap(added.results.first { $0.category == .promise })

            XCTAssertTrue(
                vm.editLocalResult(entryId: entry.id, LocalResultGuard(id: expense.id, expectedRevision: 1), kind: .expenseCandidate(amountCents: 9999)
                )
            )
            XCTAssertTrue(
                vm.editLocalResult(entryId: entry.id, LocalResultGuard(id: promise.id, expectedRevision: 1), kind: .promise(text: "  周日晚上给妈妈打电话  ")
                )
            )
            let edited = vm.localResults(for: entry.id)
            XCTAssertEqual(edited.first { $0.id == expense.id }?.valueText, "¥99.99")
            XCTAssertEqual(edited.first { $0.id == promise.id }?.valueText, "周日晚上给妈妈打电话")
            XCTAssertEqual(edited.first { $0.id == promise.id }?.revision, 2)
            XCTAssertEqual(edited.first { $0.id == coffee.id }?.revision, 1)

            // Correct the source entry date: results keep binding to the version they came from.
            XCTAssertTrue(vm.correctEntryDate(id: entry.id, occurrence: .instant(yesterday2355)))
            XCTAssertEqual(vm.entry(id: entry.id)?.currentVersionNumber, 2)
            let afterCorrection = vm.localResults(for: entry.id)
            XCTAssertEqual(afterCorrection.map(\.id), [expense.id, coffee.id, promise.id])
            XCTAssertTrue(afterCorrection.allSatisfy { $0.sourceVersionNumber == 1 })
            XCTAssertEqual(vm.entry(id: entry.id)?.rawText, rawText)

            // A later add batch binds to the new source version; rejecting it leaves no trace.
            let extra = try XCTUnwrap(
                vm.addLocalResults(
                    entryId: entry.id,
                    drafts: [LocalResultDraft(kind: .expenseCandidate(amountCents: 1234))],
                    requestId: "explore-extra-add"
                )
            )
            let extraExpense = try XCTUnwrap(extra.results.first)
            XCTAssertEqual(extraExpense.sourceVersionNumber, 2)
            XCTAssertEqual(vm.localResults(for: entry.id).count, 4)
            XCTAssertTrue(vm.rejectLocalResult(entryId: entry.id, LocalResultGuard(id: extraExpense.id, expectedRevision: extraExpense.revision)))
            XCTAssertEqual(vm.localResults(for: entry.id).map(\.id), [expense.id, coffee.id, promise.id])

            let receipt = try XCTUnwrap(vm.confirmSuggestedResults(entryId: entry.id, requestId: "explore-confirm"))
            XCTAssertEqual(receipt.confirmedCount, 3)
            XCTAssertEqual(LocalResultSummary.pendingReviewExpenseCents(in: vm.localResults(for: entry.id)), 9999)
            XCTAssertEqual(LocalResultSummary.coffeeCupCount(in: vm.localResults(for: entry.id)), 2)
            XCTAssertEqual(LocalResultSummary.confirmedPromiseCount(in: vm.localResults(for: entry.id)), 1)
            XCTAssertEqual(
                LocalResultSummary.detailSummaryText(for: vm.localResults(for: entry.id)),
                "支出候选待核对 ¥99.99 · 咖啡 2 杯 · 承诺 1 条"
            )

            // Undo the coffee twice; the promise stays confirmed and the amount stays pending.
            let confirmedCoffee = try XCTUnwrap(vm.localResults(for: entry.id).first { $0.id == coffee.id })
            XCTAssertEqual(confirmedCoffee.revision, 2)
            XCTAssertTrue(vm.undoLocalResult(entryId: entry.id, LocalResultGuard(id: coffee.id, expectedRevision: 2)))
            XCTAssertTrue(vm.undoLocalResult(entryId: entry.id, LocalResultGuard(id: coffee.id, expectedRevision: 3)))
            let finalInSession = vm.localResults(for: entry.id)
            XCTAssertEqual(finalInSession.first { $0.id == coffee.id }?.state, .undone)
            XCTAssertEqual(finalInSession.first { $0.id == coffee.id }?.revision, 3)
            XCTAssertEqual(finalInSession.first { $0.id == promise.id }?.state, .confirmed)
            XCTAssertEqual(LocalResultSummary.coffeeCupCount(in: vm.localResults(for: entry.id)), 0)
            XCTAssertEqual(LocalResultSummary.confirmedPromiseCount(in: vm.localResults(for: entry.id)), 1)
            XCTAssertEqual(LocalResultSummary.pendingReviewExpenseCents(in: vm.localResults(for: entry.id)), 9999)
            XCTAssertEqual(LocalResultSummary.cardSummaryText(for: finalInSession), "支出候选待核对 · 承诺 1 条")
            XCTAssertEqual(try store.fetchEntries().count, 1, "Local results never create additional timeline entries")
        }

        // Reopen the same archive in a different device time zone and later wall clock.
        let ny = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let reopenedClock = LocalResultsFixedClock(
            date: try makeLocalDate(2026, 12, 27, 8, 0, timeZone: ny),
            timeZone: ny
        )
        let reopenedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: reopenedClock)
        let reopened = TimelineViewModel(store: reopenedStore, clock: reopenedClock)
        XCTAssertTrue(reopened.loadEntries())
        XCTAssertEqual(reopened.entries.count, 1)
        let entry = try XCTUnwrap(reopened.entries.first)
        XCTAssertEqual(entry.rawText, rawText)
        XCTAssertTrue(entry.rawText.contains("88.5"))
        XCTAssertEqual(entry.currentVersionNumber, 2)
        XCTAssertEqual(entry.eventDay, EventCalendarDay(year: 2026, month: 12, day: 25))
        XCTAssertEqual(entry.originalTimeZoneId, "Asia/Shanghai")

        let restored = reopened.localResults(for: entry.id)
        XCTAssertEqual(restored.count, 3)
        XCTAssertEqual(restored.map(\.category), [.expenseCandidate, .coffee, .promise])
        XCTAssertTrue(restored.allSatisfy { $0.sourceVersionNumber == 1 })
        let restoredExpense = try XCTUnwrap(restored.first { $0.category == .expenseCandidate })
        let restoredCoffee = try XCTUnwrap(restored.first { $0.category == .coffee })
        let restoredPromise = try XCTUnwrap(restored.first { $0.category == .promise })
        XCTAssertEqual(restoredExpense.kind, .expenseCandidate(amountCents: 9999))
        XCTAssertEqual(restoredExpense.state, .confirmed)
        XCTAssertEqual(restoredExpense.revision, 3, "One edit then the confirmation bump")
        XCTAssertEqual(restoredCoffee.kind, .coffee(cups: 2))
        XCTAssertEqual(restoredCoffee.state, .undone)
        XCTAssertEqual(restoredCoffee.revision, 3, "Confirmation bump then one undo; repeated undo stays 3")
        XCTAssertEqual(restoredPromise.kind, .promise(text: "周日晚上给妈妈打电话"))
        XCTAssertEqual(restoredPromise.state, .confirmed)
        XCTAssertEqual(restoredPromise.revision, 3, "One edit then the confirmation bump")
        XCTAssertEqual(LocalResultSummary.coffeeCupCount(in: reopened.localResults(for: entry.id)), 0)
        XCTAssertEqual(LocalResultSummary.confirmedPromiseCount(in: reopened.localResults(for: entry.id)), 1)
        XCTAssertEqual(LocalResultSummary.pendingReviewExpenseCents(in: reopened.localResults(for: entry.id)), 9999)
        let restoredReceipt = try XCTUnwrap(reopened.latestLocalReceipt(for: entry.id))
        XCTAssertEqual(restoredReceipt.requestId, "explore-confirm")
        XCTAssertEqual(restoredReceipt.confirmedCount, 3)
        XCTAssertEqual(restoredReceipt.confirmedAt, clock.date)
        reopened.selectDay(EventCalendarDay(year: 2026, month: 12, day: 25))
        XCTAssertTrue(reopened.dayEntries.map(\.id) == [entry.id], "Still one main timeline card")
    }

    // Migration: databases created by PA-01/PA-03 (legacy schema) and by PA-04 (versioned schema)
    // open safely, keep every existing record/source, and support local results without data loss.
    @MainActor
    func testMigration_LegacyPA01PA03AndPA04DatabasesOpenAndSupportLocalResults() throws {
        let tz = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let occurred = try makeLocalDate(2026, 12, 26, 12, 34, timeZone: tz)
        let occurredMs = Int64((occurred.timeIntervalSince1970 * 1000.0).rounded())
        let clock = LocalResultsFixedClock(date: occurred, timeZone: tz)

        // Fixture setup only: shared legacy DDL helper + synthetic rows; assertions stay public.
        let legacyURL = tempDir.appendingPathComponent("pa05-migrate-legacy.sqlite")
        let legacyEventId = UUID().uuidString
        let legacyCaptureId = UUID().uuidString
        let legacyReceiptId = UUID().uuidString
        var legacyDB: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(legacyURL.path, &legacyDB, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil), SQLITE_OK)
        let legacySQL = legacyDiskSchemaSQL(
            nullableOccurredAt: false,
            includesSpaceTables: true,
            includesVersionHistory: false
        ) + """

            INSERT INTO captures (id, request_id, raw_text, occurred_at_ms, original_tz_id, original_utc_offset_s, received_at_ms)
                VALUES ('\(legacyCaptureId)', 'legacy-req-1', '\(lunchRawText)', \(occurredMs), 'Asia/Shanghai', 28800, \(occurredMs));
            INSERT INTO events (id, capture_id, summary, occurred_at_ms, original_tz_id, original_utc_offset_s, received_at_ms, seq)
                VALUES ('\(legacyEventId)', '\(legacyCaptureId)', '\(lunchRawText)', \(occurredMs), 'Asia/Shanghai', 28800, \(occurredMs), 1);
            INSERT INTO receipts (id, capture_id, event_id, request_id, status, saved_at_ms)
                VALUES ('\(legacyReceiptId)', '\(legacyCaptureId)', '\(legacyEventId)', 'legacy-req-1', 'saved_locally', \(occurredMs));
            INSERT INTO space_sources (id, source_instance, space_id, space_name, observed_at_text, observed_at_ms, scope_id, categories_json, content_fingerprint, entry_count, is_stale, stale_reason, imported_at_ms)
                VALUES ('legacy-source', 'legacy-spaces/0.8.0', 's1', '旧空间', '2026-12-26T04:34:00Z', \(occurredMs), 'legacy-scope', '[]', 'fp-legacy', 1, 0, NULL, \(occurredMs));
            INSERT INTO space_entries (source_id, entry_id, category_key, category_name, title, status, phase, values_json, fingerprint, observed_at_text, seq)
                VALUES ('legacy-source', 'e1', 'expense', '支出', '旧来源午饭', '已核', 'done', '{"amount":268}', 'fp-e1', '2026-12-26T04:34:00Z', 0);
            INSERT INTO space_search_index (source_id, entry_id, haystack)
                VALUES ('legacy-source', 'e1', '旧来源午饭 expense amount 268');
            """
        var legacyError: UnsafeMutablePointer<CChar>?
        XCTAssertEqual(sqlite3_exec(legacyDB, legacySQL, nil, nil, &legacyError), SQLITE_OK, legacyError.map { String(cString: $0) } ?? "")
        if let legacyError { sqlite3_free(legacyError) }
        sqlite3_close(legacyDB)

        // Opening the legacy archive adds local-result tables and keeps PA-01/PA-03 data readable.
        let legacyStore = try SQLiteTimelineStore(storageURL: legacyURL, clock: clock)
        let legacyVM = TimelineViewModel(store: legacyStore, clock: clock)
        XCTAssertTrue(legacyVM.loadEntries())
        XCTAssertEqual(legacyVM.entries.count, 1)
        let migratedEntry = try XCTUnwrap(legacyVM.entries.first)
        XCTAssertEqual(migratedEntry.rawText, lunchRawText)
        XCTAssertEqual(migratedEntry.currentVersionNumber, 1)
        XCTAssertEqual(try legacyStore.fetchSources().count, 1)
        XCTAssertEqual(try legacyStore.fetchEntries(sourceId: "legacy-source").map(\.id), ["e1"])

        let legacyAdded = try XCTUnwrap(
            legacyVM.addLocalResults(entryId: migratedEntry.id, drafts: lunchDrafts(), requestId: "legacy-add")
        )
        XCTAssertEqual(legacyAdded.results.count, 3)
        let legacyReceipt = try XCTUnwrap(legacyVM.confirmSuggestedResults(entryId: migratedEntry.id, requestId: "legacy-confirm"))
        XCTAssertEqual(legacyReceipt.confirmedCount, 3)
        let legacyCoffee = try XCTUnwrap(legacyVM.localResults(for: migratedEntry.id).first { $0.category == .coffee })
        XCTAssertTrue(legacyVM.undoLocalResult(entryId: migratedEntry.id, LocalResultGuard(id: legacyCoffee.id, expectedRevision: legacyCoffee.revision)))
        XCTAssertEqual(LocalResultSummary.coffeeCupCount(in: legacyVM.localResults(for: migratedEntry.id)), 0)
        XCTAssertEqual(LocalResultSummary.confirmedPromiseCount(in: legacyVM.localResults(for: migratedEntry.id)), 1)

        let legacyRestartedStore = try SQLiteTimelineStore(storageURL: legacyURL, clock: clock)
        let legacyRestarted = TimelineViewModel(store: legacyRestartedStore, clock: clock)
        XCTAssertTrue(legacyRestarted.loadEntries())
        XCTAssertEqual(legacyRestarted.entries.count, 1)
        XCTAssertEqual(legacyRestarted.localResults(for: migratedEntry.id).count, 3)
        XCTAssertEqual(LocalResultSummary.coffeeCupCount(in: legacyRestarted.localResults(for: migratedEntry.id)), 0)
        XCTAssertEqual(LocalResultSummary.confirmedPromiseCount(in: legacyRestarted.localResults(for: migratedEntry.id)), 1)
        XCTAssertEqual(legacyRestarted.latestLocalReceipt(for: migratedEntry.id)?.confirmedCount, 3)
        XCTAssertEqual(try legacyRestartedStore.fetchSources().first?.id, "legacy-source")
        XCTAssertEqual(try legacyRestartedStore.fetchEntry(id: migratedEntry.id)?.rawText, lunchRawText)

        // Fixture setup only: a PA-04-shaped archive (nullable occurred_at_ms + event_versions +
        // current_version) created before local-result tables existed.
        let pa04URL = tempDir.appendingPathComponent("pa05-migrate-pa04.sqlite")
        let pa04EventId = UUID().uuidString
        let pa04CaptureId = UUID().uuidString
        let pa04ReceiptId = UUID().uuidString
        let pa04VersionId = UUID().uuidString
        var pa04DB: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(pa04URL.path, &pa04DB, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil), SQLITE_OK)
        let pa04SQL = legacyDiskSchemaSQL(
            nullableOccurredAt: true,
            includesSpaceTables: false,
            includesVersionHistory: true
        ) + """

            INSERT INTO captures (id, request_id, raw_text, occurred_at_ms, original_tz_id, original_utc_offset_s, received_at_ms)
                VALUES ('\(pa04CaptureId)', 'pa04-req-1', '\(lunchRawText)', \(occurredMs), 'Asia/Shanghai', 28800, \(occurredMs));
            INSERT INTO events (id, capture_id, summary, occurred_at_ms, original_tz_id, original_utc_offset_s, received_at_ms, seq, current_version)
                VALUES ('\(pa04EventId)', '\(pa04CaptureId)', '\(lunchRawText)', \(occurredMs), 'Asia/Shanghai', 28800, \(occurredMs), 1, 1);
            INSERT INTO event_versions (id, event_id, version_number, occurred_at_ms, original_tz_id, original_utc_offset_s, date_precision, occurred_day, created_at_ms)
                VALUES ('\(pa04VersionId)', '\(pa04EventId)', 1, \(occurredMs), 'Asia/Shanghai', 28800, 'instant', NULL, \(occurredMs));
            INSERT INTO receipts (id, capture_id, event_id, request_id, status, saved_at_ms)
                VALUES ('\(pa04ReceiptId)', '\(pa04CaptureId)', '\(pa04EventId)', 'pa04-req-1', 'saved_locally', \(occurredMs));
            """
        var pa04Error: UnsafeMutablePointer<CChar>?
        XCTAssertEqual(sqlite3_exec(pa04DB, pa04SQL, nil, nil, &pa04Error), SQLITE_OK, pa04Error.map { String(cString: $0) } ?? "")
        if let pa04Error { sqlite3_free(pa04Error) }
        sqlite3_close(pa04DB)

        let pa04Store = try SQLiteTimelineStore(storageURL: pa04URL, clock: clock)
        let pa04VM = TimelineViewModel(store: pa04Store, clock: clock)
        XCTAssertTrue(pa04VM.loadEntries())
        XCTAssertEqual(pa04VM.entries.count, 1)
        let existingEntry = try XCTUnwrap(pa04VM.entries.first)
        XCTAssertEqual(existingEntry.rawText, lunchRawText)
        XCTAssertEqual(existingEntry.currentVersionNumber, 1)
        let pa04Added = try XCTUnwrap(
            pa04VM.addLocalResults(entryId: existingEntry.id, drafts: lunchDrafts(), requestId: "pa04-add")
        )
        XCTAssertEqual(pa04Added.results.count, 3)
        let pa04Expense = try XCTUnwrap(pa04Added.results.first { $0.category == .expenseCandidate })
        XCTAssertTrue(
            pa04VM.editLocalResult(entryId: existingEntry.id, LocalResultGuard(id: pa04Expense.id, expectedRevision: 1), kind: .expenseCandidate(amountCents: 28600)
            )
        )
        let pa04Receipt = try XCTUnwrap(pa04VM.confirmSuggestedResults(entryId: existingEntry.id, requestId: "pa04-confirm"))
        XCTAssertEqual(pa04Receipt.confirmedCount, 3)

        let pa04RestartedStore = try SQLiteTimelineStore(storageURL: pa04URL, clock: clock)
        let pa04Restarted = TimelineViewModel(store: pa04RestartedStore, clock: clock)
        XCTAssertTrue(pa04Restarted.loadEntries())
        XCTAssertEqual(pa04Restarted.entries.count, 1)
        XCTAssertEqual(pa04Restarted.localResults(for: existingEntry.id).count, 3)
        XCTAssertEqual(LocalResultSummary.pendingReviewExpenseCents(in: pa04Restarted.localResults(for: existingEntry.id)), 28600)
        XCTAssertEqual(LocalResultSummary.coffeeCupCount(in: pa04Restarted.localResults(for: existingEntry.id)), 1)
        XCTAssertEqual(LocalResultSummary.confirmedPromiseCount(in: pa04Restarted.localResults(for: existingEntry.id)), 1)
        XCTAssertEqual(pa04Restarted.entry(id: existingEntry.id)?.rawText, lunchRawText)
        XCTAssertEqual(try pa04RestartedStore.fetchEntries().count, 1)
    }

    // S2: If the add commit succeeds but the follow-up refresh throws, retrying the same sheet
    // submission reuses the pending add request id, so the batch is deduplicated instead of duplicated.
    @MainActor
    func testAddRetryAfterPostCommitRefreshFailureDeduplicatesBatch() throws {
        let (clock, _) = try shanghaiClock()
        let storeURL = tempDir.appendingPathComponent("pa05-s2-refresh-retry.sqlite")
        let sqliteStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let store = RefreshFailingTimelineStore(underlying: sqliteStore, failingRefreshes: 1)
        let vm = TimelineViewModel(store: store, clock: clock)
        XCTAssertTrue(vm.loadEntries())
        let entry = try saveLunchEntry(in: vm)

        // Commit succeeds, refresh fails: the sheet stays open with an error and the view is stale.
        XCTAssertNil(vm.addLocalResults(entryId: entry.id, drafts: lunchDrafts()))
        XCTAssertEqual(vm.localResultErrorMessage, "未能保存本地结果，请重试")
        XCTAssertTrue(vm.localResults(for: entry.id).isEmpty)
        XCTAssertEqual(try sqliteStore.fetchAllLocalResults().count, 3, "The commit itself already landed")

        // Retrying the same submission reuses the pending request id; the store replays the batch.
        let retried = try XCTUnwrap(vm.addLocalResults(entryId: entry.id, drafts: lunchDrafts()))
        XCTAssertTrue(retried.wasDeduplicated)
        XCTAssertEqual(retried.results.count, 3)
        XCTAssertEqual(vm.localResults(for: entry.id).count, 3, "Retry must not append a second 3-item batch")
        XCTAssertEqual(try sqliteStore.fetchAllLocalResults().count, 3)
        XCTAssertNil(vm.localResultErrorMessage)

        // Once settled, a new submission creates a new batch as expected.
        let secondBatch = try XCTUnwrap(
            vm.addLocalResults(entryId: entry.id, drafts: [LocalResultDraft(kind: .coffee(cups: 2))])
        )
        XCTAssertFalse(secondBatch.wasDeduplicated)
        XCTAssertEqual(secondBatch.results.count, 1)
        XCTAssertEqual(vm.localResults(for: entry.id).count, 4)

        // Opening a fresh add sheet resets the pending id, so different drafts are never silently
        // replayed against an earlier failed submission's request id.
        store.armFailingRefreshes(1)
        XCTAssertNil(vm.addLocalResults(entryId: entry.id, drafts: [LocalResultDraft(kind: .promise(text: "新承诺"))]))
        XCTAssertEqual(try sqliteStore.fetchAllLocalResults().count, 5)
        vm.resetPendingLocalResultsAdd(entryId: entry.id)
        let freshAfterCancel = try XCTUnwrap(
            vm.addLocalResults(entryId: entry.id, drafts: [LocalResultDraft(kind: .promise(text: "另一条承诺"))])
        )
        XCTAssertFalse(freshAfterCancel.wasDeduplicated)
        XCTAssertEqual(freshAfterCancel.results.first?.kind, .promise(text: "另一条承诺"))
        XCTAssertEqual(vm.localResults(for: entry.id).count, 6)
    }

    // S3: In a mixed state (some results confirmed, some still suggested) the detail summary shows
    // both the pending suggestion count and the confirmed/settled summary.
    @MainActor
    func testMixedStateDetailSummaryShowsPendingAndConfirmed() throws {
        let (clock, _) = try shanghaiClock()
        let storeURL = tempDir.appendingPathComponent("pa05-s3-mixed-summary.sqlite")
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let vm = TimelineViewModel(store: store, clock: clock)
        XCTAssertTrue(vm.loadEntries())
        let entry = try saveLunchEntry(in: vm)
        _ = try XCTUnwrap(vm.addLocalResults(entryId: entry.id, drafts: lunchDrafts(), requestId: "mixed-batch-1"))
        _ = try XCTUnwrap(vm.confirmSuggestedResults(entryId: entry.id, requestId: "mixed-confirm-1"))
        XCTAssertEqual(
            LocalResultSummary.detailSummaryText(for: vm.localResults(for: entry.id)),
            "支出候选待核对 ¥268.00 · 咖啡 1 杯 · 承诺 1 条"
        )

        // Second batch stays suggested on top of the confirmed batch: mixed state shows both.
        let second = try XCTUnwrap(
            vm.addLocalResults(
                entryId: entry.id,
                drafts: [
                    LocalResultDraft(kind: .expenseCandidate(amountCents: 1000)),
                    LocalResultDraft(kind: .promise(text: "第二条承诺"))
                ],
                requestId: "mixed-batch-2"
            )
        )
        XCTAssertEqual(second.results.count, 2)
        let mixed = vm.localResults(for: entry.id)
        XCTAssertEqual(LocalResultSummary.suggestedCount(in: mixed), 2)
        XCTAssertEqual(LocalResultSummary.confirmedCount(in: mixed), 3)
        XCTAssertEqual(
            LocalResultSummary.detailSummaryText(for: mixed),
            "待确认 2 项建议 · 支出候选待核对 ¥268.00 · 咖啡 1 杯 · 承诺 1 条"
        )

        // Editing a pending suggestion keeps both halves of the summary; pending value is not
        // folded into the confirmed pending-review total.
        let pendingExpense = try XCTUnwrap(second.results.first { $0.category == .expenseCandidate })
        XCTAssertTrue(
            vm.editLocalResult(
                entryId: entry.id,
                LocalResultGuard(pendingExpense),
                kind: .expenseCandidate(amountCents: 2000)
            )
        )
        XCTAssertEqual(
            LocalResultSummary.detailSummaryText(for: vm.localResults(for: entry.id)),
            "待确认 2 项建议 · 支出候选待核对 ¥268.00 · 咖啡 1 杯 · 承诺 1 条"
        )

        // Confirming the second batch folds it into the confirmed totals and clears the pending half.
        let secondReceipt = try XCTUnwrap(vm.confirmSuggestedResults(entryId: entry.id, requestId: "mixed-confirm-2"))
        XCTAssertEqual(secondReceipt.confirmedCount, 2)
        let allConfirmed = vm.localResults(for: entry.id)
        XCTAssertEqual(LocalResultSummary.suggestedCount(in: allConfirmed), 0)
        XCTAssertEqual(
            LocalResultSummary.detailSummaryText(for: allConfirmed),
            "支出候选待核对 ¥288.00 · 咖啡 1 杯 · 承诺 2 条"
        )

        // Rejecting pending suggestions one by one returns to the settled-only summary.
        let third = try XCTUnwrap(
            vm.addLocalResults(
                entryId: entry.id,
                drafts: [
                    LocalResultDraft(kind: .coffee(cups: 1)),
                    LocalResultDraft(kind: .promise(text: "第三条承诺"))
                ],
                requestId: "mixed-batch-3"
            )
        )
        let pendingCoffee = try XCTUnwrap(third.results.first { $0.category == .coffee })
        XCTAssertTrue(vm.rejectLocalResult(entryId: entry.id, LocalResultGuard(pendingCoffee)))
        XCTAssertEqual(
            LocalResultSummary.detailSummaryText(for: vm.localResults(for: entry.id)),
            "待确认 1 项建议 · 支出候选待核对 ¥288.00 · 咖啡 1 杯 · 承诺 2 条"
        )
        let pendingPromise = try XCTUnwrap(third.results.first { $0.category == .promise })
        XCTAssertTrue(vm.rejectLocalResult(entryId: entry.id, LocalResultGuard(pendingPromise)))
        XCTAssertEqual(
            LocalResultSummary.detailSummaryText(for: vm.localResults(for: entry.id)),
            "支出候选待核对 ¥288.00 · 咖啡 1 杯 · 承诺 2 条"
        )
    }

    // J12: Amounts above Int32.max cents must format/parse exactly (no 32-bit format truncation).
    @MainActor
    func testLargeAmountsBeyondInt32CentsFormatParseAndPersistExactly() throws {
        XCTAssertEqual(LocalResultKind.formatCNY(cents: Int(Int32.max)), "¥21474836.47")
        XCTAssertEqual(LocalResultKind.formatCNY(cents: 3_000_000_000), "¥30000000.00")
        XCTAssertEqual(LocalResultKind.formatCNY(cents: 9_876_543_210), "¥98765432.10")
        XCTAssertEqual(LocalResultKind.formatCNY(cents: 9_876_543_205), "¥98765432.05")
        XCTAssertEqual(LocalResultKind.parseCNYToCents("30000000"), 3_000_000_000)
        XCTAssertEqual(LocalResultKind.parseCNYToCents("98765432.1"), 9_876_543_210)
        XCTAssertEqual(LocalResultKind.yuanInputText(cents: 3_000_000_000), "30000000")
        XCTAssertEqual(LocalResultKind.yuanInputText(cents: 9_876_543_205), "98765432.05")

        let (clock, _) = try shanghaiClock()
        let storeURL = tempDir.appendingPathComponent("pa05-large-amounts.sqlite")
        do {
            let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
            let vm = TimelineViewModel(store: store, clock: clock)
            XCTAssertTrue(vm.loadEntries())
            let entry = try saveLunchEntry(in: vm)
            let added = try XCTUnwrap(
                vm.addLocalResults(
                    entryId: entry.id,
                    drafts: lunchDrafts(amountCents: 9_876_543_205),
                    requestId: "large-add"
                )
            )
            XCTAssertEqual(added.results.first { $0.category == .expenseCandidate }?.valueText, "¥98765432.05")
            _ = try XCTUnwrap(vm.confirmSuggestedResults(entryId: entry.id, requestId: "large-confirm"))
            XCTAssertEqual(
                LocalResultSummary.detailSummaryText(for: vm.localResults(for: entry.id)),
                "支出候选待核对 ¥98765432.05 · 咖啡 1 杯 · 承诺 1 条"
            )
        }
        let restartedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let restarted = TimelineViewModel(store: restartedStore, clock: clock)
        XCTAssertTrue(restarted.loadEntries())
        let entry = try XCTUnwrap(restarted.entries.first)
        XCTAssertEqual(
            restarted.localResults(for: entry.id).first { $0.category == .expenseCandidate }?.kind,
            .expenseCandidate(amountCents: 9_876_543_205)
        )
        XCTAssertEqual(
            LocalResultSummary.pendingReviewExpenseCents(in: restarted.localResults(for: entry.id)),
            9_876_543_205
        )
    }

    // J11 migration: a development archive created by the earlier PA-05 build still has the
    // redundant local_result_receipts.confirmed_count column; opening it drops the column while
    // keeping receipts readable and new confirmations writable.
    @MainActor
    func testMigration_PriorDevArchiveWithConfirmedCountColumnOpensAndConfirmsWithoutIt() throws {
        let (clock, _) = try shanghaiClock()
        let storeURL = tempDir.appendingPathComponent("pa05-migrate-dev-receipts.sqlite")
        var entryId = UUID()
        do {
            let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
            let vm = TimelineViewModel(store: store, clock: clock)
            XCTAssertTrue(vm.loadEntries())
            let entry = try saveLunchEntry(in: vm)
            entryId = entry.id
            _ = try XCTUnwrap(vm.addLocalResults(entryId: entry.id, drafts: lunchDrafts(), requestId: "dev-add"))
            let receipt = try XCTUnwrap(vm.confirmSuggestedResults(entryId: entry.id, requestId: "dev-confirm"))
            XCTAssertEqual(receipt.confirmedCount, 3)
        }

        // Fixture setup only: put back the legacy column an earlier PA-05 dev archive had.
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(storeURL.path, &db, SQLITE_OPEN_READWRITE, nil), SQLITE_OK)
        var errorPointer: UnsafeMutablePointer<CChar>?
        let alterSQL = "ALTER TABLE local_result_receipts ADD COLUMN confirmed_count INTEGER NOT NULL DEFAULT 0; UPDATE local_result_receipts SET confirmed_count = 3;"
        XCTAssertEqual(sqlite3_exec(db, alterSQL, nil, nil, &errorPointer), SQLITE_OK, errorPointer.map { String(cString: $0) } ?? "")
        if let errorPointer { sqlite3_free(errorPointer) }
        sqlite3_close(db)

        let migratedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let migratedVM = TimelineViewModel(store: migratedStore, clock: clock)
        XCTAssertTrue(migratedVM.loadEntries())
        XCTAssertEqual(migratedVM.latestLocalReceipt(for: entryId)?.confirmedCount, 3)
        let addedAgain = try XCTUnwrap(
            migratedVM.addLocalResults(
                entryId: entryId,
                drafts: [LocalResultDraft(kind: .promise(text: "第二次确认"))],
                requestId: "dev-add-2"
            )
        )
        XCTAssertEqual(addedAgain.results.count, 1)
        let secondReceipt = try XCTUnwrap(migratedVM.confirmSuggestedResults(entryId: entryId, requestId: "dev-confirm-2"))
        XCTAssertEqual(secondReceipt.confirmedCount, 1)
        XCTAssertEqual(try migratedStore.fetchAllReceipts().count, 2)

        let restartedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        XCTAssertEqual(try restartedStore.fetchAllReceipts().map(\.confirmedCount).sorted(), [1, 3])
    }
}
