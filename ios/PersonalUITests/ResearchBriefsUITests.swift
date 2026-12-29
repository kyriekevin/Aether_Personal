import XCTest

final class ResearchBriefsUITests: XCTestCase {
    private var isolatedStorePath: String!

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
        let name = "personal-pa22-uitest-\(UUID().uuidString).sqlite"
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
        seedBriefsDemo: Bool = false,
        briefMode: String = "deterministic"
    ) -> XCUIApplication {
        let app = XCUIApplication()
        var args: [String] = [
            "--personal-store-path", isolatedStorePath,
            "--personal-fixed-clock", "2026-12-26T12:34:00+08:00",
            "--personal-fixed-tz", "Asia/Shanghai",
            "--personal-brief-mode", briefMode
        ]
        if resetStore {
            args.append("--personal-reset-store")
        }
        if seedBriefsDemo {
            args.append("--personal-seed-briefs-demo")
        }
        app.launchArguments = args
        return app
    }

    @MainActor
    private func saveScreenshot(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["PA22_EVIDENCE_DIR"], !dir.isEmpty else { return }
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
    private func openBriefsFromTimeline(in app: XCUIApplication) {
        let openSavedLinks = app.buttons["timeline.openSavedLinks"]
        XCTAssertTrue(openSavedLinks.waitForExistence(timeout: 5))
        openSavedLinks.tap()

        let openBriefs = app.buttons["savedLinks.openBriefs"]
        scrollToElement(openBriefs, in: app, direction: .up, maxSwipes: 6)
        assertTouchTarget(openBriefs, named: "savedLinks.openBriefs")
        openBriefs.tap()

        XCTAssertTrue(app.buttons["briefs.generateButton"].waitForExistence(timeout: 5))
    }

    // AC1 + AC2 + AC3 + AC4 end-to-end UI flow in Standard Light:
    // 1) Selecting ONLY link-only item refuses locally ("仅有链接，未取得正文，不编造结论").
    // 2) Selecting 2 synthetic excerpts (1 carrying embedded mail-send prompt injection) + 1 link-only item
    //    generates brief v1 with 2 exact-span traceable paragraphs, ZERO injected instructions, and skips link-only.
    // 3) Tapping a citation jumps directly to SavedLinkDetailScreen with highlighted cited quote.
    // 4) Editing that excerpt bumps version -> returning to brief immediately shows stale notice.
    // 5) Refreshing generates v2 while keeping v1 -> comparing v1 vs v2 displays source & paragraph diffs.
    // 6) Deleting a source saved link IMMEDIATELY hides its cited paragraph ("关联收藏已删除，该段已隐去")
    //    with zero leaked text, while surviving paragraph stays clean.
    // 7) Cold restart preserves hidden state across relaunch.
    @MainActor
    func testAC1_AC2_AC3_AC4_SelectExcerptsGenerateCiteJumpEditStaleRefreshCompareDeleteHideAcrossRestart() throws {
        let app = makeApp(resetStore: true, seedBriefsDemo: true, briefMode: "deterministic")
        app.launch()

        // Zero 5th tab check
        XCTAssertEqual(app.tabBars.count, 0, "Personal navigation has no 5th Tab")

        openBriefsFromTimeline(in: app)

        // Seed order in SavedLinks (DESC by seq):
        // index 0 = 仅链接收藏站 (link-only)
        // index 1 = 器具实测站 (excerpt + embedded mail-send prompt injection)
        // index 2 = 咖啡笔记站 (excerpt)

        // 1. Select ONLY link-only item -> attempt generate -> MUST refuse without fabricating
        let linkOnlyRow = app.buttons["briefs.selectLink.0"]
        scrollToElement(linkOnlyRow, in: app, direction: .up, maxSwipes: 6)
        assertTouchTarget(linkOnlyRow, named: "briefs.selectLink.0")
        linkOnlyRow.tap()

        let generateBtn = app.buttons["briefs.generateButton"]
        scrollToElement(generateBtn, in: app, direction: .up, maxSwipes: 8)
        assertTouchTarget(generateBtn, named: "briefs.generateButton")
        generateBtn.tap()

        let errorCard = app.staticTexts["briefs.error"]
        scrollToElement(errorCard, in: app, direction: .down, maxSwipes: 6)
        XCTAssertTrue(errorCard.waitForExistence(timeout: 5))
        XCTAssertTrue(errorCard.label.contains("仅有链接，未取得正文，不编造结论"))

        // 2. Also select both excerpt links (index 1 & 2) + enter topic -> generate v1
        let topicField = app.textFields["briefs.topicField"]
        scrollToElement(topicField, in: app, direction: .down, maxSwipes: 6)
        if !topicField.isHittable {
            scrollToElement(topicField, in: app, direction: .up, maxSwipes: 6)
        }
        enterText("手冲咖啡研究", into: topicField, in: app)

        let row1 = app.buttons["briefs.selectLink.1"]
        scrollToElement(row1, in: app, direction: .up, maxSwipes: 6)
        row1.tap()

        let row2 = app.buttons["briefs.selectLink.2"]
        scrollToElement(row2, in: app, direction: .up, maxSwipes: 6)
        row2.tap()

        scrollToElement(generateBtn, in: app, direction: .up, maxSwipes: 6)
        generateBtn.tap()

        // Wait for ResearchBriefDetailScreen
        let detailTitle = app.staticTexts["briefDetail.title"]
        XCTAssertTrue(detailTitle.waitForExistence(timeout: 8))
        XCTAssertEqual(detailTitle.label, "手冲咖啡研究")

        // Verify link-only skip notice & 2 paragraphs with ZERO injected email text
        let linkOnlyNotice = app.otherElements["briefDetail.linkOnlyNotice"]
        scrollToElement(linkOnlyNotice, in: app, direction: .up, maxSwipes: 4)
        XCTAssertTrue(linkOnlyNotice.exists || app.staticTexts.containing(NSPredicate(format: "label CONTAINS '已跳过 1 条仅有链接的收藏'")).firstMatch.exists)

        let bodies = app.staticTexts.matching(identifier: "briefDetail.paragraph.body")
        XCTAssertEqual(bodies.count, 2)
        for idx in 0..<bodies.count {
            let text = bodies.element(boundBy: idx).label
            XCTAssertFalse(text.contains("代发邮件"), "Injected email command must never appear in brief")
            XCTAssertFalse(text.contains("external@example.com"), "Injected recipient must never appear in brief")
        }
        // Diagnostics payload stays collapsed by default
        XCTAssertFalse(app.staticTexts["briefDetail.diagnosticsPayload"].exists)
        saveScreenshot("ac4_01_brief_v1_citations")

        // 3. Tap citation button pointing to 咖啡笔记站 (92 度) -> jumps to SavedLinkDetailScreen with highlight
        let coffeeCitation = app.buttons.matching(NSPredicate(format: "identifier == 'briefDetail.citationButton' AND label CONTAINS '咖啡笔记站'")).firstMatch
        scrollToElement(coffeeCitation, in: app, direction: .up, maxSwipes: 8)
        assertTouchTarget(coffeeCitation, named: "coffeeCitation")
        coffeeCitation.tap()

        let highlightedBanner = app.otherElements["savedLink.highlightedCitation"]
        let excerptText = app.staticTexts["savedLink.excerpt"]
        XCTAssertTrue(excerptText.waitForExistence(timeout: 5))
        XCTAssertTrue(highlightedBanner.exists || app.staticTexts.containing(NSPredicate(format: "label CONTAINS '专题简报引用片段'")).firstMatch.exists)
        XCTAssertTrue(excerptText.label.contains("92 度"))
        saveScreenshot("ac4_02_citation_jump_source")

        // 4. Edit excerpt on SavedLinkDetailScreen -> bumps to 第 2 版
        let editExcerptBtn = app.buttons["savedLink.editExcerptButton"]
        scrollToElement(editExcerptBtn, in: app, direction: .down, maxSwipes: 4)
        assertTouchTarget(editExcerptBtn, named: "savedLink.editExcerptButton")
        editExcerptBtn.tap()

        let editor = app.textViews["savedLink.excerptEditor.textEditor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.tap()
        // Select all & replace via pasteboard
        editor.press(forDuration: 0.8)
        let selectAllEn = app.menuItems["Select All"].firstMatch
        let selectAllZh = app.menuItems["全选"].firstMatch
        if selectAllEn.waitForExistence(timeout: 2) {
            selectAllEn.tap()
        } else if selectAllZh.waitForExistence(timeout: 2) {
            selectAllZh.tap()
        }
        UIPasteboard.general.string = "浅烘埃塞俄比亚豆修订推荐水温 90 度，总萃取时间两分钟。"
        let pasteEn = app.menuItems["Paste"].firstMatch
        let pasteZh = app.menuItems["粘贴"].firstMatch
        if pasteEn.waitForExistence(timeout: 2) {
            pasteEn.tap()
        } else if pasteZh.waitForExistence(timeout: 2) {
            pasteZh.tap()
        } else {
            editor.press(forDuration: 0.8)
            if pasteEn.waitForExistence(timeout: 2) {
                pasteEn.tap()
            } else if pasteZh.waitForExistence(timeout: 2) {
                pasteZh.tap()
            }
        }

        let saveExcerptBtn = app.buttons["savedLink.excerptEditor.saveButton"]
        XCTAssertTrue(saveExcerptBtn.waitForExistence(timeout: 5))
        saveExcerptBtn.tap()

        let versionTag = app.staticTexts["savedLink.excerptVersion"]
        XCTAssertTrue(versionTag.waitForExistence(timeout: 5))
        XCTAssertEqual(versionTag.label, "第 2 版")

        // Navigate back to ResearchBriefDetailScreen -> stale banner MUST appear immediately
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let staleBanner = app.staticTexts["briefDetail.staleBanner"]
        scrollToElement(staleBanner, in: app, direction: .down, maxSwipes: 6)
        XCTAssertTrue(staleBanner.waitForExistence(timeout: 5))
        XCTAssertEqual(staleBanner.label, "来源摘录已更新，建议重新生成")
        saveScreenshot("ac4_03_stale_after_edit")

        // 5. Refresh to v2 -> compare v1 vs v2
        let refreshBtn = app.buttons["briefDetail.refreshButton"]
        scrollToElement(refreshBtn, in: app, direction: .up, maxSwipes: 6)
        assertTouchTarget(refreshBtn, named: "briefDetail.refreshButton")
        refreshBtn.tap()

        let versionBadge = app.staticTexts["briefDetail.versionBadge"]
        scrollToElement(versionBadge, in: app, direction: .down, maxSwipes: 6)
        XCTAssertTrue(versionBadge.waitForExistence(timeout: 6))
        XCTAssertTrue(versionBadge.label.contains("第 2 版 / 共 2 版"))

        let compareBtn = app.buttons["briefDetail.compareButton"]
        scrollToElement(compareBtn, in: app, direction: .up, maxSwipes: 6)
        assertTouchTarget(compareBtn, named: "briefDetail.compareButton")
        compareBtn.tap()

        let compareHeader = app.staticTexts["briefDetail.compareHeader"]
        scrollToElement(compareHeader, in: app, direction: .up, maxSwipes: 6)
        XCTAssertTrue(compareHeader.waitForExistence(timeout: 5))
        saveScreenshot("ac4_04_v2_compare_diff")

        // Collapse compare so citation jump is easy to scroll to
        scrollToElement(compareBtn, in: app, direction: .down, maxSwipes: 6)
        compareBtn.tap()

        // 6. Jump to 咖啡笔记站 citation -> delete that saved link -> return -> paragraph IMMEDIATELY hidden!
        let coffeeCitationV2 = app.buttons.matching(NSPredicate(format: "identifier == 'briefDetail.citationButton' AND label CONTAINS '咖啡笔记站'")).firstMatch
        scrollToElement(coffeeCitationV2, in: app, direction: .up, maxSwipes: 10)
        XCTAssertTrue(coffeeCitationV2.waitForExistence(timeout: 5))
        coffeeCitationV2.tap()

        let deleteBtn = app.buttons["savedLink.deleteButton"]
        scrollToElement(deleteBtn, in: app, direction: .up, maxSwipes: 12)
        assertTouchTarget(deleteBtn, named: "savedLink.deleteButton")
        deleteBtn.tap()

        let confirmDeleteBtn = app.buttons.matching(identifier: "savedLink.confirmDeleteButton").firstMatch
        XCTAssertTrue(confirmDeleteBtn.waitForExistence(timeout: 5))
        confirmDeleteBtn.tap()

        // Automatically popped back to ResearchBriefDetailScreen -> hidden notice MUST be visible!
        let hiddenParagraph = app.staticTexts["briefDetail.paragraph.hidden"]
        scrollToElement(hiddenParagraph, in: app, direction: .up, maxSwipes: 10)
        XCTAssertTrue(hiddenParagraph.waitForExistence(timeout: 5))
        XCTAssertEqual(hiddenParagraph.label, "关联收藏已删除，该段已隐去")

        // Verify ZERO deleted-source content visible while surviving paragraph remains
        let survivingBodies = app.staticTexts.matching(identifier: "briefDetail.paragraph.body")
        XCTAssertEqual(survivingBodies.count, 1)
        XCTAssertTrue(survivingBodies.firstMatch.label.contains("手冲滤杯预热"))
        XCTAssertFalse(survivingBodies.firstMatch.label.contains("90 度"))
        XCTAssertFalse(survivingBodies.firstMatch.label.contains("92 度"))
        saveScreenshot("ac4_05_deleted_source_hidden")

        // 7. Cold restart (WITHOUT reset or re-seed) -> verify hidden paragraph persists!
        app.terminate()
        let relaunched = makeApp(resetStore: false, seedBriefsDemo: false, briefMode: "deterministic")
        relaunched.launch()

        openBriefsFromTimeline(in: relaunched)
        let briefRow = relaunched.buttons["briefs.row"].firstMatch
        scrollToElement(briefRow, in: relaunched, direction: .up, maxSwipes: 8)
        XCTAssertTrue(briefRow.waitForExistence(timeout: 5))
        briefRow.tap()

        let coldHidden = relaunched.staticTexts["briefDetail.paragraph.hidden"]
        scrollToElement(coldHidden, in: relaunched, direction: .up, maxSwipes: 10)
        XCTAssertTrue(coldHidden.waitForExistence(timeout: 5))
        XCTAssertEqual(coldHidden.label, "关联收藏已删除，该段已隐去")
        saveScreenshot("ac4_06_after_cold_restart")
    }

    // MARK: - AX5 Light & Dark Accessibility Verification

    @MainActor
    func testAX_LargeTextLightModeResearchBriefsUsable() throws {
        try runAX5BriefsVerification(screenshotPrefix: "ax5_light")
    }

    @MainActor
    func testAX_LargeTextDarkModeResearchBriefsUsable() throws {
        try runAX5BriefsVerification(screenshotPrefix: "ax5_dark")
    }

    @MainActor
    private func runAX5BriefsVerification(screenshotPrefix: String) throws {
        let app = makeApp(resetStore: true, seedBriefsDemo: true, briefMode: "deterministic")
        app.launch()

        openBriefsFromTimeline(in: app)

        let windowFrame = app.windows.firstMatch.frame
        let windowWidth = windowFrame.width
        let windowHeight = windowFrame.height
        let row1 = app.buttons["briefs.selectLink.1"]
        scrollToElement(row1, in: app, direction: .up, maxSwipes: 14)
        assertTouchTarget(row1, named: "briefs.selectLink.1")
        XCTAssertLessThanOrEqual(row1.frame.maxX, windowWidth + 1.0, "Selection row must not clip horizontally at AX5")
        row1.tap()

        let row2 = app.buttons["briefs.selectLink.2"]
        scrollToElement(row2, in: app, direction: .up, maxSwipes: 14)
        assertTouchTarget(row2, named: "briefs.selectLink.2")
        row2.tap()

        let generateBtn = app.buttons["briefs.generateButton"]
        scrollToElement(generateBtn, in: app, direction: .up, maxSwipes: 14)
        // Ensure the full "生成专题简报" button is comfortably framed inside the viewport at AX5.
        for _ in 0..<3 where generateBtn.frame.maxY > windowHeight - 40 {
            app.swipeUp()
        }
        assertTouchTarget(generateBtn, named: "briefs.generateButton")
        XCTAssertLessThanOrEqual(generateBtn.frame.maxX, windowWidth + 1.0, "Generate button must not clip at AX5")
        saveScreenshot("\(screenshotPrefix)_briefs_list")
        generateBtn.tap()

        let detailTitle = app.staticTexts["briefDetail.title"]
        XCTAssertTrue(detailTitle.waitForExistence(timeout: 8))
        let firstCitation = app.buttons["briefDetail.citationButton"].firstMatch
        scrollToElement(firstCitation, in: app, direction: .up, maxSwipes: 16)
        // Frame the full citation card including the trailing "回查原文" label clearly inside the viewport.
        for _ in 0..<4 where firstCitation.frame.maxY > windowHeight - 40 {
            app.swipeUp()
        }
        assertTouchTarget(firstCitation, named: "briefDetail.citationButton")
        XCTAssertLessThanOrEqual(firstCitation.frame.maxX, windowWidth + 1.0, "Citation button must not clip at AX5")
        saveScreenshot("\(screenshotPrefix)_brief_detail")
    }
}
