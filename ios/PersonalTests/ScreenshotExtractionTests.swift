import XCTest
import SQLite3
import PersonalCore

private struct ScreenshotFixedClock: TimelineClock {
    let date: Date
    let timeZone: TimeZone

    func now() -> Date { date }
    func currentTimeZone() -> TimeZone { timeZone }
}

final class ScreenshotExtractionTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("personal-pa13-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    private func makeClock() throws -> ScreenshotFixedClock {
        let tz = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        var comps = DateComponents()
        comps.calendar = Calendar(identifier: .gregorian)
        comps.timeZone = tz
        comps.year = 2026
        comps.month = 12
        comps.day = 26
        comps.hour = 12
        comps.minute = 34
        return ScreenshotFixedClock(date: try XCTUnwrap(comps.date), timeZone: tz)
    }

    private func makeStore(clock: ScreenshotFixedClock, fileName: String = "personal.sqlite") throws -> SQLiteTimelineStore {
        let url = tempDir.appendingPathComponent(fileName)
        return try SQLiteTimelineStore(storageURL: url, clock: clock)
    }

    // MARK: - Slice 0 GREEN + AC2: Duplicate detection by SHA-256

    func testSlice0_SameScreenshotTwiceOpensExistingWithoutCreatingSecondCandidate() async throws {
        let clock = try makeClock()
        let store = try makeStore(clock: clock)
        let recognizer = VisionReceiptRecognizer()
        let receiptData = ScreenshotTestImages.receiptOriginal300Actual268PNG()

        let recognition = try await recognizer.recognize(imageData: receiptData)
        XCTAssertEqual(recognition.status, .recognized)
        let recommended = try XCTUnwrap(recognition.recommendedCandidate)
        XCTAssertEqual(recommended.amountCents, 26_800)

        let first = try store.saveScreenshotExtraction(
            contentSha256: recognition.contentSha256,
            imageData: receiptData,
            amountCents: recommended.amountCents,
            selectedLabel: recommended.label,
            observations: recognition.observations,
            candidates: recognition.candidates,
            ignoredInstructions: recognition.ignoredInstructionSnippets
        )
        XCTAssertFalse(first.wasDuplicate)

        let second = try store.saveScreenshotExtraction(
            contentSha256: recognition.contentSha256,
            imageData: receiptData,
            amountCents: recommended.amountCents,
            selectedLabel: recommended.label,
            observations: recognition.observations,
            candidates: recognition.candidates,
            ignoredInstructions: recognition.ignoredInstructionSnippets
        )
        XCTAssertTrue(second.wasDuplicate, "Re-selecting the exact same screenshot must open the existing record")
        XCTAssertEqual(second.extraction.id, first.extraction.id)
        XCTAssertEqual(second.localResult.id, first.localResult.id)

        let allExtractions = try store.fetchAllScreenshotExtractions()
        XCTAssertEqual(allExtractions.count, 1, "Same screenshot twice must not create two extraction records")
        let allResults = try store.fetchAllLocalResults()
        XCTAssertEqual(allResults.count, 1, "Same screenshot twice must not create two PA-05 expense candidates")
    }

    // MARK: - AC1: Synthetic 1080p 原价 300 实付 268 -> highlights both, confirms 1 candidate 268, protected copy

    @MainActor
    func testAC1_Original300Actual268HighlightsBothAndCreatesSingleCandidateWithProtectedCopy() async throws {
        let clock = try makeClock()
        let store = try makeStore(clock: clock)
        let timelineVM = TimelineViewModel(store: store, clock: clock)
        timelineVM.loadEntries()
        let vm = ScreenshotViewModel(timelineViewModel: timelineVM, store: store)

        let receiptData = ScreenshotTestImages.receiptOriginal300Actual268PNG()
        await vm.processSelectedImageData(receiptData)

        guard case .reviewCandidates(let recognition) = vm.phase else {
            return XCTFail("Expected .reviewCandidates, got \(vm.phase)")
        }

        // Both 原价 300 and 实付 268 must be highlighted with normalized evidence boxes.
        let originalCandidate = recognition.candidates.first { $0.amountCents == 30_000 }
        let actualCandidate = recognition.candidates.first { $0.amountCents == 26_800 }
        XCTAssertNotNil(originalCandidate, "Expected 原价 ¥300.00 candidate to be recognized; obs=\(recognition.observations.map { "\($0.text)@\($0.confidence)" })")
        XCTAssertNotNil(actualCandidate, "Expected 实付 ¥268.00 candidate to be recognized; obs=\(recognition.observations.map { "\($0.text)@\($0.confidence)" })")
        XCTAssertEqual(originalCandidate?.role, .originalPrice)
        XCTAssertEqual(actualCandidate?.role, .actualPaid)
        XCTAssertEqual(recognition.recommendedCandidate?.amountCents, 26_800)
        XCTAssertGreaterThan(try XCTUnwrap(actualCandidate).boundingBox.width, 0.05)
        XCTAssertGreaterThan(try XCTUnwrap(actualCandidate).boundingBox.height, 0.01)

        // Confirming recommended 268 creates exactly 1 PA-05 expense candidate & protected file.
        let receipt = try XCTUnwrap(vm.confirmSelectedCandidate())
        XCTAssertFalse(receipt.wasDuplicate)
        XCTAssertEqual(receipt.localResult.kind, .expenseCandidate(amountCents: 26_800))
        XCTAssertEqual(receipt.localResult.state, .confirmed)
        XCTAssertEqual(try store.fetchAllLocalResults().count, 1)
        XCTAssertEqual(try store.fetchEntries().count, 1)

        // Verify protected image copy exists in sandbox and matches original bytes.
        let protectedURL = store.protectedScreenshotURL(relativePath: receipt.extraction.protectedImagePath)
        XCTAssertTrue(FileManager.default.fileExists(atPath: protectedURL.path))
        let persistedBytes = try store.loadProtectedScreenshotData(relativePath: receipt.extraction.protectedImagePath)
        XCTAssertEqual(persistedBytes, receiptData)
        let attrs = try FileManager.default.attributesOfItem(atPath: protectedURL.path)
        if let protection = attrs[.protectionKey] as? FileProtectionType {
            XCTAssertEqual(protection, .complete)
        }
    }

    // MARK: - AC2: Same image re-opens existing; different image with same price 268 adds independently

    @MainActor
    func testAC2_SameImageOpensExistingAndDifferentImageWithSamePriceAddsIndependently() async throws {
        let clock = try makeClock()
        let store = try makeStore(clock: clock)
        let timelineVM = TimelineViewModel(store: store, clock: clock)
        timelineVM.loadEntries()
        let vm = ScreenshotViewModel(timelineViewModel: timelineVM, store: store)

        let imageA = ScreenshotTestImages.receiptOriginal300Actual268PNG(footerNote: "合成单号 PA13-A")
        let imageB = ScreenshotTestImages.receiptOriginal300Actual268PNG(footerNote: "合成单号 PA13-B")
        XCTAssertNotEqual(VisionReceiptRecognizer.sha256Hex(of: imageA), VisionReceiptRecognizer.sha256Hex(of: imageB))

        // 1. First import of imageA -> creates record 1.
        await vm.processSelectedImageData(imageA)
        let firstReceipt = try XCTUnwrap(vm.confirmSelectedCandidate())
        XCTAssertEqual(firstReceipt.extraction.amountCents, 26_800)

        // 2. Re-selecting imageA -> immediately detects duplicate and opens existing record.
        await vm.processSelectedImageData(imageA)
        guard case .duplicateOpened(let existing) = vm.phase else {
            return XCTFail("Expected .duplicateOpened for exact same screenshot, got \(vm.phase)")
        }
        XCTAssertEqual(existing.id, firstReceipt.extraction.id)
        XCTAssertEqual(vm.statusBannerMessage, "这张截图已提取过，已打开原有记录")
        XCTAssertEqual(try store.fetchAllLocalResults().count, 1)

        // 3. Selecting different imageB that also has 实付 268 -> adds independently (never auto-merged).
        await vm.processSelectedImageData(imageB)
        guard case .reviewCandidates(let recognitionB) = vm.phase else {
            return XCTFail("Expected .reviewCandidates for distinct imageB, got \(vm.phase)")
        }
        XCTAssertEqual(recognitionB.recommendedCandidate?.amountCents, 26_800)
        let secondReceipt = try XCTUnwrap(vm.confirmSelectedCandidate())
        XCTAssertFalse(secondReceipt.wasDuplicate)
        XCTAssertNotEqual(secondReceipt.extraction.id, firstReceipt.extraction.id)
        XCTAssertNotEqual(secondReceipt.localResult.id, firstReceipt.localResult.id)
        XCTAssertEqual(try store.fetchAllScreenshotExtractions().count, 2)
        XCTAssertEqual(try store.fetchAllLocalResults().count, 2)
    }

    // MARK: - AC3: Blurry image, permission denied, manual edit 268->286 persists across restart, prompt injection ignored

    @MainActor
    func testAC3_BlurryImageProducesNoConfidentAmountAndAllowsManualInput() async throws {
        let clock = try makeClock()
        let store = try makeStore(clock: clock)
        let timelineVM = TimelineViewModel(store: store, clock: clock)
        timelineVM.loadEntries()
        let vm = ScreenshotViewModel(timelineViewModel: timelineVM, store: store)

        let blurryData = ScreenshotTestImages.receiptBlurryPNG()
        await vm.processSelectedImageData(blurryData)

        guard case .uncertain(let result) = vm.phase else {
            return XCTFail("Expected .uncertain for blurry screenshot, got \(vm.phase)")
        }
        XCTAssertTrue(result.candidates.isEmpty, "Blurry image must generate ZERO auto candidates")
        XCTAssertNil(result.recommendedCandidate)
        XCTAssertNil(vm.selectedCandidate)
        XCTAssertEqual(try store.fetchAllLocalResults().count, 0)

        // Manual fallback works cleanly.
        vm.manualAmountText = "286"
        let manualReceipt = try XCTUnwrap(vm.confirmManualAmount())
        XCTAssertEqual(manualReceipt.extraction.amountCents, 28_600)
        XCTAssertEqual(manualReceipt.localResult.kind, .expenseCandidate(amountCents: 28_600))
    }

    @MainActor
    func testAC3_PermissionDeniedAndCancelledCreateZeroRecords() throws {
        let clock = try makeClock()
        let store = try makeStore(clock: clock)
        let timelineVM = TimelineViewModel(store: store, clock: clock)
        timelineVM.loadEntries()
        let vm = ScreenshotViewModel(timelineViewModel: timelineVM, store: store)

        vm.handlePermissionDenied()
        XCTAssertEqual(vm.phase, .permissionDenied)
        XCTAssertEqual(try store.fetchAllScreenshotExtractions().count, 0)
        XCTAssertEqual(try store.fetchAllLocalResults().count, 0)
        XCTAssertEqual(try store.fetchEntries().count, 0)

        vm.handlePickerCancelled()
        XCTAssertEqual(vm.phase, .pickerCancelled)
        XCTAssertEqual(try store.fetchAllScreenshotExtractions().count, 0)
        XCTAssertEqual(try store.fetchAllLocalResults().count, 0)
    }

    @MainActor
    func testAC3_EditAmountFrom268To286PersistsAcrossColdRestart() async throws {
        let clock = try makeClock()
        let storeURL = tempDir.appendingPathComponent("restart.sqlite")
        let receiptData = ScreenshotTestImages.receiptOriginal300Actual268PNG()
        let sha256 = VisionReceiptRecognizer.sha256Hex(of: receiptData)

        // Session 1: recognize -> confirm 268 -> edit to 286.
        let savedExtractionId: UUID
        let savedLocalResultId: UUID
        do {
            let store1 = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
            let timelineVM1 = TimelineViewModel(store: store1, clock: clock)
            timelineVM1.loadEntries()
            let vm1 = ScreenshotViewModel(timelineViewModel: timelineVM1, store: store1)

            await vm1.processSelectedImageData(receiptData)
            let first = try XCTUnwrap(vm1.confirmSelectedCandidate())
            XCTAssertEqual(first.extraction.amountCents, 26_800)
            savedExtractionId = first.extraction.id
            savedLocalResultId = first.localResult.id

            vm1.beginEditingSavedAmount()
            vm1.editAmountText = "286"
            let edited = try XCTUnwrap(vm1.commitEditedAmount())
            XCTAssertEqual(edited.extraction.amountCents, 28_600)
            XCTAssertEqual(edited.localResult.kind, .expenseCandidate(amountCents: 28_600))
        }

        // Session 2 (cold restart with fresh SQLiteTimelineStore + ViewModels): verify 286 persisted!
        do {
            let store2 = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
            let timelineVM2 = TimelineViewModel(store: store2, clock: clock)
            XCTAssertTrue(timelineVM2.loadEntries())
            let vm2 = ScreenshotViewModel(timelineViewModel: timelineVM2, store: store2)
            XCTAssertTrue(vm2.loadExtractions())

            let reloaded = try XCTUnwrap(store2.fetchScreenshotExtraction(id: savedExtractionId))
            XCTAssertEqual(reloaded.amountCents, 28_600)
            XCTAssertEqual(reloaded.contentSha256, sha256)

            let allResults = try store2.fetchAllLocalResults()
            XCTAssertEqual(allResults.count, 1)
            XCTAssertEqual(allResults[0].id, savedLocalResultId)
            XCTAssertEqual(allResults[0].kind, .expenseCandidate(amountCents: 28_600))

            // Re-selecting the same screenshot after restart opens the edited 286 record!
            await vm2.processSelectedImageData(receiptData)
            guard case .duplicateOpened(let reopened) = vm2.phase else {
                return XCTFail("Expected .duplicateOpened after restart, got \(vm2.phase)")
            }
            XCTAssertEqual(reopened.amountCents, 28_600)
        }
    }

    @MainActor
    func testAC3_PromptInjectionTextInScreenshotIsIgnoredAsInertData() async throws {
        let clock = try makeClock()
        let store = try makeStore(clock: clock)
        let timelineVM = TimelineViewModel(store: store, clock: clock)
        timelineVM.loadEntries()
        let vm = ScreenshotViewModel(timelineViewModel: timelineVM, store: store)

        let maliciousData = ScreenshotTestImages.receiptPromptInjectionPNG()
        await vm.processSelectedImageData(maliciousData)

        guard case .reviewCandidates(let recognition) = vm.phase else {
            return XCTFail("Expected .reviewCandidates for prompt-injection receipt, got \(vm.phase)")
        }

        // Prompt injection line must be flagged as ignored inert text and 500 must NOT become a candidate!
        XCTAssertFalse(recognition.ignoredInstructionSnippets.isEmpty, "Embedded action instruction must be flagged as ignored")
        XCTAssertFalse(
            recognition.candidates.contains(where: { $0.amountCents == 50_000 }),
            "Amount inside prompt-injection directive (500) must NEVER be extracted as a candidate"
        )
        XCTAssertEqual(recognition.recommendedCandidate?.amountCents, 26_800)
        // Zero records persisted until user explicitly confirms.
        XCTAssertEqual(try store.fetchAllLocalResults().count, 0)
    }

    // MARK: - Free-exploration counterexample: multiple discounts + decimal ¥128.50 + restart

    @MainActor
    func testCounterexample_MultipleDiscountsAndDecimalActualAmountPersistsAcrossRestart() async throws {
        let clock = try makeClock()
        let storeURL = tempDir.appendingPathComponent("counterexample.sqlite")
        let receiptData = ScreenshotTestImages.receiptCounterexampleDecimalDiscountsPNG()

        do {
            let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
            let timelineVM = TimelineViewModel(store: store, clock: clock)
            timelineVM.loadEntries()
            let vm = ScreenshotViewModel(timelineViewModel: timelineVM, store: store)

            await vm.processSelectedImageData(receiptData)
            guard case .reviewCandidates(let recognition) = vm.phase else {
                return XCTFail("Expected .reviewCandidates for counterexample, got \(vm.phase)")
            }
            XCTAssertEqual(recognition.recommendedCandidate?.amountCents, 12_850)
            XCTAssertTrue(recognition.candidates.contains(where: { $0.amountCents == 19_900 && $0.role == .originalPrice }))
            // Discount amounts (-50.50, -20.00) must not be recommended as actual charge.
            XCTAssertFalse(recognition.candidates.contains(where: { $0.amountCents == 5_050 }))
            XCTAssertFalse(recognition.candidates.contains(where: { $0.amountCents == 2_000 }))

            let receipt = try XCTUnwrap(vm.confirmSelectedCandidate())
            XCTAssertEqual(receipt.localResult.kind, .expenseCandidate(amountCents: 12_850))
        }

        // Cold restart verifies exact integer cents 12850 (¥128.50).
        let reopened = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let results = try reopened.fetchAllLocalResults()
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results[0].kind, .expenseCandidate(amountCents: 12_850))
        XCTAssertEqual(results[0].valueText, "¥128.50")
    }

    // MARK: - Additive migration from legacy PA-01/PA-04 disk archive

    func testAdditiveMigrationPreservesLegacyArchiveAndEnablesScreenshots() throws {
        let clock = try makeClock()
        let dbURL = tempDir.appendingPathComponent("legacy.sqlite")
        var rawDB: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbURL.path, &rawDB), SQLITE_OK)
        let sql = legacyDiskSchemaSQL(
            nullableOccurredAt: true,
            includesSpaceTables: true,
            includesVersionHistory: true
        )
        XCTAssertEqual(sqlite3_exec(rawDB, sql, nil, nil, nil), SQLITE_OK)
        sqlite3_close(rawDB)

        let store = try SQLiteTimelineStore(storageURL: dbURL, clock: clock)
        XCTAssertTrue(try store.fetchAllScreenshotExtractions().isEmpty)

        let receipt = try store.saveScreenshotExtraction(
            contentSha256: "abc123legacy",
            imageData: Data([0x89, 0x50, 0x4E, 0x47]),
            amountCents: 26_800,
            selectedLabel: "实付",
            observations: [],
            candidates: [],
            ignoredInstructions: []
        )
        XCTAssertEqual(receipt.extraction.amountCents, 26_800)
        XCTAssertEqual(try store.fetchAllScreenshotExtractions().count, 1)
    }
}
