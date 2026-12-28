import XCTest
import SwiftUI
import UIKit
import QuartzCore
import CryptoKit
import PersonalCore
@testable import Personal

private struct TodayPerfFixedClock: TimelineClock {
    let date: Date
    let timeZone: TimeZone

    func now() -> Date { date }
    func currentTimeZone() -> TimeZone { timeZone }
}

final class TodayPerfTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("personal-pa09-perf-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    // AC5: Release configuration, 1,000 pre-seeded synthetic matters + 6 pinned cards in isolated
    // SQLite, real mounted TodayScreen inside NavigationStack in UIWindow + UIHostingController
    // (390x844), 5 warmup + 30 measured runs, sorted rank-29 P95 <= 350 ms, failures = 0,
    // timeouts retained.
    @MainActor
    func testAC5_PA09_ReleaseOpenTodayFirstScreenP95With1000MattersAnd6PinnedCards() throws {
        #if DEBUG
        XCTFail("PA-09 AC5 benchmark must run in Release configuration")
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
        let evalTime = try XCTUnwrap(comps.date)
        let evalClock = TodayPerfFixedClock(date: evalTime, timeZone: tz)

        let totalMatters = 1_000
        let overdueCount = 10
        let dueTodayCount = 15
        let upcomingCount = 300
        let warmupCount = 5
        let measuredCount = 30
        let timeoutMs = 2_000.0
        let storeURL = tempDir.appendingPathComponent("personal-pa09-perf-1000.sqlite")

        // Seed 1,000 synthetic matters + real backing data for all 6 pinned cards via public SQLite API.
        do {
            let seedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: evalClock)
            let overdueTrigger = evalTime.addingTimeInterval(-3_600)   // 11:34 today
            let dueTodayTrigger = evalTime.addingTimeInterval(4 * 3_600) // 16:34 today
            let futureTrigger = evalTime.addingTimeInterval(3 * 86_400)  // 3 days later

            for i in 1...totalMatters {
                let entry = try seedStore.saveCapture(
                    rawText: "合成今日事项 #\(i)：按时推进待办",
                    requestId: "pa09-perf-cap-\(i)"
                ).entry
                let added = try seedStore.addLocalResults(
                    entryId: entry.id,
                    drafts: [LocalResultDraft(kind: .promise(text: "今日承诺 #\(i)"))],
                    requestId: "pa09-perf-add-\(i)"
                )
                let suggested = try XCTUnwrap(added.results.first)
                let confirmed = try XCTUnwrap(
                    seedStore.confirmLocalResults(
                        entryId: entry.id,
                        items: [LocalResultGuard(suggested)],
                        requestId: "pa09-perf-cfm-\(i)"
                    ).confirmedResults.first
                )

                if i <= overdueCount {
                    _ = try seedStore.promotePromise(
                        localResultId: confirmed.id,
                        nextStep: "立即处理 #\(i)",
                        triggerAt: overdueTrigger.addingTimeInterval(TimeInterval(i * 60))
                    )
                } else if i <= overdueCount + dueTodayCount {
                    _ = try seedStore.promotePromise(
                        localResultId: confirmed.id,
                        nextStep: "今日跟进 #\(i)",
                        triggerAt: dueTodayTrigger.addingTimeInterval(TimeInterval(i * 60))
                    )
                } else if i <= overdueCount + dueTodayCount + upcomingCount {
                    let matter = try seedStore.promotePromise(
                        localResultId: confirmed.id,
                        nextStep: "等待跟进 #\(i)",
                        triggerAt: futureTrigger
                    ).matter
                    _ = try seedStore.setMatterWaiting(
                        MatterGuard(matter),
                        waitingOn: "联系人\(i)",
                        triggerAt: futureTrigger
                    )
                } else {
                    let matter = try seedStore.promotePromise(
                        localResultId: confirmed.id,
                        nextStep: "已完结 #\(i)",
                        triggerAt: overdueTrigger
                    ).matter
                    _ = try seedStore.completeMatter(MatterGuard(matter), note: "已完成 #\(i)")
                }
            }

            // Seed real records for the 6 pinned cards + 1 past-year On This Day entry.
            _ = try seedStore.recordQuickCoffee(requestId: "pa09-perf-coffee-1", caffeineMg: 120)
            _ = try seedStore.createPlace(name: "蓝瓶咖啡", city: "上海", source: .empty)
            _ = try seedStore.importSharedLink(
                SharedLinkHandoff(
                    requestId: "09000000-0000-4000-8000-000000000001",
                    url: "https://example.local/today-perf",
                    excerpt: "合成收藏摘录",
                    source: "测试来源",
                    mode: .new,
                    createdAt: evalTime
                )
            )
            _ = try seedStore.saveTodayPinnedCards(TodayPinnedCardConfig.defaults())
            let pastYear = evalTime.addingTimeInterval(-365 * 86_400)
            _ = try seedStore.saveCapture(
                rawText: "去年今天的合成回忆",
                requestId: "pa09-perf-otd-1",
                occurrence: .instant(pastYear)
            )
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

            // Shared already-booted app ViewModels (matching switching into Today from Timeline!).
            let sharedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: evalClock)
            let timelineVM = TimelineViewModel(store: sharedStore, clock: evalClock)
            XCTAssertTrue(timelineVM.loadEntries())
            let matterVM = MatterViewModel(store: sharedStore, clock: evalClock)
            XCTAssertTrue(matterVM.loadMatters())
            let coffeeVM = QuickCoffeeViewModel(store: sharedStore, clock: evalClock)
            XCTAssertTrue(coffeeVM.loadLogs())
            let spendVM = SpendViewModel(store: sharedStore)
            XCTAssertTrue(spendVM.reload())
            let placesVM = PlacesViewModel(store: sharedStore, clock: evalClock)
            XCTAssertTrue(placesVM.loadPlaces())
            let linksVM = SavedLinksViewModel(store: sharedStore, queue: nil)
            XCTAssertTrue(linksVM.loadLinks())
            let stageVM = StageReviewViewModel(store: sharedStore, clock: evalClock)
            XCTAssertTrue(stageVM.reload())

            let continuousClock = ContinuousClock()
            let rendererFormat = UIGraphicsImageRendererFormat()
            rendererFormat.scale = 1.0
            let renderer = UIGraphicsImageRenderer(bounds: window.bounds, format: rendererFormat)

            func runIteration(_ index: Int) -> Double {
                autoreleasepool {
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
                        let todayVM = TodayViewModel(store: freshStore, clock: evalClock)
                        let todayScreen = TodayScreen(
                            viewModel: todayVM,
                            timelineViewModel: timelineVM,
                            matterViewModel: matterVM,
                            quickCoffeeViewModel: coffeeVM,
                            spendViewModel: spendVM,
                            placesViewModel: placesVM,
                            savedLinksViewModel: linksVM,
                            stageReviewViewModel: stageVM
                        )
                        let hostingVC = UIHostingController(rootView: NavigationStack { todayScreen })
                        window.rootViewController = hostingVC
                        let loadedOK = todayScreen.performOpenToday()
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
                            && todayVM.snapshot.allDueMatters.count == (overdueCount + dueTodayCount)
                            && todayVM.snapshot.topThreeMatters.count == 3
                            && todayVM.snapshot.visiblePinnedCards.count == 6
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
        PA09_PERF_REPORT_BEGIN
        build_config=Release
        mounted_ui=TodayScreen+NavigationStack(UIWindow+UIHostingController)
        window_size=\(windowSizeText)
        seed_matters=\(totalMatters)
        due_matters=\(overdueCount + dueTodayCount)
        pinned_cards=6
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
        PA09_PERF_REPORT_END
        """)

        XCTAssertEqual(renderedVisibleCount, warmupCount + measuredCount, "Today first screen UI must render visibly in every run")
        XCTAssertEqual(failureCount, 0, "Zero benchmark runs may fail or time out")
        XCTAssertLessThanOrEqual(p95Ms, 350.0, "P95 switching into Today first screen with 1,000 matters + 6 pinned cards must be <= 350 ms (actual: \(p95Ms) ms)")
        #endif
    }
}
