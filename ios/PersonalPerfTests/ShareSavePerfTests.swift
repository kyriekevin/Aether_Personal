import XCTest
import SwiftUI
import UIKit
import QuartzCore
import CryptoKit
import PersonalCore

private final class SharePerfFixedClock: TimelineClock, @unchecked Sendable {
    let base: Date
    let timeZone: TimeZone
    private let lock = NSLock()
    private var offsetSeconds: TimeInterval = 0

    init(base: Date, timeZone: TimeZone) {
        self.base = base
        self.timeZone = timeZone
    }

    func now() -> Date {
        lock.lock()
        defer { lock.unlock() }
        offsetSeconds += 1
        return base.addingTimeInterval(offsetSeconds)
    }

    func currentTimeZone() -> TimeZone { timeZone }
}

final class ShareSavePerfTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("personal-pa12-perf-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    // AC5 (PA-12): Release build, real mounted ShareCaptureView in UIWindow + UIHostingController,
    // 1,000 pre-seeded saved links plus the shared duplicate index, 5 warmups + 30 measured runs,
    // 29th sorted sample (1-indexed) = P95 <= 500 ms. Measures clicking save to the local receipt
    // appearing and rendering; excludes the user's app-selection time in the system share sheet.
    @MainActor
    func testAC5_PA12_ReleaseShareSaveToLocalReceiptP95With1000SyntheticSavedLinks() throws {
        #if DEBUG
        XCTFail("PA-12 AC5 benchmark must run in Release configuration")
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
        let clock = SharePerfFixedClock(base: baseDate, timeZone: tz)

        let seedCount = 1_000
        let warmupCount = 5
        let measuredCount = 30
        let storeURL = tempDir.appendingPathComponent("personal-pa12-perf-1000.sqlite")
        let queueURL = tempDir.appendingPathComponent("ShareHandoff", isDirectory: true)
        let queue = ShareHandoffQueue(baseDirectory: queueURL)
        var warmupMs: [Double] = []
        var measuredMs: [Double] = []
        var failureCount = 0
        var renderedVisibleCount = 0
        var windowSizeText = "0x0"

        do {
            let seedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
            for i in 1...seedCount {
                let handoff = SharedLinkHandoff(
                    requestId: String(format: "00000000-0000-4000-8000-%012d", i),
                    url: "https://example.local/seed/\(i)?ref=archive&page=\(i)",
                    excerpt: "合成收藏摘录 #\(i)：离线可搜索的旧链接",
                    source: "合成收藏站",
                    mode: .new,
                    createdAt: baseDate.addingTimeInterval(Double(i))
                )
                _ = try seedStore.importSharedLink(handoff)
            }
            XCTAssertEqual(try seedStore.fetchSavedLinks().count, seedCount)

            // The same duplicate index the app writes after import, so every extension save runs
            // the real duplicate lookup across 1,000 known links.
            let known = try seedStore.fetchSavedLinks().map { ShareKnownLink(id: $0.id.uuidString, url: $0.url) }
            XCTAssertEqual(known.count, seedCount)
            try queue.writeIndex(known)

            let initialModel = ShareCaptureModel(
                input: ShareSaveInput(
                    url: "https://example.local/perf/0?ref=pa12&page=0",
                    excerpt: "性能测试预热",
                    source: "性能测试站"
                ),
                queue: queue,
                clock: clock,
                requestId: "eeeeeeee-eeee-4eee-8eee-000000000000"
            )
            let hostingController = UIHostingController(rootView: ShareCaptureView(model: initialModel))
            let window: UIWindow
            if let activeScene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive })
                ?? UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
                window = UIWindow(windowScene: activeScene)
            } else {
                window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
            }
            window.rootViewController = hostingController
            window.makeKeyAndVisible()
            defer {
                window.isHidden = true
                window.rootViewController = nil
                CATransaction.flush()
            }

            hostingController.view.setNeedsLayout()
            window.layoutIfNeeded()
            CATransaction.flush()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
            window.layoutIfNeeded()
            CATransaction.flush()

            XCTAssertGreaterThan(hostingController.view.bounds.width, 0)
            XCTAssertGreaterThan(hostingController.view.bounds.height, 0)
            windowSizeText = "\(Int(hostingController.view.bounds.width))x\(Int(hostingController.view.bounds.height))"

            let continuousClock = ContinuousClock()
            let rendererFormat = UIGraphicsImageRendererFormat()
            rendererFormat.scale = 1.0
            let renderer = UIGraphicsImageRenderer(bounds: window.bounds, format: rendererFormat)

            func runIteration(_ index: Int) -> Double {
                let requestId = String(format: "eeeeeeee-eeee-4eee-8eee-%012d", index)
                let url = "https://example.local/perf/\(index)?ref=pa12&page=\(index)"
                let excerpt = "性能样本 #\(index)：点击存入到本机收据"
                let model = ShareCaptureModel(
                    input: ShareSaveInput(url: url, excerpt: excerpt, source: "性能测试站"),
                    queue: queue,
                    clock: clock,
                    requestId: requestId
                )
                let view = ShareCaptureView(model: model)
                hostingController.rootView = view
                window.layoutIfNeeded()
                CATransaction.flush()
                RunLoop.main.run(until: Date())

                let beforeImage = renderer.image { _ in
                    window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
                }
                let beforeDigest = Self.pixelDigest(of: beforeImage)

                let start = continuousClock.now
                view.performSaveAction()
                RunLoop.main.run(until: Date())
                hostingController.view.setNeedsLayout()
                window.layoutIfNeeded()
                CATransaction.flush()
                RunLoop.main.run(until: Date())
                let afterImage = renderer.image { _ in
                    window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
                }
                let elapsed = start.duration(to: continuousClock.now)
                let ms = Self.milliseconds(from: elapsed)

                let savedReceipt: ShareHandoffReceipt?
                if case .saved(let receipt) = model.phase {
                    savedReceipt = receipt
                } else {
                    savedReceipt = nil
                }
                let handoffFileExists = FileManager.default.fileExists(atPath: queue.fileURL(forRequestId: requestId).path)
                let afterDigest = Self.pixelDigest(of: afterImage)
                let renderedOK = beforeDigest != nil && afterDigest != nil && beforeDigest != afterDigest
                let stateOK = savedReceipt?.displayTitle == "已存本机"
                    && savedReceipt?.requestId == requestId
                    && savedReceipt?.url == url
                    && savedReceipt?.excerpt == excerpt
                    && savedReceipt?.fileURL.path == queue.fileURL(forRequestId: requestId).path
                    && handoffFileExists
                if stateOK && renderedOK {
                    renderedVisibleCount += 1
                } else {
                    failureCount += 1
                }
                return ms
            }

            for i in 1...warmupCount {
                warmupMs.append(runIteration(i))
            }
            for i in 1...measuredCount {
                measuredMs.append(runIteration(warmupCount + i))
            }
        }

        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))

        let sorted = measuredMs.sorted()
        let p95Ms = sorted[28]
        let minMs = sorted.first ?? -1
        let medianMs = (sorted[14] + sorted[15]) / 2.0
        let maxMs = sorted.last ?? -1

        let warmupList = warmupMs.map { String(format: "%.3f", $0) }.joined(separator: ", ")
        let rawList = measuredMs.map { String(format: "%.3f", $0) }.joined(separator: ", ")
        let sortedList = sorted.map { String(format: "%.3f", $0) }.joined(separator: ", ")

        print("""
        PA12_PERF_REPORT_BEGIN
        build_config=Release
        mounted_ui=ShareCaptureView(UIWindow+UIHostingController)
        window_size=\(windowSizeText)
        seeded_saved_links=\(seedCount)
        duplicate_index_entries=\(seedCount)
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
        PA12_PERF_REPORT_END
        """)

        // The main app drains the 35 saved handoffs into the archive: one searchable entry each.
        do {
            let appStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
            let importer = SharedLinkImporter(queue: queue)
            let summary = importer.drain(into: appStore, clock: clock)
            XCTAssertEqual(summary.importedRequestIds.count, warmupCount + measuredCount)
            XCTAssertTrue(summary.failedRequestIds.isEmpty)
            XCTAssertTrue(summary.rejectedRequestIds.isEmpty)
            XCTAssertEqual(try appStore.fetchSavedLinks().count, seedCount + warmupCount + measuredCount)
            let lastIndex = warmupCount + measuredCount
            let hits = try appStore.searchSavedLinks(query: "性能样本 #\(lastIndex)：")
            XCTAssertEqual(hits.count, 1)
            XCTAssertEqual(
                hits.first?.url,
                "https://example.local/perf/\(lastIndex)?ref=pa12&page=\(lastIndex)"
            )
            let reopened = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
            XCTAssertEqual(try reopened.fetchSavedLinks().count, seedCount + warmupCount + measuredCount)
        }

        XCTAssertEqual(failureCount, 0, "Zero save-to-receipt runs may fail during benchmark")
        XCTAssertEqual(renderedVisibleCount, warmupCount + measuredCount)
        XCTAssertLessThanOrEqual(p95Ms, 500.0, "P95 share save-to-receipt latency must be <= 500 ms (actual: \(p95Ms) ms)")
        #endif
    }

    @MainActor
    private static func pixelDigest(of image: UIImage) -> SHA256.Digest? {
        guard let cgImage = image.cgImage,
              let data = cgImage.dataProvider?.data as Data?,
              !data.isEmpty else {
            return nil
        }
        let bytes = [UInt8](data)
        if bytes.allSatisfy({ $0 == bytes[0] }) {
            return nil
        }
        return SHA256.hash(data: data)
    }

    private static func milliseconds(from duration: Duration) -> Double {
        let components = duration.components
        return Double(components.seconds) * 1000.0 + Double(components.attoseconds) / 1e15
    }
}
