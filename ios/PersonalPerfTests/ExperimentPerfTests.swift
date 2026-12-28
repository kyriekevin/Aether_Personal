import XCTest
import SwiftUI
import UIKit
import QuartzCore
import CryptoKit
import PersonalCore
@testable import Personal

private struct ExperimentPerfFixedClock: TimelineClock {
    let date: Date
    let timeZone: TimeZone

    func now() -> Date { date }
    func currentTimeZone() -> TimeZone { timeZone }
}

final class ExperimentPerfTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("personal-pa17-perf-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    // AC5: Release configuration, 365 synthetic days (coffee + explicit no-coffee + exclusions + next-day sleep)
    // in isolated SQLite, real mounted ExperimentScreen in UIWindow + UIHostingController (390x844),
    // 5 warmup + 30 measured runs, sorted rank-29 P95 <= 400 ms, failures = 0, timeouts retained.
    @MainActor
    func testAC5_PA17_Release365DaysComparisonP95() throws {
        #if DEBUG
        XCTFail("PA-17 AC5 benchmark must run in Release configuration")
        #else
        let tz = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz

        func makeDate(_ day: EventCalendarDay, hour: Int, minute: Int) throws -> Date {
            var comps = DateComponents()
            comps.calendar = cal
            comps.timeZone = tz
            comps.year = day.year
            comps.month = day.month
            comps.day = day.day
            comps.hour = hour
            comps.minute = minute
            return try XCTUnwrap(comps.date)
        }

        let totalDays = 365
        let warmupCount = 5
        let measuredCount = 30
        let timeoutMs = 2_000.0
        let storeURL = tempDir.appendingPathComponent("personal-pa17-perf-365.sqlite")
        let baseDay = EventCalendarDay(year: 2025, month: 12, day: 26)
        let evalDate = try makeDate(EventCalendarDay(year: 2026, month: 12, day: 27), hour: 12, minute: 34)
        let evalClock = ExperimentPerfFixedClock(date: evalDate, timeZone: tz)

        // Seed 365 synthetic days:
        // - ~120 late coffee days (mix of imported diet + linked local quick coffee) with wake-up sleep 6/7/8h
        // - ~120 explicit no-coffee days (mix of local caffeine-free + imported no_coffee) with wake-up sleep 7/8/9h
        // - ~60 early coffee days (10:30) -> excluded as earlyCoffeeOnly
        // - ~65 exclusion/unknown days (cancelled, estimated, missing time, unknown TZ, missing next-day sleep, unknown diet)
        var expectedLateCount = 0
        var expectedNoCoffeeCount = 0

        do {
            let observedAt = "2026-12-27T04:34:00Z"
            let sourceInstance = "spaces-mcp/0.8.0/health-perf-365"
            let spaceId = "health-perf-365"

            var entriesJSON: [PackageValue] = []
            entriesJSON.reserveCapacity(totalDays * 2)
            var fpEntries: [PackageValue] = []
            fpEntries.reserveCapacity(totalDays * 2)

            let seedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: evalClock)

            func appendPackageEntry(
                id: String,
                categoryKey: String,
                title: String,
                status: String,
                phase: String,
                values: [String: PackageValue]
            ) {
                let fp = spaceSHA256Hex("perf365|\(id)|\(categoryKey)")
                entriesJSON.append(.object([
                    "id": .string(id),
                    "space_id": .string(spaceId),
                    "category_key": .string(categoryKey),
                    "title": .string(title),
                    "status": .string(status),
                    "phase": .string(phase),
                    "values": .object(values),
                    "created": .string(observedAt),
                    "updated": .string(observedAt),
                    "fingerprint": .string(fp),
                    "observed_at": .string(observedAt)
                ]))
                fpEntries.append(.object([
                    "category_key": .string(categoryKey),
                    "created": .string(observedAt),
                    "fingerprint": .string(fp),
                    "id": .string(id),
                    "phase": .string(phase),
                    "space_id": .string(spaceId),
                    "status": .string(status),
                    "title": .string(title),
                    "updated": .string(observedAt),
                    "values": .object(values)
                ]))
            }

            for idx in 0..<totalDays {
                let day = baseDay.addingDays(idx)
                let wakeDay = day.addingDays(1)
                let bucket = idx % 10

                switch bucket {
                case 0, 1, 2:
                    // Valid late coffee day
                    let sleepHours = 6 + (idx % 3) // 6, 7, 8
                    if bucket == 0 {
                        // Local quick coffee + linked imported diet (deduplicated)
                        let dayStore = try SQLiteTimelineStore(
                            storageURL: storeURL,
                            clock: ExperimentPerfFixedClock(date: try makeDate(day, hour: 15, minute: 15), timeZone: tz)
                        )
                        let log = try dayStore.recordQuickCoffee(requestId: "perf-qc-\(idx)", caffeineMg: 120).log
                        appendPackageEntry(
                            id: String(format: "d-%04d", idx),
                            categoryKey: "meal_drink",
                            title: "晚间美式 #\(idx)",
                            status: "已确认",
                            phase: "done",
                            values: [
                                "record_date": .string(day.isoString),
                                "record_time": .string("15:15"),
                                "timezone": .string("Asia/Shanghai"),
                                "caffeine_mg": .int(120),
                                "evidence_ref": .string("quick_coffee:\(log.id.uuidString)")
                            ]
                        )
                    } else {
                        appendPackageEntry(
                            id: String(format: "d-%04d", idx),
                            categoryKey: "meal_drink",
                            title: "下午冷萃 #\(idx)",
                            status: "已确认",
                            phase: bucket == 1 ? "doing" : "done",
                            values: [
                                "record_date": .string(day.isoString),
                                "record_time": .string("14:30"),
                                "timezone": .string("Asia/Shanghai"),
                                "caffeine_mg": .int(140)
                            ]
                        )
                    }
                    appendPackageEntry(
                        id: String(format: "s-%04d", idx),
                        categoryKey: "sleep",
                        title: "睡眠 \(wakeDay.isoString)",
                        status: "已确认",
                        phase: "done",
                        values: [
                            "wake_date": .string(wakeDay.isoString),
                            "sleep_hours": .int(Int64(sleepHours)),
                            "timezone": .string("Asia/Shanghai")
                        ]
                    )
                    expectedLateCount += 1

                case 3, 4, 5:
                    // Valid explicit no-coffee day
                    let sleepHours = 7 + (idx % 3) // 7, 8, 9
                    if bucket == 3 {
                        _ = try seedStore.setExperimentCaffeineFreeDay(day, note: "无咖啡日")
                    } else {
                        appendPackageEntry(
                            id: String(format: "d-%04d", idx),
                            categoryKey: "meal_drink",
                            title: "全天无咖啡 #\(idx)",
                            status: "已确认",
                            phase: "doing",
                            values: [
                                "record_date": .string(day.isoString),
                                "timezone": .string("Asia/Shanghai"),
                                "no_coffee": .bool(true)
                            ]
                        )
                    }
                    appendPackageEntry(
                        id: String(format: "s-%04d", idx),
                        categoryKey: "sleep",
                        title: "睡眠 \(wakeDay.isoString)",
                        status: "已确认",
                        phase: "done",
                        values: [
                            "wake_date": .string(wakeDay.isoString),
                            "sleep_hours": .int(Int64(sleepHours)),
                            "timezone": .string("Asia/Shanghai")
                        ]
                    )
                    expectedNoCoffeeCount += 1

                case 6:
                    // Early coffee only (10:30)
                    appendPackageEntry(
                        id: String(format: "d-%04d", idx),
                        categoryKey: "meal_drink",
                        title: "早间美式 #\(idx)",
                        status: "已确认",
                        phase: "done",
                        values: [
                            "record_date": .string(day.isoString),
                            "record_time": .string("10:30"),
                            "timezone": .string("Asia/Shanghai"),
                            "caffeine_mg": .int(100)
                        ]
                    )
                    appendPackageEntry(
                        id: String(format: "s-%04d", idx),
                        categoryKey: "sleep",
                        title: "睡眠 \(wakeDay.isoString)",
                        status: "已确认",
                        phase: "done",
                        values: [
                            "wake_date": .string(wakeDay.isoString),
                            "sleep_hours": .int(8),
                            "timezone": .string("Asia/Shanghai")
                        ]
                    )

                case 7:
                    // Late coffee with missing next-day sleep
                    appendPackageEntry(
                        id: String(format: "d-%04d", idx),
                        categoryKey: "meal_drink",
                        title: "缺次日睡眠美式 #\(idx)",
                        status: "已确认",
                        phase: "done",
                        values: [
                            "record_date": .string(day.isoString),
                            "record_time": .string("16:00"),
                            "timezone": .string("Asia/Shanghai"),
                            "caffeine_mg": .int(110)
                        ]
                    )

                case 8:
                    // Cancelled or unknown TZ exclusion
                    let isCancel = (idx % 20) == 8
                    appendPackageEntry(
                        id: String(format: "d-%04d", idx),
                        categoryKey: "meal_drink",
                        title: isCancel ? "取消咖啡 #\(idx)" : "未知时区咖啡 #\(idx)",
                        status: isCancel ? "已取消" : "已确认",
                        phase: isCancel ? "cancelled" : "done",
                        values: [
                            "record_date": .string(day.isoString),
                            "record_time": .string("15:00"),
                            "timezone": .string(isCancel ? "Asia/Shanghai" : "unknown"),
                            "caffeine_mg": .int(90)
                        ]
                    )

                default:
                    // Unknown diet day (sleep exists, no coffee & no explicit no-coffee)
                    appendPackageEntry(
                        id: String(format: "s-%04d", idx),
                        categoryKey: "sleep",
                        title: "睡眠 \(wakeDay.isoString)",
                        status: "已确认",
                        phase: "done",
                        values: [
                            "wake_date": .string(wakeDay.isoString),
                            "sleep_hours": .int(8),
                            "timezone": .string("Asia/Shanghai")
                        ]
                    )
                }
            }

            fpEntries.sort { lhs, rhs in
                if case .object(let lo) = lhs, case .string(let lid) = lo["id"],
                   case .object(let ro) = rhs, case .string(let rid) = ro["id"] {
                    return lid < rid
                }
                return false
            }

            let fpPayload = PackageValue.object([
                "entry_count": .int(Int64(entriesJSON.count)),
                "entries": .array(fpEntries),
                "observed_at": .string(observedAt),
                "source_instance": .string(sourceInstance),
                "space_id": .string(spaceId)
            ])
            let contentFP = spaceSHA256Hex(fpPayload.canonicalJSONString())

            let root = PackageValue.object([
                "package_version": .int(1),
                "kind": .string(SpacePackage.expectedKind),
                "source_instance": .string(sourceInstance),
                "space": .object(["id": .string(spaceId), "name": .string("健康与饮食 365 天性能合成")]),
                "observed_at": .string(observedAt),
                "scope": .object([
                    "complete": .bool(true),
                    "categories": .array([
                        .object([
                            "space_id": .string(spaceId),
                            "category_key": .string("sleep"),
                            "category_name": .string("睡眠"),
                            "kind": .string("business"),
                            "fields": .array([.string("wake_date"), .string("sleep_hours"), .string("timezone")])
                        ]),
                        .object([
                            "space_id": .string(spaceId),
                            "category_key": .string("meal_drink"),
                            "category_name": .string("饮食"),
                            "kind": .string("business"),
                            "fields": .array([
                                .string("record_date"),
                                .string("record_time"),
                                .string("timezone"),
                                .string("caffeine_mg"),
                                .string("no_coffee"),
                                .string("evidence_ref")
                            ])
                        ])
                    ])
                ]),
                "entry_count": .int(Int64(entriesJSON.count)),
                "content_fingerprint": .string(contentFP),
                "entries": .array(entriesJSON)
            ])

            let pkg = try SpacePackageValidator.parse(Data(root.canonicalJSONString().utf8))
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
                        let freshStore = try SQLiteTimelineStore(storageURL: storeURL, clock: evalClock)
                        let vm = ExperimentViewModel(store: freshStore, clock: evalClock)
                        let screen = ExperimentScreen(viewModel: vm)
                        let hostingVC = UIHostingController(rootView: NavigationStack { screen })
                        window.rootViewController = hostingVC
                        let snapshot = screen.performReloadComparison()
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
                        let stateOK = snapshot.isHealthAuthorized
                            && snapshot.hasSufficientSample
                            && snapshot.lateCoffeeGroup.dayCount == expectedLateCount
                            && snapshot.explicitNoCoffeeGroup.dayCount == expectedNoCoffeeCount
                            && snapshot.sleepDifferenceHours != nil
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
        PA17_PERF_REPORT_BEGIN
        build_config=Release
        mounted_ui=ExperimentScreen+NavigationStack(UIWindow+UIHostingController)
        window_size=\(windowSizeText)
        seed_days=\(totalDays)
        paired_late_days=\(expectedLateCount)
        paired_no_coffee_days=\(expectedNoCoffeeCount)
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
        PA17_PERF_REPORT_END
        """)

        XCTAssertEqual(renderedVisibleCount, warmupCount + measuredCount, "ExperimentScreen UI must render visibly in every run")
        XCTAssertEqual(failureCount, 0, "Zero benchmark runs may fail or time out")
        XCTAssertLessThanOrEqual(p95Ms, 400.0, "P95 365-day comparison must be <= 400 ms (actual: \(p95Ms) ms)")
        #endif
    }
}
