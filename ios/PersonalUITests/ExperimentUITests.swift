import XCTest

final class ExperimentUITests: XCTestCase {
    private var isolatedStorePath: String!

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
        let name = "personal-pa17-uitest-\(UUID().uuidString).sqlite"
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
        let bundle = Bundle(for: ExperimentUITests.self)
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
        seedExperimentDemo: Bool = false,
        importHealthPackage: Bool = false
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
        if importHealthPackage {
            let fixture = Self.fixtureURL(named: "pa17-health-synth.json")
            XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.path), "Missing pa17-health-synth.json fixture")
            args.append(contentsOf: ["--personal-import-package", fixture.path])
        }
        if seedExperimentDemo {
            args.append("--personal-seed-experiment-demo")
        }
        app.launchArguments = args
        return app
    }

    @MainActor
    private func saveScreenshot(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["PA17_EVIDENCE_DIR"], !dir.isEmpty else { return }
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
    private func scrollUntilFullyVisibleAboveBottomBar(
        _ element: XCUIElement,
        bottomBar: XCUIElement,
        in app: XCUIApplication,
        maxSwipes: Int = 14
    ) {
        let scrollContainer = app.scrollViews.firstMatch
        for _ in 0..<maxSwipes {
            if element.exists && element.isHittable && bottomBar.exists {
                let frame = element.frame
                let barTop = bottomBar.frame.minY
                if frame.height > 0 && frame.minY >= 64.0 && frame.maxY <= barTop - 8.0 {
                    return
                }
            }
            if scrollContainer.exists {
                scrollContainer.swipeUp()
            } else {
                app.swipeUp()
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
    }

    @MainActor
    private func tapNavigationBack(in app: XCUIApplication) {
        let navBack = app.navigationBars.buttons.element(boundBy: 0)
        XCTAssertTrue(navBack.waitForExistence(timeout: 5), "Navigation back button must exist")
        navBack.tap()
    }

    @MainActor
    private func openExperimentFromTimeline(in app: XCUIApplication) {
        let spacesButton = app.buttons["timeline.openSpaces"].firstMatch
        XCTAssertTrue(spacesButton.waitForExistence(timeout: 8), "Spaces button must exist on Timeline")
        spacesButton.tap()

        let expButton = app.buttons["spaces.experiment.openButton"].firstMatch
        scrollToElement(expButton, in: app, maxSwipes: 10)
        XCTAssertTrue(expButton.waitForExistence(timeout: 5), "Experiment entry card must exist in Spaces")
        expButton.tap()
    }

    // MARK: - AC4: Synthetic 6 paired days (7.0 h vs 8.0 h, diff -1.0 h), exclusions, both-sides provenance & drill-down, revoke + cold restart

    @MainActor
    func testAC4_SixPairedDaysExclusionsProvenanceAndRevokeWithColdRestart() throws {
        let app = try makeApp(resetStore: true, seedExperimentDemo: true, importHealthPackage: true)
        app.launch()

        openExperimentFromTimeline(in: app)

        let summaryCard = app.otherElements["experiment.summary.card"].firstMatch
        XCTAssertTrue(summaryCard.waitForExistence(timeout: 8), "Summary card must appear when health source is authorized")

        let lateMean = app.staticTexts["experiment.group.lateCoffee.mean"].firstMatch
        let noCoffeeMean = app.staticTexts["experiment.group.explicitNoCoffee.mean"].firstMatch
        let diffText = app.staticTexts["experiment.summary.difference"].firstMatch
        let disclaimer = app.staticTexts["experiment.summary.disclaimer"].firstMatch

        XCTAssertTrue(lateMean.waitForExistence(timeout: 5))
        XCTAssertEqual(lateMean.label, "7.0 小时")
        XCTAssertEqual(noCoffeeMean.label, "8.0 小时")
        XCTAssertEqual(diffText.label, "-1.0 小时")
        XCTAssertTrue(disclaimer.label.contains("不代表因果结论"))
        saveScreenshot("pa17-01-summary-six-days")

        // Open Dec 17 paired day to inspect BOTH coffee (deduplicated local + imported) & sleep (Dec 18, 6.0 h) provenance
        let dec17Row = app.buttons["experiment.paired.row.2026-12-17"].firstMatch
        scrollToElement(dec17Row, in: app, maxSwipes: 12)
        assertTouchTarget(dec17Row, named: "Paired day 2026-12-17 row")
        dec17Row.tap()

        let coffeeSide = app.otherElements["experiment.detail.coffeeSide"].firstMatch
        let closeBtn = app.buttons["experiment.detail.close"].firstMatch
        XCTAssertTrue(coffeeSide.waitForExistence(timeout: 5), "Coffee provenance side must appear")
        XCTAssertTrue(closeBtn.waitForExistence(timeout: 5), "Detail close button must appear")
        XCTAssertTrue(app.staticTexts["experiment.detail.dedupBadge"].waitForExistence(timeout: 5), "Deduplication badge must appear for linked same-cup record")
        saveScreenshot("pa17-02-provenance-coffee-side")

        // Drill into LOCAL coffee EntryDetailScreen from coffee side
        let openLocalEntry = app.buttons["experiment.detail.openLocalEntry"].firstMatch
        scrollUntilFullyVisibleAboveBottomBar(openLocalEntry, bottomBar: closeBtn, in: app, maxSwipes: 6)
        assertTouchTarget(openLocalEntry, named: "Open local entry detail link")
        openLocalEntry.tap()

        let rawText = app.staticTexts["detail.rawText"].firstMatch
        XCTAssertTrue(rawText.waitForExistence(timeout: 5), "EntryDetailScreen must open with rawText")
        XCTAssertTrue(rawText.label.contains("冰美式"), "EntryDetailScreen must show the local coffee note text")
        tapNavigationBack(in: app)

        // Verify imported diet read-only space link also exists on the coffee side
        let openDietSpace = app.buttons["experiment.detail.openDietSpace"].firstMatch
        scrollUntilFullyVisibleAboveBottomBar(openDietSpace, bottomBar: closeBtn, in: app, maxSwipes: 6)
        assertTouchTarget(openDietSpace, named: "Open read-only diet space link")

        // Scroll until sleep side & openSleepSpace button are FULLY visible above bottom bar before screenshot!
        let openSleepSpace = app.buttons["experiment.detail.openSleepSpace"].firstMatch
        scrollUntilFullyVisibleAboveBottomBar(openSleepSpace, bottomBar: closeBtn, in: app, maxSwipes: 12)
        XCTAssertTrue(app.otherElements["experiment.detail.sleepSide"].waitForExistence(timeout: 5), "Sleep provenance side must appear")
        let sleepDuration = app.staticTexts["experiment.detail.sleepDuration"].firstMatch
        XCTAssertTrue(sleepDuration.waitForExistence(timeout: 5))
        XCTAssertEqual(sleepDuration.label, "6.0 小时")
        let sleepProv = app.staticTexts["experiment.detail.sleepProvenance"].firstMatch
        XCTAssertTrue(sleepProv.waitForExistence(timeout: 5))
        XCTAssertTrue(sleepProv.label.contains("slp-18"))
        assertTouchTarget(openSleepSpace, named: "Open read-only sleep space link")
        XCTAssertLessThanOrEqual(
            openSleepSpace.frame.maxY,
            closeBtn.frame.minY,
            "openSleepSpace must be unclipped above the bottom bar before taking pa17-03 screenshot"
        )
        saveScreenshot("pa17-03-provenance-sleep-side")

        // Drill into READ-ONLY SLEEP SPACE audit view from sleep side and verify highlighted paired entry slp-18
        openSleepSpace.tap()
        let pairedEntryRow = app.otherElements["experiment.audit.entry.slp-18"].firstMatch
        scrollToElement(pairedEntryRow, in: app, maxSwipes: 16)
        XCTAssertTrue(pairedEntryRow.waitForExistence(timeout: 5), "Read-only sleep space audit view must display slp-18")
        let currentPairedBadge = app.staticTexts["experiment.audit.currentPairedBadge"].firstMatch
        XCTAssertTrue(currentPairedBadge.waitForExistence(timeout: 5), "Current paired badge ('当前配对') must appear for slp-18")
        XCTAssertTrue(currentPairedBadge.label.contains("当前配对"))
        tapNavigationBack(in: app)

        assertTouchTarget(closeBtn, named: "Detail sheet close button")
        closeBtn.tap()

        // Verify excluded days section lists explicit reasons
        let excludedSection = app.otherElements["experiment.excluded.section"].firstMatch
        scrollToElement(excludedSection, in: app, maxSwipes: 16)
        XCTAssertTrue(excludedSection.waitForExistence(timeout: 5))
        let missingSleepRow = app.descendants(matching: .any)["experiment.excluded.row.2026-12-16"].firstMatch
        scrollToElement(missingSleepRow, in: app, maxSwipes: 12)
        XCTAssertTrue(missingSleepRow.waitForExistence(timeout: 5), "Excluded row for 2026-12-16 (missing next-day sleep) must appear")
        XCTAssertTrue(missingSleepRow.label.contains("缺少次日睡眠"), "Excluded row must state missing next-day sleep reason (actual: \(missingSleepRow.label))")
        saveScreenshot("pa17-04-excluded-days")

        // AC3/AC4: Revoke health access -> immediately zero chart, zero means, zero diff, zero paired summary!
        let revokeBtn = app.buttons["experiment.revokeHealthButton"].firstMatch
        scrollToElement(revokeBtn, in: app, maxSwipes: 16)
        assertTouchTarget(revokeBtn, named: "Revoke health access button")
        revokeBtn.tap()

        let confirmRevoke = app.buttons["experiment.revokeHealth.confirm"].firstMatch
        XCTAssertTrue(confirmRevoke.waitForExistence(timeout: 5))
        confirmRevoke.tap()

        let unauthorizedCard = app.otherElements["experiment.unauthorized.card"].firstMatch
        XCTAssertTrue(unauthorizedCard.waitForExistence(timeout: 5), "Unauthorized card must appear immediately after revoking health access")
        XCTAssertFalse(app.otherElements["experiment.summary.card"].exists, "Summary chart card must be completely gone after revoking")
        XCTAssertFalse(app.staticTexts["experiment.summary.difference"].exists, "Difference must be completely gone after revoking")
        XCTAssertFalse(app.otherElements["experiment.paired.section"].exists, "Paired summary must be completely gone after revoking")
        saveScreenshot("pa17-05-revoked-empty")

        // Cold restart: relaunch without resetting store or re-importing health package -> STILL zero residual!
        app.terminate()
        let relaunched = try makeApp(resetStore: false, seedExperimentDemo: false, importHealthPackage: false)
        relaunched.launch()

        openExperimentFromTimeline(in: relaunched)
        XCTAssertTrue(relaunched.otherElements["experiment.unauthorized.card"].waitForExistence(timeout: 8), "Unauthorized state must persist across cold restart")
        XCTAssertFalse(relaunched.otherElements["experiment.summary.card"].exists, "Zero residual summary after cold restart")
        XCTAssertFalse(relaunched.otherElements["experiment.paired.section"].exists, "Zero residual paired days after cold restart")
        saveScreenshot("pa17-06-revoked-cold-restart")
    }

    // MARK: - AX5 Large Text Usability (Light & Dark)

    @MainActor
    func testAX_LargeTextLightModeExperimentUsable() throws {
        try verifyAXLargeTextExperiment(screenshotPrefix: "pa17-ax5-light")
    }

    @MainActor
    func testAX_LargeTextDarkModeExperimentUsable() throws {
        try verifyAXLargeTextExperiment(screenshotPrefix: "pa17-ax5-dark")
    }

    @MainActor
    private func verifyAXLargeTextExperiment(screenshotPrefix: String) throws {
        let app = try makeApp(resetStore: true, seedExperimentDemo: true, importHealthPackage: true)
        app.launch()

        openExperimentFromTimeline(in: app)

        let summaryCard = app.otherElements["experiment.summary.card"].firstMatch
        XCTAssertTrue(summaryCard.waitForExistence(timeout: 8))

        // At AX5, the two group metric cards must collapse to single column (lateCoffee above explicitNoCoffee)
        let lateGroup = app.otherElements["experiment.group.lateCoffee"].firstMatch
        let noCoffeeGroup = app.otherElements["experiment.group.explicitNoCoffee"].firstMatch
        XCTAssertTrue(lateGroup.waitForExistence(timeout: 5))
        scrollToElement(noCoffeeGroup, in: app, maxSwipes: 8)
        XCTAssertTrue(noCoffeeGroup.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(
            noCoffeeGroup.frame.minY,
            lateGroup.frame.maxY - 2.0,
            "At AX5 large text, group metric cards must collapse to single column"
        )
        saveScreenshot("\(screenshotPrefix)-summary")

        let dec17Row = app.buttons["experiment.paired.row.2026-12-17"].firstMatch
        scrollToElement(dec17Row, in: app, maxSwipes: 18)
        assertTouchTarget(dec17Row, named: "AX5 paired day row")
        dec17Row.tap()

        let closeBtn = app.buttons["experiment.detail.close"].firstMatch
        assertTouchTarget(closeBtn, named: "AX5 detail close button")
        saveScreenshot("\(screenshotPrefix)-detail")

        // Exercise opening ExperimentReadOnlySpaceAuditView at AX5 and verify AdaptiveRow single-column stacking
        let openSleepSpace = app.buttons["experiment.detail.openSleepSpace"].firstMatch
        scrollUntilFullyVisibleAboveBottomBar(openSleepSpace, bottomBar: closeBtn, in: app, maxSwipes: 18)
        assertTouchTarget(openSleepSpace, named: "AX5 open read-only sleep space button")
        openSleepSpace.tap()

        let pairedEntryRow = app.otherElements["experiment.audit.entry.slp-18"].firstMatch
        let entryTitle = app.staticTexts["experiment.audit.entryTitle.slp-18"].firstMatch
        let badge = app.staticTexts["experiment.audit.currentPairedBadge"].firstMatch
        scrollToElement(badge, in: app, maxSwipes: 10)
        XCTAssertTrue(pairedEntryRow.waitForExistence(timeout: 5), "AX5 audit view must show slp-18")
        XCTAssertTrue(entryTitle.waitForExistence(timeout: 5))
        XCTAssertTrue(badge.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(
            badge.frame.minY,
            entryTitle.frame.maxY - 2.0,
            "At AX5 large text, ExperimentReadOnlySpaceAuditView title and 当前配对 badge must stack single-column"
        )
        saveScreenshot("\(screenshotPrefix)-audit")

        tapNavigationBack(in: app)
        assertTouchTarget(closeBtn, named: "AX5 detail close button after returning from audit")
        closeBtn.tap()

        let revokeBtn = app.buttons["experiment.revokeHealthButton"].firstMatch
        scrollToElement(revokeBtn, in: app, maxSwipes: 24)
        assertTouchTarget(revokeBtn, named: "AX5 revoke health button")
    }
}
