import XCTest

final class QuickCoffeeUITests: XCTestCase {
    private enum ScrollDirection {
        case up
        case down
    }

    private var isolatedStorePath: String!

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
        let name = "personal-pa06-uitest-\(UUID().uuidString).sqlite"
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
        clock: String = "2026-12-26T12:34:00+08:00",
        timeZone: String = "Asia/Shanghai",
        extraArguments: [String] = []
    ) -> XCUIApplication {
        let app = XCUIApplication()
        var args: [String] = [
            "--personal-store-path", isolatedStorePath,
            "--personal-fixed-clock", clock,
            "--personal-fixed-tz", timeZone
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
        guard let dir = ProcessInfo.processInfo.environment["PA06_EVIDENCE_DIR"], !dir.isEmpty else { return }
        let url = URL(fileURLWithPath: dir).appendingPathComponent("\(name).png")
        let data = XCUIScreen.main.screenshot().pngRepresentation
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url)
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
    private func scrollToQuickCoffee(in app: XCUIApplication) {
        let tap = app.buttons["timeline.quickCoffee.tapButton"]
        scrollToElement(tap, in: app, maxSwipes: 10)
    }

    @MainActor
    private func staticTextLabel(_ identifier: String, in app: XCUIApplication) -> String {
        let element = app.staticTexts.matching(identifier: identifier).firstMatch
        return element.exists ? element.label : ""
    }

    @MainActor
    private func waitForLabel(
        _ identifier: String,
        equals expected: String,
        in app: XCUIApplication,
        timeout: TimeInterval = 5
    ) {
        let element = app.staticTexts.matching(identifier: identifier).firstMatch
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if element.exists && element.label == expected {
                return
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTAssertEqual(element.exists ? element.label : "<missing>", expected)
    }

    @MainActor
    private func waitForDetailItems(
        count: Int,
        in app: XCUIApplication,
        timeout: TimeInterval = 5
    ) -> [String] {
        let items = app.staticTexts.matching(identifier: "timeline.quickCoffee.detailItem")
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if items.count == count {
                break
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTAssertEqual(items.count, count)
        var labels: [String] = []
        for index in 0..<items.count {
            labels.append(items.element(boundBy: index).label)
        }
        return labels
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
    private func addManualLunchCoffee(in app: XCUIApplication) {
        let card = app.buttons.matching(identifier: "timeline.entry.card").firstMatch
        scrollToElement(card, in: app, direction: .down)
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        card.tap()
        XCTAssertTrue(app.staticTexts["detail.rawText"].waitForExistence(timeout: 5))

        let addButton = app.buttons["detail.localResults.addButton"]
        scrollToElement(addButton, in: app)
        XCTAssertTrue(addButton.waitForExistence(timeout: 5))
        addButton.tap()

        let amountField = app.textFields["localResultEditor.expense.amount"]
        XCTAssertTrue(amountField.waitForExistence(timeout: 5))
        enterText("268", into: amountField, in: app)

        let promiseField = app.textFields["localResultEditor.promise.text"]
        scrollToElement(promiseField, in: app)
        XCTAssertTrue(promiseField.waitForExistence(timeout: 5))
        enterText("今晚把照片发给朋友", into: promiseField, in: app)
        XCTAssertEqual(staticTextLabel("localResultEditor.coffee.cupsValue", in: app), "1 杯")

        let sheetConfirm = app.buttons["localResultEditor.confirm"]
        scrollToElement(sheetConfirm, in: app)
        XCTAssertTrue(sheetConfirm.waitForExistence(timeout: 5))
        sheetConfirm.tap()

        let confirmButton = app.buttons["detail.localResults.confirmButton"]
        scrollToElement(confirmButton, in: app)
        XCTAssertTrue(confirmButton.waitForExistence(timeout: 5))
        confirmButton.tap()
        let receiptTitle = app.staticTexts["detail.localReceipt.title"]
        XCTAssertTrue(receiptTitle.waitForExistence(timeout: 5))
        XCTAssertEqual(staticTextLabel("detail.localResults.summary", in: app), "支出候选待核对 ¥268.00 · 咖啡 1 杯 · 承诺 1 条")

        let navBar = app.navigationBars.firstMatch
        XCTAssertTrue(navBar.waitForExistence(timeout: 5))
        let back = navBar.buttons.element(boundBy: 0)
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()
        XCTAssertTrue(app.staticTexts["时光"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func assertTouchTarget(_ element: XCUIElement, named name: String) {
        XCTAssertTrue(element.waitForExistence(timeout: 5), "\(name) must exist")
        XCTAssertGreaterThanOrEqual(element.frame.height, 44.0, "\(name) height must be >= 44pt (actual \(element.frame.height))")
        XCTAssertGreaterThanOrEqual(element.frame.width, 44.0, "\(name) width must be >= 44pt (actual \(element.frame.width))")
    }

    @MainActor
    private func assertFullyVisible(_ element: XCUIElement, named name: String, in app: XCUIApplication) {
        let windowFrame = app.windows.firstMatch.frame
        XCTAssertGreaterThanOrEqual(element.frame.minX, windowFrame.minX - 1, "\(name) must not be clipped on the leading edge")
        XCTAssertLessThanOrEqual(element.frame.maxX, windowFrame.maxX + 1, "\(name) must not be clipped on the trailing edge")
        XCTAssertGreaterThanOrEqual(element.frame.minY, windowFrame.minY - 1, "\(name) must not be clipped at the top")
        XCTAssertLessThanOrEqual(element.frame.maxY, windowFrame.maxY + 1, "\(name) must not be clipped at the bottom")
    }

    private func leftMarginBrightness(of image: UIImage) -> Double? {
        guard let cgImage = image.cgImage else { return nil }
        let width = cgImage.width
        let height = cgImage.height
        guard width > 8, height > 8 else { return nil }
        let bytesPerPixel = 4
        var pixels = [UInt8](repeating: 0, count: width * height * bytesPerPixel)
        let drew = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let baseAddress = buffer.baseAddress,
                  let context = CGContext(
                    data: baseAddress,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: width * bytesPerPixel,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else {
                return false
            }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drew else { return nil }
        let x = min(4, width - 1)
        var total = 0.0
        var samples = 0
        for y in stride(from: 0, to: height, by: max(1, height / 64)) {
            let offset = (y * width + x) * bytesPerPixel
            total += (Double(pixels[offset]) + Double(pixels[offset + 1]) + Double(pixels[offset + 2])) / 3.0 / 255.0
            samples += 1
        }
        return samples > 0 ? total / Double(samples) : nil
    }

    // MARK: - AC4 continuous offline demo

    // AC4 + AC1 + AC2: with zero network code/links (verified by static scan and runtime socket
    // check), tap once -> today one cup, dose unknown; expand detail; tap again -> two; undo the
    // second -> back to one; restart the app from the same isolated archive and read it all back.
    @MainActor
    func testAC4_OfflineIsolatedTapUndoRestartAndExpandDetail() throws {
        let app = makeApp(resetStore: true)
        app.launch()
        XCTAssertTrue(app.staticTexts["时光"].waitForExistence(timeout: 10))
        scrollToQuickCoffee(in: app)

        waitForLabel("timeline.quickCoffee.todayCount", equals: "今天 0 杯", in: app)
        XCTAssertEqual(staticTextLabel("timeline.quickCoffee.doseSummary", in: app), "尚无剂量记录")

        let tapButton = app.buttons["timeline.quickCoffee.tapButton"]
        assertTouchTarget(tapButton, named: "timeline.quickCoffee.tapButton")
        tapButton.tap()
        waitForLabel("timeline.quickCoffee.todayCount", equals: "今天 1 杯", in: app)
        XCTAssertEqual(staticTextLabel("timeline.quickCoffee.doseSummary", in: app), "剂量未知")
        waitForLabel("timeline.quickCoffee.receipt", equals: "已记 1 杯咖啡，今天共 1 杯", in: app)
        let undoButton = app.buttons["timeline.quickCoffee.undo"]
        assertTouchTarget(undoButton, named: "timeline.quickCoffee.undo")
        saveScreenshot("ac4_01_tapped_one_cup_unknown_dose")

        let detailToggle = app.buttons["timeline.quickCoffee.detailToggle"]
        assertTouchTarget(detailToggle, named: "timeline.quickCoffee.detailToggle")
        detailToggle.tap()
        var details = waitForDetailItems(count: 1, in: app)
        XCTAssertEqual(details.first, "一点记 12:34 · 1 杯 · 剂量 未知")
        saveScreenshot("ac4_02_detail_expanded_one_cup")

        tapButton.tap()
        waitForLabel("timeline.quickCoffee.todayCount", equals: "今天 2 杯", in: app)
        waitForLabel("timeline.quickCoffee.receipt", equals: "已记 1 杯咖啡，今天共 2 杯", in: app)
        details = waitForDetailItems(count: 2, in: app)
        XCTAssertEqual(details.filter { $0.hasPrefix("一点记 12:34 · 1 杯 · 剂量 未知") }.count, 2)
        saveScreenshot("ac4_03_two_cups")

        // Undo the second tap: total returns to one, detail lists only the confirmed cup.
        let undoSecond = app.buttons["timeline.quickCoffee.undo"]
        assertTouchTarget(undoSecond, named: "timeline.quickCoffee.undo")
        undoSecond.tap()
        waitForLabel("timeline.quickCoffee.todayCount", equals: "今天 1 杯", in: app)
        waitForLabel("timeline.quickCoffee.receipt", equals: "已撤回这一杯，今天共 1 杯", in: app)
        XCTAssertFalse(app.buttons["timeline.quickCoffee.undo"].exists)
        details = waitForDetailItems(count: 1, in: app)
        XCTAssertEqual(details.first, "一点记 12:34 · 1 杯 · 剂量 未知")
        saveScreenshot("ac4_04_undone_back_to_one")

        // Cold restart from the same archive.
        app.terminate()
        let relaunched = makeApp(resetStore: false)
        relaunched.launch()
        XCTAssertTrue(relaunched.staticTexts["时光"].waitForExistence(timeout: 10))
        scrollToQuickCoffee(in: relaunched)
        waitForLabel("timeline.quickCoffee.todayCount", equals: "今天 1 杯", in: relaunched)
        XCTAssertEqual(staticTextLabel("timeline.quickCoffee.doseSummary", in: relaunched), "剂量未知")
        relaunched.buttons["timeline.quickCoffee.detailToggle"].tap()
        details = waitForDetailItems(count: 1, in: relaunched)
        XCTAssertEqual(details.first, "一点记 12:34 · 1 杯 · 剂量 未知")
        saveScreenshot("ac4_05_restart_persisted_one_cup")

        // After restart a fresh tap still counts once more and undo still returns to one.
        relaunched.buttons["timeline.quickCoffee.tapButton"].tap()
        waitForLabel("timeline.quickCoffee.todayCount", equals: "今天 2 杯", in: relaunched)
        relaunched.buttons["timeline.quickCoffee.undo"].tap()
        waitForLabel("timeline.quickCoffee.todayCount", equals: "今天 1 杯", in: relaunched)
        _ = waitForDetailItems(count: 1, in: relaunched)
        saveScreenshot("ac4_06_restart_tap_and_undo")
    }

    // AC3 (UI): a confirmed coffee inside a manual lunch entry is counted once; a quick tap adds
    // one more (never double counting the lunch coffee), and undoing the quick tap keeps lunch.
    @MainActor
    func testAC3_ManualLunchConfirmedCoffeeCountsOnceAlongsideQuickTap() throws {
        let app = makeApp(resetStore: true)
        app.launch()
        saveNote("午饭我付了 268，另喝一杯冰美式，今晚把照片发给朋友", in: app)
        XCTAssertTrue(app.buttons.matching(identifier: "timeline.entry.card").firstMatch.waitForExistence(timeout: 5))
        addManualLunchCoffee(in: app)

        scrollToQuickCoffee(in: app)
        waitForLabel("timeline.quickCoffee.todayCount", equals: "今天 1 杯", in: app)
        XCTAssertEqual(staticTextLabel("timeline.quickCoffee.doseSummary", in: app), "剂量未知")

        app.buttons["timeline.quickCoffee.tapButton"].tap()
        waitForLabel("timeline.quickCoffee.todayCount", equals: "今天 2 杯", in: app)
        waitForLabel("timeline.quickCoffee.receipt", equals: "已记 1 杯咖啡，今天共 2 杯", in: app)
        app.buttons["timeline.quickCoffee.detailToggle"].tap()
        var details = waitForDetailItems(count: 2, in: app)
        XCTAssertEqual(details.filter { $0.hasPrefix("一点记 ") }.count, 1)
        XCTAssertEqual(details.filter { $0.hasPrefix("来自记录 ") }.count, 1)
        XCTAssertTrue(details.contains("来自记录 12:34 · 1 杯 · 剂量 未知"), "actual: \(details)")
        XCTAssertTrue(details.contains("一点记 12:34 · 1 杯 · 剂量 未知"), "actual: \(details)")
        saveScreenshot("ac3_01_manual_lunch_and_quick_tap_counted_once")

        // Undo the quick tap: lunch coffee stays as the only confirmed cup for today.
        app.buttons["timeline.quickCoffee.undo"].tap()
        waitForLabel("timeline.quickCoffee.todayCount", equals: "今天 1 杯", in: app)
        details = waitForDetailItems(count: 1, in: app)
        XCTAssertEqual(details.first, "来自记录 12:34 · 1 杯 · 剂量 未知")
        saveScreenshot("ac3_02_undo_quick_keeps_manual_lunch")

        app.terminate()
        let relaunched = makeApp(resetStore: false)
        relaunched.launch()
        XCTAssertTrue(relaunched.staticTexts["时光"].waitForExistence(timeout: 10))
        scrollToQuickCoffee(in: relaunched)
        waitForLabel("timeline.quickCoffee.todayCount", equals: "今天 1 杯", in: relaunched)
        relaunched.buttons["timeline.quickCoffee.detailToggle"].tap()
        details = waitForDetailItems(count: 1, in: relaunched)
        XCTAssertEqual(details.first, "来自记录 12:34 · 1 杯 · 剂量 未知")
        saveScreenshot("ac3_03_restart_manual_lunch_still_once")
    }

    // AC3 (UI): taps on either side of local midnight are counted on their own occurrence days.
    @MainActor
    func testAC3_CrossLocalMidnightTapsStayOnTheirOwnDays() throws {
        let day1 = makeApp(resetStore: true, clock: "2026-12-26T23:59:00+08:00")
        day1.launch()
        XCTAssertTrue(day1.staticTexts["时光"].waitForExistence(timeout: 10))
        scrollToQuickCoffee(in: day1)
        day1.buttons["timeline.quickCoffee.tapButton"].tap()
        waitForLabel("timeline.quickCoffee.todayCount", equals: "今天 1 杯", in: day1)
        day1.buttons["timeline.quickCoffee.detailToggle"].tap()
        XCTAssertEqual(waitForDetailItems(count: 1, in: day1).first, "一点记 23:59 · 1 杯 · 剂量 未知")
        day1.terminate()

        let day2 = makeApp(resetStore: false, clock: "2026-12-27T00:01:00+08:00")
        day2.launch()
        XCTAssertTrue(day2.staticTexts["时光"].waitForExistence(timeout: 10))
        scrollToQuickCoffee(in: day2)
        waitForLabel("timeline.quickCoffee.todayCount", equals: "今天 0 杯", in: day2)
        XCTAssertFalse(day2.staticTexts["timeline.quickCoffee.receipt"].exists, "Yesterday's tap must not show as today's receipt")
        XCTAssertFalse(day2.buttons["timeline.quickCoffee.undo"].exists, "Yesterday's tap must not be undoable from today's card")
        day2.buttons["timeline.quickCoffee.tapButton"].tap()
        waitForLabel("timeline.quickCoffee.todayCount", equals: "今天 1 杯", in: day2)
        day2.buttons["timeline.quickCoffee.detailToggle"].tap()
        XCTAssertEqual(waitForDetailItems(count: 1, in: day2).first, "一点记 00:01 · 1 杯 · 剂量 未知")
        saveScreenshot("ac3_04_after_midnight_new_day_one_cup")
        day2.terminate()

        // Reopening the previous local day still shows exactly its own 23:59 cup.
        let day1Again = makeApp(resetStore: false, clock: "2026-12-26T23:59:00+08:00")
        day1Again.launch()
        XCTAssertTrue(day1Again.staticTexts["时光"].waitForExistence(timeout: 10))
        scrollToQuickCoffee(in: day1Again)
        waitForLabel("timeline.quickCoffee.todayCount", equals: "今天 1 杯", in: day1Again)
        waitForLabel("timeline.quickCoffee.receipt", equals: "已记 1 杯咖啡，今天共 1 杯", in: day1Again)
        day1Again.buttons["timeline.quickCoffee.detailToggle"].tap()
        XCTAssertEqual(waitForDetailItems(count: 1, in: day1Again).first, "一点记 23:59 · 1 杯 · 剂量 未知")
        saveScreenshot("ac3_05_previous_day_still_own_cup")
    }

    // Error recovery (UI): a failed tap commit shows a retryable Chinese message, keeps the count
    // unchanged, and the next tap saves exactly one cup visible after restart.
    @MainActor
    func testAC1_FailedTapShowsRetryMessageAndRetrySavesOneCup() throws {
        let app = makeApp(resetStore: true, extraArguments: ["--personal-fail-next-write", "1"])
        app.launch()
        XCTAssertTrue(app.staticTexts["时光"].waitForExistence(timeout: 10))
        scrollToQuickCoffee(in: app)

        app.buttons["timeline.quickCoffee.tapButton"].tap()
        let error = app.staticTexts["timeline.quickCoffee.error"]
        XCTAssertTrue(error.waitForExistence(timeout: 5))
        XCTAssertEqual(error.label, "未能保存这一杯，请重试")
        waitForLabel("timeline.quickCoffee.todayCount", equals: "今天 0 杯", in: app)
        XCTAssertFalse(app.staticTexts["timeline.quickCoffee.receipt"].exists)
        saveScreenshot("error_01_failed_tap_message_keeps_zero")

        app.buttons["timeline.quickCoffee.tapButton"].tap()
        waitForLabel("timeline.quickCoffee.todayCount", equals: "今天 1 杯", in: app)
        XCTAssertFalse(app.staticTexts["timeline.quickCoffee.error"].exists)
        waitForLabel("timeline.quickCoffee.receipt", equals: "已记 1 杯咖啡，今天共 1 杯", in: app)
        saveScreenshot("error_02_retry_saved_one_cup")

        app.terminate()
        let relaunched = makeApp(resetStore: false)
        relaunched.launch()
        XCTAssertTrue(relaunched.staticTexts["时光"].waitForExistence(timeout: 10))
        scrollToQuickCoffee(in: relaunched)
        waitForLabel("timeline.quickCoffee.todayCount", equals: "今天 1 杯", in: relaunched)
    }

    // MARK: - Accessibility large text / light & dark

    @MainActor
    private func runAccessibilityQuickCoffeeCheck(expectDark: Bool, screenshotPrefix: String) throws {
        // Relies on the simulator-wide accessibility-extra-extra-large content size and light/dark
        // appearance managed by `make ios-test-ui` (same convention as the PA-04 AX stage).
        let app = makeApp(resetStore: true)
        app.launch()
        XCTAssertTrue(app.staticTexts["时光"].waitForExistence(timeout: 10))

        let brightness = try XCTUnwrap(leftMarginBrightness(of: XCUIScreen.main.screenshot().image))
        if expectDark {
            XCTAssertLessThan(brightness, 0.35, "Expected dark appearance; left margin brightness was \(brightness)")
        } else {
            XCTAssertGreaterThan(brightness, 0.70, "Expected light appearance; left margin brightness was \(brightness)")
        }

        let tapButton = app.buttons["timeline.quickCoffee.tapButton"]
        scrollToElement(tapButton, in: app, maxSwipes: 10)
        assertTouchTarget(tapButton, named: "timeline.quickCoffee.tapButton")
        assertFullyVisible(tapButton, named: "timeline.quickCoffee.tapButton", in: app)
        saveScreenshot("\(screenshotPrefix)_01_card")

        tapButton.tap()
        waitForLabel("timeline.quickCoffee.todayCount", equals: "今天 1 杯", in: app)

        let undoButton = app.buttons["timeline.quickCoffee.undo"]
        scrollToElement(undoButton, in: app)
        assertTouchTarget(undoButton, named: "timeline.quickCoffee.undo")
        assertFullyVisible(undoButton, named: "timeline.quickCoffee.undo", in: app)

        let detailToggle = app.buttons["timeline.quickCoffee.detailToggle"]
        scrollToElement(detailToggle, in: app)
        assertTouchTarget(detailToggle, named: "timeline.quickCoffee.detailToggle")
        assertFullyVisible(detailToggle, named: "timeline.quickCoffee.detailToggle", in: app)
        detailToggle.tap()
        let details = waitForDetailItems(count: 1, in: app)
        XCTAssertEqual(details.first, "一点记 12:34 · 1 杯 · 剂量 未知")
        saveScreenshot("\(screenshotPrefix)_02_expanded_detail")
    }

    @MainActor
    func testAX_LargeTextQuickCoffeeUsable() throws {
        try runAccessibilityQuickCoffeeCheck(expectDark: false, screenshotPrefix: "ax_light")
    }

    @MainActor
    func testAX_LargeTextDarkModeQuickCoffeeUsable() throws {
        try runAccessibilityQuickCoffeeCheck(expectDark: true, screenshotPrefix: "ax_dark")
    }
}
