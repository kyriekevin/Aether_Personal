import XCTest
import SQLite3
import PersonalCore

private struct PlacesTestFixedClock: TimelineClock {
    let date: Date
    let timeZone: TimeZone

    func now() -> Date { date }
    func currentTimeZone() -> TimeZone { timeZone }
}

private final class CountingPlaceStore: PlaceStore, @unchecked Sendable {
    private let underlying: any PlaceStore
    private let lock = NSLock()
    private(set) var filterCalls: Int = 0

    init(underlying: any PlaceStore) {
        self.underlying = underlying
    }

    func resetCounts() {
        lock.lock()
        filterCalls = 0
        lock.unlock()
    }

    func createPlace(name: String, city: String, source: PlaceSourceSnapshot) throws -> Place {
        try underlying.createPlace(name: name, city: city, source: source)
    }

    func updatePlaceDetails(id: UUID, name: String, city: String) throws -> Place {
        try underlying.updatePlaceDetails(id: id, name: name, city: city)
    }

    func confirmPlaceVisited(id: UUID, visitedDay: EventCalendarDay?) throws -> Place {
        try underlying.confirmPlaceVisited(id: id, visitedDay: visitedDay)
    }

    func undoPlaceVisit(id: UUID) throws -> Place {
        try underlying.undoPlaceVisit(id: id)
    }

    func cancelPlacePlan(id: UUID) throws -> Place {
        try underlying.cancelPlacePlan(id: id)
    }

    func restorePlaceToWantToGo(id: UUID) throws -> Place {
        try underlying.restorePlaceToWantToGo(id: id)
    }

    func setPlaceLinkUnavailable(id: UUID, unavailable: Bool) throws -> Place {
        try underlying.setPlaceLinkUnavailable(id: id, unavailable: unavailable)
    }

    func fetchPlaces() throws -> [Place] {
        try underlying.fetchPlaces()
    }

    func filterPlaces(city: String?, status: PlaceFilterStatus, year: Int?, query: String) throws -> [Place] {
        lock.lock()
        filterCalls += 1
        lock.unlock()
        return try underlying.filterPlaces(city: city, status: status, year: year, query: query)
    }
}

final class PlacesTests: XCTestCase {
    private var tempDir: URL!
    private var storeURL: URL!
    private var shanghaiTZ: TimeZone!
    private var baseDate: Date!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("personal-pa14-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        storeURL = tempDir.appendingPathComponent("personal.sqlite")
        shanghaiTZ = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        var comps = DateComponents()
        comps.calendar = Calendar(identifier: .gregorian)
        comps.timeZone = shanghaiTZ
        comps.year = 2026
        comps.month = 12
        comps.day = 26
        comps.hour = 12
        comps.minute = 34
        baseDate = try XCTUnwrap(comps.date)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    private func makeStore(
        date: Date? = nil,
        faultInjector: WriteFaultInjector = WriteFaultInjector()
    ) throws -> SQLiteTimelineStore {
        let clock = PlacesTestFixedClock(date: date ?? baseDate, timeZone: shanghaiTZ)
        return try SQLiteTimelineStore(storageURL: storeURL, clock: clock, faultInjector: faultInjector)
    }

    @MainActor
    private func makeViewModel(store: any PlaceStore, date: Date? = nil) -> PlacesViewModel {
        let clock = PlacesTestFixedClock(date: date ?? baseDate, timeZone: shanghaiTZ)
        let vm = PlacesViewModel(store: store, clock: clock)
        XCTAssertTrue(vm.loadPlaces())
        return vm
    }

    private func importLink(
        into store: SQLiteTimelineStore,
        requestId: String,
        url: String,
        excerpt: String,
        source: String
    ) throws -> SavedLink {
        let handoff = SharedLinkHandoff(
            requestId: requestId,
            url: url,
            excerpt: excerpt,
            source: source,
            mode: .new,
            createdAt: baseDate
        )
        return try store.importSharedLink(handoff).link
    }

    // Slice 0 (RED -> GREEN): a canceled plan must NEVER be counted as a visit.
    @MainActor
    func testSlice0_CanceledPlanMustNotBeCountedAsVisit() throws {
        let store = try makeStore()
        let link = try importLink(
            into: store,
            requestId: "14000000-0000-4000-8000-000000000001",
            url: "https://example.local/tokyo/blue-bottle",
            excerpt: "清澄白河一号店：原计划周五上午去",
            source: "旅行笔记"
        )
        let vm = makeViewModel(store: store)

        let created = try XCTUnwrap(vm.createPlace(name: "蓝瓶咖啡", city: "东京", from: link))
        let canceled = try XCTUnwrap(vm.cancelPlan(id: created.id))

        XCTAssertEqual(canceled.status, .canceled)
        XCTAssertNil(canceled.firstVisitedDay, "取消计划不得生成首次到访日期")
        XCTAssertEqual(vm.visitStats.totalVisitedCount, 0, "取消计划不应被计入到访统计")
        XCTAssertTrue(vm.visitStats.byCity.isEmpty, "取消计划不应出现在按城市到访统计中")
        XCTAssertTrue(vm.visitStats.byYear.isEmpty, "取消计划不应出现在按年份到访统计中")
    }

    // AC1: same place name in two different cities stays two distinct rows with distinct UUIDs,
    // never merged by name; filtering by each city returns 1.
    @MainActor
    func testAC1_SameNameInTwoCitiesNeverMergedAndCityFilterReturnsOneEach() throws {
        let store = try makeStore()
        let shanghaiLink = try importLink(
            into: store,
            requestId: "14000000-0000-4000-8000-000000000011",
            url: "https://example.local/shanghai/blue-bottle?branch=yutong",
            excerpt: "上海裕通店：手冲很稳，靠窗光线好",
            source: "上海咖啡指南"
        )
        let tokyoLink = try importLink(
            into: store,
            requestId: "14000000-0000-4000-8000-000000000012",
            url: "https://example.local/tokyo/blue-bottle?branch=kiyosumi",
            excerpt: "东京清澄白河一号店：挑高空间很安静",
            source: "东京咖啡笔记"
        )
        let vm = makeViewModel(store: store)

        let shanghaiPlace = try XCTUnwrap(vm.createPlace(name: "蓝瓶咖啡", city: "上海", from: shanghaiLink))
        let tokyoPlace = try XCTUnwrap(vm.createPlace(name: "蓝瓶咖啡", city: "东京", from: tokyoLink))

        XCTAssertNotEqual(shanghaiPlace.id, tokyoPlace.id, "同名两城必须保持各自独立 ID")
        XCTAssertEqual(vm.places.count, 2)
        XCTAssertEqual(vm.availableCities, ["上海", "东京"])

        // Filter by 上海 -> 1 place
        vm.selectedCity = "上海"
        XCTAssertEqual(vm.filteredPlaces.count, 1)
        XCTAssertEqual(vm.filteredPlaces.first?.id, shanghaiPlace.id)
        XCTAssertEqual(vm.filteredPlaces.first?.sourceUrl, shanghaiLink.url)

        // Filter by 东京 -> 1 place
        vm.selectedCity = "东京"
        XCTAssertEqual(vm.filteredPlaces.count, 1)
        XCTAssertEqual(vm.filteredPlaces.first?.id, tokyoPlace.id)
        XCTAssertEqual(vm.filteredPlaces.first?.sourceUrl, tokyoLink.url)

        // Search by shared title returns both without merging identity
        vm.selectedCity = nil
        vm.searchText = "蓝瓶咖啡"
        XCTAssertEqual(vm.filteredPlaces.count, 2)
        XCTAssertEqual(Set(vm.filteredPlaces.map(\.id)), Set([shanghaiPlace.id, tokyoPlace.id]))
    }

    // AC2: cancel plan -> visited 0, explicit confirm -> visited 1, undo -> visited 0;
    // canceling a plan does NOT touch the linked SavedLink, and deleting a SavedLink does NOT
    // delete the Place or lose its user excerpt snapshot.
    @MainActor
    func testAC2_CancelConfirmUndoAndIndependenceFromSavedLinkDeletion() throws {
        let store = try makeStore()
        let link = try importLink(
            into: store,
            requestId: "14000000-0000-4000-8000-000000000021",
            url: "https://example.local/shanghai/blue-bottle?id=21",
            excerpt: "老洋房二楼靠窗座位，适合午后看书",
            source: "咖啡清单"
        )
        let vm = makeViewModel(store: store)
        let linksVM = SavedLinksViewModel(store: store, queue: nil)
        XCTAssertTrue(linksVM.loadLinks())

        let created = try XCTUnwrap(vm.createPlace(name: "蓝瓶咖啡", city: "上海", from: link))
        XCTAssertEqual(created.status, .wantToGo)
        XCTAssertNil(created.firstVisitedDay)
        XCTAssertEqual(vm.visitStats.totalVisitedCount, 0)

        // Cancel plan -> visited stays 0, SavedLink still exists untouched
        let canceled = try XCTUnwrap(vm.cancelPlan(id: created.id))
        XCTAssertEqual(canceled.status, .canceled)
        XCTAssertNil(canceled.firstVisitedDay)
        XCTAssertEqual(vm.visitStats.totalVisitedCount, 0)
        let savedLinkAfterCancel = try XCTUnwrap(store.fetchSavedLink(id: link.id))
        XCTAssertEqual(savedLinkAfterCancel.url, link.url)
        XCTAssertEqual(savedLinkAfterCancel.excerptSummaryText, "老洋房二楼靠窗座位，适合午后看书")

        // Explicit confirm visited -> visited = 1, records today from fixed clock
        let visited = try XCTUnwrap(vm.confirmVisited(id: created.id))
        XCTAssertEqual(visited.status, .visited)
        XCTAssertEqual(visited.firstVisitedDay, EventCalendarDay(year: 2026, month: 12, day: 26))
        XCTAssertEqual(vm.visitStats.totalVisitedCount, 1)

        // Undo visit -> back to wantToGo, visited = 0, firstVisitedDay cleared
        let undone = try XCTUnwrap(vm.undoVisit(id: created.id))
        XCTAssertEqual(undone.status, .wantToGo)
        XCTAssertNil(undone.firstVisitedDay)
        XCTAssertEqual(vm.visitStats.totalVisitedCount, 0)

        // Deleting SavedLink via SavedLinksViewModel does NOT delete the Place or lose its excerpt / URL snapshot
        XCTAssertTrue(linksVM.deleteLink(id: link.id))
        XCTAssertNil(try store.fetchSavedLink(id: link.id))
        XCTAssertTrue(vm.loadPlaces())
        let surviving = try XCTUnwrap(vm.place(id: created.id))
        XCTAssertEqual(surviving.name, "蓝瓶咖啡")
        XCTAssertEqual(surviving.city, "上海")
        XCTAssertEqual(surviving.sourceExcerpt, "老洋房二楼靠窗座位，适合午后看书")
        XCTAssertEqual(surviving.sourceUrl, "https://example.local/shanghai/blue-bottle?id=21")
        XCTAssertTrue(surviving.linkMarkedUnavailable, "原收藏删除后应标记来源不可用但保留摘录与原链接")
    }

    // AC3: Broken/unreachable original link still shows user excerpt and original URL offline;
    // URL-only link without excerpt shows explicit missing-excerpt marker and never invents content.
    @MainActor
    func testAC3_BrokenLinkPreservesOfflineUserExcerptAndNeverInventsSummary() throws {
        let store = try makeStore()
        let brokenLink = try importLink(
            into: store,
            requestId: "14000000-0000-4000-8000-000000000031",
            url: "https://unreachable.invalid/404-guide?ref=dead#menu",
            excerpt: "用户手选摘录：门面很小但抹茶拿铁很香，周二休息",
            source: "旧博客"
        )
        let urlOnlyLink = try importLink(
            into: store,
            requestId: "14000000-0000-4000-8000-000000000032",
            url: "https://unreachable.invalid/no-excerpt-page",
            excerpt: "",
            source: "仅链接页"
        )
        let vm = makeViewModel(store: store)

        let brokenPlace = try XCTUnwrap(
            vm.createPlace(name: "巷口抹茶店", city: "京都", from: brokenLink, linkMarkedUnavailable: true)
        )
        XCTAssertTrue(brokenPlace.linkMarkedUnavailable)
        XCTAssertEqual(brokenPlace.sourceExcerpt, "用户手选摘录：门面很小但抹茶拿铁很香，周二休息")
        XCTAssertEqual(brokenPlace.sourceUrl, "https://unreachable.invalid/404-guide?ref=dead#menu")

        // Cold restart still preserves excerpt & URL completely offline
        let restartedStore = try makeStore()
        let restartedVM = makeViewModel(store: restartedStore)
        let readBack = try XCTUnwrap(restartedVM.place(id: brokenPlace.id))
        XCTAssertTrue(readBack.linkMarkedUnavailable)
        XCTAssertEqual(readBack.sourceExcerptDisplayText, "用户手选摘录：门面很小但抹茶拿铁很香，周二休息")
        XCTAssertEqual(readBack.sourceUrl, "https://unreachable.invalid/404-guide?ref=dead#menu")

        let urlOnlyPlace = try XCTUnwrap(restartedVM.createPlace(name: "无摘录小店", city: "大阪", from: urlOnlyLink))
        XCTAssertFalse(urlOnlyPlace.hasSourceExcerpt)
        XCTAssertEqual(urlOnlyPlace.sourceExcerptDisplayText, "未提供摘录")
    }

    // AC6: Confirming visit records firstVisitedDay and updates city/year stats deterministically;
    // custom user-filled past year date updates that year's stats; canceled plan excluded;
    // year filter slices by visited year; undoing visit rolls back total, city, and year stats cleanly.
    @MainActor
    func testAC6_FirstVisitedDayAndCityYearStatsUpdateAndRollback() throws {
        let store = try makeStore()
        let vm = makeViewModel(store: store)

        let sh1 = try XCTUnwrap(vm.createPlace(
            name: "蓝瓶咖啡",
            city: "上海",
            source: PlaceSourceSnapshot(title: "笔记", url: "https://example.local/sh1", excerpt: "裕通店")
        ))
        let sh2 = try XCTUnwrap(vm.createPlace(
            name: "武康大楼",
            city: "上海",
            source: PlaceSourceSnapshot(title: "笔记", url: "https://example.local/sh2", excerpt: "傍晚逆光好看")
        ))
        let tokyo = try XCTUnwrap(vm.createPlace(
            name: "蓝瓶咖啡",
            city: "东京",
            source: PlaceSourceSnapshot(title: "笔记", url: "https://example.local/tyo1", excerpt: "清澄白河")
        ))
        let canceledOsaka = try XCTUnwrap(vm.createPlace(
            name: "黑门市场",
            city: "大阪",
            source: PlaceSourceSnapshot(title: "笔记", url: "https://example.local/osa1", excerpt: "行程变动取消")
        ))

        // Cancel Osaka -> must stay excluded from all stats
        _ = try XCTUnwrap(vm.cancelPlan(id: canceledOsaka.id))
        XCTAssertEqual(vm.visitStats, .empty)
        XCTAssertTrue(vm.availableYears.isEmpty)

        // Confirm Shanghai #1 with explicit today date (2026-12-26)
        let vSh1 = try XCTUnwrap(vm.confirmVisited(id: sh1.id, visitedDay: EventCalendarDay(year: 2026, month: 12, day: 26)))
        XCTAssertEqual(vSh1.firstVisitedDay, EventCalendarDay(year: 2026, month: 12, day: 26))
        XCTAssertEqual(vm.visitStats.totalVisitedCount, 1)
        XCTAssertEqual(vm.visitStats.byCity, [PlaceCityVisitCount(city: "上海", count: 1)])
        XCTAssertEqual(vm.visitStats.byYear, [PlaceYearVisitCount(year: 2026, count: 1)])

        // Confirm Shanghai #2 in 2026 & Tokyo in custom user-filled past year 2025
        _ = try XCTUnwrap(vm.confirmVisited(id: sh2.id, visitedDay: EventCalendarDay(year: 2026, month: 5, day: 1)))
        let vTokyo = try XCTUnwrap(vm.confirmVisited(id: tokyo.id, visitedDay: EventCalendarDay(year: 2025, month: 4, day: 12)))
        XCTAssertEqual(vTokyo.firstVisitedDay, EventCalendarDay(year: 2025, month: 4, day: 12))

        XCTAssertEqual(vm.visitStats.totalVisitedCount, 3)
        XCTAssertEqual(vm.availableYears, [2026, 2025])
        XCTAssertEqual(vm.visitStats.byCity, [
            PlaceCityVisitCount(city: "上海", count: 2),
            PlaceCityVisitCount(city: "东京", count: 1)
        ])
        XCTAssertEqual(vm.visitStats.byYear, [
            PlaceYearVisitCount(year: 2026, count: 2),
            PlaceYearVisitCount(year: 2025, count: 1)
        ])
        XCTAssertEqual(vm.visitStats.byCityAndYear, [
            PlaceCityYearVisitCount(city: "上海", year: 2026, count: 2),
            PlaceCityYearVisitCount(city: "东京", year: 2025, count: 1)
        ])

        // Year filter slices accurately to visited places of that year
        vm.selectedYear = 2025
        XCTAssertEqual(vm.filteredPlaces.map(\.id), [tokyo.id])
        vm.selectedYear = 2026
        XCTAssertEqual(Set(vm.filteredPlaces.map(\.id)), Set([sh1.id, sh2.id]))
        vm.selectedYear = nil
        XCTAssertEqual(vm.filteredPlaces.count, 4)

        // Undo Tokyo visit -> 2025 and 东京 drop out completely
        _ = try XCTUnwrap(vm.undoVisit(id: tokyo.id))
        XCTAssertEqual(vm.visitStats.totalVisitedCount, 2)
        XCTAssertEqual(vm.visitStats.byCity, [PlaceCityVisitCount(city: "上海", count: 2)])
        XCTAssertEqual(vm.visitStats.byYear, [PlaceYearVisitCount(year: 2026, count: 2)])

        // Undo both Shanghai visits -> everything rolls back cleanly to zero
        _ = try XCTUnwrap(vm.undoVisit(id: sh1.id))
        _ = try XCTUnwrap(vm.undoVisit(id: sh2.id))
        XCTAssertEqual(vm.visitStats, .empty)
        XCTAssertTrue(vm.availableYears.isEmpty)
    }

    // Single-query filter guard: applyFilter, resetFilters, and reload each execute filterPlaces ONCE.
    @MainActor
    func testSingleQueryPerLogicalFilterUpdate() throws {
        let sqlStore = try makeStore()
        let spy = CountingPlaceStore(underlying: sqlStore)
        let vm = makeViewModel(store: spy)
        _ = try XCTUnwrap(vm.createPlace(name: "蓝瓶咖啡", city: "上海"))
        let tokyo = try XCTUnwrap(vm.createPlace(name: "蓝瓶咖啡", city: "东京"))
        _ = try XCTUnwrap(vm.confirmVisited(id: tokyo.id, visitedDay: EventCalendarDay(year: 2026, month: 6, day: 1)))

        spy.resetCounts()
        XCTAssertTrue(vm.applyFilter(city: "东京", status: .visited, year: .some(2026), query: "蓝瓶"))
        XCTAssertEqual(spy.filterCalls, 1, "applyFilter 必须只触发一次 SQLite 查询")
        XCTAssertEqual(vm.filteredPlaces.map(\.id), [tokyo.id])

        spy.resetCounts()
        XCTAssertTrue(vm.resetFilters())
        XCTAssertEqual(spy.filterCalls, 1, "resetFilters 必须只触发一次 SQLite 查询")
        XCTAssertEqual(vm.filteredPlaces.count, 2)

        // Reloading when selected city/year disappears must also run filterPlaces only once
        _ = vm.applyFilter(city: "东京", year: .some(2026))
        _ = try sqlStore.undoPlaceVisit(id: tokyo.id)
        spy.resetCounts()
        XCTAssertTrue(vm.loadPlaces())
        XCTAssertEqual(spy.filterCalls, 1, "reload 清除失效筛选条件时不得重复查询")
        XCTAssertNil(vm.selectedYear)
    }

    // Free-exploration counterexample: 3 cities across 2 years, edit city & name, status filters,
    // search by excerpt, and full cold-restart readback.
    @MainActor
    func testFreeExploration_ThreeCitiesTwoYearsEditCityAndColdRestart() throws {
        let store = try makeStore()
        let vm = makeViewModel(store: store)

        let p1 = try XCTUnwrap(vm.createPlace(
            name: "茑屋书店",
            city: "上海",
            source: PlaceSourceSnapshot(title: "设计杂志", url: "https://example.local/tsutaya-sh", excerpt: "上生新所泳池旁老建筑")
        ))
        let p2 = try XCTUnwrap(vm.createPlace(
            name: "茑屋书店",
            city: "东京",
            source: PlaceSourceSnapshot(title: "建筑周刊", url: "https://example.local/tsutaya-tyo", excerpt: "代官山三栋连廊")
        ))
        let p3 = try XCTUnwrap(vm.createPlace(
            name: "南禅寺",
            city: "京都",
            source: PlaceSourceSnapshot(title: "关西徒步", url: "https://example.local/nanzenji", excerpt: "红砖水路阁")
        ))

        _ = try XCTUnwrap(vm.confirmVisited(id: p1.id, visitedDay: EventCalendarDay(year: 2025, month: 11, day: 2)))
        _ = try XCTUnwrap(vm.confirmVisited(id: p2.id, visitedDay: EventCalendarDay(year: 2026, month: 3, day: 18)))
        _ = try XCTUnwrap(vm.cancelPlan(id: p3.id))

        // Edit p1's city from 上海 -> 杭州 and refine name -> city stats must move cleanly
        let edited = try XCTUnwrap(vm.updatePlaceDetails(id: p1.id, name: "天目里茑屋书店", city: "杭州"))
        XCTAssertEqual(edited.city, "杭州")
        XCTAssertEqual(edited.name, "天目里茑屋书店")
        XCTAssertEqual(edited.status, .visited)
        XCTAssertEqual(edited.firstVisitedDay, EventCalendarDay(year: 2025, month: 11, day: 2))

        XCTAssertEqual(vm.visitStats.totalVisitedCount, 2)
        XCTAssertEqual(vm.visitStats.byCity, [
            PlaceCityVisitCount(city: "东京", count: 1),
            PlaceCityVisitCount(city: "杭州", count: 1)
        ])
        XCTAssertEqual(vm.visitStats.byYear, [
            PlaceYearVisitCount(year: 2026, count: 1),
            PlaceYearVisitCount(year: 2025, count: 1)
        ])

        // Filter by canceled status -> only 南禅寺
        vm.selectedStatus = .canceled
        XCTAssertEqual(vm.filteredPlaces.map(\.id), [p3.id])

        // Search by excerpt across all statuses
        vm.selectedStatus = .all
        vm.searchText = "水路阁"
        XCTAssertEqual(vm.filteredPlaces.map(\.id), [p3.id])

        // Cold restart: reopen SQLite archive from disk
        let coldStore = try makeStore()
        let coldVM = makeViewModel(store: coldStore)
        XCTAssertEqual(coldVM.places.count, 3)
        XCTAssertEqual(coldVM.visitStats.totalVisitedCount, 2)
        XCTAssertEqual(coldVM.visitStats.byCity, [
            PlaceCityVisitCount(city: "东京", count: 1),
            PlaceCityVisitCount(city: "杭州", count: 1)
        ])
        XCTAssertEqual(coldVM.place(id: p1.id)?.name, "天目里茑屋书店")
        XCTAssertEqual(coldVM.place(id: p3.id)?.status, .canceled)
    }

    // Validation & injected disk write failure recovery
    @MainActor
    func testValidationAndWriteFaultRollback() throws {
        let store = try makeStore()
        XCTAssertThrowsError(try store.createPlace(
            name: "   ",
            city: "上海",
            source: .empty
        )) { error in
            XCTAssertEqual(error as? TimelineStoreError, .invalidPlace("请填写地点名称"))
        }

        XCTAssertThrowsError(try store.createPlace(
            name: "蓝瓶咖啡",
            city: "",
            source: .empty
        )) { error in
            XCTAssertEqual(error as? TimelineStoreError, .invalidPlace("请填写所在城市"))
        }

        let faultyStore = try makeStore(faultInjector: WriteFaultInjector(remainingFailures: 1))
        XCTAssertThrowsError(try faultyStore.createPlace(
            name: "故障测试点",
            city: "上海",
            source: .empty
        ))
        XCTAssertTrue(try faultyStore.fetchPlaces().isEmpty, "写入失败必须回滚，不得留下半成品记录")

        // Next write succeeds cleanly
        let recovered = try faultyStore.createPlace(
            name: "恢复成功点",
            city: "上海",
            source: .empty
        )
        XCTAssertEqual(try faultyStore.fetchPlaces().map(\.id), [recovered.id])
    }

    // Legacy archive migration: opening a pre-PA-14 SQLite archive preserves prior captures/events
    // and adds the places table cleanly.
    func testLegacyArchiveMigrationAddsPlacesTableWithoutAlteringExistingEntries() throws {
        let legacyURL = tempDir.appendingPathComponent("legacy-pa04.sqlite")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(legacyURL.path, &db), SQLITE_OK)
        let ddl = legacyDiskSchemaSQL(
            nullableOccurredAt: true,
            includesSpaceTables: true,
            includesVersionHistory: true
        )
        XCTAssertEqual(sqlite3_exec(db, ddl, nil, nil, nil), SQLITE_OK)
        let captureId = UUID().uuidString
        let eventId = UUID().uuidString
        let versionId = UUID().uuidString
        let receiptId = UUID().uuidString
        let nowMs = Int64((baseDate.timeIntervalSince1970 * 1000.0).rounded())
        let seedSQL = """
            INSERT INTO captures (id, request_id, raw_text, occurred_at_ms, original_tz_id, original_utc_offset_s, received_at_ms)
            VALUES ('\(captureId)', 'legacy-req-1', '旧档案里的一条记录', \(nowMs), 'Asia/Shanghai', 28800, \(nowMs));
            INSERT INTO events (id, capture_id, summary, occurred_at_ms, original_tz_id, original_utc_offset_s, received_at_ms, seq, current_version)
            VALUES ('\(eventId)', '\(captureId)', '旧档案里的一条记录', \(nowMs), 'Asia/Shanghai', 28800, \(nowMs), 1, 1);
            INSERT INTO event_versions (id, event_id, version_number, occurred_at_ms, original_tz_id, original_utc_offset_s, date_precision, occurred_day, created_at_ms)
            VALUES ('\(versionId)', '\(eventId)', 1, \(nowMs), 'Asia/Shanghai', 28800, 'instant', NULL, \(nowMs));
            INSERT INTO receipts (id, capture_id, event_id, request_id, status, saved_at_ms)
            VALUES ('\(receiptId)', '\(captureId)', '\(eventId)', 'legacy-req-1', 'saved_locally', \(nowMs));
            """
        XCTAssertEqual(sqlite3_exec(db, seedSQL, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)

        let migratedStore = try SQLiteTimelineStore(
            storageURL: legacyURL,
            clock: PlacesTestFixedClock(date: baseDate, timeZone: shanghaiTZ)
        )
        let existingEntries = try migratedStore.fetchEntries()
        XCTAssertEqual(existingEntries.count, 1)
        XCTAssertEqual(existingEntries.first?.rawText, "旧档案里的一条记录")
        XCTAssertTrue(try migratedStore.fetchPlaces().isEmpty)

        let newPlace = try migratedStore.createPlace(
            name: "蓝瓶咖啡",
            city: "上海",
            source: PlaceSourceSnapshot(
                title: "迁移验证",
                url: "https://example.local/migrated",
                excerpt: "迁移后新建地点"
            )
        )
        XCTAssertEqual(try migratedStore.fetchPlaces().map(\.id), [newPlace.id])
        XCTAssertEqual(try migratedStore.fetchEntries().count, 1)
    }
}
