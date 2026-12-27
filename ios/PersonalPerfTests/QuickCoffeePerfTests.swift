import XCTest
import SwiftUI
import UIKit
import QuartzCore
import CryptoKit
import PersonalCore
@testable import Personal

private final class QuickCoffeePerfFixedClock: TimelineClock, @unchecked Sendable {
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

final class QuickCoffeePerfTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("personal-pa06-perf-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    // AC5: Release configuration, real mounted TimelineScreen in UIWindow + UIHostingController,
    // 1,000 pre-seeded synthetic records (35 of them carry a confirmed manual-lunch coffee), 5
    // warm-up + 30 measured runs, 29th sorted sample (1-indexed) = P95 <= 200 ms from tap to
    // durable receipt (visible receipt rendered + fresh SQLite connection read-back). Failures
    // and timeouts are counted and kept in the samples.
    @MainActor
    func testAC5_PA06_ReleaseQuickCoffeeTapToDurableReceiptP95With1000SyntheticRecords() throws {
        #if DEBUG
        XCTFail("PA-06 AC5 benchmark must run in Release configuration")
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
        let clock = QuickCoffeePerfFixedClock(base: baseDate, timeZone: tz)
        let today = EventCalendarDay(year: 2026, month: 12, day: 26)

        let seedCount = 1_000
        let manualCoffeeEntries = 35
        let warmupCount = 5
        let measuredCount = 30
        let timeoutMs = 2_000.0
        let storeURL = tempDir.appendingPathComponent("personal-pa06-perf-1000.sqlite")
        var warmupMs: [Double] = []
        var measuredMs: [Double] = []
        var failureCount = 0
        var renderedVisibleCount = 0
        var windowSizeText = "0x0"
        var failureNotes: [String] = []

        do {
            let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)

            // Seed 1,000 synthetic records through the real public API. The last 35 records are
            // manual lunch notes with one confirmed PA-05 local-result coffee each.
            for i in 1...seedCount {
                let isManualCoffee = i > seedCount - manualCoffeeEntries
                let text = isManualCoffee
                    ? "午饭我付了 268，另喝一杯冰美式，今晚把照片发给朋友"
                    : "合成记录 #\(i)：离线样本，用于一点记咖啡性能测试。\n第二条合成样本"
                let entry = try store.saveCapture(rawText: text, requestId: "pa06-seed-\(i)").entry
                if isManualCoffee {
                    let added = try store.addLocalResults(
                        entryId: entry.id,
                        drafts: [LocalResultDraft(kind: .coffee(cups: 1))],
                        requestId: "pa06-perf-manual-add-\(i)"
                    )
                    let coffeeResult = try XCTUnwrap(added.results.first)
                    _ = try store.confirmLocalResults(
                        entryId: entry.id,
                        items: [LocalResultGuard(coffeeResult)],
                        requestId: "pa06-perf-manual-confirm-\(i)"
                    )
                }
            }

            let viewModel = TimelineViewModel(store: store, clock: clock)
            XCTAssertTrue(viewModel.loadEntries())
            XCTAssertEqual(viewModel.entries.count, seedCount)
            let quickViewModel = QuickCoffeeViewModel(store: store, clock: clock)
            XCTAssertTrue(quickViewModel.loadLogs())
            XCTAssertTrue(quickViewModel.logs.isEmpty)
            let allLocalResults = viewModel.localResultsByEntry.values.flatMap { $0 }
            XCTAssertEqual(allLocalResults.count, manualCoffeeEntries)
            XCTAssertTrue(allLocalResults.allSatisfy { $0.state == .confirmed && $0.category == .coffee })

            let window: UIWindow
            if let activeScene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive })
                ?? UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
                window = UIWindow(windowScene: activeScene)
            } else {
                window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
            }
            window.makeKeyAndVisible()
            defer {
                window.isHidden = true
                window.rootViewController = nil
                CATransaction.flush()
            }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))

            let screen = TimelineScreen(
                viewModel: viewModel,
                quickCoffeeViewModel: quickViewModel
            )
            let hostingController = UIHostingController(rootView: screen)
            window.rootViewController = hostingController
            hostingController.view.setNeedsLayout()
            window.layoutIfNeeded()
            CATransaction.flush()
            RunLoop.main.run(until: Date())
            hostingController.view.setNeedsLayout()
            window.layoutIfNeeded()
            CATransaction.flush()
            RunLoop.main.run(until: Date())
            // Keep the timeline at the top where the composer and quick coffee card sit.
            _ = Self.scrollToTop(in: hostingController.view)
            window.layoutIfNeeded()
            CATransaction.flush()
            RunLoop.main.run(until: Date())

            XCTAssertGreaterThan(window.bounds.width, 0)
            XCTAssertGreaterThan(window.bounds.height, 0)
            windowSizeText = "\(Int(window.bounds.width))x\(Int(window.bounds.height))"

            let continuousClock = ContinuousClock()
            let rendererFormat = UIGraphicsImageRendererFormat()
            rendererFormat.scale = 1.0
            let renderer = UIGraphicsImageRenderer(bounds: window.bounds, format: rendererFormat)

            func runIteration(_ iteration: Int) -> Double {
                let preImage = renderer.image { _ in
                    window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
                }
                let preRender = Self.renderedImageFingerprint(
                    image: preImage,
                    window: window,
                    hostingController: hostingController
                )
                let preLocalResults = viewModel.localResultsByEntry.values.flatMap { $0 }
                let preCount = QuickCoffeeSummary.confirmedCupCount(
                    on: today,
                    logs: quickViewModel.logs,
                    entries: viewModel.entries,
                    localResults: preLocalResults
                )
                let preStateOK = quickViewModel.logs.count == iteration
                    && preCount == manualCoffeeEntries + iteration

                let start = continuousClock.now
                let receipt = screen.performQuickCoffeeTapAction()
                RunLoop.main.run(until: Date())
                hostingController.view.setNeedsLayout()
                window.layoutIfNeeded()
                CATransaction.flush()
                RunLoop.main.run(until: Date())
                let renderedImage = renderer.image { _ in
                    window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
                }
                // Durable receipt proof: reopen the archive on a fresh connection and read back
                // the exact log returned by the tap before stopping the timer.
                var readBackOK = false
                if let receipt {
                    if let verificationStore = try? SQLiteTimelineStore(storageURL: storeURL, clock: clock),
                       let persisted = try? verificationStore.fetchQuickCoffeeLogs(),
                       persisted.count == iteration + 1,
                       persisted.last?.id == receipt.log.id,
                       persisted.last?.state == .confirmed,
                       persisted.last?.caffeineMg == nil {
                        readBackOK = true
                    }
                }
                let elapsed = start.duration(to: continuousClock.now)
                let ms = Self.milliseconds(from: elapsed)

                let postRender = Self.renderedImageFingerprint(
                    image: renderedImage,
                    window: window,
                    hostingController: hostingController
                )
                let postLocalResults = viewModel.localResultsByEntry.values.flatMap { $0 }
                let postCount = QuickCoffeeSummary.confirmedCupCount(
                    on: today,
                    logs: quickViewModel.logs,
                    entries: viewModel.entries,
                    localResults: postLocalResults
                )
                let stateOK = receipt != nil
                    && quickViewModel.logs.count == iteration + 1
                    && quickViewModel.latestLog?.id == receipt?.log.id
                    && quickViewModel.latestLog?.state == .confirmed
                    && postCount == manualCoffeeEntries + iteration + 1
                    && quickViewModel.errorMessage == nil
                let renderedOK = preStateOK
                    && preRender.ok
                    && postRender.ok
                    && preRender.digest != nil
                    && postRender.digest != nil
                    && preRender.digest != postRender.digest
                if stateOK && renderedOK && readBackOK && ms <= timeoutMs {
                    renderedVisibleCount += 1
                } else {
                    failureCount += 1
                    if failureNotes.count < 5 {
                        failureNotes.append("iter=\(iteration) stateOK=\(stateOK) renderedOK=\(renderedOK) readBackOK=\(readBackOK) ms=\(String(format: "%.3f", ms))")
                    }
                }
                return ms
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

        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))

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
        PA06_PERF_REPORT_BEGIN
        build_config=Release
        mounted_ui=TimelineScreen(UIWindow+UIHostingController)
        window_size=\(windowSizeText)
        seed_records=\(seedCount)
        manual_confirmed_coffee_entries=\(manualCoffeeEntries)
        target_taps=\(warmupCount + measuredCount)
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
        PA06_PERF_REPORT_END
        """)

        do {
            let restartedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
            let entries = try restartedStore.fetchEntries()
            let localResults = try restartedStore.fetchAllLocalResults()
            let quickLogs = try restartedStore.fetchQuickCoffeeLogs()
            XCTAssertEqual(entries.count, seedCount)
            XCTAssertEqual(localResults.count, manualCoffeeEntries)
            XCTAssertTrue(localResults.allSatisfy { $0.state == .confirmed && $0.category == .coffee })
            XCTAssertEqual(quickLogs.count, warmupCount + measuredCount)
            XCTAssertTrue(quickLogs.allSatisfy { $0.state == .confirmed && $0.occurredDay == today && $0.caffeineMg == nil })
            XCTAssertEqual(
                QuickCoffeeSummary.confirmedCupCount(
                    on: today,
                    logs: quickLogs,
                    entries: entries,
                    localResults: localResults
                ),
                manualCoffeeEntries + warmupCount + measuredCount
            )
        }
        XCTAssertEqual(renderedVisibleCount, warmupCount + measuredCount, "Tap-to-durable-receipt UI and read-back must verify in every run")
        XCTAssertEqual(failureCount, 0, "Zero tap-to-durable-receipt runs may fail or time out during benchmark")
        XCTAssertLessThanOrEqual(p95Ms, 200.0, "P95 one-tap coffee to durable receipt latency must be <= 200 ms (actual: \(p95Ms) ms)")
        #endif
    }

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
    private static func scrollToTop(in root: UIView) -> Bool {
        guard let scrollView = findVerticalScrollView(in: root) else {
            return findAnyScrollView(in: root) != nil
        }
        scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: -scrollView.adjustedContentInset.top), animated: false)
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

    @MainActor
    private static func findAnyScrollView(in view: UIView) -> UIScrollView? {
        if let scrollView = view as? UIScrollView {
            return scrollView
        }
        for subview in view.subviews {
            if let found = findAnyScrollView(in: subview) {
                return found
            }
        }
        return nil
    }

    private static func milliseconds(from duration: Duration) -> Double {
        let components = duration.components
        return Double(components.seconds) * 1000.0 + Double(components.attoseconds) / 1e15
    }
}
