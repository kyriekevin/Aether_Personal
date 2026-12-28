import XCTest
import SwiftUI
import UIKit
import QuartzCore
import CryptoKit
import PersonalCore
@testable import Personal

private struct PhotoCalendarPerfFixedClock: TimelineClock {
    let date: Date
    let timeZone: TimeZone

    func now() -> Date { date }
    func currentTimeZone() -> TimeZone { timeZone }
}

private final class PhotoCalendarPerfSyntheticLibrary: PhotoLibraryProviding, @unchecked Sendable {
    let assets: [PhotoAssetCandidate]
    private let variants: [Data]
    private let lock = NSLock()
    private var storedFetchCount = 0
    private var storedThumbnailCount = 0

    init(assets: [PhotoAssetCandidate], variants: [Data]) {
        self.assets = assets
        self.variants = variants
    }

    private func withLock<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    var fetchCount: Int { withLock { storedFetchCount } }
    var thumbnailCount: Int { withLock { storedThumbnailCount } }

    func authorizationState() -> PhotoAuthorizationState { .authorized }
    func requestAuthorization() async -> PhotoAuthorizationState { .authorized }

    func fetchPhotoCandidates() async throws -> [PhotoAssetCandidate] {
        withLock { storedFetchCount += 1 }
        return assets
    }

    func loadThumbnailData(
        forLocalIdentifier localIdentifier: String,
        targetPixelSize: Int
    ) async throws -> Data? {
        withLock { storedThumbnailCount += 1 }
        let idx = abs(localIdentifier.hashValue) % max(1, variants.count)
        return variants[idx]
    }
}

private final class PhotoCalendarCountingPhotoKitLibrary: PhotoLibraryProviding, @unchecked Sendable {
    private let underlying = PhotoKitPhotoLibrary()
    private let lock = NSLock()
    private var storedFetchCount = 0
    private var storedThumbnailCount = 0

    private func withLock<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    var fetchCount: Int { withLock { storedFetchCount } }
    var thumbnailCount: Int { withLock { storedThumbnailCount } }

    func authorizationState() -> PhotoAuthorizationState {
        underlying.authorizationState()
    }

    func requestAuthorization() async -> PhotoAuthorizationState {
        await underlying.requestAuthorization()
    }

    func fetchPhotoCandidates() async throws -> [PhotoAssetCandidate] {
        withLock { storedFetchCount += 1 }
        return try await underlying.fetchPhotoCandidates()
    }

    func loadThumbnailData(
        forLocalIdentifier localIdentifier: String,
        targetPixelSize: Int
    ) async throws -> Data? {
        withLock { storedThumbnailCount += 1 }
        return try await underlying.loadThumbnailData(
            forLocalIdentifier: localIdentifier,
            targetPixelSize: targetPixelSize
        )
    }
}

final class PhotoCalendarPerfTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("personal-pa30-perf-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    // AC5 (PA-30, synthetic seam regression): Release build, real mounted TimelineScreen in
    // UIWindow + UIHostingController, 10,000 synthetic text records + 5,000 synthetic photos,
    // calendar expanded, switching months to first-screen photo markers rendered,
    // 5 warmups + 30 measured runs, 29th sorted sample (1-indexed) = P95 <= 350 ms, 0 failures.
    @MainActor
    func testAC5_PA30_ReleaseMonthSwitchToFirstScreenPhotoMarkersP95With10000RecordsAnd5000Photos() async throws {
        #if DEBUG
        XCTFail("PA-30 AC5 benchmark must run in Release configuration")
        #else
        let tz = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = tz
        var comps = DateComponents()
        comps.calendar = calendar
        comps.timeZone = tz
        comps.year = 2026
        comps.month = 12
        comps.day = 26
        comps.hour = 12
        comps.minute = 34
        let baseDate = try XCTUnwrap(comps.date)
        let clock = PhotoCalendarPerfFixedClock(date: baseDate, timeZone: tz)

        let recordCount = 10_000
        let photoCount = 5_000
        let warmupCount = 5
        let measuredCount = 30
        let storeURL = tempDir.appendingPathComponent("personal-pa30-perf-10k-5k.sqlite")

        // Seed 5,000 synthetic photos across all 12 months of 2026 (distinct day patterns per month).
        var assets: [PhotoAssetCandidate] = []
        assets.reserveCapacity(photoCount)
        for i in 0..<photoCount {
            let month = (i % 12) + 1
            let daySlot = (i / 12) % 14
            let day = min(28, 1 + daySlot * 2 + (month % 2))
            var photoComps = DateComponents()
            photoComps.calendar = calendar
            photoComps.timeZone = tz
            photoComps.year = 2026
            photoComps.month = month
            photoComps.day = day
            photoComps.hour = (i % 18) + 6
            photoComps.minute = i % 60
            let creationDate = try XCTUnwrap(photoComps.date)
            assets.append(
                PhotoAssetCandidate(
                    localIdentifier: String(format: "pa30-synth-photo-%05d", i),
                    creationDate: creationDate,
                    pixelWidth: 640,
                    pixelHeight: 480,
                    isFavorite: false
                )
            )
        }
        let variants = (0..<4).map { PhotoTestImages.variantPNG(variant: $0, width: 128, height: 96) }
        let photoLibrary = PhotoCalendarPerfSyntheticLibrary(assets: assets, variants: variants)

        var warmupMs: [Double] = []
        var measuredMs: [Double] = []
        var failureCount = 0
        var renderedVisibleCount = 0
        var windowSizeText = "0x0"

        do {
            let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
            for i in 0..<recordCount {
                let month = (i % 12) + 1
                let day = ((i / 12) % 25) + 1
                var entryComps = DateComponents()
                entryComps.calendar = calendar
                entryComps.timeZone = tz
                entryComps.year = 2026
                entryComps.month = month
                entryComps.day = day
                entryComps.hour = (i % 16) + 7
                entryComps.minute = (i / 16) % 60
                entryComps.second = i % 60
                let occurred = try XCTUnwrap(entryComps.date)
                _ = try store.saveCapture(
                    rawText: "合成记录 #\(i + 1)：照片日历月份切换性能样本",
                    requestId: "pa30-perf-rec-\(i + 1)",
                    occurrence: .instant(occurred)
                )
            }

            let timelineVM = TimelineViewModel(store: store, clock: clock)
            XCTAssertTrue(timelineVM.loadEntries())
            XCTAssertEqual(timelineVM.entries.count, recordCount)
            timelineVM.toggleCalendar()
            XCTAssertTrue(timelineVM.isCalendarExpanded)

            let photoVM = PhotoReviewViewModel(store: store, photoLibrary: photoLibrary, clock: clock)
            let loadedPhotos = await photoVM.loadCalendarPhotosIfNeeded()
            XCTAssertTrue(loadedPhotos)
            XCTAssertEqual(photoLibrary.assets.count, photoCount)

            let screen = TimelineScreen(viewModel: timelineVM, photoReviewViewModel: photoVM)
            let hostingController = UIHostingController(rootView: screen)
            let window: UIWindow
            if let activeScene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive })
                ?? UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
                window = UIWindow(windowScene: activeScene)
            } else {
                window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
            }
            window.rootViewController = hostingController
            window.makeKeyAndVisible()
            defer {
                window.isHidden = true
                window.rootViewController = nil
                CATransaction.flush()
            }

            hostingController.view.setNeedsLayout()
            window.layoutIfNeeded()
            CATransaction.flush()
            try? await Task.sleep(nanoseconds: 50_000_000)
            window.layoutIfNeeded()
            CATransaction.flush()

            XCTAssertGreaterThan(hostingController.view.bounds.width, 0)
            XCTAssertGreaterThan(hostingController.view.bounds.height, 0)
            windowSizeText = "\(Int(hostingController.view.bounds.width))x\(Int(hostingController.view.bounds.height))"

            let initialSelectedDay = timelineVM.selectedDay
            let targetMonths = [
                EventMonth(year: 2026, month: 11),
                EventMonth(year: 2026, month: 10)
            ]
            XCTAssertTrue(targetMonths[0].days.contains { photoVM.visiblePhotoCount(for: $0) > 0 })
            XCTAssertTrue(targetMonths[1].days.contains { photoVM.visiblePhotoCount(for: $0) > 0 })

            let continuousClock = ContinuousClock()
            let rendererFormat = UIGraphicsImageRendererFormat()
            rendererFormat.scale = 1.0
            let renderer = UIGraphicsImageRenderer(bounds: window.bounds, format: rendererFormat)
            var previousDigest: SHA256.Digest?

            timelineVM.jumpToMonth(EventMonth(year: 2026, month: 12))
            window.layoutIfNeeded()
            CATransaction.flush()
            await Task.yield()

            for runIndex in 0..<(warmupCount + measuredCount) {
                let targetMonth = targetMonths[runIndex % targetMonths.count]
                let delta = (targetMonth.year - timelineVM.visibleMonth.year) * 12
                    + (targetMonth.month - timelineVM.visibleMonth.month)

                let start = continuousClock.now
                timelineVM.shiftVisibleMonth(by: delta)
                await Task.yield()
                hostingController.view.setNeedsLayout()
                window.layoutIfNeeded()
                CATransaction.flush()
                await Task.yield()
                let renderedImage = renderer.image { _ in
                    window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
                }
                let elapsed = start.duration(to: continuousClock.now)
                let ms = durationMilliseconds(elapsed)

                let markedDays = targetMonth.days.filter { photoVM.visiblePhotoCount(for: $0) > 0 }
                let stateOK = timelineVM.visibleMonth == targetMonth
                    && timelineVM.selectedDay == initialSelectedDay
                    && !markedDays.isEmpty
                let fingerprint = renderedImageFingerprint(
                    image: renderedImage,
                    window: window,
                    hostingController: hostingController
                )
                let renderedOK = fingerprint.ok
                    && fingerprint.digest != nil
                    && fingerprint.digest != previousDigest
                if let digest = fingerprint.digest {
                    previousDigest = digest
                }

                if stateOK && renderedOK {
                    renderedVisibleCount += 1
                } else {
                    failureCount += 1
                }

                if runIndex < warmupCount {
                    warmupMs.append(ms)
                } else {
                    measuredMs.append(ms)
                }
            }
        }

        try? await Task.sleep(nanoseconds: 50_000_000)

        let sorted = measuredMs.sorted()
        let p95Ms = sorted[28]
        let minMs = sorted.first ?? -1
        let medianMs = (sorted[14] + sorted[15]) / 2.0
        let maxMs = sorted.last ?? -1
        let warmupList = warmupMs.map { String(format: "%.3f", $0) }.joined(separator: ", ")
        let rawList = measuredMs.map { String(format: "%.3f", $0) }.joined(separator: ", ")
        let sortedList = sorted.map { String(format: "%.3f", $0) }.joined(separator: ", ")

        print("""
        PA30_PERF_REPORT_BEGIN
        build_config=Release
        mounted_ui=TimelineScreen(UIWindow+UIHostingController)
        window_size=\(windowSizeText)
        seed_records=\(recordCount)
        seed_photos=\(photoCount)
        warmup_count=\(warmupCount)
        measured_count=\(measuredCount)
        rendered_ui_visible_runs=\(renderedVisibleCount)/\(warmupCount + measuredCount)
        failures=\(failureCount)
        photo_fetch_calls_total=\(photoLibrary.fetchCount)
        min_ms=\(String(format: "%.3f", minMs))
        median_ms=\(String(format: "%.3f", medianMs))
        p95_rank29_ms=\(String(format: "%.3f", p95Ms))
        max_ms=\(String(format: "%.3f", maxMs))
        warmup_ms=[\(warmupList)]
        raw_samples_ms=[\(rawList)]
        sorted_samples_ms=[\(sortedList)]
        PA30_PERF_REPORT_END
        """)

        XCTAssertEqual(renderedVisibleCount, warmupCount + measuredCount, "Rendered month photo markers must update every run")
        XCTAssertEqual(failureCount, 0, "Zero month-switch runs may fail during benchmark")
        XCTAssertLessThanOrEqual(p95Ms, 350.0, "P95 month-switch to first-screen photo markers must be <= 350 ms (actual: \(p95Ms) ms)")
        #endif
    }

    // AC5 (PA-30) through the REAL PhotoKitPhotoLibrary path: dedicated simulator (`Personal-PA29-Real`)
    // seeded with ONLY 5,000 synthetic JPEGs (zero stock assets) + 10,000 local SQLite records,
    // Release build, real mounted TimelineScreen, 5 warmups + 30 measured month switches,
    // 29th sorted sample (1-indexed) = P95 <= 350 ms, 0 failures.
    // Gated behind TEST_RUNNER_PA30_RUN_REAL_PHOTOKIT_PERF=1 so default verify-ios skips cleanly.
    @MainActor
    func testAC5_PA30_RealPhotoKit_ReleaseMonthSwitchToFirstScreenPhotoMarkersP95With10000RecordsAnd5000Photos() async throws {
        let env = ProcessInfo.processInfo.environment
        let enabled = env["PA30_RUN_REAL_PHOTOKIT_PERF"] == "1"
            || env["TEST_RUNNER_PA30_RUN_REAL_PHOTOKIT_PERF"] == "1"
        try XCTSkipUnless(
            enabled,
            "PA-30 real PhotoKit AC5 perf runs only with TEST_RUNNER_PA30_RUN_REAL_PHOTOKIT_PERF=1 on Personal-PA29-Real"
        )
        #if DEBUG
        XCTFail("PA-30 real PhotoKit AC5 benchmark must run in Release configuration")
        #else
        let tz = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = tz
        var comps = DateComponents()
        comps.calendar = calendar
        comps.timeZone = tz
        comps.year = 2026
        comps.month = 12
        comps.day = 26
        comps.hour = 12
        comps.minute = 34
        let baseDate = try XCTUnwrap(comps.date)
        let clock = PhotoCalendarPerfFixedClock(date: baseDate, timeZone: tz)
        let targetPhotoDay = EventCalendarDay(year: 2026, month: 12, day: 26)

        let photoLibrary = PhotoCalendarCountingPhotoKitLibrary()
        let authState = photoLibrary.authorizationState()
        XCTAssertTrue(
            authState.isAuthorized,
            "Photo access must be granted on Personal-PA29-Real before running (state: \(authState.rawValue))"
        )
        let preconditionAssets = try await photoLibrary.fetchPhotoCandidates()
        XCTAssertEqual(
            preconditionAssets.count,
            5_000,
            "Personal-PA29-Real must contain ONLY the 5,000 synthetic photos (found \(preconditionAssets.count))"
        )
        XCTAssertEqual(Set(preconditionAssets.map(\.localIdentifier)).count, 5_000)

        let recordCount = 10_000
        let warmupCount = 5
        let measuredCount = 30
        let storeURL = tempDir.appendingPathComponent("personal-pa30-real-photokit-10k-5k.sqlite")

        var warmupMs: [Double] = []
        var measuredMs: [Double] = []
        var failureCount = 0
        var renderedVisibleCount = 0
        var windowSizeText = "0x0"

        do {
            let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
            for i in 0..<recordCount {
                let month = (i % 12) + 1
                let day = ((i / 12) % 25) + 1
                var entryComps = DateComponents()
                entryComps.calendar = calendar
                entryComps.timeZone = tz
                entryComps.year = 2026
                entryComps.month = month
                entryComps.day = day
                entryComps.hour = (i % 16) + 7
                entryComps.minute = (i / 16) % 60
                entryComps.second = i % 60
                let occurred = try XCTUnwrap(entryComps.date)
                _ = try store.saveCapture(
                    rawText: "合成记录 #\(i + 1)：真实 PhotoKit 照片日历换月性能",
                    requestId: "pa30-real-perf-rec-\(i + 1)",
                    occurrence: .instant(occurred)
                )
            }

            let timelineVM = TimelineViewModel(store: store, clock: clock)
            XCTAssertTrue(timelineVM.loadEntries())
            XCTAssertEqual(timelineVM.entries.count, recordCount)
            timelineVM.toggleCalendar()
            XCTAssertTrue(timelineVM.isCalendarExpanded)

            let photoVM = PhotoReviewViewModel(store: store, photoLibrary: photoLibrary, clock: clock)
            let loadedPhotos = await photoVM.loadCalendarPhotosIfNeeded()
            XCTAssertTrue(loadedPhotos)
            XCTAssertEqual(photoVM.visiblePhotoCount(for: targetPhotoDay), 5_000)

            let screen = TimelineScreen(viewModel: timelineVM, photoReviewViewModel: photoVM)
            let hostingController = UIHostingController(rootView: screen)
            let window: UIWindow
            if let activeScene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive })
                ?? UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
                window = UIWindow(windowScene: activeScene)
            } else {
                window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
            }
            window.rootViewController = hostingController
            window.makeKeyAndVisible()
            defer {
                window.isHidden = true
                window.rootViewController = nil
                CATransaction.flush()
            }

            hostingController.view.setNeedsLayout()
            window.layoutIfNeeded()
            CATransaction.flush()
            try? await Task.sleep(nanoseconds: 100_000_000)
            window.layoutIfNeeded()
            CATransaction.flush()

            XCTAssertGreaterThan(hostingController.view.bounds.width, 0)
            XCTAssertGreaterThan(hostingController.view.bounds.height, 0)
            windowSizeText = "\(Int(hostingController.view.bounds.width))x\(Int(hostingController.view.bounds.height))"

            let initialSelectedDay = timelineVM.selectedDay
            let nov2026 = EventMonth(year: 2026, month: 11)
            let dec2026 = EventMonth(year: 2026, month: 12)
            let targetMonths = [nov2026, dec2026]

            let continuousClock = ContinuousClock()
            let rendererFormat = UIGraphicsImageRendererFormat()
            rendererFormat.scale = 1.0
            let renderer = UIGraphicsImageRenderer(bounds: window.bounds, format: rendererFormat)
            var previousDigest: SHA256.Digest?

            // Start on Oct 2026 so first run switches to Nov 2026, then alternates Dec <-> Nov.
            timelineVM.jumpToMonth(EventMonth(year: 2026, month: 10))
            window.layoutIfNeeded()
            CATransaction.flush()
            await Task.yield()

            for runIndex in 0..<(warmupCount + measuredCount) {
                let targetMonth = targetMonths[runIndex % targetMonths.count]
                let delta = (targetMonth.year - timelineVM.visibleMonth.year) * 12
                    + (targetMonth.month - timelineVM.visibleMonth.month)

                let start = continuousClock.now
                timelineVM.shiftVisibleMonth(by: delta)
                await Task.yield()
                hostingController.view.setNeedsLayout()
                window.layoutIfNeeded()
                CATransaction.flush()
                await Task.yield()
                let renderedImage = renderer.image { _ in
                    window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
                }
                let elapsed = start.duration(to: continuousClock.now)
                let ms = durationMilliseconds(elapsed)

                let decPhotoCheck = targetMonth != dec2026 || photoVM.visiblePhotoCount(for: targetPhotoDay) == 5_000
                let stateOK = timelineVM.visibleMonth == targetMonth
                    && timelineVM.selectedDay == initialSelectedDay
                    && decPhotoCheck
                let fingerprint = renderedImageFingerprint(
                    image: renderedImage,
                    window: window,
                    hostingController: hostingController
                )
                let renderedOK = fingerprint.ok
                    && fingerprint.digest != nil
                    && fingerprint.digest != previousDigest
                if let digest = fingerprint.digest {
                    previousDigest = digest
                }

                if stateOK && renderedOK {
                    renderedVisibleCount += 1
                } else {
                    failureCount += 1
                }

                if runIndex < warmupCount {
                    warmupMs.append(ms)
                } else {
                    measuredMs.append(ms)
                }
            }
        }

        try? await Task.sleep(nanoseconds: 50_000_000)

        let sorted = measuredMs.sorted()
        let p95Ms = sorted[28]
        let minMs = sorted.first ?? -1
        let medianMs = (sorted[14] + sorted[15]) / 2.0
        let maxMs = sorted.last ?? -1
        let warmupList = warmupMs.map { String(format: "%.3f", $0) }.joined(separator: ", ")
        let rawList = measuredMs.map { String(format: "%.3f", $0) }.joined(separator: ", ")
        let sortedList = sorted.map { String(format: "%.3f", $0) }.joined(separator: ", ")

        print("""
        PA30_REAL_PHOTOKIT_PERF_REPORT_BEGIN
        build_config=Release
        photo_library=PhotoKitPhotoLibrary(real PHAsset/PHImageManager)
        mounted_ui=TimelineScreen(UIWindow+UIHostingController)
        window_size=\(windowSizeText)
        seed_records=\(recordCount)
        seed_photos=\(preconditionAssets.count)
        warmup_count=\(warmupCount)
        measured_count=\(measuredCount)
        rendered_ui_visible_runs=\(renderedVisibleCount)/\(warmupCount + measuredCount)
        failures=\(failureCount)
        photo_fetch_calls_total=\(photoLibrary.fetchCount)
        min_ms=\(String(format: "%.3f", minMs))
        median_ms=\(String(format: "%.3f", medianMs))
        p95_rank29_ms=\(String(format: "%.3f", p95Ms))
        max_ms=\(String(format: "%.3f", maxMs))
        warmup_ms=[\(warmupList)]
        raw_samples_ms=[\(rawList)]
        sorted_samples_ms=[\(sortedList)]
        PA30_REAL_PHOTOKIT_PERF_REPORT_END
        """)

        XCTAssertEqual(renderedVisibleCount, warmupCount + measuredCount, "Rendered month photo markers must update every run")
        XCTAssertEqual(failureCount, 0, "Zero real-PhotoKit month-switch runs may fail during benchmark")
        XCTAssertLessThanOrEqual(p95Ms, 350.0, "Real-PhotoKit P95 month-switch must be <= 350 ms (actual: \(p95Ms) ms)")
        #endif
    }
}
