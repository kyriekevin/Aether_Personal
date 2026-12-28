import XCTest
import UIKit

/// PA-30: 照片日历 UI acceptance & accessibility tests.
/// Uses ONLY synthetic photos via `--personal-photo-fixture-dir`; never reads the real photo library.
final class PhotoCalendarUITests: XCTestCase {
    private var sandboxDir: URL!
    private var storePath: String!
    private var fixtureDir: URL!
    private var manifest: FixtureManifest!

    private struct FixtureManifest: Codable {
        var version: Int = 1
        var assets: [FixtureAsset]
    }

    private struct FixtureAsset: Codable {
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
        let name = "personal-pa30-uitest-\(UUID().uuidString)"
        sandboxDir = FileManager.default.temporaryDirectory.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: sandboxDir, withIntermediateDirectories: true)
        storePath = sandboxDir.appendingPathComponent("personal.sqlite").path
        fixtureDir = sandboxDir.appendingPathComponent("PhotoFixture", isDirectory: true)
        try FileManager.default.createDirectory(at: fixtureDir, withIntermediateDirectories: true)
        manifest = FixtureManifest(assets: [])
    }

    override func tearDownWithError() throws {
        if let sandboxDir {
            try? FileManager.default.removeItem(at: sandboxDir)
        }
        try super.tearDownWithError()
    }

    // MARK: - Fixture helpers

    private func writeAuthorization(_ status: String) throws {
        let url = fixtureDir.appendingPathComponent("authorization.txt")
        try Data(status.utf8).write(to: url, options: [.atomic])
    }

    private func readsLogText() -> String {
        let url = fixtureDir.appendingPathComponent("reads.log")
        return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    private func resetReadsLog() {
        try? FileManager.default.removeItem(at: fixtureDir.appendingPathComponent("reads.log"))
    }

    private func addAsset(
        id: String,
        creationDate: String?,
        pixelWidth: Int = 640,
        pixelHeight: Int = 480,
        isFavorite: Bool = false,
        imageData: Data
    ) throws {
        let fileName = "\(id.replacingOccurrences(of: "/", with: "_")).png"
        try imageData.write(to: fixtureDir.appendingPathComponent(fileName), options: [.atomic])
        manifest.assets.append(
            FixtureAsset(
                localIdentifier: id,
                creationDate: creationDate,
                pixelWidth: pixelWidth,
                pixelHeight: pixelHeight,
                isFavorite: isFavorite,
                file: fileName
            )
        )
    }

    private func writeManifest() throws {
        let data = try JSONEncoder().encode(manifest)
        try data.write(to: fixtureDir.appendingPathComponent("manifest.json"), options: [.atomic])
    }

    private func iso(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int, tzOffset: String = "+08:00") -> String {
        String(format: "%04d-%02d-%02dT%02d:%02d:00%@", year, month, day, hour, minute, tzOffset)
    }

    // MARK: - App driver helpers

    @MainActor
    private func makeApp(
        resetStore: Bool = false,
        fixedClock: String = "2026-12-26T12:34:00+08:00",
        tz: String = "Asia/Shanghai"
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
        app.launchArguments = args
        return app
    }

    @MainActor
    private func saveNote(_ text: String, in app: XCUIApplication) {
        let editor = app.textViews["timeline.composer.input"]
        scrollToElement(editor, in: app, direction: .down)
        enterText(text, into: editor, in: app)
        let saveButton = app.buttons["timeline.composer.saveButton"]
        XCTAssertTrue(saveButton.waitForExistence(timeout: 5))
        saveButton.tap()
        XCTAssertTrue(app.buttons.matching(identifier: "timeline.entry.card").firstMatch.waitForExistence(timeout: 6))
    }

    @MainActor
    private func expandCalendar(in app: XCUIApplication) {
        let toggle = app.buttons["timeline.calendar.toggle"]
        scrollToElement(toggle, in: app, direction: .down, maxSwipes: 12)
        XCTAssertTrue(toggle.waitForExistence(timeout: 6))
        if !(toggle.value as? String ?? "").contains("已展开") {
            toggle.tap()
        }
        XCTAssertTrue(app.buttons["timeline.calendar.monthYearPicker"].waitForExistence(timeout: 6))
    }

    @MainActor
    private func waitForValue(
        of element: XCUIElement,
        containing substring: String,
        timeout: TimeInterval = 10
    ) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if element.exists, let val = element.value as? String, val.contains(substring) {
                return true
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        }
        return element.exists && ((element.value as? String)?.contains(substring) == true)
    }

    @MainActor
    private func waitForStaticText(containing text: String, in app: XCUIApplication, timeout: TimeInterval = 10) -> Bool {
        let element = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if element.exists { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        }
        return element.exists
    }

    @MainActor
    private func saveScreenshotIfRequested(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["PA30_EVIDENCE_DIR"], !dir.isEmpty else { return }
        let url = URL(fileURLWithPath: dir).appendingPathComponent("\(name).png")
        let data = XCUIScreen.main.screenshot().pngRepresentation
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url)
    }

    @MainActor
    private func scrollFullyIntoView(
        _ element: XCUIElement,
        in app: XCUIApplication,
        maxSwipes: Int = 12
    ) {
        let windowFrame = app.windows.firstMatch.frame
        for _ in 0..<maxSwipes {
            if element.exists && element.isHittable
                && element.frame.minY >= windowFrame.minY
                && element.frame.maxY <= windowFrame.maxY {
                return
            }
            if element.exists && element.frame.minY < windowFrame.minY {
                app.swipeDown()
            } else {
                app.swipeUp()
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        }
    }

    @MainActor
    private func assertUsableAction(_ element: XCUIElement, name: String, in app: XCUIApplication) {
        XCTAssertTrue(element.exists, "\(name) must exist")
        XCTAssertTrue(element.isHittable, "\(name) must be hittable")
        XCTAssertGreaterThanOrEqual(element.frame.height, 44.0, "\(name) touch target height must be >= 44pt")
        XCTAssertGreaterThan(element.frame.width, 0, "\(name) width must be > 0")
        let windowFrame = app.windows.firstMatch.frame
        XCTAssertGreaterThanOrEqual(element.frame.minX, windowFrame.minX - 1, "\(name) leading edge clipped")
        XCTAssertLessThanOrEqual(element.frame.maxX, windowFrame.maxX + 1, "\(name) trailing edge clipped")
        XCTAssertGreaterThanOrEqual(element.frame.minY, windowFrame.minY - 1, "\(name) top edge clipped")
        XCTAssertLessThanOrEqual(element.frame.maxY, windowFrame.maxY + 1, "\(name) bottom edge clipped")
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

    private func seedStandardPhotoCalendarFixtures() throws {
        try addAsset(
            id: "day26-near",
            creationDate: iso(2026, 12, 26, 12, 30),
            imageData: PhotoTestImages.solidPNG(color: .systemBlue, width: 640, height: 480)
        )
        try addAsset(
            id: "day26-far",
            creationDate: iso(2026, 12, 26, 20, 0),
            imageData: PhotoTestImages.checkerboardPNG(width: 640, height: 480, cell: 16)
        )
        try addAsset(
            id: "day25-only",
            creationDate: iso(2026, 12, 25, 9, 0),
            imageData: PhotoTestImages.solidPNG(color: .systemTeal, width: 640, height: 480)
        )
        try addAsset(
            id: "trip-2025-07-10",
            creationDate: iso(2025, 7, 10, 15, 0),
            imageData: PhotoTestImages.variantPNG(variant: 3, width: 640, height: 480)
        )
        try writeManifest()
    }

    // MARK: - AC1 + AC2 + AC3 + AC4 Full Simulator Demo

    @MainActor
    func testAC1_AC2_AC3_AC4_PhotoCalendarBrowseJumpEmptyReturnAndRevokeRestart() throws {
        try writeAuthorization("authorized")
        try seedStandardPhotoCalendarFixtures()

        let app = makeApp(resetStore: true)
        app.launch()
        XCTAssertTrue(app.staticTexts["时光"].waitForExistence(timeout: 8))

        // Save the lunch text record on 2026-12-26 12:34.
        saveNote("午饭我付了 268，另喝一杯冰美式，今晚把照片发给朋友", in: app)
        expandCalendar(in: app)

        // AC1: Month grid marks ONLY authorized photo days (25, 26) or record days (26); day 27 is unmarked.
        let day26Cell = app.buttons["calendar.day.2026-12-26"]
        let day25Cell = app.buttons["calendar.day.2026-12-25"]
        let day27Cell = app.buttons["calendar.day.2026-12-27"]
        scrollFullyIntoView(day26Cell, in: app, maxSwipes: 6)
        XCTAssertTrue(day26Cell.waitForExistence(timeout: 8))
        XCTAssertTrue(waitForValue(of: day26Cell, containing: "1 条记录，2 张照片", timeout: 10))
        XCTAssertTrue(waitForValue(of: day25Cell, containing: "0 条记录，1 张照片", timeout: 10))
        XCTAssertEqual(day27Cell.value as? String, "0")
        saveScreenshotIfRequested("ac4_01_month_calendar_markers")

        // AC1: Tapping 2026-12-26 shows representative photo + same-day text record together.
        day26Cell.tap()
        let photoImage = app.images["calendar.dayPhoto.image"].firstMatch
        scrollToElement(photoImage, in: app, direction: .up, maxSwipes: 6)
        XCTAssertTrue(photoImage.waitForExistence(timeout: 10), "2026-12-26 应显示当日代表照片")
        XCTAssertTrue(waitForStaticText(containing: "推荐原因：离当天记录最近", in: app, timeout: 8))
        let entryCard = app.buttons.matching(identifier: "timeline.entry.card").firstMatch
        scrollToElement(entryCard, in: app, direction: .up, maxSwipes: 6)
        XCTAssertTrue(entryCard.waitForExistence(timeout: 6))
        XCTAssertTrue(entryCard.label.contains("午饭我付了 268"))
        saveScreenshotIfRequested("ac4_02_day26_photo_and_text_together")

        // AC2: Switch month and jump year/month -> selection (2026-12-26) is preserved.
        let prevMonth = app.buttons["timeline.calendar.prevMonth"]
        scrollToElement(prevMonth, in: app, direction: .down, maxSwipes: 8)
        XCTAssertTrue(prevMonth.waitForExistence(timeout: 6))
        prevMonth.tap()
        let selectedIndicator = app.buttons["timeline.calendar.selectedDayIndicator"]
        XCTAssertTrue(selectedIndicator.waitForExistence(timeout: 6), "切换月份后应保持已选日期提示")
        XCTAssertTrue(selectedIndicator.label.contains("2026-12-26"))

        let jumpButton = app.buttons["timeline.calendar.monthYearPicker"]
        XCTAssertTrue(jumpButton.waitForExistence(timeout: 6))
        jumpButton.tap()
        let yearPrev = app.buttons["calendar.jump.yearPrev"]
        XCTAssertTrue(yearPrev.waitForExistence(timeout: 6))
        yearPrev.tap()
        XCTAssertEqual(app.staticTexts["calendar.jump.yearValue"].label, "2025年")
        app.buttons["calendar.jump.month.7"].tap()
        app.buttons["calendar.jump.confirm"].tap()

        let tripDay = app.buttons["calendar.day.2025-07-10"]
        XCTAssertTrue(tripDay.waitForExistence(timeout: 8), "跳转 2025年7月 应看到旅行照片日")
        XCTAssertTrue(waitForValue(of: tripDay, containing: "0 条记录，1 张照片", timeout: 8))
        XCTAssertTrue(selectedIndicator.exists, "跨年跳转后仍保持原选中日期")
        XCTAssertTrue(waitForStaticText(containing: "已选 2026年12月26日 · 回到该月", in: app, timeout: 6))
        saveScreenshotIfRequested("ac4_03_jump_2025_07_selection_preserved")

        // Return to selected day's month (2026年12月).
        selectedIndicator.tap()
        XCTAssertTrue(day27Cell.waitForExistence(timeout: 8))

        // AC2: Select an empty day (2026-12-27): no fabricated photo, cleanly returnable.
        day27Cell.tap()
        let emptyDay = app.descendants(matching: .any)["timeline.emptyDay"]
        scrollToElement(emptyDay, in: app, direction: .up, maxSwipes: 6)
        XCTAssertTrue(emptyDay.waitForExistence(timeout: 6))
        XCTAssertEqual(app.images.matching(identifier: "calendar.dayPhoto.image").count, 0, "空日不得显示虚构照片")
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "calendar.dayPhoto.card").count, 0)
        saveScreenshotIfRequested("ac4_04_empty_day_no_photo")

        let returnButton = app.buttons["timeline.emptyDay.returnButton"]
        scrollToElement(returnButton, in: app, direction: .up, maxSwipes: 4)
        XCTAssertTrue(returnButton.waitForExistence(timeout: 6))
        returnButton.tap()
        XCTAssertTrue(app.staticTexts["timeline.selectedDay.title"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["timeline.selectedDay.title"].label.contains("2026年12月26日"))

        // AC3: Revoke photo permission and cold restart -> zero photo markers/counts/thumbnails,
        // zero photo reads, text record stays intact.
        app.terminate()
        try writeAuthorization("denied")
        resetReadsLog()

        let revokedApp = makeApp(resetStore: false)
        revokedApp.launch()
        XCTAssertTrue(revokedApp.staticTexts["时光"].waitForExistence(timeout: 8))
        expandCalendar(in: revokedApp)

        let revokedDay26 = revokedApp.buttons["calendar.day.2026-12-26"]
        let revokedDay25 = revokedApp.buttons["calendar.day.2026-12-25"]
        XCTAssertTrue(revokedDay26.waitForExistence(timeout: 8))
        XCTAssertEqual(revokedDay26.value as? String, "1", "撤权后月历不得显示照片计数")
        XCTAssertFalse(revokedDay26.label.contains("照片"), "撤权后无障碍标签不得泄露照片信息")
        XCTAssertEqual(revokedDay25.value as? String, "0", "撤权后纯照片日不得保留照片标记")
        XCTAssertEqual(revokedApp.images.matching(identifier: "calendar.dayPhoto.image").count, 0)
        XCTAssertEqual(revokedApp.descendants(matching: .any).matching(identifier: "calendar.dayPhoto.card").count, 0)
        let revokedCard = revokedApp.buttons.matching(identifier: "timeline.entry.card").firstMatch
        scrollToElement(revokedCard, in: revokedApp, direction: .up, maxSwipes: 6)
        XCTAssertTrue(revokedCard.waitForExistence(timeout: 6), "撤权后文字记录仍在")
        XCTAssertTrue(revokedCard.label.contains("午饭我付了 268"))
        XCTAssertEqual(readsLogText(), "", "撤权后重启不得读取任何相册数据")
        saveScreenshotIfRequested("ac4_05_revoked_cold_restart_text_only")

        // Second cold restart while still denied confirms stale cache never resurfaces.
        revokedApp.terminate()
        let secondRestart = makeApp(resetStore: false)
        secondRestart.launch()
        XCTAssertTrue(secondRestart.staticTexts["时光"].waitForExistence(timeout: 8))
        expandCalendar(in: secondRestart)
        XCTAssertEqual(secondRestart.buttons["calendar.day.2026-12-26"].value as? String, "1")
        XCTAssertEqual(secondRestart.images.matching(identifier: "calendar.dayPhoto.image").count, 0)
        XCTAssertEqual(readsLogText(), "")
    }

    // MARK: - AX5 Light Mode

    @MainActor
    func testAX_LargeTextLightModePhotoCalendarUsable() throws {
        try writeAuthorization("authorized")
        try seedStandardPhotoCalendarFixtures()

        let app = makeApp(resetStore: true)
        app.launch()
        XCTAssertTrue(app.staticTexts["时光"].waitForExistence(timeout: 10))
        saveNote("大字浅色照片日历检查", in: app)

        let lightBrightness = try XCTUnwrap(leftMarginBrightness(of: XCUIScreen.main.screenshot().image))
        XCTAssertGreaterThan(lightBrightness, 0.65, "Expected light appearance; left margin brightness was \(lightBrightness)")

        expandCalendar(in: app)
        let prevYear = app.buttons["timeline.calendar.prevYear"]
        let monthYearPicker = app.buttons["timeline.calendar.monthYearPicker"]
        let nextYear = app.buttons["timeline.calendar.nextYear"]
        scrollToElement(monthYearPicker, in: app, direction: .down, maxSwipes: 10)
        assertUsableAction(prevYear, name: "timeline.calendar.prevYear", in: app)
        assertUsableAction(monthYearPicker, name: "timeline.calendar.monthYearPicker", in: app)
        assertUsableAction(nextYear, name: "timeline.calendar.nextYear", in: app)

        let day26Cell = app.buttons["calendar.day.2026-12-26"]
        scrollToElement(day26Cell, in: app, direction: .up, maxSwipes: 10)
        XCTAssertTrue(waitForValue(of: day26Cell, containing: "1 条记录，2 张照片", timeout: 10))
        assertUsableAction(day26Cell, name: "calendar.day.2026-12-26", in: app)
        saveScreenshotIfRequested("ax5_light_01_calendar_grid")

        let replaceBtn = app.buttons["calendar.dayPhoto.replaceButton"]
        scrollFullyIntoView(replaceBtn, in: app, maxSwipes: 12)
        XCTAssertTrue(replaceBtn.waitForExistence(timeout: 10))
        assertUsableAction(replaceBtn, name: "calendar.dayPhoto.replaceButton", in: app)

        let hideBtn = app.buttons["calendar.dayPhoto.hideButton"]
        scrollFullyIntoView(hideBtn, in: app, maxSwipes: 6)
        assertUsableAction(hideBtn, name: "calendar.dayPhoto.hideButton", in: app)
        saveScreenshotIfRequested("ax5_light_02_day_photo_card")

        // Exercise CalendarMonthYearSheet at AX5 Light (single-column month list + stacked year stepper).
        scrollFullyIntoView(monthYearPicker, in: app, maxSwipes: 10)
        monthYearPicker.tap()
        let sheetYearPrev = app.buttons["calendar.jump.yearPrev"]
        let sheetYearNext = app.buttons["calendar.jump.yearNext"]
        let sheetCancel = app.buttons["calendar.jump.cancel"]
        let sheetConfirm = app.buttons["calendar.jump.confirm"]
        XCTAssertTrue(sheetYearPrev.waitForExistence(timeout: 6))
        assertUsableAction(sheetYearPrev, name: "calendar.jump.yearPrev", in: app)
        assertUsableAction(sheetYearNext, name: "calendar.jump.yearNext", in: app)
        assertUsableAction(sheetCancel, name: "calendar.jump.cancel", in: app)
        assertUsableAction(sheetConfirm, name: "calendar.jump.confirm", in: app)
        let month1 = app.buttons["calendar.jump.month.1"]
        scrollFullyIntoView(month1, in: app, maxSwipes: 6)
        assertUsableAction(month1, name: "calendar.jump.month.1", in: app)
        saveScreenshotIfRequested("ax5_light_03_month_year_sheet")
        sheetCancel.tap()
    }

    // MARK: - AX5 Dark Mode

    @MainActor
    func testAX_LargeTextDarkModePhotoCalendarUsable() throws {
        try writeAuthorization("authorized")
        try seedStandardPhotoCalendarFixtures()

        let app = makeApp(resetStore: true)
        app.launch()
        XCTAssertTrue(app.staticTexts["时光"].waitForExistence(timeout: 10))
        saveNote("大字深色照片日历检查", in: app)

        let darkBrightness = try XCTUnwrap(leftMarginBrightness(of: XCUIScreen.main.screenshot().image))
        XCTAssertLessThan(darkBrightness, 0.35, "Expected dark appearance; left margin brightness was \(darkBrightness)")

        expandCalendar(in: app)
        let monthYearPicker = app.buttons["timeline.calendar.monthYearPicker"]
        scrollToElement(monthYearPicker, in: app, direction: .down, maxSwipes: 10)
        assertUsableAction(monthYearPicker, name: "timeline.calendar.monthYearPicker", in: app)

        let day26Cell = app.buttons["calendar.day.2026-12-26"]
        scrollToElement(day26Cell, in: app, direction: .up, maxSwipes: 10)
        XCTAssertTrue(waitForValue(of: day26Cell, containing: "1 条记录，2 张照片", timeout: 10))
        assertUsableAction(day26Cell, name: "calendar.day.2026-12-26", in: app)
        saveScreenshotIfRequested("ax5_dark_01_calendar_grid")

        let day27Cell = app.buttons["calendar.day.2026-12-27"]
        scrollToElement(day27Cell, in: app, direction: .up, maxSwipes: 8)
        assertUsableAction(day27Cell, name: "calendar.day.2026-12-27", in: app)
        day27Cell.tap()

        let returnButton = app.buttons["timeline.emptyDay.returnButton"]
        scrollToElement(returnButton, in: app, direction: .up, maxSwipes: 12)
        XCTAssertTrue(returnButton.waitForExistence(timeout: 8))
        assertUsableAction(returnButton, name: "timeline.emptyDay.returnButton", in: app)
        saveScreenshotIfRequested("ax5_dark_02_empty_day_return")

        // Exercise CalendarMonthYearSheet at AX5 Dark.
        scrollFullyIntoView(monthYearPicker, in: app, maxSwipes: 12)
        monthYearPicker.tap()
        let sheetYearPrev = app.buttons["calendar.jump.yearPrev"]
        let sheetYearNext = app.buttons["calendar.jump.yearNext"]
        let sheetCancel = app.buttons["calendar.jump.cancel"]
        let sheetConfirm = app.buttons["calendar.jump.confirm"]
        XCTAssertTrue(sheetYearPrev.waitForExistence(timeout: 6))
        assertUsableAction(sheetYearPrev, name: "calendar.jump.yearPrev", in: app)
        assertUsableAction(sheetYearNext, name: "calendar.jump.yearNext", in: app)
        assertUsableAction(sheetCancel, name: "calendar.jump.cancel", in: app)
        assertUsableAction(sheetConfirm, name: "calendar.jump.confirm", in: app)
        let month1 = app.buttons["calendar.jump.month.1"]
        scrollFullyIntoView(month1, in: app, maxSwipes: 6)
        assertUsableAction(month1, name: "calendar.jump.month.1", in: app)
        saveScreenshotIfRequested("ax5_dark_03_month_year_sheet")
        sheetCancel.tap()
    }

    @MainActor
    func testAC1_AC2_PhotoOnlyDayAndCalendarReplaceHide() throws {
        try writeAuthorization("authorized")
        try seedStandardPhotoCalendarFixtures()

        let app = makeApp(resetStore: true)
        app.launch()
        XCTAssertTrue(app.staticTexts["时光"].waitForExistence(timeout: 8))
        saveNote("测试纯照片日与日历内替换隐藏", in: app)
        expandCalendar(in: app)

        // Tap photo-only day 2026-12-25: shows photo card + photo-only note (no text record).
        let day25Cell = app.buttons["calendar.day.2026-12-25"]
        scrollFullyIntoView(day25Cell, in: app, maxSwipes: 6)
        XCTAssertTrue(waitForValue(of: day25Cell, containing: "0 条记录，1 张照片", timeout: 10))
        day25Cell.tap()
        let photoImage = app.images["calendar.dayPhoto.image"].firstMatch
        scrollToElement(photoImage, in: app, direction: .up, maxSwipes: 6)
        XCTAssertTrue(photoImage.waitForExistence(timeout: 10), "纯照片日 2026-12-25 应展示当日代表照片")
        let photoOnlyNote = app.descendants(matching: .any)["timeline.photoOnlyDay"]
        scrollToElement(photoOnlyNote, in: app, direction: .up, maxSwipes: 4)
        XCTAssertTrue(photoOnlyNote.waitForExistence(timeout: 6), "纯照片日应展示无文字记录提示")

        // Hide photo on 2026-12-25 directly from calendar UI.
        let hideButton = app.buttons["calendar.dayPhoto.hideButton"]
        scrollFullyIntoView(hideButton, in: app, maxSwipes: 6)
        XCTAssertTrue(hideButton.waitForExistence(timeout: 6))
        hideButton.tap()
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "calendar.dayPhoto.card").count, 0)
        scrollFullyIntoView(day25Cell, in: app, maxSwipes: 8)
        XCTAssertEqual(day25Cell.value as? String, "0", "隐藏后该日照片标记应消失")

        // Tap 2026-12-26 and replace representative photo directly from calendar UI.
        let day26Cell = app.buttons["calendar.day.2026-12-26"]
        scrollFullyIntoView(day26Cell, in: app, maxSwipes: 6)
        day26Cell.tap()
        let replaceButton = app.buttons["calendar.dayPhoto.replaceButton"]
        scrollFullyIntoView(replaceButton, in: app, maxSwipes: 8)
        XCTAssertTrue(replaceButton.waitForExistence(timeout: 10))
        replaceButton.tap()
        let secondCandidate = app.buttons["review.replaceCandidate.1"]
        XCTAssertTrue(secondCandidate.waitForExistence(timeout: 10), "替换面板应列出当天其他照片")
        secondCandidate.tap()
        XCTAssertTrue(waitForStaticText(containing: "推荐原因：你手动选择的照片", in: app, timeout: 10))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label == %@", "已替换")).firstMatch.waitForExistence(timeout: 6))
    }

    @MainActor
    func testReviewFix_FilteredPhotoDayShowsFilteredEmptyMessage() throws {
        try writeAuthorization("authorized")
        try seedStandardPhotoCalendarFixtures()

        let app = makeApp(resetStore: true)
        app.launch()
        XCTAssertTrue(app.staticTexts["时光"].waitForExistence(timeout: 8))
        saveNote("带时间的记录，用于测试筛选后空列表提示", in: app)
        expandCalendar(in: app)

        let day26Cell = app.buttons["calendar.day.2026-12-26"]
        XCTAssertTrue(waitForValue(of: day26Cell, containing: "1 条记录，2 张照片", timeout: 10))
        day26Cell.tap()
        let photoImage = app.images["calendar.dayPhoto.image"].firstMatch
        scrollToElement(photoImage, in: app, direction: .up, maxSwipes: 6)
        XCTAssertTrue(photoImage.waitForExistence(timeout: 10))

        // Select 仅日期 filter on a day that has a timed record + photos.
        let dateOnlyFilter = app.buttons["timeline.filter.date_only"]
        scrollToElement(dateOnlyFilter, in: app, direction: .down, maxSwipes: 6)
        XCTAssertTrue(dateOnlyFilter.waitForExistence(timeout: 6))
        dateOnlyFilter.tap()

        let emptyDay = app.descendants(matching: .any)["timeline.emptyDay"]
        scrollToElement(emptyDay, in: app, direction: .up, maxSwipes: 6)
        XCTAssertTrue(emptyDay.waitForExistence(timeout: 6), "有记录但被筛选过滤时应显示筛选空状态而不是暂无文字记录")
        XCTAssertTrue(waitForStaticText(containing: "没有符合筛选的记录", in: app, timeout: 5))
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "timeline.photoOnlyDay").count, 0)

        // Reset filter back to 全部 restores the record card.
        let resetFilterButton = app.buttons["timeline.emptyDay.resetFilterButton"]
        scrollFullyIntoView(resetFilterButton, in: app, maxSwipes: 4)
        XCTAssertTrue(resetFilterButton.waitForExistence(timeout: 5))
        resetFilterButton.tap()
        XCTAssertTrue(app.buttons.matching(identifier: "timeline.entry.card").firstMatch.waitForExistence(timeout: 6))
    }

    @MainActor
    func testReviewFix_ReturningFromReviewScreenRestoresCalendarThumbnail() throws {
        try writeAuthorization("authorized")
        try seedStandardPhotoCalendarFixtures()
        // Add extra days in 2026-12 so 2025-07-10 is well below the initial fold in ReviewScreen's LazyVStack.
        for day in 1...15 {
            try addAsset(
                id: "filler-2026-12-\(day)",
                creationDate: iso(2026, 12, day, 10, 0),
                imageData: PhotoTestImages.solidPNG(color: .systemGray, width: 320, height: 240)
            )
        }
        try writeManifest()

        let app = makeApp(resetStore: true)
        app.launch()
        XCTAssertTrue(app.staticTexts["时光"].waitForExistence(timeout: 8))
        saveNote("从回顾页返回后验证日历缩略图仍在", in: app)
        expandCalendar(in: app)

        // Jump to 2025-07 and select 2025-07-10 (photo-only day).
        let jumpButton = app.buttons["timeline.calendar.monthYearPicker"]
        XCTAssertTrue(jumpButton.waitForExistence(timeout: 6))
        jumpButton.tap()
        XCTAssertTrue(app.buttons["calendar.jump.yearPrev"].waitForExistence(timeout: 6))
        app.buttons["calendar.jump.yearPrev"].tap()
        app.buttons["calendar.jump.month.7"].tap()
        app.buttons["calendar.jump.confirm"].tap()

        let tripDay = app.buttons["calendar.day.2025-07-10"]
        XCTAssertTrue(tripDay.waitForExistence(timeout: 8))
        tripDay.tap()
        let photoImage = app.images["calendar.dayPhoto.image"].firstMatch
        scrollToElement(photoImage, in: app, direction: .up, maxSwipes: 6)
        XCTAssertTrue(photoImage.waitForExistence(timeout: 10), "2025-07-10 应显示代表照片缩略图")

        // Navigate to ReviewScreen (which runs loadReview and resets thumbnails = [:]), then return.
        let openReview = app.buttons["timeline.openReview"].firstMatch
        scrollToElement(openReview, in: app, direction: .down, maxSwipes: 8)
        XCTAssertTrue(openReview.waitForExistence(timeout: 6))
        openReview.tap()
        XCTAssertTrue(app.navigationBars["回顾"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["review.authorization.title"].waitForExistence(timeout: 10))
        // Wait for ReviewScreen's loadReview() to finish.
        XCTAssertTrue(app.images["review.photo.image"].firstMatch.waitForExistence(timeout: 10))

        // Return to TimelineScreen.
        let backButton = app.navigationBars.firstMatch.buttons.element(boundBy: 0)
        XCTAssertTrue(backButton.waitForExistence(timeout: 6))
        backButton.tap()
        XCTAssertTrue(app.staticTexts["时光"].waitForExistence(timeout: 8))

        // Representative photo thumbnail for 2025-07-10 must still/again be visible!
        let photoImageAfterReturn = app.images["calendar.dayPhoto.image"].firstMatch
        scrollToElement(photoImageAfterReturn, in: app, direction: .up, maxSwipes: 8)
        XCTAssertTrue(photoImageAfterReturn.waitForExistence(timeout: 8), "从回顾页返回后日历当日代表照片缩略图不得消失")
    }
}
