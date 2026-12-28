import XCTest
import SwiftUI
import UIKit
import QuartzCore
import PersonalCore
@testable import Personal

private struct StageReviewPerfFixedClock: TimelineClock {
    let date: Date
    let timeZone: TimeZone

    func now() -> Date { date }
    func currentTimeZone() -> TimeZone { timeZone }
}

private final class StageReviewPerfDeniedPhotoLibrary: PhotoLibraryProviding, @unchecked Sendable {
    func authorizationState() -> PhotoAuthorizationState { .denied }
    func requestAuthorization() async -> PhotoAuthorizationState { .denied }
    func fetchPhotoCandidates() async throws -> [PhotoAssetCandidate] { [] }
    func loadThumbnailData(forLocalIdentifier localIdentifier: String, targetPixelSize: Int) async throws -> Data? { nil }
}

final class StageReviewPerfTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("personal-pa31-perf-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    // AC5 (PA-31): Release build, real mounted ReviewScreen in UIWindow + UIHostingController,
    // 10,000 synthetic records in SQLite (with local results, matters, quick coffee & visibility metadata),
    // 5 warmups + 30 measured runs, 29th sorted sample (1-indexed) = P95 <= 500 ms, 0 failures.
    @MainActor
    func testAC5_PA31_ReleaseWeeklyReviewFirstScreenP95With10000SyntheticRecords() throws {
        #if DEBUG
        XCTFail("PA-31 AC5 benchmark must run in Release configuration")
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
        let clock = StageReviewPerfFixedClock(date: baseDate, timeZone: tz)
        let storeURL = tempDir.appendingPathComponent("personal-pa31-perf-10000.sqlite")

        let totalRecords = 10_000
        let warmupCount = 5
        let measuredCount = 30
        var expectedWeekSpendCents = 0
        var expectedWeekCoffeeCups = 0
        var expectedWeekCompletedCommitments = 0
        var expectedWeekDays = Set<EventCalendarDay>()
        let targetWeek = StageReviewRange.week(containing: EventCalendarDay(year: 2026, month: 12, day: 26))

        // Seed 10,000 synthetic records distributed across 365 days ending on 2026-12-27.
        do {
            let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
            let anchorDay = EventCalendarDay(year: 2026, month: 12, day: 27)
            for i in 0..<totalRecords {
                let dayOffset = -(i % 365)
                let day = anchorDay.addingDays(dayOffset)
                let isDateOnly = (i % 5 == 0)
                let occurrence: EventOccurrence
                if isDateOnly {
                    occurrence = .dateOnly(day)
                } else {
                    var dc = DateComponents()
                    dc.calendar = Calendar(identifier: .gregorian)
                    dc.timeZone = tz
                    dc.year = day.year
                    dc.month = day.month
                    dc.day = day.day
                    dc.hour = 9 + (i % 12)
                    dc.minute = i % 60
                    let instant = try XCTUnwrap(dc.date)
                    occurrence = .instant(instant)
                }

                let saved = try store.saveCapture(
                    rawText: "合成记录 #\(i + 1)：\(day.isoString) 日常记录与复盘",
                    requestId: "pa31-perf-cap-\(i)",
                    occurrence: occurrence
                )

                // Every 10th record inside the target week gets confirmed local results & some get metadata/matters
                let inWeek = targetWeek.contains(day)
                let isHidden = inWeek && (i % 40 == 0)
                if isHidden {
                    _ = try store.setEntryReviewMetadata(
                        entryId: saved.entry.id,
                        visibility: .privateOnly,
                        curation: .hidden
                    )
                } else if inWeek && (i % 15 == 0) {
                    _ = try store.setEntryReviewMetadata(
                        entryId: saved.entry.id,
                        visibility: .shareable,
                        curation: .featured
                    )
                }

                if inWeek && !isHidden {
                    expectedWeekDays.insert(day)
                }

                if i % 4 == 0 {
                    let cents = 2500 + (i % 10) * 500
                    var drafts: [LocalResultDraft] = [
                        LocalResultDraft(kind: .expenseCandidate(amountCents: cents))
                    ]
                    let includeCoffee = (i % 8 == 0)
                    let includePromise = inWeek && (i % 20 == 0)
                    if includeCoffee {
                        drafts.append(LocalResultDraft(kind: .coffee(cups: 1)))
                    }
                    if includePromise {
                        drafts.append(LocalResultDraft(kind: .promise(text: "完成复盘事项 #\(i)")))
                    }
                    let added = try store.addLocalResults(
                        entryId: saved.entry.id,
                        drafts: drafts,
                        requestId: "pa31-perf-add-\(i)"
                    )
                    let confirmed = try store.confirmLocalResults(
                        entryId: saved.entry.id,
                        items: added.results.map(LocalResultGuard.init),
                        requestId: "pa31-perf-cfm-\(i)"
                    )
                    if inWeek && !isHidden {
                        expectedWeekSpendCents += cents
                        if includeCoffee {
                            expectedWeekCoffeeCups += 1
                        }
                    }
                    if includePromise,
                       let promiseRes = confirmed.confirmedResults.first(where: { $0.category == .promise }) {
                        let promoted = try store.promotePromise(localResultId: promiseRes.id)
                        _ = try store.completeMatter(MatterGuard(promoted.matter), note: "已完成")
                        if inWeek && !isHidden {
                            expectedWeekCompletedCommitments += 1
                        }
                    }
                }
            }

            // Add 3 quick coffee logs inside the target week
            for q in 0..<3 {
                _ = try store.recordQuickCoffee(requestId: "pa31-perf-qc-\(q)", caffeineMg: 90)
                expectedWeekCoffeeCups += 1
                expectedWeekDays.insert(EventCalendarDay(year: 2026, month: 12, day: 26))
            }

            XCTAssertEqual(try store.fetchEntries().count, totalRecords)
        }

        // Mount real UIWindow + UIHostingController for ReviewScreen and measure
        // weekly review generation + first-screen rendered display.
        let window: UIWindow
        if let activeScene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive })
            ?? UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
            window = UIWindow(windowScene: activeScene)
        } else {
            window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        }
        let placeholderVC = UIViewController()
        placeholderVC.view.backgroundColor = .systemBackground
        window.rootViewController = placeholderVC
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
            CATransaction.flush()
        }
        window.layoutIfNeeded()
        CATransaction.flush()
        let windowSizeText = "\(Int(window.bounds.width))x\(Int(window.bounds.height))"

        let rendererFormat = UIGraphicsImageRendererFormat()
        rendererFormat.scale = 1.0
        let renderer = UIGraphicsImageRenderer(bounds: window.bounds, format: rendererFormat)
        let continuousClock = ContinuousClock()
        let deniedLibrary = StageReviewPerfDeniedPhotoLibrary()

        var warmupMs: [Double] = []
        var measuredMs: [Double] = []
        var failureCount = 0
        var renderedVisibleCount = 0

        for runIndex in 1...(warmupCount + measuredCount) {
            // Reset to blank placeholder so every run measures real cold weekly-review query + UI render
            window.rootViewController = placeholderVC
            window.layoutIfNeeded()
            CATransaction.flush()
            let beforeImage = renderer.image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            let beforeDigest = renderedImageFingerprint(
                image: beforeImage,
                window: window,
                hostingController: placeholderVC
            ).digest

            let start = continuousClock.now
            let stageVM = StageReviewViewModel(
                storeFactory: { try SQLiteTimelineStore(storageURL: storeURL, clock: clock) },
                clock: clock
            )
            let loaded = stageVM.reload()
            let photoVM = PhotoReviewViewModel(
                storeFactory: { try SQLiteTimelineStore(storageURL: storeURL, clock: clock) },
                photoLibrary: deniedLibrary,
                clock: clock
            )
            let screen = ReviewScreen(viewModel: photoVM, stageReviewViewModel: stageVM)
            let hostingController = UIHostingController(rootView: screen)
            window.rootViewController = hostingController
            window.makeKeyAndVisible()
            hostingController.view.setNeedsLayout()
            window.layoutIfNeeded()
            CATransaction.flush()
            let afterImage = renderer.image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            let elapsed = start.duration(to: continuousClock.now)
            let ms = durationMilliseconds(elapsed)

            let fingerprint = renderedImageFingerprint(
                image: afterImage,
                window: window,
                hostingController: hostingController
            )
            let summaryOK: Bool = {
                guard loaded, let s = stageVM.summary else { return false }
                return s.metric(for: .spendCandidateTotal).valueCents == expectedWeekSpendCents
                    && s.metric(for: .coffeeCups).countValue == expectedWeekCoffeeCups
                    && s.metric(for: .completedCommitments).countValue == expectedWeekCompletedCommitments
                    && s.metric(for: .recordedDays).countValue == expectedWeekDays.count
            }()
            let renderedOK = fingerprint.ok && fingerprint.digest != nil && fingerprint.digest != beforeDigest

            if summaryOK && renderedOK {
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

        let sorted = measuredMs.sorted()
        let p95Ms = sorted[28]
        let minMs = sorted.first ?? -1
        let medianMs = (sorted[14] + sorted[15]) / 2.0
        let maxMs = sorted.last ?? -1
        let warmupList = warmupMs.map { String(format: "%.3f", $0) }.joined(separator: ", ")
        let rawList = measuredMs.map { String(format: "%.3f", $0) }.joined(separator: ", ")
        let sortedList = sorted.map { String(format: "%.3f", $0) }.joined(separator: ", ")

        print("""
        PA31_PERF_REPORT_BEGIN
        build_config=Release
        mounted_ui=ReviewScreen(UIWindow+UIHostingController)
        window_size=\(windowSizeText)
        seeded_records=\(totalRecords)
        target_week=2026-12-21..2026-12-27
        expected_week_spend_cents=\(expectedWeekSpendCents)
        expected_week_coffee_cups=\(expectedWeekCoffeeCups)
        expected_week_completed_commitments=\(expectedWeekCompletedCommitments)
        expected_week_recorded_days=\(expectedWeekDays.count)
        warmup_count=\(warmupCount)
        measured_count=\(measuredCount)
        failures=\(failureCount)
        rendered_ui_visible_runs=\(renderedVisibleCount)/\(warmupCount + measuredCount)
        min_ms=\(String(format: "%.3f", minMs))
        median_ms=\(String(format: "%.3f", medianMs))
        p95_rank29_ms=\(String(format: "%.3f", p95Ms))
        max_ms=\(String(format: "%.3f", maxMs))
        warmup_ms=[\(warmupList)]
        raw_samples_ms=[\(rawList)]
        sorted_samples_ms=[\(sortedList)]
        PA31_PERF_REPORT_END
        """)

        XCTAssertEqual(failureCount, 0, "Zero weekly-review first-screen runs may fail during benchmark")
        XCTAssertEqual(renderedVisibleCount, warmupCount + measuredCount)
        XCTAssertLessThanOrEqual(p95Ms, 500.0, "PA-31 AC5 P95 weekly review first screen must be <= 500 ms (actual: \(p95Ms) ms)")
        #endif
    }
}
