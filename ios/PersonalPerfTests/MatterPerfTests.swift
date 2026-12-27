import XCTest
import SwiftUI
import UIKit
import QuartzCore
import CryptoKit
import PersonalCore
@testable import Personal

private struct MatterPerfFixedClock: TimelineClock {
    let date: Date
    let timeZone: TimeZone

    func now() -> Date { date }
    func currentTimeZone() -> TimeZone { timeZone }
}

final class MatterPerfTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("personal-pa08-perf-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    // AC5: Release configuration, 1,000 pre-seeded synthetic matters (25 due/actionable,
    // 300 upcoming waiting/snoozed, 675 done/abandoned/paused) in isolated SQLite, real mounted
    // MattersListScreen in UIWindow + UIHostingController, 5 warmup + 30 measured runs,
    // rank-29 P95 opening/loading & rendering the actionable list <= 300 ms, failures = 0,
    // timeouts retained.
    @MainActor
    func testAC5_PA08_ReleaseOpenActionableMattersListP95With1000SyntheticMatters() throws {
        #if DEBUG
        XCTFail("PA-08 AC5 benchmark must run in Release configuration")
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
        let seedTime = try XCTUnwrap(comps.date)
        let evalTime = seedTime.addingTimeInterval(8 * 3600) // 2026-12-26 20:34 (after tonight 20:00)
        let seedClock = MatterPerfFixedClock(date: seedTime, timeZone: tz)
        let evalClock = MatterPerfFixedClock(date: evalTime, timeZone: tz)

        let totalMatters = 1_000
        let dueCount = 25
        let upcomingCount = 300
        let closedCount = totalMatters - dueCount - upcomingCount // 675
        let warmupCount = 5
        let measuredCount = 30
        let timeoutMs = 2_000.0
        let storeURL = tempDir.appendingPathComponent("personal-pa08-perf-1000.sqlite")

        // Seed 1,000 synthetic matters via the real public SQLiteTimelineStore API.
        do {
            let seedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: seedClock)
            let dueTrigger = evalTime.addingTimeInterval(-600)        // 10 min before evalTime
            let futureWait = evalTime.addingTimeInterval(3 * 86_400)  // 3 days after evalTime
            let futureSnooze = evalTime.addingTimeInterval(7_200)     // 2 hours after evalTime

            for i in 1...totalMatters {
                let entry = try seedStore.saveCapture(
                    rawText: "合成事项样本 #\(i)：今晚把资料发给朋友",
                    requestId: "pa08-perf-cap-\(i)"
                ).entry
                let added = try seedStore.addLocalResults(
                    entryId: entry.id,
                    drafts: [LocalResultDraft(kind: .promise(text: "事项承诺 #\(i)"))],
                    requestId: "pa08-perf-add-\(i)"
                )
                let suggested = try XCTUnwrap(added.results.first)
                let confirmed = try XCTUnwrap(
                    seedStore.confirmLocalResults(
                        entryId: entry.id,
                        items: [LocalResultGuard(suggested)],
                        requestId: "pa08-perf-cfm-\(i)"
                    ).confirmedResults.first
                )
                let matter = try seedStore.promotePromise(
                    localResultId: confirmed.id,
                    nextStep: "跟进合成承诺 #\(i)",
                    triggerAt: dueTrigger
                ).matter

                if i <= dueCount {
                    // Mix of due pending, due waitingForReply, and due snoozed
                    if i % 3 == 1 {
                        _ = try seedStore.setMatterWaiting(
                            MatterGuard(matter),
                            waitingOn: "朋友\(i)",
                            triggerAt: dueTrigger
                        )
                    } else if i % 3 == 2 {
                        _ = try seedStore.snoozeMatter(
                            MatterGuard(matter),
                            until: dueTrigger
                        )
                    }
                } else if i <= dueCount + upcomingCount {
                    if i % 2 == 0 {
                        _ = try seedStore.setMatterWaiting(
                            MatterGuard(matter),
                            waitingOn: "联系人\(i)",
                            triggerAt: futureWait
                        )
                    } else {
                        _ = try seedStore.snoozeMatter(
                            MatterGuard(matter),
                            until: futureSnooze
                        )
                    }
                } else {
                    if i % 2 == 0 {
                        _ = try seedStore.completeMatter(MatterGuard(matter), note: "已完成 #\(i)")
                    } else {
                        _ = try seedStore.abandonMatter(MatterGuard(matter), reason: "不再需要 #\(i)")
                    }
                }
            }
        }

        var warmupMs: [Double] = []
        var measuredMs: [Double] = []
        var failureCount = 0
        var renderedVisibleCount = 0
        var failureNotes: [String] = []
        var windowSizeText = "0x0"

        do {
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
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
            }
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
                    // Baseline empty screen before opening MattersListScreen so every run measures a
                    // real cold open + pixel transition to the populated actionable list.
                    let placeholderVC = UIHostingController(
                        rootView: Color(.systemGroupedBackground).ignoresSafeArea()
                    )
                    window.rootViewController = placeholderVC
                    placeholderVC.view.setNeedsLayout()
                    window.layoutIfNeeded()
                    CATransaction.flush()
                    RunLoop.main.run(until: Date())

                    let preImage = renderer.image { _ in
                        window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
                    }
                    let preDigest = preImage.cgImage?.dataProvider?.data.map { SHA256.hash(data: $0 as Data) }

                    let start = continuousClock.now
                    do {
                        let freshStore = try SQLiteTimelineStore(storageURL: storeURL, clock: evalClock)
                        let vm = MatterViewModel(store: freshStore, clock: evalClock)
                        let screen = NavigationStack {
                            MattersListScreen(viewModel: vm)
                        }
                        let hostingVC = UIHostingController(rootView: screen)
                        window.rootViewController = hostingVC
                        let loadedOK = vm.refreshActionableMatters()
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
                        let stateOK = loadedOK
                            && vm.matters.count == totalMatters
                            && vm.actionableMatters.count == dueCount
                            && vm.upcomingMatters.count == upcomingCount
                            && vm.closedOrPausedMatters.count == closedCount
                            && vm.actionableMatters.allSatisfy { $0.isActionable(at: evalTime) }
                        let renderedOK = postRender.ok
                            && postRender.digest != nil
                            && postRender.digest != preDigest

                        if stateOK && renderedOK && ms <= timeoutMs {
                            renderedVisibleCount += 1
                        } else {
                            failureCount += 1
                            if failureNotes.count < 5 {
                                failureNotes.append("iter=\(index) stateOK=\(stateOK) renderedOK=\(renderedOK) ms=\(String(format: "%.3f", ms))")
                            }
                        }
                        window.rootViewController = nil
                        CATransaction.flush()
                        RunLoop.main.run(until: Date())
                        return ms
                    } catch {
                        let elapsed = start.duration(to: continuousClock.now)
                        let ms = durationMilliseconds(elapsed)
                        failureCount += 1
                        if failureNotes.count < 5 {
                            failureNotes.append("iter=\(index) error=\(error)")
                        }
                        window.rootViewController = nil
                        return ms
                    }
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
        PA08_PERF_REPORT_BEGIN
        build_config=Release
        mounted_ui=MattersListScreen+NavigationStack(UIWindow+UIHostingController)
        window_size=\(windowSizeText)
        seed_matters=\(totalMatters)
        due_actionable_matters=\(dueCount)
        upcoming_matters=\(upcomingCount)
        closed_matters=\(closedCount)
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
        PA08_PERF_REPORT_END
        """)

        XCTAssertEqual(renderedVisibleCount, warmupCount + measuredCount, "Actionable matters list UI must render visibly in every run")
        XCTAssertEqual(failureCount, 0, "Zero benchmark runs may fail or time out")
        XCTAssertLessThanOrEqual(p95Ms, 300.0, "P95 open actionable matters list from 1,000 matters must be <= 300 ms (actual: \(p95Ms) ms)")
        #endif
    }
}
