import XCTest
import SwiftUI
import UIKit
import QuartzCore
import CryptoKit
import PersonalCore
@testable import Personal

private struct ParsePerfFixedClock: TimelineClock {
    let date: Date
    let timeZone: TimeZone

    func now() -> Date { date }
    func currentTimeZone() -> TimeZone { timeZone }
}

/// Test-target-only channel double that stays pending until cancelled so Release perf measures the
/// real user action ("继续分析") to visible processing indicator rendered on a mounted EntryDetailScreen.
private struct PerfPendingNoteParseChannel: NoteParseChannel {
    let channelVersion: String = "perf-pending-v1"
    let isAvailable: Bool = true

    func parse(_ request: NoteParseRequest) async throws -> NoteParseChannelResponse {
        try await Task.sleep(for: .seconds(60))
        throw NoteParseChannelError.cancelled
    }
}

final class NoteParsePerfTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("personal-pa07-perf-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    // AC6 (PA-07): Release configuration, real mounted EntryDetailScreen in UIWindow + UIHostingController,
    // 1,000 pre-seeded synthetic records, 5 warmup + 30 measured runs, rank-29 sorted sample = P95 <= 150 ms
    // from tapping "继续分析" to visible processing state rendered on screen. Timeouts and failures retained.
    @MainActor
    func testAC6_PA07_ReleaseTapAnalyzeToVisibleProcessingIndicatorP95With1000SyntheticRecords() throws {
        #if DEBUG
        XCTFail("PA-07 AC6 benchmark must run in Release configuration")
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
        let clock = ParsePerfFixedClock(date: baseDate, timeZone: tz)

        let seedCount = 1_000
        let warmupCount = 5
        let measuredCount = 30
        let targetCount = warmupCount + measuredCount
        let timeoutMs = 1_500.0
        let storeURL = tempDir.appendingPathComponent("personal-pa07-perf-1000.sqlite")
        var warmupMs: [Double] = []
        var measuredMs: [Double] = []
        var failureCount = 0
        var renderedVisibleCount = 0
        var windowSizeText = "0x0"
        var failureNotes: [String] = []

        do {
            let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
            var targetEntryIds: [UUID] = []
            targetEntryIds.reserveCapacity(targetCount)

            for i in 1...seedCount {
                let isTarget = i > seedCount - targetCount
                let text = isTarget
                    ? "午饭我付了 268，另喝一杯冰美式，今晚把照片发给朋友"
                    : "合成记录 #\(i)：离线样本，用于分析处理态渲染性能测试。"
                let entry = try store.saveCapture(rawText: text, requestId: "pa07-perf-seed-\(i)").entry
                if isTarget {
                    targetEntryIds.append(entry.id)
                }
            }
            XCTAssertEqual(targetEntryIds.count, targetCount)

            let viewModel = TimelineViewModel(store: store, clock: clock)
            XCTAssertTrue(viewModel.loadEntries())
            XCTAssertEqual(viewModel.entries.count, seedCount)

            let parseViewModel = NoteParseViewModel(
                timelineViewModel: viewModel,
                parseStore: store,
                channel: PerfPendingNoteParseChannel(),
                clock: clock,
                timeoutDuration: .seconds(NoteParseProtocol.defaultTimeoutSeconds)
            )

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

            let continuousClock = ContinuousClock()
            let rendererFormat = UIGraphicsImageRendererFormat()
            rendererFormat.scale = 1.0
            let renderer = UIGraphicsImageRenderer(bounds: window.bounds, format: rendererFormat)

            func runIteration(_ entryId: UUID, iteration: Int) -> Double {
                let screen = EntryDetailScreen(
                    viewModel: viewModel,
                    entryId: entryId,
                    noteParseViewModel: parseViewModel
                )
                let hostingController = UIHostingController(rootView: AnyView(NavigationStack { screen }))
                window.rootViewController = hostingController
                hostingController.view.setNeedsLayout()
                window.layoutIfNeeded()
                CATransaction.flush()
                RunLoop.main.run(until: Date())
                _ = Self.scrollToBottom(in: hostingController.view)
                window.layoutIfNeeded()
                CATransaction.flush()
                RunLoop.main.run(until: Date())

                let preImage = renderer.image { _ in
                    window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
                }
                let preRender = renderedImageFingerprint(
                    image: preImage,
                    window: window,
                    hostingController: hostingController
                )
                let preStateOK = parseViewModel.state(for: entryId).status == .idle

                let start = continuousClock.now
                let task = screen.performContinueParseAfterConsentAction(requestId: "pa07-perf-req-\(iteration)")
                RunLoop.main.run(until: Date())
                hostingController.view.setNeedsLayout()
                window.layoutIfNeeded()
                CATransaction.flush()
                RunLoop.main.run(until: Date())
                _ = Self.scrollToBottom(in: hostingController.view)
                window.layoutIfNeeded()
                CATransaction.flush()
                RunLoop.main.run(until: Date())
                let postImage = renderer.image { _ in
                    window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
                }
                let elapsed = start.duration(to: continuousClock.now)
                let ms = durationMilliseconds(elapsed)

                let postState = parseViewModel.state(for: entryId)
                let postRender = renderedImageFingerprint(
                    image: postImage,
                    window: window,
                    hostingController: hostingController
                )

                // Cleanly cancel the pending background task after measurement finishes.
                task?.cancel()
                parseViewModel.cancelActiveParse(for: entryId)

                let stateOK = preStateOK && postState.status == .processing && postState.isProcessing
                let renderedOK = preRender.ok
                    && postRender.ok
                    && preRender.digest != nil
                    && postRender.digest != nil
                    && preRender.digest != postRender.digest
                if stateOK && renderedOK && ms <= timeoutMs {
                    renderedVisibleCount += 1
                } else {
                    failureCount += 1
                    if failureNotes.count < 5 {
                        failureNotes.append("iter=\(iteration) stateOK=\(stateOK) renderedOK=\(renderedOK) ms=\(String(format: "%.3f", ms))")
                    }
                }
                return ms
            }

            for index in 0..<targetCount {
                let ms = runIteration(targetEntryIds[index], iteration: index)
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
        let failureNoteList = failureNotes.joined(separator: " | ")

        print("""
        PA07_PERF_REPORT_BEGIN
        build_config=Release
        mounted_ui=EntryDetailScreen+NavigationStack(UIWindow+UIHostingController)
        window_size=\(windowSizeText)
        seed_records=\(seedCount)
        target_entries=\(targetCount)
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
        PA07_PERF_REPORT_END
        """)

        XCTAssertEqual(renderedVisibleCount, warmupCount + measuredCount, "Processing indicator must visibly render in every run")
        XCTAssertEqual(failureCount, 0, "Zero runs may fail or time out during benchmark")
        XCTAssertLessThanOrEqual(p95Ms, 150.0, "P95 tap-analyze to visible processing state must be <= 150 ms (actual: \(p95Ms) ms)")
        #endif
    }

    @MainActor
    private static func scrollToBottom(in root: UIView) -> Bool {
        guard let scrollView = findVerticalScrollView(in: root) else { return false }
        let maxY = max(
            -scrollView.adjustedContentInset.top,
            scrollView.contentSize.height - scrollView.bounds.height + scrollView.adjustedContentInset.bottom
        )
        scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: maxY), animated: false)
        return true
    }
}
