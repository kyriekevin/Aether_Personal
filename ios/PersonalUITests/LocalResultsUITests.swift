import XCTest

final class LocalResultsUITests: XCTestCase {
    private enum ScrollDirection {
        case up
        case down
    }

    private var isolatedStorePath: String!

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
        let name = "personal-pa05-uitest-\(UUID().uuidString).sqlite"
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

    // MARK: - Helpers

    @MainActor
    private func makeApp(
        resetStore: Bool = false,
        extraArguments: [String] = []
    ) -> XCUIApplication {
        let app = XCUIApplication()
        var args: [String] = [
            "--personal-store-path", isolatedStorePath,
            "--personal-fixed-clock", "2026-12-26T12:34:00+08:00",
            "--personal-fixed-tz", "Asia/Shanghai"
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
        guard let dir = ProcessInfo.processInfo.environment["PA05_EVIDENCE_DIR"], !dir.isEmpty else { return }
        let url = URL(fileURLWithPath: dir).appendingPathComponent("\(name).png")
        let data = XCUIScreen.main.screenshot().pngRepresentation
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url)
    }

    @MainActor
    private func enterText(_ text: String, into element: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(element.waitForExistence(timeout: 5))
        element.tap()
        UIPasteboard.general.string = text
        element.press(forDuration: 0.8)
        let pasteItem = app.menuItems["Paste"].firstMatch
        let pasteZh = app.menuItems["粘贴"].firstMatch
        if pasteItem.waitForExistence(timeout: 2) {
            pasteItem.tap()
        } else if pasteZh.waitForExistence(timeout: 2) {
            pasteZh.tap()
        } else {
            element.typeText(text)
        }
    }

    @MainActor
    private func staticTextLabel(_ identifier: String, in app: XCUIApplication) -> String {
        let element = app.staticTexts.matching(identifier: identifier).firstMatch
        return element.exists ? element.label : ""
    }

    @MainActor
    private func waitForDisappear(_ element: XCUIElement, timeout: TimeInterval = 5) {
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: element)
        wait(for: [gone], timeout: timeout)
    }

    @MainActor
    private func waitForCards(_ cards: XCUIElementQuery, count: Int, timeout: TimeInterval = 5) {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if cards.count == count {
                return
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTAssertEqual(cards.count, count)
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
    private func scrollToElement(
        _ element: XCUIElement,
        in app: XCUIApplication,
        direction: ScrollDirection = .up,
        maxSwipes: Int = 12
    ) {
        for _ in 0..<maxSwipes {
            if element.exists && element.isHittable {
                return
            }
            switch direction {
            case .up:
                app.swipeUp()
            case .down:
                app.swipeDown()
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        }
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
    private func openDetail(from app: XCUIApplication) {
        let cards = app.buttons.matching(identifier: "timeline.entry.card")
        scrollToElement(cards.firstMatch, in: app, direction: .down)
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 5))
        cards.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["detail.rawText"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func addThreeSuggestions(amount: String, promise: String, in app: XCUIApplication) {
        let addButton = app.buttons["detail.localResults.addButton"]
        scrollToElement(addButton, in: app)
        XCTAssertTrue(addButton.waitForExistence(timeout: 5))
        addButton.tap()

        let amountField = app.textFields["localResultEditor.expense.amount"]
        XCTAssertTrue(amountField.waitForExistence(timeout: 5))
        enterText(amount, into: amountField, in: app)

        let promiseField = app.textFields["localResultEditor.promise.text"]
        scrollToElement(promiseField, in: app)
        XCTAssertTrue(promiseField.waitForExistence(timeout: 5))
        enterText(promise, into: promiseField, in: app)
        XCTAssertEqual(staticTextLabel("localResultEditor.coffee.cupsValue", in: app), "1 杯")

        let sheetConfirm = app.buttons["localResultEditor.confirm"]
        scrollToElement(sheetConfirm, in: app)
        XCTAssertTrue(sheetConfirm.waitForExistence(timeout: 5))
        XCTAssertTrue(sheetConfirm.isEnabled)
        sheetConfirm.tap()
        waitForDisappear(sheetConfirm)
    }

    @MainActor
    private func assertTouchTarget(_ element: XCUIElement, named name: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 5), "\(name) must exist", file: file, line: line)
        XCTAssertGreaterThanOrEqual(element.frame.height, 44.0, "\(name) height must be >= 44pt (actual \(element.frame.height))", file: file, line: line)
        XCTAssertGreaterThanOrEqual(element.frame.width, 44.0, "\(name) width must be >= 44pt (actual \(element.frame.width))", file: file, line: line)
    }

    @MainActor
    private func incrementStepper(named identifier: String, in app: XCUIApplication) {
        let namedStepper = app.steppers.matching(identifier: identifier).firstMatch
        let anyStepper = app.steppers.firstMatch
        let targetStepper = namedStepper.exists ? namedStepper : anyStepper
        if targetStepper.waitForExistence(timeout: 3) {
            let labeled = targetStepper.buttons["Increment"].firstMatch
            if labeled.exists {
                labeled.tap()
                return
            }
            let labeledZh = targetStepper.buttons["增加"].firstMatch
            if labeledZh.exists {
                labeledZh.tap()
                return
            }
            let incrementByIndex = targetStepper.buttons.element(boundBy: 1)
            if incrementByIndex.exists {
                incrementByIndex.tap()
                return
            }
        }
        let labeledButton = app.buttons["Increment"].firstMatch
        if labeledButton.waitForExistence(timeout: 2) {
            labeledButton.tap()
            return
        }
        let container = app.otherElements.matching(identifier: identifier).firstMatch
        if container.waitForExistence(timeout: 2) {
            container.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.5)).tap()
            return
        }
        XCTFail("Coffee stepper increment control not found")
    }

    @MainActor
    private func editSuggestion(
        categoryId: String,
        in app: XCUIApplication,
        performEdits: () -> Void
    ) {
        let editButton = app.buttons["detail.localResult.\(categoryId).edit"]
        scrollToElement(editButton, in: app)
        assertTouchTarget(editButton, named: "detail.localResult.\(categoryId).edit")
        editButton.tap()
        performEdits()
        let editConfirm = app.buttons["localResultEditor.confirm"]
        scrollToElement(editConfirm, in: app)
        XCTAssertTrue(editConfirm.waitForExistence(timeout: 5))
        editConfirm.tap()
        waitForDisappear(editConfirm)
    }

    // MARK: - AC4

    // AC4: From the raw note detail, manually add an expense candidate, one coffee and one promise;
    // correct the expense (268 -> 286), the coffee cups (1 -> 2) and the promise text; confirm into
    // one local receipt; see one timeline main card; undo coffee (promise stays); restart readback;
    // undo promise and then expense too; restart readback with all three undone and raw text intact.
    @MainActor
    func testAC4_ContinuousDemoManualSplitCorrectUndoAndRestartReadback() throws {
        let rawText = "午饭我付了 268，另喝一杯冰美式，今晚把照片发给朋友"
        let promiseText = "今晚把照片发给朋友"
        let correctedPromiseText = "今晚九点前把照片发给朋友"
        let app = makeApp(resetStore: true)
        app.launch()

        saveNote(rawText, in: app)
        let cards = app.buttons.matching(identifier: "timeline.entry.card")
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 5))
        waitForCards(cards, count: 1)
        saveScreenshot("ac4_01_timeline_single_raw_card")

        openDetail(from: app)
        XCTAssertEqual(app.staticTexts["detail.rawText"].label, rawText)
        let addButton = app.buttons["detail.localResults.addButton"]
        scrollToElement(addButton, in: app)
        XCTAssertTrue(addButton.waitForExistence(timeout: 5))
        XCTAssertEqual(staticTextLabel("detail.localResults.summary", in: app), "还没有本地结果")

        addThreeSuggestions(amount: "268", promise: promiseText, in: app)

        let expenseValue = app.staticTexts.matching(identifier: "detail.localResult.expense_candidate.value").firstMatch
        XCTAssertTrue(expenseValue.waitForExistence(timeout: 5))
        XCTAssertEqual(expenseValue.label, "¥268.00")
        XCTAssertEqual(staticTextLabel("detail.localResult.expense_candidate.state", in: app), "待确认")
        XCTAssertEqual(staticTextLabel("detail.localResult.coffee.value", in: app), "1 杯")
        XCTAssertEqual(staticTextLabel("detail.localResult.coffee.state", in: app), "待确认")
        XCTAssertEqual(staticTextLabel("detail.localResult.promise.value", in: app), promiseText)
        XCTAssertEqual(staticTextLabel("detail.localResult.promise.state", in: app), "待确认")
        XCTAssertEqual(staticTextLabel("detail.localResults.summary", in: app), "待确认 3 项建议")
        XCTAssertTrue(staticTextLabel("detail.localResult.expense_candidate.note", in: app).contains("待核对"))
        XCTAssertTrue(staticTextLabel("detail.localResult.promise.note", in: app).contains("本地意图"))
        saveScreenshot("ac4_02_three_suggestions")

        // Correct 1/3: expense 268 -> 286. Only one expense candidate remains; raw text still has 268.
        editSuggestion(categoryId: "expense_candidate", in: app) {
            let editAmount = app.textFields["localResultEditor.expense.amount"]
            XCTAssertTrue(editAmount.waitForExistence(timeout: 5))
            let clearExpense = app.buttons["localResultEditor.expense.clear"]
            XCTAssertTrue(clearExpense.waitForExistence(timeout: 5))
            clearExpense.tap()
            enterText("286", into: editAmount, in: app)
        }
        let expenseValues = app.staticTexts.matching(identifier: "detail.localResult.expense_candidate.value")
        XCTAssertEqual(expenseValues.count, 1, "Only one expense candidate may remain after the correction")
        XCTAssertEqual(expenseValues.firstMatch.label, "¥286.00")
        XCTAssertEqual(app.staticTexts["detail.rawText"].label, rawText)
        XCTAssertTrue(app.staticTexts["detail.rawText"].label.contains("268"))
        XCTAssertEqual(staticTextLabel("detail.localResult.coffee.value", in: app), "1 杯")
        XCTAssertEqual(staticTextLabel("detail.localResult.promise.value", in: app), promiseText)

        // Correct 2/3: coffee cups 1 -> 2.
        editSuggestion(categoryId: "coffee", in: app) {
            let cupsValue = app.staticTexts["localResultEditor.coffee.cupsValue"]
            XCTAssertTrue(cupsValue.waitForExistence(timeout: 5))
            XCTAssertEqual(cupsValue.label, "1 杯")
            incrementStepper(named: "localResultEditor.coffee.cups", in: app)
            let deadline = Date().addingTimeInterval(3)
            while Date() < deadline && staticTextLabel("localResultEditor.coffee.cupsValue", in: app) != "2 杯" {
                RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            }
            XCTAssertEqual(staticTextLabel("localResultEditor.coffee.cupsValue", in: app), "2 杯")
        }
        XCTAssertEqual(staticTextLabel("detail.localResult.coffee.value", in: app), "2 杯")
        XCTAssertEqual(staticTextLabel("detail.localResult.coffee.state", in: app), "待确认")
        XCTAssertEqual(staticTextLabel("detail.localResult.expense_candidate.value", in: app), "¥286.00")

        // Correct 3/3: promise text.
        editSuggestion(categoryId: "promise", in: app) {
            let promiseField = app.textFields["localResultEditor.promise.text"]
            XCTAssertTrue(promiseField.waitForExistence(timeout: 5))
            let clearPromise = app.buttons["localResultEditor.promise.clear"]
            XCTAssertTrue(clearPromise.waitForExistence(timeout: 5))
            clearPromise.tap()
            enterText(correctedPromiseText, into: promiseField, in: app)
        }
        let promiseValues = app.staticTexts.matching(identifier: "detail.localResult.promise.value")
        XCTAssertEqual(promiseValues.count, 1)
        XCTAssertEqual(promiseValues.firstMatch.label, correctedPromiseText)
        XCTAssertEqual(staticTextLabel("detail.localResult.promise.state", in: app), "待确认")
        XCTAssertEqual(app.staticTexts["detail.rawText"].label, rawText)
        XCTAssertEqual(staticTextLabel("detail.localResults.summary", in: app), "待确认 3 项建议")
        XCTAssertEqual(staticTextLabel("detail.localResult.expense_candidate.value", in: app), "¥286.00")
        XCTAssertEqual(staticTextLabel("detail.localResult.coffee.value", in: app), "2 杯")
        saveScreenshot("ac4_03_all_three_corrected")

        // One confirm commits all three corrected items and shows the local receipt.
        let confirmButton = app.buttons["detail.localResults.confirmButton"]
        scrollToElement(confirmButton, in: app)
        XCTAssertTrue(confirmButton.waitForExistence(timeout: 5))
        confirmButton.tap()
        waitForDisappear(confirmButton)
        let receiptTitle = app.staticTexts["detail.localReceipt.title"]
        XCTAssertTrue(receiptTitle.waitForExistence(timeout: 5))
        scrollToElement(receiptTitle, in: app)
        XCTAssertEqual(staticTextLabel("detail.localReceipt.confirmedCount", in: app), "已确认 3 项")
        let receiptItems = staticTextLabel("detail.localReceipt.items", in: app)
        XCTAssertTrue(receiptItems.contains("支出候选 ¥286.00"))
        XCTAssertTrue(receiptItems.contains("咖啡 2 杯"))
        XCTAssertTrue(receiptItems.contains(correctedPromiseText))
        XCTAssertTrue(staticTextLabel("detail.localReceipt.note", in: app).contains("不会写入任何外部系统"))
        XCTAssertEqual(staticTextLabel("detail.localResults.summary", in: app), "支出候选待核对 ¥286.00 · 咖啡 2 杯 · 承诺 1 条")
        XCTAssertEqual(staticTextLabel("detail.localResult.expense_candidate.state", in: app), "已确认")
        XCTAssertEqual(staticTextLabel("detail.localResult.coffee.state", in: app), "已确认")
        XCTAssertEqual(staticTextLabel("detail.localResult.promise.state", in: app), "已确认")
        scrollToElement(app.staticTexts["detail.localReceipt.note"], in: app)
        saveScreenshot("ac4_04_confirmed_with_receipt")

        // Timeline still shows exactly one lunch main card carrying the corrected coffee count and promise.
        tapBack(in: app)
        scrollToElement(cards.firstMatch, in: app, direction: .down)
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(cards.count, 1)
        XCTAssertTrue(cards.firstMatch.label.contains("咖啡 2 杯"))
        XCTAssertTrue(cards.firstMatch.label.contains("承诺 1 条"))
        saveScreenshot("ac4_05_timeline_single_main_card")

        // Undo the coffee only: coffee count drops to 0, promise stays confirmed.
        cards.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["detail.rawText"].waitForExistence(timeout: 5))
        let undoCoffee = app.buttons["detail.localResult.coffee.undo"]
        scrollToElement(undoCoffee, in: app)
        assertTouchTarget(undoCoffee, named: "detail.localResult.coffee.undo")
        undoCoffee.tap()
        waitForDisappear(undoCoffee)
        XCTAssertEqual(staticTextLabel("detail.localResult.coffee.state", in: app), "已撤销确认")
        XCTAssertEqual(staticTextLabel("detail.localResult.promise.state", in: app), "已确认")
        XCTAssertEqual(staticTextLabel("detail.localResult.coffee.value", in: app), "2 杯")
        XCTAssertEqual(staticTextLabel("detail.localResults.summary", in: app), "支出候选待核对 ¥286.00 · 咖啡 0 杯 · 承诺 1 条")
        saveScreenshot("ac4_06_coffee_undone_promise_kept")

        // Restart readback: one main card, receipt and per-item states persist.
        app.terminate()
        let relaunched = makeApp(resetStore: false)
        relaunched.launch()
        let relaunchedCards = relaunched.buttons.matching(identifier: "timeline.entry.card")
        XCTAssertTrue(relaunchedCards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(relaunchedCards.count, 1)
        XCTAssertTrue(relaunchedCards.firstMatch.label.contains("承诺 1 条"))
        XCTAssertFalse(relaunchedCards.firstMatch.label.contains("咖啡"))
        saveScreenshot("ac4_07_restart_timeline_card")

        relaunchedCards.firstMatch.tap()
        XCTAssertTrue(relaunched.staticTexts["detail.rawText"].waitForExistence(timeout: 5))
        XCTAssertEqual(relaunched.staticTexts["detail.rawText"].label, rawText)
        let relaunchedSummary = relaunched.staticTexts["detail.localResults.summary"]
        scrollToElement(relaunchedSummary, in: relaunched)
        XCTAssertEqual(relaunchedSummary.label, "支出候选待核对 ¥286.00 · 咖啡 0 杯 · 承诺 1 条")
        XCTAssertEqual(relaunched.staticTexts["detail.localResult.expense_candidate.value"].label, "¥286.00")
        XCTAssertEqual(relaunched.staticTexts["detail.localResult.expense_candidate.state"].label, "已确认")
        XCTAssertEqual(relaunched.staticTexts["detail.localResult.coffee.value"].label, "2 杯")
        XCTAssertEqual(relaunched.staticTexts["detail.localResult.coffee.state"].label, "已撤销确认")
        XCTAssertEqual(relaunched.staticTexts["detail.localResult.promise.value"].label, correctedPromiseText)
        XCTAssertEqual(relaunched.staticTexts["detail.localResult.promise.state"].label, "已确认")
        XCTAssertEqual(relaunched.staticTexts["detail.localReceipt.confirmedCount"].label, "已确认 3 项")
        saveScreenshot("ac4_08_restart_detail_readback")

        // Undo the promise too: each result is individually undoable.
        let undoPromise = relaunched.buttons["detail.localResult.promise.undo"]
        scrollToElement(undoPromise, in: relaunched)
        assertTouchTarget(undoPromise, named: "detail.localResult.promise.undo")
        undoPromise.tap()
        waitForDisappear(undoPromise)
        XCTAssertEqual(relaunched.staticTexts["detail.localResult.promise.state"].label, "已撤销确认")
        XCTAssertEqual(relaunched.staticTexts["detail.localResult.coffee.state"].label, "已撤销确认")
        XCTAssertEqual(relaunched.staticTexts["detail.localResult.expense_candidate.state"].label, "已确认")
        XCTAssertEqual(relaunched.staticTexts["detail.localResults.summary"].label, "支出候选待核对 ¥286.00 · 咖啡 0 杯 · 承诺 0 条")
        saveScreenshot("ac4_09_promise_undone")

        // Undo the expense too: all three kinds are now undone, recorded values stay readable.
        let undoExpense = relaunched.buttons["detail.localResult.expense_candidate.undo"]
        scrollToElement(undoExpense, in: relaunched, direction: .down)
        assertTouchTarget(undoExpense, named: "detail.localResult.expense_candidate.undo")
        undoExpense.tap()
        waitForDisappear(undoExpense)
        XCTAssertEqual(relaunched.staticTexts["detail.localResult.expense_candidate.state"].label, "已撤销确认")
        XCTAssertEqual(relaunched.staticTexts["detail.localResult.expense_candidate.value"].label, "¥286.00")
        XCTAssertEqual(relaunched.staticTexts["detail.localResult.coffee.value"].label, "2 杯")
        XCTAssertEqual(relaunched.staticTexts["detail.localResult.promise.value"].label, correctedPromiseText)
        XCTAssertEqual(relaunched.staticTexts["detail.localResults.summary"].label, "支出候选待核对 ¥0.00 · 咖啡 0 杯 · 承诺 0 条")
        XCTAssertEqual(relaunched.staticTexts["detail.rawText"].label, rawText)
        scrollToElement(relaunched.staticTexts["detail.localReceipt.items"], in: relaunched)
        XCTAssertTrue(relaunched.staticTexts["detail.localReceipt.items"].label.contains("已撤销确认"))
        XCTAssertEqual(relaunched.staticTexts["detail.localReceipt.confirmedCount"].label, "已确认 3 项")
        saveScreenshot("ac4_10_expense_undone_all_undone")

        // Restart after all three kinds are undone: raw note and storage persist with no confirmed counts.
        relaunched.terminate()
        let third = makeApp(resetStore: false)
        third.launch()
        let thirdCards = third.buttons.matching(identifier: "timeline.entry.card")
        XCTAssertTrue(thirdCards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(thirdCards.count, 1)
        XCTAssertFalse(thirdCards.firstMatch.label.contains("咖啡"))
        XCTAssertFalse(thirdCards.firstMatch.label.contains("承诺"))
        XCTAssertFalse(thirdCards.firstMatch.label.contains("支出候选"))
        saveScreenshot("ac4_11_restart_timeline_card_after_all_undone")

        thirdCards.firstMatch.tap()
        XCTAssertTrue(third.staticTexts["detail.rawText"].waitForExistence(timeout: 5))
        XCTAssertEqual(third.staticTexts["detail.rawText"].label, rawText)
        XCTAssertTrue(third.staticTexts["detail.rawText"].label.contains("268"))
        let thirdSummary = third.staticTexts["detail.localResults.summary"]
        scrollToElement(thirdSummary, in: third)
        XCTAssertEqual(thirdSummary.label, "支出候选待核对 ¥0.00 · 咖啡 0 杯 · 承诺 0 条")
        XCTAssertEqual(third.staticTexts["detail.localResult.expense_candidate.state"].label, "已撤销确认")
        XCTAssertEqual(third.staticTexts["detail.localResult.expense_candidate.value"].label, "¥286.00")
        XCTAssertEqual(third.staticTexts["detail.localResult.coffee.state"].label, "已撤销确认")
        XCTAssertEqual(third.staticTexts["detail.localResult.coffee.value"].label, "2 杯")
        XCTAssertEqual(third.staticTexts["detail.localResult.promise.state"].label, "已撤销确认")
        XCTAssertEqual(third.staticTexts["detail.localResult.promise.value"].label, correctedPromiseText)
        XCTAssertEqual(third.staticTexts["detail.localReceipt.confirmedCount"].label, "已确认 3 项")
        scrollToElement(third.staticTexts["detail.localReceipt.items"], in: third)
        XCTAssertTrue(third.staticTexts["detail.localReceipt.items"].label.contains("已撤销确认"))
        saveScreenshot("ac4_12_restart_all_undone_readback")
    }

    // AC3 (UI): An interrupted confirmation shows an error in the detail screen, keeps the complete
    // old version on screen, and a retry succeeds exactly once into a single local receipt.
    @MainActor
    func testS1_ConfirmWriteFailureKeepsOldVersionShowsErrorAndRetrySucceedsOnce() throws {
        let rawText = "确认失败后重试的午饭 268"
        let promiseText = "今晚把照片发给朋友"
        let app = makeApp(resetStore: true)
        app.launch()
        saveNote(rawText, in: app)
        let cards = app.buttons.matching(identifier: "timeline.entry.card")
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 5))
        waitForCards(cards, count: 1)
        openDetail(from: app)
        addThreeSuggestions(amount: "268", promise: promiseText, in: app)
        XCTAssertTrue(app.staticTexts["detail.localResult.expense_candidate.value"].waitForExistence(timeout: 5))
        app.terminate()

        // Relaunch with one injected write failure armed for the confirmation commit.
        let failing = makeApp(resetStore: false, extraArguments: ["--personal-fail-next-write", "1"])
        failing.launch()
        openDetail(from: failing)
        let confirmButton = failing.buttons["detail.localResults.confirmButton"]
        scrollToElement(confirmButton, in: failing)
        XCTAssertTrue(confirmButton.waitForExistence(timeout: 5))
        confirmButton.tap()

        let error = failing.staticTexts["detail.localResults.error"].firstMatch
        XCTAssertTrue(error.waitForExistence(timeout: 5))
        XCTAssertEqual(error.label, "未能保存确认收据，请重试")
        XCTAssertTrue(confirmButton.exists, "Confirm stays available for retry after the failed commit")
        XCTAssertEqual(staticTextLabel("detail.localResult.expense_candidate.state", in: failing), "待确认")
        XCTAssertEqual(staticTextLabel("detail.localResult.coffee.state", in: failing), "待确认")
        XCTAssertEqual(staticTextLabel("detail.localResult.promise.state", in: failing), "待确认")
        XCTAssertFalse(failing.staticTexts["detail.localReceipt.title"].exists)
        XCTAssertEqual(staticTextLabel("detail.localResults.summary", in: failing), "待确认 3 项建议")
        scrollToElement(error, in: failing)
        saveScreenshot("s1_01_confirm_failure_old_version_error")

        // Retry after the one-shot fault succeeds into a single receipt.
        scrollToElement(confirmButton, in: failing, direction: .down)
        confirmButton.tap()
        waitForDisappear(confirmButton)
        XCTAssertTrue(failing.staticTexts["detail.localReceipt.title"].waitForExistence(timeout: 5))
        XCTAssertEqual(staticTextLabel("detail.localReceipt.confirmedCount", in: failing), "已确认 3 项")
        XCTAssertEqual(staticTextLabel("detail.localResult.expense_candidate.state", in: failing), "已确认")
        XCTAssertEqual(staticTextLabel("detail.localResults.summary", in: failing), "支出候选待核对 ¥268.00 · 咖啡 1 杯 · 承诺 1 条")
        scrollToElement(failing.staticTexts["detail.localReceipt.note"], in: failing)
        saveScreenshot("s1_02_confirm_retry_succeeded")

        failing.terminate()
        let relaunched = makeApp(resetStore: false)
        relaunched.launch()
        openDetail(from: relaunched)
        let summary = relaunched.staticTexts["detail.localResults.summary"]
        scrollToElement(summary, in: relaunched)
        XCTAssertEqual(summary.label, "支出候选待核对 ¥268.00 · 咖啡 1 杯 · 承诺 1 条")
        XCTAssertEqual(relaunched.staticTexts["detail.localReceipt.confirmedCount"].label, "已确认 3 项")
        XCTAssertEqual(relaunched.staticTexts["detail.rawText"].label, rawText)
    }
}
