import XCTest
import UIKit

/// PA-30 AC4: Real PhotoKit path on dedicated synthetic simulator (`Personal-PA29-Demo`, 4 synthetic JPEGs,
/// zero stock/real photos). Gated behind `PA30_RUN_REAL_PHOTOKIT_DEMO=1` so default `make verify-ios`
/// skips it cleanly.
final class PhotoCalendarRealPhotoKitDemoUITests: XCTestCase {
    private static let storePath = "/private/tmp/pa30-real-demo/personal.sqlite"

    private var isEnabled: Bool {
        let env = ProcessInfo.processInfo.environment
        return env["PA30_RUN_REAL_PHOTOKIT_DEMO"] == "1"
            || env["TEST_RUNNER_PA30_RUN_REAL_PHOTOKIT_DEMO"] == "1"
    }

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
        try FileManager.default.createDirectory(
            at: URL(fileURLWithPath: "/private/tmp/pa30-real-demo", isDirectory: true),
            withIntermediateDirectories: true
        )
    }

    @MainActor
    private func saveScreenshot(_ name: String) {
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["PA30_EVIDENCE_DIR"] ?? env["TEST_RUNNER_PA30_EVIDENCE_DIR"],
              !dir.isEmpty else {
            return
        }
        let url = URL(fileURLWithPath: dir).appendingPathComponent("\(name).png")
        let data = XCUIScreen.main.screenshot().pngRepresentation
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url)
    }

    @MainActor
    private func makeApp(resetStore: Bool) -> XCUIApplication {
        let app = XCUIApplication()
        var args: [String] = [
            "--personal-store-path", Self.storePath,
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
    private func saveNote(_ text: String, in app: XCUIApplication) {
        let editor = app.textViews["timeline.composer.input"]
        scrollToElement(editor, in: app, direction: .down)
        enterText(text, into: editor, in: app)
        let save = app.buttons["timeline.composer.saveButton"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        save.tap()
        XCTAssertTrue(app.buttons.matching(identifier: "timeline.entry.card").firstMatch.waitForExistence(timeout: 6))
    }

    @MainActor
    private func expandCalendar(in app: XCUIApplication) {
        let toggle = app.buttons["timeline.calendar.toggle"]
        scrollToElement(toggle, in: app, direction: .down, maxSwipes: 10)
        XCTAssertTrue(toggle.waitForExistence(timeout: 6))
        if !(toggle.value as? String ?? "").contains("已展开") {
            toggle.tap()
        }
        XCTAssertTrue(app.buttons["timeline.calendar.monthYearPicker"].waitForExistence(timeout: 6))
    }

    @MainActor
    private func waitForValue(of element: XCUIElement, containing substring: String, timeout: TimeInterval = 15) -> Bool {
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
    private func waitForStaticText(containing text: String, in app: XCUIApplication, timeout: TimeInterval = 15) -> Bool {
        let element = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if element.exists { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        }
        return element.exists
    }

    @MainActor
    private func allowPhotoAccessIfPrompted() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let alert = springboard.alerts.firstMatch
        guard alert.waitForExistence(timeout: 10) else { return }
        saveScreenshot("real_ac4_02_system_photo_permission_alert")
        let preferredLabels = [
            "Allow Full Access",
            "允许完全访问",
            "Allow Access to All Photos",
            "允许访问所有照片"
        ]
        for label in preferredLabels {
            let button = alert.buttons[label]
            if button.exists {
                button.tap()
                return
            }
        }
        let buttons = alert.buttons.allElementsBoundByIndex
        if let allow = buttons.first(where: {
            ($0.label.contains("Full Access") || $0.label.contains("完全访问") || $0.label.contains("所有照片"))
                && !$0.label.contains("Limited") && !$0.label.contains("限制")
        }) {
            allow.tap()
            return
        }
        if let allow = buttons.first(where: { $0.label == "Allow" || $0.label == "允许" }) {
            allow.tap()
        }
    }

    @MainActor
    func testAC4_PA30_RealPhotoKit_Part1_GrantBrowseDay26JumpEmptyReturn() throws {
        try XCTSkipUnless(
            isEnabled,
            "PA-30 real PhotoKit AC4 demo runs only with TEST_RUNNER_PA30_RUN_REAL_PHOTOKIT_DEMO=1"
        )
        let app = makeApp(resetStore: true)
        app.launch()
        XCTAssertTrue(app.staticTexts["时光"].waitForExistence(timeout: 10))
        saveNote("午饭我付了 268，另喝一杯冰美式，今晚把照片发给朋友", in: app)
        expandCalendar(in: app)

        // Before authorization: zero photo markers or thumbnails, text record stays.
        let day26Before = app.buttons["calendar.day.2026-12-26"]
        let day25Before = app.buttons["calendar.day.2026-12-25"]
        scrollToElement(day26Before, in: app, direction: .up, maxSwipes: 6)
        XCTAssertTrue(day26Before.waitForExistence(timeout: 8))
        XCTAssertEqual(day26Before.value as? String, "1")
        XCTAssertEqual(day25Before.value as? String, "0")
        XCTAssertEqual(app.images.matching(identifier: "calendar.dayPhoto.image").count, 0)
        saveScreenshot("real_ac4_01_before_grant_text_only")

        // Grant real PhotoKit permission via Review screen's explicit authorization CTA.
        let openReview = app.buttons["timeline.openReview"].firstMatch
        scrollToElement(openReview, in: app, direction: .down, maxSwipes: 8)
        XCTAssertTrue(openReview.waitForExistence(timeout: 8))
        openReview.tap()
        XCTAssertTrue(app.navigationBars["回顾"].waitForExistence(timeout: 10))

        let authorize = app.buttons["review.authorizeButton"]
        if authorize.waitForExistence(timeout: 5) {
            authorize.tap()
            allowPhotoAccessIfPrompted()
        }
        let authTitle = app.staticTexts["review.authorization.title"]
        XCTAssertTrue(authTitle.waitForExistence(timeout: 15))
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline && !authTitle.label.contains("已授权读取本机相册") {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTAssertTrue(authTitle.label.contains("已授权读取本机相册"))

        // Return to TimelineScreen: real PhotoKit calendar markers appear for 2026-12-25 (2) and 2026-12-26 (2).
        let back = app.navigationBars.firstMatch.buttons.element(boundBy: 0)
        XCTAssertTrue(back.waitForExistence(timeout: 6))
        back.tap()
        XCTAssertTrue(app.staticTexts["时光"].waitForExistence(timeout: 10))
        expandCalendar(in: app)

        let day26 = app.buttons["calendar.day.2026-12-26"]
        let day25 = app.buttons["calendar.day.2026-12-25"]
        let day27 = app.buttons["calendar.day.2026-12-27"]
        let day31 = app.buttons["calendar.day.2026-12-31"]
        scrollToElement(day31, in: app, direction: .up, maxSwipes: 6)
        XCTAssertTrue(waitForValue(of: day26, containing: "1 条记录，2 张照片", timeout: 15))
        XCTAssertTrue(waitForValue(of: day25, containing: "0 条记录，2 张照片", timeout: 15))
        XCTAssertEqual(day27.value as? String, "0")
        saveScreenshot("real_ac4_03_month_calendar_markers")

        // Tap 2026-12-26: representative photo + same-day text record appear together.
        day26.tap()
        let photoImage = app.images["calendar.dayPhoto.image"].firstMatch
        scrollToElement(photoImage, in: app, direction: .up, maxSwipes: 6)
        XCTAssertTrue(photoImage.waitForExistence(timeout: 15))
        XCTAssertTrue(waitForStaticText(containing: "推荐原因：离当天记录最近", in: app, timeout: 10))
        let entryCard = app.buttons.matching(identifier: "timeline.entry.card").firstMatch
        scrollToElement(entryCard, in: app, direction: .up, maxSwipes: 6)
        XCTAssertTrue(entryCard.waitForExistence(timeout: 6))
        XCTAssertTrue(entryCard.label.contains("午饭我付了 268"))
        saveScreenshot("real_ac4_04_day26_photo_and_text")

        // Jump month/year to 2025-07: selection preserved with cross-year indicator.
        let jumpPicker = app.buttons["timeline.calendar.monthYearPicker"]
        scrollToElement(jumpPicker, in: app, direction: .down, maxSwipes: 8)
        XCTAssertTrue(jumpPicker.waitForExistence(timeout: 6))
        jumpPicker.tap()
        XCTAssertTrue(app.buttons["calendar.jump.yearPrev"].waitForExistence(timeout: 6))
        app.buttons["calendar.jump.yearPrev"].tap()
        app.buttons["calendar.jump.month.7"].tap()
        app.buttons["calendar.jump.confirm"].tap()
        let indicator = app.buttons["timeline.calendar.selectedDayIndicator"]
        XCTAssertTrue(indicator.waitForExistence(timeout: 8))
        XCTAssertTrue(waitForStaticText(containing: "已选 2026年12月26日 · 回到该月", in: app, timeout: 6))
        indicator.tap()

        // Tap empty day 2026-12-27: zero fabricated photo, cleanly returns to 2026-12-26.
        scrollToElement(day27, in: app, direction: .up, maxSwipes: 6)
        XCTAssertTrue(day27.waitForExistence(timeout: 8))
        day27.tap()
        let emptyDay = app.descendants(matching: .any)["timeline.emptyDay"]
        scrollToElement(emptyDay, in: app, direction: .up, maxSwipes: 6)
        XCTAssertTrue(emptyDay.waitForExistence(timeout: 6))
        XCTAssertEqual(app.images.matching(identifier: "calendar.dayPhoto.image").count, 0)
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "calendar.dayPhoto.card").count, 0)
        saveScreenshot("real_ac4_05_empty_day_no_photo")

        let returnButton = app.buttons["timeline.emptyDay.returnButton"]
        scrollToElement(returnButton, in: app, direction: .up, maxSwipes: 4)
        XCTAssertTrue(returnButton.waitForExistence(timeout: 6))
        returnButton.tap()
        XCTAssertTrue(app.staticTexts["timeline.selectedDay.title"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["timeline.selectedDay.title"].label.contains("2026年12月26日"))
    }

    @MainActor
    func testAC4_PA30_RealPhotoKit_Part2_AfterHostRevokeColdRestart() throws {
        try XCTSkipUnless(
            isEnabled,
            "PA-30 real PhotoKit AC4 demo runs only with TEST_RUNNER_PA30_RUN_REAL_PHOTOKIT_DEMO=1"
        )
        let app = makeApp(resetStore: false)
        app.launch()
        XCTAssertTrue(app.staticTexts["时光"].waitForExistence(timeout: 10))
        expandCalendar(in: app)

        let day26 = app.buttons["calendar.day.2026-12-26"]
        let day25 = app.buttons["calendar.day.2026-12-25"]
        scrollToElement(day26, in: app, direction: .up, maxSwipes: 6)
        XCTAssertTrue(day26.waitForExistence(timeout: 8))
        XCTAssertEqual(day26.value as? String, "1", "宿主撤权后日历不得显示照片计数")
        XCTAssertFalse(day26.label.contains("照片"), "宿主撤权后无障碍标签不得泄露照片数量")
        XCTAssertEqual(day25.value as? String, "0", "宿主撤权后纯照片日标记必须消失")
        XCTAssertEqual(app.images.matching(identifier: "calendar.dayPhoto.image").count, 0)
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "calendar.dayPhoto.card").count, 0)

        let entryCard = app.buttons.matching(identifier: "timeline.entry.card").firstMatch
        scrollToElement(entryCard, in: app, direction: .up, maxSwipes: 6)
        XCTAssertTrue(entryCard.waitForExistence(timeout: 6), "撤权后文字记录必须完整保留")
        XCTAssertTrue(entryCard.label.contains("午饭我付了 268"))
        saveScreenshot("real_ac4_06_after_revoke_cold_restart")

        // Second cold restart proves stale cache never resurfaces.
        app.terminate()
        let second = makeApp(resetStore: false)
        second.launch()
        XCTAssertTrue(second.staticTexts["时光"].waitForExistence(timeout: 10))
        expandCalendar(in: second)
        let secondDay26 = second.buttons["calendar.day.2026-12-26"]
        scrollToElement(secondDay26, in: second, direction: .up, maxSwipes: 6)
        XCTAssertEqual(secondDay26.value as? String, "1")
        XCTAssertEqual(second.images.matching(identifier: "calendar.dayPhoto.image").count, 0)
    }
}
