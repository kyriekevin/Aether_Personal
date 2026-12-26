import XCTest
import PersonalCore

private final class PerfFixedClock: TimelineClock, @unchecked Sendable {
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

final class PersonalReleasePerfTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("personal-pa01-perf-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    // AC5: Release build, 1,000 pre-seeded synthetic records, 5 warmup + 30 measured runs,
    // 29th sorted sample (1-indexed) = P95 <= 200 ms, 0 timeouts/failures discarded.
    @MainActor
    func testAC5_ReleaseSaveToDurableReceiptP95With1000SyntheticRecords() throws {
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
        let clock = PerfFixedClock(base: baseDate, timeZone: tz)

        let storeURL = tempDir.appendingPathComponent("personal-perf-1000.sqlite")
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)

        // Seed 1,000 synthetic records through the real public API
        let seedCount = 1_000
        for i in 1...seedCount {
            let text = "合成记录 #\(i)：午饭记账 268，另喝一杯冰美式。\n第 \(i) 条离线回执样本"
            _ = try store.saveCapture(rawText: text, requestId: "seed-\(i)")
        }

        // Load into a fresh TimelineViewModel simulating real app state with 1,000 persisted items
        let viewModel = TimelineViewModel(store: store)
        viewModel.loadEntries()
        XCTAssertEqual(viewModel.entries.count, seedCount)

        let warmupCount = 5
        let measuredCount = 30
        let continuousClock = ContinuousClock()
        var warmupMs: [Double] = []
        var measuredMs: [Double] = []
        var failureCount = 0

        for i in 1...warmupCount {
            viewModel.draftText = "预热样本 #\(i)：断网记录测试\n第二行"
            let start = continuousClock.now
            let receipt = viewModel.submitDraft()
            let elapsed = start.duration(to: continuousClock.now)
            let ms = Self.milliseconds(from: elapsed)
            warmupMs.append(ms)
            if receipt == nil || receipt?.entry.receiptStatus != .savedLocally {
                failureCount += 1
            }
        }

        for i in 1...measuredCount {
            viewModel.draftText = "性能样本 #\(i)：午饭，先记下。\n今晚发照片"
            let start = continuousClock.now
            let receipt = viewModel.submitDraft()
            let elapsed = start.duration(to: continuousClock.now)
            let ms = Self.milliseconds(from: elapsed)
            measuredMs.append(ms)
            if receipt == nil || receipt?.entry.receiptStatus != .savedLocally || viewModel.entries.first?.id != receipt?.entry.id {
                failureCount += 1
            }
        }

        let sorted = measuredMs.sorted()
        // Protocol: 30 samples sorted ascending, 29th (1-indexed -> index 28) is P95
        let p95Ms = sorted[28]
        let minMs = sorted.first ?? -1
        let medianMs = (sorted[14] + sorted[15]) / 2.0
        let maxMs = sorted.last ?? -1

        #if DEBUG
        let buildConfig = "Debug"
        #else
        let buildConfig = "Release"
        #endif

        let warmupList = warmupMs.map { String(format: "%.3f", $0) }.joined(separator: ", ")
        let rawList = measuredMs.map { String(format: "%.3f", $0) }.joined(separator: ", ")
        let sortedList = sorted.map { String(format: "%.3f", $0) }.joined(separator: ", ")

        print("""
        PA01_PERF_REPORT_BEGIN
        build_config=\(buildConfig)
        seed_records=\(seedCount)
        warmup_count=\(warmupCount)
        measured_count=\(measuredCount)
        failures=\(failureCount)
        min_ms=\(String(format: "%.3f", minMs))
        median_ms=\(String(format: "%.3f", medianMs))
        p95_rank29_ms=\(String(format: "%.3f", p95Ms))
        max_ms=\(String(format: "%.3f", maxMs))
        warmup_ms=[\(warmupList)]
        raw_samples_ms=[\(rawList)]
        sorted_samples_ms=[\(sortedList)]
        PA01_PERF_REPORT_END
        """)

        // Verify cold restart reads all 1,035 records durably
        let restartedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        XCTAssertEqual(try restartedStore.fetchEntries().count, seedCount + warmupCount + measuredCount)
        XCTAssertEqual(failureCount, 0, "Zero saves may fail during benchmark")
        XCTAssertLessThanOrEqual(p95Ms, 200.0, "P95 save-to-durable-receipt latency must be <= 200 ms (actual: \(p95Ms) ms)")
    }

    private static func milliseconds(from duration: Duration) -> Double {
        let components = duration.components
        return Double(components.seconds) * 1000.0 + Double(components.attoseconds) / 1e15
    }
}
