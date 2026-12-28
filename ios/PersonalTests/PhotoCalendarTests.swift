import XCTest
import PersonalCore

private struct CalendarPhotoFixedClock: TimelineClock {
    let date: Date
    let timeZone: TimeZone

    func now() -> Date { date }
    func currentTimeZone() -> TimeZone { timeZone }
}

private func calendarDate(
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

private final class CalendarFakePhotoLibrary: PhotoLibraryProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var state: PhotoAuthorizationState
    private var storedFetchCount = 0
    private var storedThumbnailRequests: [(String, Int)] = []
    let assets: [PhotoAssetCandidate]
    private let thumbnails: [String: Data]

    init(
        state: PhotoAuthorizationState,
        assets: [PhotoAssetCandidate],
        thumbnails: [String: Data] = [:]
    ) {
        self.state = state
        self.assets = assets
        self.thumbnails = thumbnails
    }

    private func withLock<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    var fetchCount: Int { withLock { storedFetchCount } }
    var thumbnailRequests: [(String, Int)] { withLock { storedThumbnailRequests } }

    func setState(_ newState: PhotoAuthorizationState) {
        withLock { state = newState }
    }

    func resetCounts() {
        withLock {
            storedFetchCount = 0
            storedThumbnailRequests = []
        }
    }

    func authorizationState() -> PhotoAuthorizationState {
        withLock { state }
    }

    func requestAuthorization() async -> PhotoAuthorizationState {
        withLock {
            if state == .notDetermined { state = .authorized }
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
            return thumbnails[localIdentifier]
        }
    }
}

final class PhotoCalendarTests: XCTestCase {
    private var tempDir: URL!
    private var shanghai: TimeZone!
    private var clock: CalendarPhotoFixedClock!
    private var day26: EventCalendarDay!
    private var day25: EventCalendarDay!
    private var day24: EventCalendarDay!
    private var day27: EventCalendarDay!
    private var dec2026: EventMonth!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("personal-pa30-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        shanghai = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        clock = CalendarPhotoFixedClock(
            date: try calendarDate(2026, 12, 26, 12, 34, timeZone: shanghai),
            timeZone: shanghai
        )
        day26 = EventCalendarDay(year: 2026, month: 12, day: 26)
        day25 = EventCalendarDay(year: 2026, month: 12, day: 25)
        day24 = EventCalendarDay(year: 2026, month: 12, day: 24)
        day27 = EventCalendarDay(year: 2026, month: 12, day: 27)
        dec2026 = EventMonth(year: 2026, month: 12)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    @MainActor
    private func visiblePhotoDays(in month: EventMonth, using photoVM: PhotoReviewViewModel) -> Set<EventCalendarDay> {
        Set(month.days.filter { photoVM.visiblePhotoCount(for: $0) > 0 })
    }

    @MainActor
    private func visibleRecordDays(in month: EventMonth, using timelineVM: TimelineViewModel) -> Set<EventCalendarDay> {
        Set(month.days.filter { timelineVM.count(for: $0) > 0 })
    }

    // MARK: - AC3 (First RED → GREEN): revoked & denied photo permission hides all photo markers/thumbnails

    @MainActor
    func testAC3_RevokedPermissionHidesCalendarPhotoCountAndThumbnailAndRestartClearsCache() async throws {
        let storeURL = tempDir.appendingPathComponent("pa30-ac3-revoke.sqlite")
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        _ = try store.saveCapture(
            rawText: "午饭我付了 268，另喝一杯冰美式",
            requestId: "pa30-ac3-entry-26",
            occurrence: .instant(try calendarDate(2026, 12, 26, 12, 34, timeZone: shanghai))
        )

        let thumbNear = PhotoTestImages.solidPNG(color: .systemBlue)
        let thumbFar = PhotoTestImages.checkerboardPNG()
        let fake = CalendarFakePhotoLibrary(
            state: .authorized,
            assets: [
                PhotoAssetCandidate(
                    localIdentifier: "photo-26-near",
                    creationDate: try calendarDate(2026, 12, 26, 12, 30, timeZone: shanghai),
                    pixelWidth: 640,
                    pixelHeight: 480
                ),
                PhotoAssetCandidate(
                    localIdentifier: "photo-26-far",
                    creationDate: try calendarDate(2026, 12, 26, 20, 0, timeZone: shanghai),
                    pixelWidth: 640,
                    pixelHeight: 480
                )
            ],
            thumbnails: [
                "photo-26-near": thumbNear,
                "photo-26-far": thumbFar
            ]
        )

        let timelineVM = TimelineViewModel(store: store, clock: clock)
        XCTAssertTrue(timelineVM.loadEntries())
        let photoVM = PhotoReviewViewModel(store: store, photoLibrary: fake, clock: clock)

        let loaded = await photoVM.loadCalendarPhotosIfNeeded()
        XCTAssertTrue(loaded)
        await photoVM.loadCalendarDayPhotoIfNeeded(for: day26, dayEntries: timelineVM.dayEntries)
        XCTAssertEqual(photoVM.visiblePhotoCount(for: day26), 2)
        XCTAssertEqual(visiblePhotoDays(in: dec2026, using: photoVM), [day26])
        XCTAssertEqual(photoVM.calendarDayPhotoState(for: day26).thumbnailData, thumbNear)
        XCTAssertEqual(try store.fetchPhotoRecommendations().count, 1)

        // Revoke permission while app is running.
        fake.setState(.denied)
        fake.resetCounts()
        photoVM.recheckAuthorization()

        XCTAssertEqual(photoVM.visiblePhotoCount(for: day26), 0, "撤销权限后日历不得显示照片计数")
        XCTAssertFalse(photoVM.hasVisiblePhoto(for: day26), "撤销权限后日历不得标记有照片")
        XCTAssertTrue(visiblePhotoDays(in: dec2026, using: photoVM).isEmpty, "撤销权限后月历不得有照片标记")
        XCTAssertEqual(photoVM.calendarDayPhotoState(for: day26), .none, "撤销权限后当日详情不得显示缩略图")
        XCTAssertNil(photoVM.calendarDayPhotoState(for: day26).thumbnailData)
        XCTAssertEqual(fake.fetchCount, 0, "撤销权限后不得再读取相册")
        XCTAssertTrue(fake.thumbnailRequests.isEmpty, "撤销权限后不得再读取缩略图")
        XCTAssertTrue(try store.fetchPhotoRecommendations().isEmpty, "撤销权限后必须清除本机照片推荐缓存")
        // Text record remains fully visible.
        XCTAssertEqual(timelineVM.count(for: day26), 1)
        XCTAssertEqual(timelineVM.dayEntries.map(\.rawText), ["午饭我付了 268，另喝一杯冰美式"])

        // Cold restart while still denied: zero photo reads, zero markers, text record stays.
        let restartedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let restartedTimeline = TimelineViewModel(store: restartedStore, clock: clock)
        XCTAssertTrue(restartedTimeline.loadEntries())
        let restartedPhoto = PhotoReviewViewModel(store: restartedStore, photoLibrary: fake, clock: clock)
        restartedPhoto.recheckAuthorization()
        _ = await restartedPhoto.loadCalendarPhotosIfNeeded()

        XCTAssertEqual(restartedPhoto.visiblePhotoCount(for: day26), 0)
        XCTAssertTrue(visiblePhotoDays(in: dec2026, using: restartedPhoto).isEmpty)
        XCTAssertEqual(restartedPhoto.calendarDayPhotoState(for: day26), .none)
        XCTAssertEqual(fake.fetchCount, 0)
        XCTAssertTrue(fake.thumbnailRequests.isEmpty)
        XCTAssertTrue(try restartedStore.fetchPhotoRecommendations().isEmpty)
        XCTAssertEqual(restartedTimeline.count(for: day26), 1)
    }

    @MainActor
    func testAC3_DeniedFromLaunchPerformsZeroPhotoReadsAndKeepsTextCalendar() async throws {
        let storeURL = tempDir.appendingPathComponent("pa30-ac3-denied.sqlite")
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        _ = try store.saveCapture(
            rawText: "拒绝相册权限也能查看这条记录",
            requestId: "pa30-ac3-denied-entry",
            occurrence: .instant(try calendarDate(2026, 12, 26, 12, 34, timeZone: shanghai))
        )

        let fake = CalendarFakePhotoLibrary(
            state: .denied,
            assets: [
                PhotoAssetCandidate(
                    localIdentifier: "denied-asset",
                    creationDate: try calendarDate(2026, 12, 26, 12, 30, timeZone: shanghai),
                    pixelWidth: 640,
                    pixelHeight: 480
                )
            ],
            thumbnails: ["denied-asset": PhotoTestImages.solidPNG(color: .systemGreen)]
        )

        let timelineVM = TimelineViewModel(store: store, clock: clock)
        XCTAssertTrue(timelineVM.loadEntries())
        let photoVM = PhotoReviewViewModel(store: store, photoLibrary: fake, clock: clock)

        let loaded = await photoVM.loadCalendarPhotosIfNeeded()
        XCTAssertTrue(loaded)
        await photoVM.loadCalendarDayPhotoIfNeeded(for: day26, dayEntries: timelineVM.dayEntries)

        XCTAssertEqual(photoVM.visiblePhotoCount(for: day26), 0)
        XCTAssertTrue(visiblePhotoDays(in: dec2026, using: photoVM).isEmpty)
        XCTAssertEqual(photoVM.calendarDayPhotoState(for: day26), .none)
        XCTAssertEqual(fake.fetchCount, 0)
        XCTAssertTrue(fake.thumbnailRequests.isEmpty)
        XCTAssertEqual(visibleRecordDays(in: dec2026, using: timelineVM), [day26])
        XCTAssertEqual(timelineVM.dayEntries.map(\.rawText), ["拒绝相册权限也能查看这条记录"])
    }

    // MARK: - AC1: marks only days with authorized photos or records; day 26 shows representative photo + text record

    @MainActor
    func testAC1_MonthMarksOnlyPhotoOrRecordDaysAndDay26ShowsRepresentativePhotoWithTextRecord() async throws {
        let storeURL = tempDir.appendingPathComponent("pa30-ac1.sqlite")
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        _ = try store.saveCapture(
            rawText: "午饭我付了 268，另喝一杯冰美式，今晚把照片发给朋友",
            requestId: "pa30-ac1-entry-26",
            occurrence: .instant(try calendarDate(2026, 12, 26, 12, 34, timeZone: shanghai))
        )
        _ = try store.saveCapture(
            rawText: "12月24日纯文字补记",
            requestId: "pa30-ac1-entry-24",
            occurrence: .dateOnly(day24)
        )

        let thumbNear = PhotoTestImages.solidPNG(color: .systemBlue)
        let thumbFar = PhotoTestImages.checkerboardPNG()
        let thumb25 = PhotoTestImages.solidPNG(color: .systemTeal)
        let fake = CalendarFakePhotoLibrary(
            state: .authorized,
            assets: [
                PhotoAssetCandidate(
                    localIdentifier: "day26-near",
                    creationDate: try calendarDate(2026, 12, 26, 12, 31, timeZone: shanghai),
                    pixelWidth: 640,
                    pixelHeight: 480
                ),
                PhotoAssetCandidate(
                    localIdentifier: "day26-far",
                    creationDate: try calendarDate(2026, 12, 26, 21, 0, timeZone: shanghai),
                    pixelWidth: 640,
                    pixelHeight: 480
                ),
                PhotoAssetCandidate(
                    localIdentifier: "day25-only",
                    creationDate: try calendarDate(2026, 12, 25, 10, 0, timeZone: shanghai),
                    pixelWidth: 640,
                    pixelHeight: 480
                )
            ],
            thumbnails: [
                "day26-near": thumbNear,
                "day26-far": thumbFar,
                "day25-only": thumb25
            ]
        )

        let timelineVM = TimelineViewModel(store: store, clock: clock)
        XCTAssertTrue(timelineVM.loadEntries())
        let photoVM = PhotoReviewViewModel(store: store, photoLibrary: fake, clock: clock)

        let loaded = await photoVM.loadCalendarPhotosIfNeeded()
        XCTAssertTrue(loaded)

        // Month calendar marks ONLY days with authorized photos (25, 26) or text records (24, 26).
        let photoMarked = visiblePhotoDays(in: dec2026, using: photoVM)
        let recordMarked = visibleRecordDays(in: dec2026, using: timelineVM)
        XCTAssertEqual(photoMarked, [day25, day26])
        XCTAssertEqual(recordMarked, [day24, day26])
        XCTAssertEqual(photoMarked.union(recordMarked), [day24, day25, day26])
        XCTAssertFalse(photoMarked.contains(day27))
        XCTAssertFalse(recordMarked.contains(day27))

        // Tapping 2026-12-26 shows representative photo + text record together.
        timelineVM.selectDay(day26)
        await photoVM.loadCalendarDayPhotoIfNeeded(for: day26, dayEntries: timelineVM.entries(for: day26))
        guard case .recommended(let rec, let data, let count) = photoVM.calendarDayPhotoState(for: day26) else {
            return XCTFail("Expected recommended photo for 2026-12-26")
        }
        XCTAssertEqual(rec.photoLocalIdentifier, "day26-near")
        XCTAssertEqual(rec.reason, .timeNearest)
        XCTAssertEqual(data, thumbNear)
        XCTAssertEqual(count, 2)
        XCTAssertEqual(timelineVM.dayEntries.map(\.rawText), ["午饭我付了 268，另喝一杯冰美式，今晚把照片发给朋友"])

        // Replace photo from calendar updates calendar state immediately.
        let replaced = await photoVM.replacePhoto(for: day26, withLocalIdentifier: "day26-far")
        XCTAssertTrue(replaced)
        guard case .recommended(let replacedRec, let replacedData, _) = photoVM.calendarDayPhotoState(for: day26) else {
            return XCTFail("Expected replaced photo for 2026-12-26")
        }
        XCTAssertEqual(replacedRec.photoLocalIdentifier, "day26-far")
        XCTAssertEqual(replacedRec.source, .userReplaced)
        XCTAssertEqual(replacedData, thumbFar)
    }

    // MARK: - AC2: month/year switching preserves selection; empty day returnable with zero fabricated photos

    @MainActor
    func testAC2_SwitchMonthAndYearPreservesSelectionAndEmptyDayIsReturnableWithoutFabricatedPhoto() async throws {
        let storeURL = tempDir.appendingPathComponent("pa30-ac2.sqlite")
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        _ = try store.saveCapture(
            rawText: "2026年12月26日记录",
            requestId: "pa30-ac2-26",
            occurrence: .instant(try calendarDate(2026, 12, 26, 12, 34, timeZone: shanghai))
        )
        let july2025Day = EventCalendarDay(year: 2025, month: 7, day: 10)
        let fake = CalendarFakePhotoLibrary(
            state: .authorized,
            assets: [
                PhotoAssetCandidate(
                    localIdentifier: "trip-2025-07-10",
                    creationDate: try calendarDate(2025, 7, 10, 15, 0, timeZone: shanghai),
                    pixelWidth: 800,
                    pixelHeight: 600
                )
            ],
            thumbnails: ["trip-2025-07-10": PhotoTestImages.solidPNG(color: .systemOrange)]
        )

        let timelineVM = TimelineViewModel(store: store, clock: clock)
        XCTAssertTrue(timelineVM.loadEntries())
        let photoVM = PhotoReviewViewModel(store: store, photoLibrary: fake, clock: clock)
        _ = await photoVM.loadCalendarPhotosIfNeeded()

        XCTAssertEqual(timelineVM.selectedDay, day26)
        XCTAssertEqual(timelineVM.visibleMonth, dec2026)

        // Switch month: selection stays on 2026-12-26.
        timelineVM.shiftVisibleMonth(by: -1)
        XCTAssertEqual(timelineVM.visibleMonth, EventMonth(year: 2026, month: 11))
        XCTAssertEqual(timelineVM.selectedDay, day26)

        // Switch year: selection still stays on 2026-12-26.
        timelineVM.shiftVisibleYear(by: -1)
        XCTAssertEqual(timelineVM.visibleMonth, EventMonth(year: 2025, month: 11))
        XCTAssertEqual(timelineVM.selectedDay, day26)

        // Direct jump to 2025-07 finds the trip photo marker while keeping selection until user taps a day.
        let july2025 = EventMonth(year: 2025, month: 7)
        timelineVM.jumpToMonth(july2025)
        XCTAssertEqual(timelineVM.visibleMonth, july2025)
        XCTAssertEqual(timelineVM.selectedDay, day26)
        XCTAssertEqual(visiblePhotoDays(in: timelineVM.visibleMonth, using: photoVM), [july2025Day])

        // Out-of-range year jump is ignored cleanly.
        timelineVM.jumpToMonth(EventMonth(year: EventMonth.supportedYearRange.upperBound + 1, month: 1))
        XCTAssertEqual(timelineVM.visibleMonth, july2025)

        // Return visible month to selected day's month.
        timelineVM.returnToSelectedDayMonth()
        XCTAssertEqual(timelineVM.visibleMonth, dec2026)
        XCTAssertEqual(timelineVM.selectedDay, day26)

        // Select an empty day (2026-12-27): no records, no fabricated photo, cleanly returnable.
        timelineVM.selectDay(day27)
        await photoVM.loadCalendarDayPhotoIfNeeded(for: day27, dayEntries: timelineVM.entries(for: day27))
        XCTAssertEqual(timelineVM.selectedDay, day27)
        XCTAssertTrue(timelineVM.dayEntries.isEmpty)
        XCTAssertEqual(photoVM.visiblePhotoCount(for: day27), 0)
        XCTAssertEqual(photoVM.calendarDayPhotoState(for: day27), .none)
        XCTAssertNil(photoVM.calendarDayPhotoState(for: day27).thumbnailData)

        timelineVM.returnFromEmptyDay()
        XCTAssertEqual(timelineVM.selectedDay, day26)
        XCTAssertEqual(timelineVM.visibleMonth, dec2026)
        XCTAssertEqual(timelineVM.dayEntries.count, 1)
    }

    // MARK: - Free Exploration Counterexample: cross-year, leap day, timezone, hidden day w/ text, photo-only day

    @MainActor
    func testFreeExploration_LeapDayTimezoneHiddenPhotoDayWithTextAndPhotoOnlyDay() async throws {
        let newYork = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let nyClock = CalendarPhotoFixedClock(
            date: try calendarDate(2026, 1, 1, 10, 0, timeZone: newYork),
            timeZone: newYork
        )
        let storeURL = tempDir.appendingPathComponent("pa30-explore.sqlite")
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: nyClock)

        let leapDay = EventCalendarDay(year: 2024, month: 2, day: 29)
        let nyDec31 = EventCalendarDay(year: 2025, month: 12, day: 31)
        let nyJan01 = EventCalendarDay(year: 2026, month: 1, day: 1)

        // Pure-date record on leap day 2024-02-29 (must never fabricate 00:00).
        let leapEntry = try store.saveCapture(
            rawText: "闰日纯日期记录",
            requestId: "explore-leap",
            occurrence: .dateOnly(leapDay)
        ).entry
        XCTAssertNil(leapEntry.occurredAt)
        XCTAssertFalse(leapEntry.fullOccurredText.contains("00:00"))

        // Text record on 2025-12-31 in New York (where we will hide its photo).
        _ = try store.saveCapture(
            rawText: "跨年夜文字记录（照片将隐藏）",
            requestId: "explore-ny-dec31",
            occurrence: .instant(try calendarDate(2025, 12, 31, 21, 0, timeZone: newYork))
        )

        let leapThumb = PhotoTestImages.solidPNG(color: .systemPurple)
        let dec31Thumb = PhotoTestImages.solidPNG(color: .systemRed)
        // Shanghai 2026-01-01 09:00 is New York 2025-12-31 20:00 (still Dec 31 in NY local timezone!).
        // Shanghai 2026-01-02 01:00 is New York 2026-01-01 12:00 (Jan 1 in NY, photo-only day with 0 text records).
        let fake = CalendarFakePhotoLibrary(
            state: .authorized,
            assets: [
                PhotoAssetCandidate(
                    localIdentifier: "leap-photo",
                    creationDate: try calendarDate(2024, 2, 29, 14, 0, timeZone: newYork),
                    pixelWidth: 640,
                    pixelHeight: 480
                ),
                PhotoAssetCandidate(
                    localIdentifier: "cross-tz-dec31",
                    creationDate: try calendarDate(2026, 1, 1, 9, 0, timeZone: shanghai),
                    pixelWidth: 640,
                    pixelHeight: 480
                ),
                PhotoAssetCandidate(
                    localIdentifier: "photo-only-jan01",
                    creationDate: try calendarDate(2026, 1, 2, 1, 0, timeZone: shanghai),
                    pixelWidth: 640,
                    pixelHeight: 480
                ),
                PhotoAssetCandidate(
                    localIdentifier: "missing-date-photo",
                    creationDate: nil,
                    pixelWidth: 640,
                    pixelHeight: 480
                )
            ],
            thumbnails: [
                "leap-photo": leapThumb,
                "cross-tz-dec31": dec31Thumb,
                "photo-only-jan01": PhotoTestImages.checkerboardPNG()
            ]
        )

        let timelineVM = TimelineViewModel(store: store, clock: nyClock)
        XCTAssertTrue(timelineVM.loadEntries())
        let photoVM = PhotoReviewViewModel(store: store, photoLibrary: fake, clock: nyClock)
        _ = await photoVM.loadCalendarPhotosIfNeeded()

        // Leap month Feb 2024 marks 2024-02-29 for both photo and pure-date record.
        let feb2024 = EventMonth(year: 2024, month: 2)
        XCTAssertEqual(feb2024.days.count, 29)
        XCTAssertEqual(visiblePhotoDays(in: feb2024, using: photoVM), [leapDay])
        XCTAssertEqual(visibleRecordDays(in: feb2024, using: timelineVM), [leapDay])

        // Dec 2025 in NY gets the cross-timezone Shanghai 2026-01-01 09:00 photo!
        let dec2025 = EventMonth(year: 2025, month: 12)
        XCTAssertEqual(visiblePhotoDays(in: dec2025, using: photoVM), [nyDec31])
        await photoVM.loadCalendarDayPhotoIfNeeded(for: nyDec31, dayEntries: timelineVM.entries(for: nyDec31))
        XCTAssertTrue(photoVM.calendarDayPhotoState(for: nyDec31).isVisible)

        // Hide the photo on 2025-12-31: photo marker & day photo disappear, text record survives!
        XCTAssertTrue(photoVM.hideDay(nyDec31))
        XCTAssertEqual(photoVM.visiblePhotoCount(for: nyDec31), 0)
        XCTAssertTrue(visiblePhotoDays(in: dec2025, using: photoVM).isEmpty)
        XCTAssertEqual(photoVM.calendarDayPhotoState(for: nyDec31), .none)
        XCTAssertEqual(timelineVM.count(for: nyDec31), 1)
        XCTAssertEqual(timelineVM.entries(for: nyDec31).map(\.rawText), ["跨年夜文字记录（照片将隐藏）"])

        // Photo-only day 2026-01-01 (0 text records) is marked as photo day and loads representative photo.
        let jan2026 = EventMonth(year: 2026, month: 1)
        XCTAssertEqual(visiblePhotoDays(in: jan2026, using: photoVM), [nyJan01])
        XCTAssertTrue(visibleRecordDays(in: jan2026, using: timelineVM).isEmpty)
        await photoVM.loadCalendarDayPhotoIfNeeded(for: nyJan01, dayEntries: [])
        guard case .recommended(let janRec, let janData, let janCount) = photoVM.calendarDayPhotoState(for: nyJan01) else {
            return XCTFail("Photo-only day should show representative photo")
        }
        XCTAssertEqual(janRec.photoLocalIdentifier, "photo-only-jan01")
        XCTAssertEqual(janCount, 1)
        XCTAssertNotNil(janData)

        // Privacy wipe clears calendar photo index as well.
        photoVM.resetAfterPrivacyWipe()
        XCTAssertTrue(visiblePhotoDays(in: jan2026, using: photoVM).isEmpty)
        XCTAssertEqual(photoVM.calendarDayPhotoState(for: nyJan01), .none)
    }

    // MARK: - Review Fix Regression Tests

    @MainActor
    func testReviewFix_TwoConsecutiveEmptyDaysReturnToLastNonEmptyDay() throws {
        let storeURL = tempDir.appendingPathComponent("pa30-empty-return.sqlite")
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        _ = try store.saveCapture(
            rawText: "非空日记录",
            requestId: "pa30-empty-return-26",
            occurrence: .instant(try calendarDate(2026, 12, 26, 12, 34, timeZone: shanghai))
        )
        let day28 = EventCalendarDay(year: 2026, month: 12, day: 28)
        let timelineVM = TimelineViewModel(store: store, clock: clock)
        XCTAssertTrue(timelineVM.loadEntries())
        XCTAssertEqual(timelineVM.selectedDay, day26)

        // Two consecutive empty days return to the last non-empty day (day26), never ping-ponging to day27.
        timelineVM.selectDay(day27)
        timelineVM.selectDay(day28)
        XCTAssertEqual(timelineVM.emptyDayReturnTarget, day26)
        timelineVM.returnFromEmptyDay()
        XCTAssertEqual(timelineVM.selectedDay, day26, "连续点两个空日后返回应回到上一个非空日 2026-12-26，而不是空日 2026-12-27")

        // Departing a photo-only day (0 text records, departingDayHasPhotos == true) also records it as non-empty.
        timelineVM.selectDay(day25)
        timelineVM.selectDay(day27, departingDayHasPhotos: true)
        timelineVM.selectDay(day28, departingDayHasPhotos: false)
        XCTAssertEqual(timelineVM.emptyDayReturnTarget, day25)
        timelineVM.returnFromEmptyDay()
        XCTAssertEqual(timelineVM.selectedDay, day25)
    }

    @MainActor
    func testReviewFix_LoadReviewClearsThumbnailsAndStateKeyReloadRestoresThumbnail() async throws {
        let storeURL = tempDir.appendingPathComponent("pa30-review-return-thumb.sqlite")
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        _ = try store.saveCapture(
            rawText: "验证 loadReview 后缩略图恢复",
            requestId: "pa30-review-return-26",
            occurrence: .instant(try calendarDate(2026, 12, 26, 12, 34, timeZone: shanghai))
        )
        let thumb26 = PhotoTestImages.solidPNG(color: .systemIndigo)
        let fake = CalendarFakePhotoLibrary(
            state: .authorized,
            assets: [
                PhotoAssetCandidate(
                    localIdentifier: "day26-photo",
                    creationDate: try calendarDate(2026, 12, 26, 12, 30, timeZone: shanghai),
                    pixelWidth: 640,
                    pixelHeight: 480
                )
            ],
            thumbnails: ["day26-photo": thumb26]
        )

        let timelineVM = TimelineViewModel(store: store, clock: clock)
        XCTAssertTrue(timelineVM.loadEntries())
        let photoVM = PhotoReviewViewModel(store: store, photoLibrary: fake, clock: clock)

        _ = await photoVM.loadCalendarPhotosIfNeeded()
        await photoVM.loadCalendarDayPhotoIfNeeded(for: day26, dayEntries: timelineVM.entries(for: day26))
        let loadedState = photoVM.calendarDayPhotoState(for: day26)
        XCTAssertEqual(loadedState.thumbnailData, thumb26)
        XCTAssertFalse(loadedState.needsLoad)

        // Simulates navigating to ReviewScreen, which invokes loadReview() and clears `thumbnails = [:]`.
        let reloaded = await photoVM.loadReview()
        XCTAssertTrue(reloaded)
        let clearedState = photoVM.calendarDayPhotoState(for: day26)
        XCTAssertNil(clearedState.thumbnailData)
        XCTAssertTrue(clearedState.needsLoad)
        XCTAssertNotEqual(clearedState.stateKey, loadedState.stateKey, "stateKey 必须变化以便 TimelineScreen .task(id:) 立即重拉缩略图")

        // Reloading calendar day photo restores thumbnail data and non-nil stateKey.
        await photoVM.loadCalendarDayPhotoIfNeeded(for: day26, dayEntries: timelineVM.entries(for: day26))
        let restoredState = photoVM.calendarDayPhotoState(for: day26)
        XCTAssertEqual(restoredState.thumbnailData, thumb26)
        XCTAssertFalse(restoredState.needsLoad)
        XCTAssertEqual(restoredState.stateKey, loadedState.stateKey)
    }
}
