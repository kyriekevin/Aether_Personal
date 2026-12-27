import XCTest
import UIKit

/// PA-29: 回顾 daily representative photo workflow through the public UI.
/// Uses a synthetic, file-backed photo library injected through the DEBUG photo-library seam
/// (`--personal-photo-fixture-dir`). No real photo library is read.
final class PhotoReviewUITests: XCTestCase {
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
        let name = "personal-pa29-uitest-\(UUID().uuidString)"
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

    // MARK: - Synthetic photo fixture helpers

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
    ) throws -> FixtureAsset {
        let fileName = "\(id.replacingOccurrences(of: "/", with: "_")).png"
        try imageData.write(to: fixtureDir.appendingPathComponent(fileName), options: [.atomic])
        let asset = FixtureAsset(
            localIdentifier: id,
            creationDate: creationDate,
            pixelWidth: pixelWidth,
            pixelHeight: pixelHeight,
            isFavorite: isFavorite,
            file: fileName
        )
        manifest.assets.append(asset)
        return asset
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
    private func makeApp(resetStore: Bool = false, fixedClock: String = "2026-12-26T12:34:00+08:00", tz: String = "Asia/Shanghai") -> XCUIApplication {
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
    private func openReview(in app: XCUIApplication) {
        let entry = app.buttons["timeline.openReview"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 8), "时光页必须提供「回顾」入口")
        entry.tap()
        XCTAssertTrue(app.navigationBars["回顾"].waitForExistence(timeout: 8), "回顾页应打开")
    }

    @MainActor
    private func enterEntry(_ text: String, in app: XCUIApplication) {
        let editor = app.textViews["timeline.composer.input"]
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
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

    private func fixtureImageFiles() throws -> [String: Data] {
        let urls = try FileManager.default.contentsOfDirectory(at: fixtureDir, includingPropertiesForKeys: nil)
        var result: [String: Data] = [:]
        for url in urls where url.pathExtension == "png" {
            result[url.lastPathComponent] = try Data(contentsOf: url)
        }
        return result
    }

    @MainActor
    private func waitForStaticText(containing text: String, in app: XCUIApplication, timeout: TimeInterval = 10) -> Bool {
        let element = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if element.exists { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return element.exists
    }

    @MainActor
    private func scrollUntilHittable(_ element: XCUIElement, in app: XCUIApplication, maxSwipes: Int = 8) {
        for _ in 0..<maxSwipes {
            if element.exists && element.isHittable { return }
            app.swipeUp()
        }
    }

    @MainActor
    private func saveScreenshotIfRequested(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["PA29_EVIDENCE_DIR"], !dir.isEmpty else { return }
        let url = URL(fileURLWithPath: dir).appendingPathComponent("\(name).png")
        let data = XCUIScreen.main.screenshot().pngRepresentation
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url)
    }

    @MainActor
    private func assertUsablePrimaryAction(_ element: XCUIElement, name: String, in app: XCUIApplication) {
        XCTAssertTrue(element.exists, "\(name) must exist in accessibility large text")
        XCTAssertTrue(element.waitForExistence(timeout: 5), "\(name) must appear")
        XCTAssertTrue(element.isHittable, "\(name) must be hittable in accessibility large text")
        XCTAssertGreaterThanOrEqual(element.frame.height, 44.0, "\(name) touch target must be at least 44pt")
        XCTAssertGreaterThan(element.frame.width, 0, "\(name) must have visible width")
        let windowFrame = app.windows.firstMatch.frame
        XCTAssertGreaterThanOrEqual(element.frame.minX, windowFrame.minX - 1, "\(name) must not be clipped on the leading edge")
        XCTAssertLessThanOrEqual(element.frame.maxX, windowFrame.maxX + 1, "\(name) must not be clipped on the trailing edge")
        XCTAssertGreaterThanOrEqual(element.frame.minY, windowFrame.minY - 1, "\(name) must not be clipped at the top")
        XCTAssertLessThanOrEqual(element.frame.maxY, windowFrame.maxY + 1, "\(name) must not be clipped at the bottom")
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
        guard count > 0 else { return nil }
        return total / Double(count)
    }

    // MARK: - AC1: authorized flow recommends one representative photo per day with reason

    @MainActor
    func testAC1_AuthorizedAutoRecommendsRepresentativePhotoWithReason() throws {
        try writeAuthorization("notDetermined")
        try addAsset(
            id: "near-photo",
            creationDate: iso(2026, 12, 26, 12, 30),
            imageData: PhotoTestImages.solidPNG(color: .systemBlue, width: 640, height: 480)
        )
        try addAsset(
            id: "far-sharp-photo",
            creationDate: iso(2026, 12, 26, 20, 0),
            imageData: PhotoTestImages.checkerboardPNG(width: 640, height: 480, cell: 16)
        )
        try writeManifest()

        let app = makeApp(resetStore: true)
        app.launch()
        XCTAssertTrue(app.staticTexts["时光"].waitForExistence(timeout: 8))
        enterEntry("午饭，先记下。", in: app)
        openReview(in: app)

        XCTAssertTrue(app.staticTexts["review.authorization.title"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["review.authorization.title"].label.contains("尚未授权相册"))
        XCTAssertTrue(app.staticTexts["review.textCard.title"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertEqual(readsLogText(), "", "未授权前不得读取相册")

        let authorize = app.buttons["review.authorizeButton"]
        XCTAssertTrue(authorize.waitForExistence(timeout: 5))
        authorize.tap()

        let reason = app.staticTexts["review.photo.reason"].firstMatch
        XCTAssertTrue(reason.waitForExistence(timeout: 10), "授权后应自动显示每日代表照片与推荐原因")
        XCTAssertEqual(reason.label, "推荐原因：离当天记录最近")
        XCTAssertTrue(app.images["review.photo.image"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["review.photo.source"].firstMatch.label, "自动推荐")
        XCTAssertTrue(app.staticTexts["review.authorization.title"].label.contains("已授权读取本机相册"))
        XCTAssertTrue(readsLogText().contains("fetch"), "授权后应读取一次相册元数据")
        XCTAssertTrue(readsLogText().contains("thumbnail near-photo"), "应加载推荐照片的缩略图")
    }


    // MARK: - AC2: replace and hide persist across restart; original photos untouched

    @MainActor
    func testAC2_ReplaceAndHidePersistAcrossRestartAndHidePreservesOriginalPhotos() throws {
        try writeAuthorization("authorized")
        try addAsset(
            id: "near-26",
            creationDate: iso(2026, 12, 26, 12, 30),
            imageData: PhotoTestImages.solidPNG(color: .systemBlue, width: 640, height: 480)
        )
        try addAsset(
            id: "far-26",
            creationDate: iso(2026, 12, 26, 20, 0),
            imageData: PhotoTestImages.checkerboardPNG(width: 640, height: 480, cell: 16)
        )
        try addAsset(
            id: "only-25",
            creationDate: iso(2026, 12, 25, 9, 0),
            imageData: PhotoTestImages.solidPNG(color: .systemGreen, width: 640, height: 480)
        )
        try writeManifest()
        let originalFiles = try fixtureImageFiles()

        let app = makeApp(resetStore: true)
        app.launch()
        XCTAssertTrue(app.staticTexts["时光"].waitForExistence(timeout: 8))
        enterEntry("午饭，先记下。", in: app)
        openReview(in: app)

        XCTAssertTrue(waitForStaticText(containing: "推荐原因：离当天记录最近", in: app), "授权后应自动推荐")
        XCTAssertTrue(app.images["review.photo.image"].firstMatch.waitForExistence(timeout: 5))

        // Replace day 26's recommendation.
        let replace26 = app.buttons["review.replaceButton.2026-12-26"]
        scrollUntilHittable(replace26, in: app)
        XCTAssertTrue(replace26.waitForExistence(timeout: 5))
        replace26.tap()
        XCTAssertTrue(app.buttons["review.replaceCandidate.1"].waitForExistence(timeout: 8), "替换面板应列出当天照片")
        XCTAssertTrue(app.buttons["review.replaceCandidate.0"].exists)
        app.buttons["review.replaceCandidate.1"].tap()
        XCTAssertTrue(waitForStaticText(containing: "推荐原因：你手动选择的照片", in: app), "替换后应显示用户选择原因")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label == %@", "已替换")).firstMatch.waitForExistence(timeout: 5))

        // Hide day 25's recommendation.
        let hide25 = app.buttons["review.hideButton.2026-12-25"]
        scrollUntilHittable(hide25, in: app)
        XCTAssertTrue(hide25.waitForExistence(timeout: 5))
        hide25.tap()
        XCTAssertTrue(waitForStaticText(containing: "已隐藏这一天的照片推荐", in: app), "隐藏后显示文字卡")
        XCTAssertEqual(try fixtureImageFiles(), originalFiles, "隐藏不得删除或修改原相册照片文件")
        let manifestAfterOperations = try Data(contentsOf: fixtureDir.appendingPathComponent("manifest.json"))
        let decodedAfterOperations = try JSONDecoder().decode(FixtureManifest.self, from: manifestAfterOperations)
        XCTAssertEqual(decodedAfterOperations.assets.count, 3)

        // Restart: replacement and hidden state persist; hidden day loads no thumbnail.
        app.terminate()
        resetReadsLog()
        let relaunched = makeApp(resetStore: false)
        relaunched.launch()
        XCTAssertTrue(relaunched.staticTexts["时光"].waitForExistence(timeout: 8))
        openReview(in: relaunched)
        XCTAssertTrue(waitForStaticText(containing: "推荐原因：你手动选择的照片", in: relaunched), "替换结果重启后保持")
        XCTAssertTrue(relaunched.staticTexts.matching(NSPredicate(format: "label == %@", "已替换")).firstMatch.waitForExistence(timeout: 5))
        let hideAfterRestart = relaunched.buttons["review.hideButton.2026-12-25"]
        scrollUntilHittable(hideAfterRestart, in: relaunched, maxSwipes: 4)
        XCTAssertTrue(waitForStaticText(containing: "已隐藏这一天的照片推荐", in: relaunched), "隐藏结果重启后保持")
        XCTAssertEqual(try fixtureImageFiles(), originalFiles, "重启后原相册照片仍在且未修改")
        XCTAssertFalse(readsLogText().contains("thumbnail only-25"), "隐藏后的日子重启也不应加载缩略图")
    }

    // MARK: - AC3: revoked authorization clears cache and downgrades to text cards

    @MainActor
    func testAC3_RevokedAuthorizationRestartClearsCacheAndDowngradesToTextCards() throws {
        try writeAuthorization("authorized")
        try addAsset(
            id: "near-26",
            creationDate: iso(2026, 12, 26, 12, 30),
            imageData: PhotoTestImages.solidPNG(color: .systemBlue, width: 640, height: 480)
        )
        try addAsset(
            id: "far-26",
            creationDate: iso(2026, 12, 26, 20, 0),
            imageData: PhotoTestImages.checkerboardPNG(width: 640, height: 480, cell: 16)
        )
        try writeManifest()

        let app = makeApp(resetStore: true)
        app.launch()
        XCTAssertTrue(app.staticTexts["时光"].waitForExistence(timeout: 8))
        enterEntry("午饭，先记下。", in: app)
        openReview(in: app)
        XCTAssertTrue(waitForStaticText(containing: "推荐原因：离当天记录最近", in: app))

        // Replace so the cache carries a user-chosen photo identifier that must be cleared on revoke.
        let replace26 = app.buttons["review.replaceButton.2026-12-26"]
        scrollUntilHittable(replace26, in: app)
        replace26.tap()
        XCTAssertTrue(app.buttons["review.replaceCandidate.1"].waitForExistence(timeout: 8))
        app.buttons["review.replaceCandidate.1"].tap()
        XCTAssertTrue(waitForStaticText(containing: "推荐原因：你手动选择的照片", in: app))
        app.terminate()

        // Revoke authorization while the app is closed, then restart against the same store.
        try writeAuthorization("denied")
        resetReadsLog()
        let revoked = makeApp(resetStore: false)
        revoked.launch()
        XCTAssertTrue(revoked.staticTexts["时光"].waitForExistence(timeout: 8))
        openReview(in: revoked)

        XCTAssertTrue(revoked.staticTexts["review.authorization.title"].waitForExistence(timeout: 8))
        XCTAssertTrue(revoked.staticTexts["review.authorization.title"].label.contains("未授权读取相册"))
        XCTAssertTrue(revoked.staticTexts["review.textCard.title"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertTrue(revoked.staticTexts["review.textCard.title"].firstMatch.label.contains("文字卡"))
        XCTAssertTrue(revoked.staticTexts["午饭，先记下。"].waitForExistence(timeout: 5), "文字卡仍可用")
        XCTAssertEqual(revoked.images.matching(identifier: "review.photo.image").count, 0, "撤销授权后不得保留缩略图")
        XCTAssertEqual(revoked.staticTexts.matching(identifier: "review.photo.reason").count, 0, "撤销授权后不得保留推荐元数据")
        XCTAssertEqual(readsLogText(), "", "撤销授权后不得读取相册或缩略图")

        // Restart again while still revoked: remains text cards.
        revoked.terminate()
        let revokedAgain = makeApp(resetStore: false)
        revokedAgain.launch()
        XCTAssertTrue(revokedAgain.staticTexts["时光"].waitForExistence(timeout: 8))
        openReview(in: revokedAgain)
        XCTAssertTrue(revokedAgain.staticTexts["review.textCard.title"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertEqual(revokedAgain.images.matching(identifier: "review.photo.image").count, 0)
        XCTAssertEqual(readsLogText(), "")

        // Re-granting without any cached choice recomputes the automatic recommendation
        // (the previous user-replaced photo identifier was cleared, not kept).
        revokedAgain.terminate()
        try writeAuthorization("authorized")
        resetReadsLog()
        let regranted = makeApp(resetStore: false)
        regranted.launch()
        XCTAssertTrue(regranted.staticTexts["时光"].waitForExistence(timeout: 8))
        openReview(in: regranted)
        XCTAssertTrue(waitForStaticText(containing: "推荐原因：离当天记录最近", in: regranted), "清除缓存后重新授权应重新自动推荐")
        XCTAssertTrue(regranted.staticTexts.matching(NSPredicate(format: "label == %@", "自动推荐")).firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(regranted.staticTexts.matching(NSPredicate(format: "label == %@", "已替换")).firstMatch.exists)
    }

    // MARK: - AC1: denied / unauthorized shows text card and zero photo reads

    @MainActor
    func testAC1_DeniedAuthorizationShowsTextCardAndPerformsZeroPhotoReads() throws {
        try writeAuthorization("denied")
        try addAsset(
            id: "denied-photo-a",
            creationDate: iso(2026, 12, 26, 12, 30),
            imageData: PhotoTestImages.solidPNG(color: .systemBlue, width: 640, height: 480)
        )
        try writeManifest()

        let app = makeApp(resetStore: true)
        app.launch()
        XCTAssertTrue(app.staticTexts["时光"].waitForExistence(timeout: 8))
        enterEntry("拒绝相册也能看这段文字", in: app)
        openReview(in: app)

        XCTAssertTrue(app.staticTexts["review.authorization.title"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["review.authorization.title"].label.contains("未授权读取相册"))
        XCTAssertTrue(app.staticTexts["review.textCard.title"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["review.textCard.title"].firstMatch.label.contains("文字卡"))
        XCTAssertTrue(app.staticTexts["拒绝相册也能看这段文字"].waitForExistence(timeout: 5), "文字卡仍需显示当天的文字记录")
        XCTAssertEqual(app.images.matching(identifier: "review.photo.image").count, 0, "未授权时不得显示照片")
        XCTAssertEqual(app.staticTexts.matching(identifier: "review.photo.reason").count, 0, "未授权时不得显示推荐原因")
        XCTAssertEqual(readsLogText(), "", "未授权时不得读取相册或缩略图")
    }

    // MARK: - AX: Accessibility Extra-Extra-Large + Dark Mode keeps review primary actions usable

    @MainActor
    func testAX_LargeTextDarkModePrimaryActionsUsable() throws {
        try writeAuthorization("notDetermined")
        try addAsset(
            id: "ax-near-26",
            creationDate: iso(2026, 12, 26, 12, 30),
            imageData: PhotoTestImages.solidPNG(color: .systemBlue, width: 640, height: 480)
        )
        try addAsset(
            id: "ax-far-26",
            creationDate: iso(2026, 12, 26, 20, 0),
            imageData: PhotoTestImages.checkerboardPNG(width: 640, height: 480, cell: 16)
        )
        try writeManifest()

        let app = makeApp(resetStore: true)
        app.launchArguments += [
            "-UIPreferredContentSizeCategoryName",
            "UICTContentSizeCategoryAccessibilityExtraExtraLarge"
        ]
        app.launch()
        XCTAssertTrue(app.staticTexts["时光"].waitForExistence(timeout: 10))
        enterEntry("大字与深色模式也能回顾", in: app)

        // Screen must actually be in dark mode; left content margin is systemGroupedBackground.
        let darkBrightness = try XCTUnwrap(leftMarginBrightness(of: XCUIScreen.main.screenshot().image))
        XCTAssertLessThan(darkBrightness, 0.35, "Expected dark appearance; left margin brightness was \(darkBrightness)")

        let reviewEntry = app.buttons["timeline.openReview"].firstMatch
        assertUsablePrimaryAction(reviewEntry, name: "timeline.openReview", in: app)
        saveScreenshotIfRequested("ax_01_timeline_dark_large")

        reviewEntry.tap()
        XCTAssertTrue(app.navigationBars["回顾"].waitForExistence(timeout: 10))

        let authorize = app.buttons["review.authorizeButton"]
        XCTAssertTrue(authorize.waitForExistence(timeout: 10))
        assertUsablePrimaryAction(authorize, name: "review.authorizeButton", in: app)
        XCTAssertTrue(app.staticTexts["review.textCard.title"].firstMatch.waitForExistence(timeout: 8))
        saveScreenshotIfRequested("ax_02_review_unauthorized_dark_large")

        authorize.tap()
        XCTAssertTrue(waitForStaticText(containing: "推荐原因：离当天记录最近", in: app, timeout: 10))
        XCTAssertTrue(app.images["review.photo.image"].firstMatch.waitForExistence(timeout: 8))

        let replace = app.buttons["review.replaceButton.2026-12-26"]
        scrollUntilHittable(replace, in: app)
        assertUsablePrimaryAction(replace, name: "review.replaceButton.2026-12-26", in: app)
        saveScreenshotIfRequested("ax_03_review_authorized_dark_large")

        let hide = app.buttons["review.hideButton.2026-12-26"]
        scrollUntilHittable(hide, in: app)
        assertUsablePrimaryAction(hide, name: "review.hideButton.2026-12-26", in: app)
        saveScreenshotIfRequested("ax_04_review_authorized_actions_dark_large")
    }
}
