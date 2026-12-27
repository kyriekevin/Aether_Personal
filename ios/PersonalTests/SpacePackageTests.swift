import XCTest
import PersonalCore

private final class FixtureBundleToken: NSObject {}

enum SpacePackageFixtures {
    static let mainSourceId = "spaces-mcp/0.8.0/testinst|s1|fd5fd744053d33287826898fc4a82267a1f98249e75e826f564b84907b70dc6d"
    static let narrowSourceId = "spaces-mcp/0.8.0/testinst|s1|8018de5fdb9d555498c0b67b045cc3ea6c8bda61ab8ca843f8ac96272c25a588"
    static let travelSourceId = "spaces-mcp/0.8.0/explore|s7|68d306b7aa7ef8bd90e38cb40ddcd3fe338b64f4709388af59e5fc180928ff6d"
    static let mealSourceId = "spaces-mcp/0.8.0/explore|s8|a0d63cb95ee4469e81697f0728f7481de2354f85032e3de53c0eff2d50fe8d9b"

    // Shared committed synthetic fixtures (ios/TestFixtures) are also used by the UI tests,
    // so unit and UI tests do not drift apart or depend on live Mac generation.
    private static func load(_ name: String) -> String {
        let bundle = Bundle(for: FixtureBundleToken.self)
        guard let url = bundle.url(forResource: name, withExtension: "json"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            XCTFail("Missing shared fixture \(name).json in test bundle")
            return ""
        }
        return text
    }

    static let mainJSON = load("ac1-main")
    static var mainData: Data { Data(mainJSON.utf8) }
    static let updateJSON = load("ac2-update")
    static var updateData: Data { Data(updateJSON.utf8) }
    static let olderJSON = load("older")
    static var olderData: Data { Data(olderJSON.utf8) }
    static let truncatedJSON = load("ac2-truncated")
    static var truncatedData: Data { Data(truncatedJSON.utf8) }
    static let smuggledJSON = load("ac3-smuggled")
    static var smuggledData: Data { Data(smuggledJSON.utf8) }
    static let conversationJSON = load("conversation")
    static var conversationData: Data { Data(conversationJSON.utf8) }
    static let travelJSON = load("travel")
    static var travelData: Data { Data(travelJSON.utf8) }
    static let mealJSON = load("meal")
    static var mealData: Data { Data(mealJSON.utf8) }
    static let narrowJSON = load("narrow")
    static var narrowData: Data { Data(narrowJSON.utf8) }
    static let narrowUpdateJSON = load("narrow-update")
    static var narrowUpdateData: Data { Data(narrowUpdateJSON.utf8) }
}

private struct FixedSpaceClock: TimelineClock {
    let date: Date
    let timeZone: TimeZone

    func now() -> Date { date }
    func currentTimeZone() -> TimeZone { timeZone }
}

final class SpacePackageTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("personal-pa03-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    private func fixedClock() throws -> FixedSpaceClock {
        let tz = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        var comps = DateComponents()
        comps.calendar = Calendar(identifier: .gregorian)
        comps.timeZone = tz
        comps.year = 2026
        comps.month = 12
        comps.day = 26
        comps.hour = 12
        comps.minute = 34
        let date = try XCTUnwrap(comps.date)
        return FixedSpaceClock(date: date, timeZone: tz)
    }

    // First RED (PA-03): revoking an imported source must remove source entries and
    // cached search rows while keeping a local own note with the same title.
    func testRevokeSourceKeepsLocalOwnNoteWithSameTitle() throws {
        let clock = try fixedClock()
        let storeURL = tempDir.appendingPathComponent("personal-revoke.sqlite")
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)

        let localReceipt = try store.saveCapture(rawText: "午饭", requestId: "local-same-title-1")
        XCTAssertEqual(localReceipt.entry.summary, "午饭")

        let package = try SpacePackageValidator.parse(SpacePackageFixtures.mainData)
        let outcome = try store.applyPackage(package)
        XCTAssertEqual(
            outcome,
            .imported(sourceId: package.sourceId, entryCount: 2, replacedExisting: false)
        )

        XCTAssertEqual(try store.fetchSources().count, 1)
        XCTAssertEqual(try store.fetchEntries(sourceId: package.sourceId).count, 2)
        XCTAssertEqual(try store.searchSourceEntries(query: "同标题").count, 1)

        try store.revokeSource(id: package.sourceId)

        XCTAssertTrue(try store.fetchSources().isEmpty)
        XCTAssertTrue(try store.fetchEntries(sourceId: package.sourceId).isEmpty)
        XCTAssertTrue(try store.searchSourceEntries(query: "午饭").isEmpty)

        // Local own note with the same title must remain untouched.
        let localAfter = try store.fetchEntries()
        XCTAssertEqual(localAfter.count, 1)
        XCTAssertEqual(localAfter.first?.id, localReceipt.entry.id)
        XCTAssertEqual(localAfter.first?.rawText, "午饭")

        // Cold restart keeps local note and has no residual source content.
        let restarted = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        XCTAssertEqual(try restarted.fetchEntries().count, 1)
        XCTAssertEqual(try restarted.fetchEntries().first?.rawText, "午饭")
        XCTAssertTrue(try restarted.fetchSources().isEmpty)
        XCTAssertTrue(try restarted.searchSourceEntries(query: "午饭").isEmpty)
    }

    // AC1: Preview shows only the selected category and never persists; cancel stores zero rows;
    // confirm writes the source and observed time that survive a cold restart offline.
    @MainActor
    func testAC1_PreviewOnlySelectedCategoryCancelLeavesZeroAndConfirmSurvivesRestart() throws {
        let clock = try fixedClock()
        let storeURL = tempDir.appendingPathComponent("personal-preview.sqlite")
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let vm = SpacesViewModel(store: store, clock: clock)

        vm.beginImport()
        vm.handlePickedData(SpacePackageFixtures.mainData)

        let preview = try XCTUnwrap(vm.preview)
        XCTAssertEqual(preview.sourceId, SpacePackageFixtures.mainSourceId)
        XCTAssertEqual(preview.categories.map(\.categoryKey), ["expense"])
        XCTAssertEqual(preview.categories.map(\.categoryName), ["支出"])
        XCTAssertEqual(preview.entries.map(\.id).sorted(), ["e2", "e3"])
        XCTAssertFalse(preview.entries.contains { $0.categoryKey != "expense" })
        XCTAssertEqual(vm.sources.count, 0, "Preview must not persist anything before confirm")
        XCTAssertTrue(try store.fetchSources().isEmpty, "Preview must not write source rows")

        vm.cancelPreview()
        XCTAssertNil(vm.preview)
        XCTAssertTrue(vm.sources.isEmpty)
        XCTAssertTrue(try store.fetchSources().isEmpty)
        XCTAssertTrue(try store.fetchEntries(sourceId: preview.sourceId).isEmpty)

        // Pick again and confirm
        vm.beginImport()
        vm.handlePickedData(SpacePackageFixtures.mainData)
        XCTAssertNotNil(vm.preview)
        let outcome = vm.confirmImport()
        XCTAssertEqual(outcome, .imported(sourceId: preview.sourceId, entryCount: 2, replacedExisting: false))
        XCTAssertNil(vm.preview)
        XCTAssertEqual(vm.sources.count, 1)
        XCTAssertEqual(vm.sources.first?.sourceInstance, "spaces-mcp/0.8.0/testinst")
        XCTAssertEqual(vm.sources.first?.observedAt, "2026-12-26T04:34:00Z")
        XCTAssertEqual(vm.formatObserved("2026-12-26T04:34:00Z"), "2026-12-26 12:34")
        XCTAssertFalse(vm.sources.first?.isStale ?? true)
        XCTAssertEqual(vm.activeEntries.count, 2)
        XCTAssertEqual(vm.navigationTarget?.id, preview.sourceId)

        // Offline cold restart: new store handle + new view model see source, freshness and entries
        let restartedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let restartedVM = SpacesViewModel(store: restartedStore, clock: clock)
        XCTAssertTrue(restartedVM.loadSources())
        XCTAssertEqual(restartedVM.sources.count, 1)
        XCTAssertEqual(restartedVM.sources.first?.observedAt, "2026-12-26T04:34:00Z")
        let restoredEntries = try restartedStore.fetchEntries(sourceId: preview.sourceId)
        XCTAssertEqual(restoredEntries.count, 2)
        let firstById = Dictionary(uniqueKeysWithValues: restoredEntries.map { ($0.id, $0) })
        XCTAssertEqual(firstById["e2"]?.title, "午饭")
        XCTAssertEqual(firstById["e2"]?.values["amount"], .int(286))
        XCTAssertEqual(firstById["e2"]?.provenance.sourceInstance, "spaces-mcp/0.8.0/testinst")
        XCTAssertEqual(firstById["e2"]?.provenance.observedAt, "2026-12-26T04:34:00Z")
        XCTAssertEqual(firstById["e2"]?.provenance.fingerprint, "edf0cee354a55033aecdb751a6cbb7c7ac429e5b281296ad238fdac76a6415d6")
    }

    @MainActor
    private func importPackage(_ vm: SpacesViewModel, _ data: Data) -> SpaceImportOutcome? {
        vm.beginImport()
        vm.handlePickedData(data)
        return vm.confirmImport()
    }

    // AC2: importing the same package twice still leaves 2 records; a complete replacement
    // package with one updated and one removed entry leaves only the updated version.
    @MainActor
    func testAC2_SamePackageTwiceKeepsTwoAndFullUpdateReplacesUpdatedRemovesDeleted() throws {
        let clock = try fixedClock()
        let storeURL = tempDir.appendingPathComponent("personal-replace.sqlite")
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let vm = SpacesViewModel(store: store, clock: clock)
        let sourceId = SpacePackageFixtures.mainSourceId

        XCTAssertEqual(importPackage(vm, SpacePackageFixtures.mainData),
                       .imported(sourceId: sourceId, entryCount: 2, replacedExisting: false))
        XCTAssertEqual(importPackage(vm, SpacePackageFixtures.mainData),
                       .imported(sourceId: sourceId, entryCount: 2, replacedExisting: true))

        XCTAssertEqual(vm.sources.count, 1)
        XCTAssertEqual(try store.fetchEntries(sourceId: sourceId).map(\.id).sorted(), ["e2", "e3"])
        XCTAssertEqual(try store.searchSourceEntries(query: "午饭").count, 2,
                       "Same package twice must not duplicate cached search rows")
        XCTAssertEqual(vm.sources.first?.observedAt, "2026-12-26T04:34:00Z")

        // Complete replacement package: e2 updated, e3 removed.
        XCTAssertEqual(importPackage(vm, SpacePackageFixtures.updateData),
                       .imported(sourceId: sourceId, entryCount: 1, replacedExisting: true))

        let entries = try store.fetchEntries(sourceId: sourceId)
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.id, "e2")
        XCTAssertEqual(entries.first?.values["amount"], .int(390))
        XCTAssertEqual(entries.first?.values["note"], .string("更新后的午饭"))
        XCTAssertEqual(entries.first?.provenance.observedAt, "2026-12-26T05:34:00Z")
        XCTAssertEqual(try store.searchSourceEntries(query: "同标题第二笔").count, 0)
        XCTAssertEqual(try store.searchSourceEntries(query: "周六地铁前午饭").count, 0)
        XCTAssertEqual(try store.searchSourceEntries(query: "更新后的午饭").count, 1)
        XCTAssertEqual(vm.sources.first?.observedAt, "2026-12-26T05:34:00Z")
        XCTAssertEqual(vm.sources.first?.entryCount, 1)

        let restarted = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let restored = try restarted.fetchEntries(sourceId: sourceId)
        XCTAssertEqual(restored.map(\.id), ["e2"])
        XCTAssertEqual(restored.first?.values["note"], .string("更新后的午饭"))
    }

    // AC2/Decision: truncated or failed packages keep the old view and mark it stale;
    // an older observed_at version is rejected without overwriting newer content.
    @MainActor
    func testAC2_TruncatedPackageKeepsOldContentMarksStaleAndOlderVersionRejected() throws {
        let clock = try fixedClock()
        let storeURL = tempDir.appendingPathComponent("personal-truncated.sqlite")
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let vm = SpacesViewModel(store: store, clock: clock)
        let sourceId = SpacePackageFixtures.mainSourceId

        XCTAssertEqual(importPackage(vm, SpacePackageFixtures.mainData),
                       .imported(sourceId: sourceId, entryCount: 2, replacedExisting: false))

        // Older version is rejected and current content stays fresh.
        XCTAssertEqual(importPackage(vm, SpacePackageFixtures.olderData),
                       .rejectedOlderVersion(sourceId: sourceId, existingObservedAt: "2026-12-26T04:34:00Z"))
        XCTAssertNotNil(vm.importErrorMessage)
        XCTAssertEqual(try store.fetchEntries(sourceId: sourceId).count, 2)
        XCTAssertEqual(vm.sources.first?.observedAt, "2026-12-26T04:34:00Z")
        XCTAssertEqual(vm.sources.first?.isStale, false)

        // Incomplete/truncated package is rejected whole; old view kept and marked stale.
        XCTAssertThrowsError(try SpacePackageValidator.parse(SpacePackageFixtures.truncatedData)) { error in
            guard case .truncated(_, let partial) = error as? SpacePackageError else {
                return XCTFail("Expected truncated error, got \(error)")
            }
            XCTAssertEqual(partial, PartialSourceIdentity(
                sourceInstance: "spaces-mcp/0.8.0/testinst",
                spaceId: "s1",
                scopeId: "fd5fd744053d33287826898fc4a82267a1f98249e75e826f564b84907b70dc6d"
            ))
        }
        vm.beginImport()
        vm.handlePickedData(SpacePackageFixtures.truncatedData)
        XCTAssertNil(vm.preview)
        XCTAssertNotNil(vm.importErrorMessage)
        XCTAssertNil(vm.confirmImport())

        let entriesAfterTruncated = try store.fetchEntries(sourceId: sourceId)
        XCTAssertEqual(entriesAfterTruncated.count, 2, "Truncated package must not clear old content")
        XCTAssertEqual(entriesAfterTruncated.first(where: { $0.id == "e2" })?.values["note"], .string("周六地铁前午饭"))
        XCTAssertEqual(try store.searchSourceEntries(query: "不应出现").count, 0)
        XCTAssertEqual(try store.searchSourceEntries(query: "周六地铁前午饭").count, 1)
        XCTAssertEqual(vm.sources.first?.isStale, true)
        XCTAssertNotNil(vm.sources.first?.staleReason)
        XCTAssertEqual(vm.sources.first?.observedAt, "2026-12-26T04:34:00Z")

        // A refresh picker read with an actually cut-off JSON file also keeps old content and marks stale.
        vm.beginRefresh(sourceId: sourceId)
        let cutOff = Data(SpacePackageFixtures.mainJSON.prefix(120).utf8)
        vm.handlePickedData(cutOff)
        XCTAssertNil(vm.preview)
        XCTAssertNotNil(vm.importErrorMessage)
        XCTAssertEqual(try store.fetchEntries(sourceId: sourceId).count, 2)

        // Cold restart still shows the old content with stale indicator.
        let restartedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let restartedVM = SpacesViewModel(store: restartedStore, clock: clock)
        XCTAssertTrue(restartedVM.loadSources())
        XCTAssertEqual(restartedVM.sources.count, 1)
        XCTAssertEqual(restartedVM.sources.first?.isStale, true)
        XCTAssertEqual(try restartedStore.fetchEntries(sourceId: sourceId).count, 2)
    }

    // AC3: smuggling an out-of-scope field rejects the whole package; unknown version, wrong kind,
    // conversation/session categories, other-category entries and duplicate ids are rejected whole.
    @MainActor
    func testAC3_RejectsUnknownVersionOutOfScopeConversationAndSmuggledFieldsWholePackage() throws {
        let clock = try fixedClock()

        // Version / kind gates
        let unknownVersion = Data(
            SpacePackageFixtures.mainJSON
                .replacingOccurrences(of: "\"package_version\": 1,", with: "\"package_version\": 9,")
                .utf8
        )
        XCTAssertThrowsError(try SpacePackageValidator.parse(unknownVersion)) { error in
            XCTAssertEqual(error as? SpacePackageError, .unsupportedVersion(9))
        }
        let wrongKind = Data(
            SpacePackageFixtures.mainJSON
                .replacingOccurrences(of: "personal.readonly-space-package", with: "personal.full-dump")
                .utf8
        )
        XCTAssertThrowsError(try SpacePackageValidator.parse(wrongKind)) { error in
            guard case .invalidKind = error as? SpacePackageError else {
                return XCTFail("Expected invalidKind, got \(error)")
            }
        }

        // Smuggled out-of-scope field (belongs to another category)
        XCTAssertThrowsError(try SpacePackageValidator.parse(SpacePackageFixtures.smuggledData)) { error in
            guard case .outOfScope = error as? SpacePackageError else {
                return XCTFail("Expected outOfScope, got \(error)")
            }
        }

        // Conversation/session data is never imported
        XCTAssertThrowsError(try SpacePackageValidator.parse(SpacePackageFixtures.conversationData)) { error in
            guard case .conversationDataRejected = error as? SpacePackageError else {
                return XCTFail("Expected conversationDataRejected, got \(error)")
            }
        }

        // Entry from another category than the declared scope
        let otherCategoryJSON = SpacePackageFixtures.mainJSON.replacingOccurrences(
            of: "\"category_key\": \"expense\",\n      \"title\": \"午饭\",",
            with: "\"category_key\": \"secret\",\n      \"title\": \"午饭\","
        )
        XCTAssertNotEqual(otherCategoryJSON, SpacePackageFixtures.mainJSON, "Fixture replacement must apply")
        XCTAssertThrowsError(try SpacePackageValidator.parse(Data(otherCategoryJSON.utf8))) { error in
            guard case .outOfScope = error as? SpacePackageError else {
                return XCTFail("Expected outOfScope, got \(error)")
            }
        }

        // Duplicate entry ids
        let duplicateIdJSON = SpacePackageFixtures.mainJSON.replacingOccurrences(
            of: "\"id\": \"e3\",",
            with: "\"id\": \"e2\","
        )
        XCTAssertNotEqual(duplicateIdJSON, SpacePackageFixtures.mainJSON, "Fixture replacement must apply")
        XCTAssertThrowsError(try SpacePackageValidator.parse(Data(duplicateIdJSON.utf8))) { error in
            XCTAssertEqual(error as? SpacePackageError, .duplicateEntryId("e2"))
        }

        // Whole-package rejection on a fresh store: zero rows persisted for every rejected package
        let freshURL = tempDir.appendingPathComponent("personal-ac3-fresh.sqlite")
        let freshStore = try SQLiteTimelineStore(storageURL: freshURL, clock: clock)
        let freshVM = SpacesViewModel(store: freshStore, clock: clock)
        for data in [SpacePackageFixtures.smuggledData, SpacePackageFixtures.conversationData, unknownVersion, Data("not a package".utf8)] {
            freshVM.beginImport()
            freshVM.handlePickedData(data)
            XCTAssertNil(freshVM.preview)
            XCTAssertNotNil(freshVM.importErrorMessage)
            XCTAssertNil(freshVM.confirmImport())
            XCTAssertTrue(freshVM.sources.isEmpty)
            XCTAssertTrue(try freshStore.fetchSources().isEmpty)
            XCTAssertTrue(freshVM.searchHits.isEmpty)
        }

        // Rejection against an existing source keeps old view intact and fresh
        let storeURL = tempDir.appendingPathComponent("personal-ac3-existing.sqlite")
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let vm = SpacesViewModel(store: store, clock: clock)
        let sourceId = SpacePackageFixtures.mainSourceId
        XCTAssertEqual(importPackage(vm, SpacePackageFixtures.mainData),
                       .imported(sourceId: sourceId, entryCount: 2, replacedExisting: false))

        for data in [SpacePackageFixtures.smuggledData, SpacePackageFixtures.conversationData, unknownVersion] {
            vm.beginImport()
            vm.handlePickedData(data)
            XCTAssertNil(vm.preview)
            XCTAssertNotNil(vm.importErrorMessage)
            XCTAssertNil(vm.confirmImport())
            let entries = try store.fetchEntries(sourceId: sourceId)
            XCTAssertEqual(entries.count, 2)
            XCTAssertEqual(entries.first(where: { $0.id == "e2" })?.values["note"], .string("周六地铁前午饭"))
            XCTAssertNil(entries.first(where: { $0.id == "e2" })?.values["body"])
            XCTAssertEqual(vm.sources.first?.observedAt, "2026-12-26T04:34:00Z")
            XCTAssertEqual(vm.sources.first?.isStale, false)
        }
        XCTAssertEqual(try store.searchSourceEntries(query: "DO_NOT_LEAK_SMUGGLED").count, 0)
        XCTAssertEqual(try store.searchSourceEntries(query: "模拟对话").count, 0)
        XCTAssertEqual(vm.sources.count, 1)
        XCTAssertTrue(vm.sources.allSatisfy { $0.sourceInstance == "spaces-mcp/0.8.0/testinst" })
    }

    // M2: strict allow-list at every DTO level. Unknown keys smuggled at entry root, category,
    // space, scope, top level, nested values, or explicit conversation/session markers reject
    // the whole package with zero writes and leave an existing source untouched.
    @MainActor
    func testM2_RejectsUnknownKeysConversationMarkersAtEveryLevelWholePackage() throws {
        let clock = try fixedClock()
        let cases: [(name: String, expected: (SpacePackageError) -> Bool)] = [
            ("ac3-smuggled", { if case .outOfScope = $0 { return true }; return false }),
            ("ac3-entry-root-extra", { if case .outOfScope = $0 { return true }; return false }),
            ("ac3-category-extra", { if case .outOfScope = $0 { return true }; return false }),
            ("ac3-space-extra", { if case .outOfScope = $0 { return true }; return false }),
            ("ac3-scope-extra", { if case .outOfScope = $0 { return true }; return false }),
            ("ac3-top-level-extra", { if case .outOfScope = $0 { return true }; return false }),
            ("ac3-top-level-conversations", { if case .conversationDataRejected = $0 { return true }; return false }),
            ("ac3-nested-session-marker", { if case .conversationDataRejected = $0 { return true }; return false }),
            ("ac3-business-kind-session-category", { if case .conversationDataRejected = $0 { return true }; return false }),
        ]
        let load: (String) -> Data = { name in
            let bundle = Bundle(for: FixtureBundleToken.self)
            guard let url = bundle.url(forResource: name, withExtension: "json"),
                  let data = try? Data(contentsOf: url) else {
                XCTFail("Missing shared fixture \(name).json")
                return Data()
            }
            return data
        }

        let freshURL = tempDir.appendingPathComponent("personal-m2-fresh.sqlite")
        let freshStore = try SQLiteTimelineStore(storageURL: freshURL, clock: clock)
        let freshVM = SpacesViewModel(store: freshStore, clock: clock)

        let existingURL = tempDir.appendingPathComponent("personal-m2-existing.sqlite")
        let existingStore = try SQLiteTimelineStore(storageURL: existingURL, clock: clock)
        let existingVM = SpacesViewModel(store: existingStore, clock: clock)
        XCTAssertEqual(importPackage(existingVM, SpacePackageFixtures.mainData),
                       .imported(sourceId: SpacePackageFixtures.mainSourceId, entryCount: 2, replacedExisting: false))

        for testCase in cases {
            let data = load(testCase.name)
            XCTAssertFalse(data.isEmpty)
            XCTAssertThrowsError(try SpacePackageValidator.parse(data), "\(testCase.name) must be rejected") { error in
                guard let packageError = error as? SpacePackageError, testCase.expected(packageError) else {
                    return XCTFail("\(testCase.name): unexpected error \(error)")
                }
            }

            freshVM.beginImport()
            freshVM.handlePickedData(data)
            XCTAssertNil(freshVM.preview, "\(testCase.name) must not reach preview")
            XCTAssertNotNil(freshVM.importErrorMessage)
            XCTAssertNil(freshVM.confirmImport())
            XCTAssertTrue(freshVM.sources.isEmpty)
            XCTAssertTrue(try freshStore.fetchSources().isEmpty)
            XCTAssertTrue(try freshStore.searchSourceEntries(query: "DO_NOT_LEAK").isEmpty)
            XCTAssertTrue(try freshStore.searchSourceEntries(query: "会话").isEmpty)

            existingVM.beginImport()
            existingVM.handlePickedData(data)
            XCTAssertNil(existingVM.preview, "\(testCase.name) must not replace existing source")
            XCTAssertNil(existingVM.confirmImport())
            let entries = try existingStore.fetchEntries(sourceId: SpacePackageFixtures.mainSourceId)
            XCTAssertEqual(entries.count, 2, "\(testCase.name) must not modify existing entries")
            XCTAssertEqual(entries.first(where: { $0.id == "e2" })?.values["note"], .string("周六地铁前午饭"))
            XCTAssertEqual(existingVM.sources.count, 1)
            XCTAssertEqual(existingVM.sources.first?.isStale, false)
        }
        XCTAssertEqual(try existingStore.searchSourceEntries(query: "DO_NOT_LEAK").count, 0)
        XCTAssertEqual(try existingStore.searchSourceEntries(query: "不应导入").count, 0)
    }

    // M1: replacement identity is scope-aware (sourceInstance + spaceId + scopeId).
    // A different-scope package for the same source/space is accepted independently and never
    // clobbers another scope; same-scope replacement only replaces that scope; revoking any scope
    // row clears every scope of that source while keeping local notes.
    @MainActor
    func testM1_DifferentScopeCoexistsSameScopeReplacesAndRevokeClearsAllScopes() throws {
        let clock = try fixedClock()
        let storeURL = tempDir.appendingPathComponent("personal-scope.sqlite")
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let vm = SpacesViewModel(store: store, clock: clock)

        let localNote = try store.saveCapture(rawText: "午饭", requestId: "local-scope-note")

        let mainId = SpacePackageFixtures.mainSourceId
        let narrowId = SpacePackageFixtures.narrowSourceId
        XCTAssertNotEqual(mainId, narrowId)

        XCTAssertEqual(importPackage(vm, SpacePackageFixtures.mainData),
                       .imported(sourceId: mainId, entryCount: 2, replacedExisting: false))

        // Narrow scope has an older observed_at than the main scope. Older-version checks are per
        // scope, so it is accepted as its own source row instead of being rejected or replacing main.
        XCTAssertEqual(importPackage(vm, SpacePackageFixtures.narrowData),
                       .imported(sourceId: narrowId, entryCount: 1, replacedExisting: false))
        XCTAssertEqual(vm.sources.map(\.id).sorted(), [mainId, narrowId].sorted())
        XCTAssertEqual(vm.sources.first(where: { $0.id == mainId })?.observedAt, "2026-12-26T04:34:00Z")
        XCTAssertEqual(vm.sources.first(where: { $0.id == narrowId })?.observedAt, "2026-12-26T03:00:00Z")

        let mainEntries = try store.fetchEntries(sourceId: mainId)
        XCTAssertEqual(mainEntries.map(\.id).sorted(), ["e2", "e3"])
        XCTAssertEqual(mainEntries.first(where: { $0.id == "e2" })?.values["note"], .string("周六地铁前午饭"))
        let narrowEntries = try store.fetchEntries(sourceId: narrowId)
        XCTAssertEqual(narrowEntries.map(\.id), ["e2"])
        XCTAssertEqual(narrowEntries.first?.values, ["amount": .int(77)])

        // Narrow scope same-scope replacement replaces only the narrow scope.
        XCTAssertEqual(importPackage(vm, SpacePackageFixtures.narrowUpdateData),
                       .imported(sourceId: narrowId, entryCount: 1, replacedExisting: true))
        XCTAssertEqual(vm.sources.count, 2)
        XCTAssertEqual(try store.fetchEntries(sourceId: narrowId).first?.values, ["amount": .int(88)])
        XCTAssertEqual(try store.fetchEntries(sourceId: mainId).count, 2)
        XCTAssertEqual(try store.fetchEntries(sourceId: mainId).first(where: { $0.id == "e2" })?.values["note"],
                       .string("周六地铁前午饭"))
        XCTAssertEqual(try store.searchSourceEntries(query: "同标题第二笔").count, 1)
        XCTAssertEqual(try store.searchSourceEntries(query: "88").count, 1)

        // Main scope same-scope replacement does not clobber the narrow scope.
        XCTAssertEqual(importPackage(vm, SpacePackageFixtures.updateData),
                       .imported(sourceId: mainId, entryCount: 1, replacedExisting: true))
        XCTAssertEqual(vm.sources.count, 2)
        XCTAssertEqual(try store.fetchEntries(sourceId: mainId).map(\.id), ["e2"])
        XCTAssertEqual(try store.fetchEntries(sourceId: mainId).first?.values["note"], .string("更新后的午饭"))
        XCTAssertEqual(try store.fetchEntries(sourceId: narrowId).first?.values, ["amount": .int(88)])

        // Revoking one scope row clears ALL scopes for that sourceInstance + space.
        vm.revokeSource(id: narrowId)
        XCTAssertTrue(vm.sources.isEmpty)
        XCTAssertTrue(try store.fetchSources().isEmpty)
        XCTAssertTrue(try store.fetchEntries(sourceId: mainId).isEmpty)
        XCTAssertTrue(try store.fetchEntries(sourceId: narrowId).isEmpty)
        XCTAssertTrue(try store.searchSourceEntries(query: "午饭").isEmpty)
        XCTAssertTrue(try store.searchSourceEntries(query: "更新后的午饭").isEmpty)
        XCTAssertTrue(try store.searchSourceEntries(query: "88").isEmpty)

        // Local own note with same title survives and persists across restart.
        let localAfter = try store.fetchEntries()
        XCTAssertEqual(localAfter.map(\.id), [localNote.entry.id])
        XCTAssertEqual(localAfter.first?.rawText, "午饭")

        let restarted = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        XCTAssertTrue(try restarted.fetchSources().isEmpty)
        XCTAssertEqual(try restarted.fetchEntries().map(\.id), [localNote.entry.id])
    }

    // Free exploration with a different synthetic dataset: multiple categories per package,
    // emoji/quotes/booleans/numbers, two sources, revoke only one source, verify read-back boundary.
    @MainActor
    func testFreeExploration_TravelAndMealPackagesRevokeOneSourceKeepsOtherLocalNoteAndPurgesCache() throws {
        let clock = try fixedClock()
        let storeURL = tempDir.appendingPathComponent("personal-explore.sqlite")
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let vm = SpacesViewModel(store: store, clock: clock)

        // Local own note shares the title with an imported source entry.
        let localNote = try store.saveCapture(rawText: "京都行程 🏯", requestId: "local-kyoto")
        _ = try store.saveCapture(rawText: "另一条本机原文", requestId: "local-other")

        XCTAssertEqual(importPackage(vm, SpacePackageFixtures.travelData),
                       .imported(sourceId: SpacePackageFixtures.travelSourceId, entryCount: 3, replacedExisting: false))
        XCTAssertEqual(importPackage(vm, SpacePackageFixtures.mealData),
                       .imported(sourceId: SpacePackageFixtures.mealSourceId, entryCount: 2, replacedExisting: false))
        XCTAssertEqual(vm.sources.count, 2)

        let travelEntries = try store.fetchEntries(sourceId: SpacePackageFixtures.travelSourceId)
        XCTAssertEqual(travelEntries.map(\.id), ["t1", "t2", "h1"])
        let byId = Dictionary(uniqueKeysWithValues: travelEntries.map { ($0.id, $0) })
        XCTAssertEqual(byId["t1"]?.values["confirmed"], .bool(true))
        XCTAssertEqual(byId["t1"]?.values["days"], .int(4))
        XCTAssertEqual(byId["h1"]?.values["name"], .string("站前酒店 \"A\""))
        XCTAssertEqual(byId["h1"]?.categoryName, "酒店")

        vm.searchQuery = "京都"
        XCTAssertEqual(vm.searchHits.filter(\.isSourceEntry).count, 1)
        XCTAssertEqual(vm.searchHits.filter { !$0.isSourceEntry }.count, 1)
        vm.searchQuery = "冰美式"
        XCTAssertEqual(vm.searchHits.filter(\.isSourceEntry).count, 1)

        // Revoke only the travel source
        vm.revokeSource(id: SpacePackageFixtures.travelSourceId)
        XCTAssertEqual(vm.sources.map(\.id), [SpacePackageFixtures.mealSourceId])
        vm.searchQuery = "京都"
        XCTAssertEqual(vm.searchHits.filter(\.isSourceEntry).count, 0)
        XCTAssertEqual(vm.searchHits.filter { !$0.isSourceEntry }.count, 1)
        XCTAssertEqual(vm.searchHits.first?.title, "京都行程 🏯")

        // Public store read-back boundary: revoked source's source/entries/search results are
        // gone, the other source stays intact, and both local captures remain.
        XCTAssertEqual(try store.fetchSources().map(\.id), [SpacePackageFixtures.mealSourceId])
        XCTAssertTrue(try store.fetchEntries(sourceId: SpacePackageFixtures.travelSourceId).isEmpty)
        XCTAssertTrue(try store.searchSourceEntries(query: "京都").isEmpty)
        XCTAssertTrue(try store.searchSourceEntries(query: "站前酒店").isEmpty)
        XCTAssertEqual(try store.fetchEntries(sourceId: SpacePackageFixtures.mealSourceId).map(\.id), ["m1", "m2"])
        XCTAssertEqual(try store.searchSourceEntries(query: "冰美式").count, 1)
        let localEntries = try store.fetchEntries()
        XCTAssertEqual(localEntries.count, 2)
        XCTAssertTrue(localEntries.contains { $0.id == localNote.entry.id && $0.rawText == "京都行程 🏯" })
        XCTAssertTrue(localEntries.contains { $0.rawText == "另一条本机原文" })

        // Cold restart
        let restartedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let restartedVM = SpacesViewModel(store: restartedStore, clock: clock)
        XCTAssertTrue(restartedVM.loadSources())
        XCTAssertEqual(restartedVM.sources.map(\.id), [SpacePackageFixtures.mealSourceId])
        let localRestored = try restartedStore.fetchEntries()
        XCTAssertEqual(localRestored.count, 2)
        XCTAssertTrue(localRestored.contains { $0.id == localNote.entry.id && $0.rawText == "京都行程 🏯" })
        XCTAssertTrue(localRestored.contains { $0.rawText == "另一条本机原文" })
        restartedVM.searchQuery = "京都"
        XCTAssertEqual(restartedVM.searchHits.filter(\.isSourceEntry).count, 0)
        XCTAssertEqual(restartedVM.searchHits.filter { !$0.isSourceEntry }.count, 1)
    }
}
