import XCTest

final class NoteParseUITests: XCTestCase {
    private var isolatedStorePath: String!

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
        let name = "personal-pa07-uitest-\(UUID().uuidString).sqlite"
        isolatedStorePath = (NSTemporaryDirectory() as NSString).appendingPathComponent(name)
    }

    override func tearDownWithError() throws {
        if let path = isolatedStorePath {
            let fm = FileManager.default
            for suffix in ["", "-wal", "-shm"] {
                try? fm.removeItem(atPath: path + suffix)
            }
        }
        try super.tearDownWithError()
    }

    @MainActor
    private func makeApp(
        resetStore: Bool = false,
        parseMode: String = "deterministic",
        extraArguments: [String] = []
    ) -> XCUIApplication {
        let app = XCUIApplication()
        var args: [String] = [
            "--personal-store-path", isolatedStorePath,
            "--personal-fixed-clock", "2026-12-26T12:34:00+08:00",
            "--personal-fixed-tz", "Asia/Shanghai",
            "--personal-parse-mode", parseMode
        ]
        if resetStore {
            args.append("--personal-reset-store")
        }
        args.append(contentsOf: extraArguments)
        app.launchArguments = args
        return app
    }

    @MainActor
    private func saveScreenshot(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["PA07_EVIDENCE_DIR"], !dir.isEmpty else { return }
        let url = URL(fileURLWithPath: dir).appendingPathComponent("\(name).png")
        let data = XCUIScreen.main.screenshot().pngRepresentation
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url)
    }

    @MainActor
    private func saveNote(_ text: String, in app: XCUIApplication) {
        let editor = app.textViews["timeline.composer.input"]
        scrollToElement(editor, in: app, direction: .down)
        enterText(text, into: editor, in: app)
        let saveButton = app.buttons["timeline.composer.saveButton"]
        XCTAssertTrue(saveButton.waitForExistence(timeout: 5))
        XCTAssertTrue(saveButton.isEnabled)
        saveButton.tap()
    }

    @MainActor
    private func openFirstDetail(in app: XCUIApplication) {
        let cards = app.buttons.matching(identifier: "timeline.entry.card")
        scrollToElement(cards.firstMatch, in: app, direction: .up)
        if !cards.firstMatch.exists {
            scrollToElement(cards.firstMatch, in: app, direction: .down)
        }
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 5))
        cards.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["detail.rawText"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func tapBack(in app: XCUIApplication) {
        let navBar = app.navigationBars.firstMatch
        XCTAssertTrue(navBar.waitForExistence(timeout: 5))
        let back = navBar.buttons.element(boundBy: 0)
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()
    }

    @MainActor
    private func assertTouchTarget(_ element: XCUIElement, named name: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 5), "\(name) must exist", file: file, line: line)
        XCTAssertGreaterThanOrEqual(element.frame.height, 44.0, "\(name) height >= 44pt (actual \(element.frame.height))", file: file, line: line)
        XCTAssertGreaterThanOrEqual(element.frame.width, 44.0, "\(name) width >= 44pt (actual \(element.frame.width))", file: file, line: line)
    }

    // AC1 + AC3 (refusal) + AC5 (simulator demo):
    // Refusal sends zero requests -> then consent + analyze yields 3 candidates with evidence spans
    // -> edit 268 -> 286 -> confirm -> single main timeline card -> cold restart readback.
    @MainActor
    func testAC1_AC5_RefusalThenAnalyzeEditConfirmSingleCardAndRestart() throws {
        let rawText = "午饭我付了 268，另喝一杯冰美式，今晚把照片发给朋友"
        let app = makeApp(resetStore: true, parseMode: "deterministic")
        app.launch()

        saveNote(rawText, in: app)
        openFirstDetail(in: app)
        XCTAssertEqual(app.staticTexts["detail.rawText"].label, rawText)

        // Tap "分析原文" -> explicit single-note consent card appears.
        let analyzeButton = app.buttons["detail.parse.analyzeButton"]
        scrollToElement(analyzeButton, in: app)
        assertTouchTarget(analyzeButton, named: "detail.parse.analyzeButton")
        analyzeButton.tap()

        let consentTitle = app.staticTexts["detail.parse.consent.title"]
        scrollToElement(consentTitle, in: app)
        XCTAssertTrue(consentTitle.waitForExistence(timeout: 5))
        let refuseButton = app.buttons["detail.parse.consent.refuse"]
        let continueButton = app.buttons["detail.parse.consent.continue"]
        scrollToElement(refuseButton, in: app)
        assertTouchTarget(refuseButton, named: "detail.parse.consent.refuse")
        assertTouchTarget(continueButton, named: "detail.parse.consent.continue")
        saveScreenshot("ac5_01_consent_prompt")

        // Refuse outbound send -> zero requests, confirmed data remains empty.
        refuseButton.tap()
        let statusBanner = app.staticTexts["detail.parse.statusBanner"]
        XCTAssertTrue(statusBanner.waitForExistence(timeout: 5))
        XCTAssertTrue(statusBanner.label.contains("已拒绝外发"))
        XCTAssertEqual(staticTextLabel("detail.localResults.summary", in: app), "还没有本地结果")
        saveScreenshot("ac5_02_refusal_zero_request")

        // Re-open consent and continue analysis.
        scrollToElement(analyzeButton, in: app, direction: .down)
        analyzeButton.tap()
        scrollToElement(continueButton, in: app)
        XCTAssertTrue(continueButton.waitForExistence(timeout: 5))
        continueButton.tap()

        // 3 candidates appear with evidence spans; before confirmation, summary still says no confirmed results.
        let expValue = app.staticTexts["detail.parse.candidate.expense_candidate.value"]
        scrollToElement(expValue, in: app)
        XCTAssertTrue(expValue.waitForExistence(timeout: 5))
        XCTAssertEqual(expValue.label, "¥268.00")
        XCTAssertEqual(staticTextLabel("detail.localResults.summary", in: app), "还没有本地结果")

        let expEvidence = app.staticTexts["detail.parse.candidate.expense_candidate.evidence"]
        XCTAssertTrue(expEvidence.waitForExistence(timeout: 5))
        XCTAssertTrue(expEvidence.label.contains("午饭我付了 268"))
        saveScreenshot("ac5_03_candidates_with_evidence")

        // Edit guessed expense 268 -> 286 via shared LocalResultEditorSheet.
        let editExpButton = app.buttons["detail.parse.candidate.expense_candidate.edit"]
        scrollToElement(editExpButton, in: app)
        assertTouchTarget(editExpButton, named: "detail.parse.candidate.expense_candidate.edit")
        editExpButton.tap()

        let amountField = app.textFields["localResultEditor.expense.amount"]
        XCTAssertTrue(amountField.waitForExistence(timeout: 5))
        let clearBtn = app.buttons["localResultEditor.expense.clear"]
        if clearBtn.waitForExistence(timeout: 2) { clearBtn.tap() }
        enterText("286", into: amountField, in: app)
        let editorConfirm = app.buttons["localResultEditor.confirm"]
        XCTAssertTrue(editorConfirm.waitForExistence(timeout: 5))
        editorConfirm.tap()

        XCTAssertTrue(expValue.waitForExistence(timeout: 5))
        XCTAssertEqual(expValue.label, "¥286.00")

        // Confirm all 3 parsed suggestions.
        let confirmParseBtn = app.buttons["detail.parse.confirmButton"]
        scrollToElement(confirmParseBtn, in: app)
        assertTouchTarget(confirmParseBtn, named: "detail.parse.confirmButton")
        XCTAssertTrue(confirmParseBtn.isEnabled)
        confirmParseBtn.tap()

        let receiptCount = app.staticTexts["detail.localReceipt.confirmedCount"]
        scrollToElement(receiptCount, in: app)
        XCTAssertTrue(receiptCount.waitForExistence(timeout: 5))
        XCTAssertEqual(receiptCount.label, "已确认 3 项")
        XCTAssertEqual(staticTextLabel("detail.localResults.summary", in: app), "支出候选待核对 ¥286.00 · 咖啡 1 杯 · 承诺 1 条")
        // Confirmed candidate cards must not duplicate PA-05 localResultCards.
        XCTAssertFalse(app.staticTexts["detail.parse.candidate.expense_candidate.value"].exists, "Parse candidate cards must hide once confirmed so PA-05 cards stay single source of truth")
        let localExpenseValue = app.staticTexts["detail.localResult.expense_candidate.value"]
        scrollToElement(localExpenseValue, in: app, direction: .down)
        XCTAssertTrue(localExpenseValue.waitForExistence(timeout: 5))
        XCTAssertEqual(localExpenseValue.label, "¥286.00")
        let parseReceiptSummary = app.staticTexts["detail.parse.receiptSummary"]
        scrollToElement(parseReceiptSummary, in: app, direction: .down)
        XCTAssertTrue(parseReceiptSummary.waitForExistence(timeout: 5))
        XCTAssertEqual(parseReceiptSummary.label, "本次分析记录已存本机")
        saveScreenshot("ac5_04_confirmed_local_receipt")

        // Navigate back to Timeline -> still ONE main lunch card.
        tapBack(in: app)
        let cards = app.buttons.matching(identifier: "timeline.entry.card")
        scrollToElement(cards.firstMatch, in: app, direction: .up)
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(cards.count, 1)
        XCTAssertTrue(cards.firstMatch.label.contains("咖啡 1 杯"))
        XCTAssertTrue(cards.firstMatch.label.contains("承诺 1 条"))
        saveScreenshot("ac5_05_timeline_single_card")

        // Cold restart persistence check (raw text, PA-05 results, AND PA-07 parse receipt & confirmed guard).
        app.terminate()
        let relaunched = makeApp(resetStore: false, parseMode: "deterministic")
        relaunched.launch()
        let relaunchedCards = relaunched.buttons.matching(identifier: "timeline.entry.card")
        scrollToElement(relaunchedCards.firstMatch, in: relaunched, direction: .up)
        XCTAssertTrue(relaunchedCards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(relaunchedCards.count, 1)
        relaunchedCards.firstMatch.tap()
        XCTAssertTrue(relaunched.staticTexts["detail.rawText"].waitForExistence(timeout: 5))
        XCTAssertEqual(relaunched.staticTexts["detail.rawText"].label, rawText)
        let summaryAfterRestart = relaunched.staticTexts["detail.localResults.summary"]
        scrollToElement(summaryAfterRestart, in: relaunched)
        XCTAssertEqual(summaryAfterRestart.label, "支出候选待核对 ¥286.00 · 咖啡 1 杯 · 承诺 1 条")
        let receiptAfterRestart = relaunched.staticTexts["detail.parse.receiptSummary"]
        scrollToElement(receiptAfterRestart, in: relaunched)
        XCTAssertTrue(receiptAfterRestart.waitForExistence(timeout: 5), "Parse receipt summary must survive cold restart")
        XCTAssertEqual(receiptAfterRestart.label, "本次分析记录已存本机")
        let analyzeAfterRestart = relaunched.buttons["detail.parse.analyzeButton"]
        scrollToElement(analyzeAfterRestart, in: relaunched, direction: .down)
        XCTAssertTrue(analyzeAfterRestart.waitForExistence(timeout: 5))
        XCTAssertFalse(analyzeAfterRestart.isEnabled, "Analyze button must remain disabled on unchanged confirmed entry after restart")
        saveScreenshot("ac5_06_restart_readback")
    }

    // AC2 (UI): Two amounts + "刚才那个" disables confirmation until user explicitly picks an option.
    @MainActor
    func testAC2_AmbiguousTwoAmountsRequiresExplicitSelectionInUI() throws {
        let rawText = "午饭 268，下午茶 68，刚才那个算我的"
        let app = makeApp(resetStore: true, parseMode: "deterministic")
        app.launch()

        saveNote(rawText, in: app)
        openFirstDetail(in: app)

        let analyzeButton = app.buttons["detail.parse.analyzeButton"]
        scrollToElement(analyzeButton, in: app)
        analyzeButton.tap()
        let continueButton = app.buttons["detail.parse.consent.continue"]
        scrollToElement(continueButton, in: app)
        continueButton.tap()

        let confirmParseBtn = app.buttons["detail.parse.confirmButton"]
        scrollToElement(confirmParseBtn, in: app)
        XCTAssertTrue(confirmParseBtn.waitForExistence(timeout: 5))
        XCTAssertFalse(confirmParseBtn.isEnabled, "Confirm must remain disabled until user resolves disambiguation")
        saveScreenshot("ac2_01_disambiguation_required")

        let secondOption = app.buttons["detail.parse.disambiguation.option.1"]
        scrollToElement(secondOption, in: app, direction: .down)
        XCTAssertTrue(secondOption.waitForExistence(timeout: 5))
        secondOption.tap()

        scrollToElement(confirmParseBtn, in: app)
        XCTAssertTrue(confirmParseBtn.isEnabled)
        confirmParseBtn.tap()

        let summary = app.staticTexts["detail.localResults.summary"]
        scrollToElement(summary, in: app, direction: .down)
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        XCTAssertEqual(summary.label, "支出候选待核对 ¥68.00")
        saveScreenshot("ac2_02_disambiguation_confirmed_68")
    }

    // AC4 (UI): Re-analyzing the same pending entry reuses the requestId without duplicate items;
    // confirming disables duplicate re-parse until user explicitly undoes a confirmed item.
    @MainActor
    func testAC4_UIRetryIsIdempotentAndConfirmedGuardsDuplicateUntilUndo() throws {
        let rawText = "午饭我付了 268，另喝一杯冰美式，今晚把照片发给朋友"
        let app = makeApp(resetStore: true, parseMode: "deterministic")
        app.launch()

        saveNote(rawText, in: app)
        openFirstDetail(in: app)

        let analyzeButton = app.buttons["detail.parse.analyzeButton"]
        scrollToElement(analyzeButton, in: app)
        analyzeButton.tap()
        let continueButton = app.buttons["detail.parse.consent.continue"]
        scrollToElement(continueButton, in: app)
        continueButton.tap()

        let confirmParseBtn = app.buttons["detail.parse.confirmButton"]
        scrollToElement(confirmParseBtn, in: app)
        XCTAssertTrue(confirmParseBtn.waitForExistence(timeout: 5))
        XCTAssertTrue(confirmParseBtn.label.contains("3"))

        // Tap "重新分析原文" -> "继续分析" on the unchanged entry -> deduplicates with zero duplicate items.
        scrollToElement(analyzeButton, in: app, direction: .down)
        analyzeButton.tap()
        scrollToElement(continueButton, in: app)
        continueButton.tap()

        scrollToElement(confirmParseBtn, in: app)
        XCTAssertTrue(confirmParseBtn.waitForExistence(timeout: 5))
        XCTAssertTrue(confirmParseBtn.label.contains("3"), "UI retry must never create duplicate candidates")
        confirmParseBtn.tap()

        let receiptCount = app.staticTexts["detail.localReceipt.confirmedCount"]
        scrollToElement(receiptCount, in: app)
        XCTAssertTrue(receiptCount.waitForExistence(timeout: 5))
        XCTAssertEqual(receiptCount.label, "已确认 3 项")

        // Confirmed unchanged entry disables analyze button to prevent duplicate batch.
        scrollToElement(analyzeButton, in: app, direction: .down)
        XCTAssertTrue(analyzeButton.waitForExistence(timeout: 5))
        XCTAssertFalse(analyzeButton.isEnabled, "Analyze button must be disabled after confirming on unchanged basis")

        // Undoing one confirmed result changes the basis and re-enables analyze.
        let undoExpense = app.buttons["detail.localResult.expense_candidate.undo"]
        scrollToElement(undoExpense, in: app)
        XCTAssertTrue(undoExpense.waitForExistence(timeout: 5))
        undoExpense.tap()

        scrollToElement(analyzeButton, in: app, direction: .down)
        XCTAssertTrue(analyzeButton.waitForExistence(timeout: 5))
        XCTAssertTrue(analyzeButton.isEnabled, "Analyze button must re-enable after user undoes a confirmed result")
    }

    // AC5 + AC6 (UI): Timeout transitions to manual continuation while raw note stays saved,
    // and user can still manually add & confirm local results immediately.
    @MainActor
    func testAC5_AC6_TimeoutShowsManualContinuationAndManualEntryStillSaves() throws {
        let rawText = "超时后手动继续记录 268"
        let app = makeApp(
            resetStore: true,
            parseMode: "timeout",
            extraArguments: ["--personal-parse-timeout-ms", "2500"]
        )
        app.launch()

        saveNote(rawText, in: app)
        openFirstDetail(in: app)

        let analyzeButton = app.buttons["detail.parse.analyzeButton"]
        scrollToElement(analyzeButton, in: app)
        analyzeButton.tap()

        let continueButton = app.buttons["detail.parse.consent.continue"]
        scrollToElement(continueButton, in: app)
        continueButton.tap()

        // Processing banner renders immediately without blocking raw text or manual entry.
        let processingBanner = app.staticTexts["detail.parse.processingBanner"]
        XCTAssertTrue(processingBanner.waitForExistence(timeout: 2), "Processing banner must visibly appear before timeout")

        // After timeout, manual continuation state appears.
        let statusBanner = app.staticTexts["detail.parse.statusBanner"]
        XCTAssertTrue(statusBanner.waitForExistence(timeout: 8))
        XCTAssertTrue(statusBanner.label.contains("15 秒"))
        XCTAssertTrue(statusBanner.label.contains("手动"))
        saveScreenshot("ac5_07_timeout_manual_continuation")

        // Manual entry still saves and confirms cleanly.
        let manualAdd = app.buttons["detail.localResults.addButton"]
        scrollToElement(manualAdd, in: app)
        XCTAssertTrue(manualAdd.waitForExistence(timeout: 5))
        manualAdd.tap()

        let amountField = app.textFields["localResultEditor.expense.amount"]
        XCTAssertTrue(amountField.waitForExistence(timeout: 5))
        enterText("268", into: amountField, in: app)
        let promiseField = app.textFields["localResultEditor.promise.text"]
        scrollToElement(promiseField, in: app)
        enterText("今晚整理发票", into: promiseField, in: app)
        let sheetConfirm = app.buttons["localResultEditor.confirm"]
        scrollToElement(sheetConfirm, in: app)
        sheetConfirm.tap()

        let confirmManual = app.buttons["detail.localResults.confirmButton"]
        scrollToElement(confirmManual, in: app)
        XCTAssertTrue(confirmManual.waitForExistence(timeout: 5))
        confirmManual.tap()

        let receiptCount = app.staticTexts["detail.localReceipt.confirmedCount"]
        scrollToElement(receiptCount, in: app)
        XCTAssertTrue(receiptCount.waitForExistence(timeout: 5))
        XCTAssertEqual(receiptCount.label, "已确认 3 项")
        saveScreenshot("ac5_08_manual_saved_after_timeout")
    }

    // AX Large Text Light Mode
    @MainActor
    func testAX_LargeTextLightModeNoteParseUsable() throws {
        try runAccessibilityParseFlow(screenshotPrefix: "ax_light")
    }

    // AX Large Text Dark Mode
    @MainActor
    func testAX_LargeTextDarkModeNoteParseUsable() throws {
        try runAccessibilityParseFlow(screenshotPrefix: "ax_dark")
    }

    @MainActor
    private func runAccessibilityParseFlow(screenshotPrefix: String) throws {
        let rawText = "午饭我付了 268，另喝一杯冰美式，今晚把照片发给朋友"
        let app = makeApp(resetStore: true, parseMode: "deterministic")
        app.launch()

        saveNote(rawText, in: app)
        openFirstDetail(in: app)

        let analyzeButton = app.buttons["detail.parse.analyzeButton"]
        scrollToElement(analyzeButton, in: app, maxSwipes: 18)
        assertTouchTarget(analyzeButton, named: "detail.parse.analyzeButton")
        analyzeButton.tap()

        let continueButton = app.buttons["detail.parse.consent.continue"]
        scrollToElement(continueButton, in: app, maxSwipes: 18)
        assertTouchTarget(continueButton, named: "detail.parse.consent.continue")
        saveScreenshot("\(screenshotPrefix)_01_consent")
        continueButton.tap()

        let rejectExp = app.buttons["detail.parse.candidate.expense_candidate.reject"]
        scrollToElement(rejectExp, in: app, maxSwipes: 18)
        assertTouchTarget(rejectExp, named: "detail.parse.candidate.expense_candidate.reject")
        saveScreenshot("\(screenshotPrefix)_02_candidates")
        rejectExp.tap()

        let confirmBtn = app.buttons["detail.parse.confirmButton"]
        scrollToElement(confirmBtn, in: app, maxSwipes: 18)
        assertTouchTarget(confirmBtn, named: "detail.parse.confirmButton")
        confirmBtn.tap()

        let receiptCount = app.staticTexts["detail.localReceipt.confirmedCount"]
        scrollToElement(receiptCount, in: app, maxSwipes: 18)
        XCTAssertTrue(receiptCount.waitForExistence(timeout: 5))
        XCTAssertEqual(receiptCount.label, "已确认 2 项")
        saveScreenshot("\(screenshotPrefix)_03_confirmed")
    }
}
