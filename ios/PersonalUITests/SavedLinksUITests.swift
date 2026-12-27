import XCTest

final class SavedLinksUITests: XCTestCase {
    private var sandboxDir: URL!
    private var storePath: String!
    private var queuePath: String!

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
        let name = "personal-pa12-uitest-\(UUID().uuidString)"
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

    // Synthetic share-sheet handoff files placed in the queue, equivalent to what the Personal
    // share extension writes into the App Group container before the main app launches.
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
        mode: String = "new",
        existingLinkId: String? = nil,
        createdAtMs: Int64 = 1_798_000_000_000
    ) throws {
        let inbox = URL(fileURLWithPath: queuePath).appendingPathComponent("inbox", isDirectory: true)
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        let fixture = HandoffFixture(
            requestId: requestId,
            url: url,
            excerpt: excerpt,
            source: source,
            mode: mode,
            existingLinkId: existingLinkId,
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
    private func openSavedLinks(in app: XCUIApplication) {
        let button = app.buttons["timeline.openSavedLinks"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), "Timeline toolbar must expose the 收藏 entry")
        button.tap()
        XCTAssertTrue(app.navigationBars["收藏"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func enterSearch(_ text: String, into field: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        // Clear any prior query via the field's clear button before entering the next one.
        let clearButton = app.buttons["savedLinks.searchClear"].firstMatch
        if clearButton.exists {
            clearButton.tap()
        }
        field.tap()
        UIPasteboard.general.string = text
        field.press(forDuration: 0.8)
        let pasteItem = app.menuItems["Paste"].firstMatch
        let pasteZh = app.menuItems["粘贴"].firstMatch
        if pasteItem.waitForExistence(timeout: 2) {
            pasteItem.tap()
        } else if pasteZh.waitForExistence(timeout: 2) {
            pasteZh.tap()
        } else {
            field.typeText(text)
        }
    }

    @MainActor
    private func waitForRows(_ app: XCUIApplication, count: Int, timeout: TimeInterval = 5) {
        let rows = app.buttons.matching(identifier: "savedLinks.row")
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if rows.count == count { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTAssertEqual(rows.count, count)
    }

    // AC1: a handoff saved while the main app was not running is imported on launch; the excerpt
    // is searchable offline, detail shows the original URL and missing-body marker, and the entry
    // survives killing and relaunching the app.
    @MainActor
    func testAC1_ImportedShareSearchByExcerptOfflineDetailHasOriginalLinkAndSurvivesRestart() throws {
        let url = "https://example.local/saved-page?id=42&ref=share#section-2"
        let excerpt = "离线摘录：地铁上读到的合成笔记"
        try writeHandoff(
            requestId: "c1c1c1c1-0000-4000-8000-000000000001",
            url: url,
            excerpt: excerpt,
            source: "合成研究站"
        )

        let app = makeApp(resetStore: true)
        app.launch()
        openSavedLinks(in: app)

        let rows = app.buttons.matching(identifier: "savedLinks.row")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(rows.count, 1)
        XCTAssertTrue(rows.firstMatch.label.contains("离线摘录") || rows.firstMatch.label.contains("合成研究站"))

        let searchField = app.textFields["savedLinks.searchField"]
        enterSearch("地铁上读到", into: searchField, in: app)
        waitForRows(app, count: 1)
        XCTAssertTrue(rows.firstMatch.label.contains("地铁上读到") || app.staticTexts["savedLinks.row.excerpt"].firstMatch.label.contains("地铁上读到"))

        // Search by URL query fragment and by source also find the single entry.
        enterSearch("id=42", into: searchField, in: app)
        waitForRows(app, count: 1)
        enterSearch("合成研究站", into: searchField, in: app)
        waitForRows(app, count: 1)

        // Non-matching query shows an explicit empty result, never a fake entry.
        enterSearch("不存在的词", into: searchField, in: app)
        waitForRows(app, count: 0)
        XCTAssertTrue(app.staticTexts["savedLinks.noResults"].waitForExistence(timeout: 5))

        // Search again by excerpt and open detail.
        enterSearch("地铁上读到", into: searchField, in: app)
        waitForRows(app, count: 1)
        rows.firstMatch.tap()

        let urlText = app.staticTexts["savedLink.url"]
        XCTAssertTrue(urlText.waitForExistence(timeout: 5))
        XCTAssertEqual(urlText.label, url, "Detail must keep the original URL including query and fragment")
        XCTAssertEqual(app.staticTexts["savedLink.source"].label, "合成研究站")
        XCTAssertEqual(app.staticTexts["savedLink.excerpt"].label, excerpt)
        XCTAssertEqual(app.staticTexts["savedLink.bodyNotice"].label, "正文未取得，仅保留原链接")
        XCTAssertTrue(app.staticTexts["savedLink.receipt"].label.contains("已存本机"))
        let openOriginal = app.buttons["savedLink.openOriginal"]
        XCTAssertTrue(openOriginal.exists, "Detail must offer opening the original link")
        XCTAssertTrue(openOriginal.isEnabled)

        // Kill and cold relaunch with the same store; queue is already drained.
        app.terminate()
        let relaunched = makeApp(resetStore: false)
        relaunched.launch()
        openSavedLinks(in: relaunched)
        waitForRows(relaunched, count: 1)
        let relaunchedSearch = relaunched.textFields["savedLinks.searchField"]
        enterSearch("地铁上读到", into: relaunchedSearch, in: relaunched)
        waitForRows(relaunched, count: 1)
        relaunched.buttons.matching(identifier: "savedLinks.row").firstMatch.tap()
        XCTAssertTrue(relaunched.staticTexts["savedLink.url"].waitForExistence(timeout: 5))
        XCTAssertEqual(relaunched.staticTexts["savedLink.url"].label, url)
        XCTAssertEqual(relaunched.staticTexts["savedLink.excerpt"].label, excerpt)
        XCTAssertEqual(relaunched.staticTexts["savedLink.bodyNotice"].label, "正文未取得，仅保留原链接")
    }

    // AC2: append versus independent re-share choices stay as chosen, different query parameters
    // are not auto-merged, and replaying an imported handoff stays the same entries.
    @MainActor
    func testAC2_ReshareChoicesReplayAndDifferentQueryParamsThroughMainApp() throws {
        let urlOne = "https://example.local/essay?id=1&ref=a#top"
        let urlTwo = "https://example.local/essay?id=2&ref=a#top"
        let firstRequestId = "c2c2c2c2-0000-4000-8000-000000000001"
        try writeHandoff(
            requestId: firstRequestId,
            url: urlOne,
            excerpt: "第一次摘录：开头的观点",
            source: "合成专栏",
            createdAtMs: 1_798_000_000_000
        )
        try writeHandoff(
            requestId: "c2c2c2c2-0000-4000-8000-000000000002",
            url: urlOne,
            excerpt: "第二次摘录：新的重点",
            source: "合成专栏",
            mode: "append_existing",
            createdAtMs: 1_798_000_010_000
        )
        try writeHandoff(
            requestId: "c2c2c2c2-0000-4000-8000-000000000003",
            url: urlOne,
            excerpt: "第三次摘录：独立保存",
            source: "合成专栏",
            mode: "save_independent",
            createdAtMs: 1_798_000_020_000
        )
        try writeHandoff(
            requestId: "c2c2c2c2-0000-4000-8000-000000000004",
            url: urlTwo,
            excerpt: "查询参数不同的摘录",
            source: "合成专栏",
            createdAtMs: 1_798_000_030_000
        )

        let app = makeApp(resetStore: true)
        app.launch()
        openSavedLinks(in: app)
        waitForRows(app, count: 3)
        XCTAssertFalse(app.staticTexts["savedLinks.noResults"].exists)

        // Appended excerpt lives on the first entry with the original excerpt kept.
        let searchField = app.textFields["savedLinks.searchField"]
        enterSearch("新的重点", into: searchField, in: app)
        waitForRows(app, count: 1)
        app.buttons.matching(identifier: "savedLinks.row").firstMatch.tap()
        XCTAssertTrue(app.staticTexts["savedLink.excerpt"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["savedLink.excerpt"].label.contains("第一次摘录：开头的观点"))
        XCTAssertTrue(app.staticTexts["savedLink.excerpt"].label.contains("第二次摘录：新的重点"))
        XCTAssertEqual(app.staticTexts["savedLink.url"].label, urlOne)
        app.navigationBars.buttons.element(boundBy: 0).tap()

        // Independently saved excerpt is its own entry with the same exact URL.
        enterSearch("独立保存", into: searchField, in: app)
        waitForRows(app, count: 1)
        app.buttons.matching(identifier: "savedLinks.row").firstMatch.tap()
        XCTAssertTrue(app.staticTexts["savedLink.excerpt"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["savedLink.excerpt"].label, "第三次摘录：独立保存")
        XCTAssertEqual(app.staticTexts["savedLink.url"].label, urlOne)
        app.navigationBars.buttons.element(boundBy: 0).tap()

        // Different query parameters stay a separate entry with the exact query preserved.
        enterSearch("id=2", into: searchField, in: app)
        waitForRows(app, count: 1)
        app.buttons.matching(identifier: "savedLinks.row").firstMatch.tap()
        XCTAssertTrue(app.staticTexts["savedLink.url"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["savedLink.url"].label, urlTwo)
        XCTAssertEqual(app.staticTexts["savedLink.excerpt"].label, "查询参数不同的摘录")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        // Replay: the first handoff file reappears (crash before cleanup) and the app relaunches.
        app.terminate()
        try writeHandoff(
            requestId: firstRequestId,
            url: urlOne,
            excerpt: "第一次摘录：开头的观点",
            source: "合成专栏",
            createdAtMs: 1_798_000_000_000
        )
        let relaunched = makeApp(resetStore: false)
        relaunched.launch()
        openSavedLinks(in: relaunched)
        waitForRows(relaunched, count: 3)
        let relaunchedSearch = relaunched.textFields["savedLinks.searchField"]
        enterSearch("新的重点", into: relaunchedSearch, in: relaunched)
        waitForRows(relaunched, count: 1)
        relaunched.buttons.matching(identifier: "savedLinks.row").firstMatch.tap()
        XCTAssertTrue(relaunched.staticTexts["savedLink.excerpt"].waitForExistence(timeout: 5))
        let excerptLabel = relaunched.staticTexts["savedLink.excerpt"].label
        XCTAssertEqual(excerptLabel.components(separatedBy: "第一次摘录：开头的观点").count - 1, 1, "Replay must not duplicate the excerpt")
        XCTAssertEqual(excerptLabel.components(separatedBy: "第二次摘录：新的重点").count - 1, 1)
    }

    // AC3: URL-only share stores no generated summary and marks the missing body; a script-scheme
    // handoff injected into the queue is ignored with no entry.
    @MainActor
    func testAC3_URLOnlyShareHasNoGeneratedSummaryAndScriptSchemeIsIgnored() throws {
        let url = "http://127.0.0.1:8765/synthetic/only-link?page=3&ref=share"
        try writeHandoff(
            requestId: "c3c3c3c3-0000-4000-8000-000000000001",
            url: url,
            excerpt: "",
            source: "仅链接站点",
            createdAtMs: 1_798_000_000_000
        )
        try writeHandoff(
            requestId: "c3c3c3c3-0000-4000-8000-000000000002",
            url: "javascript:alert(1)",
            excerpt: "脚本摘录不应出现",
            source: "注入站点",
            createdAtMs: 1_798_000_010_000
        )

        let app = makeApp(resetStore: true)
        app.launch()
        openSavedLinks(in: app)
        waitForRows(app, count: 1)
        XCTAssertTrue(app.staticTexts["savedLinks.row.excerpt"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["savedLinks.row.excerpt"].firstMatch.label, "未提供摘录")

        app.buttons.matching(identifier: "savedLinks.row").firstMatch.tap()
        XCTAssertTrue(app.staticTexts["savedLink.url"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["savedLink.url"].label, url)
        XCTAssertEqual(app.staticTexts["savedLink.excerpt"].label, "未提供摘录")
        XCTAssertEqual(app.staticTexts["savedLink.bodyNotice"].label, "正文未取得，仅保留原链接")
        XCTAssertFalse(app.staticTexts["脚本摘录不应出现"].exists)
    }
}
