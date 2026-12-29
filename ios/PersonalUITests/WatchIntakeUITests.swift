import XCTest

final class WatchIntakeUITests: XCTestCase {
    private var isolatedStorePath: String!

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
        let name = "personal-pa25-uitest-\(UUID().uuidString).sqlite"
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
        guard let dir = ProcessInfo.processInfo.environment["PA25_EVIDENCE_DIR"], !dir.isEmpty else { return }
        let url = URL(fileURLWithPath: dir).appendingPathComponent("\(name).png")
        let data = XCUIScreen.main.screenshot().pngRepresentation
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url)
    }

    @MainActor
    private func assertNotClippedHorizontally(_ element: XCUIElement, named name: String, in app: XCUIApplication) {
        let windowFrame = app.windows.firstMatch.frame
        XCTAssertTrue(element.exists, "\(name) must exist")
        XCTAssertGreaterThanOrEqual(element.frame.minX, windowFrame.minX - 1, "\(name) clipped on leading edge")
        XCTAssertLessThanOrEqual(element.frame.maxX, windowFrame.maxX + 1, "\(name) clipped on trailing edge")
    }

    @MainActor
    private func scrollWatchCardIntoFullView(in app: XCUIApplication) {
        let windowFrame = app.windows.firstMatch.frame
        let watchCard = app.otherElements["privacy.watchCard"]
        let watchLastStatus = app.staticTexts["privacy.watch.lastStatus"]
        for _ in 0..<6 {
            let statusVisible = watchLastStatus.exists
                && watchLastStatus.frame.minY >= windowFrame.minY + 40
                && watchLastStatus.frame.maxY <= windowFrame.maxY - 24
            let cardTopVisible = !watchCard.exists || watchCard.frame.minY >= windowFrame.minY + 20
            if statusVisible && cardTopVisible {
                return
            }
            // Gentle scroll so the full Apple Watch card sits cleanly inside the AX5 viewport.
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.28))
            start.press(forDuration: 0.05, thenDragTo: end)
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
    }

    /// AC2 + AC4 iPhone intake check: duplicate delivery of the same Watch operationId produces
    /// EXACTLY 1 cup on iPhone (labelled "来自手表") and surfaces cleanly in Quick Coffee & "我的".
    @MainActor
    func testAC2_WatchDuplicateDeliveryShowsSingleCupAndWatchOriginInQuickCoffeeAndPrivacy() throws {
        let opId = "11111111-2222-4333-8444-555555555555"
        let app = makeApp(
            resetStore: true,
            extraArguments: [
                "--personal-watch-pairing-epoch", "pa25-ui-epoch",
                "--personal-watch-demo-receive-op", opId,
                "--personal-watch-demo-receive-duplicate"
            ]
        )
        app.launch()
        XCTAssertTrue(app.staticTexts["时光"].waitForExistence(timeout: 10))

        let todayCount = app.staticTexts["timeline.quickCoffee.todayCount"]
        scrollToElement(todayCount, in: app, maxSwipes: 8)
        XCTAssertTrue(todayCount.waitForExistence(timeout: 5))
        XCTAssertEqual(todayCount.label, "今天 1 杯")

        let detailToggle = app.buttons["timeline.quickCoffee.detailToggle"]
        scrollToElement(detailToggle, in: app, maxSwipes: 6)
        detailToggle.tap()

        let items = app.staticTexts.matching(identifier: "timeline.quickCoffee.detailItem")
        XCTAssertEqual(items.count, 1, "Duplicate Watch delivery must yield exactly 1 detail item on iPhone")
        let firstItem = items.element(boundBy: 0)
        scrollToElement(firstItem, in: app, maxSwipes: 4)
        XCTAssertEqual(firstItem.label, "来自手表 12:34 · 1 杯 · 剂量 未知")
        saveScreenshot("pa25_iphone_quickcoffee_watch_cup")

        // Open "我的" (no 5th Tab!) and verify Apple Watch shortcut card with everyday Chinese copy.
        let openPrivacy = app.buttons["timeline.openPrivacy"]
        XCTAssertTrue(openPrivacy.waitForExistence(timeout: 5))
        openPrivacy.tap()

        let watchSummary = app.staticTexts["privacy.watch.summary"]
        XCTAssertTrue(watchSummary.waitForExistence(timeout: 5))
        XCTAssertTrue(watchSummary.label.contains("已从手表收到 1 杯"))

        let watchLastStatus = app.staticTexts["privacy.watch.lastStatus"]
        XCTAssertTrue(watchLastStatus.waitForExistence(timeout: 5))
        XCTAssertTrue(watchLastStatus.label.contains("已确认来自手表的同一杯记录，未重复计入"))
        saveScreenshot("pa25_iphone_privacy_watch_card")
    }

    @MainActor
    func testAX_LargeTextLightModeWatchIntakeUsable() throws {
        try verifyAXWatchIntake(screenshotPrefix: "pa25_ax5_light")
    }

    @MainActor
    func testAX_LargeTextDarkModeWatchIntakeUsable() throws {
        try verifyAXWatchIntake(screenshotPrefix: "pa25_ax5_dark")
    }

    @MainActor
    private func verifyAXWatchIntake(screenshotPrefix: String) throws {
        let opId = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee"
        let app = makeApp(
            resetStore: true,
            extraArguments: [
                "--personal-watch-pairing-epoch", "pa25-ax-epoch",
                "--personal-watch-demo-receive-op", opId,
                "--personal-watch-demo-receive-duplicate"
            ]
        )
        app.launch()
        XCTAssertTrue(app.staticTexts["时光"].waitForExistence(timeout: 10))

        let todayCount = app.staticTexts["timeline.quickCoffee.todayCount"]
        scrollToElement(todayCount, in: app, maxSwipes: 10)
        XCTAssertTrue(todayCount.waitForExistence(timeout: 5))
        XCTAssertEqual(todayCount.label, "今天 1 杯")
        assertNotClippedHorizontally(todayCount, named: "todayCount", in: app)

        let tapButton = app.buttons["timeline.quickCoffee.tapButton"]
        scrollToElement(tapButton, in: app, maxSwipes: 6)
        XCTAssertGreaterThanOrEqual(tapButton.frame.height, 44.0)
        assertNotClippedHorizontally(tapButton, named: "tapButton", in: app)
        saveScreenshot("\(screenshotPrefix)_quickcoffee")

        let openPrivacy = app.buttons["timeline.openPrivacy"].firstMatch
        XCTAssertTrue(openPrivacy.waitForExistence(timeout: 5))
        XCTAssertTrue(openPrivacy.isHittable, "Timeline toolbar 我的 entry must be hittable")
        openPrivacy.tap()

        let watchSummary = app.staticTexts["privacy.watch.summary"]
        XCTAssertTrue(watchSummary.waitForExistence(timeout: 5))
        scrollWatchCardIntoFullView(in: app)
        XCTAssertTrue(watchSummary.label.contains("已从手表收到 1 杯"))
        assertNotClippedHorizontally(watchSummary, named: "watchSummary", in: app)

        let watchConn = app.staticTexts["privacy.watch.connection"]
        XCTAssertTrue(watchConn.waitForExistence(timeout: 5))
        assertNotClippedHorizontally(watchConn, named: "watchConnection", in: app)

        let watchLastStatus = app.staticTexts["privacy.watch.lastStatus"]
        XCTAssertTrue(watchLastStatus.waitForExistence(timeout: 5))
        XCTAssertTrue(watchLastStatus.label.contains("已确认来自手表的同一杯记录，未重复计入"))
        assertNotClippedHorizontally(watchLastStatus, named: "watchLastStatus", in: app)
        saveScreenshot("\(screenshotPrefix)_privacy")
    }
}
