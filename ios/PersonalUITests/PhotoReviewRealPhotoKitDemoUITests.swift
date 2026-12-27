import XCTest
import UIKit

/// AC4: real PhotoKit path on the isolated simulator with a synthetic photo library imported via
/// `xcrun simctl addmedia`. Runs only with TEST_RUNNER_PA29_REAL_PHOTO_DEMO=1; skipped during
/// verify-ios. Phase 1 is run with photo privacy reset; the host then revokes photo privacy and
/// runs phase 2 against the same local store.
final class PhotoReviewRealPhotoKitDemoUITests: XCTestCase {
    private static let storePath = "/private/tmp/pa29-real-demo/personal.sqlite"

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
        try FileManager.default.createDirectory(
            at: URL(fileURLWithPath: "/private/tmp/pa29-real-demo", isDirectory: true),
            withIntermediateDirectories: true
        )
    }

    @MainActor
    private func saveScreenshot(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["PA29_EVIDENCE_DIR"], !dir.isEmpty else { return }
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
    private func openReview(in app: XCUIApplication) {
        let entry = app.buttons["timeline.openReview"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 10), "时光页必须提供「回顾」入口")
        entry.tap()
        XCTAssertTrue(app.navigationBars["回顾"].waitForExistence(timeout: 10), "回顾页应打开")
    }

    @MainActor
    private func enterEntry(_ text: String, in app: XCUIApplication) {
        let editor = app.textViews["timeline.composer.input"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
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
        let save = app.buttons["timeline.composer.saveButton"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        save.tap()
        XCTAssertTrue(app.buttons.matching(identifier: "timeline.entry.card").firstMatch.waitForExistence(timeout: 5))
    }

    @MainActor
    private func waitForStaticText(containing text: String, in app: XCUIApplication, timeout: TimeInterval = 15) -> Bool {
        let element = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if element.exists { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return element.exists
    }

    @MainActor
    private func waitForVisibleStaticText(containing text: String, in app: XCUIApplication, timeout: TimeInterval = 5) -> Bool {
        let element = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if element.exists && element.isHittable { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return element.exists && element.isHittable
    }

    @MainActor
    private func scrollUntilHittable(_ element: XCUIElement, in app: XCUIApplication, maxSwipes: Int = 10) {
        for _ in 0..<maxSwipes {
            if element.exists && element.isHittable { return }
            app.swipeUp()
        }
    }

    @MainActor
    private func scrollToTop(in app: XCUIApplication) {
        for _ in 0..<5 {
            app.swipeDown()
        }
    }

    @MainActor
    private func allowPhotoAccessIfPrompted() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let alert = springboard.alerts.firstMatch
        guard alert.waitForExistence(timeout: 10) else { return }
        saveScreenshot("ac4_02_system_photo_permission_alert")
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
        print("PA29_ALERT_BUTTONS=\(buttons.map(\.label))")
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

    /// Gated helper for the real-PhotoKit AC5 precondition: on iOS 26.5 `simctl privacy grant
    /// photos` produced an access row PhotoKit still reported as notDetermined, so this launches
    /// the app once and accepts the real system "Allow Full Access" prompt instead. Runs only with
    /// TEST_RUNNER_PA29_REAL_PHOTO_GRANT=1 on the dedicated seeded simulator.
    @MainActor
    func testHelper_RealPhotoKit_AuthorizeAllPhotosViaSystemPrompt() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["PA29_REAL_PHOTO_GRANT"] == "1",
            "Photo access helper runs only with TEST_RUNNER_PA29_REAL_PHOTO_GRANT=1"
        )
        let app = makeApp(resetStore: true)
        app.launch()
        XCTAssertTrue(app.staticTexts["时光"].waitForExistence(timeout: 10))
        openReview(in: app)

        let authorize = app.buttons["review.authorizeButton"]
        if authorize.waitForExistence(timeout: 5) {
            authorize.tap()
            allowPhotoAccessIfPrompted()
        }
        let title = app.staticTexts["review.authorization.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 20))
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline && !title.label.contains("已授权读取本机相册") {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTAssertTrue(
            title.label.contains("已授权读取本机相册"),
            "Expected authorized state after accepting the system prompt (actual: \(title.label))"
        )
    }

    @MainActor
    func testAC4_RealPhotoKit_Part1_AuthorizeRecommendReplaceHideAndRestartPersistence() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["PA29_REAL_PHOTO_DEMO"] == "1",
            "AC4 real PhotoKit demo runs only with TEST_RUNNER_PA29_REAL_PHOTO_DEMO=1"
        )
        let app = makeApp(resetStore: true)
        app.launch()
        XCTAssertTrue(app.staticTexts["时光"].waitForExistence(timeout: 10))
        enterEntry("午饭，先记下。今晚发照片", in: app)
        openReview(in: app)

        // Before authorization: text card only.
        XCTAssertTrue(app.staticTexts["review.authorization.title"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["review.authorization.title"].label.contains("尚未授权相册"))
        XCTAssertTrue(app.staticTexts["review.textCard.title"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(app.images.matching(identifier: "review.photo.image").count, 0)
        saveScreenshot("ac4_01_review_unauthorized_text_card")

        // Explicit authorization via the system photo permission dialog.
        let authorize = app.buttons["review.authorizeButton"]
        XCTAssertTrue(authorize.waitForExistence(timeout: 5))
        authorize.tap()
        allowPhotoAccessIfPrompted()

        XCTAssertTrue(waitForStaticText(containing: "推荐原因：离当天记录最近", in: app, timeout: 20), "授权后应自动推荐 12-26 的代表照片")
        XCTAssertTrue(app.staticTexts["review.authorization.title"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["review.authorization.title"].label.contains("已授权读取本机相册"))
        XCTAssertTrue(app.images["review.photo.image"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label == %@", "自动推荐")).firstMatch.waitForExistence(timeout: 5))
        saveScreenshot("ac4_03_after_authorization_day26_auto_recommendation")

        // Day 25 has no timed journal entry: the sharper photo wins.
        var foundDay25 = false
        for _ in 0..<10 {
            if waitForVisibleStaticText(containing: "推荐原因：当天画面最清晰", in: app, timeout: 2) {
                foundDay25 = true
                break
            }
            app.swipeUp()
        }
        XCTAssertTrue(foundDay25, "12-25 无具体时刻记录，应按清晰度自动推荐")
        saveScreenshot("ac4_04_day25_auto_sharpest")

        // Replace day 26's recommendation with the other synthetic photo that day.
        scrollToTop(in: app)
        let replace26 = app.buttons["review.replaceButton.2026-12-26"]
        scrollUntilHittable(replace26, in: app)
        XCTAssertTrue(replace26.waitForExistence(timeout: 5))
        replace26.tap()
        XCTAssertTrue(app.buttons["review.replaceCandidate.1"].waitForExistence(timeout: 10), "替换面板应列出当天合成照片")
        XCTAssertTrue(app.buttons["review.replaceCandidate.0"].exists)
        saveScreenshot("ac4_05_replace_sheet")
        app.buttons["review.replaceCandidate.1"].tap()
        XCTAssertTrue(waitForStaticText(containing: "推荐原因：你手动选择的照片", in: app, timeout: 10), "替换后应显示用户选择原因")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label == %@", "已替换")).firstMatch.waitForExistence(timeout: 5))
        saveScreenshot("ac4_06_day26_replaced")

        // Restart: replacement persists.
        app.terminate()
        let relaunched = makeApp(resetStore: false)
        relaunched.launch()
        XCTAssertTrue(relaunched.staticTexts["时光"].waitForExistence(timeout: 10))
        openReview(in: relaunched)
        XCTAssertTrue(waitForStaticText(containing: "推荐原因：你手动选择的照片", in: relaunched, timeout: 20), "替换结果重启后保持")
        XCTAssertTrue(relaunched.staticTexts.matching(NSPredicate(format: "label == %@", "已替换")).firstMatch.waitForExistence(timeout: 5))
        saveScreenshot("ac4_07_restart_replaced_persisted")

        // Hide day 25's recommendation.
        let hide25 = relaunched.buttons["review.hideButton.2026-12-25"]
        scrollUntilHittable(hide25, in: relaunched)
        XCTAssertTrue(hide25.waitForExistence(timeout: 5))
        hide25.tap()
        XCTAssertTrue(waitForVisibleStaticText(containing: "已隐藏这一天的照片推荐", in: relaunched, timeout: 10), "隐藏后显示文字卡")
        saveScreenshot("ac4_08_day25_hidden")

        // Restart again: hidden state persists.
        relaunched.terminate()
        let relaunchedAgain = makeApp(resetStore: false)
        relaunchedAgain.launch()
        XCTAssertTrue(relaunchedAgain.staticTexts["时光"].waitForExistence(timeout: 10))
        openReview(in: relaunchedAgain)
        XCTAssertTrue(waitForStaticText(containing: "推荐原因：你手动选择的照片", in: relaunchedAgain, timeout: 20), "替换结果再次重启后保持")
        var sawHiddenAfterRestart = false
        for _ in 0..<10 {
            if waitForVisibleStaticText(containing: "已隐藏这一天的照片推荐", in: relaunchedAgain, timeout: 2) {
                sawHiddenAfterRestart = true
                break
            }
            relaunchedAgain.swipeUp()
        }
        XCTAssertTrue(sawHiddenAfterRestart, "隐藏结果重启后保持")
        saveScreenshot("ac4_09_restart_replaced_and_hidden_persisted")
    }

    @MainActor
    func testAC4_RealPhotoKit_Part2_AfterHostRevokeRestartClearsCacheAndShowsTextCards() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["PA29_REAL_PHOTO_DEMO"] == "1",
            "AC4 real PhotoKit demo runs only with TEST_RUNNER_PA29_REAL_PHOTO_DEMO=1"
        )
        let app = makeApp(resetStore: false)
        app.launch()
        XCTAssertTrue(app.staticTexts["时光"].waitForExistence(timeout: 10))
        openReview(in: app)

        XCTAssertTrue(app.staticTexts["review.authorization.title"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["review.authorization.title"].label.contains("未授权读取相册"))
        XCTAssertTrue(waitForVisibleStaticText(containing: "未开启相册读取，仅显示文字卡", in: app, timeout: 10))
        XCTAssertTrue(app.staticTexts["review.textCard.title"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["review.textCard.title"].firstMatch.label.contains("文字卡"))
        XCTAssertTrue(app.staticTexts["午饭，先记下。今晚发照片"].waitForExistence(timeout: 5), "撤销授权后文字卡仍可用")
        XCTAssertEqual(app.images.matching(identifier: "review.photo.image").count, 0, "撤销授权后不得保留缩略图")
        XCTAssertEqual(app.staticTexts.matching(identifier: "review.photo.reason").count, 0, "撤销授权后不得保留推荐元数据")
        saveScreenshot("ac4_10_after_revoke_text_card")

        app.terminate()
        let relaunched = makeApp(resetStore: false)
        relaunched.launch()
        XCTAssertTrue(relaunched.staticTexts["时光"].waitForExistence(timeout: 10))
        openReview(in: relaunched)
        XCTAssertTrue(relaunched.staticTexts["review.textCard.title"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(relaunched.images.matching(identifier: "review.photo.image").count, 0)
        XCTAssertEqual(relaunched.staticTexts.matching(identifier: "review.photo.reason").count, 0)
        saveScreenshot("ac4_11_after_revoke_restart_still_text_card")
    }
}
