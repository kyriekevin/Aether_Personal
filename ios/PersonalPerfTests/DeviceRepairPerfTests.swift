import XCTest
import SwiftUI
import UIKit
import QuartzCore
import CryptoKit
import PersonalCore
@testable import Personal

private struct DevicesPerfFixedClock: TimelineClock {
    let date: Date
    let timeZone: TimeZone

    func now() -> Date { date }
    func currentTimeZone() -> TimeZone { timeZone }
}

final class DeviceRepairPerfTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("personal-pa18-perf-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    // AC5: Release configuration, 500 synthetic devices in isolated SQLite,
    // real mounted DevicesScreen in UIWindow + UIHostingController (390x844),
    // 5 warmups + 30 measured runs, sorted 29th = P95 <= 300 ms, 0 failures, timeouts retained.
    @MainActor
    func testAC5_PA18_Release500SyntheticDevicesListLookupP95Under300Ms() throws {
        #if DEBUG
        XCTFail("PA-18 AC5 benchmark must run in Release configuration")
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
        let clock = DevicesPerfFixedClock(date: try XCTUnwrap(comps.date), timeZone: tz)

        let totalDevices = 500
        let warmupCount = 5
        let measuredCount = 30
        let timeoutMs = 2_000.0
        let storeURL = tempDir.appendingPathComponent("personal-pa18-perf-500.sqlite")

        // Seed 500 synthetic devices (including 100 identically-named "MacBook Pro 14" models),
        // 20 bound repairs, and 50 manual lifecycle dates via real public APIs.
        let targetQuery = "MacBook Pro 14"
        let expectedMatches = 100
        do {
            let titles = ["MacBook Pro 14", "iPhone 16 Pro", "iPad Pro 13", "Sony A7C II", "Studio Display"]
            let observedAt = "2026-12-26T04:34:00Z"
            let sourceInstance = "spaces-mcp/0.8.0/tech-perf"
            let spaceId = "tech-perf"

            var entriesJSON: [PackageValue] = []
            entriesJSON.reserveCapacity(totalDevices)
            var fpEntryValues: [PackageValue] = []
            fpEntryValues.reserveCapacity(totalDevices)

            for index in 0..<totalDevices {
                let id = String(format: "dev-%04d", index)
                let title = titles[index % titles.count]
                let year = 2023 + (index % 3)
                let month = 1 + (index % 12)
                let day = 1 + (index % 28)
                let purchasedOn = String(format: "%04d-%02d-%02d", year, month, day)
                let values: [String: PackageValue] = [
                    "model": .string("\(title) Gen\(1 + (index % 4))"),
                    "serial": .string(String(format: "SN-PERF-%04d", index)),
                    "purchased_on": .string(purchasedOn)
                ]
                let fp = spaceSHA256Hex("device-perf|\(id)|\(title)|\(purchasedOn)")
                entriesJSON.append(.object([
                    "id": .string(id),
                    "space_id": .string(spaceId),
                    "category_key": .string("device"),
                    "title": .string(title),
                    "status": .string("在用"),
                    "phase": .string("doing"),
                    "values": .object(values),
                    "created": .string(observedAt),
                    "updated": .string(observedAt),
                    "fingerprint": .string(fp),
                    "observed_at": .string(observedAt)
                ]))
                fpEntryValues.append(.object([
                    "category_key": .string("device"),
                    "created": .string(observedAt),
                    "fingerprint": .string(fp),
                    "id": .string(id),
                    "phase": .string("doing"),
                    "space_id": .string(spaceId),
                    "status": .string("在用"),
                    "title": .string(title),
                    "updated": .string(observedAt),
                    "values": .object(values)
                ]))
            }

            let fpPayload = PackageValue.object([
                "entry_count": .int(Int64(totalDevices)),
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
                "space": .object(["id": .string(spaceId), "name": .string("数码科技性能合成")]),
                "observed_at": .string(observedAt),
                "scope": .object([
                    "complete": .bool(true),
                    "categories": .array([
                        .object([
                            "space_id": .string(spaceId),
                            "category_key": .string("device"),
                            "category_name": .string("数码设备"),
                            "kind": .string("business"),
                            "fields": .array([.string("model"), .string("purchased_on"), .string("serial")])
                        ])
                    ])
                ]),
                "entry_count": .int(Int64(totalDevices)),
                "content_fingerprint": .string(contentFP),
                "entries": .array(entriesJSON)
            ])

            let pkg = try SpacePackageValidator.parse(Data(root.canonicalJSONString().utf8))
            let seedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
            _ = try seedStore.applyPackage(pkg)

            // Seed 20 bound repairs & 50 manual lifecycle dates (including 25 retired devices)
            for i in 0..<20 {
                let entryId = String(format: "dev-%04d", i * 5)
                _ = try seedStore.startDeviceRepair(
                    sourceId: pkg.sourceId,
                    sourceEntryId: entryId,
                    repairNote: "性能合成维修单 #\(i)",
                    nextStep: "核对维修状态",
                    requestId: "perf-repair-\(i)"
                )
            }
            for i in 0..<50 {
                let entryId = String(format: "dev-%04d", i * 10 + 1)
                let retired: EventCalendarDay? = (i < 25) ? EventCalendarDay(year: 2026, month: 10, day: 1) : nil
                _ = try seedStore.setDeviceLifecycleDates(
                    sourceId: pkg.sourceId,
                    sourceEntryId: entryId,
                    startDay: EventCalendarDay(year: 2024, month: 1, day: 15),
                    retiredDay: retired
                )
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
                        let vm = DevicesViewModel(store: freshStore, clock: clock)
                        let screen = DevicesScreen(viewModel: vm)
                        let hostingVC = UIHostingController(rootView: NavigationStack { screen })
                        window.rootViewController = hostingVC
                        _ = vm.reload()
                        vm.selectedFilter = .all
                        vm.searchQuery = targetQuery
                        let matched = vm.visibleDevices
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
                        let stateOK = vm.snapshot.devices.count == totalDevices
                            && matched.count == expectedMatches
                            && vm.snapshot.activeDeviceCount == 475
                            && vm.snapshot.retiredDeviceCount == 25
                            && vm.snapshot.activeRepairCount == 20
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
        PA18_PERF_REPORT_BEGIN
        build_config=Release
        mounted_ui=DevicesScreen+NavigationStack(UIWindow+UIHostingController)
        window_size=\(windowSizeText)
        seed_devices=\(totalDevices)
        seed_repairs=20
        seed_manual_dates=50
        query=\(targetQuery)
        matched_rows=\(expectedMatches)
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
        PA18_PERF_REPORT_END
        """)

        XCTAssertEqual(renderedVisibleCount, warmupCount + measuredCount, "DevicesScreen UI must render visibly in every run")
        XCTAssertEqual(failureCount, 0, "Zero benchmark runs may fail or time out")
        XCTAssertLessThanOrEqual(p95Ms, 300.0, "P95 500-device list lookup & render must be <= 300 ms (actual: \(p95Ms) ms)")
        #endif
    }
}
