import XCTest

final class TodayUITests: XCTestCase {
    private var isolatedStorePath: String!

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
        let name = "personal-pa09-uitest-\(UUID().uuidString).sqlite"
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
        clockISO: String = "2026-12-26T12:34:00+08:00",
        timeZone: String = "Asia/Shanghai",
        resetStore: Bool = false,
        seedTodayDemo: Bool = false
    ) -> XCUIApplication {
        let app = XCUIApplication()
        var args: [String] = [
            "--personal-store-path", isolatedStorePath,
            "--personal-fixed-clock", clockISO,
            "--personal-fixed-tz", timeZone
        ]
        if resetStore {
            args.append("--personal-reset-store")
        }
        if seedTodayDemo {
            args.append("--personal-seed-today-demo")
        }
        app.launchArguments = args
        return app
    }

    @MainActor
    private func saveScreenshot(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["PA09_EVIDENCE_DIR"], !dir.isEmpty else { return }
        let url = URL(fileURLWithPath: dir).appendingPathComponent("\(name).png")
        let data = XCUIScreen.main.screenshot().pngRepresentation
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url)
    }

    @MainActor
    private func openToday(in app: XCUIApplication) {
        let todayButton = app.buttons["timeline.openToday"].firstMatch
        XCTAssertTrue(todayButton.waitForExistence(timeout: 8), "timeline.openToday must exist")
        todayButton.tap()
        XCTAssertTrue(app.navigationBars["今日"].waitForExistence(timeout: 8), "Today screen must open")
        XCTAssertTrue(app.staticTexts["today.header.dateTitle"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func scrollAboveQuickCaptureBar(
        _ element: XCUIElement,
        in app: XCUIApplication,
        maxSwipes: Int = 20
    ) {
        let bar = app.otherElements["today.composer.bar"]
        let scrollView = app.scrollViews.firstMatch
        let windowFrame = app.windows.firstMatch.frame
        for _ in 0..<maxSwipes {
            let navMaxY = app.navigationBars.firstMatch.exists ? app.navigationBars.firstMatch.frame.maxY : 88
            let bottomLimit = bar.exists ? (bar.frame.minY - 8) : (windowFrame.maxY - 24)
            if element.exists {
                let frame = element.frame
                if element.isHittable && frame.minY >= navMaxY && frame.maxY <= bottomLimit {
                    return
                }
                if frame.height > 0 && frame.minY < navMaxY {
                    let start = scrollView.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
                    let end = scrollView.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.62))
                    start.press(forDuration: 0.05, thenDragTo: end)
                    RunLoop.current.run(until: Date().addingTimeInterval(0.15))
                    continue
                }
            }
            let start = scrollView.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.62))
            let end = scrollView.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
            start.press(forDuration: 0.05, thenDragTo: end)
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        }
    }

    @MainActor
    private func assertTouchTarget(
        _ element: XCUIElement,
        named name: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertTrue(element.waitForExistence(timeout: 5), "\(name) must exist", file: file, line: line)
        XCTAssertGreaterThanOrEqual(element.frame.height, 44.0, "\(name) height >= 44pt (actual \(element.frame.height))", file: file, line: line)
        XCTAssertGreaterThanOrEqual(element.frame.width, 44.0, "\(name) width >= 44pt (actual \(element.frame.width))", file: file, line: line)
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

    // MARK: - AC2 & AC4: Clean first-run empty state, one-tap Quick Coffee + undo, direct capture & restart

    @MainActor
    func testAC2_AC4_FirstRunQuietEmptyStateQuickCoffeeDirectCaptureAndRestart() throws {
        let app = makeApp(resetStore: true, seedTodayDemo: false)
        app.launch()
        openToday(in: app)

        // Quiet empty state (PRODUCT.md): collapse entire priority matters section when empty; no filler card, no push prompt.
        XCTAssertFalse(app.staticTexts["today.matters.sectionTitle"].exists, "Priority matters header must collapse when empty")
        XCTAssertFalse(app.staticTexts["today.matters.empty"].exists, "No filler empty card when there are no due matters")
        XCTAssertEqual(app.staticTexts.matching(identifier: "today.matter.title").count, 0)
        XCTAssertFalse(app.otherElements["today.onThisDay.card"].exists)
        saveScreenshot("ac4_01_first_run_quiet_empty")

        // One-tap Quick Coffee directly on Today -> immediate receipt -> undo -> tap again!
        let coffeeTap = app.buttons["today.quickCoffee.tapButton"]
        scrollToElement(coffeeTap, in: app)
        assertTouchTarget(coffeeTap, named: "today.quickCoffee.tapButton")
        coffeeTap.tap()

        XCTAssertTrue(app.staticTexts["today.quickCoffee.receipt"].waitForExistence(timeout: 5))
        XCTAssertEqual(staticTextLabel("today.quickCoffee.todayCount", in: app), "今天 1 杯")

        let coffeeUndo = app.buttons["today.quickCoffee.undo"]
        assertTouchTarget(coffeeUndo, named: "today.quickCoffee.undo")
        coffeeUndo.tap()
        XCTAssertEqual(staticTextLabel("today.quickCoffee.todayCount", in: app), "今天 0 杯")

        coffeeTap.tap()
        XCTAssertEqual(staticTextLabel("today.quickCoffee.todayCount", in: app), "今天 1 杯")
        saveScreenshot("ac4_02_quick_coffee_tapped")

        // Direct quick capture from Today's persistent input bar!
        let input = app.textFields["today.composer.input"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        enterText("在今日页随手记一条断网笔记", into: input, in: app)
        let saveButton = app.buttons["today.composer.saveButton"]
        assertTouchTarget(saveButton, named: "today.composer.saveButton")
        saveButton.tap()

        XCTAssertTrue(app.staticTexts["today.composer.receipt"].waitForExistence(timeout: 5))
        let viewSavedLink = app.buttons["today.composer.viewSavedLink"]
        assertTouchTarget(viewSavedLink, named: "today.composer.viewSavedLink")
        saveScreenshot("ac4_03_direct_capture_receipt")
        app.terminate()

        // Cold restart -> verify both coffee & directly captured note survived!
        let relaunched = makeApp(resetStore: false, seedTodayDemo: false)
        relaunched.launch()
        let cards = relaunched.buttons.matching(identifier: "timeline.entry.card")
        scrollToElement(cards.firstMatch, in: relaunched)
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(cards.firstMatch.label.contains("在今日页随手记一条断网笔记"))

        openToday(in: relaunched)
        scrollToElement(relaunched.staticTexts["today.quickCoffee.todayCount"], in: relaunched)
        XCTAssertEqual(staticTextLabel("today.quickCoffee.todayCount", in: relaunched), "今天 1 杯")
    }

    // MARK: - AC1, AC2, AC3, AC4, AC6: 5 due matters -> Top 3 -> Expand All -> Reason -> Complete promotes #4 ->
    // Dismiss preserves matter -> Hide & Restore -> Reorder + Cold Restart -> On This Day Mute & Disable + Cold Restart

    @MainActor
    func testAC1_AC3_AC4_AC6_FiveMattersPromoteHideReorderAndOnThisDayPersistence() throws {
        let app = makeApp(resetStore: true, seedTodayDemo: true)
        app.launch()
        openToday(in: app)

        // AC1: 5 due matters -> ONLY 3 shown on Today + "查看全部到期（共 5 项）" button
        XCTAssertEqual(staticTextLabel("today.matters.countBadge", in: app), "显示 3 / 共 5 项")
        let titles = app.staticTexts.matching(identifier: "today.matter.title")
        XCTAssertTrue(titles.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(titles.count, 3, "Today must cap priority display at 3 items")
        XCTAssertEqual(titles.element(boundBy: 0).label, "把午饭合影照片发给朋友")
        XCTAssertEqual(titles.element(boundBy: 1).label, "回复修表店取表时间")
        XCTAssertEqual(titles.element(boundBy: 2).label, "寄回借来的摄影书")
        saveScreenshot("ac4_04_five_matters_top3")

        // Expand all 5 due matters and snooze item #5 directly from TodayAllDueMattersSheet (verifies sheet handoff + recalculation!)
        let viewAllButton = app.buttons["today.matters.viewAllButton"]
        scrollToElement(viewAllButton, in: app)
        assertTouchTarget(viewAllButton, named: "today.matters.viewAllButton")
        XCTAssertTrue(viewAllButton.label.contains("共 5 项"))
        viewAllButton.tap()
        XCTAssertTrue(app.navigationBars["全部到期事项（共 5 项）"].waitForExistence(timeout: 5))
        saveScreenshot("ac4_05_all_five_due_sheet")

        let allDueSnoozeButtons = app.buttons.matching(identifier: "today.allDue.matter.snoozeButton")
        let fifthSnoozeButton = allDueSnoozeButtons.element(boundBy: 4)
        scrollToElement(fifthSnoozeButton, in: app)
        assertTouchTarget(fifthSnoozeButton, named: "today.allDue.matter.snoozeButton[4]")
        fifthSnoozeButton.tap()

        // Verify sibling MatterSnoozeSheet presents reliably after TodayAllDueMattersSheet dismisses!
        XCTAssertTrue(app.navigationBars["稍后处理"].waitForExistence(timeout: 6), "MatterSnoozeSheet must present after dismissing TodayAllDueMattersSheet")
        let snooze2h = app.buttons["matter.snooze.preset.2h"]
        XCTAssertTrue(snooze2h.waitForExistence(timeout: 5))
        snooze2h.tap()
        let confirmSnooze = app.buttons["matter.snooze.confirmButton"]
        scrollToElement(confirmSnooze, in: app)
        confirmSnooze.tap()
        XCTAssertTrue(app.navigationBars["今日"].waitForExistence(timeout: 6))
        XCTAssertEqual(staticTextLabel("today.matters.countBadge", in: app), "显示 3 / 共 4 项")

        // Tap "为什么出现" -> navigates to MatterDetailScreen -> source commitment excerpt & source entry!
        let firstReason = app.buttons.matching(identifier: "today.matter.reasonButton").firstMatch
        scrollToElement(firstReason, in: app, direction: .down)
        assertTouchTarget(firstReason, named: "today.matter.reasonButton")
        firstReason.tap()
        XCTAssertTrue(app.staticTexts["matter.detail.title"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["matter.detail.title"].label, "把午饭合影照片发给朋友")
        let sourceExcerpt = app.staticTexts["matter.detail.sourceExcerpt"]
        scrollToElement(sourceExcerpt, in: app)
        XCTAssertTrue(sourceExcerpt.waitForExistence(timeout: 5))
        saveScreenshot("ac4_06_reason_to_original_commitment")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["今日"].waitForExistence(timeout: 5))

        // Inline complete item #1 -> item #4 ("确认周末聚餐餐厅") promotes immediately into Top-3!
        let completeButtons = app.buttons.matching(identifier: "today.matter.completeButton")
        scrollToElement(completeButtons.firstMatch, in: app, direction: .down)
        assertTouchTarget(completeButtons.firstMatch, named: "today.matter.completeButton")
        completeButtons.firstMatch.tap()

        XCTAssertEqual(staticTextLabel("today.matters.countBadge", in: app), "显示 3 / 共 3 项")
        let promotedTitles = app.staticTexts.matching(identifier: "today.matter.title")
        XCTAssertEqual(promotedTitles.count, 3)
        XCTAssertEqual(promotedTitles.element(boundBy: 2).label, "确认周末聚餐餐厅")
        saveScreenshot("ac4_07_after_complete_fourth_promoted")

        // Inline dismiss ("今天先不看") item #1 -> recalculates to 2 items without completing underlying matter!
        let dismissButton = app.buttons.matching(identifier: "today.matter.dismissButton").firstMatch
        scrollToElement(dismissButton, in: app, direction: .down)
        assertTouchTarget(dismissButton, named: "today.matter.dismissButton")
        dismissButton.tap()
        XCTAssertEqual(staticTextLabel("today.matters.countBadge", in: app), "显示 2 / 共 2 项")
        XCTAssertFalse(app.buttons["today.matters.viewAllButton"].exists)

        // Verify matters_summary pinned card reflects exact due (2) & snoozed (1) with zero double-counting!
        let mattersSummaryValue = app.staticTexts["today.card.matters_summary.value"]
        scrollAboveQuickCaptureBar(mattersSummaryValue, in: app)
        XCTAssertEqual(mattersSummaryValue.label, "今日到期 2 项 · 等待与稍后 1 项")

        // AC2: Hide a pinned card (places_summary) -> disappears without losing data
        let hidePlaces = app.buttons["today.card.places_summary.hideButton"]
        scrollAboveQuickCaptureBar(hidePlaces, in: app)
        assertTouchTarget(hidePlaces, named: "today.card.places_summary.hideButton")
        hidePlaces.tap()
        XCTAssertFalse(app.buttons["today.card.places_summary.hideButton"].exists)
        saveScreenshot("ac4_08_card_hidden")

        // AC3: Open management sheet -> restore places_summary & move weekly_review_summary up twice!
        let manageButton = app.buttons["today.manageCardsButton"].firstMatch
        XCTAssertTrue(manageButton.waitForExistence(timeout: 5))
        manageButton.tap()
        XCTAssertTrue(app.navigationBars["管理今日卡片"].waitForExistence(timeout: 5))

        let restorePlaces = app.buttons["today.manage.toggleHide.places_summary"]
        scrollToElement(restorePlaces, in: app)
        assertTouchTarget(restorePlaces, named: "today.manage.toggleHide.places_summary")
        restorePlaces.tap()

        let moveWeeklyUp = app.buttons["today.manage.moveUp.weekly_review_summary"]
        scrollToElement(moveWeeklyUp, in: app)
        assertTouchTarget(moveWeeklyUp, named: "today.manage.moveUp.weekly_review_summary")
        moveWeeklyUp.tap()
        scrollToElement(moveWeeklyUp, in: app, direction: .down)
        moveWeeklyUp.tap()
        saveScreenshot("ac4_09_reordered_in_management")

        app.buttons["today.manage.doneButton"].tap()
        XCTAssertTrue(app.navigationBars["今日"].waitForExistence(timeout: 5))

        // AC6: Scroll down to low-frequency 「那年今日」 card -> verify visible -> mute for 7 days!
        let muteButton = app.buttons["today.onThisDay.muteRangeButton"]
        scrollAboveQuickCaptureBar(muteButton, in: app)
        assertTouchTarget(muteButton, named: "today.onThisDay.muteRangeButton")
        saveScreenshot("ac4_10_on_this_day_visible")
        muteButton.tap()

        let preset7d = app.buttons["today.mute.preset.7d"]
        XCTAssertTrue(preset7d.waitForExistence(timeout: 5))
        preset7d.tap()
        let confirmMute = app.buttons["today.mute.confirmButton"]
        scrollToElement(confirmMute, in: app)
        confirmMute.tap()
        XCTAssertTrue(app.navigationBars["今日"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["today.onThisDay.muteRangeButton"].exists, "「那年今日」 must disappear during muted period")
        saveScreenshot("ac4_11_on_this_day_muted")
        app.terminate()

        // Cold restart -> verify pinned card order persisted AND 「那年今日」 stays muted!
        let relaunched = makeApp(resetStore: false, seedTodayDemo: false)
        relaunched.launch()
        openToday(in: relaunched)

        // Verify places_summary card is restored and weekly_review_summary comes BEFORE places_summary!
        let weeklyTitle = relaunched.staticTexts["today.card.weekly_review_summary.title"]
        let placesTitle = relaunched.staticTexts["today.card.places_summary.title"]
        scrollAboveQuickCaptureBar(weeklyTitle, in: relaunched)
        XCTAssertTrue(weeklyTitle.exists)
        let weeklyMinY = weeklyTitle.frame.minY
        scrollAboveQuickCaptureBar(placesTitle, in: relaunched)
        XCTAssertTrue(placesTitle.exists)
        // Re-check in management sheet for exact persisted index order ("4. 本周回顾" before "5. 地点清单")
        relaunched.buttons["today.manageCardsButton"].firstMatch.tap()
        XCTAssertTrue(relaunched.navigationBars["管理今日卡片"].waitForExistence(timeout: 5))
        let weeklyRow = relaunched.otherElements["today.manage.row.weekly_review_summary"]
        scrollToElement(weeklyRow, in: relaunched)
        XCTAssertTrue(weeklyRow.staticTexts["4. 本周回顾"].waitForExistence(timeout: 5), "Reordered weekly card must remain at position 4 after restart (prevY=\(weeklyMinY))")

        // Remove mute range in management sheet, return, then disable 「那年今日」 and verify disable persists across cold restart!
        let removeMute = relaunched.buttons["today.manage.removeMuteButton"].firstMatch
        scrollToElement(removeMute, in: relaunched)
        XCTAssertTrue(removeMute.waitForExistence(timeout: 5), "Persisted mute range must survive cold restart")
        removeMute.tap()
        relaunched.buttons["today.manage.doneButton"].tap()

        let disableOTD = relaunched.buttons["today.onThisDay.disableButton"]
        scrollAboveQuickCaptureBar(disableOTD, in: relaunched)
        assertTouchTarget(disableOTD, named: "today.onThisDay.disableButton")
        disableOTD.tap()
        XCTAssertFalse(relaunched.buttons["today.onThisDay.disableButton"].exists)
        XCTAssertTrue(relaunched.staticTexts["today.noticeBanner"].waitForExistence(timeout: 5))
        relaunched.terminate()

        let relaunchedDisabled = makeApp(resetStore: false, seedTodayDemo: false)
        relaunchedDisabled.launch()
        openToday(in: relaunchedDisabled)
        relaunchedDisabled.buttons["today.manageCardsButton"].firstMatch.tap()
        let otdToggle = relaunchedDisabled.switches["today.manage.onThisDayToggle"]
        scrollToElement(otdToggle, in: relaunchedDisabled)
        XCTAssertTrue(otdToggle.waitForExistence(timeout: 5))
        XCTAssertEqual(otdToggle.value as? String, "0", "Disabled 「那年今日」 toggle must stay off after cold restart")
    }

    // MARK: - AX5 Large Text Light Mode (AC3 & AC4)

    @MainActor
    func testAX_LargeTextLightModeTodayUsable() throws {
        try runAccessibilityTodayFlow(expectedDark: false, screenshotPrefix: "ax_light")
    }

    // MARK: - AX5 Large Text Dark Mode (AC3 & AC4)

    @MainActor
    func testAX_LargeTextDarkModeTodayUsable() throws {
        try runAccessibilityTodayFlow(expectedDark: true, screenshotPrefix: "ax_dark")
    }

    @MainActor
    private func runAccessibilityTodayFlow(expectedDark: Bool, screenshotPrefix: String) throws {
        let app = makeApp(resetStore: true, seedTodayDemo: true)
        app.launch()
        openToday(in: app)

        let windowFrame = app.windows.firstMatch.frame
        let input = app.textFields["today.composer.input"]
        let saveButton = app.buttons["today.composer.saveButton"]
        assertTouchTarget(input, named: "today.composer.input")
        assertTouchTarget(saveButton, named: "today.composer.saveButton")
        XCTAssertTrue(input.isHittable, "Quick-capture input must stay visible and unblocked at AX5")
        XCTAssertTrue(saveButton.isHittable, "Quick-capture save button must stay visible and unblocked at AX5")
        XCTAssertLessThanOrEqual(saveButton.frame.maxX, windowFrame.maxX + 1)

        // Verify single-column fallback on action buttons inside priority matter card (stacked vertically at AX5).
        let bar = app.otherElements["today.composer.bar"]
        XCTAssertTrue(bar.waitForExistence(timeout: 5), "Quick-capture bar must exist at AX5")

        let completeBtn = app.buttons.matching(identifier: "today.matter.completeButton").firstMatch
        let snoozeBtn = app.buttons.matching(identifier: "today.matter.snoozeButton").firstMatch
        scrollAboveQuickCaptureBar(completeBtn, in: app, maxSwipes: 16)
        assertTouchTarget(completeBtn, named: "today.matter.completeButton")
        scrollAboveQuickCaptureBar(snoozeBtn, in: app, maxSwipes: 16)
        assertTouchTarget(snoozeBtn, named: "today.matter.snoozeButton")
        XCTAssertGreaterThan(snoozeBtn.frame.minY, completeBtn.frame.minY, "At AX5, matter inline actions must stack in single column")

        // Unconditional non-overlap check: quick-capture bar must NOT overlap the hittable matter action button.
        XCTAssertTrue(snoozeBtn.isHittable, "Snooze button must be hittable above quick-capture bar at AX5")
        XCTAssertLessThanOrEqual(
            snoozeBtn.frame.maxY,
            bar.frame.minY + 4,
            "Quick-capture bar must not overlap priority matter action button at AX5"
        )

        // Verify non-color urgency text exists
        let urgency = app.staticTexts.matching(identifier: "today.matter.urgency").firstMatch
        XCTAssertTrue(urgency.exists)
        XCTAssertTrue(urgency.label.contains("已到期") || urgency.label.contains("今天将到期"))

        let screenshot = XCUIScreen.main.screenshot().image
        if let brightness = leftMarginBrightness(of: screenshot) {
            if expectedDark {
                XCTAssertLessThan(brightness, 0.35, "Dark mode margin should be dark (actual \(brightness))")
            } else {
                XCTAssertGreaterThan(brightness, 0.65, "Light mode margin should be light (actual \(brightness))")
            }
        }
        saveScreenshot("\(screenshotPrefix)_01_today_ax5")

        // Verify quick-capture still works cleanly at AX5 and receipt link meets 44pt touch target
        enterText("大字模式今日随手记", into: input, in: app)
        saveButton.tap()
        XCTAssertTrue(app.staticTexts["today.composer.receipt"].waitForExistence(timeout: 5))
        assertTouchTarget(app.buttons["today.composer.viewSavedLink"], named: "today.composer.viewSavedLink")
        saveScreenshot("\(screenshotPrefix)_02_today_ax5_captured")
    }
}
