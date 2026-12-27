import XCTest

final class TimelineHistoryUITests: XCTestCase {
    private enum Precision {
        case instant
        case dateOnly
        case undated
    }

    private enum ScrollDirection {
        case up
        case down
    }

    private var isolatedStorePath: String!

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
        let name = "personal-pa04-uitest-\(UUID().uuidString).sqlite"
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
        guard let dir = ProcessInfo.processInfo.environment["PA04_EVIDENCE_DIR"], !dir.isEmpty else { return }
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
        maxSwipes: Int = 8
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

    /// Drives the real occurrence sheet: precision, quick day button, and time wheel when requested.
    @MainActor
    private func setComposerOccurrence(
        _ precision: Precision,
        quickDay: String?,
        hour: Int? = nil,
        minute: Int? = nil,
        in app: XCUIApplication
    ) {
        let occurrenceButton = app.buttons["timeline.composer.occurrenceButton"]
        scrollToElement(occurrenceButton, in: app, direction: .down)
        XCTAssertTrue(occurrenceButton.waitForExistence(timeout: 5))
        occurrenceButton.tap()
        let confirm = app.buttons["occurrence.confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))

        switch precision {
        case .instant:
            app.buttons["occurrence.precision.instant"].tap()
        case .dateOnly:
            app.buttons["occurrence.precision.date_only"].tap()
        case .undated:
            app.buttons["occurrence.precision.undated"].tap()
        }

        if let quickDay {
            let quickButton = app.buttons[quickDay]
            scrollToElement(quickButton, in: app, direction: .up)
            XCTAssertTrue(quickButton.waitForExistence(timeout: 5))
            quickButton.tap()
        }

        if precision == .instant, let hour, let minute {
            let wheels = app.pickerWheels
            XCTAssertTrue(wheels.element(boundBy: 0).waitForExistence(timeout: 5))
            XCTAssertGreaterThanOrEqual(wheels.count, 2)
            wheels.element(boundBy: 0).adjust(toPickerWheelValue: "\(hour)")
            wheels.element(boundBy: 1).adjust(toPickerWheelValue: "\(minute)")
        }

        confirm.tap()
        waitForDisappear(confirm)
    }

    @MainActor
    private func calendarDayButton(_ isoString: String, in app: XCUIApplication) -> XCUIElement {
        let element = app.buttons["calendar.day.\(isoString)"]
        scrollToElement(element, in: app, direction: .down)
        return element
    }

    @MainActor
    @discardableResult
    private func expandCalendar(in app: XCUIApplication) -> XCUIElement {
        let toggle = app.buttons["timeline.calendar.toggle"]
        scrollToElement(toggle, in: app, direction: .down)
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        if !(toggle.value as? String ?? "").contains("已展开") {
            toggle.tap()
        }
        XCTAssertTrue(app.buttons["calendar.day.2026-12-25"].waitForExistence(timeout: 5))
        return toggle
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
    private func assertUsablePrimaryAction(_ element: XCUIElement, label: String, in app: XCUIApplication) {
        XCTAssertTrue(element.exists, "\(label) must exist")
        XCTAssertTrue(element.isHittable, "\(label) must be hittable")
        XCTAssertGreaterThanOrEqual(element.frame.height, 44.0, "\(label) touch target must be at least 44pt")
        XCTAssertGreaterThan(element.frame.width, 0, "\(label) must have visible width")
        let windowFrame = app.windows.firstMatch.frame
        XCTAssertGreaterThanOrEqual(element.frame.minX, windowFrame.minX - 1, "\(label) must not be cut off on the leading edge")
        XCTAssertLessThanOrEqual(element.frame.maxX, windowFrame.maxX + 1, "\(label) must not be cut off on the trailing edge")
        XCTAssertEqual(element.label, label, "\(label) label must not be truncated")
    }

    // MARK: - AC1

    // AC1: Today's backfill for yesterday 23:55 appears only under yesterday; a pure-date backfill
    // never shows a fabricated 00:00 in list, expanded row, or detail.
    @MainActor
    func testAC1_BackfillYesterday2355OnlyUnderYesterdayAndPureDateNoMidnight() throws {
        let app = makeApp(resetStore: true)
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["timeline.emptyState"].waitForExistence(timeout: 5))

        setComposerOccurrence(.instant, quickDay: "occurrence.yesterday", hour: 23, minute: 55, in: app)
        let occurrenceButton = app.buttons["timeline.composer.occurrenceButton"]
        XCTAssertTrue((occurrenceButton.value as? String ?? "").contains("2026-12-25 23:55"))

        saveNote("补记：昨天 23:55 的事情", in: app)
        let cards = app.buttons.matching(identifier: "timeline.entry.card")
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(cards.count, 1)
        XCTAssertTrue(cards.firstMatch.label.contains("23:55"))
        XCTAssertTrue(app.staticTexts["timeline.selectedDay.title"].label.contains("2026年12月25日"))

        expandCalendar(in: app)
        XCTAssertEqual(app.buttons["calendar.day.2026-12-25"].value as? String, "1")
        XCTAssertEqual(app.buttons["calendar.day.2026-12-26"].value as? String, "0")
        XCTAssertTrue(app.buttons["calendar.day.2026-12-25"].isSelected)
        saveScreenshot("ac1_01_backfill_yesterday_calendar")

        // Today (the receive day) must not show the record.
        app.buttons["datestrip.day.2026-12-26"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["timeline.emptyDay"].waitForExistence(timeout: 5))
        XCTAssertEqual(cards.count, 0)
        XCTAssertEqual(app.buttons["calendar.day.2026-12-26"].value as? String, "0")
        XCTAssertEqual(app.buttons["calendar.day.2026-12-25"].value as? String, "1")
        saveScreenshot("ac1_02_today_empty")

        // Return to yesterday.
        app.buttons["calendar.day.2026-12-25"].tap()
        scrollToElement(cards.firstMatch, in: app)
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(cards.count, 1)

        // Pure-date backfill for yesterday: no fabricated 00:00 anywhere.
        setComposerOccurrence(.dateOnly, quickDay: "occurrence.yesterday", in: app)
        XCTAssertTrue((occurrenceButton.value as? String ?? "").contains("2026-12-25（仅日期）"))
        saveNote("仅日期的补记", in: app)
        scrollToElement(cards.firstMatch, in: app)
        waitForCards(cards, count: 2)
        let dateOnlyCard = cards.matching(NSPredicate(format: "label CONTAINS %@", "仅日期的补记")).firstMatch
        XCTAssertTrue(dateOnlyCard.waitForExistence(timeout: 5))
        XCTAssertTrue(dateOnlyCard.label.contains("仅日期"))
        XCTAssertFalse(dateOnlyCard.label.contains("00:00"))
        saveScreenshot("ac1_03_date_only_card")

        scrollToElement(dateOnlyCard, in: app)
        dateOnlyCard.tap()
        XCTAssertTrue(app.staticTexts["detail.rawText"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["detail.rawText"].label, "仅日期的补记")
        let occurredLabel = staticTextLabel("detail.occurredAt", in: app)
        XCTAssertFalse(occurredLabel.isEmpty)
        XCTAssertTrue(occurredLabel.contains("2026-12-25"))
        XCTAssertFalse(occurredLabel.contains("00:00"))
        saveScreenshot("ac1_04_date_only_detail")
    }

    // MARK: - AC2

    // AC2: Changing the event date to today updates calendar counts, undo restores them,
    // and after restart the detail still shows the original raw text.
    @MainActor
    func testAC2_CorrectToTodayUpdatesCalendarUndoRestoresAndRestartKeepsOriginalRawText() throws {
        let rawText = "补记：昨天 23:55 的晚饭"
        let app = makeApp(resetStore: true)
        app.launch()

        setComposerOccurrence(.instant, quickDay: "occurrence.yesterday", hour: 23, minute: 55, in: app)
        saveNote(rawText, in: app)
        let cards = app.buttons.matching(identifier: "timeline.entry.card")
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 5))
        expandCalendar(in: app)
        XCTAssertEqual(app.buttons["calendar.day.2026-12-25"].value as? String, "1")
        XCTAssertEqual(app.buttons["calendar.day.2026-12-26"].value as? String, "0")
        saveScreenshot("ac2_01_calendar_before_correct")

        scrollToElement(cards.firstMatch, in: app)
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 5))
        cards.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["detail.rawText"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["detail.rawText"].label, rawText)
        XCTAssertTrue(staticTextLabel("detail.occurredAt", in: app).contains("2026-12-25 23:55"))

        let editButton = app.buttons["detail.editDateButton"]
        scrollToElement(editButton, in: app)
        XCTAssertTrue(editButton.waitForExistence(timeout: 5))
        editButton.tap()
        let confirm = app.buttons["occurrence.confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertEqual(confirm.label, "保存修正")
        let todayQuick = app.buttons["occurrence.today"]
        scrollToElement(todayQuick, in: app)
        todayQuick.tap()
        XCTAssertTrue(app.staticTexts["occurrence.preview"].label.contains("2026-12-26"))
        confirm.tap()
        waitForDisappear(confirm)

        XCTAssertTrue(app.staticTexts["detail.occurredAt"].waitForExistence(timeout: 5))
        XCTAssertTrue(staticTextLabel("detail.occurredAt", in: app).contains("2026-12-26"))
        XCTAssertTrue(staticTextLabel("detail.version", in: app).contains("已改日期"))
        XCTAssertEqual(app.staticTexts["detail.rawText"].label, rawText)
        XCTAssertTrue(staticTextLabel("detail.originalOccurredAt", in: app).contains("2026-12-25 23:55"))
        let undoButton = app.buttons["detail.undoButton"]
        scrollToElement(undoButton, in: app)
        XCTAssertTrue(undoButton.waitForExistence(timeout: 5))
        saveScreenshot("ac2_02_detail_corrected")

        // Return to timeline: selection is preserved, calendar counts followed the correction.
        tapBack(in: app)
        XCTAssertTrue(app.staticTexts["timeline.selectedDay.title"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["timeline.selectedDay.title"].label.contains("2026年12月25日"))
        XCTAssertTrue(app.descendants(matching: .any)["timeline.emptyDay"].waitForExistence(timeout: 5))
        let day25Cell = calendarDayButton("2026-12-25", in: app)
        XCTAssertEqual(day25Cell.value as? String, "0")
        XCTAssertEqual(calendarDayButton("2026-12-26", in: app).value as? String, "1")
        saveScreenshot("ac2_03_calendar_after_correct")

        // Today shows the corrected entry; expanded raw text is still the original text.
        calendarDayButton("2026-12-26", in: app).tap()
        scrollToElement(cards.firstMatch, in: app)
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(cards.count, 1)
        XCTAssertTrue(cards.firstMatch.label.contains(rawText))
        let expandButton = app.buttons.matching(identifier: "timeline.entry.expand").firstMatch
        scrollToElement(expandButton, in: app)
        expandButton.tap()
        XCTAssertEqual(app.staticTexts["timeline.entry.rawText"].label, rawText)

        // Undo from detail restores the prior day and version.
        scrollToElement(cards.firstMatch, in: app)
        cards.firstMatch.tap()
        XCTAssertTrue(undoButton.waitForExistence(timeout: 5))
        scrollToElement(undoButton, in: app)
        undoButton.tap()
        waitForDisappear(undoButton)
        XCTAssertTrue(staticTextLabel("detail.occurredAt", in: app).contains("2026-12-25 23:55"))
        XCTAssertTrue(staticTextLabel("detail.version", in: app).contains("原始版本"))
        XCTAssertEqual(app.staticTexts["detail.rawText"].label, rawText)
        saveScreenshot("ac2_04_detail_after_undo")

        tapBack(in: app)
        let restoredDay25 = calendarDayButton("2026-12-25", in: app)
        XCTAssertTrue(restoredDay25.waitForExistence(timeout: 5))
        XCTAssertEqual(restoredDay25.value as? String, "1")
        XCTAssertEqual(calendarDayButton("2026-12-26", in: app).value as? String, "0")
        saveScreenshot("ac2_05_calendar_after_undo")

        // Restart: detail still shows the original raw text and original occurrence.
        app.terminate()
        let relaunched = makeApp(resetStore: false)
        relaunched.launch()
        let relaunchedCards = relaunched.buttons.matching(identifier: "timeline.entry.card")
        XCTAssertTrue(relaunched.buttons["datestrip.day.2026-12-25"].waitForExistence(timeout: 5))
        relaunched.buttons["datestrip.day.2026-12-25"].tap()
        scrollToElement(relaunchedCards.firstMatch, in: relaunched)
        XCTAssertTrue(relaunchedCards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(relaunchedCards.count, 1)
        relaunchedCards.firstMatch.tap()
        XCTAssertTrue(relaunched.staticTexts["detail.rawText"].waitForExistence(timeout: 5))
        XCTAssertEqual(relaunched.staticTexts["detail.rawText"].label, rawText)
        XCTAssertTrue(staticTextLabel("detail.occurredAt", in: relaunched).contains("2026-12-25 23:55"))
        saveScreenshot("ac2_06_restart_detail")
    }

    // MARK: - AC3

    // AC3: Two same-second records keep a stable order across restart, an empty day is selectable
    // and returnable, and returning from detail preserves filter/selection.
    @MainActor
    func testAC3_SameSecondOrderStableEmptyDayReturnableAndFilterSelectionPreserved() throws {
        let app = makeApp(resetStore: true)
        app.launch()
        let cards = app.buttons.matching(identifier: "timeline.entry.card")

        saveNote("同秒记录 A", in: app)
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 5))
        waitForCards(cards, count: 1)
        saveNote("同秒记录 B", in: app)
        waitForCards(cards, count: 2)

        let before = (0..<cards.count).map { cards.element(boundBy: $0).label }
        XCTAssertEqual(before.count, 2)
        XCTAssertTrue(before.allSatisfy { $0.contains("12:34") })
        saveScreenshot("ac3_01_same_second_order")

        // Restart: same-second order is stable.
        app.terminate()
        let relaunched = makeApp(resetStore: false)
        relaunched.launch()
        let relaunchedCards = relaunched.buttons.matching(identifier: "timeline.entry.card")
        XCTAssertTrue(relaunchedCards.firstMatch.waitForExistence(timeout: 5))
        waitForCards(relaunchedCards, count: 2)
        let after = (0..<relaunchedCards.count).map { relaunchedCards.element(boundBy: $0).label }
        XCTAssertEqual(after, before, "Same-second records must keep stable order across restart")

        // Empty day can be selected and left again.
        XCTAssertTrue(relaunched.buttons["datestrip.day.2026-12-27"].waitForExistence(timeout: 5))
        relaunched.buttons["datestrip.day.2026-12-27"].tap()
        XCTAssertTrue(relaunched.descendants(matching: .any)["timeline.emptyDay"].waitForExistence(timeout: 5))
        XCTAssertEqual(relaunched.buttons.matching(identifier: "timeline.entry.card").count, 0)
        relaunched.buttons["timeline.calendar.today"].tap()
        XCTAssertTrue(relaunchedCards.firstMatch.waitForExistence(timeout: 5))
        waitForCards(relaunchedCards, count: 2)

        // Only implemented filters are shown; each behaves as labelled.
        let timedFilter = relaunched.buttons["timeline.filter.timed"]
        scrollToElement(timedFilter, in: relaunched)
        timedFilter.tap()
        XCTAssertTrue(timedFilter.isSelected)
        XCTAssertEqual(relaunchedCards.count, 2)

        let dateOnlyFilter = relaunched.buttons["timeline.filter.date_only"]
        dateOnlyFilter.tap()
        XCTAssertTrue(dateOnlyFilter.isSelected)
        XCTAssertTrue(relaunched.descendants(matching: .any)["timeline.emptyDay"].waitForExistence(timeout: 5))
        XCTAssertEqual(relaunched.buttons.matching(identifier: "timeline.entry.card").count, 0)

        let correctedFilter = relaunched.buttons["timeline.filter.corrected"]
        correctedFilter.tap()
        XCTAssertTrue(correctedFilter.isSelected)
        XCTAssertEqual(relaunched.buttons.matching(identifier: "timeline.entry.card").count, 0)
        XCTAssertFalse(relaunched.buttons["timeline.filter.tags"].exists)

        timedFilter.tap()
        XCTAssertTrue(timedFilter.isSelected)
        XCTAssertEqual(relaunched.buttons.matching(identifier: "timeline.entry.card").count, 2)

        // Open detail and return: filter and selected day are preserved.
        relaunched.buttons.matching(identifier: "timeline.entry.card").firstMatch.tap()
        XCTAssertTrue(relaunched.staticTexts["detail.rawText"].waitForExistence(timeout: 5))
        tapBack(in: relaunched)
        XCTAssertTrue(relaunched.buttons["timeline.filter.timed"].waitForExistence(timeout: 5))
        XCTAssertTrue(relaunched.buttons["timeline.filter.timed"].isSelected)
        XCTAssertEqual(relaunched.buttons.matching(identifier: "timeline.entry.card").count, 2)
        XCTAssertTrue(relaunched.staticTexts["timeline.selectedDay.title"].label.contains("2026年12月26日"))
        saveScreenshot("ac3_02_filter_return_position")
    }

    // AC3: Accessibility large text does not truncate primary actions, and every filter chip plus
    // the calendar control stays fully reachable inside the window without horizontal clipping.
    @MainActor
    func testAC3_AccessibilityLargeTextKeepsPrimaryActionsUsable() throws {
        // Uses the simulator's Accessibility Extra Extra Large content size set by `make ios-test-ui`
        // (real system dynamic type; no launch-argument override).
        let app = makeApp(resetStore: true)
        app.launch()

        let editor = app.textViews["timeline.composer.input"]
        enterText("大字模式：保存原文与日期操作", into: editor, in: app)
        let saveButton = app.buttons["timeline.composer.saveButton"]
        XCTAssertTrue(saveButton.waitForExistence(timeout: 5))
        assertUsablePrimaryAction(saveButton, label: "保存", in: app)
        saveButton.tap()

        let card = app.buttons.matching(identifier: "timeline.entry.card").firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        XCTAssertTrue(card.label.contains("大字模式：保存原文与日期操作"))
        saveScreenshot("ac3_ax5_timeline_card")

        let calendarToggle = app.buttons["timeline.calendar.toggle"]
        scrollToElement(calendarToggle, in: app, direction: .down, maxSwipes: 12)
        XCTAssertTrue(calendarToggle.waitForExistence(timeout: 5))
        // The accessible label mirrors the visible title (collapsed: "日历 · 2026年12月") so
        // truncation or an overridden short label cannot hide the month from users.
        assertUsablePrimaryAction(calendarToggle, label: "日历 · 2026年12月", in: app)
        calendarToggle.tap()
        assertUsablePrimaryAction(calendarToggle, label: "收起日历 · 2026年12月", in: app)
        let todayCell = app.buttons["calendar.day.2026-12-26"]
        scrollToElement(todayCell, in: app, maxSwipes: 12)
        XCTAssertTrue(todayCell.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(todayCell.frame.height, 44.0)
        XCTAssertEqual(todayCell.value as? String, "1")

        // All filter chips: fully visible labels, within the window bounds, at least 44pt tall.
        let filters: [(identifier: String, title: String)] = [
            ("all", "全部"),
            ("timed", "含时间"),
            ("date_only", "仅日期"),
            ("corrected", "已修正")
        ]
        for filter in filters {
            let chip = app.buttons["timeline.filter.\(filter.identifier)"]
            scrollToElement(chip, in: app, maxSwipes: 15)
            XCTAssertTrue(chip.waitForExistence(timeout: 5))
            assertUsablePrimaryAction(chip, label: filter.title, in: app)
        }
        let timedFilter = app.buttons["timeline.filter.timed"]
        scrollToElement(timedFilter, in: app, direction: .down, maxSwipes: 15)
        XCTAssertTrue(timedFilter.exists)
        timedFilter.tap()
        XCTAssertTrue(timedFilter.isSelected)
        let allFilter = app.buttons["timeline.filter.all"]
        scrollToElement(allFilter, in: app, direction: .down, maxSwipes: 15)
        allFilter.tap()
        saveScreenshot("ac3_ax5_calendar_filter")

        scrollToElement(card, in: app, maxSwipes: 15)
        XCTAssertTrue(card.isHittable)
        card.tap()
        let editButton = app.buttons["detail.editDateButton"]
        scrollToElement(editButton, in: app)
        XCTAssertTrue(editButton.waitForExistence(timeout: 5))
        assertUsablePrimaryAction(editButton, label: "改日期", in: app)
        saveScreenshot("ac3_ax5_detail_actions")

        editButton.tap()
        let confirm = app.buttons["occurrence.confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        assertUsablePrimaryAction(confirm, label: "保存修正", in: app)
        let yesterday = app.buttons["occurrence.yesterday"]
        scrollToElement(yesterday, in: app)
        XCTAssertTrue(yesterday.waitForExistence(timeout: 5))
        yesterday.tap()
        confirm.tap()
        waitForDisappear(confirm)

        let undoButton = app.buttons["detail.undoButton"]
        scrollToElement(undoButton, in: app)
        XCTAssertTrue(undoButton.waitForExistence(timeout: 5))
        assertUsablePrimaryAction(undoButton, label: "撤销修正", in: app)
        undoButton.tap()
        waitForDisappear(undoButton)
        scrollToElement(app.staticTexts["detail.rawText"], in: app, direction: .down)
        XCTAssertEqual(app.staticTexts["detail.rawText"].label, "大字模式：保存原文与日期操作")
        saveScreenshot("ac3_ax5_after_undo")
    }

    // MARK: - AC4

    // AC4: One continuous simulator demo: backfill, filter, date correction, undo, with calendar
    // screenshots before and after the change. Recorded with simctl io recordVideo during this test.
    @MainActor
    func testAC4_ContinuousDemoBackfillFilterCorrectUndoAndCalendarBeforeAfter() throws {
        let rawText = "补记：昨天 23:55 的复盘"
        let app = makeApp(resetStore: true)
        app.launch()
        let cards = app.buttons.matching(identifier: "timeline.entry.card")

        expandCalendar(in: app)
        XCTAssertEqual(app.buttons["calendar.day.2026-12-25"].value as? String, "0")
        XCTAssertEqual(app.buttons["calendar.day.2026-12-26"].value as? String, "0")
        saveScreenshot("ac4_01_calendar_before")

        // 1) Backfill yesterday 23:55.
        setComposerOccurrence(.instant, quickDay: "occurrence.yesterday", hour: 23, minute: 55, in: app)
        saveNote(rawText, in: app)
        scrollToElement(cards.firstMatch, in: app)
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(cards.count, 1)
        XCTAssertTrue(cards.firstMatch.label.contains("23:55"))
        XCTAssertEqual(calendarDayButton("2026-12-25", in: app).value as? String, "1")
        saveScreenshot("ac4_02_backfill_yesterday")

        // 2) Filter: only timed records show this backfilled note.
        let timedFilter = app.buttons["timeline.filter.timed"]
        scrollToElement(timedFilter, in: app)
        timedFilter.tap()
        XCTAssertTrue(timedFilter.isSelected)
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(cards.count, 1)
        saveScreenshot("ac4_03_filter_timed")
        app.buttons["timeline.filter.all"].tap()
        XCTAssertTrue(app.buttons["timeline.filter.all"].isSelected)

        // 3) Correct the date to today from detail.
        scrollToElement(cards.firstMatch, in: app)
        cards.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["detail.rawText"].waitForExistence(timeout: 5))
        let editButton = app.buttons["detail.editDateButton"]
        scrollToElement(editButton, in: app)
        editButton.tap()
        let confirm = app.buttons["occurrence.confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        let todayQuick = app.buttons["occurrence.today"]
        scrollToElement(todayQuick, in: app)
        todayQuick.tap()
        confirm.tap()
        waitForDisappear(confirm)
        XCTAssertTrue(staticTextLabel("detail.occurredAt", in: app).contains("2026-12-26"))
        XCTAssertTrue(staticTextLabel("detail.version", in: app).contains("已改日期"))
        saveScreenshot("ac4_04_detail_corrected")

        tapBack(in: app)
        let afterCorrectDay25 = calendarDayButton("2026-12-25", in: app)
        XCTAssertTrue(afterCorrectDay25.waitForExistence(timeout: 5))
        XCTAssertEqual(afterCorrectDay25.value as? String, "0")
        XCTAssertEqual(calendarDayButton("2026-12-26", in: app).value as? String, "1")
        saveScreenshot("ac4_05_calendar_after_correct")

        // 4) Undo the correction.
        calendarDayButton("2026-12-26", in: app).tap()
        scrollToElement(cards.firstMatch, in: app)
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 5))
        cards.firstMatch.tap()
        let undoButton = app.buttons["detail.undoButton"]
        scrollToElement(undoButton, in: app)
        XCTAssertTrue(undoButton.waitForExistence(timeout: 5))
        undoButton.tap()
        waitForDisappear(undoButton)
        XCTAssertTrue(staticTextLabel("detail.occurredAt", in: app).contains("2026-12-25 23:55"))
        saveScreenshot("ac4_06_detail_after_undo")

        tapBack(in: app)
        let afterUndoDay25 = calendarDayButton("2026-12-25", in: app)
        XCTAssertTrue(afterUndoDay25.waitForExistence(timeout: 5))
        XCTAssertEqual(afterUndoDay25.value as? String, "1")
        XCTAssertEqual(calendarDayButton("2026-12-26", in: app).value as? String, "0")
        saveScreenshot("ac4_07_calendar_after_undo")

        // Restart evidence: original raw text remains in detail.
        app.terminate()
        let relaunched = makeApp(resetStore: false)
        relaunched.launch()
        let relaunchedCards = relaunched.buttons.matching(identifier: "timeline.entry.card")
        XCTAssertTrue(relaunched.buttons["datestrip.day.2026-12-25"].waitForExistence(timeout: 5))
        relaunched.buttons["datestrip.day.2026-12-25"].tap()
        scrollToElement(relaunchedCards.firstMatch, in: relaunched)
        XCTAssertTrue(relaunchedCards.firstMatch.waitForExistence(timeout: 5))
        relaunchedCards.firstMatch.tap()
        XCTAssertTrue(relaunched.staticTexts["detail.rawText"].waitForExistence(timeout: 5))
        XCTAssertEqual(relaunched.staticTexts["detail.rawText"].label, rawText)
        saveScreenshot("ac4_08_restart_detail")
    }



    // S2: Undated entries are listed separately from calendar days, navigable from the timeline
    // section into detail, and survive restart through the real occurrence sheet entry point.
    @MainActor
    func testS2_UndatedEntryListedSeparatelyFromCalendarTimelineAndDetailSurvivesRestart() throws {
        let app = makeApp(resetStore: true)
        app.launch()
        let cards = app.buttons.matching(identifier: "timeline.entry.card")

        // A timed note gives today a calendar count; undated must never add to it.
        saveNote("今天的定时记录", in: app)
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 5))
        waitForCards(cards, count: 1)
        expandCalendar(in: app)
        XCTAssertEqual(app.buttons["calendar.day.2026-12-26"].value as? String, "1")

        // Choose 无日期 through the real composer occurrence sheet.
        setComposerOccurrence(.undated, quickDay: nil, in: app)
        let occurrenceButton = app.buttons["timeline.composer.occurrenceButton"]
        XCTAssertTrue((occurrenceButton.value as? String ?? "").contains("无日期"))
        saveNote("无日期的记录：想起一件旧事", in: app)

        let undatedTitle = app.staticTexts["timeline.undated.title"]
        scrollToElement(undatedTitle, in: app, maxSwipes: 12)
        XCTAssertTrue(undatedTitle.waitForExistence(timeout: 5))
        XCTAssertEqual(undatedTitle.label, "无日期（1）")
        XCTAssertEqual(app.buttons["calendar.day.2026-12-26"].value as? String, "1", "Undated entries are not counted into any calendar day")

        let undatedCard = cards.matching(NSPredicate(format: "label CONTAINS %@", "无日期的记录")).firstMatch
        scrollToElement(undatedCard, in: app, maxSwipes: 12)
        XCTAssertTrue(undatedCard.waitForExistence(timeout: 5))
        XCTAssertTrue(undatedCard.label.contains("无日期"))
        XCTAssertFalse(undatedCard.label.contains("00:00"))
        saveScreenshot("s2_01_undated_section")

        // Selecting an empty day through the date strip keeps the undated section separate.
        let emptyDayChip = app.buttons["datestrip.day.2026-12-27"]
        scrollToElement(emptyDayChip, in: app, direction: .down, maxSwipes: 15)
        XCTAssertTrue(emptyDayChip.waitForExistence(timeout: 5))
        emptyDayChip.tap()
        XCTAssertTrue(app.descendants(matching: .any)["timeline.emptyDay"].waitForExistence(timeout: 5))
        scrollToElement(undatedTitle, in: app, maxSwipes: 12)
        XCTAssertTrue(undatedTitle.waitForExistence(timeout: 5))
        XCTAssertEqual(undatedTitle.label, "无日期（1）")

        // Navigate from the undated card into detail.
        scrollToElement(undatedCard, in: app, maxSwipes: 12)
        XCTAssertTrue(undatedCard.isHittable)
        undatedCard.tap()
        XCTAssertTrue(app.staticTexts["detail.rawText"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["detail.rawText"].label, "无日期的记录：想起一件旧事")
        XCTAssertTrue(staticTextLabel("detail.occurredAt", in: app).contains("无日期"))
        XCTAssertFalse(staticTextLabel("detail.occurredAt", in: app).contains("00:00"))
        XCTAssertTrue(staticTextLabel("detail.version", in: app).contains("原始版本"))
        saveScreenshot("s2_02_undated_detail")
        tapBack(in: app)

        // Restart: undated section and detail remain undated with the same raw text.
        app.terminate()
        let relaunched = makeApp(resetStore: false)
        relaunched.launch()
        let relaunchedCards = relaunched.buttons.matching(identifier: "timeline.entry.card")
        let relaunchedUndatedTitle = relaunched.staticTexts["timeline.undated.title"]
        scrollToElement(relaunchedUndatedTitle, in: relaunched, maxSwipes: 12)
        XCTAssertTrue(relaunchedUndatedTitle.waitForExistence(timeout: 5))
        XCTAssertEqual(relaunchedUndatedTitle.label, "无日期（1）")
        let relaunchedUndatedCard = relaunchedCards.matching(NSPredicate(format: "label CONTAINS %@", "无日期的记录")).firstMatch
        scrollToElement(relaunchedUndatedCard, in: relaunched, maxSwipes: 12)
        XCTAssertTrue(relaunchedUndatedCard.waitForExistence(timeout: 5))
        XCTAssertTrue(relaunchedUndatedCard.label.contains("无日期"))
        saveScreenshot("s2_03_undated_after_restart")
        relaunchedUndatedCard.tap()
        XCTAssertTrue(relaunched.staticTexts["detail.rawText"].waitForExistence(timeout: 5))
        XCTAssertEqual(relaunched.staticTexts["detail.rawText"].label, "无日期的记录：想起一件旧事")
        XCTAssertTrue(staticTextLabel("detail.occurredAt", in: relaunched).contains("无日期"))
        tapBack(in: relaunched)

        // Detail entry point: correcting the timed note to 无日期 moves it out of the calendar day.
        let timedCard = relaunchedCards.matching(NSPredicate(format: "label CONTAINS %@", "今天的定时记录")).firstMatch
        scrollToElement(timedCard, in: relaunched, direction: .down, maxSwipes: 15)
        XCTAssertTrue(timedCard.waitForExistence(timeout: 5))
        timedCard.tap()
        XCTAssertTrue(relaunched.staticTexts["detail.rawText"].waitForExistence(timeout: 5))
        let editButton = relaunched.buttons["detail.editDateButton"]
        scrollToElement(editButton, in: relaunched)
        editButton.tap()
        let confirm = relaunched.buttons["occurrence.confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        relaunched.buttons["occurrence.precision.undated"].tap()
        confirm.tap()
        waitForDisappear(confirm)
        XCTAssertTrue(staticTextLabel("detail.occurredAt", in: relaunched).contains("无日期"))
        XCTAssertTrue(staticTextLabel("detail.version", in: relaunched).contains("已改日期 · 第 2 版"))
        saveScreenshot("s2_04_timed_corrected_to_undated_detail")
        tapBack(in: relaunched)

        let undatedAfterCorrect = relaunched.staticTexts["timeline.undated.title"]
        scrollToElement(undatedAfterCorrect, in: relaunched, maxSwipes: 12)
        XCTAssertTrue(undatedAfterCorrect.waitForExistence(timeout: 5))
        XCTAssertEqual(undatedAfterCorrect.label, "无日期（2）")
        let toggle = relaunched.buttons["timeline.calendar.toggle"]
        scrollToElement(toggle, in: relaunched, direction: .down, maxSwipes: 15)
        if !(toggle.value as? String ?? "").contains("已展开") {
            toggle.tap()
        }
        let todayCell = relaunched.buttons["calendar.day.2026-12-26"]
        scrollToElement(todayCell, in: relaunched, maxSwipes: 15)
        XCTAssertEqual(todayCell.value as? String, "0")
        saveScreenshot("s2_05_undated_count_after_correct")
    }

    // S4: A failed correction write keeps the sheet open and shows the error inside the sheet;
    // retrying after the transient fault succeeds exactly once and survives restart.
    @MainActor
    func testS4_CorrectionWriteFailureShowsErrorInsideSheetAndRetrySucceedsOnce() throws {
        let rawText = "修正失败后重试的晚饭"
        let app = makeApp(resetStore: true)
        app.launch()
        saveNote(rawText, in: app)
        let cards = app.buttons.matching(identifier: "timeline.entry.card")
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 5))
        waitForCards(cards, count: 1)
        app.terminate()

        // Relaunch with one injected write failure armed for the correction write.
        let failing = makeApp(resetStore: false, extraArguments: ["--personal-fail-next-write", "1"])
        failing.launch()
        let failingCards = failing.buttons.matching(identifier: "timeline.entry.card")
        XCTAssertTrue(failingCards.firstMatch.waitForExistence(timeout: 5))
        failingCards.firstMatch.tap()
        XCTAssertTrue(failing.staticTexts["detail.rawText"].waitForExistence(timeout: 5))

        let editButton = failing.buttons["detail.editDateButton"]
        scrollToElement(editButton, in: failing)
        XCTAssertTrue(editButton.waitForExistence(timeout: 5))
        editButton.tap()
        let confirm = failing.buttons["occurrence.confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        let yesterday = failing.buttons["occurrence.yesterday"]
        scrollToElement(yesterday, in: failing)
        yesterday.tap()
        XCTAssertTrue(failing.staticTexts["occurrence.preview"].label.contains("2026-12-25"))
        confirm.tap()

        // Error is visible inside the still-open correction sheet, within the window.
        let error = failing.staticTexts["occurrence.error"].firstMatch
        XCTAssertTrue(error.waitForExistence(timeout: 5))
        XCTAssertTrue(confirm.exists, "Correction sheet must stay open after a failed write")
        XCTAssertEqual(error.label, "未能保存日期修正，请重试")
        let errorFrame = error.frame
        let windowFrame = failing.windows.firstMatch.frame
        XCTAssertGreaterThanOrEqual(errorFrame.minX, windowFrame.minX - 1)
        XCTAssertLessThanOrEqual(errorFrame.maxX, windowFrame.maxX + 1)
        XCTAssertGreaterThan(errorFrame.height, 0)
        saveScreenshot("s4_01_correction_error_in_sheet")

        // Retry after the one-shot fault: sheet closes and the correction is applied.
        confirm.tap()
        waitForDisappear(confirm)
        XCTAssertTrue(failing.staticTexts["detail.occurredAt"].waitForExistence(timeout: 5))
        XCTAssertTrue(staticTextLabel("detail.occurredAt", in: failing).contains("2026-12-25"))
        XCTAssertTrue(staticTextLabel("detail.version", in: failing).contains("已改日期 · 第 2 版"))
        XCTAssertEqual(failing.staticTexts["detail.rawText"].label, rawText)
        saveScreenshot("s4_02_correction_retry_succeeded")

        // Restart confirms a single event with the persisted correction.
        failing.terminate()
        let relaunched = makeApp(resetStore: false)
        relaunched.launch()
        let relaunchedCards = relaunched.buttons.matching(identifier: "timeline.entry.card")
        let day25Chip = relaunched.buttons["datestrip.day.2026-12-25"]
        XCTAssertTrue(day25Chip.waitForExistence(timeout: 5))
        day25Chip.tap()
        XCTAssertTrue(relaunched.staticTexts["timeline.selectedDay.title"].waitForExistence(timeout: 5))
        XCTAssertTrue(relaunchedCards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(relaunchedCards.count, 1)
        relaunchedCards.firstMatch.tap()
        XCTAssertTrue(relaunched.staticTexts["detail.rawText"].waitForExistence(timeout: 5))
        XCTAssertEqual(relaunched.staticTexts["detail.rawText"].label, rawText)
        XCTAssertTrue(staticTextLabel("detail.occurredAt", in: relaunched).contains("2026-12-25"))
        XCTAssertTrue(staticTextLabel("detail.version", in: relaunched).contains("已改日期 · 第 2 版"))
    }
}
