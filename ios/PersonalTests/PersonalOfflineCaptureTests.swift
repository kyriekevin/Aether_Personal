import XCTest
import PersonalCore

private struct FixedTimelineClock: TimelineClock {
    let date: Date
    let timeZone: TimeZone

    func now() -> Date { date }
    func currentTimeZone() -> TimeZone { timeZone }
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

    // AC2: Request ID rotates only after confirmed save; intentionally re-entering identical text saves a 2nd entry
    @MainActor
    func testAC2_ViewModelRotatesRequestIdOnlyAfterSuccessAndAllowsIntentionalDuplicateContent() throws {
        let clock = try fixedClock()
        let storeURL = tempDir.appendingPathComponent("personal-vm-dup.sqlite")
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let vm = TimelineViewModel(store: store)

        let initialRequestId = vm.currentRequestId
        vm.draftText = "喝了一杯水"
        let firstReceipt = vm.submitDraft()

        XCTAssertNotNil(firstReceipt)
        XCTAssertEqual(vm.entries.count, 1)
        XCTAssertEqual(vm.draftText, "")
        XCTAssertNotEqual(vm.currentRequestId, initialRequestId, "Request ID must rotate after confirmed save")

        vm.draftText = "喝了一杯水"
        let secondReceipt = vm.submitDraft()

        XCTAssertNotNil(secondReceipt)
        XCTAssertEqual(vm.entries.count, 2)
        XCTAssertNotEqual(firstReceipt?.entry.id, secondReceipt?.entry.id)

        let restartedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        XCTAssertEqual(try restartedStore.fetchEntries().count, 2)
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
        XCTAssertEqual(try store.fetchEntries().count, 0)

        // Fault cleared (one-shot consumed); retry persists exactly once
        let retryReceipt = vm.retrySubmit()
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
        XCTAssertEqual(store.configuredFileProtection, .complete)
        XCTAssertTrue(FileManager.default.fileExists(atPath: storeURL.path))

        // On real iOS hardware FileProtectionType is persisted in filesystem xattrs;
        // on macOS-hosted iOS Simulator host APFS omits it (returns nil).
        let attrs = try FileManager.default.attributesOfItem(atPath: storeURL.path)
        if let protection = attrs[.protectionKey] as? FileProtectionType {
            XCTAssertEqual(protection, .complete)
        }
    }
}
