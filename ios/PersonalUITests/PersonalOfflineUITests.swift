import XCTest

final class PersonalOfflineUITests: XCTestCase {
    private var isolatedStorePath: String!

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
        let name = "personal-uitest-\(UUID().uuidString).sqlite"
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
        failNextWrite: Int = 0,
        extraArguments: [String] = []
    ) -> XCUIApplication {
        let app = XCUIApplication()
        let storePath: String = isolatedStorePath
        var args: [String] = [
            "--personal-store-path", storePath,
            "--personal-fixed-clock", "2026-12-26T12:34:00+08:00",
            "--personal-fixed-tz", "Asia/Shanghai"
        ]
        if resetStore {
            args.append("--personal-reset-store")
        }
        if failNextWrite > 0 {
            args.append(contentsOf: ["--personal-fail-next-write", "\(failNextWrite)"])
        }
        args.append(contentsOf: extraArguments)
        app.launchArguments = args
        return app
    }

    @MainActor
    private func enterText(_ text: String, into editor: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.tap()
        UIPasteboard.general.string = text
        editor.press(forDuration: 0.8)
        let pasteItem = app.menuItems["Paste"].firstMatch
        let pasteZh = app.menuItems["粘贴"].firstMatch
        if pasteItem.waitForExistence(timeout: 2) {
            pasteItem.tap()
        } else if pasteZh.waitForExistence(timeout: 2) {
            pasteZh.tap()
        } else {
            editor.typeText(text)
        }
    }

    // AC1: Offline multiline save -> "已存本机" -> terminate & relaunch -> detail verbatim & single event
    @MainActor
    func testAC1_OfflineMultilineSaveAndKillRestartDetailVerbatim() throws {
        let expectedText = "午饭，先记下。\n今晚发照片"
        let app = makeApp(resetStore: true)
        app.launch()

        // No empty tabs; empty state visible on first launch
        XCTAssertEqual(app.tabBars.count, 0, "Should not render empty tabs")
        XCTAssertTrue(app.staticTexts["时光"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["timeline.emptyState"].waitForExistence(timeout: 5))

        let editor = app.textViews["timeline.composer.input"]
        let saveButton = app.buttons["timeline.composer.saveButton"]
        XCTAssertFalse(saveButton.isEnabled, "Save button must be disabled on empty draft")

        enterText(expectedText, into: editor, in: app)
        XCTAssertTrue(saveButton.isEnabled)
        saveButton.tap()

        let cards = app.buttons.matching(identifier: "timeline.entry.card")
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(cards.count, 1)
        XCTAssertEqual(cards.firstMatch.value as? String, "已存本机")

        // Force terminate and cold relaunch against the same isolated archive
        app.terminate()
        let relaunched = makeApp(resetStore: false)
        relaunched.launch()

        let restoredCards = relaunched.buttons.matching(identifier: "timeline.entry.card")
        XCTAssertTrue(restoredCards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(restoredCards.count, 1, "Must remain exactly one entry after kill & restart")
        XCTAssertEqual(restoredCards.firstMatch.value as? String, "已存本机")

        // Open read-only detail and verify verbatim multiline text + metadata
        restoredCards.firstMatch.tap()
        let rawTextView = relaunched.staticTexts["detail.rawText"]
        XCTAssertTrue(rawTextView.waitForExistence(timeout: 5))
        XCTAssertEqual(rawTextView.label, expectedText)
        XCTAssertTrue(relaunched.staticTexts["detail.occurredAt"].exists)
        XCTAssertTrue(relaunched.staticTexts["detail.timezone"].exists)
        XCTAssertTrue(relaunched.staticTexts["detail.receivedAt"].exists)
    }

    // AC2: Blank input rejected; rapid double-tap on Save creates 1 entry; intentional re-entry creates 2 entries
    @MainActor
    func testAC2_BlankRejectedRapidDoubleTapSingleEntryAndIntentionalRepeatCreatesTwo() throws {
        let app = makeApp(resetStore: true)
        app.launch()

        let editor = app.textViews["timeline.composer.input"]
        let saveButton = app.buttons["timeline.composer.saveButton"]

        enterText("   \n  ", into: editor, in: app)
        XCTAssertFalse(saveButton.isEnabled, "Whitespace-only input must not be submittable")

        // Clear editor and trigger rapid double-tap on the real Save button
        editor.tap()
        editor.press(forDuration: 0.8)
        if app.menuItems["Select All"].waitForExistence(timeout: 1.5) {
            app.menuItems["Select All"].tap()
            editor.typeText(XCUIKeyboardKey.delete.rawValue)
        } else {
            for _ in 0..<8 {
                editor.typeText(XCUIKeyboardKey.delete.rawValue)
            }
        }

        enterText("喝了一杯冰美式", into: editor, in: app)
        XCTAssertTrue(saveButton.isEnabled)
        saveButton.doubleTap()

        let cards = app.buttons.matching(identifier: "timeline.entry.card")
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(cards.count, 1, "Rapid double-tap on Save for the same submission must create only 1 entry")
        XCTAssertEqual(cards.firstMatch.value as? String, "已存本机")

        // Intentionally re-enter the same text and save a second time
        enterText("喝了一杯冰美式", into: editor, in: app)
        XCTAssertTrue(saveButton.isEnabled)
        saveButton.tap()

        XCTAssertEqual(cards.count, 2, "Intentional second submission with identical text must create two entries")

        app.terminate()
        let relaunched = makeApp(resetStore: false)
        relaunched.launch()
        XCTAssertTrue(relaunched.buttons.matching(identifier: "timeline.entry.card").firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(relaunched.buttons.matching(identifier: "timeline.entry.card").count, 2)
    }

    // AC3: Injected disk write failure shows error, preserves draft, retry persists once & survives restart
    @MainActor
    func testAC3_DiskWriteFailurePreservesDraftAndRetryPersistsOnce() throws {
        let expectedText = "午饭，先记下。\n今晚发照片"
        let app = makeApp(resetStore: true, failNextWrite: 1)
        app.launch()

        let editor = app.textViews["timeline.composer.input"]
        let saveButton = app.buttons["timeline.composer.saveButton"]

        enterText(expectedText, into: editor, in: app)
        saveButton.tap()

        // Failure banner visible, zero saved cards, draft preserved verbatim
        let retryButton = app.buttons["timeline.error.retryButton"]
        XCTAssertTrue(retryButton.waitForExistence(timeout: 5))
        XCTAssertTrue(retryButton.isEnabled)
        XCTAssertTrue(app.staticTexts["timeline.error.message"].exists)
        XCTAssertEqual(app.buttons.matching(identifier: "timeline.entry.card").count, 0)
        XCTAssertEqual(editor.value as? String, expectedText)

        // Tap Retry after transient disk fault clears
        retryButton.tap()

        let cards = app.buttons.matching(identifier: "timeline.entry.card")
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(cards.count, 1)
        XCTAssertFalse(retryButton.exists)
        XCTAssertEqual(cards.firstMatch.value as? String, "已存本机")

        // Cold restart verifies single persisted entry
        app.terminate()
        let relaunched = makeApp(resetStore: false)
        relaunched.launch()
        let restoredCards = relaunched.buttons.matching(identifier: "timeline.entry.card")
        XCTAssertTrue(restoredCards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(restoredCards.count, 1)
        restoredCards.firstMatch.tap()
        XCTAssertEqual(relaunched.staticTexts["detail.rawText"].label, expectedText)
    }

    // AC4: Accessibility Extra-Extra-Large submission + VoiceOver status label/value + Emoji free exploration
    @MainActor
    func testAC4_AccessibilityExtraExtraLargeSubmitAndVoiceOverStatus() throws {
        let emojiText = "☕️ 大字模式测试\n换行与标点：OK！"
        let app = makeApp(
            resetStore: true,
            extraArguments: [
                "-UIPreferredContentSizeCategoryName",
                "UICTContentSizeCategoryAccessibilityExtraExtraLarge"
            ]
        )
        app.launch()

        let editor = app.textViews["timeline.composer.input"]
        let saveButton = app.buttons["timeline.composer.saveButton"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))

        enterText(emojiText, into: editor, in: app)
        XCTAssertTrue(saveButton.waitForExistence(timeout: 5))
        XCTAssertTrue(saveButton.isEnabled)
        XCTAssertGreaterThanOrEqual(saveButton.frame.height, 44.0, "Touch target must be at least 44pt")
        saveButton.tap()

        let card = app.buttons.matching(identifier: "timeline.entry.card").firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        XCTAssertEqual(card.value as? String, "已存本机", "VoiceOver accessibilityValue must expose local saved receipt")
        XCTAssertTrue(card.label.contains("大字模式测试"), "VoiceOver accessibilityLabel must expose summary")
    }
}
