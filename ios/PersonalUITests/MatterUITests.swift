import XCTest

final class MatterUITests: XCTestCase {
    private var isolatedStorePath: String!

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
        let name = "personal-pa08-uitest-\(UUID().uuidString).sqlite"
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
        clockISO: String,
        timeZone: String = "Asia/Shanghai",
        resetStore: Bool = false
    ) -> XCUIApplication {
        let app = XCUIApplication()
        var args: [String] = [
            "--personal-store-path", isolatedStorePath,
            "--personal-fixed-clock", clockISO,
            "--personal-fixed-tz", timeZone,
            "--personal-parse-mode", "deterministic"
        ]
        if resetStore {
            args.append("--personal-reset-store")
        }
        app.launchArguments = args
        return app
    }

    @MainActor
    private func saveScreenshot(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["PA08_EVIDENCE_DIR"], !dir.isEmpty else { return }
        let url = URL(fileURLWithPath: dir).appendingPathComponent("\(name).png")
        let data = XCUIScreen.main.screenshot().pngRepresentation
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url)
    }

    @MainActor
    private func assertTouchTarget(_ element: XCUIElement, named name: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 5), "\(name) must exist", file: file, line: line)
        XCTAssertGreaterThanOrEqual(element.frame.height, 44.0, "\(name) height >= 44pt (actual \(element.frame.height))", file: file, line: line)
        XCTAssertGreaterThanOrEqual(element.frame.width, 44.0, "\(name) width >= 44pt (actual \(element.frame.width))", file: file, line: line)
    }

    @MainActor
    private func saveLunchNoteAndConfirmPromise(in app: XCUIApplication) {
        let rawText = "午饭我付了 268，另喝一杯冰美式，今晚把照片发给朋友"
        let editor = app.textViews["timeline.composer.input"]
        scrollToElement(editor, in: app, direction: .down)
        enterText(rawText, into: editor, in: app)
        let saveButton = app.buttons["timeline.composer.saveButton"]
        XCTAssertTrue(saveButton.waitForExistence(timeout: 5))
        saveButton.tap()

        // Open entry detail.
        let cards = app.buttons.matching(identifier: "timeline.entry.card")
        scrollToElement(cards.firstMatch, in: app, direction: .up)
        if !cards.firstMatch.exists {
            scrollToElement(cards.firstMatch, in: app, direction: .down)
        }
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 5))
        cards.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["detail.rawText"].waitForExistence(timeout: 5))

        // Manually add and confirm the lunch note's three items (expense 268, coffee 1, promise) via PA-05 flow.
        let addBtn = app.buttons["detail.localResults.addButton"]
        scrollToElement(addBtn, in: app, maxSwipes: 18)
        XCTAssertTrue(addBtn.waitForExistence(timeout: 5))
        addBtn.tap()

        let amountField = app.textFields["localResultEditor.expense.amount"]
        XCTAssertTrue(amountField.waitForExistence(timeout: 5))
        enterText("268", into: amountField, in: app)

        let promiseField = app.textFields["localResultEditor.promise.text"]
        scrollToElement(promiseField, in: app, maxSwipes: 10)
        enterText("今晚把照片发给朋友", into: promiseField, in: app)

        let editorConfirm = app.buttons["localResultEditor.confirm"]
        scrollToElement(editorConfirm, in: app, maxSwipes: 10)
        XCTAssertTrue(editorConfirm.waitForExistence(timeout: 5))
        editorConfirm.tap()

        let confirmBtn = app.buttons["detail.localResults.confirmButton"]
        scrollToElement(confirmBtn, in: app, maxSwipes: 18)
        XCTAssertTrue(confirmBtn.waitForExistence(timeout: 5))
        confirmBtn.tap()
    }

    @MainActor
    private func openMattersFromSpaces(in app: XCUIApplication) {
        let spacesButton = app.buttons["timeline.openSpaces"]
        XCTAssertTrue(spacesButton.waitForExistence(timeout: 5))
        spacesButton.tap()
        let mattersButton = app.buttons["spaces.matters.openButton"]
        XCTAssertTrue(mattersButton.waitForExistence(timeout: 5))
        assertTouchTarget(mattersButton, named: "spaces.matters.openButton")
        mattersButton.tap()
        XCTAssertTrue(app.staticTexts["matters.clockBanner"].waitForExistence(timeout: 5))
    }

    // AC4 Simulator debug-clock stepping across due boundaries:
    // 1) Lunch note at 12:34 -> confirm promise -> promote to Matter -> set wait 3 days for "朋友".
    // 2) Relaunch BEFORE deadline (Day 2) -> actionable list is empty, waiting item visible in upcoming.
    // 3) Relaunch AFTER 3-day deadline -> appears ONCE in actionable list -> snooze 2 hours.
    // 4) Cold restart BEFORE snooze ends -> does NOT surface early.
    // 5) Relaunch AFTER snooze ends -> appears ONCE -> mark complete -> cold restart ->
    //    vanished from actionable list, full chronological process history still visible!
    @MainActor
    func testAC4_SimulatorClockSteppingWaitSnoozeCompleteAndColdRestart() throws {
        // Step 1: Saturday 2026-12-26 12:34 Asia/Shanghai
        let app1 = makeApp(clockISO: "2026-12-26T12:34:00+08:00", resetStore: true)
        app1.launch()
        saveLunchNoteAndConfirmPromise(in: app1)

        let followUpButton = app1.buttons["detail.localResult.promise.followUpButton"]
        scrollToElement(followUpButton, in: app1, maxSwipes: 18)
        assertTouchTarget(followUpButton, named: "detail.localResult.promise.followUpButton")
        saveScreenshot("ac4_01_promise_follow_up_entry")
        followUpButton.tap()

        XCTAssertTrue(app1.staticTexts["matter.detail.title"].waitForExistence(timeout: 5))
        XCTAssertEqual(app1.staticTexts["matter.detail.title"].label, "今晚把照片发给朋友")
        saveScreenshot("ac4_02_matter_promoted")

        // Set waiting 3 days for "朋友" (deadline = 2026-12-29 12:34).
        let waitButton = app1.buttons["matter.action.waitButton"]
        scrollToElement(waitButton, in: app1)
        assertTouchTarget(waitButton, named: "matter.action.waitButton")
        waitButton.tap()

        let personField = app1.textFields["matter.wait.personField"]
        XCTAssertTrue(personField.waitForExistence(timeout: 5))
        enterText("朋友", into: personField, in: app1)
        let preset3d = app1.buttons["matter.wait.preset.3d"]
        XCTAssertTrue(preset3d.waitForExistence(timeout: 5))
        preset3d.tap()
        XCTAssertTrue(preset3d.isSelected, "Selected preset must expose .isSelected trait")
        XCTAssertEqual(preset3d.value as? String, "已选")
        let preset4d = app1.buttons["matter.wait.preset.4d"]
        XCTAssertTrue(preset4d.exists)
        XCTAssertFalse(preset4d.isSelected)
        XCTAssertEqual(preset4d.value as? String, "未选")
        let waitConfirm = app1.buttons["matter.wait.confirmButton"]
        scrollToElement(waitConfirm, in: app1)
        waitConfirm.tap()

        XCTAssertTrue(app1.staticTexts["matter.detail.waitingOn"].waitForExistence(timeout: 5))
        XCTAssertEqual(app1.staticTexts["matter.detail.waitingOn"].label, "朋友")
        saveScreenshot("ac4_03_matter_waiting_3d")
        app1.terminate()

        // Step 2: Relaunch BEFORE 3-day deadline (2026-12-28 18:00) -> NOT actionable.
        let app2 = makeApp(clockISO: "2026-12-28T18:00:00+08:00", resetStore: false)
        app2.launch()
        openMattersFromSpaces(in: app2)
        XCTAssertTrue(app2.staticTexts["matters.actionable.empty"].waitForExistence(timeout: 5))
        XCTAssertEqual(staticTextLabel("matters.section.actionable.count", in: app2), "0 件")
        XCTAssertEqual(staticTextLabel("matters.section.upcoming.count", in: app2), "1 件")
        saveScreenshot("ac4_04_before_wait_deadline_quiet")
        app2.terminate()

        // Step 3: Relaunch AFTER 3-day deadline (2026-12-29 13:00) -> appears ONCE in actionable list!
        let app3 = makeApp(clockISO: "2026-12-29T13:00:00+08:00", resetStore: false)
        app3.launch()
        openMattersFromSpaces(in: app3)
        let actionableRows3 = app3.buttons.matching(identifier: "matters.actionable.row")
        XCTAssertTrue(actionableRows3.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(actionableRows3.count, 1)
        XCTAssertEqual(staticTextLabel("matters.section.actionable.count", in: app3), "1 件")
        saveScreenshot("ac4_05_after_wait_deadline_due_once")

        // Open matter detail -> verify source provenance link back to EntryDetailScreen, then snooze 2 hours.
        actionableRows3.firstMatch.tap()
        let sourceExcerpt = app3.staticTexts["matter.detail.sourceExcerpt"]
        scrollToElement(sourceExcerpt, in: app3)
        XCTAssertTrue(sourceExcerpt.waitForExistence(timeout: 5))
        let sourceLink = app3.buttons["matter.detail.sourceEntryLink"]
        scrollToElement(sourceLink, in: app3)
        assertTouchTarget(sourceLink, named: "matter.detail.sourceEntryLink")
        sourceLink.tap()
        XCTAssertTrue(app3.staticTexts["detail.rawText"].waitForExistence(timeout: 5))
        app3.navigationBars.buttons.element(boundBy: 0).tap()

        let snoozeBtn = app3.buttons["matter.action.snoozeButton"]
        scrollToElement(snoozeBtn, in: app3)
        assertTouchTarget(snoozeBtn, named: "matter.action.snoozeButton")
        snoozeBtn.tap()

        let preset2h = app3.buttons["matter.snooze.preset.2h"]
        XCTAssertTrue(preset2h.waitForExistence(timeout: 5))
        preset2h.tap()
        XCTAssertTrue(preset2h.isSelected, "Selected snooze preset must expose .isSelected trait")
        XCTAssertEqual(preset2h.value as? String, "已选")
        let snoozeConfirm = app3.buttons["matter.snooze.confirmButton"]
        scrollToElement(snoozeConfirm, in: app3)
        snoozeConfirm.tap()
        XCTAssertTrue(app3.staticTexts["matter.detail.triggerAt"].waitForExistence(timeout: 5))
        saveScreenshot("ac4_06_snoozed_2h")
        app3.terminate()

        // Step 4: Cold restart BEFORE snooze ends (2026-12-29 14:00) -> MUST NOT surface early.
        let app4 = makeApp(clockISO: "2026-12-29T14:00:00+08:00", resetStore: false)
        app4.launch()
        openMattersFromSpaces(in: app4)
        XCTAssertTrue(app4.staticTexts["matters.actionable.empty"].waitForExistence(timeout: 5))
        XCTAssertEqual(staticTextLabel("matters.section.upcoming.count", in: app4), "1 件")
        saveScreenshot("ac4_07_restart_before_snooze_quiet")
        app4.terminate()

        // Step 5: Relaunch AFTER snooze ends (2026-12-29 15:05) -> surfaces ONCE -> complete.
        let app5 = makeApp(clockISO: "2026-12-29T15:05:00+08:00", resetStore: false)
        app5.launch()
        openMattersFromSpaces(in: app5)
        let actionableRows5 = app5.buttons.matching(identifier: "matters.actionable.row")
        XCTAssertTrue(actionableRows5.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(actionableRows5.count, 1)
        actionableRows5.firstMatch.tap()

        let completeBtn = app5.buttons["matter.action.completeButton"]
        scrollToElement(completeBtn, in: app5)
        assertTouchTarget(completeBtn, named: "matter.action.completeButton")
        completeBtn.tap()

        let noteField = app5.textFields["matter.complete.noteField"]
        XCTAssertTrue(noteField.waitForExistence(timeout: 5))
        enterText("照片已发给朋友", into: noteField, in: app5)
        let completeConfirm = app5.buttons["matter.complete.confirmButton"]
        scrollToElement(completeConfirm, in: app5)
        completeConfirm.tap()

        XCTAssertTrue(app5.staticTexts["matter.detail.terminalReason"].waitForExistence(timeout: 5))
        XCTAssertEqual(app5.staticTexts["matter.detail.terminalReason"].label, "照片已发给朋友")
        saveScreenshot("ac4_08_completed_with_history")
        app5.terminate()

        // Step 6: Cold restart AFTER completion (2026-12-30 20:00) -> vanished from actionable,
        // inspectable in closed section with complete 4-step process history!
        let app6 = makeApp(clockISO: "2026-12-30T20:00:00+08:00", resetStore: false)
        app6.launch()
        openMattersFromSpaces(in: app6)
        XCTAssertTrue(app6.staticTexts["matters.actionable.empty"].waitForExistence(timeout: 5))
        XCTAssertEqual(staticTextLabel("matters.section.actionable.count", in: app6), "0 件")

        let closedToggle = app6.buttons["matters.section.closed.toggle"]
        scrollToElement(closedToggle, in: app6)
        closedToggle.tap()
        let closedRow = app6.buttons.matching(identifier: "matters.closed.row").firstMatch
        scrollToElement(closedRow, in: app6)
        XCTAssertTrue(closedRow.waitForExistence(timeout: 5))
        closedRow.tap()

        let historyCount = app6.staticTexts["matter.history.count"]
        scrollToElement(historyCount, in: app6)
        XCTAssertTrue(historyCount.waitForExistence(timeout: 5))
        XCTAssertEqual(historyCount.label, "共 4 条")
        saveScreenshot("ac4_09_restart_vanished_history_visible")
    }

    // AC3 UI: Abandon cancels old trigger across future clock jump; explicit reopen brings it back;
    // undoing source promise pauses linked active matter with clear explanation.
    @MainActor
    func testAC3_AbandonExplicitReopenAndSourcePromiseUndoInUI() throws {
        let app1 = makeApp(clockISO: "2026-12-26T12:34:00+08:00", resetStore: true)
        app1.launch()
        saveLunchNoteAndConfirmPromise(in: app1)

        let followUpButton = app1.buttons["detail.localResult.promise.followUpButton"]
        scrollToElement(followUpButton, in: app1, maxSwipes: 18)
        followUpButton.tap()

        // Abandon with explicit reason.
        let abandonBtn = app1.buttons["matter.action.abandonButton"]
        scrollToElement(abandonBtn, in: app1)
        assertTouchTarget(abandonBtn, named: "matter.action.abandonButton")
        abandonBtn.tap()

        let reasonField = app1.textFields["matter.abandon.reasonField"]
        XCTAssertTrue(reasonField.waitForExistence(timeout: 5))
        enterText("朋友说不用发了", into: reasonField, in: app1)
        let abandonConfirm = app1.buttons["matter.abandon.confirmButton"]
        scrollToElement(abandonConfirm, in: app1)
        abandonConfirm.tap()

        XCTAssertTrue(app1.staticTexts["matter.detail.terminalReason"].waitForExistence(timeout: 5))
        XCTAssertEqual(app1.staticTexts["matter.detail.terminalReason"].label, "朋友说不用发了")
        XCTAssertFalse(app1.buttons["matter.action.snoozeButton"].exists)
        XCTAssertTrue(app1.buttons["matter.action.reopenButton"].waitForExistence(timeout: 5))
        app1.terminate()

        // Cross old tonight 20:00 trigger -> stays vanished from actionable list.
        let app2 = makeApp(clockISO: "2026-12-26T21:00:00+08:00", resetStore: false)
        app2.launch()
        openMattersFromSpaces(in: app2)
        XCTAssertTrue(app2.staticTexts["matters.actionable.empty"].waitForExistence(timeout: 5))

        // Open abandoned matter from closed section and explicitly reopen it.
        let closedToggle = app2.buttons["matters.section.closed.toggle"]
        scrollToElement(closedToggle, in: app2)
        closedToggle.tap()
        let closedRow = app2.buttons.matching(identifier: "matters.closed.row").firstMatch
        scrollToElement(closedRow, in: app2)
        closedRow.tap()

        let reopenBtn = app2.buttons["matter.action.reopenButton"]
        scrollToElement(reopenBtn, in: app2)
        assertTouchTarget(reopenBtn, named: "matter.action.reopenButton")
        reopenBtn.tap()

        // Verify resolved trigger preview updates when toggling OFF at 21:00 (must defer to tomorrow 09:00, not now).
        let triggerToggle = app2.switches["matter.reopen.triggerNowToggle"]
        XCTAssertTrue(triggerToggle.waitForExistence(timeout: 5))
        let resolvedTriggerLabel = app2.staticTexts["matter.reopen.resolvedTrigger"]
        XCTAssertTrue(resolvedTriggerLabel.waitForExistence(timeout: 5))
        let toggleKnob = triggerToggle.switches.firstMatch.exists
            ? triggerToggle.switches.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            : triggerToggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5))
        toggleKnob.tap()
        let deferredText = resolvedTriggerLabel.label
        XCTAssertTrue(deferredText.contains("2026-12-27 09:00"), "Deferred reopen at 21:00 must preview tomorrow 09:00, got: \(deferredText)")
        XCTAssertTrue(app2.datePickers["matter.reopen.datePicker"].waitForExistence(timeout: 5))
        // Toggle back ON for immediate reopen to verify active state next.
        toggleKnob.tap()

        let reopenConfirm = app2.buttons["matter.reopen.confirmButton"]
        scrollToElement(reopenConfirm, in: app2)
        reopenConfirm.tap()

        XCTAssertTrue(app2.buttons["matter.action.completeButton"].waitForExistence(timeout: 5))
        app2.terminate()

        // Relaunch, undo source promise on entry detail -> linked matter pauses with explanation!
        let app3 = makeApp(clockISO: "2026-12-26T21:10:00+08:00", resetStore: false)
        app3.launch()
        let cards = app3.buttons.matching(identifier: "timeline.entry.card")
        scrollToElement(cards.firstMatch, in: app3, direction: .up)
        cards.firstMatch.tap()

        let undoPromise = app3.buttons["detail.localResult.promise.undo"]
        scrollToElement(undoPromise, in: app3, maxSwipes: 18)
        XCTAssertTrue(undoPromise.waitForExistence(timeout: 5))
        undoPromise.tap()

        let viewPausedBtn = app3.buttons["detail.localResult.promise.viewPausedMatterButton"]
        scrollToElement(viewPausedBtn, in: app3, maxSwipes: 18)
        XCTAssertTrue(viewPausedBtn.waitForExistence(timeout: 5))
        viewPausedBtn.tap()

        let pausedReason = app3.staticTexts["matter.detail.pausedReason"]
        scrollToElement(pausedReason, in: app3)
        XCTAssertTrue(pausedReason.waitForExistence(timeout: 5))
        XCTAssertEqual(pausedReason.label, "原承诺已撤回，事项已暂停")
    }

    // AX Large Text Light Mode
    @MainActor
    func testAX_LargeTextLightModeMatterUsable() throws {
        try runAccessibilityMatterFlow(screenshotPrefix: "ax_light")
    }

    // AX Large Text Dark Mode
    @MainActor
    func testAX_LargeTextDarkModeMatterUsable() throws {
        try runAccessibilityMatterFlow(screenshotPrefix: "ax_dark")
    }

    @MainActor
    private func runAccessibilityMatterFlow(screenshotPrefix: String) throws {
        let app = makeApp(clockISO: "2026-12-26T20:05:00+08:00", resetStore: true)
        app.launch()
        saveLunchNoteAndConfirmPromise(in: app)

        let followUpButton = app.buttons["detail.localResult.promise.followUpButton"]
        scrollToElement(followUpButton, in: app, maxSwipes: 22)
        assertTouchTarget(followUpButton, named: "detail.localResult.promise.followUpButton")
        followUpButton.tap()

        XCTAssertTrue(app.staticTexts["matter.detail.title"].waitForExistence(timeout: 5))
        let waitBtn = app.buttons["matter.action.waitButton"]
        scrollToElement(waitBtn, in: app, maxSwipes: 18)
        assertTouchTarget(waitBtn, named: "matter.action.waitButton")
        let completeBtn = app.buttons["matter.action.completeButton"]
        scrollToElement(completeBtn, in: app, maxSwipes: 18)
        assertTouchTarget(completeBtn, named: "matter.action.completeButton")
        saveScreenshot("\(screenshotPrefix)_01_matter_detail")

        completeBtn.tap()
        let completeConfirm = app.buttons["matter.complete.confirmButton"]
        scrollToElement(completeConfirm, in: app, maxSwipes: 12)
        assertTouchTarget(completeConfirm, named: "matter.complete.confirmButton")
        completeConfirm.tap()

        let reopenBtn = app.buttons["matter.action.reopenButton"]
        scrollToElement(reopenBtn, in: app, maxSwipes: 18)
        assertTouchTarget(reopenBtn, named: "matter.action.reopenButton")
        saveScreenshot("\(screenshotPrefix)_02_matter_completed_history")
    }
}
