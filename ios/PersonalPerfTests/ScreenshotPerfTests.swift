import XCTest
import SwiftUI
import UIKit
import QuartzCore
import CryptoKit
import PersonalCore
@testable import Personal

private struct ScreenshotPerfFixedClock: TimelineClock {
    let date: Date
    let timeZone: TimeZone

    func now() -> Date { date }
    func currentTimeZone() -> TimeZone { timeZone }
}

final class ScreenshotPerfTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("personal-pa13-perf-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    // AC5: Release configuration, real on-device Apple Vision OCR on a synthetic 1080p (1080x1920)
    // receipt PNG inside real mounted ScreenshotExtractScreen(UIWindow + UIHostingController),
    // 5 warmup + 30 measured runs, rank-29 P95 <= 3,000 ms, failures = 0, timeouts retained.
    @MainActor
    func testAC5_PA13_Release1080pLocalRecognitionAndDisplayP95() async throws {
        #if DEBUG
        XCTFail("PA-13 AC5 benchmark must run in Release configuration")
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
        let clock = ScreenshotPerfFixedClock(date: try XCTUnwrap(comps.date), timeZone: tz)

        let warmupCount = 5
        let measuredCount = 30
        let budgetMs = 3_000.0
        let timeoutMs = 10_000.0

        // Generate synthetic 1080x1920 receipt PNG and verify exact 1080p dimensions.
        let receiptData = ScreenshotTestImages.receiptOriginal300Actual268PNG(
            width: 1080,
            height: 1920,
            footerNote: "PA13-PERF-1080P"
        )
        let uiImage = try XCTUnwrap(UIImage(data: receiptData))
        let cgImage = try XCTUnwrap(uiImage.cgImage)
        XCTAssertEqual(cgImage.width, 1080)
        XCTAssertEqual(cgImage.height, 1920)

        let storeURL = tempDir.appendingPathComponent("personal-pa13-perf.sqlite")
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let timelineVM = TimelineViewModel(store: store, clock: clock)
        timelineVM.loadEntries()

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
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertGreaterThan(window.bounds.width, 0)
        XCTAssertGreaterThan(window.bounds.height, 0)
        let windowSizeText = "\(Int(window.bounds.width))x\(Int(window.bounds.height))"

        let continuousClock = ContinuousClock()
        let rendererFormat = UIGraphicsImageRendererFormat()
        rendererFormat.scale = 1.0
        let renderer = UIGraphicsImageRenderer(bounds: window.bounds, format: rendererFormat)

        var warmupMs: [Double] = []
        var measuredMs: [Double] = []
        var failureCount = 0
        var renderedVisibleCount = 0
        var failureNotes: [String] = []

        func runIteration(_ index: Int, isWarmup: Bool) async -> Double {
            let vm = ScreenshotViewModel(timelineViewModel: timelineVM, store: store)
            let screen = ScreenshotExtractScreen(viewModel: vm, timelineViewModel: timelineVM)
            let hostingVC = UIHostingController(rootView: NavigationStack { screen })
            window.rootViewController = hostingVC
            hostingVC.view.setNeedsLayout()
            window.layoutIfNeeded()
            CATransaction.flush()
            await Task.yield()

            let preImage = renderer.image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            let preDigest = preImage.cgImage?.dataProvider?.data.map { SHA256.hash(data: $0 as Data) }

            let start = continuousClock.now
            await screen.performPerfRecognition(imageData: receiptData)
            hostingVC.view.setNeedsLayout()
            window.layoutIfNeeded()
            CATransaction.flush()
            await Task.yield()
            let renderedImage = renderer.image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            let elapsed = start.duration(to: continuousClock.now)
            let ms = durationMilliseconds(elapsed)

            if !isWarmup {
                let postRender = renderedImageFingerprint(
                    image: renderedImage,
                    window: window,
                    hostingController: hostingVC
                )
                let stateOK: Bool
                if case .reviewCandidates(let recognition) = vm.phase {
                    stateOK = recognition.recommendedCandidate?.amountCents == 26_800
                        && recognition.candidates.contains(where: { $0.amountCents == 30_000 })
                } else {
                    stateOK = false
                }
                let renderedOK = postRender.ok
                    && postRender.digest != nil
                    && postRender.digest != preDigest

                if stateOK && renderedOK && ms <= timeoutMs {
                    renderedVisibleCount += 1
                } else {
                    failureCount += 1
                    failureNotes.append("run \(index): stateOK=\(stateOK), renderedOK=\(renderedOK), ms=\(String(format: "%.2f", ms))")
                }
            }
            return ms
        }

        for idx in 0..<warmupCount {
            let ms = await runIteration(idx, isWarmup: true)
            warmupMs.append(ms)
        }
        for idx in 0..<measuredCount {
            let ms = await runIteration(idx, isWarmup: false)
            measuredMs.append(ms)
        }

        let sorted = measuredMs.sorted()
        let p50 = sorted[14]
        let p95 = sorted[28] // 29th sorted sample of 30 (rank-29 P95)
        let maxMs = sorted.last ?? 0.0
        let minMs = sorted.first ?? 0.0

        let reportLines = [
            "PA13_PERF_REPORT_BEGIN",
            "config=Release",
            "image_resolution=\(cgImage.width)x\(cgImage.height)",
            "image_bytes=\(receiptData.count)",
            "window_size=\(windowSizeText)",
            "warmup_runs=\(warmupCount)",
            "measured_runs=\(measuredCount)",
            "rendered_visible_runs=\(renderedVisibleCount)",
            "failures=\(failureCount)",
            String(format: "min_ms=%.2f", minMs),
            String(format: "p50_ms=%.2f", p50),
            String(format: "p95_rank29_ms=%.2f", p95),
            String(format: "max_ms=%.2f", maxMs),
            String(format: "budget_p95_ms=%.2f", budgetMs),
            "warmup_samples_ms=\(warmupMs.map { String(format: "%.2f", $0) }.joined(separator: ","))",
            "measured_samples_ms=\(measuredMs.map { String(format: "%.2f", $0) }.joined(separator: ","))",
            "sorted_samples_ms=\(sorted.map { String(format: "%.2f", $0) }.joined(separator: ","))",
            "failure_notes=\(failureNotes.joined(separator: "; "))",
            "PA13_PERF_REPORT_END"
        ]
        print(reportLines.joined(separator: "\n"))

        XCTAssertEqual(failureCount, 0, "PA-13 AC5 must have 0 failures: \(failureNotes.joined(separator: "; "))")
        XCTAssertEqual(renderedVisibleCount, measuredCount)
        XCTAssertLessThanOrEqual(
            p95,
            budgetMs,
            String(format: "PA-13 AC5 1080p local OCR rank-29 P95 %.2f ms exceeded %.2f ms budget", p95, budgetMs)
        )
        #endif
    }
}
