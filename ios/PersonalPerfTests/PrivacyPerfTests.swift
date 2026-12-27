import XCTest
import SwiftUI
import UIKit
import QuartzCore
import CryptoKit
import PersonalCore
@testable import Personal

private struct PrivacyPerfFixedClock: TimelineClock {
    let date: Date
    let timeZone: TimeZone

    func now() -> Date { date }
    func currentTimeZone() -> TimeZone { timeZone }
}

final class PrivacyPerfTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("personal-pa21-perf-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    // AC5: Release configuration, 1,000 synthetic attachment-free own records in isolated SQLite,
    // real mounted PrivacyScreen+NavigationStack in UIWindow + UIHostingController,
    // 5 warmup + 30 measured runs, rank-29 P95 exporting 1,000 records to disk & displaying
    // export receipt <= 2,000 ms, failures = 0, timeouts retained.
    @MainActor
    func testAC5_PA21_ReleaseExport1000OwnRecordsP95Under2Seconds() throws {
        #if DEBUG
        XCTFail("PA-21 AC5 benchmark must run in Release configuration")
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
        let clock = PrivacyPerfFixedClock(date: fixedDate, timeZone: tz)

        let totalRecords = 1_000
        let warmupCount = 5
        let measuredCount = 30
        let budgetMs = 2_000.0
        let storeURL = tempDir.appendingPathComponent("personal-pa21-perf-1000.sqlite")

        do {
            let seedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
            for i in 0..<totalRecords {
                let occurrenceDate = fixedDate.addingTimeInterval(Double(-i * 60))
                let saved = try seedStore.saveCapture(
                    rawText: "合成个人记录 #\(i + 1)：午饭支付 \(100 + (i % 200)) 元，喝一杯冰美式，记录备忘",
                    requestId: "pa21-perf-entry-\(i)",
                    occurrence: .instant(occurrenceDate)
                )
                if i % 4 == 0 {
                    let added = try seedStore.addLocalResults(
                        entryId: saved.entry.id,
                        drafts: [
                            LocalResultDraft(kind: .expenseCandidate(amountCents: (100 + (i % 200)) * 100)),
                            LocalResultDraft(kind: .coffee(cups: 1))
                        ],
                        requestId: "pa21-perf-res-\(i)"
                    )
                    _ = try seedStore.confirmLocalResults(
                        entryId: saved.entry.id,
                        items: added.results.map { LocalResultGuard(id: $0.id, expectedRevision: $0.revision) },
                        requestId: "pa21-perf-confirm-\(i)"
                    )
                }
            }
            XCTAssertEqual(try seedStore.fetchEntries().count, totalRecords)
        }

        var warmupMs: [Double] = []
        var measuredMs: [Double] = []
        var failureCount = 0
        var renderedVisibleCount = 0
        var failureNotes: [String] = []
        var lastExportBytes = 0
        var windowSizeText = "0x0"

        do {
            let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
            let vm = PrivacyViewModel(store: store, clock: clock)
            XCTAssertTrue(vm.loadInventory())
            let screen = PrivacyScreen(viewModel: vm)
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
                    let destURL = tempDir.appendingPathComponent("export-run-\(index).json")
                    try? FileManager.default.removeItem(at: destURL)

                    let start = continuousClock.now
                    let receipt = screen.performExportToURL(destURL)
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
                    let fileExists = FileManager.default.fileExists(atPath: destURL.path)
                    let fileBytes = (try? Data(contentsOf: destURL).count) ?? 0
                    lastExportBytes = fileBytes
                    let stateOK = receipt != nil
                        && receipt?.ownEntryCount == totalRecords
                        && receipt?.byteCount == fileBytes
                        && fileExists
                        && fileBytes > 0
                        && vm.lastExportReceipt?.destinationFileName == destURL.lastPathComponent
                        && vm.exportErrorMessage == nil
                    let renderedOK = postRender.ok && postRender.digest != nil

                    try? FileManager.default.removeItem(at: destURL)

                    if stateOK && renderedOK && ms <= budgetMs {
                        renderedVisibleCount += 1
                    } else {
                        failureCount += 1
                        if failureNotes.count < 5 {
                            failureNotes.append("iter=\(index) stateOK=\(stateOK) renderedOK=\(renderedOK) ms=\(String(format: "%.3f", ms))")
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
        PA21_PERF_REPORT_BEGIN
        build_config=Release
        mounted_ui=PrivacyScreen+NavigationStack(UIWindow+UIHostingController)
        window_size=\(windowSizeText)
        seed_own_entries=\(totalRecords)
        export_json_bytes=\(lastExportBytes)
        warmup_count=\(warmupCount)
        measured_count=\(measuredCount)
        budget_ms=\(Int(budgetMs))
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
        PA21_PERF_REPORT_END
        """)

        XCTAssertEqual(renderedVisibleCount, warmupCount + measuredCount, "Privacy export UI must render visibly in every run")
        XCTAssertEqual(failureCount, 0, "Zero benchmark runs may fail or exceed budget")
        XCTAssertLessThanOrEqual(p95Ms, budgetMs, "P95 exporting 1,000 attachment-free own records must be <= 2,000 ms (actual: \(p95Ms) ms)")
        #endif
    }
}
