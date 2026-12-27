import XCTest
import PersonalCore

private struct FixedTimelineClock: TimelineClock {
    let date: Date
    let timeZone: TimeZone

    func now() -> Date { date }
    func currentTimeZone() -> TimeZone { timeZone }
}

private final class ControllableTimelineStore: TimelineStore, @unchecked Sendable {
    private let underlying: any TimelineStore
    private let lock = NSLock()
    private var shouldFailFetch: Bool
    private var failAfterFirstSaveCommit: Bool

    init(
        underlying: any TimelineStore,
        shouldFailFetch: Bool = false,
        failAfterFirstSaveCommit: Bool = false
    ) {
        self.underlying = underlying
        self.shouldFailFetch = shouldFailFetch
        self.failAfterFirstSaveCommit = failAfterFirstSaveCommit
    }

    func setShouldFailFetch(_ value: Bool) {
        lock.lock()
        defer { lock.unlock() }
        shouldFailFetch = value
    }

    func saveCapture(rawText: String, requestId: String) throws -> SaveReceipt {
        try acknowledge(try underlying.saveCapture(rawText: rawText, requestId: requestId))
    }

    func saveCapture(rawText: String, requestId: String, occurrence: EventOccurrence) throws -> SaveReceipt {
        try acknowledge(try underlying.saveCapture(rawText: rawText, requestId: requestId, occurrence: occurrence))
    }

    private func acknowledge(_ receipt: SaveReceipt) throws -> SaveReceipt {
        lock.lock()
        let shouldThrow = failAfterFirstSaveCommit
        failAfterFirstSaveCommit = false
        lock.unlock()
        if shouldThrow {
            throw TimelineStoreError.diskWriteFailed("Simulated post-commit acknowledgement loss")
        }
        return receipt
    }

    func correctEntryDate(id: UUID, occurrence: EventOccurrence) throws -> TimelineEntry {
        try underlying.correctEntryDate(id: id, occurrence: occurrence)
    }

    func undoCorrection(id: UUID) throws -> TimelineEntry {
        try underlying.undoCorrection(id: id)
    }

    func fetchEntries() throws -> [TimelineEntry] {
        lock.lock()
        let fail = shouldFailFetch
        lock.unlock()
        if fail {
            throw TimelineStoreError.storageUnavailable("Simulated local archive read failure")
        }
        return try underlying.fetchEntries()
    }

    func fetchEntry(id: UUID) throws -> TimelineEntry? {
        try underlying.fetchEntry(id: id)
    }

    func addLocalResults(entryId: UUID, drafts: [LocalResultDraft], requestId: String) throws -> LocalResultsAddReceipt {
        try underlying.addLocalResults(entryId: entryId, drafts: drafts, requestId: requestId)
    }

    func editLocalResult(id: UUID, expectedRevision: Int, kind: LocalResultKind) throws -> LocalResult {
        try underlying.editLocalResult(id: id, expectedRevision: expectedRevision, kind: kind)
    }

    func rejectLocalResult(id: UUID, expectedRevision: Int) throws {
        try underlying.rejectLocalResult(id: id, expectedRevision: expectedRevision)
    }

    func confirmLocalResults(entryId: UUID, items: [LocalResultRevision], requestId: String) throws -> LocalConfirmationReceipt {
        try underlying.confirmLocalResults(entryId: entryId, items: items, requestId: requestId)
    }

    func undoLocalResult(id: UUID, expectedRevision: Int) throws -> LocalResult {
        try underlying.undoLocalResult(id: id, expectedRevision: expectedRevision)
    }

    func fetchLocalResults(entryId: UUID) throws -> [LocalResult] {
        try underlying.fetchLocalResults(entryId: entryId)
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

private final class ToggleFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Bool

    init(_ value: Bool) { self.value = value }

    var isEnabled: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return value
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            value = newValue
        }
    }
}

final class PersonalOfflineCaptureTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("personal-pa01-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    private func fixedClock() throws -> FixedTimelineClock {
        let tz = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        var comps = DateComponents()
        comps.calendar = Calendar(identifier: .gregorian)
        comps.timeZone = tz
        comps.year = 2026
        comps.month = 12
        comps.day = 26
        comps.hour = 12
        comps.minute = 34
        comps.second = 0
        let date = try XCTUnwrap(comps.date)
        return FixedTimelineClock(date: date, timeZone: tz)
    }

    // AC1: Offline multiline save -> immediate local receipt -> cold restart preserves exact text as single event
    func testAC1_SaveMultilineEntrySurvivesRestartVerbatimWithSingleEvent() throws {
        let clock = try fixedClock()
        let storeURL = tempDir.appendingPathComponent("personal.sqlite")
        let input = "午饭，先记下。\n今晚发照片"
        let requestId = "req-ac1-001"

        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let receipt = try store.saveCapture(rawText: input, requestId: requestId)

        XCTAssertEqual(receipt.entry.receiptStatus, .savedLocally)
        XCTAssertEqual(receipt.entry.receiptStatus.displayTitle, "已存本机")
        XCTAssertEqual(receipt.entry.rawText, input)
        XCTAssertFalse(receipt.entry.summary.isEmpty)
        XCTAssertEqual(receipt.entry.occurredAt, clock.date)
        XCTAssertEqual(receipt.entry.originalTimeZoneId, "Asia/Shanghai")
        XCTAssertEqual(receipt.entry.originalUtcOffsetSeconds, 8 * 3600)
        XCTAssertEqual(receipt.entry.receivedAt, clock.date)
        XCTAssertFalse(receipt.wasDeduplicated)

        // Simulate app termination & cold restart with a brand new store instance pointing to the same file
        let restartedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let entries = try restartedStore.fetchEntries()
        XCTAssertEqual(entries.count, 1)

        let restored = try XCTUnwrap(entries.first)
        XCTAssertEqual(restored.id, receipt.entry.id)
        XCTAssertEqual(restored.rawText, input)
        XCTAssertEqual(restored.receiptStatus, .savedLocally)
        XCTAssertEqual(restored.originalTimeZoneId, "Asia/Shanghai")
        XCTAssertEqual(restored.occurredAt, clock.date)
        XCTAssertEqual(restored.receivedAt, clock.date)

        let detail = try XCTUnwrap(restartedStore.fetchEntry(id: restored.id))
        XCTAssertEqual(detail.rawText, input)
    }

    // AC2: Same stable request ID submitted twice creates only 1 entry
    func testAC2_DoubleSubmissionWithSameRequestIdCreatesOnlyOneEntry() throws {
        let clock = try fixedClock()
        let storeURL = tempDir.appendingPathComponent("personal-dedup.sqlite")
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)

        let first = try store.saveCapture(rawText: "冰美式", requestId: "req-dup-001")
        let second = try store.saveCapture(rawText: "冰美式", requestId: "req-dup-001")

        XCTAssertFalse(first.wasDeduplicated)
        XCTAssertTrue(second.wasDeduplicated)
        XCTAssertEqual(first.entry.id, second.entry.id)
        XCTAssertEqual(first.receiptId, second.receiptId)

        let restartedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        XCTAssertEqual(try restartedStore.fetchEntries().count, 1)
    }

    // AC2: Rapid duplicate ViewModel submission creates only 1 entry; re-entering identical text creates 2 entries
    @MainActor
    func testAC2_ViewModelRapidDuplicateTriggerCreatesSingleEntryAndReentryCreatesTwo() throws {
        let clock = try fixedClock()
        let storeURL = tempDir.appendingPathComponent("personal-vm-rapid-dup.sqlite")
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let vm = TimelineViewModel(store: store)

        let initialRequestId = vm.currentRequestId
        vm.draftText = "喝了一杯水"

        // Rapid consecutive trigger for the same submission produces only 1 entry
        let firstReceipt = vm.submitDraft()
        let rapidDuplicate = vm.submitDraft()

        XCTAssertNotNil(firstReceipt)
        XCTAssertNil(rapidDuplicate, "Immediate second trigger on the same draft must not duplicate")
        XCTAssertEqual(vm.entries.count, 1)
        XCTAssertEqual(vm.draftText, "")
        XCTAssertNotEqual(vm.currentRequestId, initialRequestId, "Request ID must rotate after confirmed save")

        // Intentionally re-entering identical text creates a second distinct entry
        vm.draftText = "喝了一杯水"
        let secondReceipt = vm.submitDraft()

        XCTAssertNotNil(secondReceipt)
        XCTAssertEqual(vm.entries.count, 2)
        XCTAssertNotEqual(firstReceipt?.entry.id, secondReceipt?.entry.id)

        let restartedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        XCTAssertEqual(try restartedStore.fetchEntries().count, 2)
    }

    // AC2: Replay of same request ID through ViewModel after lost acknowledgement deduplicates to single entry
    @MainActor
    func testAC2_ViewModelReplayWithSameRequestIdDeduplicatesInStoreAndMemory() throws {
        let clock = try fixedClock()
        let storeURL = tempDir.appendingPathComponent("personal-vm-replay.sqlite")
        let sqliteStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let flakyAckStore = ControllableTimelineStore(underlying: sqliteStore, failAfterFirstSaveCommit: true)
        let vm = TimelineViewModel(store: flakyAckStore)

        let originalRequestId = vm.currentRequestId
        vm.draftText = "地铁换乘提醒"

        let firstAttempt = vm.submitDraft()
        XCTAssertNil(firstAttempt)
        XCTAssertEqual(vm.currentRequestId, originalRequestId)
        XCTAssertEqual(vm.draftText, "地铁换乘提醒")

        let replayAttempt = vm.submitDraft()
        XCTAssertNotNil(replayAttempt)
        XCTAssertTrue(replayAttempt?.wasDeduplicated == true)
        XCTAssertEqual(vm.entries.count, 1)
        XCTAssertEqual(try sqliteStore.fetchEntries().count, 1)
    }

    // AC2: Whitespace-only input cannot submit and creates zero entries
    @MainActor
    func testAC2_WhitespaceOnlyInputCannotSubmitAndCreatesZeroEntries() throws {
        let clock = try fixedClock()
        let storeURL = tempDir.appendingPathComponent("personal-blank.sqlite")
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let vm = TimelineViewModel(store: store)

        for blank in ["", "   ", "\n\n", " \t\r\n "] {
            XCTAssertThrowsError(try store.saveCapture(rawText: blank, requestId: UUID().uuidString)) { error in
                XCTAssertEqual(error as? TimelineStoreError, .emptyInput)
            }
            vm.draftText = blank
            XCTAssertFalse(vm.canSubmit)
            XCTAssertNil(vm.submitDraft())
        }

        XCTAssertEqual(try store.fetchEntries().count, 0)
    }

    // AC3: Disk write failure shows no success, preserves draft & request ID, retry persists once and survives restart
    @MainActor
    func testAC3_DiskWriteFailurePreservesDraftAndRetryPersistsSingleEntryAcrossRestart() throws {
        let clock = try fixedClock()
        let storeURL = tempDir.appendingPathComponent("personal-fault.sqlite")
        let faultInjector = WriteFaultInjector(remainingFailures: 1)
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock, faultInjector: faultInjector)
        let vm = TimelineViewModel(store: store)

        let originalText = "地铁断网，先记下。\n今晚发照片"
        let requestIdBeforeFailure = vm.currentRequestId
        vm.draftText = originalText

        // First attempt hits injected disk write failure
        let failedReceipt = vm.submitDraft()
        XCTAssertNil(failedReceipt)
        XCTAssertEqual(vm.entries.count, 0)
        XCTAssertNil(vm.lastSavedEntry)
        XCTAssertEqual(vm.draftText, originalText, "Draft must remain untouched on disk write failure")
        XCTAssertEqual(vm.currentRequestId, requestIdBeforeFailure, "Request ID must not rotate after failed save")
        XCTAssertNotNil(vm.saveErrorMessage)
        XCTAssertTrue(vm.canRetry)
        XCTAssertEqual(try store.fetchEntries().count, 0)

        // Clearing draft disables retry so user cannot trigger empty retry
        vm.draftText = "   "
        XCTAssertFalse(vm.canRetry)
        vm.draftText = originalText
        XCTAssertTrue(vm.canRetry)

        // Fault cleared (one-shot consumed); retry via single submitDraft() path persists exactly once
        let retryReceipt = vm.submitDraft()
        XCTAssertNotNil(retryReceipt)
        XCTAssertEqual(retryReceipt?.entry.receiptStatus, .savedLocally)
        XCTAssertNil(vm.saveErrorMessage)
        XCTAssertEqual(vm.draftText, "")
        XCTAssertEqual(vm.entries.count, 1)
        XCTAssertNotEqual(vm.currentRequestId, requestIdBeforeFailure)

        // Cold restart confirms exactly one persisted entry with verbatim content
        let restartedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let restored = try restartedStore.fetchEntries()
        XCTAssertEqual(restored.count, 1)
        XCTAssertEqual(restored.first?.rawText, originalText)
    }

    // Storage read failure exposes explicit error rather than silent empty list and preserves draft
    @MainActor
    func testStorageLoadFailureExposesErrorInsteadOfSilentEmptyListAndRecoversOnRetry() throws {
        let clock = try fixedClock()
        let storeURL = tempDir.appendingPathComponent("personal-load-failure.sqlite")
        let sqliteStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        _ = try sqliteStore.saveCapture(rawText: "已有的一条记录", requestId: "req-existing-001")

        let controlledStore = ControllableTimelineStore(underlying: sqliteStore, shouldFailFetch: true)
        let vm = TimelineViewModel(store: controlledStore)
        vm.draftText = "未保存草稿"

        XCTAssertFalse(vm.loadEntries())
        XCTAssertNotNil(vm.storageErrorMessage, "Storage read failure must expose explicit error instead of silent empty list")
        XCTAssertTrue(vm.entries.isEmpty)
        XCTAssertEqual(vm.draftText, "未保存草稿", "Draft must be preserved when storage load fails")

        // Retry after read failure resolves
        controlledStore.setShouldFailFetch(false)
        XCTAssertTrue(vm.loadEntries())
        XCTAssertNil(vm.storageErrorMessage)
        XCTAssertEqual(vm.entries.count, 1)
        XCTAssertEqual(vm.entries.first?.rawText, "已有的一条记录")
        XCTAssertEqual(vm.draftText, "未保存草稿")
    }

    // Primary store open failure does not silently fall back to temp storage; preserves draft and recovers on retry
    @MainActor
    func testPrimaryStoreOpenFailureExposesErrorPreservesDraftAndRecoversOnRetry() throws {
        let clock = try fixedClock()
        let storeURL = tempDir.appendingPathComponent("personal-open-recovery.sqlite")
        let shouldFailOpen = ToggleFlag(true)

        let vm = TimelineViewModel {
            if shouldFailOpen.isEnabled {
                throw TimelineStoreError.storageUnavailable("Primary container temporarily unavailable")
            }
            return try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        }

        XCTAssertFalse(vm.loadEntries())
        XCTAssertNotNil(vm.storageErrorMessage)
        XCTAssertTrue(vm.entries.isEmpty)

        // Attempting to save while store is unavailable must not claim savedLocally and must preserve draft & request ID
        let requestId = vm.currentRequestId
        vm.draftText = "容器暂不可用时的草稿"
        XCTAssertNil(vm.submitDraft())
        XCTAssertNil(vm.lastSavedEntry)
        XCTAssertEqual(vm.draftText, "容器暂不可用时的草稿")
        XCTAssertEqual(vm.currentRequestId, requestId)
        XCTAssertNotNil(vm.saveErrorMessage)
        XCTAssertFalse(FileManager.default.fileExists(atPath: storeURL.path))

        // Recover primary store -> retry load succeeds and subsequent save persists cleanly
        shouldFailOpen.isEnabled = false
        XCTAssertTrue(vm.loadEntries())
        XCTAssertNil(vm.storageErrorMessage)
        XCTAssertEqual(vm.draftText, "容器暂不可用时的草稿")

        let receipt = vm.submitDraft()
        XCTAssertEqual(receipt?.entry.receiptStatus, .savedLocally)
        XCTAssertNil(vm.saveErrorMessage)
        XCTAssertEqual(vm.entries.count, 1)

        let restartedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        XCTAssertEqual(try restartedStore.fetchEntries().count, 1)
    }

    // Free-exploration counterexample: emojis, blank lines, quotes, punctuation, SQL metacharacters, long line
    func testFreeExploration_EmojiMultilinePunctuationAndSpecialCharsSurviveRestartVerbatim() throws {
        let clock = try fixedClock()
        let storeURL = tempDir.appendingPathComponent("personal-explore.sqlite")
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)

        let exotic = """
          ☕️ 冰美式 #2 — "无糖" / '加冰'

        第三行保留尾部空格   
        🚀 明天 08:30 提醒; DROP TABLE captures; -- 这是一段故意超过六十个字符的长句子，用来确认详情全文逐字保存、不会被摘要截断改写！
        """

        let receipt = try store.saveCapture(rawText: exotic, requestId: "req-explore-001")
        XCTAssertEqual(receipt.entry.rawText, exotic)
        XCTAssertTrue(receipt.entry.summary.hasSuffix("…"))
        XCTAssertLessThanOrEqual(receipt.entry.summary.count, 61)

        let restartedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let restored = try XCTUnwrap(restartedStore.fetchEntry(id: receipt.entry.id))
        XCTAssertEqual(restored.rawText, exotic)
        XCTAssertEqual(restored.receiptStatus, .savedLocally)
        XCTAssertTrue(FileManager.default.fileExists(atPath: storeURL.path))

        // On real iOS hardware FileProtectionType is persisted in filesystem xattrs;
        // on macOS-hosted iOS Simulator host APFS omits it (returns nil).
        let attrs = try FileManager.default.attributesOfItem(atPath: storeURL.path)
        if let protection = attrs[.protectionKey] as? FileProtectionType {
            XCTAssertEqual(protection, .complete)
        }
    }
}
