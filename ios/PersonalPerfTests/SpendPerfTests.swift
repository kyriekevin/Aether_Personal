import XCTest
import SwiftUI
import UIKit
import QuartzCore
import CryptoKit
import PersonalCore
@testable import Personal

private struct SpendPerfFixedClock: TimelineClock {
    let date: Date
    let timeZone: TimeZone

    func now() -> Date { date }
    func currentTimeZone() -> TimeZone { timeZone }
}

final class SpendPerfTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("personal-pa10-perf-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    // AC6: Release configuration, 5,000 local same-currency synthetic expense rows in isolated SQLite,
    // real mounted SpendScreen in UIWindow + UIHostingController, 5 warmup + 30 measured runs,
    // rank-29 P95 filtering & displaying summary <= 400 ms, failures = 0, timeouts retained.
    @MainActor
    func testAC6_PA10_ReleaseFilterAndSummarizeP95With5000SyntheticExpenses() throws {
        #if DEBUG
        XCTFail("PA-10 AC6 benchmark must run in Release configuration")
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
        let clock = SpendPerfFixedClock(date: try XCTUnwrap(comps.date), timeZone: tz)

        let totalRows = 5_000
        let warmupCount = 5
        let measuredCount = 30
        let timeoutMs = 2_000.0
        let storeURL = tempDir.appendingPathComponent("personal-pa10-perf-5000.sqlite")

        // Seed 5,000 synthetic CNY expense rows via real SpacePackageValidator + SQLiteTimelineStore.applyPackage.
        let expectedDiningCount = 1_250
        let expectedDiningCents: Int
        do {
            let categories = ["餐饮", "交通", "购物", "日用"]
            let observedAt = "2026-12-26T04:34:00Z"
            let sourceInstance = "spaces-mcp/0.8.0/kapi-perf"
            let spaceId = "finance-perf"

            var entriesJSON: [PackageValue] = []
            entriesJSON.reserveCapacity(totalRows)
            var fpEntryValues: [PackageValue] = []
            fpEntryValues.reserveCapacity(totalRows)
            var diningSum = 0

            for index in 0..<totalRows {
                let id = String(format: "exp-%05d", index)
                let category = categories[index % categories.count]
                let dayOffset = index % 10
                let day = String(format: "2026-12-%02d", 17 + dayOffset)
                let amountYuan = 15 + (index % 85)
                if category == "餐饮" {
                    diningSum += amountYuan * 100
                }
                let values: [String: PackageValue] = [
                    "amount": .int(Int64(amountYuan)),
                    "category": .string(category),
                    "currency": .string("CNY"),
                    "date": .string(day),
                    "evidence_ref": .string("kapi:perf#\(index)")
                ]
                let fp = spaceSHA256Hex("perf|\(id)|\(amountYuan)")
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
            expectedDiningCents = diningSum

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
                "space": .object(["id": .string(spaceId), "name": .string("支付与财富性能合成")]),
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
                        let freshStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
                        let vm = SpendViewModel(store: freshStore)
                        let screen = SpendScreen(viewModel: vm)
                        let hostingVC = UIHostingController(rootView: NavigationStack { screen })
                        window.rootViewController = hostingVC
                        let snapshot = screen.performFilterAndSummarize(
                            currency: "CNY",
                            category: "餐饮",
                            status: .includedActual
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
                        let cny = snapshot.summary(forCurrency: "CNY")
                        let stateOK = snapshot.totalSourceExpenseCount == totalRows
                            && cny?.includedRowCount == expectedDiningCount
                            && cny?.effectiveActualCents == expectedDiningCents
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
        PA10_PERF_REPORT_BEGIN
        build_config=Release
        mounted_ui=SpendScreen+NavigationStack(UIWindow+UIHostingController)
        window_size=\(windowSizeText)
        seed_expenses=\(totalRows)
        filtered_category=餐饮
        filtered_rows=\(expectedDiningCount)
        filtered_cents=\(expectedDiningCents)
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
        PA10_PERF_REPORT_END
        """)

        XCTAssertEqual(renderedVisibleCount, warmupCount + measuredCount, "SpendScreen UI must render visibly in every run")
        XCTAssertEqual(failureCount, 0, "Zero benchmark runs may fail or time out")
        XCTAssertLessThanOrEqual(p95Ms, 400.0, "P95 filter & display summary over 5,000 expenses must be <= 400 ms (actual: \(p95Ms) ms)")
        #endif
    }
}
