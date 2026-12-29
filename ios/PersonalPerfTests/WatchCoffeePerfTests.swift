import XCTest
import SwiftUI
import UIKit
import QuartzCore
import CryptoKit
import PersonalCore
@testable import Personal

private final class WatchPerfAdvancingClock: TimelineClock, @unchecked Sendable {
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

final class WatchCoffeePerfTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("personal-pa25-watch-perf-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    /// AC5: Release configuration, real mounted `WatchCoffeeQuickView` in `UIWindow + UIHostingController`
    /// sized to Apple Watch 42mm viewport (198x242), 5 warm-ups + 30 measured runs, sorted 29th sample
    /// = P95 <= 300 ms from Watch tap -> durable outbox file persistence + fresh disk read-back ->
    /// visible "已存手表 · 待送达" UI render with verified pixel diff (`postDigest != preDigest`).
    @MainActor
    func testAC5_PA25_ReleaseWatchLocalConfirmationP95Under300ms() throws {
        #if DEBUG
        XCTFail("PA-25 AC5 benchmark must run in Release configuration")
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
        let clock = WatchPerfAdvancingClock(base: baseDate, timeZone: tz)
        let epochId = "pa25-perf-epoch"
        let outboxURL = tempDir.appendingPathComponent("watch-coffee-perf-outbox.json")

        let warmupCount = 5
        let measuredCount = 30
        let timeoutMs = 2_000.0
        var warmupMs: [Double] = []
        var measuredMs: [Double] = []
        var failureCount = 0
        var renderedVisibleCount = 0
        var failureNotes: [String] = []
        let watchFrame = CGRect(x: 0, y: 0, width: 198, height: 242)

        do {
            let store = try WatchCoffeeOutboxStore(storageURL: outboxURL, clock: clock)
            let watchVM = WatchCoffeeViewModel(
                store: store,
                transport: nil,
                initialPairingEpochId: epochId,
                initiallyConnected: false
            )

            let window: UIWindow
            if let activeScene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive })
                ?? UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
                window = UIWindow(windowScene: activeScene)
            } else {
                window = UIWindow(frame: watchFrame)
            }
            window.frame = watchFrame
            window.bounds = watchFrame
            window.makeKeyAndVisible()
            defer {
                window.isHidden = true
                window.rootViewController = nil
                CATransaction.flush()
            }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))

            let screen = WatchCoffeeQuickView(viewModel: watchVM)
            let hostingController = UIHostingController(rootView: screen)
            hostingController.view.frame = watchFrame
            window.rootViewController = hostingController
            hostingController.view.setNeedsLayout()
            window.layoutIfNeeded()
            CATransaction.flush()
            RunLoop.main.run(until: Date())
            hostingController.view.setNeedsLayout()
            window.layoutIfNeeded()
            CATransaction.flush()
            RunLoop.main.run(until: Date())

            let continuousClock = ContinuousClock()
            let rendererFormat = UIGraphicsImageRendererFormat()
            rendererFormat.scale = 1.0
            let renderer = UIGraphicsImageRenderer(bounds: watchFrame, format: rendererFormat)

            func runIteration(_ iteration: Int) -> Double {
                let preImage = renderer.image { _ in
                    window.drawHierarchy(in: watchFrame, afterScreenUpdates: true)
                }
                let preRender = renderedImageFingerprint(
                    image: preImage,
                    window: window,
                    hostingController: hostingController
                )
                let preStateOK = watchVM.pendingCount == iteration

                let start = continuousClock.now
                let op = watchVM.tapRecordCoffee()
                RunLoop.main.run(until: Date())
                hostingController.view.setNeedsLayout()
                window.layoutIfNeeded()
                CATransaction.flush()
                RunLoop.main.run(until: Date())
                let renderedImage = renderer.image { _ in
                    window.drawHierarchy(in: watchFrame, afterScreenUpdates: true)
                }

                // Durable confirmation read-back from a fresh outbox store instance on disk.
                var readBackOK = false
                if let op,
                   let verifyStore = try? WatchCoffeeOutboxStore(storageURL: outboxURL, clock: clock),
                   let snapshot = try? verifyStore.loadSnapshot(),
                   snapshot.pendingOperations.count == iteration + 1,
                   snapshot.pendingOperations.last?.operationId == op.operationId,
                   snapshot.pendingOperations.last?.state == .pendingOnWatch {
                    readBackOK = true
                }
                let elapsed = start.duration(to: continuousClock.now)
                let ms = durationMilliseconds(elapsed)

                let postRender = renderedImageFingerprint(
                    image: renderedImage,
                    window: window,
                    hostingController: hostingController
                )
                let stateOK = op != nil
                    && watchVM.pendingCount == iteration + 1
                    && watchVM.statusTitle == "已存手表 · 待送达"
                    && watchVM.errorMessage == nil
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
        PA25_PERF_REPORT_BEGIN
        build_config=Release
        mounted_ui=WatchCoffeeQuickView(UIWindow+UIHostingController)
        window_size=\(Int(watchFrame.width))x\(Int(watchFrame.height))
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
        PA25_PERF_REPORT_END
        """)

        let finalStore = try WatchCoffeeOutboxStore(storageURL: outboxURL, clock: clock)
        let finalSnapshot = try finalStore.loadSnapshot()
        XCTAssertEqual(finalSnapshot.pendingOperations.count, warmupCount + measuredCount)
        XCTAssertEqual(renderedVisibleCount, warmupCount + measuredCount, "All 35 runs must render visible Watch local confirmation with pixel diff")
        XCTAssertEqual(failureCount, 0, "Zero Watch local confirmation runs may fail or time out")
        XCTAssertLessThanOrEqual(p95Ms, 300.0, "P95 Watch local confirmation latency must be <= 300 ms (actual: \(p95Ms) ms)")
        #endif
    }
}
