import XCTest

final class SpendUITests: XCTestCase {
    private var isolatedStorePath: String!

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
        let name = "personal-pa10-uitest-\(UUID().uuidString).sqlite"
        isolatedStorePath = (NSTemporaryDirectory() as NSString).appendingPathComponent(name)
        try seedFinanceFixtureIntoFilesStorage()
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
        let bundle = Bundle(for: SpendUITests.self)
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

    /// Places the synthetic PA-10 finance package into the isolated simulator's Files provider
    /// storage ("On My iPhone") and app Documents directory (same J12 harness convention as PA-03 SpacePackageUITests).
    private func seedFinanceFixtureIntoFilesStorage() throws {
        let fm = FileManager.default
        let fileName = "pa10-finance-synth.json"
        let source = Self.fixtureURL(named: fileName)
        XCTAssertTrue(fm.fileExists(atPath: source.path), "Missing synthetic fixture \(source.path)")

        var dataRoot = URL(fileURLWithPath: NSHomeDirectory())
        for _ in 0..<4 {
            dataRoot.deleteLastPathComponent()
        }
        let groupsDir = dataRoot.appendingPathComponent("Containers/Shared/AppGroup", isDirectory: true)
        let groupDirs = try fm.contentsOfDirectory(at: groupsDir, includingPropertiesForKeys: nil)
        var storageURL: URL?
        for dir in groupDirs {
            let metadataURL = dir.appendingPathComponent(".com.apple.mobile_container_manager.metadata.plist")
            guard let data = try? Data(contentsOf: metadataURL),
                  let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
                  let identifier = plist["MCMMetadataIdentifier"] as? String else {
                continue
            }
            if identifier == "group.com.apple.FileProvider.LocalStorage" {
                storageURL = dir.appendingPathComponent("File Provider Storage", isDirectory: true)
                break
            }
        }
        let storage = try XCTUnwrap(storageURL, "Simulator Files provider storage not found")

        func copyFixture(into directory: URL) throws {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            let dest = directory.appendingPathComponent(fileName)
            try? fm.removeItem(at: dest)
            try fm.copyItem(at: source, to: dest)
        }

        try copyFixture(into: storage)

        let appContainersDir = dataRoot.appendingPathComponent("Containers/Data/Application", isDirectory: true)
        if let appContainers = try? fm.contentsOfDirectory(at: appContainersDir, includingPropertiesForKeys: nil) {
            for container in appContainers {
                let metadataURL = container.appendingPathComponent(".com.apple.mobile_container_manager.metadata.plist")
                guard let data = try? Data(contentsOf: metadataURL),
                      let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
                      let identifier = plist["MCMMetadataIdentifier"] as? String else {
                    continue
                }
                if identifier == "local.personal.app" {
                    let inbox = container.appendingPathComponent("Documents/Inbox", isDirectory: true)
                    try? fm.removeItem(at: inbox)
                    try copyFixture(into: container.appendingPathComponent("Documents", isDirectory: true))
                }
            }
        }
    }

    @MainActor
    private func makeApp(resetStore: Bool, importPackagePath: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        var args: [String] = [
            "--personal-store-path", isolatedStorePath,
            "--personal-fixed-clock", "2026-12-26T12:34:00+08:00",
            "--personal-fixed-tz", "Asia/Shanghai"
        ]
        if resetStore {
            args.append("--personal-reset-store")
        }
        if let importPackagePath {
            args.append(contentsOf: ["--personal-import-package", importPackagePath])
        }
        app.launchArguments = args
        return app
    }

    @MainActor
    private func saveScreenshot(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["PA10_EVIDENCE_DIR"], !dir.isEmpty else { return }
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
    private func tapBack(
        toTitle expectedBackLabel: String,
        in app: XCUIApplication,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let navBar = app.navigationBars.firstMatch
        XCTAssertTrue(navBar.waitForExistence(timeout: 5), "Navigation bar must exist", file: file, line: line)
        let titledBack = navBar.buttons[expectedBackLabel].firstMatch
        if titledBack.exists {
            titledBack.tap()
            return
        }
        let systemBack = navBar.buttons["BackButton"].firstMatch
        if systemBack.waitForExistence(timeout: 3) {
            systemBack.tap()
            return
        }
        let localizedBack = navBar.buttons.matching(
            NSPredicate(format: "identifier == 'BackButton' OR label == %@ OR label == 'Back' OR label == '返回'", expectedBackLabel)
        ).firstMatch
        XCTAssertTrue(localizedBack.waitForExistence(timeout: 3), "Back button to \(expectedBackLabel) must exist", file: file, line: line)
        localizedBack.tap()
    }

    @MainActor
    private func saveLunchNoteAndConfirm286Candidate(in app: XCUIApplication) {
        let rawText = "午饭我付了 286，另喝一杯冰美式，今晚把照片发给朋友"
        let editor = app.textViews["timeline.composer.input"]
        scrollToElement(editor, in: app, direction: .down)
        enterText(rawText, into: editor, in: app)
        let saveButton = app.buttons["timeline.composer.saveButton"]
        XCTAssertTrue(saveButton.waitForExistence(timeout: 5))
        saveButton.tap()

        let cards = app.buttons.matching(identifier: "timeline.entry.card")
        scrollToElement(cards.firstMatch, in: app, direction: .up)
        if !cards.firstMatch.exists {
            scrollToElement(cards.firstMatch, in: app, direction: .down)
        }
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 5))
        cards.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["detail.rawText"].waitForExistence(timeout: 5))

        let addBtn = app.buttons["detail.localResults.addButton"]
        scrollToElement(addBtn, in: app, maxSwipes: 18)
        XCTAssertTrue(addBtn.waitForExistence(timeout: 5))
        addBtn.tap()

        let amountField = app.textFields["localResultEditor.expense.amount"]
        XCTAssertTrue(amountField.waitForExistence(timeout: 5))
        enterText("286", into: amountField, in: app)

        let promiseField = app.textFields["localResultEditor.promise.text"]
        scrollToElement(promiseField, in: app, maxSwipes: 10)
        enterText("今晚把照片发给朋友", into: promiseField, in: app)

        let editorConfirm = app.buttons["localResultEditor.confirm"]
        scrollToElement(editorConfirm, in: app, maxSwipes: 10)
        XCTAssertTrue(editorConfirm.waitForExistence(timeout: 5))
        editorConfirm.tap()

        let confirmBtn = app.buttons["detail.localResults.confirmButton"]
        scrollToElement(confirmBtn, in: app, maxSwipes: 18)
        XCTAssertTrue(confirmBtn.waitForExistence(timeout: 5))
        confirmBtn.tap()

        tapBack(toTitle: "时光", in: app)
        XCTAssertTrue(app.buttons["timeline.openSpaces"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func chooseFixtureFile(named fileName: String, in app: XCUIApplication) {
        let baseName = (fileName as NSString).deletingPathExtension
        let filePredicate = NSPredicate(format: "label CONTAINS %@ OR label CONTAINS %@", fileName, baseName)
        let browsePredicate = NSPredicate(format: "label == 'Browse' OR label == '浏览'")
        let onMyIPhonePredicate = NSPredicate(format: "label CONTAINS 'On My iPhone' OR label CONTAINS '我的 iPhone'")
        let personalFolderPredicate = NSPredicate(format: "identifier == 'Personal' OR label BEGINSWITH 'Personal'")

        let deadline = Date().addingTimeInterval(35)
        var browseTapCount = 0
        var tappedOnMyIPhone = false
        var tappedPersonalFolder = false
        var lastNavAction = Date.distantPast

        while Date() < deadline {
            let matchedCell = app.cells.matching(filePredicate).firstMatch
            if matchedCell.exists {
                matchedCell.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
                return
            }

            let now = Date()
            if now.timeIntervalSince(lastNavAction) >= 0.8 {
                // 1) If picker opened on Recents/Shared (e.g. "No Recents" on fresh simulator), switch to Browse tab.
                let browseTab = app.tabBars.buttons.matching(browsePredicate).firstMatch
                let browseButton = browseTab.exists ? browseTab : app.buttons.matching(browsePredicate).firstMatch
                let onRecents = app.staticTexts["No Recents"].exists
                    || app.navigationBars["Recents"].exists
                    || app.navigationBars["最近项目"].exists
                if browseButton.exists && (onRecents || browseTapCount == 0) {
                    browseButton.tap()
                    browseTapCount += 1
                    lastNavAction = Date()
                    RunLoop.current.run(until: Date().addingTimeInterval(0.7))
                    continue
                }

                // 2) Inside Browse Locations, open "On My iPhone" / "我的 iPhone".
                if !tappedOnMyIPhone {
                    let onMyIPhoneCell = app.cells.matching(onMyIPhonePredicate).firstMatch
                    let onMyIPhoneText = app.staticTexts.matching(onMyIPhonePredicate).firstMatch
                    if onMyIPhoneCell.exists {
                        onMyIPhoneCell.tap()
                        tappedOnMyIPhone = true
                        lastNavAction = Date()
                        RunLoop.current.run(until: Date().addingTimeInterval(0.7))
                        continue
                    } else if onMyIPhoneText.exists {
                        onMyIPhoneText.tap()
                        tappedOnMyIPhone = true
                        lastNavAction = Date()
                        RunLoop.current.run(until: Date().addingTimeInterval(0.7))
                        continue
                    }
                }

                // 3) If inside On My iPhone and only the Personal folder is shown, enter Personal.
                if !tappedPersonalFolder {
                    let appFolderCell = app.cells.matching(personalFolderPredicate).firstMatch
                    if appFolderCell.exists {
                        appFolderCell.tap()
                        tappedPersonalFolder = true
                        lastNavAction = Date()
                        RunLoop.current.run(until: Date().addingTimeInterval(0.7))
                        continue
                    }
                }

                // 4) Fallback: tap Browse again to pop back to Browse root / Locations if picker was stuck in a subfolder.
                if browseButton.exists && browseTapCount < 3 {
                    browseButton.tap()
                    browseTapCount += 1
                    tappedOnMyIPhone = false
                    tappedPersonalFolder = false
                    lastNavAction = Date()
                    RunLoop.current.run(until: Date().addingTimeInterval(0.7))
                    continue
                }
            }

            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        print("PA10_PICKER_DEBUG_BEGIN\n\(app.debugDescription)\nPA10_PICKER_DEBUG_END")
        XCTFail("Fixture \(fileName) was not found in the system document picker")
    }

    @MainActor
    private func importSyntheticFinancePackageAndOpenSpend(in app: XCUIApplication) {
        let spacesButton = app.buttons["timeline.openSpaces"].firstMatch
        XCTAssertTrue(spacesButton.waitForExistence(timeout: 5))
        spacesButton.tap()

        let importButton = app.buttons["spaces.importButton"].firstMatch
        scrollToElement(importButton, in: app, maxSwipes: 12)
        XCTAssertTrue(importButton.waitForExistence(timeout: 5))
        importButton.tap()

        chooseFixtureFile(named: "pa10-finance-synth.json", in: app)
        let confirmImport = app.buttons["spaces.preview.confirm"].firstMatch
        scrollToElement(confirmImport, in: app, maxSwipes: 35)
        XCTAssertTrue(confirmImport.waitForExistence(timeout: 5))
        confirmImport.tap()

        // Confirm opens source detail; navigate back to 空间.
        XCTAssertTrue(app.staticTexts["source.entries.count"].waitForExistence(timeout: 10))
        tapBack(toTitle: "空间", in: app)

        openSpendFromSpaces(in: app)
    }

    @MainActor
    private func openSpendFromSpaces(in app: XCUIApplication) {
        let spendButton = app.buttons["spaces.spend.openButton"].firstMatch
        scrollToElement(spendButton, in: app, direction: .down, maxSwipes: 10)
        if !spendButton.exists {
            scrollToElement(spendButton, in: app, direction: .up, maxSwipes: 10)
        }
        assertTouchTarget(spendButton, named: "spaces.spend.openButton")
        spendButton.tap()
        XCTAssertTrue(app.staticTexts["spend.coverage.range"].waitForExistence(timeout: 5))
    }

    // MARK: - AC5 Full Replay

    @MainActor
    func testAC5_SpendReconciliationLinkDetachUndoAnomaliesBudgetAndColdRestart() throws {
        let app1 = makeApp(resetStore: true)
        app1.launch()

        // 1) Create & confirm local ¥286.00 lunch expense candidate (PA-05).
        saveLunchNoteAndConfirm286Candidate(in: app1)

        // 2) Import synthetic finance package (PA-03) and open 支付核对.
        importSyntheticFinancePackageAndOpenSpend(in: app1)

        // 3) Verify partial 2-day coverage disclaimer, CNY ¥306.00 & separate USD $12.50 (never summed!).
        XCTAssertEqual(
            staticTextLabel("spend.coverage.range", in: app1),
            "已导入范围：2026-12-25 至 2026-12-26（共 2 天，非完整月）"
        )
        let cnyTotal = app1.staticTexts["spend.currency.total.CNY"]
        scrollToElement(cnyTotal, in: app1, maxSwipes: 10)
        XCTAssertEqual(cnyTotal.label, "¥306.00")

        let usdTotal = app1.staticTexts["spend.currency.total.USD"]
        scrollToElement(usdTotal, in: app1, maxSwipes: 10)
        XCTAssertEqual(usdTotal.label, "$12.50")
        saveScreenshot("ac5_01_spend_overview_before_link")

        // 4) Manually link local 286 lunch candidate -> exp-lunch-286 ("周六午饭").
        let linkButton = app1.buttons["spend.candidate.linkButton"].firstMatch
        scrollToElement(linkButton, in: app1, maxSwipes: 15)
        assertTouchTarget(linkButton, named: "spend.candidate.linkButton")
        linkButton.tap()

        // Only eligible same-currency actuals appear (e.g., exp-lunch-286 present; void/other-payer/USD excluded!).
        let pickLunch = app1.buttons["spend.linkPicker.row.exp-lunch-286"].firstMatch
        scrollToElement(pickLunch, in: app1, maxSwipes: 10)
        assertTouchTarget(pickLunch, named: "spend.linkPicker.row.exp-lunch-286")
        XCTAssertFalse(app1.buttons["spend.linkPicker.row.exp-void"].exists)
        XCTAssertFalse(app1.buttons["spend.linkPicker.row.exp-usd-1"].exists)
        saveScreenshot("ac5_02_link_picker_sheet")
        pickLunch.tap()

        // Verify notice & candidate moved to linked; CNY effective total stays ¥306.00 (NOT ¥592.00!).
        let linkedSummary = app1.staticTexts["spend.candidate.linkedSummary"].firstMatch
        scrollToElement(linkedSummary, in: app1, maxSwipes: 12)
        XCTAssertTrue(linkedSummary.waitForExistence(timeout: 5))
        XCTAssertTrue(linkedSummary.label.contains("exp-lunch-286"))

        scrollToElement(cnyTotal, in: app1, direction: .down, maxSwipes: 15)
        XCTAssertEqual(cnyTotal.label, "¥306.00")

        // 5) Expand CNY breakdown and verify per-day headers, provenance, and inclusion/exclusion reasons!
        let cnyToggle = app1.buttons["spend.currency.toggle.CNY"].firstMatch
        assertTouchTarget(cnyToggle, named: "spend.currency.toggle.CNY")
        cnyToggle.tap()

        let day26Header = app1.descendants(matching: .any)["spend.dayGroup.header.CNY.2026-12-26"].firstMatch
        scrollToElement(day26Header, in: app1, maxSwipes: 8)
        XCTAssertTrue(day26Header.exists)

        let lunchReason = app1.staticTexts["spend.audit.reason.exp-lunch-286"].firstMatch
        scrollToElement(lunchReason, in: app1, maxSwipes: 10)
        XCTAssertTrue(lunchReason.label.contains("已关联候选（不重复加总）"))

        let lunchProv = app1.staticTexts["spend.audit.provenance.exp-lunch-286"].firstMatch
        XCTAssertTrue(lunchProv.exists && lunchProv.label.contains("exp-lunch-286"))
        saveScreenshot("ac5_03_cny_expanded_audit_rows")

        let origReason = app1.staticTexts["spend.audit.reason.exp-reimb-orig"].firstMatch
        scrollToElement(origReason, in: app1, maxSwipes: 10)
        XCTAssertTrue(origReason.label.contains("已明确报销原单（剔除）"))

        let diffReason = app1.staticTexts["spend.audit.reason.exp-reimb-diff"].firstMatch
        scrollToElement(diffReason, in: app1, maxSwipes: 10)
        XCTAssertTrue(diffReason.label.contains("报销差额（计入）"))

        let refundReason = app1.staticTexts["spend.audit.reason.exp-reimb-refund"].firstMatch
        scrollToElement(refundReason, in: app1, maxSwipes: 10)
        XCTAssertTrue(refundReason.label.contains("报销回款（负值计入）"))

        let day25Header = app1.descendants(matching: .any)["spend.dayGroup.header.CNY.2026-12-25"].firstMatch
        scrollToElement(day25Header, in: app1, maxSwipes: 10)
        XCTAssertTrue(day25Header.exists)

        // 6) Verify category filter ("餐饮" -> ¥286.00, "购物" -> ¥20.00) with .isSelected trait!
        let diningChip = app1.buttons["spend.filter.category.餐饮"].firstMatch
        scrollToElement(diningChip, in: app1, direction: .down, maxSwipes: 22)
        assertTouchTarget(diningChip, named: "spend.filter.category.餐饮")
        diningChip.tap()
        XCTAssertTrue(diningChip.isSelected)
        XCTAssertEqual(diningChip.value as? String, "已选")
        scrollToElement(cnyTotal, in: app1, direction: .up, maxSwipes: 6)
        XCTAssertEqual(cnyTotal.label, "¥286.00")

        let shoppingChip = app1.buttons["spend.filter.category.购物"].firstMatch
        scrollToElement(shoppingChip, in: app1, direction: .down, maxSwipes: 8)
        shoppingChip.tap()
        XCTAssertTrue(shoppingChip.isSelected)
        scrollToElement(cnyTotal, in: app1, direction: .up, maxSwipes: 6)
        XCTAssertEqual(cnyTotal.label, "¥20.00")

        let allCatChip = app1.buttons["spend.filter.category.all"].firstMatch
        scrollToElement(allCatChip, in: app1, direction: .down, maxSwipes: 8)
        allCatChip.tap()

        // Collapse CNY card so anomalies & budget sections are concise to scroll to.
        scrollToElement(cnyToggle, in: app1, direction: .up, maxSwipes: 6)
        cnyToggle.tap()

        // 7) Verify anomalies section (3 items) & budget comparison section.
        let anomalyCount = app1.staticTexts["spend.anomalies.count"].firstMatch
        scrollToElement(anomalyCount, in: app1, maxSwipes: 15)
        XCTAssertEqual(anomalyCount.label, "3 项")
        let budgetRow = app1.otherElements["spend.budget.row.bud-dining"].firstMatch
        let budgetText = app1.staticTexts.matching(identifier: "spend.budget.row.bud-dining").firstMatch
        scrollToElement(budgetRow.exists ? budgetRow : budgetText, in: app1, maxSwipes: 10)
        XCTAssertTrue(budgetRow.exists || budgetText.exists)
        saveScreenshot("ac5_04_anomalies_and_budget_comparison")

        // 8) Cold restart -> verify link & totals survive restart!
        app1.terminate()
        let app2 = makeApp(resetStore: false)
        app2.launch()
        app2.buttons["timeline.openSpaces"].firstMatch.tap()
        openSpendFromSpaces(in: app2)

        let cnyTotal2 = app2.staticTexts["spend.currency.total.CNY"]
        scrollToElement(cnyTotal2, in: app2, maxSwipes: 10)
        XCTAssertEqual(cnyTotal2.label, "¥306.00")

        // 9) Detach link -> candidate returns to unlinked, imported source stays intact!
        let detachButton = app2.buttons["spend.candidate.detachButton"].firstMatch
        scrollToElement(detachButton, in: app2, maxSwipes: 15)
        assertTouchTarget(detachButton, named: "spend.candidate.detachButton")
        detachButton.tap()

        let unlinkedAgain = app2.buttons["spend.candidate.linkButton"].firstMatch
        XCTAssertTrue(unlinkedAgain.waitForExistence(timeout: 5))
        scrollToElement(cnyTotal2, in: app2, direction: .down, maxSwipes: 12)
        XCTAssertEqual(cnyTotal2.label, "¥306.00")
        saveScreenshot("ac5_05_after_detach_source_intact")

        // 10) Undo PA-05 expense candidate -> return to 支付核对 -> source 286 & ¥306.00 remain intact!
        tapBack(toTitle: "空间", in: app2)
        tapBack(toTitle: "时光", in: app2)
        let cards2 = app2.buttons.matching(identifier: "timeline.entry.card")
        scrollToElement(cards2.firstMatch, in: app2, direction: .up, maxSwipes: 10)
        if !cards2.firstMatch.exists {
            scrollToElement(cards2.firstMatch, in: app2, direction: .down, maxSwipes: 10)
        }
        cards2.firstMatch.tap()
        let undoExpenseBtn = app2.buttons["detail.localResult.expense_candidate.undo"].firstMatch
        scrollToElement(undoExpenseBtn, in: app2, maxSwipes: 18)
        XCTAssertTrue(undoExpenseBtn.waitForExistence(timeout: 5))
        undoExpenseBtn.tap()

        tapBack(toTitle: "时光", in: app2)
        app2.buttons["timeline.openSpaces"].firstMatch.tap()
        openSpendFromSpaces(in: app2)

        let cnyTotal3 = app2.staticTexts["spend.currency.total.CNY"]
        scrollToElement(cnyTotal3, in: app2, maxSwipes: 10)
        XCTAssertEqual(cnyTotal3.label, "¥306.00")
        let emptyCandidates = app2.staticTexts["spend.candidates.empty"].firstMatch
        scrollToElement(emptyCandidates, in: app2, maxSwipes: 12)
        XCTAssertTrue(emptyCandidates.exists)
        saveScreenshot("ac5_06_after_undo_candidate_source_intact")
    }

    // MARK: - AX5 Large Text (Light & Dark)

    @MainActor
    private func runAXSpendCheck(screenshotPrefix: String) {
        let fixturePath = Self.fixtureURL(named: "pa10-finance-synth.json").path
        let app = makeApp(resetStore: true, importPackagePath: fixturePath)
        app.launch()
        saveLunchNoteAndConfirm286Candidate(in: app)
        let spacesButton = app.buttons["timeline.openSpaces"].firstMatch
        XCTAssertTrue(spacesButton.waitForExistence(timeout: 5))
        spacesButton.tap()
        openSpendFromSpaces(in: app)

        XCTAssertTrue(app.staticTexts["spend.coverage.range"].waitForExistence(timeout: 5))
        saveScreenshot("\(screenshotPrefix)_01_coverage_and_filters")

        let includedChip = app.buttons["spend.filter.status.included_actual"].firstMatch
        scrollToElement(includedChip, in: app, maxSwipes: 15)
        assertTouchTarget(includedChip, named: "spend.filter.status.included_actual")
        includedChip.tap()
        XCTAssertTrue(includedChip.isSelected)
        XCTAssertEqual(includedChip.value as? String, "已选")

        let allStatusChip = app.buttons["spend.filter.status.all"].firstMatch
        scrollToElement(allStatusChip, in: app, direction: .down, maxSwipes: 10)
        allStatusChip.tap()

        let cnyToggle = app.buttons["spend.currency.toggle.CNY"].firstMatch
        scrollToElement(cnyToggle, in: app, maxSwipes: 15)
        assertTouchTarget(cnyToggle, named: "spend.currency.toggle.CNY")
        cnyToggle.tap()
        saveScreenshot("\(screenshotPrefix)_02_expanded_cny_card")

        // Collapse CNY so scrolling down to candidates & budget rollups is quick and reliable at AX5.
        cnyToggle.tap()

        let linkButton = app.buttons["spend.candidate.linkButton"].firstMatch
        scrollToElement(linkButton, in: app, maxSwipes: 20)
        assertTouchTarget(linkButton, named: "spend.candidate.linkButton")
        saveScreenshot("\(screenshotPrefix)_03_candidates_and_anomalies")

        let budgetRow = app.otherElements["spend.budget.row.bud-dining"].firstMatch
        let budgetText = app.staticTexts.matching(identifier: "spend.budget.row.bud-dining").firstMatch
        scrollToElement(budgetRow.exists ? budgetRow : budgetText, in: app, maxSwipes: 20)
        XCTAssertTrue(budgetRow.exists || budgetText.exists)
        saveScreenshot("\(screenshotPrefix)_04_budget_comparison")
    }

    @MainActor
    func testAX_LargeTextLightModeSpendUsable() throws {
        runAXSpendCheck(screenshotPrefix: "ax_light")
    }

    @MainActor
    func testAX_LargeTextDarkModeSpendUsable() throws {
        runAXSpendCheck(screenshotPrefix: "ax_dark")
    }
}
