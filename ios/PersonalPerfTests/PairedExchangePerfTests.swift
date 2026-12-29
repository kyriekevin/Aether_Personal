import XCTest
import SwiftUI
import UIKit
import QuartzCore
import CryptoKit
import PersonalCore
@testable import Personal

private struct PairedExchangePerfFixedClock: TimelineClock {
    let date: Date
    let timeZone: TimeZone

    func now() -> Date { date }
    func currentTimeZone() -> TimeZone { timeZone }
}

final class PairedExchangePerfTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("personal-pa24-perf-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    // AC5: Release configuration, 100 synthetic text entries in `device` category encrypted +
    // transferred over real local loopback (`127.0.0.1`) authenticated-encrypted transport +
    // decrypted + PA-03 full package validated + persisted to SQLite + rendered to visible mounted
    // `PairedExchangeScreen` (`UIWindow + UIHostingController`, 390x844), asserting genuine visible
    // pixel change (`postDigest != preDigest`) on every run, 5 warmups + 30 measured runs,
    // sorted 29th = P95 <= 5,000 ms, 0 failures, 35/35 visible renders.
    @MainActor
    func testAC5_PA24_Release100SyntheticEntriesLoopbackToVisibleUIP95Under5000Ms() throws {
        #if DEBUG
        XCTFail("PA-24 AC5 benchmark must run in Release configuration")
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
        let clock = PairedExchangePerfFixedClock(date: try XCTUnwrap(comps.date), timeZone: tz)

        let entryCount = 100
        let warmupCount = 5
        let measuredCount = 30
        let timeoutMs = 10_000.0
        let peerId = "mac-perf-01"
        let peerName = "性能测试 MacBook Pro"
        let recipientId = "iphone-perf-local"
        let secret = PairedExchangeProtocol.generatePairingSecretHex()
        let allowedFields = ["model", "note", "purchased_on", "serial"]

        // Build a synthetic multi-category dataset with 100 device entries + unselected health/finance entries
        var entries: [PairedExchangeDatasetEntry] = []
        entries.reserveCapacity(entryCount + 2)
        for i in 0..<entryCount {
            entries.append(PairedExchangeDatasetEntry(
                id: String(format: "dev-perf-%03d", i + 1),
                categoryKey: "device",
                title: "合成数码设备 #\(i + 1) MacBook Pro 14",
                status: "在用",
                phase: "doing",
                values: [
                    "model": .string("M4 Pro Gen\(1 + (i % 4))"),
                    "serial": .string(String(format: "SN-PERF-%04d", i + 1)),
                    "purchased_on": .string(String(format: "2025-%02d-%02d", 1 + (i % 12), 1 + (i % 28))),
                    "note": .string("本地回环单分类刷新性能测试文本条目 #\(i + 1)"),
                    "internal_unselected": .string("STRIP-ME-\(i)")
                ],
                created: "2026-12-26T04:34:00Z",
                updated: "2026-12-26T04:34:00Z"
            ))
        }
        entries.append(PairedExchangeDatasetEntry(
            id: "health-skip-01",
            categoryKey: "health",
            title: "未选健康记录",
            status: "已记",
            phase: "done",
            values: ["sleep_hours": .int(8)]
        ))
        entries.append(PairedExchangeDatasetEntry(
            id: "finance-skip-01",
            categoryKey: "finance",
            title: "未选财务记录",
            status: "已入账",
            phase: "done",
            values: ["amount_cents": .int(99900)]
        ))

        let dataset = PairedExchangeDataset(
            sourceInstance: "paired-mac/pa24/perf-mac",
            spaceId: "tech-perf",
            spaceName: "数码设备性能合成",
            observedAt: "2026-12-26T04:34:00Z",
            categories: [
                PairedExchangeDatasetCategory(
                    categoryKey: "device",
                    categoryName: "数码设备",
                    fields: ["model", "note", "purchased_on", "serial", "internal_unselected"]
                ),
                PairedExchangeDatasetCategory(
                    categoryKey: "health",
                    categoryName: "健康",
                    fields: ["sleep_hours"]
                ),
                PairedExchangeDatasetCategory(
                    categoryKey: "finance",
                    categoryName: "财务",
                    fields: ["amount_cents"]
                )
            ],
            entries: entries
        )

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
            windowSizeText = "\(Int(window.bounds.width))x\(Int(window.bounds.height))"

            let continuousClock = ContinuousClock()
            let rendererFormat = UIGraphicsImageRendererFormat()
            rendererFormat.scale = 1.0
            let renderer = UIGraphicsImageRenderer(bounds: window.bounds, format: rendererFormat)

            func runIteration(_ index: Int) -> Double {
                let iterStoreURL = tempDir.appendingPathComponent("pa24-perf-iter-\(index).sqlite")
                defer {
                    for suffix in ["", "-wal", "-shm"] {
                        try? FileManager.default.removeItem(atPath: iterStoreURL.path + suffix)
                    }
                }
                return autoreleasepool {
                    do {
                        let store = try SQLiteTimelineStore(storageURL: iterStoreURL, clock: clock)
                        try store.setPairedExchangeEnabled(true)
                        let vm = PairedExchangeViewModel(
                            store: store,
                            clock: clock,
                            localRecipientDeviceId: recipientId
                        )
                        _ = vm.reload()
                        _ = vm.pairMac(peerDeviceId: peerId, displayName: peerName, pairingSecretHex: secret)
                        let port = try XCTUnwrap(vm.startLoopbackListener(port: 0))
                        defer { vm.stopLoopbackListener() }

                        let screen = PairedExchangeScreen(viewModel: vm)
                        let hostingVC = UIHostingController(rootView: NavigationStack { screen })
                        window.rootViewController = hostingVC
                        hostingVC.view.setNeedsLayout()
                        window.layoutIfNeeded()
                        CATransaction.flush()
                        RunLoop.main.run(until: Date())

                        let preImage = renderer.image { _ in
                            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
                        }
                        let preDigest = preImage.cgImage?.dataProvider?.data.map { SHA256.hash(data: $0 as Data) }

                        // Measure full local loopback encrypted refresh from sender confirm through
                        // decryption, PA-03 full validation, SQLite atomic write, to visible UI render.
                        let start = continuousClock.now
                        let batchId = "perf-batch-\(index)"
                        let envelope = try PairedExchangeProtocol.sealEnvelope(
                            dataset: dataset,
                            selectedCategoryKey: "device",
                            allowedFields: allowedFields,
                            senderDeviceId: peerId,
                            senderDisplayName: peerName,
                            recipientDeviceId: recipientId,
                            pairingSecretHex: secret,
                            packageVersion: 1,
                            transferBatchId: batchId
                        )
                        let ack = try PairedExchangeLoopbackClient.sendEnvelope(
                            envelope,
                            host: "127.0.0.1",
                            port: port
                        )
                        let waitDeadline = Date().addingTimeInterval(2.0)
                        while vm.pendingPreview?.header.transferBatchId != batchId && Date() < waitDeadline {
                            RunLoop.main.run(until: Date().addingTimeInterval(0.002))
                        }
                        let outcome = screen.confirmPendingRefresh()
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
                        let persistedOK: Bool
                        if case .applied(let sourceId, batchId, 1, entryCount, false) = outcome {
                            let savedEntries = (try? store.fetchEntries(sourceId: sourceId)) ?? []
                            persistedOK = savedEntries.count == entryCount
                                && savedEntries.allSatisfy { $0.categoryKey == "device" }
                                && vm.statusMessage?.contains("共 100 条") == true
                        } else {
                            persistedOK = false
                        }
                        let renderedOK = postRender.ok
                            && postRender.digest != nil
                            && postRender.digest != preDigest

                        if ack.status == "staged_for_approval" && persistedOK && renderedOK && ms <= timeoutMs {
                            renderedVisibleCount += 1
                        } else {
                            failureCount += 1
                            if failureNotes.count < 5 {
                                failureNotes.append("iter=\(index) ack=\(ack.status) persistedOK=\(persistedOK) renderedOK=\(renderedOK) ms=\(String(format: "%.3f", ms))")
                            }
                        }

                        window.rootViewController = nil
                        CATransaction.flush()
                        RunLoop.main.run(until: Date())
                        return ms
                    } catch {
                        failureCount += 1
                        if failureNotes.count < 5 {
                            failureNotes.append("iter=\(index) error=\(error)")
                        }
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
        PA24_PERF_REPORT_BEGIN
        build_config=Release
        mounted_ui=PairedExchangeScreen+NavigationStack(UIWindow+UIHostingController)
        transport=real_loopback_127.0.0.1_ChaChaPoly_HKDF_HMAC_PA03_SQLite
        window_size=\(windowSizeText)
        synthetic_entries=\(entryCount)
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
        PA24_PERF_REPORT_END
        """)

        XCTAssertEqual(renderedVisibleCount, warmupCount + measuredCount, "PairedExchangeScreen must visibly render in every run")
        XCTAssertEqual(failureCount, 0, "Zero benchmark runs may fail or time out")
        XCTAssertLessThanOrEqual(p95Ms, 5_000.0, "PA-24 P95 must be <= 5,000 ms (actual: \(p95Ms) ms)")
        #endif
    }
}
