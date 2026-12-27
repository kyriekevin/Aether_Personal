import XCTest

/// AC4: real system share sheet from Safari into the Personal share extension, then the main app
/// is killed, reopened, searched by the shared excerpt and opens the original link in Safari.
/// Requires the synthetic local page server (http://127.0.0.1:8765/page.html), a fresh install
/// and `TEST_RUNNER_PA12_SYSTEM_SHARE_DEMO=1`; skipped during verify-ios.
final class SystemShareDemoUITests: XCTestCase {
    @MainActor
    private func saveScreenshot(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["PA12_EVIDENCE_DIR"], !dir.isEmpty else { return }
        let url = URL(fileURLWithPath: dir).appendingPathComponent("\(name).png")
        let data = XCUIScreen.main.screenshot().pngRepresentation
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url)
    }

    @MainActor
    private func enterSearch(_ text: String, into field: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(field.waitForExistence(timeout: 5))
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
    func testAC4_RealSystemShareSheetFromBrowserSaveKillReopenSearchAndOpen() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["PA12_SYSTEM_SHARE_DEMO"] == "1",
            "AC4 real system share demo runs only with TEST_RUNNER_PA12_SYSTEM_SHARE_DEMO=1"
        )
        continueAfterFailure = false

        let personal = XCUIApplication(bundleIdentifier: "local.personal.app")
        XCTAssertEqual(personal.state, .notRunning, "Main app must not be running while sharing")

        let location = ProcessInfo.processInfo.environment["PA12_DEMO_URL"] ?? "http://127.0.0.1:8765/page.html"
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        safari.activate()
        XCTAssertTrue(safari.wait(for: .runningForeground, timeout: 15))
        let closeTip = safari.buttons["xmark.circle.fill"].firstMatch
        if closeTip.waitForExistence(timeout: 2) {
            closeTip.tap()
            sleep(1)
        }
        let pageHeading = safari.staticTexts["合成资料页：离线收藏演示"]
        XCTAssertTrue(pageHeading.waitForExistence(timeout: 10), "Synthetic page must be loaded in Simulator Safari")
        saveScreenshot("ac4_01_browser_synthetic_page")

        // Select the excerpt text in the browser before opening the system share sheet.
        let paragraph = safari.staticTexts["合成摘录：地铁上读到的离线收藏演示文字，用于 PA-12 真实分享面板验收。"]
        XCTAssertTrue(paragraph.waitForExistence(timeout: 10))
        let start = paragraph.coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: 0.3))
        let end = paragraph.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.7))
        start.press(forDuration: 1.0, thenDragTo: end)
        sleep(2)
        saveScreenshot("ac4_02_browser_text_selected")

        let more = safari.buttons["MoreMenuButton"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        more.tap()
        sleep(1)
        let shareButton = safari.buttons["ShareButton"].firstMatch
        XCTAssertTrue(shareButton.waitForExistence(timeout: 5))
        saveScreenshot("ac4_03_safari_more_menu_share")
        shareButton.tap()
        sleep(3)
        let personalCell = safari.cells.matching(identifier: "shareCell")
            .matching(NSPredicate(format: "label == %@", "Personal")).firstMatch
        XCTAssertTrue(personalCell.waitForExistence(timeout: 8), "Personal extension must be listed in the real system share sheet")
        saveScreenshot("ac4_04_system_share_sheet_personal_extension")
        personalCell.tap()
        sleep(3)

        let shareURL = safari.staticTexts["share.url"]
        XCTAssertTrue(shareURL.waitForExistence(timeout: 10), "Personal share extension UI must open from the system share sheet")
        XCTAssertTrue(shareURL.label.contains("/page.html") || shareURL.label == location)
        let excerptElement = safari.staticTexts["share.excerpt"]
        XCTAssertTrue(excerptElement.waitForExistence(timeout: 5))
        let selectedExcerpt = excerptElement.label
        print("PA12_AC4_SELECTED_EXCERPT=\(selectedExcerpt)")
        XCTAssertFalse(selectedExcerpt.isEmpty)
        XCTAssertNotEqual(selectedExcerpt, "未提供摘录", "Text selection must be carried into the extension")
        XCTAssertEqual(safari.staticTexts["share.bodyNotice"].label, "正文未取得，仅保留原链接")
        XCTAssertTrue(safari.staticTexts["share.source"].label.contains("合成资料页"))
        saveScreenshot("ac4_05_extension_compose_before_save")

        let saveButton = safari.buttons["share.saveButton"]
        XCTAssertTrue(saveButton.waitForExistence(timeout: 5))
        saveButton.tap()
        let receipt = safari.otherElements["share.receipt"]
        let savedText = safari.staticTexts["已存本机"]
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline && !receipt.exists && !savedText.exists {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTAssertTrue(receipt.exists || savedText.exists, "Local receipt must appear after saving")
        XCTAssertFalse(safari.buttons["share.saveButton"].exists, "Save button must be replaced by the receipt")
        saveScreenshot("ac4_06_extension_local_receipt")
        let doneButton = safari.buttons["share.doneButton"]
        XCTAssertTrue(doneButton.waitForExistence(timeout: 5))
        doneButton.tap()
        sleep(2)
        XCTAssertEqual(personal.state, .notRunning, "Main app stayed closed while the handoff was saved")

        // First launch imports the handoff; then kill the app and reopen to search offline.
        personal.launch()
        XCTAssertTrue(personal.staticTexts["时光"].waitForExistence(timeout: 10))
        let openSaved = personal.buttons["timeline.openSavedLinks"]
        XCTAssertTrue(openSaved.waitForExistence(timeout: 5))
        openSaved.tap()
        XCTAssertTrue(personal.navigationBars["收藏"].waitForExistence(timeout: 5))
        sleep(1)
        saveScreenshot("ac4_07_app_saved_links_after_import")

        personal.terminate()
        personal.launch()
        XCTAssertTrue(personal.staticTexts["时光"].waitForExistence(timeout: 10))
        personal.buttons["timeline.openSavedLinks"].tap()
        XCTAssertTrue(personal.navigationBars["收藏"].waitForExistence(timeout: 5))
        let searchField = personal.textFields["savedLinks.searchField"]
        enterSearch(selectedExcerpt, into: searchField, in: personal)
        let rows = personal.buttons.matching(identifier: "savedLinks.row")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(rows.count, 1, "Search by the real shared excerpt must find exactly one saved entry")
        saveScreenshot("ac4_08_app_search_by_excerpt_one_result")
        rows.firstMatch.tap()
        XCTAssertTrue(personal.staticTexts["savedLink.url"].waitForExistence(timeout: 5))
        XCTAssertTrue(personal.staticTexts["savedLink.url"].label.hasPrefix("http://127.0.0.1:8765/page.html"))
        XCTAssertEqual(personal.staticTexts["savedLink.excerpt"].label, selectedExcerpt)
        XCTAssertEqual(personal.staticTexts["savedLink.bodyNotice"].label, "正文未取得，仅保留原链接")
        XCTAssertTrue(personal.staticTexts["savedLink.source"].label.contains("合成资料页"))
        saveScreenshot("ac4_09_app_detail_original_link")

        let openOriginal = personal.buttons["savedLink.openOriginal"]
        XCTAssertTrue(openOriginal.exists)
        openOriginal.tap()
        XCTAssertTrue(safari.wait(for: .runningForeground, timeout: 10), "Opening the original link must hand off to Safari")
        XCTAssertTrue(safari.staticTexts["合成资料页：离线收藏演示"].waitForExistence(timeout: 10))
        saveScreenshot("ac4_10_original_source_opened_in_safari")
    }
}
