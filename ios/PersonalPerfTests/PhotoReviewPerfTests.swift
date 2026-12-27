import XCTest
import SwiftUI
import UIKit
import QuartzCore
import CryptoKit
import PersonalCore
@testable import Personal

private struct PhotoPerfFixedClock: TimelineClock {
    let date: Date
    let timeZone: TimeZone

    func now() -> Date { date }
    func currentTimeZone() -> TimeZone { timeZone }
}

private final class PerfSyntheticPhotoLibrary: PhotoLibraryProviding, @unchecked Sendable {
    let assets: [PhotoAssetCandidate]
    private let thumbnailsByIdentifier: [String: Data]
    private let lock = NSLock()
    private var storedFetchCount = 0
    private var storedThumbnailCount = 0

    init(assets: [PhotoAssetCandidate], variants: [Data]) {
        self.assets = assets
        var map: [String: Data] = [:]
        map.reserveCapacity(assets.count)
        for (index, asset) in assets.enumerated() {
            map[asset.localIdentifier] = variants[index % variants.count]
        }
        self.thumbnailsByIdentifier = map
    }

    private func withLock<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    var fetchCount: Int {
        withLock { storedFetchCount }
    }

    var thumbnailCount: Int {
        withLock { storedThumbnailCount }
    }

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
        return thumbnailsByIdentifier[localIdentifier]
    }
}

final class PhotoReviewPerfTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("personal-pa29-perf-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    private func makeSyntheticImage(variant: Int) -> Data {
        let size = CGSize(width: 640, height: 480)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            switch variant % 4 {
            case 0:
                UIColor.systemBlue.setFill()
                context.fill(CGRect(origin: .zero, size: size))
            case 1:
                UIColor.white.setFill()
                context.fill(CGRect(origin: .zero, size: size))
                UIColor.black.setFill()
                for row in 0..<(Int(size.height) / 12) {
                    for column in 0..<(Int(size.width) / 12) where (row + column) % 2 == 0 {
                        context.fill(CGRect(x: column * 12, y: row * 12, width: 12, height: 12))
                    }
                }
            case 2:
                for index in 0..<12 {
                    let hue = CGFloat(index) / 12.0
                    UIColor(hue: hue, saturation: 0.7, brightness: 0.9, alpha: 1).setFill()
                    context.fill(CGRect(x: 0, y: CGFloat(index) * 40, width: 640, height: 40))
                }
            default:
                UIColor.systemTeal.setFill()
                context.fill(CGRect(origin: .zero, size: size))
                UIColor.systemOrange.setFill()
                context.fill(CGRect(x: 160, y: 120, width: 320, height: 240))
            }
        }
        return image.pngData() ?? Data()
    }

    // AC5 (PA-29): Release build, real mounted ReviewScreen in UIWindow + UIHostingController,
    // fixed 5,000-photo synthetic library, 5 warmups + 30 measured runs, 29th sorted sample
    // (1-indexed) = P95 <= 1.5 s from opening the review page (generating the day's representative
    // photo) to the photo card with image + reason visibly rendered. Failures/timeouts count.
    @MainActor
    func testAC5_PA29_ReleaseGenerateAndDisplayDailyRepresentativePhotoP95With5000SyntheticPhotos() async throws {
        #if DEBUG
        XCTFail("PA-29 AC5 benchmark must run in Release configuration")
        #else
        let tz = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        var components = DateComponents()
        components.calendar = Calendar(identifier: .gregorian)
        components.timeZone = tz
        components.year = 2026
        components.month = 12
        components.day = 26
        components.hour = 12
        components.minute = 34
        let baseDate = try XCTUnwrap(components.date)
        let clock = PhotoPerfFixedClock(date: baseDate, timeZone: tz)

        var dayStartComponents = components
        dayStartComponents.hour = 0
        dayStartComponents.minute = 0
        let dayStart = try XCTUnwrap(dayStartComponents.date)

        let photoCount = 5_000
        let warmupCount = 5
        let measuredCount = 30
        let targetDay = EventCalendarDay(year: 2026, month: 12, day: 26)
        let variants = (0..<8).map { makeSyntheticImage(variant: $0) }

        var assets: [PhotoAssetCandidate] = []
        assets.reserveCapacity(photoCount)
        for index in 0..<photoCount {
            let creationDate = dayStart.addingTimeInterval(Double(index) * (86_400.0 / Double(photoCount)))
            assets.append(
                PhotoAssetCandidate(
                    localIdentifier: String(format: "synthetic-photo-%05d", index),
                    creationDate: creationDate,
                    pixelWidth: 640,
                    pixelHeight: 480,
                    isFavorite: false
                )
            )
        }
        let expectedNearest = try XCTUnwrap(
            assets.min { lhs, rhs in
                let lhsDistance = abs(lhs.creationDate?.timeIntervalSince(baseDate) ?? .infinity)
                let rhsDistance = abs(rhs.creationDate?.timeIntervalSince(baseDate) ?? .infinity)
                return lhsDistance < rhsDistance
            }
        )
        let library = PerfSyntheticPhotoLibrary(assets: assets, variants: variants)

        let storeURL = tempDir.appendingPathComponent("personal-pa29-perf-5000.sqlite")
        var warmupMs: [Double] = []
        var measuredMs: [Double] = []
        var failureCount = 0
        var renderedVisibleCount = 0
        var windowSizeText = "0x0"
        let timeoutSeconds = 3.0

        do {
            let seedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
            _ = try seedStore.saveCapture(
                rawText: "合成记录：5,000 张照片库下的回顾性能",
                requestId: "pa29-perf-entry",
                occurrence: .instant(baseDate)
            )
            XCTAssertEqual(try seedStore.fetchEntries().count, 1)

            let controller = UIViewController()
            let window: UIWindow
            if let activeScene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive })
                ?? UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
                window = UIWindow(windowScene: activeScene)
            } else {
                window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
            }
            window.rootViewController = controller
            window.makeKeyAndVisible()
            defer {
                window.isHidden = true
                window.rootViewController = nil
                CATransaction.flush()
            }
            window.layoutIfNeeded()
            CATransaction.flush()
            XCTAssertGreaterThan(controller.view.bounds.width, 0)
            XCTAssertGreaterThan(controller.view.bounds.height, 0)
            windowSizeText = "\(Int(controller.view.bounds.width))x\(Int(controller.view.bounds.height))"

            let continuousClock = ContinuousClock()
            let rendererFormat = UIGraphicsImageRendererFormat()
            rendererFormat.scale = 1.0
            let renderer = UIGraphicsImageRenderer(bounds: window.bounds, format: rendererFormat)
            let resetStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)

            for runIndex in 1...(warmupCount + measuredCount) {
                try resetStore.clearPhotoRecommendationCache()
                XCTAssertTrue(try resetStore.fetchPhotoRecommendations().isEmpty)

                let viewModel = makeViewModel(storeURL: storeURL, clock: clock, library: library)
                let hostingController = UIHostingController(rootView: ReviewScreen(viewModel: viewModel))
                window.rootViewController = hostingController
                window.makeKeyAndVisible()
                hostingController.view.setNeedsLayout()
                window.layoutIfNeeded()
                CATransaction.flush()

                let beforeImage = renderer.image { _ in
                    window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
                }
                let beforeDigest = Self.pixelDigest(of: beforeImage)

                let start = continuousClock.now
                var reachedState = false
                let deadline = Date().addingTimeInterval(timeoutSeconds)
                while Date() < deadline {
                    try? await Task.sleep(nanoseconds: 1_000_000)
                    if case .recommended(let recommendation, let data) = viewModel.card(for: targetDay)?.photoState,
                       let data, !data.isEmpty,
                       recommendation.photoLocalIdentifier == expectedNearest.localIdentifier,
                       recommendation.reason == "离当天记录最近",
                       let persisted = try? resetStore.fetchPhotoRecommendations(),
                       persisted.contains(where: {
                           $0.day == targetDay && $0.photoLocalIdentifier == expectedNearest.localIdentifier
                       }) {
                        reachedState = true
                        break
                    }
                }

                hostingController.view.setNeedsLayout()
                window.layoutIfNeeded()
                CATransaction.flush()
                try? await Task.sleep(nanoseconds: 1_000_000)
                hostingController.view.setNeedsLayout()
                window.layoutIfNeeded()
                CATransaction.flush()
                let afterImage = renderer.image { _ in
                    window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
                }
                let elapsed = start.duration(to: continuousClock.now)
                let ms = Self.milliseconds(from: elapsed)
                let afterDigest = Self.pixelDigest(of: afterImage)
                let renderedOK = beforeDigest != nil && afterDigest != nil && beforeDigest != afterDigest

                if reachedState && renderedOK {
                    renderedVisibleCount += 1
                } else {
                    failureCount += 1
                }
                if runIndex <= warmupCount {
                    warmupMs.append(ms)
                } else {
                    measuredMs.append(ms)
                }
            }

            // Final readback: exactly one persisted recommendation for the day, pointing at the
            // deterministically selected nearest photo, and the entry is untouched.
            let finalRecommendations = try resetStore.fetchPhotoRecommendations()
            XCTAssertEqual(finalRecommendations.count, 1)
            XCTAssertEqual(finalRecommendations.first?.day, targetDay)
            XCTAssertEqual(finalRecommendations.first?.photoLocalIdentifier, expectedNearest.localIdentifier)
            XCTAssertEqual(finalRecommendations.first?.reason, "离当天记录最近")
            XCTAssertEqual(try resetStore.fetchEntries().count, 1)
        }

        let sorted = measuredMs.sorted()
        let p95Ms = sorted[28]
        let minMs = sorted.first ?? -1
        let medianMs = (sorted[14] + sorted[15]) / 2.0
        let maxMs = sorted.last ?? -1
        let warmupList = warmupMs.map { String(format: "%.3f", $0) }.joined(separator: ", ")
        let rawList = measuredMs.map { String(format: "%.3f", $0) }.joined(separator: ", ")
        let sortedList = sorted.map { String(format: "%.3f", $0) }.joined(separator: ", ")

        print("""
        PA29_PERF_REPORT_BEGIN
        build_config=Release
        mounted_ui=ReviewScreen(UIWindow+UIHostingController)
        window_size=\(windowSizeText)
        seeded_photo_assets=\(photoCount)
        target_day=2026-12-26
        expected_photo_local_identifier=\(expectedNearest.localIdentifier)
        warmup_count=\(warmupCount)
        measured_count=\(measuredCount)
        failures=\(failureCount)
        rendered_ui_visible_runs=\(renderedVisibleCount)/\(warmupCount + measuredCount)
        fetch_calls_total=\(library.fetchCount)
        thumbnail_calls_total=\(library.thumbnailCount)
        min_ms=\(String(format: "%.3f", minMs))
        median_ms=\(String(format: "%.3f", medianMs))
        p95_rank29_ms=\(String(format: "%.3f", p95Ms))
        max_ms=\(String(format: "%.3f", maxMs))
        warmup_ms=[\(warmupList)]
        raw_samples_ms=[\(rawList)]
        sorted_samples_ms=[\(sortedList)]
        PA29_PERF_REPORT_END
        """)

        XCTAssertEqual(failureCount, 0, "Zero generation-to-display runs may fail/timeout during benchmark")
        XCTAssertEqual(renderedVisibleCount, warmupCount + measuredCount)
        XCTAssertLessThanOrEqual(p95Ms, 1_500.0, "P95 representative-photo generation-to-display must be <= 1500 ms (actual: \(p95Ms) ms)")
        #endif
    }

    @MainActor
    private func makeViewModel(
        storeURL: URL,
        clock: any TimelineClock,
        library: PerfSyntheticPhotoLibrary
    ) -> PhotoReviewViewModel {
        PhotoReviewViewModel(
            storeFactory: {
                try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
            },
            photoLibrary: library,
            clock: clock
        )
    }

    @MainActor
    private static func pixelDigest(of image: UIImage) -> SHA256.Digest? {
        guard let cgImage = image.cgImage,
              let data = cgImage.dataProvider?.data as Data?,
              !data.isEmpty else {
            return nil
        }
        let bytes = [UInt8](data)
        if bytes.allSatisfy({ $0 == bytes[0] }) {
            return nil
        }
        return SHA256.hash(data: data)
    }

    private static func milliseconds(from duration: Duration) -> Double {
        let components = duration.components
        return Double(components.seconds) * 1000.0 + Double(components.attoseconds) / 1e15
    }
}
