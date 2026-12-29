import XCTest
import SwiftUI
import UIKit
import QuartzCore
import CryptoKit
import PersonalCore
@testable import Personal

private struct SpendAskPerfFixedClock: TimelineClock {
    let date: Date
    let timeZone: TimeZone

    func now() -> Date { date }
    func currentTimeZone() -> TimeZone { timeZone }
}

final class SpendAskPerfTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("personal-pa15-perf-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    // AC5: Release configuration, 5,000 synthetic local-timezone spend rows in isolated SQLite,
    // real mounted Ask card UI (UIWindow + UIHostingController, 390x844),
    // measure from intent return to rendered Ask card frame, 5 warmups + 30 measured runs,
    // sorted 29th = P95 <= 400 ms, 0 failures, 35/35 visible frame renders, no timeout dropping.
    @MainActor
    func testAC5_PA15_ReleaseIntentToRenderedAskCardP95With5000SyntheticSpendRows() throws {
        #if DEBUG
        XCTFail("PA-15 AC5 benchmark must run in Release configuration")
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
        let clock = SpendAskPerfFixedClock(date: try XCTUnwrap(comps.date), timeZone: tz)

        let totalRows = 5_000
        let warmupCount = 5
        let measuredCount = 30
        let timeoutMs = 2_000.0
        let storeURL = tempDir.appendingPathComponent("personal-pa15-perf-5000.sqlite")

        // Seed 5,000 synthetic CNY spend rows across 10 days (2026-12-17..2026-12-26).
        // Anchor = Saturday 2026-12-26 -> thisWeek = [2026-12-21, 2026-12-28) -> 6 days = 3,000 rows in week!
        let expectedWeekCount: Int
        let expectedWeekCents: Int
        do {
            let categories = ["餐饮", "交通", "购物", "日用"]
            let observedAt = "2026-12-26T04:34:00Z"
            let sourceInstance = "spaces-mcp/0.8.0/kapi-pa15-perf"
            let spaceId = "finance-pa15-perf"

            var entriesJSON: [PackageValue] = []
            entriesJSON.reserveCapacity(totalRows)
            var fpEntryValues: [PackageValue] = []
            fpEntryValues.reserveCapacity(totalRows)
            var weekCount = 0
            var weekCents = 0

            for index in 0..<totalRows {
                let id = String(format: "ask-exp-%05d", index)
                let category = categories[index % categories.count]
                let dayNumber = 17 + (index % 10)
                let day = String(format: "2026-12-%02d", dayNumber)
                let amountYuan = 10 + (index % 90)
                if dayNumber >= 21 {
                    weekCount += 1
                    weekCents += amountYuan * 100
                }
                let values: [String: PackageValue] = [
                    "amount": .int(Int64(amountYuan)),
                    "category": .string(category),
                    "currency": .string("CNY"),
                    "date": .string(day),
                    "evidence_ref": .string("kapi:pa15-perf#\(index)")
                ]
                let fp = spaceSHA256Hex("pa15perf|\(id)|\(amountYuan)")
                let title = "\(category)合成样本 #\(index)"
                entriesJSON.append(.object([
                    "id": .string(id),
                    "space_id": .string(spaceId),
                    "category_key": .string("expense"),
                    "title": .string(title),
                    "status": .string("已核"),
                    "phase": .string("done"),
                    "values": .object(values),
                    "created": .string(observedAt),
                    "updated": .string(observedAt),
                    "fingerprint": .string(fp),
                    "observed_at": .string(observedAt)
                ]))
                fpEntryValues.append(.object([
                    "category_key": .string("expense"),
                    "created": .string(observedAt),
                    "fingerprint": .string(fp),
                    "id": .string(id),
                    "phase": .string("done"),
                    "space_id": .string(spaceId),
                    "status": .string("已核"),
                    "title": .string(title),
                    "updated": .string(observedAt),
                    "values": .object(values)
                ]))
            }
            expectedWeekCount = weekCount
            expectedWeekCents = weekCents

            let fpPayload = PackageValue.object([
                "entry_count": .int(Int64(totalRows)),
                "entries": .array(fpEntryValues),
                "observed_at": .string(observedAt),
                "source_instance": .string(sourceInstance),
                "space_id": .string(spaceId)
            ])
            let contentFP = spaceSHA256Hex(fpPayload.canonicalJSONString())

            let root = PackageValue.object([
                "package_version": .int(1),
                "kind": .string(SpacePackage.expectedKind),
                "source_instance": .string(sourceInstance),
                "space": .object(["id": .string(spaceId), "name": .string("支付与财富提问性能合成")]),
                "observed_at": .string(observedAt),
                "scope": .object([
                    "complete": .bool(true),
                    "categories": .array([
                        .object([
                            "space_id": .string(spaceId),
                            "category_key": .string("expense"),
                            "category_name": .string("消费明细"),
                            "kind": .string("business"),
                            "fields": .array([
                                .string("amount"),
                                .string("category"),
                                .string("currency"),
                                .string("date"),
                                .string("evidence_ref")
                            ])
                        ])
                    ])
                ]),
                "entry_count": .int(Int64(totalRows)),
                "content_fingerprint": .string(contentFP),
                "entries": .array(entriesJSON)
            ])

            let data = Data(root.canonicalJSONString().utf8)
            let pkg = try SpacePackageValidator.parse(data)
            let seedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
            _ = try seedStore.applyPackage(pkg)
        }

        var warmupMs: [Double] = []
        var measuredMs: [Double] = []
        var failureCount = 0
        var renderedVisibleCount = 0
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

            let continuousClock = ContinuousClock()
            let rendererFormat = UIGraphicsImageRendererFormat()
            rendererFormat.scale = 1.0
            let renderer = UIGraphicsImageRenderer(bounds: window.bounds, format: rendererFormat)

            func runIteration(_ index: Int) -> Double {
                let iterStoreURL = tempDir.appendingPathComponent("iter-\(index).sqlite")
                defer {
                    for suffix in ["", "-wal", "-shm"] {
                        try? FileManager.default.removeItem(atPath: iterStoreURL.path + suffix)
                    }
                }
                return autoreleasepool {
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

                    do {
                        try FileManager.default.copyItem(at: storeURL, to: iterStoreURL)
                        for suffix in ["-wal", "-shm"] {
                            let src = URL(fileURLWithPath: storeURL.path + suffix)
                            let dst = URL(fileURLWithPath: iterStoreURL.path + suffix)
                            if FileManager.default.fileExists(atPath: src.path) {
                                try FileManager.default.copyItem(at: src, to: dst)
                            }
                        }
                    } catch {
                        failureCount += 1
                        if failureNotes.count < 5 { failureNotes.append("iter=\(index) copyError=\(error)") }
                        return timeoutMs
                    }

                    // Pre-open store & mount empty Ask workspace before measuring intent-return -> Ask card render.
                    do {
                        let freshStore = try SQLiteTimelineStore(storageURL: iterStoreURL, clock: clock)
                        let vm = SpendAskViewModel(
                            store: freshStore,
                            channel: UnavailableSpendAskIntentChannel(),
                            clock: clock
                        )
                        let hostingVC = UIHostingController(
                            rootView: NavigationStack {
                                ScrollView {
                                    SpendAskWorkspaceSection(viewModel: vm)
                                        .padding(.horizontal, 16)
                                        .padding(.vertical, 12)
                                }
                            }
                        )
                        window.rootViewController = hostingVC
                        hostingVC.view.setNeedsLayout()
                        window.layoutIfNeeded()
                        CATransaction.flush()
                        RunLoop.main.run(until: Date())

                        // Measured interval: intent returned (`.thisWeek`) -> evaluate 5,000 rows -> persist -> rendered Ask card frame!
                        let start = continuousClock.now
                        let record = vm.runManualWindow(
                            kind: .thisWeek,
                            questionOverride: "本周花了多少",
                            requestId: "perf-ask-\(index)",
                            channelVersion: "perf-intent-v1"
                        )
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
                        let cny = record?.summary(forCurrency: "CNY")
                        let stateOK = record?.status == .answered
                            && record?.areAllCurrencyTotalsConsistentWithCitations == true
                            && cny?.citedRowCount == expectedWeekCount
                            && cny?.effectiveTotalCents == expectedWeekCents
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
                        failureCount += 1
                        if failureNotes.count < 5 { failureNotes.append("iter=\(index) error=\(error)") }
                        window.rootViewController = nil
                        return timeoutMs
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
        PA15_PERF_REPORT_BEGIN
        build_config=Release
        mounted_ui=SpendAskWorkspaceSection+NavigationStack(UIWindow+UIHostingController)
        window_size=\(windowSizeText)
        seed_expenses=\(totalRows)
        window_kind=this_week
        cited_rows=\(expectedWeekCount)
        effective_cents=\(expectedWeekCents)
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
        PA15_PERF_REPORT_END
        """)

        XCTAssertEqual(renderedVisibleCount, warmupCount + measuredCount, "Ask card UI must render visibly in every run")
        XCTAssertEqual(failureCount, 0, "Zero benchmark runs may fail or time out")
        XCTAssertLessThanOrEqual(p95Ms, 400.0, "P95 intent-return to rendered Ask card over 5,000 expenses must be <= 400 ms (actual: \(p95Ms) ms)")
        #endif
    }
}
