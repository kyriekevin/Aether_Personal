import XCTest

final class ScreenshotUITests: XCTestCase {
    private var isolatedStorePath: String!
    private var fixtureDirURL: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
        let token = UUID().uuidString
        isolatedStorePath = (NSTemporaryDirectory() as NSString)
            .appendingPathComponent("personal-pa13-uitest-\(token).sqlite")
        fixtureDirURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("personal-pa13-fixtures-\(token)", isDirectory: true)
        try FileManager.default.createDirectory(at: fixtureDirURL, withIntermediateDirectories: true)
        try seedSyntheticReceiptFixtures(in: fixtureDirURL)
    }

    override func tearDownWithError() throws {
        if let path = isolatedStorePath {
            let fm = FileManager.default
            for suffix in ["", "-wal", "-shm"] {
                try? fm.removeItem(atPath: path + suffix)
            }
            let dir = URL(fileURLWithPath: path).deletingLastPathComponent().appendingPathComponent("screenshots")
            try? fm.removeItem(at: dir)
        }
        if let fixtureDirURL {
            try? FileManager.default.removeItem(at: fixtureDirURL)
        }
        try super.tearDownWithError()
    }

    // MARK: - Helpers

    private func seedSyntheticReceiptFixtures(in dir: URL) throws {
        let receiptA = ScreenshotTestImages.receiptOriginal300Actual268PNG(footerNote: "合成单号 PA13-UI-A")
        let receiptB = ScreenshotTestImages.receiptOriginal300Actual268PNG(footerNote: "合成单号 PA13-UI-B")
        let blurry = ScreenshotTestImages.receiptBlurryPNG()
        let injection = ScreenshotTestImages.receiptPromptInjectionPNG()

        try receiptA.write(to: dir.appendingPathComponent("receipt_a.png"))
        try receiptB.write(to: dir.appendingPathComponent("receipt_b.png"))
        try blurry.write(to: dir.appendingPathComponent("blurry.png"))
        try injection.write(to: dir.appendingPathComponent("injection.png"))

        let manifest = """
        {
          "fixtures": [
            { "id": "receipt-a", "title": "合成小票A（原价300/实付268）", "file": "receipt_a.png", "action": "image" },
            { "id": "receipt-b", "title": "合成小票B（不同图同价268）", "file": "receipt_b.png", "action": "image" },
            { "id": "blurry", "title": "合成模糊小票", "file": "blurry.png", "action": "image" },
            { "id": "injection", "title": "合成含指令小票", "file": "injection.png", "action": "image" },
            { "id": "denied", "title": "模拟拒绝权限", "file": "", "action": "denied" }
          ]
        }
        """
        try Data(manifest.utf8).write(to: dir.appendingPathComponent("manifest.json"))
    }

    @MainActor
    private func makeApp(resetStore: Bool) -> XCUIApplication {
        let app = XCUIApplication()
        var args = [
            "--personal-store-path", isolatedStorePath!,
            "--personal-fixed-clock", "2026-12-26T12:34:00+08:00",
            "--personal-fixed-tz", "Asia/Shanghai",
            "--personal-screenshot-fixture-dir", fixtureDirURL.path
        ]
        if resetStore {
            args.append("--personal-reset-store")
        }
        app.launchArguments = args
        return app
    }

    @MainActor
    private func saveScreenshot(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["PA13_EVIDENCE_DIR"], !dir.isEmpty else { return }
        let url = URL(fileURLWithPath: dir).appendingPathComponent("\(name).png")
        let data = XCUIScreen.main.screenshot().pngRepresentation
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url)
    }

    @MainActor
    private func openScreenshotScreen(in app: XCUIApplication) {
        XCTAssertTrue(app.staticTexts["时光"].waitForExistence(timeout: 10))
        let entryButton = app.buttons["timeline.openScreenshot"]
        scrollToElement(entryButton, in: app, direction: .up, maxSwipes: 6)
        XCTAssertTrue(entryButton.waitForExistence(timeout: 5), "Timeline must show 截图记金额 entry")
        XCTAssertGreaterThanOrEqual(entryButton.frame.height, 44.0)
        XCTAssertGreaterThanOrEqual(entryButton.frame.width, 44.0)
        entryButton.tap()
        XCTAssertTrue(app.navigationBars["截图记金额"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func tapFixture(_ id: String, in app: XCUIApplication) {
        let button = app.buttons["screenshot.debugFixture.\(id)"]
        scrollToElement(button, in: app, direction: .down, maxSwipes: 10)
        if !button.isHittable {
            scrollToElement(button, in: app, direction: .up, maxSwipes: 10)
        }
        XCTAssertTrue(button.waitForExistence(timeout: 5), "Fixture button \(id) must exist")
        button.tap()
    }

    @MainActor
    private func clearAndEnterText(_ text: String, into field: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        if let currentValue = field.value as? String, !currentValue.isEmpty {
            let deleteString = String(repeating: XCUIKeyboardKey.delete.rawValue, count: currentValue.count + 2)
            field.typeText(deleteString)
        }
        field.typeText(text)
    }

    private func assertTouchTarget(_ element: XCUIElement, named name: String) {
        XCTAssertTrue(element.waitForExistence(timeout: 5), "\(name) must exist")
        XCTAssertGreaterThanOrEqual(element.frame.height, 44.0, "\(name) height must be >= 44pt")
        XCTAssertGreaterThanOrEqual(element.frame.width, 44.0, "\(name) width must be >= 44pt")
    }

    @MainActor
    private func assertHorizontallyUnclipped(_ element: XCUIElement, named name: String, in app: XCUIApplication) {
        let windowFrame = app.windows.firstMatch.frame
        XCTAssertGreaterThanOrEqual(element.frame.minX, windowFrame.minX - 2, "\(name) clipped on leading edge")
        XCTAssertLessThanOrEqual(element.frame.maxX, windowFrame.maxX + 2, "\(name) clipped on trailing edge")
    }

    private func leftMarginBrightness(of image: UIImage) -> Double? {
        guard let cgImage = image.cgImage else { return nil }
        let width = cgImage.width
        let height = cgImage.height
        guard width > 8, height > 8 else { return nil }
        let bytesPerPixel = 4
        var pixels = [UInt8](repeating: 0, count: width * height * bytesPerPixel)
        let drew = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let baseAddress = buffer.baseAddress,
                  let context = CGContext(
                    data: baseAddress,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: width * bytesPerPixel,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else {
                return false
            }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drew else { return nil }
        let x = min(4, width - 1)
        var total = 0.0
        var samples = 0
        for y in stride(from: 0, to: height, by: max(1, height / 64)) {
            let offset = (y * width + x) * bytesPerPixel
            total += (Double(pixels[offset]) + Double(pixels[offset + 1]) + Double(pixels[offset + 2])) / 3.0 / 255.0
            samples += 1
        }
        return samples > 0 ? total / Double(samples) : nil
    }

    @MainActor
    private func verifyAndDismissSystemPhotosPicker(in app: XCUIApplication) {
        let pickerButton = app.buttons["screenshot.pickerButton"]
        assertTouchTarget(pickerButton, named: "screenshot.pickerButton")
        pickerButton.tap()

        // The real system PhotosPicker presents an out-of-process / system photo picker sheet
        // (Cancel / 取消 / Close button or Photos picker navigation bar). Wait for it to appear
        // and dismiss cleanly without ever selecting or reading any real user album photo.
        let cancelCandidates: [XCUIElement] = [
            app.buttons["取消"],
            app.buttons["Cancel"],
            app.navigationBars.buttons["取消"],
            app.navigationBars.buttons["Cancel"],
            app.buttons["关闭"],
            app.buttons["Close"]
        ]
        var presented = false
        var dismissButton: XCUIElement?
        let deadline = Date().addingTimeInterval(8.0)
        while Date() < deadline {
            if let found = cancelCandidates.first(where: { $0.exists && $0.isHittable }) {
                presented = true
                dismissButton = found
                break
            }
            if !app.navigationBars["截图记金额"].isHittable {
                presented = true
                if let anyCancel = cancelCandidates.first(where: { $0.exists }) {
                    dismissButton = anyCancel
                    break
                }
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTAssertTrue(presented, "Tapping screenshot.pickerButton must present the real system PhotosPicker sheet")
        saveScreenshot("ac4_00_real_photos_picker")

        if let dismissButton, dismissButton.isHittable {
            dismissButton.tap()
        } else {
            // Fallback interactive sheet dismissal (swipe down from top of picker sheet).
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
        XCTAssertTrue(
            app.buttons["screenshot.pickerButton"].waitForExistence(timeout: 8),
            "Dismissing PhotosPicker must return cleanly to ScreenshotExtractScreen"
        )
    }

    // MARK: - AC4 Full End-to-End Flow

    @MainActor
    func testAC4_FullFlowPickEvidenceConfirmEditRestartDuplicateDifferentBlurryAndDenied() throws {
        // Session 1: Verify real PhotosPicker presentation & clean dismissal -> pick synthetic
        // receipt A (原价 300 / 实付 268) -> verify single-box highlight switching -> confirm 268
        // -> edit to 286 -> open Entry Detail and verify PA-05 expense candidate & receipt.
        let app1 = makeApp(resetStore: true)
        app1.launch()
        openScreenshotScreen(in: app1)

        // 0. Real single-image PhotosPicker button presents system sheet and dismisses cleanly.
        verifyAndDismissSystemPhotosPicker(in: app1)

        // 1. Pick synthetic 1080p receipt A (原价 300 / 实付 268).
        tapFixture("receipt-a", in: app1)

        let actualCandidate = app1.buttons["screenshot.candidate.actual_paid.26800"]
        scrollToElement(actualCandidate, in: app1, direction: .up, maxSwipes: 10)
        XCTAssertTrue(actualCandidate.waitForExistence(timeout: 12), "实付 ¥268.00 candidate must appear")
        XCTAssertTrue(actualCandidate.isSelected, "实付 ¥268.00 must be pre-selected")

        let originalCandidate = app1.buttons["screenshot.candidate.original_price.30000"]
        scrollToElement(originalCandidate, in: app1, direction: .up, maxSwipes: 6)
        XCTAssertTrue(originalCandidate.waitForExistence(timeout: 5), "原价 ¥300.00 candidate must also appear")

        // Verify tapping 原价 switches highlight exclusively to 原价, then switch back to 实付.
        originalCandidate.tap()
        XCTAssertTrue(originalCandidate.isSelected, "原价 ¥300.00 must become selected")
        XCTAssertFalse(actualCandidate.isSelected, "实付 ¥268.00 must deselect when 原价 is tapped")
        let originalBox = app1.otherElements["screenshot.evidenceBox.original_price.30000"]
        let actualBox = app1.otherElements["screenshot.evidenceBox.actual_paid.26800"]
        if originalBox.exists && actualBox.exists {
            XCTAssertEqual(originalBox.value as? String, "已选")
            XCTAssertEqual(actualBox.value as? String, "未选")
        }
        actualCandidate.tap()
        XCTAssertTrue(actualCandidate.isSelected, "实付 ¥268.00 must re-select")
        XCTAssertFalse(originalCandidate.isSelected, "原价 ¥300.00 must deselect")
        saveScreenshot("ac4_01_evidence_300_268")

        // 2. Confirm 268 -> creates 1 PA-05 expense candidate.
        let confirmButton = app1.buttons["screenshot.confirmCandidateButton"]
        scrollToElement(confirmButton, in: app1, direction: .up, maxSwipes: 8)
        assertTouchTarget(confirmButton, named: "screenshot.confirmCandidateButton")
        confirmButton.tap()

        let savedAmount = app1.staticTexts["screenshot.savedAmountValue"]
        scrollToElement(savedAmount, in: app1, direction: .up, maxSwipes: 8)
        XCTAssertTrue(savedAmount.waitForExistence(timeout: 8))
        XCTAssertEqual(savedAmount.label, "¥268.00")
        saveScreenshot("ac4_02_confirmed_268")

        // 3. Edit confirmed amount 268 -> 286.
        let editButton = app1.buttons["screenshot.editAmountButton"]
        scrollToElement(editButton, in: app1, direction: .up, maxSwipes: 8)
        assertTouchTarget(editButton, named: "screenshot.editAmountButton")
        editButton.tap()

        let editField = app1.textFields["screenshot.editAmountInput"]
        scrollToElement(editField, in: app1, direction: .up, maxSwipes: 6)
        clearAndEnterText("286", into: editField, in: app1)

        let saveEditButton = app1.buttons["screenshot.saveEditedAmountButton"]
        scrollToElement(saveEditButton, in: app1, direction: .up, maxSwipes: 6)
        assertTouchTarget(saveEditButton, named: "screenshot.saveEditedAmountButton")
        saveEditButton.tap()

        scrollToElement(savedAmount, in: app1, direction: .down, maxSwipes: 6)
        XCTAssertTrue(savedAmount.waitForExistence(timeout: 5))
        XCTAssertEqual(savedAmount.label, "¥286.00")
        saveScreenshot("ac4_03_edited_286")

        // 3b. Open EntryDetailScreen and verify PA-05 expense candidate & confirmation receipt exist.
        let openDetailButton = app1.buttons["screenshot.openEntryDetailButton"]
        scrollToElement(openDetailButton, in: app1, direction: .up, maxSwipes: 8)
        assertTouchTarget(openDetailButton, named: "screenshot.openEntryDetailButton")
        openDetailButton.tap()

        XCTAssertTrue(app1.navigationBars["记录详情"].waitForExistence(timeout: 5), "Must navigate to EntryDetailScreen")
        let detailValue = app1.staticTexts["detail.localResult.expense_candidate.value"]
        scrollToElement(detailValue, in: app1, direction: .up, maxSwipes: 10)
        XCTAssertTrue(detailValue.waitForExistence(timeout: 5), "PA-05 expense candidate must appear in EntryDetailScreen")
        XCTAssertEqual(detailValue.label, "¥286.00")

        let receiptTitle = app1.staticTexts["detail.localReceipt.title"]
        scrollToElement(receiptTitle, in: app1, direction: .up, maxSwipes: 8)
        XCTAssertTrue(receiptTitle.waitForExistence(timeout: 5), "PA-05 local confirmation receipt must appear in EntryDetailScreen")
        XCTAssertTrue(app1.staticTexts["detail.localReceipt.confirmedCount"].exists)
        XCTAssertTrue(app1.staticTexts["detail.localReceipt.items"].exists)
        saveScreenshot("ac4_03b_entry_detail_pa05_receipt")

        app1.navigationBars["记录详情"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app1.navigationBars["截图记金额"].waitForExistence(timeout: 5))

        app1.terminate()

        // Session 2 (cold restart): verify 286 persisted, duplicate re-selection opens existing record,
        // different image same price adds independently, blurry has no auto amount, injection ignored, denied creates zero.
        let app2 = makeApp(resetStore: false)
        app2.launch()
        openScreenshotScreen(in: app2)

        // 4. Re-select EXACT SAME receipt A -> opens existing edited 286 record without creating duplicate.
        tapFixture("receipt-a", in: app2)

        let statusBanner = app2.staticTexts["screenshot.statusBanner"]
        XCTAssertTrue(statusBanner.waitForExistence(timeout: 8))
        XCTAssertEqual(statusBanner.label, "这张截图已提取过，已打开原有记录")

        let reopenedAmount = app2.staticTexts["screenshot.savedAmountValue"]
        scrollToElement(reopenedAmount, in: app2, direction: .up, maxSwipes: 8)
        XCTAssertTrue(reopenedAmount.waitForExistence(timeout: 5))
        XCTAssertEqual(reopenedAmount.label, "¥286.00", "Edited amount 286 must survive cold restart")

        let recentCount = app2.staticTexts["screenshot.recentCount"]
        scrollToElement(recentCount, in: app2, direction: .up, maxSwipes: 8)
        XCTAssertTrue(recentCount.waitForExistence(timeout: 5))
        XCTAssertEqual(recentCount.label, "共 1 条", "Duplicate selection must NOT create a second record")
        saveScreenshot("ac4_04_restart_duplicate_286")

        // 5. Select DIFFERENT receipt B (also 实付 268) -> adds independently (count becomes 2).
        tapFixture("receipt-b", in: app2)
        let confirmB = app2.buttons["screenshot.confirmCandidateButton"]
        scrollToElement(confirmB, in: app2, direction: .up, maxSwipes: 10)
        XCTAssertTrue(confirmB.waitForExistence(timeout: 12), "Different image with same price must offer fresh confirmation")
        confirmB.tap()

        scrollToElement(recentCount, in: app2, direction: .up, maxSwipes: 10)
        XCTAssertTrue(recentCount.waitForExistence(timeout: 8))
        XCTAssertEqual(recentCount.label, "共 2 条", "Different image with same price must add independently")
        saveScreenshot("ac4_05_different_image_same_price")

        // 6. Select BLURRY receipt -> no auto amount, confirm candidate button absent, count stays 2.
        tapFixture("blurry", in: app2)
        let uncertainMsg = app2.staticTexts["screenshot.uncertainMessage"]
        scrollToElement(uncertainMsg, in: app2, direction: .up, maxSwipes: 10)
        XCTAssertTrue(uncertainMsg.waitForExistence(timeout: 10))
        XCTAssertTrue(app2.staticTexts["screenshot.noAutoAmountNotice"].exists)
        XCTAssertFalse(app2.buttons["screenshot.confirmCandidateButton"].exists)
        saveScreenshot("ac4_06_blurry_no_auto_amount")

        // 7. Select PROMPT-INJECTION receipt -> instruction flagged & ignored, 500 not extracted.
        tapFixture("injection", in: app2)
        let ignoredBanner = app2.staticTexts["screenshot.ignoredInstructionsBanner"]
        scrollToElement(ignoredBanner, in: app2, direction: .down, maxSwipes: 6)
        if !ignoredBanner.exists {
            scrollToElement(ignoredBanner, in: app2, direction: .up, maxSwipes: 6)
        }
        XCTAssertTrue(ignoredBanner.waitForExistence(timeout: 12))
        XCTAssertFalse(app2.buttons["screenshot.candidate.generic_amount.50000"].exists)
        saveScreenshot("ac4_07_prompt_injection_ignored")

        // 8. Permission denied -> zero new records saved, clear privacy notice shown.
        tapFixture("denied", in: app2)
        let deniedMsg = app2.staticTexts["screenshot.permissionDeniedMessage"]
        scrollToElement(deniedMsg, in: app2, direction: .up, maxSwipes: 8)
        XCTAssertTrue(deniedMsg.waitForExistence(timeout: 5))
        scrollToElement(recentCount, in: app2, direction: .up, maxSwipes: 8)
        XCTAssertEqual(recentCount.label, "共 2 条", "Denied permission must add zero records")
        saveScreenshot("ac4_08_permission_denied")
    }

    // MARK: - Accessibility Large Text (AX5) Light & Dark

    @MainActor
    func testAX_LargeTextLightModeScreenshotUsable() throws {
        let app = makeApp(resetStore: true)
        app.launch()
        openScreenshotScreen(in: app)

        let picker = app.buttons["screenshot.pickerButton"]
        assertTouchTarget(picker, named: "screenshot.pickerButton")
        assertHorizontallyUnclipped(picker, named: "screenshot.pickerButton", in: app)

        tapFixture("receipt-a", in: app)
        let actualCandidate = app.buttons["screenshot.candidate.actual_paid.26800"]
        scrollToElement(actualCandidate, in: app, direction: .up, maxSwipes: 14)
        assertTouchTarget(actualCandidate, named: "actualCandidate")
        assertHorizontallyUnclipped(actualCandidate, named: "actualCandidate", in: app)

        let confirm = app.buttons["screenshot.confirmCandidateButton"]
        scrollToElement(confirm, in: app, direction: .up, maxSwipes: 10)
        assertTouchTarget(confirm, named: "confirmCandidateButton")
        assertHorizontallyUnclipped(confirm, named: "confirmCandidateButton", in: app)
        saveScreenshot("ax5_light_screenshot")
    }

    @MainActor
    func testAX_LargeTextDarkModeScreenshotUsable() throws {
        let app = makeApp(resetStore: true)
        app.launch()
        openScreenshotScreen(in: app)

        if let brightness = leftMarginBrightness(of: XCUIScreen.main.screenshot().image) {
            XCTAssertLessThan(brightness, 0.35, "Expected dark mode background (brightness=\(brightness))")
        }

        let picker = app.buttons["screenshot.pickerButton"]
        assertTouchTarget(picker, named: "screenshot.pickerButton")
        assertHorizontallyUnclipped(picker, named: "screenshot.pickerButton", in: app)

        tapFixture("receipt-a", in: app)
        let confirm = app.buttons["screenshot.confirmCandidateButton"]
        scrollToElement(confirm, in: app, direction: .up, maxSwipes: 14)
        assertTouchTarget(confirm, named: "confirmCandidateButton")
        assertHorizontallyUnclipped(confirm, named: "confirmCandidateButton", in: app)
        confirm.tap()

        let savedAmount = app.staticTexts["screenshot.savedAmountValue"]
        scrollToElement(savedAmount, in: app, direction: .up, maxSwipes: 12)
        XCTAssertTrue(savedAmount.waitForExistence(timeout: 8))
        XCTAssertEqual(savedAmount.label, "¥268.00")
        saveScreenshot("ax5_dark_screenshot")
    }
}
