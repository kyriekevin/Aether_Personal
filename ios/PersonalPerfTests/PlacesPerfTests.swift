import XCTest
import SwiftUI
import UIKit
import QuartzCore
import CryptoKit
import PersonalCore
@testable import Personal

private struct PlacesPerfFixedClock: TimelineClock {
    let date: Date
    let timeZone: TimeZone

    func now() -> Date { date }
    func currentTimeZone() -> TimeZone { timeZone }
}

final class PlacesPerfTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("personal-pa14-perf-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    // AC5: Release configuration, 1,000 pre-seeded synthetic places across 10 cities & all 3
    // statuses in isolated SQLite, real mounted PlacesScreen+NavigationStack in UIWindow +
    // UIHostingController, 5 warmup + 30 measured runs, rank-29 P95 filtering by city & displaying
    // updated list + stats <= 250 ms, failures = 0, timeouts retained.
    @MainActor
    func testAC5_PA14_ReleaseFilterByCityP95With1000SyntheticPlaces() throws {
        #if DEBUG
        XCTFail("PA-14 AC5 benchmark must run in Release configuration")
        #else
        let tz = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        var comps = DateComponents()
        comps.calendar = Calendar(identifier: .gregorian)
        comps.timeZone = tz
        comps.year = 2026
        comps.month = 12
        comps.day = 26
        comps.hour = 12
        comps.minute = 34
        let fixedDate = try XCTUnwrap(comps.date)
        let clock = PlacesPerfFixedClock(date: fixedDate, timeZone: tz)

        let cities = ["上海", "东京", "京都", "大阪", "杭州", "成都", "苏州", "深圳", "北京", "广州"]
        let placesPerCity = 100
        let totalPlaces = cities.count * placesPerCity // 1,000
        let warmupCount = 5
        let measuredCount = 30
        let timeoutMs = 2_000.0
        let storeURL = tempDir.appendingPathComponent("personal-pa14-perf-1000.sqlite")

        var expectedTotalVisited = 0
        do {
            let seedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
            for i in 0..<totalPlaces {
                let city = cities[i % cities.count]
                let created = try seedStore.createPlace(
                    name: "蓝瓶咖啡 #\(i + 1)",
                    city: city,
                    source: PlaceSourceSnapshot(
                        title: "\(city)探店笔记",
                        url: "https://example.local/\(city)/place-\(i + 1)",
                        excerpt: "\(city)合成摘录 #\(i + 1)：手冲咖啡与安静座位",
                        linkMarkedUnavailable: i % 11 == 0
                    )
                )
                let bucket = i % 5
                if bucket == 0 {
                    let year = (i % 2 == 0) ? 2026 : 2025
                    _ = try seedStore.confirmPlaceVisited(
                        id: created.id,
                        visitedDay: EventCalendarDay(year: year, month: (i % 12) + 1, day: (i % 28) + 1)
                    )
                    expectedTotalVisited += 1
                } else if bucket == 1 {
                    _ = try seedStore.cancelPlacePlan(id: created.id)
                }
            }
            XCTAssertEqual(try seedStore.fetchPlaces().count, totalPlaces)
        }

        var warmupMs: [Double] = []
        var measuredMs: [Double] = []
        var failureCount = 0
        var renderedVisibleCount = 0
        var failureNotes: [String] = []
        var windowSizeText = "0x0"

        do {
            let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
            let vm = PlacesViewModel(store: store, clock: clock)
            XCTAssertTrue(vm.loadPlaces())
            XCTAssertEqual(vm.places.count, totalPlaces)
            XCTAssertEqual(vm.visitStats.totalVisitedCount, expectedTotalVisited)

            let screen = PlacesScreen(viewModel: vm)
            let hostingVC = UIHostingController(rootView: NavigationStack { screen })

            let window: UIWindow
            if let activeScene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive })
                ?? UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
                window = UIWindow(windowScene: activeScene)
            } else {
                window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
            }
            window.rootViewController = hostingVC
            window.makeKeyAndVisible()
            defer {
                window.isHidden = true
                window.rootViewController = nil
                CATransaction.flush()
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
            }
            hostingVC.view.setNeedsLayout()
            window.layoutIfNeeded()
            CATransaction.flush()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
            XCTAssertGreaterThan(window.bounds.width, 0)
            XCTAssertGreaterThan(window.bounds.height, 0)
            windowSizeText = "\(Int(window.bounds.width))x\(Int(window.bounds.height))"

            let continuousClock = ContinuousClock()
            let rendererFormat = UIGraphicsImageRendererFormat()
            rendererFormat.scale = 1.0
            let renderer = UIGraphicsImageRenderer(bounds: window.bounds, format: rendererFormat)

            func runIteration(_ index: Int) -> Double {
                autoreleasepool {
                    // Reset to "all cities" before measuring a city filter tap so every run
                    // measures a real full-list -> city-filtered transition and pixel update.
                    _ = screen.performFilterByCity(nil)
                    hostingVC.view.setNeedsLayout()
                    window.layoutIfNeeded()
                    CATransaction.flush()
                    RunLoop.main.run(until: Date())

                    let preImage = renderer.image { _ in
                        window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
                    }
                    let preDigest = preImage.cgImage?.dataProvider?.data.map { SHA256.hash(data: $0 as Data) }

                    let targetCity = cities[index % cities.count]
                    let start = continuousClock.now
                    let filterOK = screen.performFilterByCity(targetCity)
                    hostingVC.view.setNeedsLayout()
                    window.layoutIfNeeded()
                    CATransaction.flush()
                    RunLoop.main.run(until: Date())
                    let renderedImage = renderer.image { _ in
                        window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
                    }
                    let elapsed = start.duration(to: continuousClock.now)
                    let ms = durationMilliseconds(elapsed)

                    let postRender = renderedImageFingerprint(
                        image: renderedImage,
                        window: window,
                        hostingController: hostingVC
                    )
                    let stateOK = filterOK
                        && vm.selectedCity == targetCity
                        && vm.filteredPlaces.count == placesPerCity
                        && vm.filteredPlaces.allSatisfy { $0.city == targetCity }
                        && vm.visitStats.totalVisitedCount == expectedTotalVisited
                    let renderedOK = postRender.ok
                        && postRender.digest != nil
                        && postRender.digest != preDigest

                    if stateOK && renderedOK && ms <= timeoutMs {
                        renderedVisibleCount += 1
                    } else {
                        failureCount += 1
                        if failureNotes.count < 5 {
                            failureNotes.append("iter=\(index) city=\(targetCity) stateOK=\(stateOK) renderedOK=\(renderedOK) ms=\(String(format: "%.3f", ms))")
                        }
                    }
                    return ms
                }
            }

            for index in 0..<(warmupCount + measuredCount) {
                let ms = runIteration(index)
                if index < warmupCount {
                    warmupMs.append(ms)
                } else {
                    measuredMs.append(ms)
                }
            }
        }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))

        let sorted = measuredMs.sorted()
        let p95Ms = sorted[28]
        let minMs = sorted.first ?? -1
        let medianMs = (sorted[14] + sorted[15]) / 2.0
        let maxMs = sorted.last ?? -1
        let warmupList = warmupMs.map { String(format: "%.3f", $0) }.joined(separator: ", ")
        let rawList = measuredMs.map { String(format: "%.3f", $0) }.joined(separator: ", ")
        let sortedList = sorted.map { String(format: "%.3f", $0) }.joined(separator: ", ")
        let failureNoteList = failureNotes.joined(separator: " | ")

        print("""
        PA14_PERF_REPORT_BEGIN
        build_config=Release
        mounted_ui=PlacesScreen+NavigationStack(UIWindow+UIHostingController)
        window_size=\(windowSizeText)
        seed_places=\(totalPlaces)
        cities_count=\(cities.count)
        places_per_city=\(placesPerCity)
        expected_total_visited=\(expectedTotalVisited)
        warmup_count=\(warmupCount)
        measured_count=\(measuredCount)
        timeout_ms=\(Int(timeoutMs))
        rendered_ui_visible_runs=\(renderedVisibleCount)/\(warmupCount + measuredCount)
        failures=\(failureCount)
        failure_notes=\(failureNoteList)
        min_ms=\(String(format: "%.3f", minMs))
        median_ms=\(String(format: "%.3f", medianMs))
        p95_rank29_ms=\(String(format: "%.3f", p95Ms))
        max_ms=\(String(format: "%.3f", maxMs))
        warmup_ms=[\(warmupList)]
        raw_samples_ms=[\(rawList)]
        sorted_samples_ms=[\(sortedList)]
        PA14_PERF_REPORT_END
        """)

        XCTAssertEqual(renderedVisibleCount, warmupCount + measuredCount, "Filtered places UI must render visibly in every run")
        XCTAssertEqual(failureCount, 0, "Zero benchmark runs may fail or time out")
        XCTAssertLessThanOrEqual(p95Ms, 250.0, "P95 filter 1,000 places by city must be <= 250 ms (actual: \(p95Ms) ms)")
        #endif
    }
}
