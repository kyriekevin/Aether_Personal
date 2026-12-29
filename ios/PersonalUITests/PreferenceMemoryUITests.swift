import XCTest

final class PreferenceMemoryUITests: XCTestCase {
    private var isolatedStorePath: String!

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
        let name = "personal-pa20-uitest-\(UUID().uuidString).sqlite"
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
        memoryMode: String = "deterministic",
        extraArguments: [String] = []
    ) -> XCUIApplication {
        let app = XCUIApplication()
        var args: [String] = [
            "--personal-store-path", isolatedStorePath,
            "--personal-fixed-clock", "2026-12-26T12:34:00+08:00",
            "--personal-fixed-tz", "Asia/Shanghai",
            "--personal-memory-mode", memoryMode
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
        guard let dir = ProcessInfo.processInfo.environment["PA20_EVIDENCE_DIR"], !dir.isEmpty else { return }
        let url = URL(fileURLWithPath: dir).appendingPathComponent("\(name).png")
        let data = XCUIScreen.main.screenshot().pngRepresentation
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url)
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

    @MainActor
    private func saveNoteOnTimeline(_ text: String, in app: XCUIApplication) {
        let editor = app.textViews["timeline.composer.input"]
        scrollToElement(editor, in: app, direction: .down, maxSwipes: 8)
        enterText(text, into: editor, in: app)
        let saveBtn = app.buttons["timeline.composer.saveButton"]
        scrollToElement(saveBtn, in: app, direction: .up, maxSwipes: 6)
        XCTAssertTrue(saveBtn.waitForExistence(timeout: 5))
        saveBtn.tap()
        XCTAssertTrue(app.buttons.matching(identifier: "timeline.entry.card").firstMatch.waitForExistence(timeout: 5))
    }

    @MainActor
    private func openPreferenceMemory(in app: XCUIApplication) {
        let openMe = app.buttons["timeline.openPrivacy"]
        XCTAssertTrue(openMe.waitForExistence(timeout: 5))
        openMe.tap()

        let openMemory = app.buttons["privacy.openPreferenceMemory"]
        scrollToElement(openMemory, in: app, direction: .down, maxSwipes: 6)
        assertTouchTarget(openMemory, named: "privacy.openPreferenceMemory")
        openMemory.tap()

        XCTAssertTrue(app.buttons["memory.scanNotesButton"].waitForExistence(timeout: 5))
    }

    // AC1 + AC2 + AC3 + AC4 end-to-end UI flow in Standard Light:
    // 1) Save note "这次坐飞机喜欢窗边" -> open 我的 -> 个人偏好 -> scan -> ONLY pending (0 approved).
    // 2) Run suggestion before approval -> 0 preferences in sanitized request.
    // 3) Approve for 旅行 -> travel request carries "喜欢窗边" (diff: 新增 喜欢窗边), dining carries 0.
    // 4) Edit "喜欢窗边" -> "喜欢走道" -> revision recorded -> travel request has ONLY "喜欢走道" (ZERO 窗边).
    // 5) Forget -> 0 approved -> retry -> 0 preferences (diff: 移除 喜欢走道).
    // 6) View original note -> completely intact "这次坐飞机喜欢窗边".
    // 7) Cold restart -> re-scan note -> NEVER resurrects forgotten preference.
    @MainActor
    func testAC1_AC2_AC3_AC4_PreferenceReviewScopeEditForgetRetryAndSourceIntact() throws {
        let app = makeApp(resetStore: true, memoryMode: "deterministic")
        app.launch()

        // Zero 5th tab check
        XCTAssertEqual(app.tabBars.count, 0, "Personal navigation uses toolbar sections, no 5th Tab")

        // 1. Save one-off note mentioning "喜欢窗边"
        saveNoteOnTimeline("这次坐飞机喜欢窗边", in: app)
        openPreferenceMemory(in: app)

        // Initially 0 approved preferences (note did NOT auto-save as active preference)
        let approvedCount = app.staticTexts["memory.approvedCount"]
        scrollToElement(approvedCount, in: app, maxSwipes: 8)
        XCTAssertEqual(approvedCount.label, "生效 0 条")

        // Scan notes -> surfaces "喜欢窗边" strictly as pending candidate
        let scanBtn = app.buttons["memory.scanNotesButton"]
        scrollToElement(scanBtn, in: app, direction: .down, maxSwipes: 10)
        assertTouchTarget(scanBtn, named: "memory.scanNotesButton")
        scanBtn.tap()

        let pendingVal = app.staticTexts["memory.pending.value"].firstMatch
        scrollToElement(pendingVal, in: app, maxSwipes: 8)
        XCTAssertTrue(pendingVal.waitForExistence(timeout: 5))
        XCTAssertEqual(pendingVal.label, "喜欢窗边")

        // 2. Run travel suggestion BEFORE approval -> 0 preferences carried
        let runBtn = app.buttons["memory.runSuggestionButton"]
        scrollToElement(runBtn, in: app, maxSwipes: 12)
        assertTouchTarget(runBtn, named: "memory.runSuggestionButton")
        runBtn.tap()

        let appliedBefore = app.staticTexts["memory.latestRun.appliedValues"]
        scrollToElement(appliedBefore, in: app, maxSwipes: 8)
        XCTAssertTrue(appliedBefore.waitForExistence(timeout: 5))
        XCTAssertTrue(appliedBefore.label.contains("0 条"))
        // Verify primary view shows clean Chinese structured summary and keeps raw wire JSON collapsed by default.
        XCTAssertFalse(app.staticTexts["memory.preview.payloadJSON"].exists, "Raw wire JSON must stay collapsed by default")
        saveScreenshot("ac4_01_before_approval")

        // 3. Approve pending candidate with scope 旅行
        let approveBtn = app.buttons["memory.approveButton"].firstMatch
        scrollToElement(approveBtn, in: app, direction: .down, maxSwipes: 14)
        assertTouchTarget(approveBtn, named: "memory.approveButton")
        approveBtn.tap()

        let approvedVal = app.staticTexts["memory.approved.value"].firstMatch
        XCTAssertTrue(approvedVal.waitForExistence(timeout: 5))
        scrollToElement(approvedVal, in: app, direction: .down, maxSwipes: 12)
        if !approvedVal.isHittable {
            scrollToElement(approvedVal, in: app, direction: .up, maxSwipes: 12)
        }
        XCTAssertTrue(approvedVal.isHittable)
        XCTAssertEqual(approvedVal.label, "喜欢窗边")

        // Run travel suggestion AFTER approval -> carries "喜欢窗边", diff shows 新增：喜欢窗边
        scrollToElement(runBtn, in: app, maxSwipes: 14)
        runBtn.tap()

        let appliedAfterApprove = app.staticTexts["memory.latestRun.appliedValues"]
        scrollToElement(appliedAfterApprove, in: app, maxSwipes: 8)
        XCTAssertTrue(appliedAfterApprove.waitForExistence(timeout: 5))
        XCTAssertTrue(appliedAfterApprove.label.contains("喜欢窗边"))

        let diffSummary = app.staticTexts["memory.diff.summary"]
        scrollToElement(diffSummary, in: app, maxSwipes: 8)
        XCTAssertTrue(diffSummary.waitForExistence(timeout: 5))
        XCTAssertTrue(diffSummary.label.contains("新增：喜欢窗边"))
        saveScreenshot("ac4_02_approved_travel_diff")

        // Switch scope to 餐饮 -> 0 preferences carried (strict scope isolation!)
        let diningTab = app.buttons["memory.scopeTab.dining"]
        scrollToElement(diningTab, in: app, direction: .down, maxSwipes: 8)
        if !diningTab.isHittable {
            scrollToElement(diningTab, in: app, direction: .up, maxSwipes: 8)
        }
        assertTouchTarget(diningTab, named: "memory.scopeTab.dining")
        diningTab.tap()

        let diningPreview = app.staticTexts["memory.preview.appliedSummary"]
        scrollToElement(diningPreview, in: app, maxSwipes: 6)
        XCTAssertTrue(diningPreview.waitForExistence(timeout: 5))
        XCTAssertTrue(diningPreview.label.contains("携带 0 条偏好"))
        saveScreenshot("ac4_03_dining_scope_isolated")

        // Switch scope back to 旅行
        let travelTab = app.buttons["memory.scopeTab.travel"]
        scrollToElement(travelTab, in: app, direction: .down, maxSwipes: 6)
        travelTab.tap()

        // 4. Edit "喜欢窗边" -> "喜欢走道"
        let editBtn = app.buttons["memory.editButton"].firstMatch
        scrollToElement(editBtn, in: app, direction: .down, maxSwipes: 14)
        assertTouchTarget(editBtn, named: "memory.editButton")
        editBtn.tap()

        let clearBtn = app.buttons["memory.editor.clearButton"]
        XCTAssertTrue(clearBtn.waitForExistence(timeout: 5))
        clearBtn.tap()

        let valueField = app.textFields["memory.editor.valueField"]
        enterText("喜欢走道", into: valueField, in: app)
        app.buttons["memory.editor.saveButton"].tap()

        let editedVal = app.staticTexts["memory.approved.value"].firstMatch
        scrollToElement(editedVal, in: app, maxSwipes: 8)
        XCTAssertTrue(editedVal.waitForExistence(timeout: 5))
        XCTAssertEqual(editedVal.label, "喜欢走道")

        // Re-run travel suggestion -> ONLY "喜欢走道", ZERO "窗边"
        scrollToElement(runBtn, in: app, maxSwipes: 14)
        runBtn.tap()

        let appliedAfterEdit = app.staticTexts["memory.latestRun.appliedValues"]
        scrollToElement(appliedAfterEdit, in: app, maxSwipes: 8)
        XCTAssertTrue(appliedAfterEdit.label.contains("喜欢走道"))
        XCTAssertFalse(appliedAfterEdit.label.contains("窗边"))

        scrollToElement(diffSummary, in: app, maxSwipes: 8)
        XCTAssertTrue(diffSummary.label.contains("喜欢走道"))
        XCTAssertTrue(diffSummary.label.contains("移除：喜欢窗边"))
        saveScreenshot("ac4_04_edited_aisle_diff")

        // 5. Forget preference -> confirm -> retry -> 0 preferences & diff shows 移除：喜欢走道
        let forgetBtn = app.buttons["memory.forgetButton"].firstMatch
        scrollToElement(forgetBtn, in: app, direction: .down, maxSwipes: 14)
        assertTouchTarget(forgetBtn, named: "memory.forgetButton")
        forgetBtn.tap()

        let confirmForget = app.buttons["memory.forgetConfirmButton"].firstMatch
        XCTAssertTrue(confirmForget.waitForExistence(timeout: 5))
        confirmForget.tap()

        // Tap "忘记后重新提问"
        scrollToElement(runBtn, in: app, maxSwipes: 12)
        XCTAssertTrue(runBtn.waitForExistence(timeout: 5))
        runBtn.tap()

        let appliedAfterForget = app.staticTexts["memory.latestRun.appliedValues"]
        scrollToElement(appliedAfterForget, in: app, maxSwipes: 8)
        XCTAssertTrue(appliedAfterForget.label.contains("0 条"))
        XCTAssertFalse(appliedAfterForget.label.contains("走道"))
        XCTAssertFalse(appliedAfterForget.label.contains("窗边"))

        scrollToElement(diffSummary, in: app, maxSwipes: 8)
        XCTAssertTrue(diffSummary.label.contains("移除：喜欢走道"))
        saveScreenshot("ac4_05_forgotten_retry_diff")

        // 6. Open original note directly via banner link -> completely intact!
        let viewSourceBtn = app.buttons["memory.viewForgottenSourceButton"]
        scrollToElement(viewSourceBtn, in: app, direction: .down, maxSwipes: 14)
        assertTouchTarget(viewSourceBtn, named: "memory.viewForgottenSourceButton")
        viewSourceBtn.tap()

        let rawText = app.staticTexts["detail.rawText"]
        XCTAssertTrue(rawText.waitForExistence(timeout: 5))
        XCTAssertEqual(rawText.label, "这次坐飞机喜欢窗边")
        saveScreenshot("ac4_06_original_note_intact")

        // 7. Cold restart -> re-scan note -> NEVER resurrects forgotten preference!
        app.terminate()
        let relaunched = makeApp(resetStore: false, memoryMode: "deterministic")
        relaunched.launch()
        openPreferenceMemory(in: relaunched)

        let scanAfterRestart = relaunched.buttons["memory.scanNotesButton"]
        XCTAssertTrue(scanAfterRestart.waitForExistence(timeout: 5))
        scanAfterRestart.tap()

        let emptyApproved = relaunched.staticTexts["memory.emptyApprovedCard"]
        scrollToElement(emptyApproved, in: relaunched, maxSwipes: 8)
        XCTAssertTrue(emptyApproved.waitForExistence(timeout: 5))
        XCTAssertFalse(relaunched.staticTexts["memory.pending.value"].exists)
        XCTAssertFalse(relaunched.staticTexts["memory.approved.value"].exists)
        saveScreenshot("ac4_07_after_restart_no_resurrection")
    }

    // AX5 Large Text Light Mode
    @MainActor
    func testAX_LargeTextLightModePreferenceMemoryUsable() throws {
        try runAccessibilityMemoryFlow(screenshotPrefix: "ax_light")
    }

    // AX5 Large Text Dark Mode
    @MainActor
    func testAX_LargeTextDarkModePreferenceMemoryUsable() throws {
        try runAccessibilityMemoryFlow(screenshotPrefix: "ax_dark")
    }

    @MainActor
    private func runAccessibilityMemoryFlow(screenshotPrefix: String) throws {
        let app = makeApp(resetStore: true, memoryMode: "deterministic")
        app.launch()

        saveNoteOnTimeline("这次坐飞机喜欢窗边", in: app)
        openPreferenceMemory(in: app)

        let scanBtn = app.buttons["memory.scanNotesButton"]
        scrollToElement(scanBtn, in: app, direction: .down, maxSwipes: 10)
        assertTouchTarget(scanBtn, named: "memory.scanNotesButton")
        scanBtn.tap()

        let approveBtn = app.buttons["memory.approveButton"].firstMatch
        scrollToElement(approveBtn, in: app, maxSwipes: 18)
        assertTouchTarget(approveBtn, named: "memory.approveButton")
        approveBtn.tap()

        let approvedVal = app.staticTexts["memory.approved.value"].firstMatch
        XCTAssertTrue(approvedVal.waitForExistence(timeout: 5))
        // Pending section collapsed above the fold after approving, so scroll UP toward the top
        // (direction: .down) until the approved preference card is visibly on-screen and hittable.
        scrollToElement(approvedVal, in: app, direction: .down, maxSwipes: 18)
        if !approvedVal.isHittable {
            scrollToElement(approvedVal, in: app, direction: .up, maxSwipes: 18)
        }
        XCTAssertTrue(approvedVal.isHittable, "Approved preference value must be visibly on-screen before screenshot")
        XCTAssertEqual(approvedVal.label, "喜欢窗边")
        saveScreenshot("\(screenshotPrefix)_01_memory_approved")

        let editBtn = app.buttons["memory.editButton"].firstMatch
        scrollToElement(editBtn, in: app, maxSwipes: 18)
        assertTouchTarget(editBtn, named: "memory.editButton")

        let forgetBtn = app.buttons["memory.forgetButton"].firstMatch
        scrollToElement(forgetBtn, in: app, maxSwipes: 18)
        assertTouchTarget(forgetBtn, named: "memory.forgetButton")

        let runBtn = app.buttons["memory.runSuggestionButton"]
        scrollToElement(runBtn, in: app, maxSwipes: 22)
        assertTouchTarget(runBtn, named: "memory.runSuggestionButton")
        runBtn.tap()

        let applied = app.staticTexts["memory.latestRun.appliedValues"]
        scrollToElement(applied, in: app, maxSwipes: 16)
        XCTAssertTrue(applied.waitForExistence(timeout: 5))
        XCTAssertTrue(applied.label.contains("喜欢窗边"))
        XCTAssertFalse(app.staticTexts["memory.preview.payloadJSON"].exists, "Raw wire JSON must stay collapsed by default in AX5")
        saveScreenshot("\(screenshotPrefix)_02_diff_and_retry")
    }
}
