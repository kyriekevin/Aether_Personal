import XCTest

final class PlacesUITests: XCTestCase {
    private var sandboxDir: URL!
    private var storePath: String!
    private var queuePath: String!

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
        let name = "personal-pa14-uitest-\(UUID().uuidString)"
        sandboxDir = FileManager.default.temporaryDirectory.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: sandboxDir, withIntermediateDirectories: true)
        storePath = sandboxDir.appendingPathComponent("personal.sqlite").path
        queuePath = sandboxDir.appendingPathComponent("ShareHandoff", isDirectory: true).path
    }

    override func tearDownWithError() throws {
        if let sandboxDir {
            try? FileManager.default.removeItem(at: sandboxDir)
        }
        try super.tearDownWithError()
    }

    private struct HandoffFixture: Encodable {
        let version: Int = 1
        let requestId: String
        let url: String
        let excerpt: String
        let source: String
        let mode: String
        let existingLinkId: String?
        let createdAtMs: Int64
    }

    private func writeHandoff(
        requestId: String,
        url: String,
        excerpt: String,
        source: String,
        createdAtMs: Int64
    ) throws {
        let inbox = URL(fileURLWithPath: queuePath).appendingPathComponent("inbox", isDirectory: true)
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        let fixture = HandoffFixture(
            requestId: requestId,
            url: url,
            excerpt: excerpt,
            source: source,
            mode: "new",
            existingLinkId: nil,
            createdAtMs: createdAtMs
        )
        let data = try JSONEncoder().encode(fixture)
        try data.write(to: inbox.appendingPathComponent("\(requestId.lowercased()).json"), options: [.atomic])
    }

    @MainActor
    private func makeApp(resetStore: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        var args: [String] = [
            "--personal-store-path", storePath,
            "--personal-share-queue-path", queuePath,
            "--personal-fixed-clock", "2026-12-26T12:34:00+08:00",
            "--personal-fixed-tz", "Asia/Shanghai"
        ]
        if resetStore {
            args.append("--personal-reset-store")
        }
        app.launchArguments = args
        return app
    }

    @MainActor
    private func saveScreenshot(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["PA14_EVIDENCE_DIR"], !dir.isEmpty else { return }
        RunLoop.current.run(until: Date().addingTimeInterval(0.35))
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
    private func openSavedLinks(in app: XCUIApplication) {
        let button = app.buttons["timeline.openSavedLinks"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), "Timeline toolbar must expose the 收藏 entry")
        button.tap()
        XCTAssertTrue(app.navigationBars["收藏"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func tagPlaceOnCurrentSavedLinkDetail(name: String, city: String, in app: XCUIApplication) {
        let nameField = app.textFields["savedLink.place.nameField"]
        scrollToElement(nameField, in: app, maxSwipes: 12)
        enterText(name, into: nameField, in: app)

        let cityField = app.textFields["savedLink.place.cityField"]
        scrollToElement(cityField, in: app, maxSwipes: 8)
        enterText(city, into: cityField, in: app)

        let addButton = app.buttons["savedLink.place.addButton"]
        scrollToElement(addButton, in: app, maxSwipes: 8)
        assertTouchTarget(addButton, named: "savedLink.place.addButton")
        addButton.tap()

        let feedback = app.staticTexts["savedLink.place.feedback"]
        scrollToElement(feedback, in: app, direction: .down, maxSwipes: 6)
        XCTAssertTrue(feedback.waitForExistence(timeout: 5))
        XCTAssertTrue(feedback.label.contains(name) && feedback.label.contains(city))
    }

    @MainActor
    private func waitForPlaceCount(_ app: XCUIApplication, expected: Int, timeout: TimeInterval = 5) {
        let countText = app.staticTexts["places.count"]
        let target = "\(expected) 处"
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if countText.exists && countText.label == target { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTAssertTrue(countText.exists, "places.count must exist")
        XCTAssertEqual(countText.label, target)
    }

    // AC4 full end-to-end flow:
    // 0) Open PlacesScreen on clean archive -> verify & capture empty state.
    // 1) Two saved links -> tag same name "蓝瓶咖啡" in "上海" and "东京".
    // 2) Filter by each city -> 1 distinct row each.
    // 3) Cancel plan on Tokyo -> visited stays 0, SavedLink untouched.
    // 4) Confirm visit on Shanghai (explicit date 2026-12-26) -> cancel button hidden, visited=1,
    //    city/year & city×year stats update + year filter chip works.
    // 5) Inspect excerpt & original URL + mark link unavailable -> excerpt & URL remain readable offline.
    // 6) Cold restart -> both SavedLinks & Places + Stats survive.
    // 7) Delete Tokyo SavedLink via confirmation dialog -> linked Tokyo Place & excerpt remain intact.
    // 8) Undo visit on Shanghai -> stats roll back to 0.
    @MainActor
    func testAC4_SameNameTwoCitiesCancelConfirmStatsExcerptUndoAndColdRestart() throws {
        let shanghaiURL = "https://unreachable.invalid/shanghai/blue-bottle?branch=yutong"
        let shanghaiExcerpt = "上海裕通店：手冲很稳，老洋房靠窗光线很好"
        let tokyoURL = "https://example.local/tokyo/blue-bottle?branch=kiyosumi"
        let tokyoExcerpt = "东京清澄白河一号店：挑高空间很安静"

        try writeHandoff(
            requestId: "14a40000-0000-4000-8000-000000000001",
            url: shanghaiURL,
            excerpt: shanghaiExcerpt,
            source: "上海咖啡指南",
            createdAtMs: 1_798_000_000_000
        )
        try writeHandoff(
            requestId: "14a40000-0000-4000-8000-000000000002",
            url: tokyoURL,
            excerpt: tokyoExcerpt,
            source: "东京咖啡笔记",
            createdAtMs: 1_798_000_010_000
        )

        let app = makeApp(resetStore: true)
        app.launch()
        openSavedLinks(in: app)

        // Step 0: Open PlacesScreen first on clean archive to verify & capture empty state
        let initialOpenPlaces = app.buttons["savedLinks.openPlaces"]
        assertTouchTarget(initialOpenPlaces, named: "savedLinks.openPlaces")
        initialOpenPlaces.tap()
        XCTAssertTrue(app.navigationBars["地点清单"].waitForExistence(timeout: 5))
        let emptyState = app.otherElements["places.emptyState"].exists
            ? app.otherElements["places.emptyState"]
            : app.staticTexts["places.emptyState"]
        XCTAssertTrue(emptyState.waitForExistence(timeout: 5), "Clean archive must show places.emptyState")
        XCTAssertEqual(staticTextLabel("places.stats.total", in: app), "已到访 0 处")
        saveScreenshot("ac4_00_empty_state")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["收藏"].waitForExistence(timeout: 5))

        let linkRows = app.buttons.matching(identifier: "savedLinks.row")
        XCTAssertTrue(linkRows.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(linkRows.count, 2)
        saveScreenshot("ac4_01_saved_links_with_places_entry")

        // First row is newest (东京)
        linkRows.element(boundBy: 0).tap()
        XCTAssertTrue(app.staticTexts["savedLink.url"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["savedLink.url"].label, tokyoURL)
        tagPlaceOnCurrentSavedLinkDetail(name: "蓝瓶咖啡", city: "东京", in: app)
        saveScreenshot("ac4_02_tagged_tokyo_place")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        // Second row is 上海
        XCTAssertTrue(linkRows.element(boundBy: 1).waitForExistence(timeout: 5))
        linkRows.element(boundBy: 1).tap()
        XCTAssertTrue(app.staticTexts["savedLink.url"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["savedLink.url"].label, shanghaiURL)
        tagPlaceOnCurrentSavedLinkDetail(name: "蓝瓶咖啡", city: "上海", in: app)
        app.navigationBars.buttons.element(boundBy: 0).tap()

        // Open 地点清单 from 收藏
        let openPlacesBtn = app.buttons["savedLinks.openPlaces"]
        scrollToElement(openPlacesBtn, in: app, direction: .down, maxSwipes: 6)
        assertTouchTarget(openPlacesBtn, named: "savedLinks.openPlaces")
        openPlacesBtn.tap()
        XCTAssertTrue(app.navigationBars["地点清单"].waitForExistence(timeout: 5))
        waitForPlaceCount(app, expected: 2)
        XCTAssertEqual(staticTextLabel("places.stats.total", in: app), "已到访 0 处")
        saveScreenshot("ac4_03_places_list_two_cities")

        // Filter by 上海 -> 1 place
        let shanghaiChip = app.buttons["places.filter.city.上海"]
        XCTAssertTrue(shanghaiChip.waitForExistence(timeout: 5))
        shanghaiChip.tap()
        XCTAssertTrue(shanghaiChip.isSelected, "Selected city chip must expose .isSelected trait")
        XCTAssertEqual(shanghaiChip.value as? String, "已选")
        waitForPlaceCount(app, expected: 1)
        saveScreenshot("ac4_04_filter_shanghai")

        // Filter by 东京 -> 1 place
        let tokyoChip = app.buttons["places.filter.city.东京"]
        XCTAssertTrue(tokyoChip.waitForExistence(timeout: 5))
        tokyoChip.tap()
        XCTAssertTrue(tokyoChip.isSelected)
        waitForPlaceCount(app, expected: 1)

        // Open 东京 place -> cancel plan -> visited remains 0
        let tokyoRow = app.buttons.matching(identifier: "places.row").firstMatch
        scrollToElement(tokyoRow, in: app, maxSwipes: 8)
        tokyoRow.tap()
        XCTAssertTrue(app.staticTexts["place.detail.name"].waitForExistence(timeout: 5))
        let cancelBtn = app.buttons["place.detail.cancelPlanButton"]
        scrollToElement(cancelBtn, in: app, maxSwipes: 10)
        assertTouchTarget(cancelBtn, named: "place.detail.cancelPlanButton")
        cancelBtn.tap()

        scrollToElement(app.staticTexts["place.detail.status"], in: app, direction: .down, maxSwipes: 8)
        XCTAssertEqual(staticTextLabel("place.detail.status", in: app), "已取消")
        saveScreenshot("ac4_05_tokyo_canceled")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        // Reset filter to all cities -> visited count is still 0
        let allCitiesChip = app.buttons["places.filter.city.all"]
        scrollToElement(allCitiesChip, in: app, direction: .down, maxSwipes: 8)
        allCitiesChip.tap()
        XCTAssertEqual(staticTextLabel("places.stats.total", in: app), "已到访 0 处")

        // Filter by 上海 -> open detail -> confirm visited + mark broken link -> verify offline excerpt
        shanghaiChip.tap()
        waitForPlaceCount(app, expected: 1)
        let shanghaiRow = app.buttons.matching(identifier: "places.row").firstMatch
        scrollToElement(shanghaiRow, in: app, maxSwipes: 8)
        shanghaiRow.tap()

        let confirmBtn = app.buttons["place.detail.confirmVisitedButton"]
        scrollToElement(confirmBtn, in: app, maxSwipes: 10)
        assertTouchTarget(confirmBtn, named: "place.detail.confirmVisitedButton")
        confirmBtn.tap()

        scrollToElement(app.staticTexts["place.detail.firstVisitedDay"], in: app, direction: .down, maxSwipes: 8)
        XCTAssertEqual(staticTextLabel("place.detail.status", in: app), "已到访")
        XCTAssertEqual(staticTextLabel("place.detail.firstVisitedDay", in: app), "首次到访：2026-12-26")
        XCTAssertFalse(
            app.buttons["place.detail.cancelPlanButton"].exists,
            "Visited place must show 撤销到访 rather than 取消计划"
        )

        // Mark original link unavailable -> excerpt & original URL stay fully readable offline
        let markUnavailableBtn = app.buttons["place.detail.toggleLinkUnavailableButton"]
        scrollToElement(markUnavailableBtn, in: app, maxSwipes: 12)
        assertTouchTarget(markUnavailableBtn, named: "place.detail.toggleLinkUnavailableButton")
        markUnavailableBtn.tap()

        let unavailableNotice = app.staticTexts["place.detail.linkUnavailableNotice"]
        scrollToElement(unavailableNotice, in: app, direction: .down, maxSwipes: 6)
        XCTAssertTrue(unavailableNotice.waitForExistence(timeout: 5))
        XCTAssertEqual(staticTextLabel("place.detail.excerpt", in: app), shanghaiExcerpt)
        XCTAssertEqual(staticTextLabel("place.detail.sourceUrl", in: app), shanghaiURL)
        let openLinkBtn = app.buttons["place.detail.openLinkButton"]
        scrollToElement(openLinkBtn, in: app, maxSwipes: 6)
        assertTouchTarget(openLinkBtn, named: "place.detail.openLinkButton")
        saveScreenshot("ac4_06_shanghai_visited_broken_link_excerpt")

        // Go back to PlacesScreen -> verify city, year, and city×year stats updated + year filter works
        app.navigationBars.buttons.element(boundBy: 0).tap()
        scrollToElement(allCitiesChip, in: app, direction: .down, maxSwipes: 8)
        allCitiesChip.tap()
        XCTAssertEqual(staticTextLabel("places.stats.total", in: app), "已到访 1 处")
        XCTAssertEqual(staticTextLabel("places.stats.byCity", in: app), "按城市：上海 1 处")
        XCTAssertEqual(staticTextLabel("places.stats.byYear", in: app), "按年份：2026年 1 处")
        XCTAssertEqual(staticTextLabel("places.stats.byCityAndYear", in: app), "按城市×年份：2026年 · 上海 1 处")

        let year2026Chip = app.buttons["places.filter.year.2026"]
        XCTAssertTrue(year2026Chip.waitForExistence(timeout: 5))
        year2026Chip.tap()
        XCTAssertTrue(year2026Chip.isSelected)
        waitForPlaceCount(app, expected: 1)
        app.buttons["places.filter.year.all"].tap()
        waitForPlaceCount(app, expected: 2)
        saveScreenshot("ac4_07_stats_after_confirm")

        // Cold restart: verify SavedLinks (both intact) and Places + Stats survive
        app.terminate()
        let relaunched = makeApp(resetStore: false)
        relaunched.launch()
        openSavedLinks(in: relaunched)
        let relaunchedLinks = relaunched.buttons.matching(identifier: "savedLinks.row")
        XCTAssertEqual(relaunchedLinks.count, 2, "Canceling a place plan must never delete its saved link")

        // Delete 东京 saved link via confirmation dialog -> verify linked 东京 Place & excerpt survive!
        relaunchedLinks.element(boundBy: 0).tap()
        XCTAssertTrue(relaunched.staticTexts["savedLink.url"].waitForExistence(timeout: 5))
        XCTAssertEqual(relaunched.staticTexts["savedLink.url"].label, tokyoURL)
        let deleteLinkBtn = relaunched.buttons["savedLink.deleteButton"]
        scrollToElement(deleteLinkBtn, in: relaunched, maxSwipes: 14)
        assertTouchTarget(deleteLinkBtn, named: "savedLink.deleteButton")
        deleteLinkBtn.tap()

        let confirmDeleteBtn = relaunched.buttons["savedLink.confirmDeleteButton"].firstMatch
        XCTAssertTrue(confirmDeleteBtn.waitForExistence(timeout: 5), "Confirmation dialog must appear before deleting link")
        let independenceNotice = relaunched.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", "删除收藏后，已关联的地点与到访记录仍会保留，用户摘录不会丢失")
        ).firstMatch
        XCTAssertTrue(
            independenceNotice.exists,
            "Confirmation dialog must clearly state place & excerpt independence"
        )
        confirmDeleteBtn.tap()

        XCTAssertTrue(relaunched.navigationBars["收藏"].waitForExistence(timeout: 5))
        XCTAssertEqual(relaunched.buttons.matching(identifier: "savedLinks.row").count, 1)

        // Open PlacesScreen -> both places still exist; 东京 place keeps excerpt & URL offline
        let relaunchedOpenPlaces = relaunched.buttons["savedLinks.openPlaces"]
        scrollToElement(relaunchedOpenPlaces, in: relaunched, direction: .down, maxSwipes: 6)
        XCTAssertTrue(relaunchedOpenPlaces.waitForExistence(timeout: 5))
        relaunchedOpenPlaces.tap()
        XCTAssertTrue(relaunched.navigationBars["地点清单"].waitForExistence(timeout: 5))
        waitForPlaceCount(relaunched, expected: 2)
        XCTAssertEqual(staticTextLabel("places.stats.total", in: relaunched), "已到访 1 处")
        XCTAssertEqual(staticTextLabel("places.stats.byCity", in: relaunched), "按城市：上海 1 处")
        XCTAssertEqual(staticTextLabel("places.stats.byYear", in: relaunched), "按年份：2026年 1 处")

        relaunched.buttons["places.filter.city.东京"].tap()
        waitForPlaceCount(relaunched, expected: 1)
        let relaunchedTokyoRow = relaunched.buttons.matching(identifier: "places.row").firstMatch
        scrollToElement(relaunchedTokyoRow, in: relaunched, maxSwipes: 8)
        relaunchedTokyoRow.tap()
        let deletedLinkNotice = relaunched.staticTexts["place.detail.linkUnavailableNotice"]
        scrollToElement(deletedLinkNotice, in: relaunched, maxSwipes: 12)
        XCTAssertTrue(deletedLinkNotice.waitForExistence(timeout: 5))
        XCTAssertEqual(staticTextLabel("place.detail.excerpt", in: relaunched), tokyoExcerpt)
        XCTAssertEqual(staticTextLabel("place.detail.sourceUrl", in: relaunched), tokyoURL)
        saveScreenshot("ac4_08_deleted_link_place_survives")
        relaunched.navigationBars.buttons.element(boundBy: 0).tap()

        // Open 上海 place -> undo visit -> stats roll back to 0!
        let relaunchedShanghaiChip = relaunched.buttons["places.filter.city.上海"]
        scrollToElement(relaunchedShanghaiChip, in: relaunched, direction: .down, maxSwipes: 8)
        relaunchedShanghaiChip.tap()
        waitForPlaceCount(relaunched, expected: 1)
        let relaunchedShanghaiRow = relaunched.buttons.matching(identifier: "places.row").firstMatch
        scrollToElement(relaunchedShanghaiRow, in: relaunched, maxSwipes: 8)
        relaunchedShanghaiRow.tap()
        XCTAssertTrue(relaunched.staticTexts["place.detail.firstVisitedDay"].waitForExistence(timeout: 5))
        XCTAssertEqual(staticTextLabel("place.detail.firstVisitedDay", in: relaunched), "首次到访：2026-12-26")

        let undoBtn = relaunched.buttons["place.detail.undoVisitButton"]
        scrollToElement(undoBtn, in: relaunched, maxSwipes: 10)
        assertTouchTarget(undoBtn, named: "place.detail.undoVisitButton")
        undoBtn.tap()

        relaunched.navigationBars.buttons.element(boundBy: 0).tap()
        let relaunchedAllCities = relaunched.buttons["places.filter.city.all"]
        scrollToElement(relaunchedAllCities, in: relaunched, direction: .down, maxSwipes: 8)
        relaunchedAllCities.tap()
        XCTAssertEqual(staticTextLabel("places.stats.total", in: relaunched), "已到访 0 处")
        XCTAssertEqual(staticTextLabel("places.stats.byCity", in: relaunched), "按城市：暂无已到访记录")
        XCTAssertEqual(staticTextLabel("places.stats.byYear", in: relaunched), "按年份：暂无已到访记录")
        saveScreenshot("ac4_09_stats_rolled_back_after_undo")
    }

    // AX Large Text Light Mode
    @MainActor
    func testAX_LargeTextLightModePlacesUsable() throws {
        try runAccessibilityPlacesFlow(screenshotPrefix: "ax_light")
    }

    // AX Large Text Dark Mode
    @MainActor
    func testAX_LargeTextDarkModePlacesUsable() throws {
        try runAccessibilityPlacesFlow(screenshotPrefix: "ax_dark")
    }

    @MainActor
    private func runAccessibilityPlacesFlow(screenshotPrefix: String) throws {
        try writeHandoff(
            requestId: "14a50000-0000-4000-8000-000000000001",
            url: "https://example.local/shanghai/blue-bottle",
            excerpt: "无障碍大字检查：上海裕通店手冲摘录",
            source: "咖啡笔记",
            createdAtMs: 1_798_000_000_000
        )

        let app = makeApp(resetStore: true)
        app.launch()
        openSavedLinks(in: app)

        let linkRow = app.buttons.matching(identifier: "savedLinks.row").firstMatch
        scrollToElement(linkRow, in: app, maxSwipes: 14)
        assertTouchTarget(linkRow, named: "savedLinks.row")
        linkRow.tap()

        tagPlaceOnCurrentSavedLinkDetail(name: "蓝瓶咖啡", city: "上海", in: app)
        app.navigationBars.buttons.element(boundBy: 0).tap()

        let openPlaces = app.buttons["savedLinks.openPlaces"]
        scrollToElement(openPlaces, in: app, direction: .down, maxSwipes: 10)
        if !openPlaces.isHittable {
            scrollToElement(openPlaces, in: app, direction: .up, maxSwipes: 10)
        }
        assertTouchTarget(openPlaces, named: "savedLinks.openPlaces")
        openPlaces.tap()

        XCTAssertTrue(app.navigationBars["地点清单"].waitForExistence(timeout: 5))
        let shanghaiChip = app.buttons["places.filter.city.上海"]
        scrollToElement(shanghaiChip, in: app, maxSwipes: 14)
        assertTouchTarget(shanghaiChip, named: "places.filter.city.上海")
        shanghaiChip.tap()
        XCTAssertTrue(shanghaiChip.isSelected)
        saveScreenshot("\(screenshotPrefix)_01_places_list")

        let placeRow = app.buttons.matching(identifier: "places.row").firstMatch
        scrollToElement(placeRow, in: app, maxSwipes: 16)
        assertTouchTarget(placeRow, named: "places.row")
        placeRow.tap()

        let confirmBtn = app.buttons["place.detail.confirmVisitedButton"]
        scrollToElement(confirmBtn, in: app, maxSwipes: 16)
        assertTouchTarget(confirmBtn, named: "place.detail.confirmVisitedButton")
        confirmBtn.tap()
        saveScreenshot("\(screenshotPrefix)_02_place_detail_visited")
    }
}
