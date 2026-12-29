import XCTest
import SwiftUI
import CryptoKit
@testable import PersonalWatch

private final class WatchOSAdvancingClock: TimelineClock, @unchecked Sendable {
    private let lock = NSLock()
    private let base: Date
    private let tz: TimeZone
    private var offsetSeconds: TimeInterval = 0

    init(date: Date, timeZone: TimeZone) {
        self.base = date
        self.tz = timeZone
    }

    func now() -> Date {
        lock.withLock {
            offsetSeconds += 1
            return base.addingTimeInterval(offsetSeconds)
        }
    }

    func currentTimeZone() -> TimeZone { tz }
}

private struct WatchOSFixedClock: TimelineClock {
    let date: Date
    let timeZone: TimeZone
    func now() -> Date { date }
    func currentTimeZone() -> TimeZone { timeZone }
}

final class PersonalWatchTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("personal-watchos-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    @MainActor
    func testWatchOSNativeOutboxPersistRestoreAndAckClear() throws {
        let tz = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        var comps = DateComponents()
        comps.calendar = Calendar(identifier: .gregorian)
        comps.timeZone = tz
        comps.year = 2026
        comps.month = 12
        comps.day = 26
        comps.hour = 23
        comps.minute = 55
        let tapDate = try XCTUnwrap(comps.date)
        let clock = WatchOSFixedClock(date: tapDate, timeZone: tz)
        let url = tempDir.appendingPathComponent("watchos-outbox.json")
        let epochId = "watchos-sim-epoch"

        let opId: UUID
        do {
            let store = try WatchCoffeeOutboxStore(storageURL: url, clock: clock)
            let vm = WatchCoffeeViewModel(
                store: store,
                transport: nil,
                initialPairingEpochId: epochId,
                initiallyConnected: false
            )
            let op = try XCTUnwrap(vm.tapRecordCoffee())
            opId = op.operationId
            XCTAssertEqual(vm.pendingCount, 1)
            XCTAssertEqual(vm.statusTitle, "已存手表 · 待送达")
        }

        // Cold relaunch on watchOS simulator restores pending tap and clears queue on ack.
        let reopenedStore = try WatchCoffeeOutboxStore(storageURL: url, clock: clock)
        let reopenedVM = WatchCoffeeViewModel(
            store: reopenedStore,
            transport: nil,
            initialPairingEpochId: epochId,
            initiallyConnected: false
        )
        XCTAssertEqual(reopenedVM.pendingCount, 1)
        XCTAssertEqual(reopenedVM.pendingOperations.first?.operationId, opId)
        XCTAssertEqual(reopenedVM.pendingOperations.first?.localEventDay, EventCalendarDay(year: 2026, month: 12, day: 26))

        let ack = WatchCoffeeAck(
            operationId: opId,
            pairedDeviceEpochId: epochId,
            status: .confirmed,
            phoneLogId: UUID(),
            wasDeduplicated: false,
            confirmedAtMs: Int64((tapDate.timeIntervalSince1970 * 1000.0).rounded()) + 60_000
        )
        _ = reopenedVM.receiveAck(ack)
        XCTAssertEqual(reopenedVM.pendingCount, 0)
        XCTAssertEqual(reopenedVM.deliveredCount, 1)
        XCTAssertEqual(reopenedVM.statusTitle, "已到手机")
        XCTAssertTrue(try reopenedStore.loadSnapshot().operations.isEmpty)
    }

    /// AC5 (watchOS Simulator native Release benchmark):
    /// Runs directly on watchOS 26.5 Simulator in Release configuration: 5 warm-ups + 30 measured runs,
    /// sorted 29th sample = P95 <= 300 ms from Watch tap -> durable atomic outbox write + fresh disk
    /// read-back -> SwiftUI `WatchCoffeeQuickView` 198x242 rendered frame with verified pixel diff.
    @MainActor
    func testAC5_WatchOSSimulatorReleaseLocalConfirmationP95Under300ms() throws {
        #if DEBUG
        throw XCTSkip("watchOS Release confirmation latency benchmark executes in Release configuration (`make -f make/ios.mk watch-perf-release`)")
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
        let clock = WatchOSAdvancingClock(date: baseDate, timeZone: tz)
        let outboxURL = tempDir.appendingPathComponent("watchos-release-perf-outbox.json")
        let epochId = "watchos-release-perf-epoch"

        let warmupCount = 5
        let measuredCount = 30
        let timeoutMs = 2_000.0
        var warmupMs: [Double] = []
        var measuredMs: [Double] = []
        var failureCount = 0
        var renderedVisibleCount = 0
        var failureNotes: [String] = []

        let store = try WatchCoffeeOutboxStore(storageURL: outboxURL, clock: clock)
        let watchVM = WatchCoffeeViewModel(
            store: store,
            transport: nil,
            initialPairingEpochId: epochId,
            initiallyConnected: false
        )

        func renderDigest() -> String? {
            let view = WatchCoffeeQuickView(viewModel: watchVM)
                .confirmationStatusSnapshotView
                .frame(width: 198, height: 150, alignment: .topLeading)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 1.0
            guard let cgImage = renderer.cgImage,
                  cgImage.width > 0,
                  cgImage.height > 0,
                  let dataProvider = cgImage.dataProvider,
                  let rawData = dataProvider.data else {
                return nil
            }
            let bytes = rawData as Data
            guard !bytes.isEmpty else { return nil }
            let digest = SHA256.hash(data: bytes)
            return digest.map { String(format: "%02x", $0) }.joined()
        }

        let continuousClock = ContinuousClock()
        for iteration in 0..<(warmupCount + measuredCount) {
            let preDigest = renderDigest()
            let preStateOK = watchVM.pendingCount == iteration

            let start = continuousClock.now
            let op = watchVM.tapRecordCoffee()
            let postDigest = renderDigest()
            var readBackOK = false
            if let op,
               let verifyStore = try? WatchCoffeeOutboxStore(storageURL: outboxURL, clock: clock),
               let snapshot = try? verifyStore.loadSnapshot(),
               snapshot.pendingOperations.count == iteration + 1,
               snapshot.pendingOperations.last?.operationId == op.operationId,
               snapshot.pendingOperations.last?.state == .pendingOnWatch {
                readBackOK = true
            }
            let elapsed = start.duration(to: continuousClock.now)
            let c = elapsed.components
            let ms = Double(c.seconds) * 1_000.0 + Double(c.attoseconds) / 1e15

            let stateOK = op != nil
                && watchVM.pendingCount == iteration + 1
                && watchVM.statusTitle == "已存手表 · 待送达"
                && watchVM.errorMessage == nil
            let renderedOK = preStateOK
                && preDigest != nil
                && postDigest != nil
                && preDigest != postDigest

            if stateOK && renderedOK && readBackOK && ms <= timeoutMs {
                renderedVisibleCount += 1
            } else {
                failureCount += 1
                if failureNotes.count < 5 {
                    failureNotes.append("iter=\(iteration) stateOK=\(stateOK) renderedOK=\(renderedOK) readBackOK=\(readBackOK) ms=\(String(format: "%.3f", ms))")
                }
            }

            if iteration < warmupCount {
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
        let failureNoteList = failureNotes.joined(separator: " | ")

        print("""
        PA25_WATCHOS_PERF_REPORT_BEGIN
        build_config=Release
        runtime=watchOS-Simulator
        rendered_ui=WatchCoffeeQuickView.confirmationStatusSnapshotView(SwiftUI.ImageRenderer)
        window_size=198x150
        target_taps=\(warmupCount + measuredCount)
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
        PA25_WATCHOS_PERF_REPORT_END
        """)

        let finalStore = try WatchCoffeeOutboxStore(storageURL: outboxURL, clock: clock)
        let finalSnapshot = try finalStore.loadSnapshot()
        XCTAssertEqual(finalSnapshot.pendingOperations.count, warmupCount + measuredCount)
        XCTAssertEqual(renderedVisibleCount, warmupCount + measuredCount, "All 35 watchOS runs must render visible Watch local confirmation with pixel diff")
        XCTAssertEqual(failureCount, 0, "Zero watchOS local confirmation runs may fail or time out")
        XCTAssertLessThanOrEqual(p95Ms, 300.0, "watchOS Simulator Release P95 Watch local confirmation latency must be <= 300 ms (actual: \(p95Ms) ms)")
        #endif
    }
}
