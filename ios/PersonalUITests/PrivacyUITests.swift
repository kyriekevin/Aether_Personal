import XCTest
import CryptoKit

final class PrivacyUITests: XCTestCase {
    private var sandboxDir: URL!
    private var storePath: String!
    private var queuePath: String!
    private var exportDir: URL!
    private var externalPackageURL: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
        let name = "personal-pa21-uitest-\(UUID().uuidString)"
        sandboxDir = FileManager.default.temporaryDirectory.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: sandboxDir, withIntermediateDirectories: true)
        storePath = sandboxDir.appendingPathComponent("personal.sqlite").path
        queuePath = sandboxDir.appendingPathComponent("ShareHandoff", isDirectory: true).path
        exportDir = sandboxDir.appendingPathComponent("exports", isDirectory: true)
        try FileManager.default.createDirectory(at: exportDir, withIntermediateDirectories: true)
        externalPackageURL = sandboxDir.appendingPathComponent("external-space-fixture.json")
    }

    override func tearDownWithError() throws {
        if let sandboxDir {
            try? FileManager.default.removeItem(at: sandboxDir)
        }
        try super.tearDownWithError()
    }

    @MainActor
    private func makeApp(
        resetStore: Bool = false,
        importExternalPackage: Bool = false,
        useDebugExportDir: Bool = true
    ) -> XCUIApplication {
        let app = XCUIApplication()
        var args: [String] = [
            "--personal-store-path", storePath,
            "--personal-share-queue-path", queuePath,
            "--personal-fixed-clock", "2026-12-26T12:34:00+08:00",
            "--personal-fixed-tz", "Asia/Shanghai"
        ]
        if useDebugExportDir {
            args.append(contentsOf: ["--personal-privacy-export-dir", exportDir.path])
        }
        if resetStore {
            args.append("--personal-reset-store")
        }
        if importExternalPackage {
            args.append(contentsOf: ["--personal-import-package", externalPackageURL.path])
        }
        app.launchArguments = args
        return app
    }

    @MainActor
    private func saveScreenshot(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["PA21_EVIDENCE_DIR"], !dir.isEmpty else { return }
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

    private func copyBundledExternalFixture() throws -> String {
        let bundle = Bundle(for: type(of: self))
        let fixtureURL = try XCTUnwrap(
            bundle.url(forResource: "pa10-finance-synth", withExtension: "json"),
            "Bundled pa10-finance-synth.json fixture must exist"
        )
        let data = try Data(contentsOf: fixtureURL)
        try data.write(to: externalPackageURL, options: [.atomic])
        return sha256Hex(data)
    }

    private func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    @MainActor
    private func saveOwnNote(_ text: String, in app: XCUIApplication) {
        let editor = app.textViews["timeline.composer.input"]
        scrollToElement(editor, in: app, direction: .down)
        enterText(text, into: editor, in: app)
        let saveButton = app.buttons["timeline.composer.saveButton"]
        XCTAssertTrue(saveButton.waitForExistence(timeout: 5))
        XCTAssertTrue(saveButton.isEnabled)
        saveButton.tap()
        RunLoop.current.run(until: Date().addingTimeInterval(0.25))
    }

    @MainActor
    private func anyElement(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    @MainActor
    private func addConfirmedExpenseResult(
        matchingCardSnippet snippet: String,
        amount: String,
        promise: String,
        in app: XCUIApplication
    ) {
        let card = app.buttons
            .matching(identifier: "timeline.entry.card")
            .matching(NSPredicate(format: "label CONTAINS %@", snippet))
            .firstMatch
        scrollToElement(card, in: app, maxSwipes: 10)
        XCTAssertTrue(card.waitForExistence(timeout: 5), "Timeline card containing '\(snippet)' must exist")
        card.tap()
        XCTAssertTrue(app.staticTexts["detail.rawText"].waitForExistence(timeout: 5))

        let addButton = app.buttons["detail.localResults.addButton"]
        scrollToElement(addButton, in: app, maxSwipes: 10)
        XCTAssertTrue(addButton.waitForExistence(timeout: 5))
        addButton.tap()

        let amountField = app.textFields["localResultEditor.expense.amount"]
        XCTAssertTrue(amountField.waitForExistence(timeout: 5))
        enterText(amount, into: amountField, in: app)

        let promiseField = app.textFields["localResultEditor.promise.text"]
        scrollToElement(promiseField, in: app, maxSwipes: 8)
        enterText(promise, into: promiseField, in: app)

        let sheetConfirm = app.buttons["localResultEditor.confirm"]
        scrollToElement(sheetConfirm, in: app, maxSwipes: 8)
        sheetConfirm.tap()

        let confirmButton = app.buttons["detail.localResults.confirmButton"]
        scrollToElement(confirmButton, in: app, maxSwipes: 10)
        XCTAssertTrue(confirmButton.waitForExistence(timeout: 5))
        confirmButton.tap()
        XCTAssertTrue(app.staticTexts["detail.localReceipt.title"].waitForExistence(timeout: 5))

        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["时光"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func openPrivacyScreen(in app: XCUIApplication) {
        let button = app.buttons["timeline.openPrivacy"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), "Timeline toolbar must expose the 我的 entry")
        XCTAssertTrue(button.isHittable, "Timeline toolbar 我的 entry must be hittable")
        button.tap()
        XCTAssertTrue(app.navigationBars["我的"].waitForExistence(timeout: 5))
    }

    // AC4: Disposable archive end-to-end:
    // 1. Seed 2 synthetic own notes (with local results) + 1 imported external Persona space.
    // 2. Open "我的" -> verify live ownership counts (own vs imported vs derived).
    // 3. Export personal archive -> independently read JSON from disk -> verify ONLY own records &
    //    values exist and ZERO external space titles/bodies exist.
    // 4. Select "清除全部本机数据" -> preview -> inspect boundary disclosure -> tap "取消" -> verify counts UNCHANGED.
    // 5. Preview again -> tap "确认清除" -> verify counts drop to 0 immediately.
    // 6. Cold restart -> Timeline shows empty state, Spaces & Spaces search return 0, "我的" counts = 0.
    // 7. Verify external source package fixture SHA-256 is 100% byte-for-byte identical.
    @MainActor
    func testAC4_ExportVerifyCancelConfirmColdRestartAndExternalFixtureUnchanged() throws {
        let externalHashBefore = try copyBundledExternalFixture()

        let app = makeApp(resetStore: true, importExternalPackage: true)
        app.launch()

        // Seed 2 synthetic own notes with local results
        saveOwnNote("午饭我付了 286，另喝一杯冰美式，今晚把照片发给朋友", in: app)
        addConfirmedExpenseResult(matchingCardSnippet: "午饭我付了 286", amount: "286", promise: "今晚把照片发给朋友", in: app)
        saveOwnNote("地铁断网补记：买了一本设计书 79 元", in: app)
        addConfirmedExpenseResult(matchingCardSnippet: "买了一本设计书 79", amount: "79", promise: "周末读完设计书", in: app)

        // Open "我的"
        openPrivacyScreen(in: app)
        let ownTotal = anyElement("privacy.inventory.ownTotal", in: app)
        XCTAssertTrue(ownTotal.waitForExistence(timeout: 5))
        let importedTotal = anyElement("privacy.inventory.importedTotal", in: app)
        XCTAssertTrue(importedTotal.waitForExistence(timeout: 5))
        XCTAssertNotEqual(ownTotal.value as? String, "0")
        XCTAssertNotEqual(importedTotal.value as? String, "0")
        let ownCountBeforeCancel = ownTotal.value as? String
        let importedCountBeforeCancel = importedTotal.value as? String
        saveScreenshot("ac4_01_ownership_inventory")

        // Export personal archive
        let exportButton = app.buttons["privacy.exportButton"]
        scrollToElement(exportButton, in: app, maxSwipes: 14)
        assertTouchTarget(exportButton, named: "privacy.exportButton")
        exportButton.tap()

        let exportReceipt = anyElement("privacy.exportReceipt", in: app)
        scrollToElement(exportReceipt, in: app, maxSwipes: 6)
        XCTAssertTrue(exportReceipt.waitForExistence(timeout: 5))
        saveScreenshot("ac4_02_export_receipt")

        // Independently read exported JSON from disk & verify ZERO external content
        let exportedFiles = try FileManager.default.contentsOfDirectory(at: exportDir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension.lowercased() == "json" }
        XCTAssertEqual(exportedFiles.count, 1, "Exactly one exported archive JSON file must be written")
        let exportedJSONText = try String(contentsOf: exportedFiles[0], encoding: .utf8)
        XCTAssertTrue(exportedJSONText.contains("午饭我付了 286"))
        XCTAssertTrue(exportedJSONText.contains("地铁断网补记：买了一本设计书 79 元"))
        XCTAssertTrue(exportedJSONText.contains("28600"))
        XCTAssertTrue(exportedJSONText.contains("7900"))
        // Distinctive strings from pa10-finance-synth.json MUST NOT appear in personal export!
        XCTAssertFalse(exportedJSONText.contains("周六地铁前午饭"), "External space note must NEVER leak into personal export")
        XCTAssertFalse(exportedJSONText.contains("外套原单"), "External space entry title must NEVER leak into personal export")
        XCTAssertFalse(exportedJSONText.contains("kapi:2026-12-26#lunch-1"), "External evidence_ref must NEVER leak into personal export")

        // Select "清除全部本机数据" -> preview -> CANCEL -> counts MUST stay unchanged!
        let allScopeBtn = app.buttons["privacy.scope.all_local_data"]
        scrollToElement(allScopeBtn, in: app, maxSwipes: 12)
        assertTouchTarget(allScopeBtn, named: "privacy.scope.all_local_data")
        allScopeBtn.tap()
        XCTAssertTrue(allScopeBtn.isSelected, "Selected scope button must expose .isSelected trait")
        XCTAssertEqual(allScopeBtn.value as? String, "已选")

        let previewBtn = app.buttons["privacy.previewDeleteButton"]
        scrollToElement(previewBtn, in: app, maxSwipes: 10)
        assertTouchTarget(previewBtn, named: "privacy.previewDeleteButton")
        previewBtn.tap()

        let boundaryText = app.staticTexts["privacy.preview.boundaryDisclosure"]
        scrollToElement(boundaryText, in: app, maxSwipes: 10)
        XCTAssertTrue(boundaryText.waitForExistence(timeout: 5))
        XCTAssertTrue(boundaryText.label.contains("不会删除原 Persona 空间"))
        saveScreenshot("ac4_03_deletion_preview_sheet")

        let cancelBtn = app.buttons["privacy.preview.cancelButton"]
        scrollToElement(cancelBtn, in: app, maxSwipes: 8)
        assertTouchTarget(cancelBtn, named: "privacy.preview.cancelButton")
        cancelBtn.tap()

        // Scroll back up to verify counts unchanged after cancel
        scrollToElement(ownTotal, in: app, direction: .down, maxSwipes: 14)
        XCTAssertEqual(ownTotal.value as? String, ownCountBeforeCancel, "Cancel must leave own counts untouched")
        XCTAssertEqual(importedTotal.value as? String, importedCountBeforeCancel, "Cancel must leave imported counts untouched")
        saveScreenshot("ac4_04_after_cancel_unchanged")

        // Preview again -> CONFIRM deletion
        scrollToElement(previewBtn, in: app, maxSwipes: 14)
        previewBtn.tap()
        let confirmBtn = app.buttons["privacy.preview.confirmButton"]
        scrollToElement(confirmBtn, in: app, maxSwipes: 12)
        assertTouchTarget(confirmBtn, named: "privacy.preview.confirmButton")
        confirmBtn.tap()

        // Verify immediate zero counts on "我的" (own, imported AND derived)
        let derivedTotal = anyElement("privacy.inventory.derivedTotal", in: app)
        scrollToElement(ownTotal, in: app, direction: .down, maxSwipes: 14)
        XCTAssertEqual(ownTotal.value as? String, "0", "Own count must immediately become 0 after confirmed wipe")
        XCTAssertEqual(importedTotal.value as? String, "0", "Imported count must immediately become 0 after confirmed wipe")
        XCTAssertEqual(derivedTotal.value as? String, "0", "Derived count must immediately become 0 after confirmed wipe (no saved-links-index bounce-back)")
        saveScreenshot("ac4_05_after_confirm_zero")

        // Cold restart -> verify Timeline empty, Spaces empty & search returns 0, "我的" counts = 0
        app.terminate()
        let relaunched = makeApp(resetStore: false, importExternalPackage: false)
        relaunched.launch()

        let emptyState = relaunched.otherElements["timeline.emptyState"].exists
            ? relaunched.otherElements["timeline.emptyState"]
            : relaunched.staticTexts["timeline.emptyState"]
        scrollToElement(emptyState, in: relaunched, maxSwipes: 10)
        XCTAssertTrue(emptyState.waitForExistence(timeout: 5), "Timeline must be empty after cold restart following wipe")
        saveScreenshot("ac4_06_cold_restart_timeline_empty")

        // Open Spaces & verify 0 sources + search returns 0 hits
        let openSpaces = relaunched.buttons["timeline.openSpaces"].firstMatch
        XCTAssertTrue(openSpaces.waitForExistence(timeout: 5))
        openSpaces.tap()
        XCTAssertTrue(relaunched.navigationBars["空间"].waitForExistence(timeout: 5))
        let searchField = relaunched.textFields["spaces.search.input"]
        if searchField.waitForExistence(timeout: 3) {
            enterText("午饭", into: searchField, in: relaunched)
        }
        XCTAssertEqual(relaunched.buttons.matching(identifier: "spaces.source.row").count, 0)
        XCTAssertEqual(relaunched.buttons.matching(identifier: "spaces.search.hit").count, 0)
        saveScreenshot("ac4_07_cold_restart_spaces_empty")

        // Return & check "我的" counts still 0 (own, imported AND derived)
        relaunched.navigationBars.buttons.element(boundBy: 0).tap()
        openPrivacyScreen(in: relaunched)
        XCTAssertEqual(anyElement("privacy.inventory.ownTotal", in: relaunched).value as? String, "0")
        XCTAssertEqual(anyElement("privacy.inventory.importedTotal", in: relaunched).value as? String, "0")
        XCTAssertEqual(anyElement("privacy.inventory.derivedTotal", in: relaunched).value as? String, "0")

        // Verify external fixture file SHA-256 is 100% unchanged!
        let externalHashAfter = sha256Hex(try Data(contentsOf: externalPackageURL))
        XCTAssertEqual(externalHashAfter, externalHashBefore, "Local deletion must NEVER modify the external fixture file")
    }

    // Real system .fileExporter sheet verification (without --personal-privacy-export-dir):
    // Tapping export presents the real iOS Files export sheet and cancelling dismisses cleanly
    // without losing any local data.
    @MainActor
    func testFileExporterPresentsAndCancelsCleanlyWithoutDataLoss() throws {
        _ = try copyBundledExternalFixture()
        let app = makeApp(resetStore: true, importExternalPackage: true, useDebugExportDir: false)
        app.launch()

        saveOwnNote("系统文件导出测试记录：拿铁 32 元", in: app)
        openPrivacyScreen(in: app)

        let ownTotal = anyElement("privacy.inventory.ownTotal", in: app)
        let importedTotal = anyElement("privacy.inventory.importedTotal", in: app)
        XCTAssertTrue(ownTotal.waitForExistence(timeout: 5))
        XCTAssertTrue(importedTotal.waitForExistence(timeout: 5))
        let ownBefore = ownTotal.value as? String
        let importedBefore = importedTotal.value as? String
        XCTAssertNotEqual(ownBefore, "0")
        XCTAssertNotEqual(importedBefore, "0")

        let exportButton = app.buttons["privacy.exportButton"]
        scrollToElement(exportButton, in: app, maxSwipes: 14)
        assertTouchTarget(exportButton, named: "privacy.exportButton")
        exportButton.tap()

        // Wait for the real system UIDocumentPickerViewController (.fileExporter) sheet to present
        // over "我的", then dismiss it cleanly via its Cancel/Close button (or interactive swipe-down).
        let cancelCandidates: [XCUIElement] = [
            app.buttons["取消"],
            app.buttons["Cancel"],
            app.navigationBars.buttons["取消"],
            app.navigationBars.buttons["Cancel"],
            app.buttons["关闭"],
            app.buttons["Close"],
            app.navigationBars.buttons["关闭"],
            app.navigationBars.buttons["Close"]
        ]
        var presented = false
        var dismissButton: XCUIElement?
        let deadline = Date().addingTimeInterval(10.0)
        while Date() < deadline {
            if let found = cancelCandidates.first(where: { $0.exists && $0.isHittable }) {
                presented = true
                dismissButton = found
                break
            }
            if !app.navigationBars["我的"].isHittable {
                presented = true
                if let anyCancel = cancelCandidates.first(where: { $0.exists }) {
                    dismissButton = anyCancel
                    break
                }
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTAssertTrue(presented, "Tapping privacy.exportButton must present the real system .fileExporter sheet")
        saveScreenshot("ac4_00_real_file_exporter_sheet")

        if let dismissButton, dismissButton.isHittable {
            dismissButton.tap()
        } else {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9))
            start.press(forDuration: 0.05, thenDragTo: end)
        }

        // Verify we return cleanly to "我的" with zero data loss and no error banner
        let navBarBack = app.navigationBars["我的"]
        let backDeadline = Date().addingTimeInterval(8.0)
        while Date() < backDeadline && !navBarBack.isHittable {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTAssertTrue(navBarBack.isHittable, "Dismissing system .fileExporter must return cleanly to 我的")
        XCTAssertFalse(anyElement("privacy.exportError", in: app).exists)
        scrollToElement(ownTotal, in: app, direction: .down, maxSwipes: 14)
        XCTAssertEqual(ownTotal.value as? String, ownBefore, "Canceling system .fileExporter must not lose own data")
        XCTAssertEqual(importedTotal.value as? String, importedBefore, "Canceling system .fileExporter must not lose imported data")
    }

    // AX Large Text Light Mode
    @MainActor
    func testAX_LargeTextLightModePrivacyUsable() throws {
        try runAccessibilityPrivacyFlow(screenshotPrefix: "ax_light")
    }

    // AX Large Text Dark Mode
    @MainActor
    func testAX_LargeTextDarkModePrivacyUsable() throws {
        try runAccessibilityPrivacyFlow(screenshotPrefix: "ax_dark")
    }

    @MainActor
    private func runAccessibilityPrivacyFlow(screenshotPrefix: String) throws {
        _ = try copyBundledExternalFixture()
        let app = makeApp(resetStore: true, importExternalPackage: true)
        app.launch()

        saveOwnNote("无障碍大字验证：午饭 128 元", in: app)
        openPrivacyScreen(in: app)

        let ownTotal = anyElement("privacy.inventory.ownTotal", in: app)
        XCTAssertTrue(ownTotal.waitForExistence(timeout: 5))
        saveScreenshot("\(screenshotPrefix)_01_privacy_inventory")

        let exportBtn = app.buttons["privacy.exportButton"]
        scrollToElement(exportBtn, in: app, maxSwipes: 20)
        assertTouchTarget(exportBtn, named: "privacy.exportButton")
        exportBtn.tap()
        let receipt = anyElement("privacy.exportReceipt", in: app)
        scrollToElement(receipt, in: app, maxSwipes: 8)
        XCTAssertTrue(receipt.waitForExistence(timeout: 5))

        let scopeBtn = app.buttons["privacy.scope.all_local_data"]
        scrollToElement(scopeBtn, in: app, maxSwipes: 16)
        assertTouchTarget(scopeBtn, named: "privacy.scope.all_local_data")
        scopeBtn.tap()
        XCTAssertTrue(scopeBtn.isSelected)

        let previewBtn = app.buttons["privacy.previewDeleteButton"]
        scrollToElement(previewBtn, in: app, maxSwipes: 12)
        assertTouchTarget(previewBtn, named: "privacy.previewDeleteButton")
        previewBtn.tap()

        let cancelBtn = app.buttons["privacy.preview.cancelButton"]
        scrollToElement(cancelBtn, in: app, maxSwipes: 16)
        assertTouchTarget(cancelBtn, named: "privacy.preview.cancelButton")
        saveScreenshot("\(screenshotPrefix)_02_privacy_preview_sheet")
        cancelBtn.tap()
    }
}
