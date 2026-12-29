import XCTest
import SwiftUI
import UIKit
import QuartzCore
import CryptoKit
import PersonalCore
@testable import Personal

private struct PreferencePerfFixedClock: TimelineClock {
    let date: Date
    let timeZone: TimeZone

    func now() -> Date { date }
    func currentTimeZone() -> TimeZone { timeZone }
}

final class PreferenceMemoryPerfTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("personal-pa20-perf-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    // AC5: Release configuration, 1,000 synthetic preferences across multiple scopes/expiries/states,
    // real mounted PreferenceMemoryScreen UI (UIWindow + UIHostingController, 390x844),
    // measure filtering/assembling scoped context to visible UI update,
    // 5 warmups + 30 measured runs, sorted 29th = P95 <= 150 ms, 0 failures, 35/35 visible frame renders,
    // no timeout dropping.
    @MainActor
    func testAC5_PA20_ReleaseScopedFilterToVisibleUIP95With1000SyntheticPreferences() throws {
        #if DEBUG
        XCTFail("PA-20 AC5 benchmark must run in Release configuration")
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
        let clock = PreferencePerfFixedClock(date: try XCTUnwrap(comps.date), timeZone: tz)
        let localToday = EventCalendarDay(year: 2026, month: 12, day: 26)

        let totalPreferences = 1_000
        let warmupCount = 5
        let measuredCount = 30
        let timeoutMs = 1_000.0
        let storeURL = tempDir.appendingPathComponent("personal-pa20-perf-1000.sqlite")

        // Seed 1,000 synthetic preferences via public SQLiteTimelineStore APIs across all 5 scopes:
        // - 200 per scope (travel, dining, work, spend, general)
        // - Within each scope:
        //   - 120 approved & active (no expiry or future expiry 2027-06-30)
        //   - 40 approved & expired (expiresOnDay = 2026-12-20 < 2026-12-26)
        //   - 40 pending (unconfirmed -> MUST NOT enter scope index!)
        let expectedActivePerScope = 120
        do {
            let seedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
            let scopes = PreferenceScope.allCases
            let expiredDay = EventCalendarDay(year: 2026, month: 12, day: 20)
            let futureDay = EventCalendarDay(year: 2027, month: 6, day: 30)

            for index in 0..<totalPreferences {
                let scope = scopes[index % scopes.count]
                let bucket = (index / scopes.count) % 200
                let isPending = bucket >= 160
                let isExpired = bucket >= 120 && bucket < 160
                let expDay: EventCalendarDay? = isExpired ? expiredDay : (bucket % 2 == 0 ? futureDay : nil)

                let proposed = try seedStore.proposePreferenceCandidate(
                    valueText: "\(scope.displayTitle)合成偏好 #\(index)",
                    suggestedScope: scope,
                    sourceOrigin: .manual,
                    sourceEntryId: nil,
                    sourceQuote: nil,
                    expiresOnDay: expDay,
                    requestId: String(format: "pa20-perf-%04d", index)
                )
                if !isPending, case .created(let pref) = proposed {
                    _ = try seedStore.approvePreference(
                        id: pref.id,
                        expectedRevision: pref.revision,
                        scope: scope,
                        valueText: pref.valueText,
                        expiresOnDay: expDay
                    )
                }
            }
            XCTAssertEqual(try seedStore.countAllPreferences(), totalPreferences)
            XCTAssertEqual(try seedStore.fetchActivePreferences(scope: .travel, on: localToday).count, expectedActivePerScope)
            XCTAssertEqual(try seedStore.fetchActivePreferences(scope: .dining, on: localToday).count, expectedActivePerScope)
        }

        var warmupMs: [Double] = []
        var measuredMs: [Double] = []
        var failureCount = 0
        var renderedVisibleCount = 0
        var pixelDiffCount = 0
        var failureNotes: [String] = []
        var windowSizeText = "390x844"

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
            window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
            window.makeKeyAndVisible()
            defer {
                window.isHidden = true
                window.rootViewController = nil
                CATransaction.flush()
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
            }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
            windowSizeText = "\(Int(window.bounds.width))x\(Int(window.bounds.height))"

            let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
            let vm = PreferenceMemoryViewModel(
                store: store,
                channel: UnavailablePreferenceSuggestionChannel(),
                clock: clock
            )
            XCTAssertTrue(vm.reload())

            let hostingVC = UIHostingController(
                rootView: NavigationStack {
                    PreferenceMemoryScreen(viewModel: vm)
                }
            )
            window.rootViewController = hostingVC
            hostingVC.view.setNeedsLayout()
            window.layoutIfNeeded()
            CATransaction.flush()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))

            let continuousClock = ContinuousClock()
            let rendererFormat = UIGraphicsImageRendererFormat()
            rendererFormat.scale = 1.0
            let renderer = UIGraphicsImageRenderer(bounds: window.bounds, format: rendererFormat)
            // Start with .dining because initial selectedScope is .travel, ensuring every single
            // iteration switches to a distinct scope and changes visible rendered pixels.
            let alternatingScopes: [PreferenceScope] = [.dining, .work, .spend, .general, .travel]

            for index in 0..<(warmupCount + measuredCount) {
                let targetScope = alternatingScopes[index % alternatingScopes.count]
                let ms = autoreleasepool { () -> Double in
                    let preImage = renderer.image { _ in
                        window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
                    }
                    let preRender = renderedImageFingerprint(
                        image: preImage,
                        window: window,
                        hostingController: hostingVC
                    )

                    let start = continuousClock.now
                    let request = vm.refreshScopedPreviewOnly(scope: targetScope)
                    hostingVC.view.setNeedsLayout()
                    window.layoutIfNeeded()
                    CATransaction.flush()
                    RunLoop.main.run(until: Date())
                    let postImage = renderer.image { _ in
                        window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
                    }
                    let elapsed = start.duration(to: continuousClock.now)
                    let elapsedMs = durationMilliseconds(elapsed)

                    let postRender = renderedImageFingerprint(
                        image: postImage,
                        window: window,
                        hostingController: hostingVC
                    )
                    let pixelsChanged = preRender.ok
                        && postRender.ok
                        && preRender.digest != nil
                        && postRender.digest != nil
                        && postRender.digest != preRender.digest
                    let stateOK = request?.scope == targetScope
                        && request?.appliedPreferences.count == expectedActivePerScope
                        && request?.excludedPreferenceCount == (totalPreferences - expectedActivePerScope)
                        && request?.appliedPreferences.allSatisfy({ $0.scope == targetScope }) == true

                    if stateOK && pixelsChanged && elapsedMs <= timeoutMs {
                        renderedVisibleCount += 1
                        pixelDiffCount += 1
                    } else {
                        failureCount += 1
                        if failureNotes.count < 5 {
                            failureNotes.append(
                                "iter=\(index) scope=\(targetScope.rawValue) stateOK=\(stateOK) preOK=\(preRender.ok) postOK=\(postRender.ok) pixelDiff=\(pixelsChanged) ms=\(String(format: "%.3f", elapsedMs))"
                            )
                        }
                    }
                    return elapsedMs
                }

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
        PA20_PERF_REPORT_BEGIN
        build_config=Release
        mounted_ui=PreferenceMemoryScreen+NavigationStack(UIWindow+UIHostingController)
        window_size=\(windowSizeText)
        seed_preferences=\(totalPreferences)
        active_per_scope=\(expectedActivePerScope)
        excluded_per_scope=\(totalPreferences - expectedActivePerScope)
        warmup_count=\(warmupCount)
        measured_count=\(measuredCount)
        timeout_ms=\(Int(timeoutMs))
        rendered_ui_visible_runs=\(renderedVisibleCount)/\(warmupCount + measuredCount)
        visible_pixel_diff_runs=\(pixelDiffCount)/\(warmupCount + measuredCount)
        failures=\(failureCount)
        failure_notes=\(failureNoteList)
        min_ms=\(String(format: "%.3f", minMs))
        median_ms=\(String(format: "%.3f", medianMs))
        p95_rank29_ms=\(String(format: "%.3f", p95Ms))
        max_ms=\(String(format: "%.3f", maxMs))
        warmup_ms=[\(warmupList)]
        raw_samples_ms=[\(rawList)]
        sorted_samples_ms=[\(sortedList)]
        PA20_PERF_REPORT_END
        """)

        XCTAssertEqual(renderedVisibleCount, warmupCount + measuredCount, "PreferenceMemoryScreen must render visibly in every run")
        XCTAssertEqual(pixelDiffCount, warmupCount + measuredCount, "Every scope switch must visibly change rendered pixels (postDigest != preDigest)")
        XCTAssertEqual(failureCount, 0, "Zero benchmark runs may fail or time out")
        XCTAssertLessThanOrEqual(p95Ms, 150.0, "P95 scoped filtering over 1,000 preferences must be <= 150 ms (actual: \(p95Ms) ms)")
        #endif
    }
}
