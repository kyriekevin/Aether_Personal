import XCTest
import UIKit

/// PA-31: Weekly / monthly / custom stage review, source drill-down, live updates on edit/undo
/// and revert, half-open custom range, visibility/curation shareable exclusion, offline usability,
/// and AX5 Light/Dark accessibility verification through the real app UI.
final class StageReviewUITests: XCTestCase {
    private var sandboxDir: URL!
    private var storePath: String!
    private var fixtureDir: URL!

    private struct PhotoFixtureManifest: Codable {
        var version: Int = 1
        var assets: [PhotoFixtureAsset]
    }

    private struct PhotoFixtureAsset: Codable {
        let localIdentifier: String
        let creationDate: String?
        let pixelWidth: Int
        let pixelHeight: Int
        let isFavorite: Bool
        let file: String
    }

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
        let name = "personal-pa31-uitest-\(UUID().uuidString)"
        sandboxDir = FileManager.default.temporaryDirectory.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: sandboxDir, withIntermediateDirectories: true)
        storePath = sandboxDir.appendingPathComponent("personal.sqlite").path
        fixtureDir = sandboxDir.appendingPathComponent("PhotoFixture", isDirectory: true)
        try FileManager.default.createDirectory(at: fixtureDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let sandboxDir {
            try? FileManager.default.removeItem(at: sandboxDir)
        }
        try super.tearDownWithError()
    }

    // MARK: - Helpers

    private func setupAuthorizedPhotoFixture(days: [(id: String, iso: String, color: UIColor)]) throws {
        try Data("authorized".utf8).write(
            to: fixtureDir.appendingPathComponent("authorization.txt"),
            options: [.atomic]
        )
        var assets: [PhotoFixtureAsset] = []
        for item in days {
            let fileName = "\(item.id).png"
            let png = PhotoTestImages.solidPNG(color: item.color, width: 640, height: 480)
            try png.write(to: fixtureDir.appendingPathComponent(fileName), options: [.atomic])
            assets.append(
                PhotoFixtureAsset(
                    localIdentifier: item.id,
                    creationDate: item.iso,
                    pixelWidth: 640,
                    pixelHeight: 480,
                    isFavorite: false,
                    file: fileName
                )
            )
        }
        let manifest = PhotoFixtureManifest(assets: assets)
        let data = try JSONEncoder().encode(manifest)
        try data.write(to: fixtureDir.appendingPathComponent("manifest.json"), options: [.atomic])
    }

    private func setupDeniedPhotoFixture() throws {
        try Data("denied".utf8).write(
            to: fixtureDir.appendingPathComponent("authorization.txt"),
            options: [.atomic]
        )
        let manifest = PhotoFixtureManifest(assets: [])
        let data = try JSONEncoder().encode(manifest)
        try data.write(to: fixtureDir.appendingPathComponent("manifest.json"), options: [.atomic])
    }

    @MainActor
    private func makeApp(
        resetStore: Bool = false,
        fixedClock: String = "2026-12-26T12:34:00+08:00",
        tz: String = "Asia/Shanghai",
        extraArgs: [String] = []
    ) -> XCUIApplication {
        let app = XCUIApplication()
        var args: [String] = [
            "--personal-store-path", storePath,
            "--personal-photo-fixture-dir", fixtureDir.path,
            "--personal-fixed-clock", fixedClock,
            "--personal-fixed-tz", tz
        ]
        if resetStore {
            args.append("--personal-reset-store")
        }
        args.append(contentsOf: extraArgs)
        app.launchArguments = args
        return app
    }

    @MainActor
    private func saveScreenshotIfRequested(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["PA31_EVIDENCE_DIR"], !dir.isEmpty else { return }
        let url = URL(fileURLWithPath: dir).appendingPathComponent("\(name).png")
        let data = XCUIScreen.main.screenshot().pngRepresentation
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url)
    }

    @MainActor
    private func openReview(in app: XCUIApplication) {
        let entry = app.buttons["timeline.openReview"].firstMatch
        scrollToElement(entry, in: app, direction: .down, maxSwipes: 4)
        XCTAssertTrue(entry.waitForExistence(timeout: 8), "时光页必须提供「回顾」入口")
        entry.tap()
        XCTAssertTrue(app.navigationBars["回顾"].waitForExistence(timeout: 8), "回顾页应打开")
    }

    @MainActor
    private func submitEntry(_ text: String, useYesterday: Bool = false, in app: XCUIApplication) {
        let editor = app.textViews["timeline.composer.input"]
        scrollToElement(editor, in: app, direction: .down, maxSwipes: 5)
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        enterText(text, into: editor, in: app)
        if useYesterday {
            let occBtn = app.buttons["timeline.composer.occurrenceButton"]
            XCTAssertTrue(occBtn.waitForExistence(timeout: 5))
            occBtn.tap()
            let dateOnly = app.buttons["occurrence.precision.date_only"]
            XCTAssertTrue(dateOnly.waitForExistence(timeout: 5))
            dateOnly.tap()
            let yesterday = app.buttons["occurrence.yesterday"]
            XCTAssertTrue(yesterday.waitForExistence(timeout: 5))
            yesterday.tap()
            let confirm = app.buttons["occurrence.confirm"]
            XCTAssertTrue(confirm.waitForExistence(timeout: 5))
            confirm.tap()
        }
        let save = app.buttons["timeline.composer.saveButton"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        save.tap()
        XCTAssertTrue(app.buttons.matching(identifier: "timeline.entry.card").firstMatch.waitForExistence(timeout: 8))
    }

    @MainActor
    private func openEntryDetail(containing snippet: String, in app: XCUIApplication) {
        let card = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", snippet)).firstMatch
        scrollToElement(card, in: app, direction: .up, maxSwipes: 6)
        XCTAssertTrue(card.waitForExistence(timeout: 8), "Expected timeline entry containing '\(snippet)'")
        card.tap()
        XCTAssertTrue(app.navigationBars["记录详情"].waitForExistence(timeout: 8))
    }

    @MainActor
    private func addAndConfirmLocalResults(
        expenseYuan: String?,
        coffeeCups: Int?,
        promiseText: String?,
        in app: XCUIApplication
    ) {
        let addBtn = app.buttons["detail.localResults.addButton"]
        scrollToElement(addBtn, in: app, direction: .up, maxSwipes: 8)
        XCTAssertTrue(addBtn.waitForExistence(timeout: 8))
        addBtn.tap()

        if let expenseYuan {
            let field = app.textFields["localResultEditor.expense.amount"]
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            enterText(expenseYuan, into: field, in: app)
        } else {
            let toggle = app.switches["localResultEditor.include.expense_candidate"]
            if toggle.waitForExistence(timeout: 3), (toggle.value as? String) == "1" {
                toggle.tap()
            }
        }

        if let coffeeCups {
            let stepper = app.steppers["localResultEditor.coffee.cups"]
            scrollToElement(stepper, in: app, direction: .up, maxSwipes: 4)
            XCTAssertTrue(stepper.waitForExistence(timeout: 5))
            if coffeeCups > 1 {
                let inc = stepper.buttons.element(boundBy: 1)
                for _ in 1..<coffeeCups {
                    inc.tap()
                }
            }
        } else {
            let toggle = app.switches["localResultEditor.include.coffee"]
            scrollToElement(toggle, in: app, direction: .up, maxSwipes: 4)
            if toggle.waitForExistence(timeout: 3), (toggle.value as? String) == "1" {
                toggle.tap()
            }
        }

        if let promiseText {
            let field = app.textFields["localResultEditor.promise.text"]
            scrollToElement(field, in: app, direction: .up, maxSwipes: 4)
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            enterText(promiseText, into: field, in: app)
        } else {
            let toggle = app.switches["localResultEditor.include.promise"]
            scrollToElement(toggle, in: app, direction: .up, maxSwipes: 4)
            if toggle.waitForExistence(timeout: 3), (toggle.value as? String) == "1" {
                toggle.tap()
            }
        }

        let saveSheet = app.buttons["localResultEditor.confirm"]
        XCTAssertTrue(saveSheet.waitForExistence(timeout: 5))
        saveSheet.tap()

        let confirmBtn = app.buttons["detail.localResults.confirmButton"]
        scrollToElement(confirmBtn, in: app, direction: .up, maxSwipes: 8)
        XCTAssertTrue(confirmBtn.waitForExistence(timeout: 8))
        confirmBtn.tap()
        XCTAssertTrue(app.staticTexts["detail.localReceipt.title"].waitForExistence(timeout: 8))
    }

    @MainActor
    private func navigateBack(in app: XCUIApplication) {
        let backButton = app.navigationBars.buttons.element(boundBy: 0)
        XCTAssertTrue(backButton.waitForExistence(timeout: 5))
        backButton.tap()
    }

    @MainActor
    private func assertUsableControl(_ element: XCUIElement, name: String, in app: XCUIApplication) {
        XCTAssertTrue(element.waitForExistence(timeout: 8), "\(name) must exist")
        XCTAssertTrue(element.isHittable, "\(name) must be hittable")
        XCTAssertGreaterThanOrEqual(element.frame.height, 44.0, "\(name) height must be >= 44pt")
        XCTAssertGreaterThanOrEqual(element.frame.width, 44.0, "\(name) width must be >= 44pt")
        let windowFrame = app.windows.firstMatch.frame
        XCTAssertGreaterThanOrEqual(element.frame.minX, windowFrame.minX - 1, "\(name) must not be clipped on leading edge")
        XCTAssertLessThanOrEqual(element.frame.maxX, windowFrame.maxX + 1, "\(name) must not be clipped on trailing edge")
        XCTAssertGreaterThanOrEqual(element.frame.minY, windowFrame.minY - 1, "\(name) must not be clipped on top edge")
        XCTAssertLessThanOrEqual(element.frame.maxY, windowFrame.maxY + 1, "\(name) must not be clipped on bottom edge")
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
        var total = 0.0
        var count = 0
        let sampleX = min(3, width - 1)
        for y in stride(from: height / 4, to: (height * 3) / 4, by: max(1, height / 64)) {
            let offset = (y * width + sampleX) * bytesPerPixel
            let r = Double(pixels[offset]) / 255.0
            let g = Double(pixels[offset + 1]) / 255.0
            let b = Double(pixels[offset + 2]) / 255.0
            total += (r + g + b) / 3.0
            count += 1
        }
        return count > 0 ? total / Double(count) : nil
    }

    // MARK: - AC1 + AC2 + AC4: Weekly review, daily photo, source drill-down, live edit/undo & revert restore, offline AI notice

    @MainActor
    func testAC1_AC2_AC4_WeeklyReviewSourceDrillDownEditUndoRevertAndPhotosOffline() throws {
        try setupAuthorizedPhotoFixture(days: [
            (id: "pa31-photo-26", iso: "2026-12-26T12:30:00+08:00", color: .systemIndigo)
        ])

        let app = makeApp(resetStore: true)
        app.launch()
        XCTAssertTrue(app.staticTexts["时光"].waitForExistence(timeout: 8))

        // 1. Record lunch on 2026-12-26 with expense ¥286, coffee 1 cup, promise -> promoted & completed!
        submitEntry("午饭我付了 286，另喝一杯冰美式，今晚把照片发给朋友", in: app)
        openEntryDetail(containing: "午饭我付了 286", in: app)
        addAndConfirmLocalResults(expenseYuan: "286", coffeeCups: 1, promiseText: "今晚把照片发给朋友", in: app)

        // Promote promise to matter & mark it completed
        let followUpBtn = app.buttons["detail.localResult.promise.followUpButton"]
        scrollToElement(followUpBtn, in: app, direction: .up, maxSwipes: 8)
        XCTAssertTrue(followUpBtn.waitForExistence(timeout: 8))
        followUpBtn.tap()
        XCTAssertTrue(app.navigationBars["事项详情"].waitForExistence(timeout: 8))
        let completeBtn = app.buttons["matter.action.completeButton"]
        scrollToElement(completeBtn, in: app, direction: .up, maxSwipes: 6)
        XCTAssertTrue(completeBtn.waitForExistence(timeout: 8))
        completeBtn.tap()
        let confirmComplete = app.buttons["matter.complete.confirmButton"]
        XCTAssertTrue(confirmComplete.waitForExistence(timeout: 5))
        confirmComplete.tap()
        XCTAssertTrue(app.staticTexts["matter.detail.state"].waitForExistence(timeout: 8))
        // Back to EntryDetailScreen -> Back to TimelineScreen
        navigateBack(in: app)
        XCTAssertTrue(app.navigationBars["记录详情"].waitForExistence(timeout: 8))
        navigateBack(in: app)
        XCTAssertTrue(app.staticTexts["时光"].waitForExistence(timeout: 8))

        // 2. Record a book purchase on yesterday (2026-12-25) with expense ¥79
        submitEntry("买了一本设计书 79 元", useYesterday: true, in: app)
        openEntryDetail(containing: "买了一本设计书 79 元", in: app)
        addAndConfirmLocalResults(expenseYuan: "79", coffeeCups: nil, promiseText: nil, in: app)
        navigateBack(in: app)
        XCTAssertTrue(app.staticTexts["时光"].waitForExistence(timeout: 8))

        // 3. Open ReviewScreen -> verify AC1 weekly review (2026-12-21 至 2026-12-27) + 4 metrics + offline AI + photo
        openReview(in: app)
        XCTAssertTrue(app.staticTexts["review.stage.rangeTitle"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["review.stage.rangeTitle"].label, "2026-12-21 至 2026-12-27")
        XCTAssertTrue(app.staticTexts["review.stage.halfOpenRange"].label.contains("[2026-12-21, 2026-12-28)"))
        XCTAssertEqual(app.staticTexts["review.stage.metricsTitle"].label, "自动统计")

        let spendCard = app.buttons["review.metric.spend_candidate_total"]
        let coffeeCard = app.buttons["review.metric.coffee_cups"]
        let commitCard = app.buttons["review.metric.completed_commitments"]
        let daysCard = app.buttons["review.metric.recorded_days"]
        XCTAssertTrue(spendCard.waitForExistence(timeout: 8))
        XCTAssertTrue(spendCard.label.contains("¥365.00"), "Expected ¥365.00, got \(spendCard.label)")
        XCTAssertTrue((spendCard.value as? String)?.contains("36500 分") == true, "Expected 36500 分 in value")
        XCTAssertTrue(coffeeCard.label.contains("1 杯"), "Expected 1 杯, got \(coffeeCard.label)")
        XCTAssertTrue(commitCard.label.contains("1 项"), "Expected 1 项, got \(commitCard.label)")
        XCTAssertTrue(daysCard.label.contains("2 天"), "Expected 2 天, got \(daysCard.label)")
        saveScreenshotIfRequested("ac4_01_weekly_review_overview")

        // Verify offline AI narrative card & daily representative photo
        let aiStatus = app.staticTexts["review.ai.status"]
        scrollToElement(aiStatus, in: app, direction: .up, maxSwipes: 6)
        XCTAssertTrue(aiStatus.waitForExistence(timeout: 8))
        XCTAssertTrue(aiStatus.label.contains("未接入模型（离线完整可用）"))

        let photoImg = app.images["review.photo.image"].firstMatch
        scrollToElement(photoImg, in: app, direction: .up, maxSwipes: 6)
        XCTAssertTrue(photoImg.waitForExistence(timeout: 10), "含照片时应显示每日代表照片")
        saveScreenshotIfRequested("ac4_02_weekly_review_ai_and_photo")

        // 4. AC2: Drill down from spend metric -> inspect source basis -> open entry -> edit date to undated -> verify live drop -> revert -> verify restore!
        scrollToElement(spendCard, in: app, direction: .down, maxSwipes: 8)
        spendCard.tap()
        XCTAssertTrue(app.staticTexts["review.sources.basis"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["review.sources.metricValue"].label.contains("¥365.00"))
        XCTAssertTrue(app.buttons["review.sourceRow.0"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["review.sourceRow.1"].exists)
        saveScreenshotIfRequested("ac4_03_source_drilldown_before_edit")

        // Open first source row (2026-12-26 lunch entry)
        app.buttons["review.sourceRow.0"].tap()
        XCTAssertTrue(app.navigationBars["记录详情"].waitForExistence(timeout: 8))

        // Move lunch entry to undated -> drops ¥286, 1 cup, 1 completed commitment, and 1 recorded day from weekly review
        let editDateBtn = app.buttons["detail.editDateButton"]
        scrollToElement(editDateBtn, in: app, direction: .up, maxSwipes: 6)
        editDateBtn.tap()
        let undatedBtn = app.buttons["occurrence.precision.undated"]
        XCTAssertTrue(undatedBtn.waitForExistence(timeout: 5))
        undatedBtn.tap()
        app.buttons["occurrence.confirm"].tap()
        XCTAssertTrue(app.buttons["detail.undoButton"].waitForExistence(timeout: 8))

        // Navigate back to source drill-down sheet -> spend immediately updated to ¥79.00!
        navigateBack(in: app)
        XCTAssertTrue(app.staticTexts["review.sources.metricValue"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["review.sources.metricValue"].label, "¥79.00")
        saveScreenshotIfRequested("ac4_04_source_drilldown_after_edit")

        // Close sheet and confirm ReviewScreen numbers AND daily cards updated live (coffee & commitments show 暂无记录, not 0!)
        app.buttons["review.sources.close"].tap()
        XCTAssertTrue(spendCard.waitForExistence(timeout: 8))
        XCTAssertTrue(spendCard.label.contains("¥79.00"))
        XCTAssertTrue(coffeeCard.label.contains("暂无记录"))
        XCTAssertTrue(commitCard.label.contains("暂无记录"))
        XCTAssertTrue(daysCard.label.contains("1 天"))

        // Verify ReviewScreen daily cards refreshed live without exiting ReviewScreen (moved-to-undated lunch no longer shown under 2026-12-26)
        XCTAssertFalse(
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "午饭我付了 286")).firstMatch.exists,
            "Daily card text on ReviewScreen must refresh live after closing source sheet"
        )

        // Reopen lunch entry from Timeline (undated section) and tap 撤销修正 -> verify ReviewScreen restores!
        navigateBack(in: app)
        XCTAssertTrue(app.staticTexts["时光"].waitForExistence(timeout: 8))
        let undatedSection = app.staticTexts["timeline.undated.title"]
        scrollToElement(undatedSection, in: app, direction: .up, maxSwipes: 8)
        let lunchCard = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "午饭我付了 286")).firstMatch
        scrollToElement(lunchCard, in: app, direction: .up, maxSwipes: 6)
        XCTAssertTrue(lunchCard.waitForExistence(timeout: 8))
        lunchCard.tap()
        XCTAssertTrue(app.navigationBars["记录详情"].waitForExistence(timeout: 8))
        let undoCorrection = app.buttons["detail.undoButton"]
        scrollToElement(undoCorrection, in: app, direction: .up, maxSwipes: 6)
        XCTAssertTrue(undoCorrection.waitForExistence(timeout: 8))
        undoCorrection.tap()
        navigateBack(in: app)

        // Return to ReviewScreen -> all 4 metrics restored to ¥365.00, 1 杯, 1 项, 2 天!
        openReview(in: app)
        XCTAssertTrue(spendCard.waitForExistence(timeout: 8))
        XCTAssertTrue(spendCard.label.contains("¥365.00"), "Reverting correction must restore ¥365.00")
        XCTAssertTrue(coffeeCard.label.contains("1 杯"))
        XCTAssertTrue(commitCard.label.contains("1 项"))
        XCTAssertTrue(daysCard.label.contains("2 天"))
        saveScreenshotIfRequested("ac4_05_weekly_review_restored")

        // Verify monthly preset + prevPeriod / nextPeriod shifting through real UI
        let monthlyPreset = app.buttons["review.stage.preset.monthly"]
        scrollToElement(monthlyPreset, in: app, direction: .down, maxSwipes: 4)
        XCTAssertTrue(monthlyPreset.waitForExistence(timeout: 8))
        monthlyPreset.tap()
        XCTAssertEqual(app.staticTexts["review.stage.rangeTitle"].label, "2026年12月")
        XCTAssertTrue(app.staticTexts["review.stage.halfOpenRange"].label.contains("[2026-12-01, 2027-01-01)"))
        XCTAssertTrue(spendCard.label.contains("¥365.00"))

        let prevPeriod = app.buttons["review.stage.prevPeriod"]
        XCTAssertTrue(prevPeriod.waitForExistence(timeout: 5))
        prevPeriod.tap()
        XCTAssertEqual(app.staticTexts["review.stage.rangeTitle"].label, "2026年11月")
        XCTAssertTrue(spendCard.label.contains("暂无支出记录"))

        let nextPeriod = app.buttons["review.stage.nextPeriod"]
        XCTAssertTrue(nextPeriod.waitForExistence(timeout: 5))
        nextPeriod.tap()
        XCTAssertEqual(app.staticTexts["review.stage.rangeTitle"].label, "2026年12月")
        XCTAssertTrue(spendCard.label.contains("¥365.00"))
    }

    // MARK: - AC3: Custom half-open stage [2026-12-24, 2026-12-26) + hidden/privateOnly excluded in shareable mode + cold restart

    @MainActor
    func testAC3_CustomHalfOpenRangeAndVisibilityCurationShareableExclusionAcrossRestart() throws {
        try setupDeniedPhotoFixture()

        let app = makeApp(resetStore: true)
        app.launch()
        XCTAssertTrue(app.staticTexts["时光"].waitForExistence(timeout: 8))

        // 1. Entry on 2026-12-26 (right-open boundary -> excluded from [2026-12-24, 2026-12-26)) marked shareable
        submitEntry("12月26日右边界记录（应被左闭右开排除）", in: app)
        openEntryDetail(containing: "12月26日右边界记录", in: app)
        let shareBtn26 = app.buttons["detail.reviewSettings.visibility.shareable"]
        scrollToElement(shareBtn26, in: app, direction: .up, maxSwipes: 6)
        shareBtn26.tap()
        addAndConfirmLocalResults(expenseYuan: "286", coffeeCups: nil, promiseText: nil, in: app)
        navigateBack(in: app)

        // 2. Entry on 2026-12-25 marked shareable + featured
        submitEntry("12月25日圣诞聚餐（可分享精选）", useYesterday: true, in: app)
        openEntryDetail(containing: "12月25日圣诞聚餐", in: app)
        let shareBtn25 = app.buttons["detail.reviewSettings.visibility.shareable"]
        scrollToElement(shareBtn25, in: app, direction: .up, maxSwipes: 6)
        shareBtn25.tap()
        let featuredBtn25 = app.buttons["detail.reviewSettings.curation.featured"]
        featuredBtn25.tap()
        addAndConfirmLocalResults(expenseYuan: "180", coffeeCups: 1, promiseText: nil, in: app)
        navigateBack(in: app)

        // 3. Second entry on 2026-12-25 kept privateOnly (仅自己看)
        submitEntry("12月25日私密备忘（仅自己看）", useYesterday: true, in: app)
        openEntryDetail(containing: "12月25日私密备忘", in: app)
        addAndConfirmLocalResults(expenseYuan: "99", coffeeCups: 2, promiseText: nil, in: app)
        navigateBack(in: app)

        // 4. Third entry on 2026-12-25 marked hidden (隐藏)
        submitEntry("12月25日需要隐藏的记录", useYesterday: true, in: app)
        openEntryDetail(containing: "12月25日需要隐藏的记录", in: app)
        let hiddenBtn = app.buttons["detail.reviewSettings.curation.hidden"]
        scrollToElement(hiddenBtn, in: app, direction: .up, maxSwipes: 6)
        hiddenBtn.tap()
        addAndConfirmLocalResults(expenseYuan: "42", coffeeCups: 1, promiseText: nil, in: app)
        navigateBack(in: app)

        // 5. Open ReviewScreen -> verify invalid custom range error clears on Cancel, then apply [2026-12-24, 2026-12-26)
        // Initial weekly activeRange is [2026-12-21, 2026-12-28):
        openReview(in: app)
        let customPreset = app.buttons["review.stage.preset.custom"]
        XCTAssertTrue(customPreset.waitForExistence(timeout: 8))
        customPreset.tap()
        XCTAssertTrue(app.staticTexts["review.customRange.startDayValue"].waitForExistence(timeout: 8))

        // Make endDay == startDay (2026-12-21), tap Apply -> error inside sheet -> Cancel -> no stale error on ReviewScreen
        let endPrevInvalid = app.buttons["review.customRange.endPrevDay"]
        scrollToElement(endPrevInvalid, in: app, direction: .up, maxSwipes: 4)
        for _ in 0..<7 { endPrevInvalid.tap() }
        XCTAssertEqual(app.staticTexts["review.customRange.endDayValue"].label, "2026-12-21")
        app.buttons["review.customRange.apply"].tap()
        XCTAssertTrue(app.staticTexts["review.customRange.error"].waitForExistence(timeout: 5))
        app.buttons["review.customRange.cancel"].tap()
        XCTAssertTrue(app.staticTexts["review.stage.rangeTitle"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["review.stage.error"].exists, "Cancelling custom range sheet must clear stale error")

        // Re-open custom range sheet and apply [2026-12-24, 2026-12-26) (start +3 => 12-24, end -2 => 12-26)
        customPreset.tap()
        XCTAssertTrue(app.staticTexts["review.customRange.startDayValue"].waitForExistence(timeout: 8))

        let startNext = app.buttons["review.customRange.startNextDay"]
        for _ in 0..<3 { startNext.tap() }
        XCTAssertEqual(app.staticTexts["review.customRange.startDayValue"].label, "2026-12-24")

        let endPrev = app.buttons["review.customRange.endPrevDay"]
        scrollToElement(endPrev, in: app, direction: .up, maxSwipes: 4)
        for _ in 0..<2 { endPrev.tap() }
        XCTAssertEqual(app.staticTexts["review.customRange.endDayValue"].label, "2026-12-26")

        app.buttons["review.customRange.apply"].tap()
        XCTAssertTrue(app.staticTexts["review.stage.rangeTitle"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["review.stage.rangeTitle"].label, "2026-12-24 至 2026-12-26（左闭右开）")

        // Personal mode in [2026-12-24, 2026-12-26):
        // 2026-12-26 (¥286) excluded by half-open right boundary; hidden (¥42, 1 cup) excluded!
        // Included: ¥180 (shareable) + ¥99 (private) = ¥279.00, 3 cups, 1 recorded day!
        let spendCard = app.buttons["review.metric.spend_candidate_total"]
        let coffeeCard = app.buttons["review.metric.coffee_cups"]
        XCTAssertTrue(spendCard.waitForExistence(timeout: 8))
        XCTAssertTrue(spendCard.label.contains("¥279.00"), "Personal custom range should be ¥279.00, got \(spendCard.label)")
        XCTAssertTrue(coffeeCard.label.contains("3 杯"), "Personal custom range should be 3 杯, got \(coffeeCard.label)")
        saveScreenshotIfRequested("ac4_06_custom_range_personal")

        // Switch to shareable version -> privateOnly (¥99, 2 cups) & hidden BOTH excluded! Only ¥180.00 & 1 杯!
        let shareableMode = app.buttons["review.stage.mode.shareable"]
        scrollToElement(shareableMode, in: app, direction: .down, maxSwipes: 4)
        shareableMode.tap()
        XCTAssertTrue(spendCard.label.contains("¥180.00"), "Shareable version must exclude privateOnly & hidden; got \(spendCard.label)")
        XCTAssertTrue(coffeeCard.label.contains("1 杯"), "Shareable version coffee must be 1 杯; got \(coffeeCard.label)")
        XCTAssertTrue(app.staticTexts["review.stage.exclusionNotice"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "私密备忘")).firstMatch.exists)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "需要隐藏")).firstMatch.exists)
        saveScreenshotIfRequested("ac4_07_custom_range_shareable")

        // Cold restart verifies persisted visibility & curation
        app.terminate()
        let relaunched = makeApp(resetStore: false)
        relaunched.launch()
        XCTAssertTrue(relaunched.staticTexts["时光"].waitForExistence(timeout: 8))
        openReview(in: relaunched)
        // Weekly view in shareable mode still excludes hidden & privateOnly!
        let relaunchedShareable = relaunched.buttons["review.stage.mode.shareable"]
        XCTAssertTrue(relaunchedShareable.waitForExistence(timeout: 8))
        relaunchedShareable.tap()
        // In weekly shareable mode: Dec 26 (¥286, shareable) + Dec 25 (¥180, shareable) = ¥466.00; private ¥99 & hidden ¥42 excluded!
        let relaunchedSpend = relaunched.buttons["review.metric.spend_candidate_total"]
        XCTAssertTrue(relaunchedSpend.waitForExistence(timeout: 8))
        XCTAssertTrue(relaunchedSpend.label.contains("¥466.00"), "Cold restart shareable weekly must be ¥466.00, got \(relaunchedSpend.label)")
    }

    // MARK: - AX5 Light Mode

    @MainActor
    func testAX_LargeTextLightModeStageReviewUsable() throws {
        try runAXStageReviewCheck(expectDark: false, screenshotPrefix: "ax_light")
    }

    // MARK: - AX5 Dark Mode

    @MainActor
    func testAX_LargeTextDarkModeStageReviewUsable() throws {
        try runAXStageReviewCheck(expectDark: true, screenshotPrefix: "ax_dark")
    }

    @MainActor
    private func scrollUntilFullyVisible(
        _ element: XCUIElement,
        in app: XCUIApplication,
        direction: UITestScrollDirection = .up,
        maxSwipes: Int = 14
    ) {
        let windowFrame = app.windows.firstMatch.frame
        let safeTop = windowFrame.minY + 90
        let safeBottom = windowFrame.maxY - 20
        for _ in 0..<maxSwipes {
            if element.exists && element.isHittable
                && element.frame.minY >= windowFrame.minY
                && element.frame.maxY <= windowFrame.maxY {
                return
            }
            let shouldDragDown: Bool
            if element.exists && element.frame.height > 0 && element.frame.minY < safeTop {
                shouldDragDown = true
            } else if element.exists && element.frame.height > 0 && element.frame.maxY > safeBottom {
                shouldDragDown = false
            } else {
                shouldDragDown = (direction == .down)
            }
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: shouldDragDown ? 0.35 : 0.65))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: shouldDragDown ? 0.65 : 0.35))
            start.press(forDuration: 0.05, thenDragTo: end)
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        }
    }

    @MainActor
    private func runAXStageReviewCheck(expectDark: Bool, screenshotPrefix: String) throws {
        try setupAuthorizedPhotoFixture(days: [
            (id: "pa31-ax-photo", iso: "2026-12-26T12:30:00+08:00", color: .systemTeal)
        ])

        let app = makeApp(resetStore: true)
        app.launch()
        XCTAssertTrue(app.staticTexts["时光"].waitForExistence(timeout: 10))
        submitEntry("无障碍大字阶段回顾测试", in: app)

        let brightness = try XCTUnwrap(leftMarginBrightness(of: XCUIScreen.main.screenshot().image))
        if expectDark {
            XCTAssertLessThan(brightness, 0.35, "Expected dark mode, got brightness \(brightness)")
        } else {
            XCTAssertGreaterThan(brightness, 0.65, "Expected light mode, got brightness \(brightness)")
        }

        openReview(in: app)
        XCTAssertTrue(app.staticTexts["review.stage.rangeTitle"].waitForExistence(timeout: 8))

        let weeklyBtn = app.buttons["review.stage.preset.weekly"]
        scrollUntilFullyVisible(weeklyBtn, in: app, direction: .down, maxSwipes: 4)
        assertUsableControl(weeklyBtn, name: "review.stage.preset.weekly", in: app)
        saveScreenshotIfRequested("\(screenshotPrefix)_01_stage_controls")

        let shareableBtn = app.buttons["review.stage.mode.shareable"]
        scrollUntilFullyVisible(shareableBtn, in: app, direction: .up, maxSwipes: 8)
        assertUsableControl(shareableBtn, name: "review.stage.mode.shareable", in: app)

        let daysMetric = app.buttons["review.metric.recorded_days"]
        scrollUntilFullyVisible(daysMetric, in: app, direction: .up, maxSwipes: 12)
        assertUsableControl(daysMetric, name: "review.metric.recorded_days", in: app)
        // Verify metric grid collapsed to single column at accessibility large text
        let windowWidth = app.windows.firstMatch.frame.width
        XCTAssertGreaterThan(daysMetric.frame.width, windowWidth * 0.7, "Metrics grid must collapse to 1 column at AX5")
        saveScreenshotIfRequested("\(screenshotPrefix)_02_metrics_single_column")

        daysMetric.tap()
        let closeSources = app.buttons["review.sources.close"]
        assertUsableControl(closeSources, name: "review.sources.close", in: app)
        XCTAssertTrue(app.staticTexts["review.sources.basis"].waitForExistence(timeout: 8))
        saveScreenshotIfRequested("\(screenshotPrefix)_03_sources_sheet")
        closeSources.tap()
    }
}
