import XCTest
import SQLite3
import UIKit
import PersonalCore

private struct ReviewFixedClock: TimelineClock {
    let date: Date
    let timeZone: TimeZone

    func now() -> Date { date }
    func currentTimeZone() -> TimeZone { timeZone }
}

private func reviewDate(
    _ year: Int,
    _ month: Int,
    _ day: Int,
    _ hour: Int,
    _ minute: Int,
    timeZone: TimeZone
) throws -> Date {
    var components = DateComponents()
    components.calendar = Calendar(identifier: .gregorian)
    components.timeZone = timeZone
    components.year = year
    components.month = month
    components.day = day
    components.hour = hour
    components.minute = minute
    return try XCTUnwrap(components.date)
}

/// Synthetic photo-library boundary double. Read-only: it exposes no delete/modify/upload API and
/// records every photo read so tests can assert zero reads when unauthorized.
private final class FakePhotoLibrary: PhotoLibraryProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var state: PhotoAuthorizationState
    private var nextRequestState: PhotoAuthorizationState?
    private var storedFetchCount = 0
    private var storedThumbnailRequests: [(String, Int)] = []
    let assets: [PhotoAssetCandidate]
    private let thumbnails: [String: Data]
    private let nilAllThumbnails: Bool

    init(
        state: PhotoAuthorizationState,
        assets: [PhotoAssetCandidate],
        thumbnails: [String: Data] = [:],
        nilAllThumbnails: Bool = false
    ) {
        self.state = state
        self.assets = assets
        self.thumbnails = thumbnails
        self.nilAllThumbnails = nilAllThumbnails
    }

    var fetchCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return storedFetchCount
    }

    var thumbnailRequests: [(String, Int)] {
        lock.lock()
        defer { lock.unlock() }
        return storedThumbnailRequests
    }

    func setState(_ newState: PhotoAuthorizationState) {
        lock.lock()
        state = newState
        lock.unlock()
    }

    func setNextRequestState(_ result: PhotoAuthorizationState) {
        lock.lock()
        nextRequestState = result
        lock.unlock()
    }

    private func withLock<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    func authorizationState() -> PhotoAuthorizationState {
        withLock { state }
    }

    func requestAuthorization() async -> PhotoAuthorizationState {
        withLock {
            if let nextRequestState {
                self.nextRequestState = nil
                state = nextRequestState
                return nextRequestState
            }
            if state == .notDetermined {
                state = .authorized
            }
            return state
        }
    }

    func fetchPhotoCandidates() async throws -> [PhotoAssetCandidate] {
        withLock { storedFetchCount += 1 }
        return assets
    }

    func loadThumbnailData(
        forLocalIdentifier localIdentifier: String,
        targetPixelSize: Int
    ) async throws -> Data? {
        withLock {
            storedThumbnailRequests.append((localIdentifier, targetPixelSize))
            if nilAllThumbnails { return nil }
            return thumbnails[localIdentifier]
        }
    }
}

final class PhotoReviewTests: XCTestCase {
    private var tempDir: URL!
    private var shanghai: TimeZone!
    private var shanghaiClock: ReviewFixedClock!
    private var day26: EventCalendarDay!
    private var day25: EventCalendarDay!
    private var day24: EventCalendarDay!
    private var nearThumbnail: Data!
    private var farThumbnail: Data!
    private var day25Thumbnail: Data!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("personal-pa29-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        shanghai = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        shanghaiClock = ReviewFixedClock(
            date: try reviewDate(2026, 12, 26, 12, 34, timeZone: shanghai),
            timeZone: shanghai
        )
        day26 = EventCalendarDay(year: 2026, month: 12, day: 26)
        day25 = EventCalendarDay(year: 2026, month: 12, day: 25)
        day24 = EventCalendarDay(year: 2026, month: 12, day: 24)
        nearThumbnail = PhotoTestImages.solidPNG(color: .systemBlue)
        farThumbnail = PhotoTestImages.checkerboardPNG()
        day25Thumbnail = PhotoTestImages.solidPNG(color: .systemGreen)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    private func storeURL(_ name: String = "review.sqlite") -> URL {
        tempDir.appendingPathComponent(name)
    }

    private func makeDay26Assets() throws -> [PhotoAssetCandidate] {
        [
            PhotoAssetCandidate(
                localIdentifier: "near-photo",
                creationDate: try reviewDate(2026, 12, 26, 12, 30, timeZone: shanghai),
                pixelWidth: 640,
                pixelHeight: 480,
                isFavorite: false
            ),
            PhotoAssetCandidate(
                localIdentifier: "far-sharp-photo",
                creationDate: try reviewDate(2026, 12, 26, 20, 0, timeZone: shanghai),
                pixelWidth: 640,
                pixelHeight: 480,
                isFavorite: false
            ),
            PhotoAssetCandidate(
                localIdentifier: "only-25-photo",
                creationDate: try reviewDate(2026, 12, 25, 9, 0, timeZone: shanghai),
                pixelWidth: 640,
                pixelHeight: 480,
                isFavorite: false
            )
        ]
    }

    private func makeStandardFake(state: PhotoAuthorizationState = .authorized) throws -> FakePhotoLibrary {
        FakePhotoLibrary(
            state: state,
            assets: try makeDay26Assets(),
            thumbnails: [
                "near-photo": nearThumbnail,
                "far-sharp-photo": farThumbnail,
                "only-25-photo": day25Thumbnail
            ]
        )
    }

    private func seedTimelineEntries(_ store: SQLiteTimelineStore) throws {
        _ = try store.saveCapture(
            rawText: "午饭，先记下。",
            requestId: "pa29-entry-26",
            occurrence: .instant(try reviewDate(2026, 12, 26, 12, 34, timeZone: shanghai))
        )
        _ = try store.saveCapture(
            rawText: "补记 24 号",
            requestId: "pa29-entry-24",
            occurrence: .dateOnly(day24)
        )
    }

    // MARK: - AC1

    @MainActor
    func testAC1_DeniedAuthorizationShowsTextCardsWithEntriesAndZeroPhotoReads() async throws {
        let store = try SQLiteTimelineStore(storageURL: storeURL(), clock: shanghaiClock)
        try seedTimelineEntries(store)
        let fake = try makeStandardFake(state: .denied)
        let vm = PhotoReviewViewModel(store: store, photoLibrary: fake, clock: shanghaiClock)

        let loaded = await vm.loadReview()
        XCTAssertTrue(loaded)
        XCTAssertEqual(vm.authorizationState, .denied)
        XCTAssertEqual(vm.dayCards.map(\.day), [day26, day24])
        for card in vm.dayCards {
            XCTAssertEqual(card.photoState, .textOnly(.unauthorized(.denied)))
        }
        XCTAssertEqual(vm.card(for: day26)?.entries.map(\.rawText), ["午饭，先记下。"])
        XCTAssertEqual(vm.card(for: day24)?.entries.count, 1)
        XCTAssertEqual(fake.fetchCount, 0, "拒绝授权时不得读取相册元数据")
        XCTAssertTrue(fake.thumbnailRequests.isEmpty, "拒绝授权时不得读取任何缩略图")
        XCTAssertTrue(try store.fetchPhotoRecommendations().isEmpty)
    }

    @MainActor
    func testAC1_AuthorizedRecommendsOneRepresentativePerPhotoDayWithReason() async throws {
        let store = try SQLiteTimelineStore(storageURL: storeURL(), clock: shanghaiClock)
        try seedTimelineEntries(store)
        let fake = try makeStandardFake(state: .authorized)
        let vm = PhotoReviewViewModel(store: store, photoLibrary: fake, clock: shanghaiClock)

        let loaded = await vm.loadReview()
        XCTAssertTrue(loaded)
        XCTAssertEqual(vm.authorizationState, .authorized)
        XCTAssertEqual(vm.dayCards.map(\.day), [day26, day25, day24])
        let days = vm.dayCards.map(\.day)
        for day in days {
            await vm.generateRecommendationIfNeeded(for: day)
        }

        guard case .recommended(let day26Rec, let day26Data) = vm.card(for: day26)?.photoState else {
            return XCTFail("12-26 should have a recommended representative photo")
        }
        XCTAssertEqual(day26Rec.day, day26)
        XCTAssertEqual(day26Rec.photoLocalIdentifier, "near-photo")
        XCTAssertEqual(day26Rec.reason, .timeNearest)
        XCTAssertEqual(day26Rec.reason.displayText, "离当天记录最近")
        XCTAssertEqual(day26Rec.source, .automatic)
        XCTAssertEqual(day26Data, nearThumbnail)

        guard case .recommended(let day25Rec, let day25Data) = vm.card(for: day25)?.photoState else {
            return XCTFail("12-25 should have a recommended representative photo")
        }
        XCTAssertEqual(day25Rec.photoLocalIdentifier, "only-25-photo")
        XCTAssertEqual(day25Rec.reason, .singlePhoto)
        XCTAssertEqual(day25Rec.reason.displayText, "当天唯一的照片")
        XCTAssertEqual(day25Rec.source, .automatic)
        XCTAssertEqual(day25Data, day25Thumbnail)

        XCTAssertEqual(vm.card(for: day24)?.photoState, .textOnly(.noPhotos), "没有照片的日子显示文字卡")
        XCTAssertEqual(vm.card(for: day24)?.entries.map(\.rawText), ["补记 24 号"])

        let persisted = try store.fetchPhotoRecommendations()
        XCTAssertEqual(persisted.count, 2)
        XCTAssertEqual(persisted.first(where: { $0.day == day26 })?.photoLocalIdentifier, "near-photo")
        XCTAssertEqual(persisted.first(where: { $0.day == day26 })?.reason, .timeNearest)
        XCTAssertEqual(persisted.first(where: { $0.day == day25 })?.photoLocalIdentifier, "only-25-photo")
        XCTAssertGreaterThanOrEqual(fake.fetchCount, 1)
    }

    @MainActor
    func testAC1_AuthorizationRequestGrantedLoadsAndDeniedKeepsTextCardWithZeroReads() async throws {
        let store = try SQLiteTimelineStore(storageURL: storeURL(), clock: shanghaiClock)
        try seedTimelineEntries(store)
        let fake = try makeStandardFake(state: .notDetermined)
        let vm = PhotoReviewViewModel(store: store, photoLibrary: fake, clock: shanghaiClock)

        _ = await vm.loadReview()
        XCTAssertEqual(vm.authorizationState, .notDetermined)
        XCTAssertEqual(fake.fetchCount, 0)
        XCTAssertTrue(fake.thumbnailRequests.isEmpty)
        XCTAssertEqual(vm.card(for: day26)?.photoState, .textOnly(.unauthorized(.notDetermined)))
        XCTAssertTrue(vm.canRequestAuthorization)

        await vm.requestPhotoAuthorization()
        XCTAssertEqual(vm.authorizationState, .authorized)
        XCTAssertGreaterThanOrEqual(fake.fetchCount, 1)
        await vm.generateRecommendationIfNeeded(for: day26)
        guard case .recommended(let rec, _) = vm.card(for: day26)?.photoState else {
            return XCTFail("Granting authorization should auto-load a recommendation")
        }
        XCTAssertEqual(rec.photoLocalIdentifier, "near-photo")
    }

    // MARK: - AC2 (replace / hide persist, original photos untouched)

    @MainActor
    func testAC2_ReplacePersistsAcrossRestartAndKeepsUserChoiceReason() async throws {
        let url = storeURL()
        let store = try SQLiteTimelineStore(storageURL: url, clock: shanghaiClock)
        try seedTimelineEntries(store)
        let fake = try makeStandardFake(state: .authorized)
        let snapshot = fake.assets
        let vm = PhotoReviewViewModel(store: store, photoLibrary: fake, clock: shanghaiClock)
        _ = await vm.loadReview()
        await vm.generateRecommendationIfNeeded(for: day26)

        let candidates = await vm.replacementCandidates(for: day26)
        XCTAssertEqual(candidates.map(\.localIdentifier), ["near-photo", "far-sharp-photo"])
        XCTAssertEqual(candidates.map(\.timeText), ["12:30", "20:00"])
        XCTAssertEqual(candidates.first?.dimensionText, "640 × 480")
        XCTAssertEqual(candidates.first?.thumbnailData, nearThumbnail)

        let replaced = await vm.replacePhoto(for: day26, withLocalIdentifier: "far-sharp-photo")
        XCTAssertTrue(replaced)
        guard case .recommended(let rec, let data) = vm.card(for: day26)?.photoState else {
            return XCTFail("Replaced day should remain a recommended photo card")
        }
        XCTAssertEqual(rec.day, day26)
        XCTAssertEqual(rec.photoLocalIdentifier, "far-sharp-photo")
        XCTAssertEqual(rec.reason, .userReplaced)
        XCTAssertEqual(rec.reason.displayText, "你手动选择的照片")
        XCTAssertEqual(rec.source, .userReplaced)
        XCTAssertEqual(data, farThumbnail)
        XCTAssertEqual(fake.assets, snapshot, "替换不得改动相册照片")

        let persistedBeforeRestart = try store.fetchPhotoRecommendations()
        XCTAssertEqual(persistedBeforeRestart.first(where: { $0.day == day26 })?.source, .userReplaced)
        XCTAssertEqual(persistedBeforeRestart.first(where: { $0.day == day26 })?.photoLocalIdentifier, "far-sharp-photo")

        let reopenedStore = try SQLiteTimelineStore(storageURL: url, clock: shanghaiClock)
        let restarted = PhotoReviewViewModel(store: reopenedStore, photoLibrary: fake, clock: shanghaiClock)
        _ = await restarted.loadReview()
        await restarted.generateRecommendationIfNeeded(for: day26)
        guard case .recommended(let restartedRec, let restartedData) = restarted.card(for: day26)?.photoState else {
            return XCTFail("Replaced photo must persist after restart")
        }
        XCTAssertEqual(restartedRec.photoLocalIdentifier, "far-sharp-photo")
        XCTAssertEqual(restartedRec.source, .userReplaced)
        XCTAssertEqual(restartedRec.reason, .userReplaced)
        XCTAssertEqual(restartedData, farThumbnail)
        XCTAssertEqual(fake.assets, snapshot)
        let persistedAfterRestart = try reopenedStore.fetchPhotoRecommendations()
        XCTAssertEqual(persistedAfterRestart.first(where: { $0.day == day26 })?.photoLocalIdentifier, "far-sharp-photo")
    }

    @MainActor
    func testAC2_HidePersistsAcrossRestartAndDoesNotDeleteOrModifyOriginalPhotos() async throws {
        let url = storeURL()
        let store = try SQLiteTimelineStore(storageURL: url, clock: shanghaiClock)
        try seedTimelineEntries(store)
        let fake = try makeStandardFake(state: .authorized)
        let snapshot = fake.assets
        let vm = PhotoReviewViewModel(store: store, photoLibrary: fake, clock: shanghaiClock)
        _ = await vm.loadReview()
        await vm.generateRecommendationIfNeeded(for: day26)
        await vm.generateRecommendationIfNeeded(for: day25)
        let readsBeforeHide = fake.thumbnailRequests.count

        let hidden = vm.hideDay(day26)
        XCTAssertTrue(hidden)
        XCTAssertEqual(vm.card(for: day26)?.photoState, .textOnly(.hidden))
        XCTAssertEqual(fake.thumbnailRequests.count, readsBeforeHide, "隐藏不读取更多照片")
        XCTAssertEqual(fake.assets, snapshot, "隐藏不删除或修改原相册照片")
        XCTAssertTrue(try store.fetchHiddenPhotoDays().contains(day26))
        XCTAssertFalse(try store.fetchPhotoRecommendations().contains(where: { $0.day == day26 }))
        XCTAssertTrue(try store.fetchPhotoRecommendations().contains(where: { $0.day == day25 }))

        let reopenedStore = try SQLiteTimelineStore(storageURL: url, clock: shanghaiClock)
        let restarted = PhotoReviewViewModel(store: reopenedStore, photoLibrary: fake, clock: shanghaiClock)
        _ = await restarted.loadReview()
        XCTAssertEqual(restarted.card(for: day26)?.photoState, .textOnly(.hidden))
        let readsBeforeRestartGenerate = fake.thumbnailRequests.count
        await restarted.generateRecommendationIfNeeded(for: day26)
        XCTAssertEqual(restarted.card(for: day26)?.photoState, .textOnly(.hidden), "隐藏优先于自动推荐")
        XCTAssertFalse(try reopenedStore.fetchPhotoRecommendations().contains(where: { $0.day == day26 }))
        XCTAssertTrue(
            fake.thumbnailRequests.dropFirst(readsBeforeRestartGenerate).allSatisfy { $0.0 != "near-photo" && $0.0 != "far-sharp-photo" },
            "隐藏后的日子不应再加载该日缩略图"
        )
        XCTAssertEqual(fake.assets, snapshot, "重启后原相册照片仍在且未修改")
    }

    // MARK: - Active selection rules

    @MainActor
    func testSelection_TimeNearestWinsOverSharperPhoto() async throws {
        let near = PhotoAssetCandidate(
            localIdentifier: "near-photo",
            creationDate: try reviewDate(2026, 12, 26, 12, 30, timeZone: shanghai),
            pixelWidth: 640,
            pixelHeight: 480
        )
        let far = PhotoAssetCandidate(
            localIdentifier: "far-sharp-photo",
            creationDate: try reviewDate(2026, 12, 26, 20, 0, timeZone: shanghai),
            pixelWidth: 640,
            pixelHeight: 480
        )
        let nearData = try XCTUnwrap(nearThumbnail)
        let farData = try XCTUnwrap(farThumbnail)
        let store = try SQLiteTimelineStore(storageURL: storeURL(), clock: shanghaiClock)
        let entry = try store.saveCapture(
            rawText: "午饭",
            requestId: "select-time",
            occurrence: .instant(try reviewDate(2026, 12, 26, 12, 34, timeZone: shanghai))
        ).entry
        let selection = await PhotoRecommendationEngine.selectRepresentative(
            for: day26,
            assets: [near, far],
            entries: [entry],
            timeZone: shanghai,
            thumbnailLoader: { id, _ in
                if id == "near-photo" { return nearData }
                if id == "far-sharp-photo" { return farData }
                return nil
            }
        )
        XCTAssertEqual(selection?.photoLocalIdentifier, "near-photo")
        XCTAssertEqual(selection?.reason, .timeNearest)
    }

    @MainActor
    func testSelection_FavoriteWinsAndMissingSharpnessFallsBackToResolution() async throws {
        let favoriteFar = PhotoAssetCandidate(
            localIdentifier: "favorite-far",
            creationDate: try reviewDate(2026, 12, 26, 20, 0, timeZone: shanghai),
            pixelWidth: 320,
            pixelHeight: 240,
            isFavorite: true
        )
        let near = PhotoAssetCandidate(
            localIdentifier: "near-photo",
            creationDate: try reviewDate(2026, 12, 26, 12, 30, timeZone: shanghai),
            pixelWidth: 640,
            pixelHeight: 480
        )
        let store = try SQLiteTimelineStore(storageURL: storeURL(), clock: shanghaiClock)
        let entry = try store.saveCapture(
            rawText: "午饭",
            requestId: "select-favorite",
            occurrence: .instant(try reviewDate(2026, 12, 26, 12, 34, timeZone: shanghai))
        ).entry
        let nearData = try XCTUnwrap(nearThumbnail)
        let farData = try XCTUnwrap(farThumbnail)
        let favoriteSelection = await PhotoRecommendationEngine.selectRepresentative(
            for: day26,
            assets: [favoriteFar, near],
            entries: [entry],
            timeZone: shanghai,
            thumbnailLoader: { id, _ in
                id == "favorite-far" ? nearData : farData
            }
        )
        XCTAssertEqual(favoriteSelection?.photoLocalIdentifier, "favorite-far")
        XCTAssertEqual(favoriteSelection?.reason, .favorite)

        let small = PhotoAssetCandidate(
            localIdentifier: "small-photo",
            creationDate: try reviewDate(2026, 12, 25, 9, 0, timeZone: shanghai),
            pixelWidth: 640,
            pixelHeight: 480
        )
        let large = PhotoAssetCandidate(
            localIdentifier: "large-photo",
            creationDate: try reviewDate(2026, 12, 25, 10, 0, timeZone: shanghai),
            pixelWidth: 1024,
            pixelHeight: 768
        )
        let resolutionSelection = await PhotoRecommendationEngine.selectRepresentative(
            for: day25,
            assets: [small, large],
            entries: [],
            timeZone: shanghai,
            thumbnailLoader: { _, _ in nil }
        )
        XCTAssertEqual(resolutionSelection?.photoLocalIdentifier, "large-photo", "清晰度缺失时不猜，退回分辨率")
        XCTAssertEqual(resolutionSelection?.reason, .highestResolution)
        XCTAssertEqual(resolutionSelection?.reason.displayText, "当天画面尺寸最大")

        let unknownDimsA = PhotoAssetCandidate(
            localIdentifier: "z-photo",
            creationDate: try reviewDate(2026, 12, 25, 9, 0, timeZone: shanghai),
            pixelWidth: 0,
            pixelHeight: 0
        )
        let unknownDimsB = PhotoAssetCandidate(
            localIdentifier: "a-photo",
            creationDate: try reviewDate(2026, 12, 25, 9, 5, timeZone: shanghai),
            pixelWidth: 0,
            pixelHeight: 0
        )
        let missingSelection = await PhotoRecommendationEngine.selectRepresentative(
            for: day25,
            assets: [unknownDimsA, unknownDimsB],
            entries: [],
            timeZone: shanghai,
            thumbnailLoader: { _, _ in nil }
        )
        XCTAssertEqual(missingSelection?.photoLocalIdentifier, "a-photo")
        XCTAssertEqual(missingSelection?.reason, .stableOrder)
        XCTAssertFalse(missingSelection?.reason.displayText.contains("尺寸") ?? true, "缺失尺寸不得编造尺寸原因")
        XCTAssertFalse(missingSelection?.reason.displayText.contains("清晰") ?? true, "缺失清晰度不得编造清晰原因")
    }

    @MainActor
    func testSelection_NoTimedEntryUsesSharpnessAndDateOnlyEntryIsMissingTimeDimension() async throws {
        let solid = PhotoAssetCandidate(
            localIdentifier: "solid-photo",
            creationDate: try reviewDate(2026, 12, 26, 9, 0, timeZone: shanghai),
            pixelWidth: 640,
            pixelHeight: 480
        )
        let sharp = PhotoAssetCandidate(
            localIdentifier: "sharp-photo",
            creationDate: try reviewDate(2026, 12, 26, 9, 5, timeZone: shanghai),
            pixelWidth: 640,
            pixelHeight: 480
        )
        let solidData = try XCTUnwrap(nearThumbnail)
        let sharpData = try XCTUnwrap(farThumbnail)
        let store = try SQLiteTimelineStore(storageURL: storeURL(), clock: shanghaiClock)
        let dateOnlyEntry = try store.saveCapture(
            rawText: "只有日期",
            requestId: "select-dateonly",
            occurrence: .dateOnly(day26)
        ).entry
        let selection = await PhotoRecommendationEngine.selectRepresentative(
            for: day26,
            assets: [solid, sharp],
            entries: [dateOnlyEntry],
            timeZone: shanghai,
            thumbnailLoader: { id, _ in
                id == "solid-photo" ? solidData : sharpData
            }
        )
        XCTAssertEqual(selection?.photoLocalIdentifier, "sharp-photo")
        XCTAssertEqual(selection?.reason, .sharpest, "缺具体时刻不猜时间邻近，改用清晰度")
    }

    @MainActor
    func testSelection_MissingCreationDateIsNotAssignedAndLocalDayAcrossMidnightUsesTimeZone() async throws {
        let tzShanghai = shanghai!
        let tzNewYork = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let lateNight = PhotoAssetCandidate(
            localIdentifier: "late-sh",
            creationDate: try reviewDate(2026, 12, 26, 23, 50, timeZone: tzShanghai),
            pixelWidth: 640,
            pixelHeight: 480
        )
        let afterMidnight = PhotoAssetCandidate(
            localIdentifier: "after-midnight-sh",
            creationDate: try reviewDate(2026, 12, 27, 0, 10, timeZone: tzShanghai),
            pixelWidth: 640,
            pixelHeight: 480
        )
        let noDate = PhotoAssetCandidate(
            localIdentifier: "no-date",
            creationDate: nil,
            pixelWidth: 640,
            pixelHeight: 480
        )
        let assets = [noDate, lateNight, afterMidnight]

        XCTAssertEqual(
            PhotoRecommendationEngine.assets(on: day26, in: assets, timeZone: tzShanghai).map(\.localIdentifier),
            ["late-sh"],
            "跨午夜按当地日归属，缺创建时间的照片不猜归属"
        )
        XCTAssertEqual(
            PhotoRecommendationEngine.assets(on: EventCalendarDay(year: 2026, month: 12, day: 27), in: assets, timeZone: tzShanghai)
                .map(\.localIdentifier),
            ["after-midnight-sh"]
        )
        XCTAssertEqual(
            PhotoRecommendationEngine.assets(on: day26, in: assets, timeZone: tzNewYork).map(\.localIdentifier),
            ["late-sh", "after-midnight-sh"],
            "同一时刻在纽约时区仍是 12-26 当地日"
        )
        XCTAssertTrue(
            PhotoRecommendationEngine.assets(on: EventCalendarDay(year: 2026, month: 12, day: 27), in: assets, timeZone: tzNewYork)
                .isEmpty
        )
        let selection = await PhotoRecommendationEngine.selectRepresentative(
            for: day26,
            assets: assets,
            entries: [],
            timeZone: tzShanghai,
            thumbnailLoader: { _, _ in nil }
        )
        XCTAssertEqual(selection?.photoLocalIdentifier, "late-sh")
        XCTAssertEqual(selection?.reason, .singlePhoto)
    }

    @MainActor
    func testSelection_EqualSharpnessFallsBackToResolutionThenStableIdentifier() async throws {
        let white = PhotoTestImages.solidPNG(color: .white)
        let small = PhotoAssetCandidate(
            localIdentifier: "b-small",
            creationDate: try reviewDate(2026, 12, 25, 9, 0, timeZone: shanghai),
            pixelWidth: 640,
            pixelHeight: 480
        )
        let large = PhotoAssetCandidate(
            localIdentifier: "a-large",
            creationDate: try reviewDate(2026, 12, 25, 9, 5, timeZone: shanghai),
            pixelWidth: 1024,
            pixelHeight: 768
        )
        let resolutionSelection = await PhotoRecommendationEngine.selectRepresentative(
            for: day25,
            assets: [small, large],
            entries: [],
            timeZone: shanghai,
            thumbnailLoader: { _, _ in white }
        )
        XCTAssertEqual(resolutionSelection?.photoLocalIdentifier, "a-large")
        XCTAssertEqual(resolutionSelection?.reason, .highestResolution)
        XCTAssertEqual(resolutionSelection?.reason.displayText, "当天画面尺寸最大")

        let tieA = PhotoAssetCandidate(
            localIdentifier: "a-photo",
            creationDate: try reviewDate(2026, 12, 25, 9, 0, timeZone: shanghai),
            pixelWidth: 640,
            pixelHeight: 480
        )
        let tieB = PhotoAssetCandidate(
            localIdentifier: "b-photo",
            creationDate: try reviewDate(2026, 12, 25, 9, 5, timeZone: shanghai),
            pixelWidth: 640,
            pixelHeight: 480
        )
        let stableSelection = await PhotoRecommendationEngine.selectRepresentative(
            for: day25,
            assets: [tieB, tieA],
            entries: [],
            timeZone: shanghai,
            thumbnailLoader: { _, _ in white }
        )
        XCTAssertEqual(stableSelection?.photoLocalIdentifier, "a-photo")
        XCTAssertEqual(stableSelection?.reason, .stableOrder)
    }

    @MainActor
    func testAC2_ReplaceWithUnknownPhotoLeavesRecommendationAndReportsError() async throws {
        let store = try SQLiteTimelineStore(storageURL: storeURL(), clock: shanghaiClock)
        try seedTimelineEntries(store)
        let fake = try makeStandardFake(state: .authorized)
        let snapshot = fake.assets
        let vm = PhotoReviewViewModel(store: store, photoLibrary: fake, clock: shanghaiClock)
        _ = await vm.loadReview()
        await vm.generateRecommendationIfNeeded(for: day26)

        let replaced = await vm.replacePhoto(for: day26, withLocalIdentifier: "not-in-day")
        XCTAssertFalse(replaced)
        XCTAssertEqual(vm.errorMessage, "找不到这张照片，请改用其他照片")
        guard case .recommended(let rec, _) = vm.card(for: day26)?.photoState else {
            return XCTFail("Failed replace must keep the existing recommendation")
        }
        XCTAssertEqual(rec.photoLocalIdentifier, "near-photo")
        XCTAssertEqual(rec.source, .automatic)
        XCTAssertEqual(try store.fetchPhotoRecommendations().first(where: { $0.day == day26 })?.photoLocalIdentifier, "near-photo")
        XCTAssertEqual(fake.assets, snapshot)
    }

    @MainActor
    func testFreeExploration_FavoriteMissingDimsTimezoneBoundariesReplaceHideAndReopen() async throws {
        let newYork = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let nyClock = ReviewFixedClock(
            date: try reviewDate(2026, 12, 26, 10, 0, timeZone: newYork),
            timeZone: newYork
        )
        let favoriteMissingDims = PhotoAssetCandidate(
            localIdentifier: "favorite-missing-dims",
            creationDate: try reviewDate(2026, 12, 26, 23, 50, timeZone: shanghai),
            pixelWidth: 0,
            pixelHeight: 0,
            isFavorite: true
        )
        let sharpAfterMidnight = PhotoAssetCandidate(
            localIdentifier: "sharp-ny",
            creationDate: try reviewDate(2026, 12, 27, 0, 10, timeZone: shanghai),
            pixelWidth: 1024,
            pixelHeight: 768,
            isFavorite: false
        )
        let noDate = PhotoAssetCandidate(
            localIdentifier: "nil-date",
            creationDate: nil,
            pixelWidth: 1024,
            pixelHeight: 768,
            isFavorite: true
        )
        let day25Photo = PhotoAssetCandidate(
            localIdentifier: "day25-ny-photo",
            creationDate: try reviewDate(2026, 12, 25, 9, 0, timeZone: newYork),
            pixelWidth: 320,
            pixelHeight: 240,
            isFavorite: false
        )
        let assets = [favoriteMissingDims, sharpAfterMidnight, noDate, day25Photo]
        let fake = FakePhotoLibrary(
            state: .authorized,
            assets: assets,
            thumbnails: [
                "favorite-missing-dims": try XCTUnwrap(nearThumbnail),
                "sharp-ny": try XCTUnwrap(farThumbnail),
                "day25-ny-photo": try XCTUnwrap(day25Thumbnail)
            ]
        )
        let url = storeURL("explore.sqlite")
        let store = try SQLiteTimelineStore(storageURL: url, clock: nyClock)
        _ = try store.saveCapture(
            rawText: "纽约晚间记录",
            requestId: "explore-ny-26",
            occurrence: .instant(try reviewDate(2026, 12, 26, 10, 5, timeZone: newYork))
        )
        _ = try store.saveCapture(
            rawText: "25 号只有日期的补记",
            requestId: "explore-ny-25",
            occurrence: .dateOnly(EventCalendarDay(year: 2026, month: 12, day: 25))
        )
        _ = try store.saveCapture(
            rawText: "没有照片的一天",
            requestId: "explore-ny-24",
            occurrence: .dateOnly(EventCalendarDay(year: 2026, month: 12, day: 24))
        )
        let dayNY25 = EventCalendarDay(year: 2026, month: 12, day: 25)
        let dayNY24 = EventCalendarDay(year: 2026, month: 12, day: 24)
        let vm = PhotoReviewViewModel(store: store, photoLibrary: fake, clock: nyClock)
        _ = await vm.loadReview()
        XCTAssertEqual(vm.dayCards.map(\.day), [day26, dayNY25, dayNY24], "纽约时区下两张上海跨午夜照片都在 26 号")
        let initialDays = vm.dayCards.map(\.day)
        for day in initialDays {
            await vm.generateRecommendationIfNeeded(for: day)
        }
        guard case .recommended(let favRec, _) = vm.card(for: day26)?.photoState else {
            return XCTFail("Favorite photo with missing dimensions should still be selectable")
        }
        XCTAssertEqual(favRec.photoLocalIdentifier, "favorite-missing-dims")
        XCTAssertEqual(favRec.reason, .favorite)
        guard case .recommended(let day25Rec, _) = vm.card(for: dayNY25)?.photoState else {
            return XCTFail("25 号应有照片推荐")
        }
        XCTAssertEqual(day25Rec.photoLocalIdentifier, "day25-ny-photo")
        XCTAssertEqual(day25Rec.reason, .singlePhoto)
        XCTAssertEqual(day25Rec.reason.displayText, "当天唯一的照片")
        XCTAssertEqual(vm.card(for: dayNY24)?.photoState, .textOnly(.noPhotos))
        XCTAssertFalse(vm.dayCards.contains(where: { $0.day == EventCalendarDay(year: 2026, month: 12, day: 27) }))

        let candidates = await vm.replacementCandidates(for: day26)
        XCTAssertEqual(candidates.map(\.localIdentifier), ["favorite-missing-dims", "sharp-ny"])
        XCTAssertEqual(candidates.map(\.timeText), ["10:50", "11:10"])
        XCTAssertNil(candidates.first?.dimensionText, "缺失尺寸不猜，不出具体尺寸文本")
        XCTAssertEqual(candidates.last?.dimensionText, "1024 × 768")

        let replaced = await vm.replacePhoto(for: day26, withLocalIdentifier: "sharp-ny")
        XCTAssertTrue(replaced)
        XCTAssertTrue(vm.hideDay(dayNY25))
        XCTAssertEqual(fake.assets, assets)

        // Reopen in New York: replaced choice and hidden day persist.
        let reopenedStore = try SQLiteTimelineStore(storageURL: url, clock: nyClock)
        let restartedNY = PhotoReviewViewModel(store: reopenedStore, photoLibrary: fake, clock: nyClock)
        _ = await restartedNY.loadReview()
        await restartedNY.generateRecommendationIfNeeded(for: day26)
        guard case .recommended(let nyRec, _) = restartedNY.card(for: day26)?.photoState else {
            return XCTFail("Replaced choice should persist")
        }
        XCTAssertEqual(nyRec.photoLocalIdentifier, "sharp-ny")
        XCTAssertEqual(nyRec.source, .userReplaced)
        XCTAssertEqual(restartedNY.card(for: dayNY25)?.photoState, .textOnly(.hidden))
        XCTAssertEqual(restartedNY.card(for: dayNY24)?.photoState, .textOnly(.noPhotos))
        XCTAssertEqual(restartedNY.card(for: dayNY24)?.entries.map(\.rawText), ["没有照片的一天"])

        // Reopen in Shanghai: the local day boundaries change. 27 号 gets the after-midnight photo;
        // 26 号's old replaced identifier no longer belongs there, so it is recomputed from local cues
        // (favorite with missing dimensions), not kept as stale metadata.
        let shanghaiClock27 = ReviewFixedClock(
            date: try reviewDate(2026, 12, 27, 9, 0, timeZone: shanghai),
            timeZone: shanghai
        )
        let day27 = EventCalendarDay(year: 2026, month: 12, day: 27)
        let reopenedShanghaiStore = try SQLiteTimelineStore(storageURL: url, clock: shanghaiClock27)
        let restartedShanghai = PhotoReviewViewModel(
            store: reopenedShanghaiStore,
            photoLibrary: fake,
            clock: shanghaiClock27
        )
        _ = await restartedShanghai.loadReview()
        await restartedShanghai.generateRecommendationIfNeeded(for: day27)
        await restartedShanghai.generateRecommendationIfNeeded(for: day26)
        guard case .recommended(let day27Rec, _) = restartedShanghai.card(for: day27)?.photoState else {
            return XCTFail("上海时区 27 号应有照片推荐")
        }
        XCTAssertEqual(day27Rec.photoLocalIdentifier, "sharp-ny")
        XCTAssertEqual(day27Rec.reason, .singlePhoto)
        guard case .recommended(let day26ShanghaiRec, _) = restartedShanghai.card(for: day26)?.photoState else {
            return XCTFail("上海时区 26 号应重新自动推荐")
        }
        XCTAssertEqual(day26ShanghaiRec.photoLocalIdentifier, "favorite-missing-dims")
        XCTAssertEqual(day26ShanghaiRec.reason, .favorite)
        XCTAssertEqual(day26ShanghaiRec.source, .automatic)
        XCTAssertEqual(restartedShanghai.card(for: dayNY25)?.photoState, .textOnly(.hidden))
        XCTAssertEqual(fake.assets, assets)
    }

    @MainActor
    func testMigration_PriorArchiveWithoutPhotoTablesOpensAndSupportsPhotoReview() async throws {
        // Fixture setup only: raw legacy DDL reproduces the PA-01/PA-03 on-disk schema (before any
        // photo tables existed) with synthetic rows; assertions go through the public store API.
        let url = storeURL("legacy.sqlite")
        let entryDate = try reviewDate(2026, 12, 26, 12, 34, timeZone: shanghai)
        let entryMs = Int64((entryDate.timeIntervalSince1970 * 1000).rounded())
        var rawDB: OpaquePointer?
        XCTAssertEqual(
            sqlite3_open_v2(url.path, &rawDB, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil),
            SQLITE_OK
        )
        let ddl = """
            PRAGMA journal_mode = WAL;
            CREATE TABLE captures (
                id TEXT PRIMARY KEY NOT NULL,
                request_id TEXT NOT NULL UNIQUE,
                raw_text TEXT NOT NULL,
                occurred_at_ms INTEGER NOT NULL,
                original_tz_id TEXT NOT NULL,
                original_utc_offset_s INTEGER NOT NULL,
                received_at_ms INTEGER NOT NULL
            );
            CREATE TABLE events (
                id TEXT PRIMARY KEY NOT NULL,
                capture_id TEXT NOT NULL REFERENCES captures(id),
                summary TEXT NOT NULL,
                occurred_at_ms INTEGER NOT NULL,
                original_tz_id TEXT NOT NULL,
                original_utc_offset_s INTEGER NOT NULL,
                received_at_ms INTEGER NOT NULL,
                seq INTEGER NOT NULL
            );
            CREATE TABLE receipts (
                id TEXT PRIMARY KEY NOT NULL,
                capture_id TEXT NOT NULL REFERENCES captures(id),
                event_id TEXT NOT NULL REFERENCES events(id),
                request_id TEXT NOT NULL,
                status TEXT NOT NULL,
                saved_at_ms INTEGER NOT NULL
            );
            INSERT INTO captures VALUES ('00000000-0000-0000-0000-000000000011', 'legacy-pa29-1', '午饭，先记下。', \(entryMs), 'Asia/Shanghai', 28800, \(entryMs));
            INSERT INTO events VALUES ('00000000-0000-0000-0000-000000000012', '00000000-0000-0000-0000-000000000011', '午饭，先记下。', \(entryMs), 'Asia/Shanghai', 28800, \(entryMs), 1);
            INSERT INTO receipts VALUES ('00000000-0000-0000-0000-000000000013', '00000000-0000-0000-0000-000000000011', '00000000-0000-0000-0000-000000000012', 'legacy-pa29-1', 'saved_locally', \(entryMs));
            """
        let execRC = ddl.withCString { sql in
            sqlite3_exec(rawDB, sql, nil, nil, nil)
        }
        XCTAssertEqual(execRC, SQLITE_OK)
        sqlite3_close(rawDB)
        rawDB = nil

        let reopened = try SQLiteTimelineStore(storageURL: url, clock: shanghaiClock)
        XCTAssertEqual(try reopened.fetchEntries().count, 1, "旧档案原文保持不变")
        XCTAssertEqual(try reopened.fetchEntries().first?.rawText, "午饭，先记下。")
        XCTAssertTrue(try reopened.fetchPhotoRecommendations().isEmpty)
        let fake = try makeStandardFake(state: .authorized)
        let vm = PhotoReviewViewModel(store: reopened, photoLibrary: fake, clock: shanghaiClock)
        _ = await vm.loadReview()
        await vm.generateRecommendationIfNeeded(for: day26)
        guard case .recommended(let rec, _) = vm.card(for: day26)?.photoState else {
            return XCTFail("旧档案升级后应能生成推荐")
        }
        XCTAssertEqual(rec.photoLocalIdentifier, "near-photo")
        XCTAssertEqual(rec.reason, .timeNearest)
        await vm.generateRecommendationIfNeeded(for: day25)
        XCTAssertTrue(vm.hideDay(day25))
        let thirdOpen = try SQLiteTimelineStore(storageURL: url, clock: shanghaiClock)
        XCTAssertTrue(try thirdOpen.fetchHiddenPhotoDays().contains(day25))
        XCTAssertEqual(try thirdOpen.fetchPhotoRecommendations().map(\.day), [day26])
    }

    @MainActor
    func testSelection_TwoFavoritesResolveByTimeProximityComposedReason() async throws {
        let nearFavorite = PhotoAssetCandidate(
            localIdentifier: "near-fav",
            creationDate: try reviewDate(2026, 12, 26, 12, 30, timeZone: shanghai),
            pixelWidth: 640,
            pixelHeight: 480,
            isFavorite: true
        )
        let farFavorite = PhotoAssetCandidate(
            localIdentifier: "far-fav",
            creationDate: try reviewDate(2026, 12, 26, 20, 0, timeZone: shanghai),
            pixelWidth: 640,
            pixelHeight: 480,
            isFavorite: true
        )
        let store = try SQLiteTimelineStore(storageURL: storeURL(), clock: shanghaiClock)
        let entry = try store.saveCapture(
            rawText: "午饭",
            requestId: "select-two-favorites",
            occurrence: .instant(try reviewDate(2026, 12, 26, 12, 34, timeZone: shanghai))
        ).entry
        let selection = await PhotoRecommendationEngine.selectRepresentative(
            for: day26,
            assets: [farFavorite, nearFavorite],
            entries: [entry],
            timeZone: shanghai,
            thumbnailLoader: { _, _ in nil }
        )
        XCTAssertEqual(selection?.photoLocalIdentifier, "near-fav")
        XCTAssertEqual(selection?.reason, .favoriteTimeNearest)
        XCTAssertEqual(selection?.reason.displayText, "你收藏的照片，离当天记录最近")
    }

    // MARK: - AC3 (revoke clears cache, zero reads, text cards remain)

    @MainActor
    func testAC3_RevokedAuthorizationOnRestartClearsRecommendationCacheThumbnailsAndShowsTextCards() async throws {
        let url = storeURL()
        let store = try SQLiteTimelineStore(storageURL: url, clock: shanghaiClock)
        try seedTimelineEntries(store)
        let fake = try makeStandardFake(state: .authorized)
        let vm = PhotoReviewViewModel(store: store, photoLibrary: fake, clock: shanghaiClock)
        _ = await vm.loadReview()
        await vm.generateRecommendationIfNeeded(for: day26)
        XCTAssertEqual(try store.fetchPhotoRecommendations().count, 1)
        let readsBeforeRevoke = fake.fetchCount
        let thumbReadsBeforeRevoke = fake.thumbnailRequests.count

        fake.setState(.denied)
        let reopenedStore = try SQLiteTimelineStore(storageURL: url, clock: shanghaiClock)
        XCTAssertEqual(try reopenedStore.fetchPhotoRecommendations().count, 1, "撤销前缓存尚在")
        let restarted = PhotoReviewViewModel(store: reopenedStore, photoLibrary: fake, clock: shanghaiClock)
        let loaded = await restarted.loadReview()
        XCTAssertTrue(loaded)
        XCTAssertEqual(restarted.authorizationState, .denied)
        XCTAssertTrue(try reopenedStore.fetchPhotoRecommendations().isEmpty, "撤销授权后清除推荐缓存（照片标识与原因）")
        XCTAssertEqual(fake.fetchCount, readsBeforeRevoke, "撤销授权后不得再读取相册")
        XCTAssertEqual(fake.thumbnailRequests.count, thumbReadsBeforeRevoke, "撤销授权后不得再读取缩略图")
        XCTAssertEqual(restarted.card(for: day26)?.photoState, .textOnly(.unauthorized(.denied)))
        XCTAssertEqual(restarted.card(for: day26)?.entries.map(\.rawText), ["午饭，先记下。"], "文字卡仍可用")
    }

    @MainActor
    func testAC3_AuthorizedForegroundRecheckKeepsCacheAndDoesNotReadPhotos() async throws {
        let store = try SQLiteTimelineStore(storageURL: storeURL(), clock: shanghaiClock)
        try seedTimelineEntries(store)
        let fake = try makeStandardFake(state: .authorized)
        let vm = PhotoReviewViewModel(store: store, photoLibrary: fake, clock: shanghaiClock)
        _ = await vm.loadReview()
        await vm.generateRecommendationIfNeeded(for: day26)
        let fetchBefore = fake.fetchCount
        let thumbnailsBefore = fake.thumbnailRequests.count
        guard case .recommended(_, let dataBefore) = vm.card(for: day26)?.photoState else {
            return XCTFail("12-26 should have a recommended photo card before foreground recheck")
        }
        XCTAssertNotNil(dataBefore)

        vm.recheckAuthorization()

        XCTAssertEqual(fake.fetchCount, fetchBefore, "已授权前台检查不得重新读取相册元数据")
        XCTAssertEqual(fake.thumbnailRequests.count, thumbnailsBefore, "已授权前台检查不得重新读取或清除缩略图")
        guard case .recommended(_, let dataAfter) = vm.card(for: day26)?.photoState else {
            return XCTFail("12-26 recommendation card must remain after authorized foreground recheck")
        }
        XCTAssertEqual(dataAfter, dataBefore, "已授权前台检查不得清除内存缩略图")
        XCTAssertEqual(try store.fetchPhotoRecommendations().count, 1)
    }

    @MainActor
    func testAC3_AuthorizedLaunchRecheckDoesNotReadPhotosOrClearCache() async throws {
        let store = try SQLiteTimelineStore(storageURL: storeURL(), clock: shanghaiClock)
        try seedTimelineEntries(store)
        try store.savePhotoRecommendation(
            PhotoRecommendation(
                day: day26,
                photoLocalIdentifier: "near-photo",
                reason: .timeNearest,
                source: .automatic
            )
        )
        let fake = try makeStandardFake(state: .authorized)
        let vm = PhotoReviewViewModel(store: store, photoLibrary: fake, clock: shanghaiClock)

        vm.recheckAuthorization()

        XCTAssertEqual(vm.authorizationState, .authorized)
        XCTAssertEqual(fake.fetchCount, 0, "已授权启动检查不得读取相册")
        XCTAssertTrue(fake.thumbnailRequests.isEmpty)
        XCTAssertEqual(try store.fetchPhotoRecommendations().count, 1, "已授权启动检查不得清除推荐缓存")
        XCTAssertTrue(vm.dayCards.isEmpty, "未打开回顾页前不构建日卡")
    }

    @MainActor
    func testAC1_UnauthorizedTextCardsSkipGenerationWithoutRepeatedStoreWrites() async throws {
        let url = storeURL("unauthorized-no-writes.sqlite")
        let store = try SQLiteTimelineStore(storageURL: url, clock: shanghaiClock)
        try seedTimelineEntries(store)
        let fake = try makeStandardFake(state: .denied)
        let vm = PhotoReviewViewModel(store: store, photoLibrary: fake, clock: shanghaiClock)
        _ = await vm.loadReview()
        XCTAssertEqual(vm.dayCards.map(\.day), [day26, day24])
        // Seed a stale cached row (as if left from an earlier authorized session) after the initial
        // load; per-card generation on unauthorized text cards must not write to the store.
        try store.savePhotoRecommendation(
            PhotoRecommendation(
                day: day26,
                photoLocalIdentifier: "stale-photo",
                reason: .timeNearest,
                source: .automatic
            )
        )

        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil), SQLITE_OK)
        defer { sqlite3_close(db) }
        var versionBefore: Int64 = -1
        var stmt: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(db, "PRAGMA data_version;", -1, &stmt, nil), SQLITE_OK)
        if sqlite3_step(stmt) == SQLITE_ROW { versionBefore = sqlite3_column_int64(stmt, 0) }
        sqlite3_finalize(stmt)

        for _ in 0..<3 {
            for day in vm.dayCards.map(\.day) {
                await vm.generateRecommendationIfNeeded(for: day)
            }
        }

        XCTAssertEqual(fake.fetchCount, 0, "未授权文字卡不得读取相册")
        XCTAssertTrue(fake.thumbnailRequests.isEmpty)
        XCTAssertEqual(try store.fetchPhotoRecommendations().count, 1, "逐卡生成不得触发额外清除事务")
        var stmtAfter: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(db, "PRAGMA data_version;", -1, &stmtAfter, nil), SQLITE_OK)
        var versionAfter: Int64 = -2
        if sqlite3_step(stmtAfter) == SQLITE_ROW { versionAfter = sqlite3_column_int64(stmtAfter, 0) }
        sqlite3_finalize(stmtAfter)
        XCTAssertEqual(versionBefore, versionAfter, "未授权文字卡逐卡出现不应提交额外数据库写事务")
        for card in vm.dayCards {
            XCTAssertEqual(card.photoState, .textOnly(.unauthorized(.denied)))
        }
    }

    @MainActor
    func testAC3_ForegroundRecheckAfterRevocationClearsImmediatelyAndZeroReads() async throws {
        let store = try SQLiteTimelineStore(storageURL: storeURL(), clock: shanghaiClock)
        try seedTimelineEntries(store)
        let fake = try makeStandardFake(state: .authorized)
        let vm = PhotoReviewViewModel(store: store, photoLibrary: fake, clock: shanghaiClock)
        _ = await vm.loadReview()
        await vm.generateRecommendationIfNeeded(for: day26)
        let readsBeforeRevoke = fake.fetchCount
        let thumbReadsBeforeRevoke = fake.thumbnailRequests.count

        fake.setState(.denied)
        vm.recheckAuthorization()
        XCTAssertEqual(vm.authorizationState, .denied)
        XCTAssertTrue(try store.fetchPhotoRecommendations().isEmpty)
        XCTAssertEqual(vm.card(for: day26)?.photoState, .textOnly(.unauthorized(.denied)))
        XCTAssertEqual(fake.fetchCount, readsBeforeRevoke)
        XCTAssertEqual(fake.thumbnailRequests.count, thumbReadsBeforeRevoke)
    }

    @MainActor
    func testAC3_RevokedAuthorizationClearsCacheAtLaunchCheckWithoutOpeningReview() async throws {
        let store = try SQLiteTimelineStore(storageURL: storeURL(), clock: shanghaiClock)
        try seedTimelineEntries(store)
        try store.savePhotoRecommendation(
            PhotoRecommendation(
                day: day26,
                photoLocalIdentifier: "stale-photo",
                reason: .timeNearest,
                source: .userReplaced
            )
        )
        let fake = try makeStandardFake(state: .denied)
        let vm = PhotoReviewViewModel(store: store, photoLibrary: fake, clock: shanghaiClock)

        vm.recheckAuthorization()
        XCTAssertEqual(vm.authorizationState, .denied)
        XCTAssertTrue(try store.fetchPhotoRecommendations().isEmpty, "启动检查也应立即清推荐缓存")
        XCTAssertEqual(fake.fetchCount, 0, "未授权启动检查不得读取相册")
        XCTAssertTrue(fake.thumbnailRequests.isEmpty)
        XCTAssertEqual(vm.card(for: day26)?.photoState, .textOnly(.unauthorized(.denied)))
        XCTAssertEqual(vm.card(for: day26)?.entries.map(\.rawText), ["午饭，先记下。"])
    }

    @MainActor
    func testAC3_ClearedRecommendationCacheLeavesNoCachedPhotoIdentifiersOnDisk() throws {
        let url = storeURL("residual.sqlite")
        let store = try SQLiteTimelineStore(storageURL: url, clock: shanghaiClock)
        let identifier = "PA29-RESIDUAL-CHECK-1234567890/L0/001"
        try store.savePhotoRecommendation(
            PhotoRecommendation(
                day: day26,
                photoLocalIdentifier: identifier,
                reason: .timeNearest,
                source: .userReplaced
            )
        )
        XCTAssertEqual(try store.fetchPhotoRecommendations().count, 1)

        try store.clearPhotoRecommendationCache()
        XCTAssertTrue(try store.fetchPhotoRecommendations().isEmpty)

        let needle = Data("PA29-RESIDUAL-CHECK-1234567890".utf8)
        for suffix in ["", "-wal", "-shm"] {
            let fileURL = URL(fileURLWithPath: url.path + suffix)
            if let data = try? Data(contentsOf: fileURL) {
                XCTAssertNil(
                    data.range(of: needle),
                    "Cleared cached photo identifier must not remain in \(fileURL.lastPathComponent)"
                )
            }
        }
    }

    @MainActor
    func testAC3_DeniedAuthorizationRequestClearsExistingCacheAndKeepsTextCards() async throws {
        let store = try SQLiteTimelineStore(storageURL: storeURL(), clock: shanghaiClock)
        try seedTimelineEntries(store)
        try store.savePhotoRecommendation(
            PhotoRecommendation(
                day: day26,
                photoLocalIdentifier: "stale-photo",
                reason: .timeNearest,
                source: .automatic
            )
        )
        let fake = try makeStandardFake(state: .notDetermined)
        fake.setNextRequestState(.denied)
        let vm = PhotoReviewViewModel(store: store, photoLibrary: fake, clock: shanghaiClock)

        await vm.requestPhotoAuthorization()
        XCTAssertEqual(vm.authorizationState, .denied)
        XCTAssertTrue(try store.fetchPhotoRecommendations().isEmpty)
        XCTAssertEqual(fake.fetchCount, 0)
        XCTAssertTrue(fake.thumbnailRequests.isEmpty)
        XCTAssertEqual(vm.card(for: day26)?.photoState, .textOnly(.unauthorized(.denied)))
        XCTAssertEqual(vm.card(for: day26)?.entries.map(\.rawText), ["午饭，先记下。"])
    }
}
