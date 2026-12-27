import XCTest
import SwiftUI
import UIKit
import QuartzCore
import CryptoKit
import PersonalCore
@testable import Personal

private final class PerfFixedClock: TimelineClock, @unchecked Sendable {
    let base: Date
    let timeZone: TimeZone
    private let lock = NSLock()
    private var offsetSeconds: TimeInterval = 0

    init(base: Date, timeZone: TimeZone) {
        self.base = base
        self.timeZone = timeZone
    }

    func now() -> Date {
        lock.lock()
        defer { lock.unlock() }
        offsetSeconds += 1
        return base.addingTimeInterval(offsetSeconds)
    }

    func currentTimeZone() -> TimeZone { timeZone }
}

final class PersonalReleasePerfTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("personal-pa01-perf-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    // AC5: Release build, real mounted TimelineScreen in UIWindow + UIHostingController,
    // 1,000 pre-seeded synthetic records, 5 warmup + 30 measured runs,
    // 29th sorted sample (1-indexed) = P95 <= 200 ms, 0 timeouts/failures discarded.
    @MainActor
    func testAC5_ReleaseSaveToDurableReceiptP95With1000SyntheticRecords() throws {
        #if DEBUG
        XCTFail("AC5 benchmark must run in Release configuration")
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
        let baseDate = try XCTUnwrap(comps.date)
        let clock = PerfFixedClock(base: baseDate, timeZone: tz)

        let storeURL = tempDir.appendingPathComponent("personal-perf-1000.sqlite")
        let seedCount = 1_000
        let warmupCount = 5
        let measuredCount = 30
        var warmupMs: [Double] = []
        var measuredMs: [Double] = []
        var failureCount = 0
        var windowSizeText = "0x0"

        do {
            let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)

            // Seed 1,000 synthetic records through the real public API
            for i in 1...seedCount {
                let text = "合成记录 #\(i)：午饭记账 268，另喝一杯冰美式。\n第 \(i) 条离线回执样本"
                _ = try store.saveCapture(rawText: text, requestId: "seed-\(i)")
            }

            // Load 1,000 records into TimelineViewModel and mount real TimelineScreen on UIWindow + UIHostingController
            let viewModel = TimelineViewModel(store: store)
            XCTAssertTrue(viewModel.loadEntries())
            XCTAssertEqual(viewModel.entries.count, seedCount)

            let screen = TimelineScreen(viewModel: viewModel)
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

            // Complete initial frame layout with 1,000 pre-seeded records
            hostingController.view.setNeedsLayout()
            window.layoutIfNeeded()
            CATransaction.flush()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
            window.layoutIfNeeded()
            CATransaction.flush()

            XCTAssertGreaterThan(hostingController.view.bounds.width, 0)
            XCTAssertGreaterThan(hostingController.view.bounds.height, 0)
            windowSizeText = "\(Int(hostingController.view.bounds.width))x\(Int(hostingController.view.bounds.height))"

            let continuousClock = ContinuousClock()

            for i in 1...warmupCount {
                viewModel.draftText = "预热样本 #\(i)：断网记录测试\n第二行"
                window.layoutIfNeeded()
                CATransaction.flush()
                RunLoop.main.run(until: Date())

                let expectedCount = seedCount + i
                let start = continuousClock.now
                let receipt = screen.performSubmitAction()
                RunLoop.main.run(until: Date())
                hostingController.view.setNeedsLayout()
                window.layoutIfNeeded()
                CATransaction.flush()
                RunLoop.main.run(until: Date())
                let elapsed = start.duration(to: continuousClock.now)

                let ms = Self.milliseconds(from: elapsed)
                warmupMs.append(ms)
                if receipt == nil
                    || receipt?.entry.receiptStatus != .savedLocally
                    || viewModel.entries.first?.id != receipt?.entry.id
                    || viewModel.entries.count != expectedCount
                    || !viewModel.draftText.isEmpty {
                    failureCount += 1
                }
            }

            for i in 1...measuredCount {
                viewModel.draftText = "性能样本 #\(i)：午饭，先记下。\n今晚发照片"
                window.layoutIfNeeded()
                CATransaction.flush()
                RunLoop.main.run(until: Date())

                let expectedCount = seedCount + warmupCount + i
                let start = continuousClock.now
                let receipt = screen.performSubmitAction()
                RunLoop.main.run(until: Date())
                hostingController.view.setNeedsLayout()
                window.layoutIfNeeded()
                CATransaction.flush()
                RunLoop.main.run(until: Date())
                let elapsed = start.duration(to: continuousClock.now)

                let ms = Self.milliseconds(from: elapsed)
                measuredMs.append(ms)
                if receipt == nil
                    || receipt?.entry.receiptStatus != .savedLocally
                    || viewModel.entries.first?.id != receipt?.entry.id
                    || viewModel.entries.count != expectedCount
                    || !viewModel.draftText.isEmpty {
                    failureCount += 1
                }
            }
        }

        // Flush main run loop so SwiftUI/UIKit tear down the detached window and close SQLite handles cleanly
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))

        let sorted = measuredMs.sorted()
        // Protocol: 30 samples sorted ascending, 29th (1-indexed -> index 28) is P95
        let p95Ms = sorted[28]
        let minMs = sorted.first ?? -1
        let medianMs = (sorted[14] + sorted[15]) / 2.0
        let maxMs = sorted.last ?? -1

        let warmupList = warmupMs.map { String(format: "%.3f", $0) }.joined(separator: ", ")
        let rawList = measuredMs.map { String(format: "%.3f", $0) }.joined(separator: ", ")
        let sortedList = sorted.map { String(format: "%.3f", $0) }.joined(separator: ", ")

        print("""
        PA01_PERF_REPORT_BEGIN
        build_config=Release
        mounted_ui=TimelineScreen(UIWindow+UIHostingController)
        window_size=\(windowSizeText)
        seed_records=\(seedCount)
        warmup_count=\(warmupCount)
        measured_count=\(measuredCount)
        failures=\(failureCount)
        min_ms=\(String(format: "%.3f", minMs))
        median_ms=\(String(format: "%.3f", medianMs))
        p95_rank29_ms=\(String(format: "%.3f", p95Ms))
        max_ms=\(String(format: "%.3f", maxMs))
        warmup_ms=[\(warmupList)]
        raw_samples_ms=[\(rawList)]
        sorted_samples_ms=[\(sortedList)]
        PA01_PERF_REPORT_END
        """)

        // Verify cold restart reads all 1,035 records durably
        do {
            let restartedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
            XCTAssertEqual(try restartedStore.fetchEntries().count, seedCount + warmupCount + measuredCount)
        }
        XCTAssertEqual(failureCount, 0, "Zero saves may fail during benchmark")
        XCTAssertLessThanOrEqual(p95Ms, 200.0, "P95 save-to-durable-receipt latency must be <= 200 ms (actual: \(p95Ms) ms)")
        #endif
    }

    // AC5 (PA-03): Release build, real mounted SpacesScreen in UIWindow + UIHostingController,
    // 500-record synthetic package, 5 warmups + 30 measured runs, 29th sorted sample = P95 <= 1500 ms.
    @MainActor
    func testAC5_PA03_ReleaseConfirmToBrowsableP95With500SyntheticRecords() throws {
        #if DEBUG
        XCTFail("PA-03 AC5 benchmark must run in Release configuration")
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
        let baseDate = try XCTUnwrap(comps.date)
        let clock = PerfFixedClock(base: baseDate, timeZone: tz)

        let entryCount = 500
        let warmupCount = 5
        let measuredCount = 30
        let packageData = try Self.makeSyntheticPackageData(entryCount: entryCount)
        let sourceId = "spaces-mcp/0.8.0/perf|s1|fd5fd744053d33287826898fc4a82267a1f98249e75e826f564b84907b70dc6d"
        let storeURL = tempDir.appendingPathComponent("personal-pa03-perf-500.sqlite")
        var warmupMs: [Double] = []
        var measuredMs: [Double] = []
        var failureCount = 0
        var detailVisibleCount = 0
        var windowSizeText = "0x0"

        do {
            let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
            let viewModel = SpacesViewModel(store: store, clock: clock)
            XCTAssertTrue(viewModel.loadSources())

            let screen = SpacesScreen(viewModel: viewModel)
            let rootView = NavigationStack { screen }
            let hostingController = UIHostingController(rootView: rootView)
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
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
            window.layoutIfNeeded()
            CATransaction.flush()

            XCTAssertGreaterThan(hostingController.view.bounds.width, 0)
            XCTAssertGreaterThan(hostingController.view.bounds.height, 0)
            windowSizeText = "\(Int(hostingController.view.bounds.width))x\(Int(hostingController.view.bounds.height))"

            let continuousClock = ContinuousClock()
            var hasImported = false

            func runIteration() -> Double {
                viewModel.beginImport()
                viewModel.handlePickedData(packageData)
                window.layoutIfNeeded()
                CATransaction.flush()
                RunLoop.main.run(until: Date())

                let start = continuousClock.now
                let outcome = screen.confirmPreviewImport()
                RunLoop.main.run(until: Date())
                hostingController.view.setNeedsLayout()
                window.layoutIfNeeded()
                CATransaction.flush()
                RunLoop.main.run(until: Date())
                let elapsed = start.duration(to: continuousClock.now)
                let ms = Self.milliseconds(from: elapsed)

                let stateBrowsable = viewModel.preview == nil
                    && viewModel.sources.count == 1
                    && viewModel.sources.first?.entryCount == entryCount
                    && viewModel.activeSource?.id == sourceId
                    && viewModel.navigationTarget?.id == sourceId
                    && viewModel.activeEntries.count == entryCount
                    && viewModel.activeEntries.first?.id == "p1"
                    && viewModel.activeEntries.last?.id == "p500"
                    && outcome == .imported(sourceId: sourceId, entryCount: entryCount, replacedExisting: hasImported)
                let detailVisible = Self.detailIsRenderedAndBrowsable(from: hostingController, in: window)
                if detailVisible {
                    detailVisibleCount += 1
                }
                hasImported = true
                if !stateBrowsable || !detailVisible {
                    failureCount += 1
                }
                return ms
            }

            for _ in 1...warmupCount {
                warmupMs.append(runIteration())
            }
            for _ in 1...measuredCount {
                measuredMs.append(runIteration())
            }
        }

        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))

        let sorted = measuredMs.sorted()
        let p95Ms = sorted[28]
        let minMs = sorted.first ?? -1
        let medianMs = (sorted[14] + sorted[15]) / 2.0
        let maxMs = sorted.last ?? -1

        let warmupList = warmupMs.map { String(format: "%.3f", $0) }.joined(separator: ", ")
        let rawList = measuredMs.map { String(format: "%.3f", $0) }.joined(separator: ", ")
        let sortedList = sorted.map { String(format: "%.3f", $0) }.joined(separator: ", ")

        print("""
        PA03_PERF_REPORT_BEGIN
        build_config=Release
        mounted_ui=SpacesScreen+NavigationStack+SourceDetailScreen(UIWindow+UIHostingController)
        detail_ui=SourceDetailScreen pushed in UIWindow (nav title 只读空间详情, stack depth 2, non-zero bounds)
        detail_ui_visible_runs=\(detailVisibleCount)/\(warmupCount + measuredCount)
        window_size=\(windowSizeText)
        selected_records=\(entryCount)
        warmup_count=\(warmupCount)
        measured_count=\(measuredCount)
        failures=\(failureCount)
        min_ms=\(String(format: "%.3f", minMs))
        median_ms=\(String(format: "%.3f", medianMs))
        p95_rank29_ms=\(String(format: "%.3f", p95Ms))
        max_ms=\(String(format: "%.3f", maxMs))
        warmup_ms=[\(warmupList)]
        raw_samples_ms=[\(rawList)]
        sorted_samples_ms=[\(sortedList)]
        PA03_PERF_REPORT_END
        """)

        do {
            let restartedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
            XCTAssertEqual(try restartedStore.fetchSources().count, 1)
            XCTAssertEqual(try restartedStore.fetchEntries(sourceId: sourceId).count, entryCount)
        }
        XCTAssertEqual(detailVisibleCount, warmupCount + measuredCount, "Rendered SourceDetailScreen must be visible in every run")
        XCTAssertEqual(failureCount, 0, "Zero confirm-to-browsable runs may fail during benchmark")
        XCTAssertLessThanOrEqual(p95Ms, 1500.0, "P95 confirm-to-browsable latency must be <= 1500 ms (actual: \(p95Ms) ms)")
        #endif
    }

    @MainActor
    private static func findNavigationController(in controller: UIViewController?) -> UINavigationController? {
        if let nav = controller as? UINavigationController {
            return nav
        }
        for child in controller?.children ?? [] {
            if let found = findNavigationController(in: child) {
                return found
            }
        }
        return nil
    }

    // AC5 (PA-04): Release build, real mounted TimelineScreen in UIWindow + UIHostingController,
    // 10,000 pre-seeded synthetic records, switching the selected event day to first screen,
    // 5 warmups + 30 measured runs, 29th sorted sample (1-indexed) = P95 <= 300 ms.
    @MainActor
    func testAC5_PA04_ReleaseSwitchSelectedDateToFirstScreenP95With10000SyntheticRecords() throws {
        #if DEBUG
        XCTFail("PA-04 AC5 benchmark must run in Release configuration")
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
        let baseDate = try XCTUnwrap(comps.date)
        let clock = PerfFixedClock(base: baseDate, timeZone: tz)

        let seedCount = 10_000
        let dayCount = 25
        let perDay = seedCount / dayCount
        let warmupCount = 5
        let measuredCount = 30
        let storeURL = tempDir.appendingPathComponent("personal-pa04-perf-10000.sqlite")
        var warmupMs: [Double] = []
        var measuredMs: [Double] = []
        var failureCount = 0
        var renderedVisibleCount = 0
        var windowSizeText = "0x0"

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = tz
        let baseDay = EventCalendarDay(year: 2026, month: 12, day: 26)
        let targetDays = [
            EventCalendarDay(year: 2026, month: 12, day: 25),
            EventCalendarDay(year: 2026, month: 12, day: 24)
        ]

        do {
            let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)

            // Seed 10,000 synthetic records through the real public API (400 per day across 25 days).
            for i in 1...seedCount {
                let dayOffset = (i - 1) / perDay
                let slot = (i - 1) % perDay
                let dayAnchor = try XCTUnwrap(calendar.date(byAdding: .day, value: -dayOffset, to: baseDate))
                var dayComponents = calendar.dateComponents([.year, .month, .day], from: dayAnchor)
                dayComponents.hour = 0
                dayComponents.minute = slot / 60
                dayComponents.second = slot % 60
                let occurred = try XCTUnwrap(calendar.date(from: dayComponents))
                let text = "合成记录 #\(i)：第 \(dayOffset) 天第 \(slot) 条，用于日历切换性能测试。\n第二条合成样本"
                _ = try store.saveCapture(
                    rawText: text,
                    requestId: "pa04-seed-\(i)",
                    occurrence: .instant(occurred)
                )
            }

            let viewModel = TimelineViewModel(store: store, clock: clock)
            XCTAssertTrue(viewModel.loadEntries())
            XCTAssertEqual(viewModel.entries.count, seedCount)
            XCTAssertEqual(viewModel.count(for: baseDay), perDay)
            XCTAssertEqual(viewModel.count(for: targetDays[0]), perDay)
            XCTAssertEqual(viewModel.count(for: targetDays[1]), perDay)

            // Mount the real TimelineScreen on a UIWindow + UIHostingController.
            let screen = TimelineScreen(viewModel: viewModel)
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
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
            window.layoutIfNeeded()
            CATransaction.flush()

            XCTAssertGreaterThan(hostingController.view.bounds.width, 0)
            XCTAssertGreaterThan(hostingController.view.bounds.height, 0)
            windowSizeText = "\(Int(hostingController.view.bounds.width))x\(Int(hostingController.view.bounds.height))"

            let continuousClock = ContinuousClock()
            let rendererFormat = UIGraphicsImageRendererFormat()
            rendererFormat.scale = 1.0
            let renderer = UIGraphicsImageRenderer(bounds: window.bounds, format: rendererFormat)
            var iterationIndex = 0
            var previousRenderedDigest: SHA256.Digest?

            func runIteration() -> Double {
                let targetIndex = iterationIndex % targetDays.count
                iterationIndex += 1
                let target = targetDays[targetIndex]
                let targetDayOffset = targetIndex + 1
                let expectedFirstNumber = (targetDayOffset + 1) * perDay
                let expectedSummaryFragment = "合成记录 #\(expectedFirstNumber)"

                // Make sure the next measured switch really changes the selected day.
                if viewModel.selectedDay == target {
                    viewModel.selectDay(baseDay)
                    window.layoutIfNeeded()
                    CATransaction.flush()
                    RunLoop.main.run(until: Date())
                }

                let start = continuousClock.now
                viewModel.selectDay(target)
                RunLoop.main.run(until: Date())
                hostingController.view.setNeedsLayout()
                window.layoutIfNeeded()
                CATransaction.flush()
                RunLoop.main.run(until: Date())
                // Render the real mounted UIWindow to pixels inside the measured interval.
                let renderedImage = renderer.image { _ in
                    window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
                }
                let elapsed = start.duration(to: continuousClock.now)
                let ms = Self.milliseconds(from: elapsed)

                let stateOK = viewModel.selectedDay == target
                    && viewModel.dayEntries.count == perDay
                    && viewModel.dayEntries.first?.summary.contains(expectedSummaryFragment) == true
                let renderedOK = Self.renderedFirstScreenChanged(
                    image: renderedImage,
                    window: window,
                    hostingController: hostingController,
                    previousDigest: &previousRenderedDigest
                )
                if stateOK && renderedOK {
                    renderedVisibleCount += 1
                } else {
                    failureCount += 1
                }
                return ms
            }

            for _ in 1...warmupCount {
                warmupMs.append(runIteration())
            }
            for _ in 1...measuredCount {
                measuredMs.append(runIteration())
            }
        }

        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))

        let sorted = measuredMs.sorted()
        let p95Ms = sorted[28]
        let minMs = sorted.first ?? -1
        let medianMs = (sorted[14] + sorted[15]) / 2.0
        let maxMs = sorted.last ?? -1

        let warmupList = warmupMs.map { String(format: "%.3f", $0) }.joined(separator: ", ")
        let rawList = measuredMs.map { String(format: "%.3f", $0) }.joined(separator: ", ")
        let sortedList = sorted.map { String(format: "%.3f", $0) }.joined(separator: ", ")

        print("""
        PA04_PERF_REPORT_BEGIN
        build_config=Release
        mounted_ui=TimelineScreen(UIWindow+UIHostingController)
        window_size=\(windowSizeText)
        seed_records=\(seedCount)
        days=\(dayCount)
        records_per_day=\(perDay)
        warmup_count=\(warmupCount)
        measured_count=\(measuredCount)
        rendered_ui_visible_runs=\(renderedVisibleCount)/\(warmupCount + measuredCount)
        failures=\(failureCount)
        min_ms=\(String(format: "%.3f", minMs))
        median_ms=\(String(format: "%.3f", medianMs))
        p95_rank29_ms=\(String(format: "%.3f", p95Ms))
        max_ms=\(String(format: "%.3f", maxMs))
        warmup_ms=[\(warmupList)]
        raw_samples_ms=[\(rawList)]
        sorted_samples_ms=[\(sortedList)]
        PA04_PERF_REPORT_END
        """)

        do {
            let restartedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
            XCTAssertEqual(try restartedStore.fetchEntries().count, seedCount)
        }
        XCTAssertEqual(renderedVisibleCount, warmupCount + measuredCount, "Rendered first screen must be visible in every run")
        XCTAssertEqual(failureCount, 0, "Zero day-switch runs may fail during benchmark")
        XCTAssertLessThanOrEqual(p95Ms, 300.0, "P95 switch-selected-date-to-first-screen latency must be <= 300 ms (actual: \(p95Ms) ms)")
        #endif
    }

    // AC5 (PA-05): Release build, real mounted EntryDetailScreen in UIWindow + UIHostingController,
    // 1,000 pre-seeded synthetic records (35 of them each carrying 3 suggested local results),
    // one confirm of three items to the local receipt, 5 warmups + 30 measured runs,
    // 29th sorted sample (1-indexed) = P95 <= 200 ms.
    @MainActor
    func testAC5_PA05_ReleaseConfirmThreeItemsToLocalReceiptP95With1000SyntheticRecords() throws {
        #if DEBUG
        XCTFail("PA-05 AC5 benchmark must run in Release configuration")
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
        let baseDate = try XCTUnwrap(comps.date)
        let clock = PerfFixedClock(base: baseDate, timeZone: tz)

        let seedCount = 1_000
        let warmupCount = 5
        let measuredCount = 30
        let targetCount = warmupCount + measuredCount
        let storeURL = tempDir.appendingPathComponent("personal-pa05-perf-1000.sqlite")
        var warmupMs: [Double] = []
        var measuredMs: [Double] = []
        var failureCount = 0
        var renderedVisibleCount = 0
        var windowSizeText = "0x0"

        do {
            let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
            var targetEntryIds: [UUID] = []
            targetEntryIds.reserveCapacity(targetCount)

            // Seed 1,000 synthetic records through the real public API. The last 35 carry the lunch
            // note plus three manually added suggested local results (no model involved).
            for i in 1...seedCount {
                let isTarget = i > seedCount - targetCount
                let text = isTarget
                    ? "午饭我付了 268，另喝一杯冰美式，今晚把照片发给朋友"
                    : "合成记录 #\(i)：离线样本，用于详情页确认性能测试。\n第二条合成样本"
                let entry = try store.saveCapture(rawText: text, requestId: "pa05-seed-\(i)").entry
                if isTarget {
                    let targetIndex = i - (seedCount - targetCount)
                    let added = try store.addLocalResults(
                        entryId: entry.id,
                        drafts: [
                            LocalResultDraft(kind: .expenseCandidate(amountCents: 26800)),
                            LocalResultDraft(kind: .coffee(cups: 1)),
                            LocalResultDraft(kind: .promise(text: "今晚把照片发给朋友"))
                        ],
                        requestId: "pa05-perf-add-\(targetIndex)"
                    )
                    XCTAssertEqual(added.results.count, 3)
                    targetEntryIds.append(entry.id)
                }
            }
            XCTAssertEqual(targetEntryIds.count, targetCount)

            let viewModel = TimelineViewModel(store: store, clock: clock)
            XCTAssertTrue(viewModel.loadEntries())
            XCTAssertEqual(viewModel.entries.count, seedCount)
            XCTAssertEqual(viewModel.localResultsByEntry.values.reduce(0) { $0 + $1.count }, targetCount * 3)

            let window: UIWindow
            if let activeScene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive })
                ?? UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
                window = UIWindow(windowScene: activeScene)
            } else {
                window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
            }
            window.makeKeyAndVisible()
            defer {
                window.isHidden = true
                window.rootViewController = nil
                CATransaction.flush()
            }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))

            let continuousClock = ContinuousClock()
            let rendererFormat = UIGraphicsImageRendererFormat()
            rendererFormat.scale = 1.0
            let renderer = UIGraphicsImageRenderer(bounds: window.bounds, format: rendererFormat)

            func runIteration(_ entryId: UUID) -> Double {
                let screen = EntryDetailScreen(viewModel: viewModel, entryId: entryId)
                let hostingController = UIHostingController(rootView: AnyView(NavigationStack { screen }))
                window.rootViewController = hostingController
                hostingController.view.setNeedsLayout()
                window.layoutIfNeeded()
                CATransaction.flush()
                RunLoop.main.run(until: Date())
                hostingController.view.setNeedsLayout()
                window.layoutIfNeeded()
                CATransaction.flush()
                RunLoop.main.run(until: Date())

                // Scroll the mounted detail to the local results card, where the confirm button sits.
                _ = Self.scrollToBottom(in: hostingController.view)
                window.layoutIfNeeded()
                CATransaction.flush()
                RunLoop.main.run(until: Date())

                let preImage = renderer.image { _ in
                    window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
                }
                let preRender = Self.renderedImageFingerprint(
                    image: preImage,
                    window: window,
                    hostingController: hostingController
                )
                let preLocalResults = viewModel.localResults(for: entryId)
                let preStateOK = preLocalResults.count == 3
                    && preLocalResults.allSatisfy { $0.state == .suggested }
                    && viewModel.latestLocalReceipt(for: entryId) == nil
                    && LocalResultSummary.coffeeCupCount(in: preLocalResults) == 0

                let start = continuousClock.now
                let receipt = screen.performConfirmLocalResultsAction()
                RunLoop.main.run(until: Date())
                hostingController.view.setNeedsLayout()
                window.layoutIfNeeded()
                CATransaction.flush()
                RunLoop.main.run(until: Date())
                // Reveal the confirmation receipt card at the end of the detail scroll view.
                _ = Self.scrollToBottom(in: hostingController.view)
                window.layoutIfNeeded()
                CATransaction.flush()
                RunLoop.main.run(until: Date())
                let renderedImage = renderer.image { _ in
                    window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
                }
                let elapsed = start.duration(to: continuousClock.now)
                let ms = Self.milliseconds(from: elapsed)

                let postResults = viewModel.localResults(for: entryId)
                let postRender = Self.renderedImageFingerprint(
                    image: renderedImage,
                    window: window,
                    hostingController: hostingController
                )
                let stateOK = receipt != nil
                    && receipt?.confirmedCount == 3
                    && postResults.count == 3
                    && postResults.allSatisfy { $0.state == .confirmed }
                    && LocalResultSummary.coffeeCupCount(in: postResults) == 1
                    && LocalResultSummary.confirmedPromiseCount(in: postResults) == 1
                    && LocalResultSummary.pendingReviewExpenseCents(in: postResults) == 26800
                    && viewModel.latestLocalReceipt(for: entryId)?.id == receipt?.id
                let renderedOK = preStateOK
                    && preRender.ok
                    && postRender.ok
                    && preRender.digest != nil
                    && postRender.digest != nil
                    && preRender.digest != postRender.digest
                if stateOK && renderedOK {
                    renderedVisibleCount += 1
                } else {
                    failureCount += 1
                }
                return ms
            }

            for index in 0..<targetCount {
                let ms = runIteration(targetEntryIds[index])
                if index < warmupCount {
                    warmupMs.append(ms)
                } else {
                    measuredMs.append(ms)
                }
            }
            windowSizeText = "\(Int(window.bounds.width))x\(Int(window.bounds.height))"
        }

        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))

        let sorted = measuredMs.sorted()
        let p95Ms = sorted[28]
        let minMs = sorted.first ?? -1
        let medianMs = (sorted[14] + sorted[15]) / 2.0
        let maxMs = sorted.last ?? -1

        let warmupList = warmupMs.map { String(format: "%.3f", $0) }.joined(separator: ", ")
        let rawList = measuredMs.map { String(format: "%.3f", $0) }.joined(separator: ", ")
        let sortedList = sorted.map { String(format: "%.3f", $0) }.joined(separator: ", ")

        print("""
        PA05_PERF_REPORT_BEGIN
        build_config=Release
        mounted_ui=EntryDetailScreen+NavigationStack(UIWindow+UIHostingController)
        window_size=\(windowSizeText)
        seed_records=\(seedCount)
        target_entries=\(targetCount)
        local_results_per_target=3
        warmup_count=\(warmupCount)
        measured_count=\(measuredCount)
        rendered_ui_visible_runs=\(renderedVisibleCount)/\(warmupCount + measuredCount)
        failures=\(failureCount)
        min_ms=\(String(format: "%.3f", minMs))
        median_ms=\(String(format: "%.3f", medianMs))
        p95_rank29_ms=\(String(format: "%.3f", p95Ms))
        max_ms=\(String(format: "%.3f", maxMs))
        warmup_ms=[\(warmupList)]
        raw_samples_ms=[\(rawList)]
        sorted_samples_ms=[\(sortedList)]
        PA05_PERF_REPORT_END
        """)

        do {
            let restartedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
            XCTAssertEqual(try restartedStore.fetchEntries().count, seedCount)
            let allResults = try restartedStore.fetchAllLocalResults()
            XCTAssertEqual(allResults.count, targetCount * 3)
            XCTAssertTrue(allResults.allSatisfy { $0.state == .confirmed })
            XCTAssertEqual(try restartedStore.fetchAllReceipts().count, targetCount)
        }
        XCTAssertEqual(renderedVisibleCount, warmupCount + measuredCount, "Rendered receipt UI must be visible and change in every run")
        XCTAssertEqual(failureCount, 0, "Zero confirm-to-local-receipt runs may fail during benchmark")
        XCTAssertLessThanOrEqual(p95Ms, 200.0, "P95 confirm-three-items-to-local-receipt latency must be <= 200 ms (actual: \(p95Ms) ms)")
        #endif
    }

    /// Rendered-UI fingerprint: the mounted hosting controller must be attached to a visible, sized
    /// window and rendering the real UIWindow to pixels must produce a non-blank image.
    @MainActor
    private static func renderedImageFingerprint(
        image: UIImage,
        window: UIWindow,
        hostingController: UIViewController
    ) -> (ok: Bool, digest: SHA256.Digest?) {
        guard !window.isHidden,
              window.rootViewController === hostingController,
              hostingController.view.window === window,
              hostingController.view.bounds.width > 0,
              hostingController.view.bounds.height > 0,
              !hostingController.view.subviews.isEmpty,
              let cgImage = image.cgImage,
              let data = cgImage.dataProvider?.data as Data?,
              !data.isEmpty else {
            return (false, nil)
        }
        let bytes = [UInt8](data)
        let isBlank = bytes.allSatisfy { $0 == bytes[0] }
        let digest = SHA256.hash(data: data)
        return (isBlank ? false : true, digest)
    }

    @MainActor
    private static func scrollToBottom(in root: UIView) -> Bool {
        guard let scrollView = findVerticalScrollView(in: root) else { return false }
        let maxOffsetY = max(0, scrollView.contentSize.height - scrollView.bounds.height + scrollView.adjustedContentInset.bottom)
        scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: maxOffsetY), animated: false)
        return true
    }

    @MainActor
    private static func findVerticalScrollView(in view: UIView) -> UIScrollView? {
        if let scrollView = view as? UIScrollView, scrollView.contentSize.height > scrollView.bounds.height {
            return scrollView
        }
        for subview in view.subviews {
            if let found = findVerticalScrollView(in: subview) {
                return found
            }
        }
        return nil
    }

    /// AC5 "first screen" proof: the mounted TimelineScreen is attached to a visible, sized window and
    /// rendering the real UIWindow to pixels produces a non-blank image that changes on every day switch.
    @MainActor
    private static func renderedFirstScreenChanged(
        image: UIImage,
        window: UIWindow,
        hostingController: UIHostingController<TimelineScreen>,
        previousDigest: inout SHA256.Digest?
    ) -> Bool {
        guard !window.isHidden,
              window.rootViewController === hostingController,
              hostingController.view.window === window,
              hostingController.view.bounds.width > 0,
              hostingController.view.bounds.height > 0,
              !hostingController.view.subviews.isEmpty,
              let cgImage = image.cgImage,
              let data = cgImage.dataProvider?.data as Data?,
              !data.isEmpty else {
            return false
        }
        // Reject a uniform/blank render (every byte identical to the first pixel channel pattern).
        let bytes = [UInt8](data)
        let isBlank = bytes.allSatisfy { $0 == bytes[0] }
        if isBlank {
            return false
        }
        let digest = SHA256.hash(data: data)
        let changed = previousDigest == nil || digest != previousDigest
        previousDigest = digest
        return changed
    }

    @MainActor
    private static func detailIsRenderedAndBrowsable(from root: UIViewController, in window: UIWindow) -> Bool {
        guard let nav = findNavigationController(in: root),
              nav.viewControllers.count == 2,
              let detail = nav.topViewController,
              detail.isViewLoaded,
              detail.view.window === window,
              detail.navigationItem.title == "只读空间详情",
              nav.navigationBar.items?.last?.title == "只读空间详情" else {
            return false
        }
        let bounds = detail.view.bounds
        return bounds.width > 0 && bounds.height > 0
    }

    private static func makeSyntheticPackageData(entryCount: Int) throws -> Data {
        let sourceInstance = "spaces-mcp/0.8.0/perf"
        let spaceId = "s1"
        let observedAt = "2026-12-26T04:34:00Z"
        let created = "2026-12-26T04:00:00Z"

        struct TempEntry {
            let id: String
            let title: String
            let amount: Int
            let note: String
            let fingerprint: String
            let canonical: String
        }

        var entries: [TempEntry] = []
        entries.reserveCapacity(entryCount)
        for index in 1...entryCount {
            let id = "p\(index)"
            let title = "合成记录 #\(index)"
            let note = "第 \(index) 条合成记录"
            let fingerprint = String(format: "%064x", index)
            let canonical = "{\"category_key\":\"expense\",\"created\":\"\(created)\",\"fingerprint\":\"\(fingerprint)\",\"id\":\"\(id)\",\"phase\":\"done\",\"space_id\":\"\(spaceId)\",\"status\":\"已核\",\"title\":\"\(title)\",\"updated\":\"\(created)\",\"values\":{\"amount\":\(index),\"note\":\"\(note)\"}}"
            entries.append(TempEntry(id: id, title: title, amount: index, note: note, fingerprint: fingerprint, canonical: canonical))
        }

        let sortedCanonical = entries.sorted { $0.id < $1.id }.map(\.canonical).joined(separator: ",")
        let payload = "{\"entries\":[\(sortedCanonical)],\"entry_count\":\(entryCount),\"observed_at\":\"\(observedAt)\",\"source_instance\":\"\(sourceInstance)\",\"space_id\":\"\(spaceId)\"}"
        let digest = SHA256.hash(data: Data(payload.utf8))
        let contentFingerprint = digest.map { String(format: "%02x", $0) }.joined()

        let packageObject: [String: Any] = [
            "package_version": 1,
            "kind": "personal.readonly-space-package",
            "source_instance": sourceInstance,
            "space": ["id": spaceId, "name": "合成账本"],
            "observed_at": observedAt,
            "scope": [
                "complete": true,
                "categories": [
                    [
                        "space_id": spaceId,
                        "category_key": "expense",
                        "category_name": "支出",
                        "kind": "business",
                        "fields": ["amount", "note"]
                    ]
                ]
            ],
            "entry_count": entryCount,
            "content_fingerprint": contentFingerprint,
            "entries": entries.map { entry in
                [
                    "id": entry.id,
                    "space_id": spaceId,
                    "category_key": "expense",
                    "title": entry.title,
                    "status": "已核",
                    "phase": "done",
                    "values": ["amount": entry.amount, "note": entry.note],
                    "created": created,
                    "updated": created,
                    "fingerprint": entry.fingerprint,
                    "observed_at": observedAt
                ] as [String: Any]
            }
        ]
        return try JSONSerialization.data(withJSONObject: packageObject, options: [])
    }

    private static func milliseconds(from duration: Duration) -> Double {
        let components = duration.components
        return Double(components.seconds) * 1000.0 + Double(components.attoseconds) / 1e15
    }
}
