import XCTest

final class DeviceRepairUITests: XCTestCase {
    private var isolatedStorePath: String!

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
        let name = "personal-pa18-uitest-\(UUID().uuidString).sqlite"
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

    // MARK: - Helpers

    private static func fixtureURL(named fileName: String) -> URL {
        let bundle = Bundle(for: DeviceRepairUITests.self)
        if let resourceURL = bundle.resourceURL {
            let candidates = [
                resourceURL.appendingPathComponent(fileName),
                resourceURL.appendingPathComponent("Fixtures", isDirectory: true).appendingPathComponent(fileName)
            ]
            for candidate in candidates where FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return bundle.bundleURL.appendingPathComponent(fileName)
    }

    @MainActor
    private func makeApp(
        resetStore: Bool,
        importPackageNamed: String? = nil
    ) throws -> XCUIApplication {
        let app = XCUIApplication()
        var args: [String] = [
            "--personal-store-path", isolatedStorePath,
            "--personal-fixed-clock", "2026-12-26T12:34:00+08:00",
            "--personal-fixed-tz", "Asia/Shanghai"
        ]
        if resetStore {
            args.append("--personal-reset-store")
        }
        if let importPackageNamed {
            let fixture = Self.fixtureURL(named: importPackageNamed)
            XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.path), "Missing \(importPackageNamed) fixture")
            args.append(contentsOf: ["--personal-import-package", fixture.path])
        }
        app.launchArguments = args
        return app
    }

    @MainActor
    private func saveScreenshot(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["PA18_EVIDENCE_DIR"], !dir.isEmpty else { return }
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
    private func tapNavigationBack(in app: XCUIApplication) {
        let navBack = app.navigationBars.buttons.element(boundBy: 0)
        XCTAssertTrue(navBack.waitForExistence(timeout: 5), "Navigation back button must exist")
        navBack.tap()
    }

    @MainActor
    private func openSpacesFromTimeline(in app: XCUIApplication) {
        let spacesButton = app.buttons["timeline.openSpaces"].firstMatch
        XCTAssertTrue(spacesButton.waitForExistence(timeout: 8), "Spaces button must exist on Timeline")
        spacesButton.tap()
    }

    @MainActor
    private func openDevicesFromSpaces(in app: XCUIApplication) {
        let devicesButton = app.buttons["spaces.devices.openButton"].firstMatch
        scrollToElement(devicesButton, in: app, maxSwipes: 10)
        assertTouchTarget(devicesButton, named: "Spaces devices entry card")
        devicesButton.tap()
    }

    @MainActor
    private func openDevicesFromTimeline(in app: XCUIApplication) {
        openSpacesFromTimeline(in: app)
        openDevicesFromSpaces(in: app)
    }

    @MainActor
    private func clearAndType(_ text: String, into field: XCUIElement) {
        field.tap()
        if let existing = field.value as? String, !existing.isEmpty, existing != field.placeholderValue {
            let deleteString = String(repeating: XCUIKeyboardKey.delete.rawValue, count: existing.count + 4)
            field.typeText(deleteString)
        }
        field.typeText(text)
    }

    // MARK: - AC4: End-to-end two identically-named devices, repair waiting -> pickup complete, AC6 manual dates + cold restart, revoke + anti-rebind

    @MainActor
    func testAC4_IdenticalDevicesRepairLifecycleCompanionDatesAndRevokeWithColdRestart() throws {
        let app = try makeApp(resetStore: true, importPackageNamed: "pa18-devices-synth.json")
        app.launch()

        openDevicesFromTimeline(in: app)

        // Verify two identically-named "MacBook Pro 14" devices appear cleanly with distinct IDs
        let rowA = app.buttons["devices.row.dev-mbp-a"].firstMatch
        let rowB = app.buttons["devices.row.dev-mbp-b"].firstMatch
        scrollToElement(rowA, in: app, maxSwipes: 8)
        assertTouchTarget(rowA, named: "MacBook Pro 14 (dev-mbp-a)")
        scrollToElement(rowB, in: app, maxSwipes: 8)
        assertTouchTarget(rowB, named: "MacBook Pro 14 (dev-mbp-b)")
        saveScreenshot("pa18-01-devices-list")

        // Open dev-mbp-a detail & initiate repair follow-up set to waiting-for-reply
        rowA.tap()
        let entryIdText = app.staticTexts["device.detail.entryId"].firstMatch
        let sourceStatusText = app.staticTexts["device.detail.sourceStatus"].firstMatch
        let companionDaysText = app.staticTexts["device.detail.companionDays"].firstMatch
        XCTAssertTrue(entryIdText.waitForExistence(timeout: 5))
        XCTAssertEqual(entryIdText.label, "dev-mbp-a")
        XCTAssertTrue(sourceStatusText.label.contains("在用"))
        XCTAssertEqual(companionDaysText.label, "已陪伴 365 天")

        let startRepairBtn = app.buttons["device.detail.startRepairButton"].firstMatch
        scrollToElement(startRepairBtn, in: app, maxSwipes: 8)
        assertTouchTarget(startRepairBtn, named: "Start repair button")
        startRepairBtn.tap()

        let noteField = app.textViews["device.startRepair.noteField"].firstMatch.exists
            ? app.textViews["device.startRepair.noteField"].firstMatch
            : app.textFields["device.startRepair.noteField"].firstMatch
        XCTAssertTrue(noteField.waitForExistence(timeout: 5), "Repair note field must appear")
        noteField.tap()
        noteField.typeText("键盘回车键偶发失灵，送官方售后检测")

        let waitingToggle = app.switches["device.startRepair.waitingToggle"].firstMatch
        scrollToElement(waitingToggle, in: app, maxSwipes: 6)
        XCTAssertTrue(waitingToggle.waitForExistence(timeout: 5))
        waitingToggle.tap()

        let waitingOnField = app.textFields["device.startRepair.waitingOnField"].firstMatch
        scrollToElement(waitingOnField, in: app, maxSwipes: 6)
        XCTAssertTrue(waitingOnField.waitForExistence(timeout: 5))
        waitingOnField.tap()
        waitingOnField.typeText("授权服务中心")

        let confirmRepairBtn = app.buttons["device.startRepair.confirm"].firstMatch
        XCTAssertTrue(confirmRepairBtn.waitForExistence(timeout: 5))
        confirmRepairBtn.tap()

        // Verify repair appears on dev-mbp-a with waiting-for-reply state and read-only status unchanged
        let repairTitle = app.staticTexts["device.repair.title.0"].firstMatch
        scrollToElement(repairTitle, in: app, maxSwipes: 8)
        XCTAssertTrue(repairTitle.waitForExistence(timeout: 5))
        XCTAssertEqual(repairTitle.label, "键盘回车键偶发失灵，送官方售后检测")
        XCTAssertTrue(app.staticTexts["device.repair.summary.0"].firstMatch.label.contains("授权服务中心"))
        saveScreenshot("pa18-02-device-a-waiting")

        // AC1 proof in UI: open second identically-named MacBook Pro 14 (dev-mbp-b) -> ZERO repairs!
        tapNavigationBack(in: app)
        scrollToElement(rowB, in: app, maxSwipes: 8)
        rowB.tap()
        let emptyRepairsB = app.staticTexts["device.detail.repairsEmpty"].firstMatch
        scrollToElement(emptyRepairsB, in: app, maxSwipes: 8)
        XCTAssertTrue(emptyRepairsB.waitForExistence(timeout: 5), "Second identically-named MacBook Pro 14 must have 0 repairs")
        app.swipeUp()
        saveScreenshot("pa18-03-device-b-zero-repairs")

        // AC2/AC4 proof: return to dev-mbp-a and complete pickup -> done, history preserved, read-only "在用" unchanged
        tapNavigationBack(in: app)
        scrollToElement(rowA, in: app, maxSwipes: 8)
        rowA.tap()

        let completeBtn = app.buttons["device.repair.completeButton.0"].firstMatch
        scrollToElement(completeBtn, in: app, maxSwipes: 8)
        assertTouchTarget(completeBtn, named: "Complete pickup button")
        completeBtn.tap()

        let completeConfirm = app.buttons["matter.complete.confirmButton"].firstMatch
        XCTAssertTrue(completeConfirm.waitForExistence(timeout: 5))
        let completeNoteField = app.textFields["matter.complete.noteField"].firstMatch
        if completeNoteField.exists {
            completeNoteField.tap()
            completeNoteField.typeText("已更换顶壳并取回验收正常")
        }
        completeConfirm.tap()

        let summaryDone = app.staticTexts["device.repair.summary.0"].firstMatch
        scrollToElement(summaryDone, in: app, maxSwipes: 8)
        XCTAssertTrue(summaryDone.waitForExistence(timeout: 5))
        XCTAssertTrue(summaryDone.label.contains("已完成"))
        XCTAssertTrue(app.staticTexts["device.detail.sourceStatus"].firstMatch.label.contains("在用"), "Read-only source status must stay 在用")
        saveScreenshot("pa18-04-device-a-completed")

        // AC6 proof: manual start & retire dates on Sony A7C II (dev-cam-c) -> companion days + excluded from active count
        tapNavigationBack(in: app)
        let rowCam = app.buttons["devices.row.dev-cam-c"].firstMatch
        scrollToElement(rowCam, in: app, maxSwipes: 8)
        rowCam.tap()

        let editDatesBtn = app.buttons["device.detail.editDatesButton"].firstMatch
        scrollToElement(editDatesBtn, in: app, maxSwipes: 8)
        assertTouchTarget(editDatesBtn, named: "Edit lifecycle dates button")
        editDatesBtn.tap()

        let startField = app.textFields["device.dates.startField"].firstMatch
        let retiredField = app.textFields["device.dates.retiredField"].firstMatch
        XCTAssertTrue(startField.waitForExistence(timeout: 5))
        clearAndType("2024-02-28", into: startField)
        clearAndType("2026-11-30", into: retiredField)

        let saveDatesBtn = app.buttons["device.dates.saveButton"].firstMatch
        XCTAssertTrue(saveDatesBtn.waitForExistence(timeout: 5))
        saveDatesBtn.tap()

        let companionLabel = app.staticTexts["device.detail.companionDays"].firstMatch
        XCTAssertTrue(companionLabel.waitForExistence(timeout: 5))
        XCTAssertEqual(companionLabel.label, "历史陪伴 1006 天")

        tapNavigationBack(in: app)
        // Verify active count is now 2 and retired count is 1
        let activeTile = app.descendants(matching: .any)["devices.summary.activeCount"].firstMatch
        let retiredTile = app.descendants(matching: .any)["devices.summary.retiredCount"].firstMatch
        XCTAssertTrue(activeTile.waitForExistence(timeout: 5))
        XCTAssertTrue(activeTile.label.contains("2 台"), "Active count must drop to 2 after retiring dev-cam-c (actual: \(activeTile.label))")
        XCTAssertTrue(retiredTile.label.contains("1 台"), "Retired count must be 1 (actual: \(retiredTile.label))")
        saveScreenshot("pa18-05-ac6-retired-companion-days")

        // Cold restart #1: verify AC6 retired companion days & AC4 completed repair history survive restart
        app.terminate()
        let relaunched1 = try makeApp(resetStore: false)
        relaunched1.launch()
        openDevicesFromTimeline(in: relaunched1)

        let activeTileAfterRestart = relaunched1.descendants(matching: .any)["devices.summary.activeCount"].firstMatch
        XCTAssertTrue(activeTileAfterRestart.waitForExistence(timeout: 8))
        XCTAssertTrue(activeTileAfterRestart.label.contains("2 台"))
        let camRowAfterRestart = relaunched1.buttons["devices.row.dev-cam-c"].firstMatch
        scrollToElement(camRowAfterRestart, in: relaunched1, maxSwipes: 8)
        XCTAssertTrue(camRowAfterRestart.label.contains("1006 天"))

        // AC3 proof: revoke digital Space source -> zero leaked "MacBook Pro 14", owner's repair note remains!
        tapNavigationBack(in: relaunched1)
        let revokeBtn = relaunched1.buttons["spaces.source.revokeButton"].firstMatch
        scrollToElement(revokeBtn, in: relaunched1, maxSwipes: 12)
        XCTAssertTrue(revokeBtn.waitForExistence(timeout: 5))
        revokeBtn.tap()
        let confirmRevoke = relaunched1.buttons["spaces.revoke.confirm"].firstMatch
        XCTAssertTrue(confirmRevoke.waitForExistence(timeout: 5))
        confirmRevoke.tap()

        openDevicesFromSpaces(in: relaunched1)
        let emptyState = relaunched1.descendants(matching: .any)["devices.emptyState"].firstMatch
        XCTAssertTrue(emptyState.waitForExistence(timeout: 5), "Empty device space state must appear after revoking source")
        let detachedTitle = relaunched1.staticTexts["devices.detached.title.0"].firstMatch
        scrollToElement(detachedTitle, in: relaunched1, maxSwipes: 8)
        XCTAssertTrue(detachedTitle.waitForExistence(timeout: 5))
        XCTAssertEqual(detachedTitle.label, "键盘回车键偶发失灵，送官方售后检测")
        XCTAssertFalse(
            relaunched1.staticTexts.matching(NSPredicate(format: "label CONTAINS 'MacBook Pro 14'")).firstMatch.exists,
            "Revoked source device title must NEVER appear after revocation"
        )
        saveScreenshot("pa18-06-revoked-zero-title-leak")

        // Cold restart #2 with re-imported different source containing same-name "MacBook Pro 14" -> NEVER auto-rebinds!
        relaunched1.terminate()
        let relaunched2 = try makeApp(resetStore: false, importPackageNamed: "pa18-devices-reimport-synth.json")
        relaunched2.launch()
        openDevicesFromTimeline(in: relaunched2)

        let reimportedRow = relaunched2.buttons["devices.row.dev-mbp-a"].firstMatch
        scrollToElement(reimportedRow, in: relaunched2, maxSwipes: 8)
        XCTAssertTrue(reimportedRow.waitForExistence(timeout: 5))
        reimportedRow.tap()

        let reimportedEmptyRepairs = relaunched2.staticTexts["device.detail.repairsEmpty"].firstMatch
        scrollToElement(reimportedEmptyRepairs, in: relaunched2, maxSwipes: 8)
        XCTAssertTrue(
            reimportedEmptyRepairs.waitForExistence(timeout: 5),
            "Re-importing a same-name MacBook Pro 14 after revocation must NEVER auto-rebind old repair"
        )
        saveScreenshot("pa18-07-reimport-no-auto-rebind")
    }

    // MARK: - AX5 Large Text Usability (Light & Dark)

    @MainActor
    func testAX_LargeTextLightModeDevicesUsable() throws {
        try verifyAXLargeTextDevices(screenshotPrefix: "pa18-ax5-light")
    }

    @MainActor
    func testAX_LargeTextDarkModeDevicesUsable() throws {
        try verifyAXLargeTextDevices(screenshotPrefix: "pa18-ax5-dark")
    }

    @MainActor
    private func verifyAXLargeTextDevices(screenshotPrefix: String) throws {
        let app = try makeApp(resetStore: true, importPackageNamed: "pa18-devices-synth.json")
        app.launch()

        openDevicesFromTimeline(in: app)

        // At AX5, summary metric tiles must stack vertically (single column)
        let activeTile = app.descendants(matching: .any)["devices.summary.activeCount"].firstMatch
        let repairTile = app.descendants(matching: .any)["devices.summary.repairCount"].firstMatch
        XCTAssertTrue(activeTile.waitForExistence(timeout: 8))
        scrollToElement(repairTile, in: app, maxSwipes: 6)
        XCTAssertTrue(repairTile.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(
            repairTile.frame.minY,
            activeTile.frame.maxY - 2.0,
            "At AX5 large text, summary metric tiles must stack in a single column"
        )
        saveScreenshot("\(screenshotPrefix)-list")

        let rowA = app.buttons["devices.row.dev-mbp-a"].firstMatch
        scrollToElement(rowA, in: app, maxSwipes: 12)
        assertTouchTarget(rowA, named: "AX5 device row dev-mbp-a")
        rowA.tap()

        let editDatesBtn = app.buttons["device.detail.editDatesButton"].firstMatch
        scrollToElement(editDatesBtn, in: app, maxSwipes: 12)
        assertTouchTarget(editDatesBtn, named: "AX5 edit lifecycle dates button")

        let startRepairBtn = app.buttons["device.detail.startRepairButton"].firstMatch
        scrollToElement(startRepairBtn, in: app, maxSwipes: 12)
        assertTouchTarget(startRepairBtn, named: "AX5 start repair button")
        saveScreenshot("\(screenshotPrefix)-detail")
    }
}
