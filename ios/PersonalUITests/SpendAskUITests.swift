import XCTest

final class SpendAskUITests: XCTestCase {
    private var isolatedStorePath: String!

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
        let name = "personal-pa15-uitest-\(UUID().uuidString).sqlite"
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

    private func fixturePath(named name: String) throws -> String {
        let bundle = Bundle(for: SpendAskUITests.self)
        guard let url = bundle.url(forResource: name, withExtension: "json") else {
            XCTFail("Missing fixture \(name).json in PersonalUITests bundle")
            throw NSError(domain: "SpendAskUITests", code: 1)
        }
        return url.path
    }

    @MainActor
    private func makeApp(
        resetStore: Bool = false,
        importFixture: String? = "pa15-ask-synth",
        askMode: String = "deterministic",
        extraArguments: [String] = []
    ) throws -> XCUIApplication {
        let app = XCUIApplication()
        var args: [String] = [
            "--personal-store-path", isolatedStorePath,
            "--personal-fixed-clock", "2026-12-26T12:34:00+08:00",
            "--personal-fixed-tz", "Asia/Shanghai",
            "--personal-ask-mode", askMode
        ]
        if resetStore {
            args.append("--personal-reset-store")
        }
        if let importFixture {
            args.append(contentsOf: ["--personal-import-package", try fixturePath(named: importFixture)])
        }
        args.append(contentsOf: extraArguments)
        app.launchArguments = args
        return app
    }

    @MainActor
    private func saveScreenshot(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["PA15_EVIDENCE_DIR"], !dir.isEmpty else { return }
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
    private func switchToAskMode(in app: XCUIApplication) {
        let askTab = app.buttons["timeline.composer.mode.ask"]
        scrollToElement(askTab, in: app, direction: .down, maxSwipes: 10)
        assertTouchTarget(askTab, named: "timeline.composer.mode.ask")
        askTab.tap()
        XCTAssertTrue(app.textViews["timeline.ask.input"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func askQuestion(_ text: String, in app: XCUIApplication) {
        let input = app.textViews["timeline.ask.input"]
        scrollToElement(input, in: app, direction: .down, maxSwipes: 12)
        if !input.isHittable {
            scrollToElement(input, in: app, direction: .up, maxSwipes: 6)
        }
        enterText(text, into: input, in: app)
        let submit = app.buttons["timeline.ask.submitButton"]
        scrollToElement(submit, in: app, direction: .up, maxSwipes: 8)
        assertTouchTarget(submit, named: "timeline.ask.submitButton")
        if !submit.isEnabled {
            scrollToElement(input, in: app, direction: .down, maxSwipes: 6)
            enterText(text, into: input, in: app)
            scrollToElement(submit, in: app, direction: .up, maxSwipes: 8)
        }
        XCTAssertTrue(submit.isEnabled)
        submit.tap()
    }

    @MainActor
    private func tapBack(in app: XCUIApplication) {
        let navBar = app.navigationBars.firstMatch
        XCTAssertTrue(navBar.waitForExistence(timeout: 5))
        let back = navBar.buttons.element(boundBy: 0)
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()
    }

    // AC1 + AC2 + AC3 + AC4 (simulator double):
    // 1) Two phrasings ("本周花了多少", "这周一共消费多少") -> ¥50.00 + 2 citations + coverage/gap notice + voucher detail sheet + 0 new captures.
    // 2) Ambiguous phrasing ("最近花了多少") -> clarification card FIRST -> pick "上周" -> ¥90.00 + 1 citation.
    // 3) Empty window ("2026年11月花了多少") -> "暂无已导入流水" (no ¥0.00).
    // 4) Revoke source -> immediate invalidation + zero amounts/titles + cold restart stays invalidated & non-expandable.
    @MainActor
    func testAC1_AC2_AC3_AC4_TwoPhrasingsCitationsAmbiguousEmptyRevocationAndRestart() throws {
        let app = try makeApp(resetStore: true, importFixture: "pa15-ask-synth", askMode: "deterministic")
        app.launch()

        switchToAskMode(in: app)
        saveScreenshot("ac4_01_ask_mode_ready")

        // 1a. First phrasing: "本周花了多少" -> ¥50.00 + 2 citations + missing-day coverage notice
        askQuestion("本周花了多少", in: app)
        let totalCNY = app.staticTexts["spendAsk.card.total.CNY"].firstMatch
        scrollToElement(totalCNY, in: app, maxSwipes: 10)
        XCTAssertTrue(totalCNY.waitForExistence(timeout: 5))
        XCTAssertEqual(totalCNY.label, "¥50.00")

        let countLabel = app.staticTexts["spendAsk.card.citationCount.CNY"].firstMatch
        XCTAssertTrue(countLabel.waitForExistence(timeout: 5))
        XCTAssertEqual(countLabel.label, "纳入 2 条凭证")

        let coverageLabel = app.staticTexts["spendAsk.card.coverage"].firstMatch
        scrollToElement(coverageLabel, in: app, maxSwipes: 8)
        XCTAssertTrue(coverageLabel.label.contains("已导入范围：2026-12-21 至 2026-12-22"))

        let gapNotice = app.staticTexts["spendAsk.card.gapNotice"].firstMatch
        XCTAssertTrue(gapNotice.waitForExistence(timeout: 5))
        XCTAssertTrue(gapNotice.label.contains("缺少 4 天"))
        saveScreenshot("ac4_02_phrasing1_50_coverage")

        // Expand 2 citations -> verify Monday 20 & Tuesday 30, last Sunday 90 NOT cited
        let toggleBtn = app.buttons["spendAsk.card.toggleCitations"].firstMatch
        scrollToElement(toggleBtn, in: app, maxSwipes: 8)
        assertTouchTarget(toggleBtn, named: "spendAsk.card.toggleCitations")
        toggleBtn.tap()

        let monRow = app.buttons["spendAsk.citation.row.exp-mon-20"].firstMatch
        let tueRow = app.buttons["spendAsk.citation.row.exp-tue-30"].firstMatch
        scrollToElement(monRow, in: app, maxSwipes: 8)
        XCTAssertTrue(monRow.waitForExistence(timeout: 5))
        XCTAssertTrue(tueRow.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["spendAsk.citation.row.exp-sun-90"].exists)
        saveScreenshot("ac4_03_citations_expanded")

        // Tap Monday 20 citation -> voucher detail sheet shows full provenance & evidenceRef
        monRow.tap()
        let detailTitle = app.staticTexts["spendAsk.citationDetail.title"]
        XCTAssertTrue(detailTitle.waitForExistence(timeout: 5))
        XCTAssertEqual(detailTitle.label, "周一早餐铺")
        XCTAssertEqual(app.staticTexts["spendAsk.citationDetail.evidenceRef"].label, "kapi:2026-12-21#mon-20")
        saveScreenshot("ac4_04_voucher_detail")
        app.buttons["spendAsk.citationDetail.done"].tap()

        // 1b. Second phrasing: "这周一共消费多少" -> identical ¥50.00 + 2 citations
        askQuestion("这周一共消费多少", in: app)
        let secondTotal = app.staticTexts["spendAsk.card.total.CNY"].firstMatch
        scrollToElement(secondTotal, in: app, maxSwipes: 8)
        XCTAssertTrue(secondTotal.waitForExistence(timeout: 5))
        XCTAssertEqual(secondTotal.label, "¥50.00")
        saveScreenshot("ac4_05_phrasing2_50")

        // Confirm zero timeline capture rows were created
        XCTAssertEqual(app.buttons.matching(identifier: "timeline.entry.card").count, 0)

        // 2. Ambiguous phrasing: "最近花了多少" -> clarification card FIRST before answering
        askQuestion("最近花了多少", in: app)
        let clarifyPrompt = app.staticTexts["timeline.ask.clarification.prompt"]
        scrollToElement(clarifyPrompt, in: app, maxSwipes: 8)
        XCTAssertTrue(clarifyPrompt.waitForExistence(timeout: 5))
        XCTAssertTrue(clarifyPrompt.label.contains("时间范围不明确"))
        saveScreenshot("ac4_06_ambiguous_clarification")

        // Verify everyday Chinese copy inside custom date range sheet, then dismiss back to clarification card
        let customRangeBtn = app.buttons["timeline.ask.clarification.customRange"]
        scrollToElement(customRangeBtn, in: app, maxSwipes: 6)
        assertTouchTarget(customRangeBtn, named: "timeline.ask.clarification.customRange")
        customRangeBtn.tap()
        let customRangeHeader = app.staticTexts["选择当地日期范围（包含起止当天）"]
        XCTAssertTrue(customRangeHeader.waitForExistence(timeout: 5))
        saveScreenshot("ac4_06b_custom_range_sheet")
        app.buttons["spendAsk.customRange.cancel"].tap()

        let lastWeekOption = app.buttons["timeline.ask.clarification.option.last_week"]
        scrollToElement(lastWeekOption, in: app, maxSwipes: 6)
        assertTouchTarget(lastWeekOption, named: "timeline.ask.clarification.option.last_week")
        lastWeekOption.tap()

        let lastWeekTotal = app.staticTexts["spendAsk.card.total.CNY"].firstMatch
        scrollToElement(lastWeekTotal, in: app, maxSwipes: 8)
        XCTAssertTrue(lastWeekTotal.waitForExistence(timeout: 5))
        XCTAssertEqual(lastWeekTotal.label, "¥90.00")

        // 3. Empty window ("2026年11月花了多少") -> "暂无已导入流水", never ¥0.00
        askQuestion("2026年11月花了多少", in: app)
        let emptyTitle = app.staticTexts["spendAsk.card.emptyTitle"].firstMatch
        scrollToElement(emptyTitle, in: app, maxSwipes: 8)
        XCTAssertTrue(emptyTitle.waitForExistence(timeout: 5))
        XCTAssertEqual(emptyTitle.label, "暂无已导入流水")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '¥0.00'")).firstMatch.exists)
        saveScreenshot("ac4_07_empty_window_non_zero")

        // 4. Revoke imported source in Spaces -> Ask cards immediately invalidated with zero leaked amounts/titles
        let openSpaces = app.buttons["timeline.openSpaces"]
        XCTAssertTrue(openSpaces.waitForExistence(timeout: 5))
        openSpaces.tap()

        let revokeBtn = app.buttons["spaces.source.revokeButton"].firstMatch
        scrollToElement(revokeBtn, in: app, maxSwipes: 12)
        XCTAssertTrue(revokeBtn.waitForExistence(timeout: 5))
        revokeBtn.tap()

        let confirmRevoke = app.buttons["spaces.revoke.confirm"].firstMatch
        XCTAssertTrue(confirmRevoke.waitForExistence(timeout: 5))
        confirmRevoke.tap()

        tapBack(in: app)

        // Back on Timeline (still in Ask mode) -> invalidated cards, NO expand button, NO amounts/titles!
        let invalidatedTitle = app.staticTexts["spendAsk.card.invalidatedTitle"].firstMatch
        scrollToElement(invalidatedTitle, in: app, maxSwipes: 10)
        XCTAssertTrue(invalidatedTitle.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["spendAsk.card.toggleCitations"].exists)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '¥50.00'")).firstMatch.exists)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '¥90.00'")).firstMatch.exists)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '周一早餐铺'")).firstMatch.exists)
        saveScreenshot("ac4_08_revoked_invalidated")

        // 5. Cold restart -> invalidated state persists with zero leaked amounts/titles
        app.terminate()
        let relaunched = try makeApp(resetStore: false, importFixture: nil, askMode: "deterministic")
        relaunched.launch()
        switchToAskMode(in: relaunched)
        let restartedInvalidated = relaunched.staticTexts["spendAsk.card.invalidatedTitle"].firstMatch
        scrollToElement(restartedInvalidated, in: relaunched, maxSwipes: 10)
        XCTAssertTrue(restartedInvalidated.waitForExistence(timeout: 5))
        XCTAssertFalse(relaunched.buttons["spendAsk.card.toggleCitations"].exists)
        XCTAssertFalse(relaunched.staticTexts.matching(NSPredicate(format: "label CONTAINS '¥50.00'")).firstMatch.exists)
        saveScreenshot("ac4_09_revoked_after_restart")
    }

    // AX5 Large Text Light Mode
    @MainActor
    func testAX_LargeTextLightModeSpendAskUsable() throws {
        try runAccessibilityAskFlow(screenshotPrefix: "ax_light")
    }

    // AX5 Large Text Dark Mode
    @MainActor
    func testAX_LargeTextDarkModeSpendAskUsable() throws {
        try runAccessibilityAskFlow(screenshotPrefix: "ax_dark")
    }

    @MainActor
    private func runAccessibilityAskFlow(screenshotPrefix: String) throws {
        let app = try makeApp(resetStore: true, importFixture: "pa15-ask-synth", askMode: "deterministic")
        app.launch()

        switchToAskMode(in: app)
        askQuestion("本周花了多少", in: app)

        let totalCNY = app.staticTexts["spendAsk.card.total.CNY"].firstMatch
        scrollToElement(totalCNY, in: app, maxSwipes: 18)
        XCTAssertTrue(totalCNY.waitForExistence(timeout: 5))
        XCTAssertEqual(totalCNY.label, "¥50.00")
        saveScreenshot("\(screenshotPrefix)_01_answer_card")

        let toggleBtn = app.buttons["spendAsk.card.toggleCitations"].firstMatch
        scrollToElement(toggleBtn, in: app, maxSwipes: 18)
        assertTouchTarget(toggleBtn, named: "spendAsk.card.toggleCitations")
        toggleBtn.tap()

        let monRow = app.buttons["spendAsk.citation.row.exp-mon-20"].firstMatch
        scrollToElement(monRow, in: app, maxSwipes: 18)
        assertTouchTarget(monRow, named: "spendAsk.citation.row.exp-mon-20")
        saveScreenshot("\(screenshotPrefix)_02_citations_expanded")
    }
}
