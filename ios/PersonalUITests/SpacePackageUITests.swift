import XCTest

final class SpacePackageUITests: XCTestCase {
    private var isolatedStorePath: String!
    private var pickerShotCounter = 0

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
        let name = "personal-pa03-uitest-\(UUID().uuidString).sqlite"
        isolatedStorePath = (NSTemporaryDirectory() as NSString).appendingPathComponent(name)
        try seedFilesProviderStorage()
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

    private static func packageDirectory() -> URL {
        if let env = ProcessInfo.processInfo.environment["PA03_PACKAGE_DIR"], !env.isEmpty {
            return URL(fileURLWithPath: env)
        }
        let bundle = Bundle(for: SpacePackageUITests.self)
        if let resourceURL = bundle.resourceURL {
            let candidates = [
                resourceURL,
                resourceURL.appendingPathComponent("Fixtures", isDirectory: true)
            ]
            for candidate in candidates {
                if FileManager.default.fileExists(atPath: candidate.appendingPathComponent("ac1-main.json").path) {
                    return candidate
                }
            }
        }
        return bundle.bundleURL
    }

    private func packageInfo(_ fileName: String) throws -> [String: Any] {
        let url = Self.packageDirectory().appendingPathComponent(fileName)
        let data = try Data(contentsOf: url)
        let object = try JSONSerialization.jsonObject(with: data)
        return try XCTUnwrap(object as? [String: Any])
    }

    @MainActor
    private func makeApp(resetStore: Bool) -> XCUIApplication {
        let app = XCUIApplication()
        var args: [String] = [
            "--personal-store-path", isolatedStorePath,
            "--personal-fixed-clock", "2026-12-26T12:34:00+08:00",
            "--personal-fixed-tz", "Asia/Shanghai"
        ]
        if resetStore {
            args.append("--personal-reset-store")
        }
        app.launchArguments = args
        return app
    }

    /// Acknowledged test-harness exception (J12): UI tests cannot drive the simulator's Files app
    /// or Finder to copy files, so they place synthetic package files into the Files provider
    /// storage ("On My iPhone") and the app's Documents folder, equivalent to a user copying files
    /// via Files/Finder. This is limited to the dedicated isolated simulator `Personal-PA01-Verify`
    /// (created by `make ios-ensure-sim`) with synthetic fixtures only; it never runs on a user
    /// device, real simulator data, or real Spaces/Persona data.
    private func seedFilesProviderStorage() throws {
        let fm = FileManager.default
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
        try fm.createDirectory(at: storage, withIntermediateDirectories: true)
        let names = ["ac1-main.json", "ac2-update.json", "ac2-truncated.json", "ac3-smuggled.json"]
        func copyFixtures(into directory: URL) throws {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            for name in names {
                let source = Self.packageDirectory().appendingPathComponent(name)
                guard fm.fileExists(atPath: source.path) else {
                    XCTFail("Missing package fixture \(source.path)")
                    continue
                }
                let destination = directory.appendingPathComponent(name)
                try? fm.removeItem(at: destination)
                try fm.copyItem(at: source, to: destination)
            }
        }
        try copyFixtures(into: storage)

        // Also expose the same files in the app's Documents folder ("On My iPhone > Personal"),
        // the standard user-managed file location for an app with Documents access enabled.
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
                    try copyFixtures(into: container.appendingPathComponent("Documents", isDirectory: true))
                }
            }
        }
    }

    @MainActor
    private func saveScreenshot(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["PA03_EVIDENCE_DIR"], !dir.isEmpty else { return }
        let url = URL(fileURLWithPath: dir).appendingPathComponent("\(name).png")
        let data = XCUIScreen.main.screenshot().pngRepresentation
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url)
    }

    @MainActor
    private func enterText(_ text: String, into element: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(element.waitForExistence(timeout: 5))
        element.tap()
        UIPasteboard.general.string = text
        element.press(forDuration: 0.8)
        let pasteItem = app.menuItems["Paste"].firstMatch
        let pasteZh = app.menuItems["粘贴"].firstMatch
        if pasteItem.waitForExistence(timeout: 2) {
            pasteItem.tap()
        } else if pasteZh.waitForExistence(timeout: 2) {
            pasteZh.tap()
        } else {
            element.typeText(text)
        }
    }

    @MainActor
    private func openSpaces(in app: XCUIApplication) {
        let openButton = app.buttons["timeline.openSpaces"].firstMatch
        XCTAssertTrue(openButton.waitForExistence(timeout: 5), "Timeline toolbar must expose the 空间 entry")
        openButton.tap()
        XCTAssertTrue(app.buttons["spaces.importButton"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func chooseFile(named fileName: String, in app: XCUIApplication) {
        let deadline = Date().addingTimeInterval(25)
        var tappedInbox = false
        let predicate = NSPredicate(format: "label CONTAINS %@", fileName)
        while Date() < deadline {
            let matchedCell = app.cells.matching(predicate).firstMatch
            if matchedCell.exists {
                pickerShotCounter += 1
                let shotName = "picker_\(String(format: "%02d", pickerShotCounter))_\(fileName.replacingOccurrences(of: ".", with: "_"))"
                saveScreenshot(shotName)
                matchedCell.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
                return
            }
            if !tappedInbox {
                let inboxCell = app.cells.matching(NSPredicate(format: "identifier == 'Inbox' OR label BEGINSWITH 'Inbox'")).firstMatch
                if inboxCell.exists {
                    inboxCell.tap()
                    tappedInbox = true
                    RunLoop.current.run(until: Date().addingTimeInterval(0.6))
                    continue
                }
            }
            if !tappedInbox {
                let appFolderCell = app.cells.matching(NSPredicate(format: "identifier == 'Personal' OR label BEGINSWITH 'Personal'")).firstMatch
                if appFolderCell.exists {
                    appFolderCell.tap()
                    RunLoop.current.run(until: Date().addingTimeInterval(0.6))
                    continue
                }
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        print("PA03_PICKER_DEBUG_BEGIN\n\(app.debugDescription)\nPA03_PICKER_DEBUG_END")
        XCTFail("File \(fileName) was not found in the system document picker")
    }

    @MainActor
    private func importViaPicker(fileName: String, in app: XCUIApplication) {
        let importButton = app.buttons["spaces.importButton"].firstMatch
        XCTAssertTrue(importButton.waitForExistence(timeout: 5))
        importButton.tap()
        chooseFile(named: fileName, in: app)
    }

    @MainActor
    @discardableResult
    private func waitForPreview(in app: XCUIApplication) -> Bool {
        let previewTitle = app.staticTexts["spaces.preview.title"]
        if previewTitle.waitForExistence(timeout: 5) {
            return true
        }
        saveScreenshot("debug_preview_timeout")
        print("PA03_PREVIEW_DEBUG_BEGIN\n\(app.debugDescription)\nPA03_PREVIEW_DEBUG_END")
        return false
    }

    @MainActor
    private func tapBack(in app: XCUIApplication) {
        let navBar = app.navigationBars.firstMatch
        XCTAssertTrue(navBar.waitForExistence(timeout: 5))
        let back = navBar.buttons.element(boundBy: 0)
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()
    }

    @MainActor
    private func waitForSourceDetail(in app: XCUIApplication) {
        XCTAssertTrue(app.staticTexts["source.entries.count"].waitForExistence(timeout: 5), "Confirming import should open the source detail")
    }

    // MARK: - AC1

    // AC1: preview shows only the selected category; cancel keeps zero records;
    // confirm exposes source instance and observed time offline and survives restart.
    @MainActor
    func testAC1_FilePickerPreviewOnlySelectedCategoryCancelZeroConfirmOfflineProvenance() throws {
        let mainInfo = try packageInfo("ac1-main.json")
        let sourceInstance = try XCTUnwrap(mainInfo["source_instance"] as? String)
        let app = makeApp(resetStore: true)
        app.launch()
        openSpaces(in: app)
        saveScreenshot("ac1_01_spaces_empty")

        importViaPicker(fileName: "ac1-main.json", in: app)
        XCTAssertTrue(waitForPreview(in: app))
        saveScreenshot("ac1_02_preview")

        let categoryText = app.staticTexts["spaces.preview.category"].firstMatch
        XCTAssertTrue(categoryText.waitForExistence(timeout: 5))
        XCTAssertTrue(categoryText.label.contains("支出"))
        XCTAssertTrue(categoryText.label.contains("expense"))
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "隐私备忘")).firstMatch.exists,
                       "Preview must not contain unselected categories")
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "无关分类绝密标题")).firstMatch.exists)
        let observedText = app.staticTexts["spaces.preview.observedAt"].firstMatch
        XCTAssertTrue(observedText.label.contains("2026-12-26 12:34"))
        XCTAssertTrue(app.staticTexts["spaces.preview.entryCount"].firstMatch.label.contains("共 2 条"))
        XCTAssertTrue(app.staticTexts["spaces.preview.disclaimer"].firstMatch.label.contains("不是实时同步"))
        XCTAssertTrue(app.staticTexts["spaces.preview.sourceInstance"].firstMatch.label.contains(sourceInstance))
        let previewEntries = app.descendants(matching: .any).matching(identifier: "spaces.preview.entry")
        XCTAssertEqual(previewEntries.count, 2)

        // Cancel leaves zero records
        app.buttons["spaces.preview.cancel"].firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any)["spaces.emptyState"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["spaces.source.name"].exists)
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "spaces.source.card").count, 0)
        saveScreenshot("ac1_03_after_cancel_empty")

        // Confirm import
        importViaPicker(fileName: "ac1-main.json", in: app)
        XCTAssertTrue(app.buttons["spaces.preview.confirm"].waitForExistence(timeout: 5))
        app.buttons["spaces.preview.confirm"].firstMatch.tap()
        waitForSourceDetail(in: app)
        saveScreenshot("ac1_04_source_detail")

        XCTAssertEqual(app.staticTexts["source.entries.count"].label, "条目（2）")
        XCTAssertTrue(app.staticTexts["source.instance"].label.contains(sourceInstance))
        let scopeLabel = app.staticTexts["source.scope"].firstMatch
        XCTAssertTrue(scopeLabel.exists)
        XCTAssertTrue(scopeLabel.label.contains("范围："))
        XCTAssertTrue(scopeLabel.label.contains("支出"))
        XCTAssertTrue(scopeLabel.label.contains("expense"))
        XCTAssertTrue(scopeLabel.label.contains("填写项：amount、note"))
        XCTAssertTrue(app.staticTexts["source.scopeId"].label.contains("范围标识："))
        let sourceObserved = app.staticTexts["source.observedAt"].label
        XCTAssertTrue(sourceObserved.contains("2026-12-26 12:34"))
        XCTAssertTrue(app.staticTexts["source.disclaimer"].label.contains("不是实时同步"))

        // Expand first entry (e2) and verify values + provenance + observed time
        let rows = app.buttons.matching(identifier: "source.entry.row")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(rows.count, 2)
        rows.element(boundBy: 0).tap()
        let values = app.staticTexts["source.entry.values"]
        XCTAssertTrue(values.waitForExistence(timeout: 5))
        XCTAssertTrue(values.label.contains("amount: 286"))
        XCTAssertTrue(values.label.contains("周六地铁前午饭"))
        let provenance = app.staticTexts["source.entry.provenance"].label
        XCTAssertTrue(provenance.contains(sourceInstance))
        XCTAssertTrue(provenance.contains("s1/expense/e2"))
        XCTAssertTrue(app.staticTexts["source.entry.observedAt"].label.contains("2026-12-26 12:34"))
        XCTAssertTrue(app.staticTexts["source.entry.fingerprint"].label.contains("edf0cee3"))
        saveScreenshot("ac1_05_entry_expanded")

        // Back to space list: freshness visible and snapshot disclaimer stated
        tapBack(in: app)
        let sourceObservedCard = app.staticTexts["spaces.source.observedAt"]
        XCTAssertTrue(sourceObservedCard.waitForExistence(timeout: 5))
        XCTAssertTrue(sourceObservedCard.label.contains("2026-12-26 12:34"))
        XCTAssertTrue(sourceObservedCard.label.contains("共 2 条"))
        XCTAssertTrue(app.staticTexts["spaces.source.instance"].label.contains(sourceInstance))
        let cardScope = app.staticTexts["spaces.source.category"].firstMatch
        XCTAssertTrue(cardScope.exists)
        XCTAssertTrue(cardScope.label.contains("范围：支出（expense） · 填写项：amount、note"))
        XCTAssertTrue(app.staticTexts["spaces.source.snapshotNote"].label.contains("不是实时同步"))

        // Cold restart: offline source, freshness and entries still available
        app.terminate()
        let relaunched = makeApp(resetStore: false)
        relaunched.launch()
        openSpaces(in: relaunched)
        XCTAssertTrue(relaunched.staticTexts["spaces.source.observedAt"].waitForExistence(timeout: 5))
        XCTAssertTrue(relaunched.staticTexts["spaces.source.observedAt"].label.contains("2026-12-26 12:34"))
        relaunched.buttons["spaces.source.openButton"].firstMatch.tap()
        waitForSourceDetail(in: relaunched)
        XCTAssertEqual(relaunched.staticTexts["source.entries.count"].label, "条目（2）")
        saveScreenshot("ac1_06_restarted_source")
    }

    // MARK: - AC2

    // AC2: same package twice keeps 2 records; complete replacement leaves only updated entry;
    // truncated refresh keeps old content and marks it stale across restart.
    @MainActor
    func testAC2_SamePackageTwiceUpdateReplacesAndTruncatedKeepsOldMarksStale() throws {
        let mainInfo = try packageInfo("ac1-main.json")
        let sourceInstance = try XCTUnwrap(mainInfo["source_instance"] as? String)
        let app = makeApp(resetStore: true)
        app.launch()
        openSpaces(in: app)

        importViaPicker(fileName: "ac1-main.json", in: app)
        app.buttons["spaces.preview.confirm"].firstMatch.tap()
        waitForSourceDetail(in: app)
        XCTAssertEqual(app.staticTexts["source.entries.count"].label, "条目（2）")
        XCTAssertTrue(app.staticTexts["source.instance"].label.contains(sourceInstance))
        tapBack(in: app)

        // Same package imported a second time stays at 2 records and 1 source
        importViaPicker(fileName: "ac1-main.json", in: app)
        XCTAssertTrue(app.buttons["spaces.preview.confirm"].waitForExistence(timeout: 5))
        app.buttons["spaces.preview.confirm"].firstMatch.tap()
        waitForSourceDetail(in: app)
        XCTAssertEqual(app.staticTexts["source.entries.count"].label, "条目（2）")
        tapBack(in: app)
        XCTAssertEqual(app.staticTexts.matching(identifier: "spaces.source.name").count, 1)
        XCTAssertTrue(app.staticTexts["spaces.source.observedAt"].label.contains("2026-12-26 12:34"))

        // Full update package: e2 updated, e3 removed
        importViaPicker(fileName: "ac2-update.json", in: app)
        XCTAssertTrue(app.buttons["spaces.preview.confirm"].waitForExistence(timeout: 5))
        app.buttons["spaces.preview.confirm"].firstMatch.tap()
        waitForSourceDetail(in: app)
        XCTAssertEqual(app.staticTexts["source.entries.count"].label, "条目（1）")
        let updatedRows = app.buttons.matching(identifier: "source.entry.row")
        XCTAssertEqual(updatedRows.count, 1)
        updatedRows.element(boundBy: 0).tap()
        let updatedValues = app.staticTexts["source.entry.values"]
        XCTAssertTrue(updatedValues.waitForExistence(timeout: 5))
        XCTAssertTrue(updatedValues.label.contains("amount: 390"))
        XCTAssertTrue(updatedValues.label.contains("更新后的午饭"))
        XCTAssertFalse(updatedValues.label.contains("同标题第二笔"))
        XCTAssertTrue(app.staticTexts["source.entry.observedAt"].label.contains("2026-12-26 13:34"))
        saveScreenshot("ac2_01_updated_source_detail")
        tapBack(in: app)
        XCTAssertTrue(app.staticTexts["spaces.source.observedAt"].label.contains("2026-12-26 13:34"))

        // Truncated package via refresh: old content kept, source marked stale
        app.buttons["spaces.source.refreshButton"].firstMatch.tap()
        chooseFile(named: "ac2-truncated.json", in: app)
        let errorMessage = app.staticTexts["spaces.importError.message"]
        XCTAssertTrue(errorMessage.waitForExistence(timeout: 5))
        XCTAssertTrue(errorMessage.label.contains("不完整") || errorMessage.label.contains("过期"))
        XCTAssertFalse(app.staticTexts["spaces.preview.title"].exists, "Truncated package must not reach preview")
        let stale = app.staticTexts["spaces.source.stale"]
        XCTAssertTrue(stale.waitForExistence(timeout: 5))
        XCTAssertTrue(stale.label.contains("已过期"))
        let cardObserved = app.staticTexts["spaces.source.observedAt"].label
        XCTAssertTrue(cardObserved.contains("2026-12-26 13:34"), "Old freshness timestamp must remain")
        saveScreenshot("ac2_02_truncated_stale")

        app.buttons["spaces.source.openButton"].firstMatch.tap()
        waitForSourceDetail(in: app)
        XCTAssertEqual(app.staticTexts["source.entries.count"].label, "条目（1）")
        app.buttons.matching(identifier: "source.entry.row").element(boundBy: 0).tap()
        let keptValues = app.staticTexts["source.entry.values"]
        XCTAssertTrue(keptValues.waitForExistence(timeout: 5))
        XCTAssertTrue(keptValues.label.contains("amount: 390"))
        XCTAssertTrue(keptValues.label.contains("更新后的午饭"))
        XCTAssertFalse(keptValues.label.contains("999"))
        XCTAssertFalse(keptValues.label.contains("不应出现"))

        // Restart keeps old content and stale flag
        app.terminate()
        let relaunched = makeApp(resetStore: false)
        relaunched.launch()
        openSpaces(in: relaunched)
        XCTAssertTrue(relaunched.staticTexts["spaces.source.stale"].waitForExistence(timeout: 5))
        XCTAssertTrue(relaunched.staticTexts["spaces.source.observedAt"].label.contains("2026-12-26 13:34"))
        relaunched.buttons["spaces.source.openButton"].firstMatch.tap()
        waitForSourceDetail(in: relaunched)
        XCTAssertEqual(relaunched.staticTexts["source.entries.count"].label, "条目（1）")
        saveScreenshot("ac2_03_restarted_stale")
    }

    // MARK: - AC3

    // AC3: smuggled out-of-scope field rejects whole package; after revoke and restart
    // no source title/search/cache results remain while the local own note stays.
    @MainActor
    func testAC3_SmuggledRejectedRevokeRestartPurgesSourceKeepsLocalNote() throws {
        let app = makeApp(resetStore: true)
        app.launch()

        // Local own note with the same title as source entries
        let editor = app.textViews["timeline.composer.input"]
        enterText("午饭", into: editor, in: app)
        let saveButton = app.buttons["timeline.composer.saveButton"]
        saveButton.tap()
        let localCards = app.buttons.matching(identifier: "timeline.entry.card")
        XCTAssertTrue(localCards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(localCards.count, 1)

        openSpaces(in: app)

        // Smuggled package is rejected whole: no preview, no source, no smuggled value
        importViaPicker(fileName: "ac3-smuggled.json", in: app)
        let errorMessage = app.staticTexts["spaces.importError.message"]
        XCTAssertTrue(errorMessage.waitForExistence(timeout: 5))
        XCTAssertTrue(errorMessage.label.contains("越界"))
        XCTAssertFalse(app.staticTexts["spaces.preview.title"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["spaces.emptyState"].exists)
        XCTAssertFalse(app.staticTexts.matching(identifier: "spaces.source.name").firstMatch.exists)
        saveScreenshot("ac3_01_smuggled_rejected")

        // Import the valid package (same source) and verify search returns source + local hits
        importViaPicker(fileName: "ac1-main.json", in: app)
        XCTAssertTrue(app.buttons["spaces.preview.confirm"].waitForExistence(timeout: 5))
        app.buttons["spaces.preview.confirm"].firstMatch.tap()
        waitForSourceDetail(in: app)
        XCTAssertEqual(app.staticTexts["source.entries.count"].label, "条目（2）")
        tapBack(in: app)
        XCTAssertTrue(app.staticTexts["spaces.source.name"].waitForExistence(timeout: 5))

        let searchField = app.textFields["spaces.searchField"]
        enterText("午饭", into: searchField, in: app)
        let hits = app.descendants(matching: .any).matching(identifier: "spaces.search.hit")
        XCTAssertTrue(hits.firstMatch.waitForExistence(timeout: 5))
        var sourceHitCount = 0
        var localHitCount = 0
        for index in 0..<hits.count {
            let value = hits.element(boundBy: index).value as? String
            if value == "来源" { sourceHitCount += 1 }
            if value == "本机" { localHitCount += 1 }
        }
        XCTAssertEqual(sourceHitCount, 2, "Search must show the two imported source entries")
        XCTAssertEqual(localHitCount, 1, "Search must include the local own note")
        saveScreenshot("ac3_02_search_before_revoke")

        // Revoke the source
        let revokeButton = app.buttons["spaces.source.revokeButton"].firstMatch
        if !revokeButton.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(revokeButton.waitForExistence(timeout: 5))
        revokeButton.tap()
        let confirmRevoke = app.buttons["spaces.revoke.confirm"].firstMatch
        if confirmRevoke.waitForExistence(timeout: 3) {
            confirmRevoke.tap()
        } else {
            let fallback = app.buttons["撤掉"].firstMatch
            XCTAssertTrue(fallback.waitForExistence(timeout: 3))
            fallback.tap()
        }
        XCTAssertTrue(app.descendants(matching: .any)["spaces.emptyState"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts.matching(identifier: "spaces.source.name").firstMatch.exists)

        // Search now has no source hits, only the local note
        let hitsAfter = app.descendants(matching: .any).matching(identifier: "spaces.search.hit")
        XCTAssertTrue(hitsAfter.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(hitsAfter.count, 1)
        XCTAssertEqual(hitsAfter.firstMatch.value as? String, "本机")
        XCTAssertEqual(hitsAfter.firstMatch.label, "本机：午饭")
        saveScreenshot("ac3_03_after_revoke")

        // Restart: no source title/search/cache results, local own note still there
        app.terminate()
        let relaunched = makeApp(resetStore: false)
        relaunched.launch()
        XCTAssertTrue(relaunched.buttons.matching(identifier: "timeline.entry.card").firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(relaunched.buttons.matching(identifier: "timeline.entry.card").count, 1)
        relaunched.buttons.matching(identifier: "timeline.entry.card").firstMatch.tap()
        XCTAssertEqual(relaunched.staticTexts["detail.rawText"].label, "午饭")
        tapBack(in: relaunched)

        openSpaces(in: relaunched)
        XCTAssertTrue(relaunched.descendants(matching: .any)["spaces.emptyState"].waitForExistence(timeout: 5))
        XCTAssertFalse(relaunched.staticTexts.matching(identifier: "spaces.source.name").firstMatch.exists)
        XCTAssertFalse(relaunched.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "周六地铁前午饭")).firstMatch.exists)
        let searchAfterRestart = relaunched.textFields["spaces.searchField"]
        enterText("午饭", into: searchAfterRestart, in: relaunched)
        let hitsRestart = relaunched.descendants(matching: .any).matching(identifier: "spaces.search.hit")
        XCTAssertTrue(hitsRestart.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(hitsRestart.count, 1)
        XCTAssertEqual(hitsRestart.firstMatch.value as? String, "本机")
        saveScreenshot("ac3_04_restarted_local_only")

        // Copy the archive for host-side storage boundary verification when evidence dir is provided
        if let dir = ProcessInfo.processInfo.environment["PA03_EVIDENCE_DIR"], !dir.isEmpty {
            let fm = FileManager.default
            let outDir = URL(fileURLWithPath: dir)
            try? fm.createDirectory(at: outDir, withIntermediateDirectories: true)
            for suffix in ["", "-wal", "-shm"] {
                let src = isolatedStorePath + suffix
                if fm.fileExists(atPath: src) {
                    let dst = outDir.appendingPathComponent("ac3_store.sqlite" + suffix)
                    try? fm.removeItem(at: dst)
                    try? fm.copyItem(atPath: src, toPath: dst.path)
                }
            }
        }
    }
}
