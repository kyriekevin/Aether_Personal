import XCTest
import SQLite3
import PersonalCore

enum SpacePackageFixtures {
    // Synthetic package produced from the Mac exporter contract (isolated synthetic fixture only).
    static let mainJSON = """
    {
      "package_version": 1,
      "kind": "personal.readonly-space-package",
      "source_instance": "spaces-mcp/0.8.0/testinst",
      "space": {"id": "s1", "name": "合成账本"},
      "observed_at": "2026-12-26T04:34:00Z",
      "scope": {
        "complete": true,
        "categories": [
          {"space_id": "s1", "category_key": "expense", "category_name": "支出", "kind": "business", "fields": ["amount", "note"]}
        ]
      },
      "entry_count": 2,
      "content_fingerprint": "dc78ec365f9b6cff78ea52932c8300e57087c49263b377dc75757c03c289204e",
      "entries": [
        {
          "id": "e2",
          "space_id": "s1",
          "category_key": "expense",
          "title": "午饭",
          "status": "已核",
          "phase": "done",
          "values": {"amount": 286, "note": "周六地铁前午饭"},
          "created": "2026-12-26T04:34:00Z",
          "updated": "2026-12-26T04:34:00Z",
          "fingerprint": "edf0cee354a55033aecdb751a6cbb7c7ac429e5b281296ad238fdac76a6415d6",
          "observed_at": "2026-12-26T04:34:00Z"
        },
        {
          "id": "e3",
          "space_id": "s1",
          "category_key": "expense",
          "title": "午饭",
          "status": "已核",
          "phase": "done",
          "values": {"amount": 120, "note": "同标题第二笔"},
          "created": "2026-12-26T04:35:00Z",
          "updated": "2026-12-26T04:35:00Z",
          "fingerprint": "dd5d1d96b37d0983d5e4fc881e97e49254d1bd1219d69bc35a46698197316e40",
          "observed_at": "2026-12-26T04:34:00Z"
        }
      ]
    }
    """

    static var mainData: Data { Data(mainJSON.utf8) }

    static let updateJSON = """
    {
      "package_version": 1,
      "kind": "personal.readonly-space-package",
      "source_instance": "spaces-mcp/0.8.0/testinst",
      "space": {"id": "s1", "name": "合成账本"},
      "observed_at": "2026-12-26T05:34:00Z",
      "scope": {
        "complete": true,
        "categories": [
          {"space_id": "s1", "category_key": "expense", "category_name": "支出", "kind": "business", "fields": ["amount", "note"]}
        ]
      },
      "entry_count": 1,
      "content_fingerprint": "93b0998976fd6ac902592d084bc64c4689071ec9ea877645deb5a81fae6669a7",
      "entries": [
        {
          "id": "e2",
          "space_id": "s1",
          "category_key": "expense",
          "title": "午饭",
          "status": "已核",
          "phase": "done",
          "values": {"amount": 390, "note": "更新后的午饭"},
          "created": "2026-12-26T04:34:00Z",
          "updated": "2026-12-26T05:34:00Z",
          "fingerprint": "af75e0c4234c3a84de6134111844e02ed57f0d6dd065fc5d868c732a7338458e",
          "observed_at": "2026-12-26T05:34:00Z"
        }
      ]
    }
    """

    static var updateData: Data { Data(updateJSON.utf8) }

    static let olderJSON = """
    {
      "package_version": 1,
      "kind": "personal.readonly-space-package",
      "source_instance": "spaces-mcp/0.8.0/testinst",
      "space": {"id": "s1", "name": "合成账本"},
      "observed_at": "2026-12-26T03:34:00Z",
      "scope": {
        "complete": true,
        "categories": [
          {"space_id": "s1", "category_key": "expense", "category_name": "支出", "kind": "business", "fields": ["amount", "note"]}
        ]
      },
      "entry_count": 1,
      "content_fingerprint": "a599f1f4ed7fdf4bc1439e985fa1a36b682086e98f43f416805d1c7ccf0decb8",
      "entries": [
        {
          "id": "e2",
          "space_id": "s1",
          "category_key": "expense",
          "title": "午饭",
          "status": "已核",
          "phase": "done",
          "values": {"amount": 100, "note": "旧版不应覆盖"},
          "created": "2026-12-26T03:34:00Z",
          "updated": "2026-12-26T03:34:00Z",
          "fingerprint": "48d1361d5f20bfc176589accf2194ae042b0eadc7ad3e88608e7a13a37176731",
          "observed_at": "2026-12-26T03:34:00Z"
        }
      ]
    }
    """

    static var olderData: Data { Data(olderJSON.utf8) }

    static let truncatedJSON = """
    {
      "package_version": 1,
      "kind": "personal.readonly-space-package",
      "source_instance": "spaces-mcp/0.8.0/testinst",
      "space": {"id": "s1", "name": "合成账本"},
      "observed_at": "2026-12-26T06:34:00Z",
      "scope": {
        "complete": false,
        "categories": [
          {"space_id": "s1", "category_key": "expense", "category_name": "支出", "kind": "business", "fields": ["amount", "note"]}
        ]
      },
      "entry_count": 2,
      "content_fingerprint": "af3d1d0c0f7a8c0576145d2e6e59a0e04a610fee7a2403beab5152b7bfa90f79",
      "entries": [
        {
          "id": "e2",
          "space_id": "s1",
          "category_key": "expense",
          "title": "午饭",
          "status": "已核",
          "phase": "done",
          "values": {"amount": 999, "note": "不应出现"},
          "created": "2026-12-26T04:34:00Z",
          "updated": "2026-12-26T06:34:00Z",
          "fingerprint": "8b50073d436cb841b491ab5e508b595fc83f6cdf2120bb7828317fa14a3ea30c",
          "observed_at": "2026-12-26T06:34:00Z"
        }
      ]
    }
    """

    static var truncatedData: Data { Data(truncatedJSON.utf8) }

    static let smuggledJSON = """
    {
      "package_version": 1,
      "kind": "personal.readonly-space-package",
      "source_instance": "spaces-mcp/0.8.0/testinst",
      "space": {"id": "s1", "name": "合成账本"},
      "observed_at": "2026-12-26T04:34:00Z",
      "scope": {
        "complete": true,
        "categories": [
          {"space_id": "s1", "category_key": "expense", "category_name": "支出", "kind": "business", "fields": ["amount", "note"]}
        ]
      },
      "entry_count": 2,
      "content_fingerprint": "2593688cc11f209059f0aca561fe26ae5d3aec5aead6e6d08864e7369ebed921",
      "entries": [
        {
          "id": "e2",
          "space_id": "s1",
          "category_key": "expense",
          "title": "午饭",
          "status": "已核",
          "phase": "done",
          "values": {"amount": 286, "note": "周六地铁前午饭", "body": "DO_NOT_LEAK_SMUGGLED"},
          "created": "2026-12-26T04:34:00Z",
          "updated": "2026-12-26T04:34:00Z",
          "fingerprint": "3b6760011008916f21b0726f288d00f0b3b77b66246de62de467cd63f16f3a35",
          "observed_at": "2026-12-26T04:34:00Z"
        },
        {
          "id": "e3",
          "space_id": "s1",
          "category_key": "expense",
          "title": "午饭",
          "status": "已核",
          "phase": "done",
          "values": {"amount": 120, "note": "同标题第二笔"},
          "created": "2026-12-26T04:35:00Z",
          "updated": "2026-12-26T04:35:00Z",
          "fingerprint": "dd5d1d96b37d0983d5e4fc881e97e49254d1bd1219d69bc35a46698197316e40",
          "observed_at": "2026-12-26T04:34:00Z"
        }
      ]
    }
    """

    static var smuggledData: Data { Data(smuggledJSON.utf8) }

    static let conversationJSON = """
    {
      "package_version": 1,
      "kind": "personal.readonly-space-package",
      "source_instance": "spaces-mcp/0.8.0/testinst",
      "space": {"id": "s1", "name": "合成账本"},
      "observed_at": "2026-12-26T04:34:00Z",
      "scope": {
        "complete": true,
        "categories": [
          {"space_id": "s1", "category_key": "chat_log", "category_name": "会话", "kind": "conversation", "fields": ["messages"]}
        ]
      },
      "entry_count": 1,
      "content_fingerprint": "984eb84a630deb81305ddd03bb5f8a1f9a98e5ad989799e1f854a17789207c09",
      "entries": [
        {
          "id": "m1",
          "space_id": "s1",
          "category_key": "chat_log",
          "title": "会话记录",
          "status": "完成",
          "phase": "done",
          "values": {"messages": "模拟对话不应导入"},
          "created": "2026-12-26T04:34:00Z",
          "updated": "2026-12-26T04:34:00Z",
          "fingerprint": "a0f1d7c406fc37e2db229a52705f9277ffc8db680641de3959795314dc19958b",
          "observed_at": "2026-12-26T04:34:00Z"
        }
      ]
    }
    """

    static var conversationData: Data { Data(conversationJSON.utf8) }

    static let travelJSON = """
    {
      "package_version": 1,
      "kind": "personal.readonly-space-package",
      "source_instance": "spaces-mcp/0.8.0/explore",
      "space": {"id": "s7", "name": "合成旅行"},
      "observed_at": "2026-12-26T04:34:00Z",
      "scope": {
        "complete": true,
        "categories": [
          {"space_id": "s7", "category_key": "trip", "category_name": "行程", "kind": "business", "fields": ["destination", "days", "confirmed"]},
          {"space_id": "s7", "category_key": "hotel", "category_name": "酒店", "kind": "business", "fields": ["name", "cancel_window_hours"]}
        ]
      },
      "entry_count": 3,
      "content_fingerprint": "752cda4704f119b7d34d7ebbf1c6b49df2896f46ca3117319cd27fcd51b88740",
      "entries": [
        {
          "id": "t1",
          "space_id": "s7",
          "category_key": "trip",
          "title": "京都行程 🏯",
          "status": "进行中",
          "phase": "doing",
          "values": {"destination": "京都 🏯", "days": 4, "confirmed": true},
          "created": "2026-12-26T01:00:00Z",
          "updated": "2026-12-26T04:00:00Z",
          "fingerprint": "8725c840f86cfb92f1764ee79fb89b4c5fd0af4b8e0d46bbdaaa457afb0cc99b",
          "observed_at": "2026-12-26T04:34:00Z"
        },
        {
          "id": "t2",
          "space_id": "s7",
          "category_key": "trip",
          "title": "大阪行程",
          "status": "计划",
          "phase": "todo",
          "values": {"destination": "大阪", "days": 2, "confirmed": false},
          "created": "2026-12-26T01:05:00Z",
          "updated": "2026-12-26T04:00:00Z",
          "fingerprint": "65c226650b29ea66419c7a0e85e40c94f1b237a1c384f2510187a98693c1c1fa",
          "observed_at": "2026-12-26T04:34:00Z"
        },
        {
          "id": "h1",
          "space_id": "s7",
          "category_key": "hotel",
          "title": "站前酒店",
          "status": "已订",
          "phase": "done",
          "values": {"name": "站前酒店 \\"A\\"", "cancel_window_hours": 24},
          "created": "2026-12-26T01:10:00Z",
          "updated": "2026-12-26T04:00:00Z",
          "fingerprint": "00301d3ca0dc13759b2447f1cbb5c55a5a7ef674c06d352e0175d927ca529936",
          "observed_at": "2026-12-26T04:34:00Z"
        }
      ]
    }
    """

    static var travelData: Data { Data(travelJSON.utf8) }

    static let mealJSON = """
    {
      "package_version": 1,
      "kind": "personal.readonly-space-package",
      "source_instance": "spaces-mcp/0.8.0/explore",
      "space": {"id": "s8", "name": "合成健康"},
      "observed_at": "2026-12-26T04:34:00Z",
      "scope": {
        "complete": true,
        "categories": [
          {"space_id": "s8", "category_key": "meal_drink", "category_name": "饮食", "kind": "business", "fields": ["caffeine_mg", "record_date"]}
        ]
      },
      "entry_count": 2,
      "content_fingerprint": "20bbd9001a8839c38bd0d66cb7d216804a50717669647cd6be268632708bf0b5",
      "entries": [
        {
          "id": "m1",
          "space_id": "s8",
          "category_key": "meal_drink",
          "title": "冰美式",
          "status": "已确认",
          "phase": "done",
          "values": {"caffeine_mg": 120, "record_date": "2026-12-26"},
          "created": "2026-12-26T02:00:00Z",
          "updated": "2026-12-26T02:00:00Z",
          "fingerprint": "a49fd964928509e4e3e82aa96bba3cccfd76840876e30abd201b501673e45018",
          "observed_at": "2026-12-26T04:34:00Z"
        },
        {
          "id": "m2",
          "space_id": "s8",
          "category_key": "meal_drink",
          "title": "拿铁",
          "status": "已确认",
          "phase": "done",
          "values": {"caffeine_mg": 80, "record_date": "2026-12-26"},
          "created": "2026-12-26T03:00:00Z",
          "updated": "2026-12-26T03:00:00Z",
          "fingerprint": "7078b7308b5bf78edcfd3a19294f81c2f2ea3db534dbe6d347587ea5fab251a9",
          "observed_at": "2026-12-26T04:34:00Z"
        }
      ]
    }
    """

    static var mealData: Data { Data(mealJSON.utf8) }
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
        let sourceId = "spaces-mcp/0.8.0/testinst|s1"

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
        let sourceId = "spaces-mcp/0.8.0/testinst|s1"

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
            XCTAssertEqual(partial, PartialSourceIdentity(sourceInstance: "spaces-mcp/0.8.0/testinst", spaceId: "s1"))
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
            of: "\"category_key\": \"expense\",\n",
            with: "\"category_key\": \"secret\",\n"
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
        let sourceId = "spaces-mcp/0.8.0/testinst|s1"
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

    private func sqliteScalarInt(atPath path: String, sql: String) throws -> Int {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil), SQLITE_OK)
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(db, sql, -1, &stmt, nil), SQLITE_OK)
        defer { sqlite3_finalize(stmt) }
        XCTAssertEqual(sqlite3_step(stmt), SQLITE_ROW)
        return Int(sqlite3_column_int64(stmt, 0))
    }

    // Free exploration with a different synthetic dataset: multiple categories per package,
    // emoji/quotes/booleans/numbers, two sources, revoke only one source, verify storage boundary.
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
                       .imported(sourceId: "spaces-mcp/0.8.0/explore|s7", entryCount: 3, replacedExisting: false))
        XCTAssertEqual(importPackage(vm, SpacePackageFixtures.mealData),
                       .imported(sourceId: "spaces-mcp/0.8.0/explore|s8", entryCount: 2, replacedExisting: false))
        XCTAssertEqual(vm.sources.count, 2)

        let travelEntries = try store.fetchEntries(sourceId: "spaces-mcp/0.8.0/explore|s7")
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
        vm.revokeSource(id: "spaces-mcp/0.8.0/explore|s7")
        XCTAssertEqual(vm.sources.map(\.id), ["spaces-mcp/0.8.0/explore|s8"])
        vm.searchQuery = "京都"
        XCTAssertEqual(vm.searchHits.filter(\.isSourceEntry).count, 0)
        XCTAssertEqual(vm.searchHits.filter { !$0.isSourceEntry }.count, 1)
        XCTAssertEqual(vm.searchHits.first?.title, "京都行程 🏯")

        // Storage boundary: source/entry/search-cache rows for revoked source are gone;
        // local capture rows remain; remaining source rows intact.
        XCTAssertEqual(try sqliteScalarInt(atPath: storeURL.path, sql: "SELECT COUNT(*) FROM space_sources WHERE id LIKE '%|s7' AND source_instance = 'spaces-mcp/0.8.0/explore'"), 0)
        XCTAssertEqual(try sqliteScalarInt(atPath: storeURL.path, sql: "SELECT COUNT(*) FROM space_sources"), 1)
        XCTAssertEqual(try sqliteScalarInt(atPath: storeURL.path, sql: "SELECT COUNT(*) FROM space_entries WHERE source_id = 'spaces-mcp/0.8.0/explore|s7'"), 0)
        XCTAssertEqual(try sqliteScalarInt(atPath: storeURL.path, sql: "SELECT COUNT(*) FROM space_search_index WHERE source_id = 'spaces-mcp/0.8.0/explore|s7'"), 0)
        XCTAssertEqual(try sqliteScalarInt(atPath: storeURL.path, sql: "SELECT COUNT(*) FROM space_entries WHERE title LIKE '%京都%'"), 0)
        XCTAssertEqual(try sqliteScalarInt(atPath: storeURL.path, sql: "SELECT COUNT(*) FROM space_search_index WHERE haystack LIKE '%京都%'"), 0)
        XCTAssertEqual(try sqliteScalarInt(atPath: storeURL.path, sql: "SELECT COUNT(*) FROM captures"), 2)
        XCTAssertEqual(try sqliteScalarInt(atPath: storeURL.path, sql: "SELECT COUNT(*) FROM space_entries"), 2)

        // Cold restart
        let restartedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let restartedVM = SpacesViewModel(store: restartedStore, clock: clock)
        XCTAssertTrue(restartedVM.loadSources())
        XCTAssertEqual(restartedVM.sources.map(\.id), ["spaces-mcp/0.8.0/explore|s8"])
        let localRestored = try restartedStore.fetchEntries()
        XCTAssertEqual(localRestored.count, 2)
        XCTAssertTrue(localRestored.contains { $0.id == localNote.entry.id && $0.rawText == "京都行程 🏯" })
        XCTAssertTrue(localRestored.contains { $0.rawText == "另一条本机原文" })
        restartedVM.searchQuery = "京都"
        XCTAssertEqual(restartedVM.searchHits.filter(\.isSourceEntry).count, 0)
        XCTAssertEqual(restartedVM.searchHits.filter { !$0.isSourceEntry }.count, 1)
    }
}
