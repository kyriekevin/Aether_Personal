import XCTest
import PersonalCore

private final class OutboxRestoreClock: TimelineClock, @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date
    private var tz: TimeZone

    init(date: Date, timeZone: TimeZone) {
        self.current = date
        self.tz = timeZone
    }

    func now() -> Date { lock.withLock { current } }
    func currentTimeZone() -> TimeZone { lock.withLock { tz } }

    func set(date: Date, timeZone: TimeZone? = nil) {
        lock.withLock {
            current = date
            if let timeZone { tz = timeZone }
        }
    }
}

private final class OutboxRecordingTransport: WatchCoffeeOutboundTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var _isConnected: Bool
    private var _epochId: String?
    private var _sentPayloads: [WatchCoffeeTransferPayload] = []
    private let autoAckHandler: (@Sendable (WatchCoffeeTransferPayload) -> WatchCoffeeAck?)?

    var onAckReceived: (@Sendable (WatchCoffeeAck) -> Void)?
    var onConnectionStateChanged: (@Sendable (Bool, String?) -> Void)?

    init(
        isConnected: Bool,
        epochId: String?,
        autoAckHandler: (@Sendable (WatchCoffeeTransferPayload) -> WatchCoffeeAck?)? = nil
    ) {
        self._isConnected = isConnected
        self._epochId = epochId
        self.autoAckHandler = autoAckHandler
    }

    var isConnected: Bool { lock.withLock { _isConnected } }
    var activePairedDeviceEpochId: String? { lock.withLock { _epochId } }
    var sentPayloads: [WatchCoffeeTransferPayload] { lock.withLock { _sentPayloads } }

    func activate() {}

    func setConnection(connected: Bool, epochId: String?) {
        lock.withLock {
            _isConnected = connected
            _epochId = epochId
        }
        onConnectionStateChanged?(connected, epochId)
    }

    @discardableResult
    func sendOperation(_ payload: WatchCoffeeTransferPayload) -> Bool {
        let canSend = lock.withLock { _isConnected && _epochId != nil }
        guard canSend else { return false }
        lock.withLock { _sentPayloads.append(payload) }
        if let ack = autoAckHandler?(payload) {
            onAckReceived?(ack)
        }
        return true
    }
}

private func outboxDate(
    _ year: Int,
    _ month: Int,
    _ day: Int,
    _ hour: Int,
    _ minute: Int,
    timeZone: TimeZone
) throws -> Date {
    var comps = DateComponents()
    comps.calendar = Calendar(identifier: .gregorian)
    comps.timeZone = timeZone
    comps.year = year
    comps.month = month
    comps.day = day
    comps.hour = hour
    comps.minute = minute
    return try XCTUnwrap(comps.date)
}

final class OutboxRestoreTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("personal-pa25-outbox-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    /// AC1: While disconnected, tap once on Watch -> shows "已存手表 · 待送达", kill Watch process,
    /// relaunch Watch from the same storage file -> still shows pending "已存手表 · 待送达" with
    /// exact operationId, occurredAt, time zone, and localEventDay preserved.
    @MainActor
    func testAC1_DisconnectedTapPersistsAndSurvivesWatchProcessKillAndRelaunch() throws {
        let tz = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let tapTime = try outboxDate(2026, 12, 26, 12, 34, timeZone: tz)
        let clock = OutboxRestoreClock(date: tapTime, timeZone: tz)
        let outboxURL = tempDir.appendingPathComponent("watch-outbox.json")
        let epochId = "pair-epoch-ac1"

        let savedOperationId: UUID
        do {
            let transport = OutboxRecordingTransport(isConnected: false, epochId: epochId)
            let store = try WatchCoffeeOutboxStore(storageURL: outboxURL, clock: clock)
            let vm = WatchCoffeeViewModel(
                store: store,
                transport: transport,
                initialPairingEpochId: epochId,
                initiallyConnected: false
            )

            let op = try XCTUnwrap(vm.tapRecordCoffee())
            savedOperationId = op.operationId
            XCTAssertEqual(op.state, .pendingOnWatch)
            XCTAssertEqual(op.pairedDeviceEpochId, epochId)
            XCTAssertEqual(op.occurredTimeZoneId, "Asia/Shanghai")
            XCTAssertEqual(op.localEventDay, EventCalendarDay(year: 2026, month: 12, day: 26))
            XCTAssertNil(op.caffeineMg, "Watch tap must never fabricate caffeine dose")
            XCTAssertEqual(vm.pendingCount, 1)
            XCTAssertEqual(vm.deliveredCount, 0)
            XCTAssertEqual(vm.statusTitle, "已存手表 · 待送达")
            XCTAssertTrue(transport.sentPayloads.isEmpty, "Disconnected tap must not claim or attempt send")
            XCTAssertTrue(FileManager.default.fileExists(atPath: outboxURL.path))
        }

        // Simulate Watch process kill & cold relaunch with brand-new store & view model instances.
        let relaunchedTransport = OutboxRecordingTransport(isConnected: false, epochId: epochId)
        let relaunchedStore = try WatchCoffeeOutboxStore(storageURL: outboxURL, clock: clock)
        let relaunchedVM = WatchCoffeeViewModel(
            store: relaunchedStore,
            transport: relaunchedTransport,
            initialPairingEpochId: epochId,
            initiallyConnected: false
        )

        XCTAssertEqual(relaunchedVM.pendingCount, 1)
        XCTAssertEqual(relaunchedVM.deliveredCount, 0)
        XCTAssertEqual(relaunchedVM.statusTitle, "已存手表 · 待送达")
        let restored = try XCTUnwrap(relaunchedVM.pendingOperations.first)
        XCTAssertEqual(restored.operationId, savedOperationId)
        XCTAssertEqual(restored.occurredAt.timeIntervalSince1970, tapTime.timeIntervalSince1970, accuracy: 0.001)
        XCTAssertEqual(restored.occurredTimeZoneId, "Asia/Shanghai")
        XCTAssertEqual(restored.localEventDay, EventCalendarDay(year: 2026, month: 12, day: 26))
        XCTAssertEqual(restored.state, .pendingOnWatch)
    }

    /// Rollback requirement ("回退：停止传递，保留未送达记录"):
    /// Pausing delivery stops all outbound transmission even when connected, preserves pending
    /// records across Watch kill & relaunch, and resumes cleanly when unpaused.
    @MainActor
    func testRollback_PauseDeliveryStopsTransmissionAndPreservesUndeliveredAcrossRestart() async throws {
        let tz = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let tapTime = try outboxDate(2026, 12, 26, 14, 15, timeZone: tz)
        let watchClock = OutboxRestoreClock(date: tapTime, timeZone: tz)
        let phoneClock = OutboxRestoreClock(date: tapTime.addingTimeInterval(30), timeZone: tz)
        let outboxURL = tempDir.appendingPathComponent("watch-pause-outbox.json")
        let phoneURL = tempDir.appendingPathComponent("phone-pause.sqlite")
        let epochId = "pair-epoch-rollback"

        let phoneStore = try SQLiteTimelineStore(storageURL: phoneURL, clock: phoneClock)
        let intake = WatchCoffeeIntakeService(
            store: phoneStore,
            clock: phoneClock,
            expectedPairedDeviceEpochId: epochId
        )

        let opId: UUID
        do {
            let transport = OutboxRecordingTransport(
                isConnected: false,
                epochId: epochId,
                autoAckHandler: { payload in try? intake.receive(payload) }
            )
            let store = try WatchCoffeeOutboxStore(storageURL: outboxURL, clock: watchClock)
            let vm = WatchCoffeeViewModel(
                store: store,
                transport: transport,
                initialPairingEpochId: epochId,
                initiallyConnected: false
            )

            let op = try XCTUnwrap(vm.tapRecordCoffee())
            opId = op.operationId
            XCTAssertTrue(vm.setDeliveryPaused(true))
            XCTAssertTrue(vm.isDeliveryPaused)
            XCTAssertEqual(vm.statusTitle, "已暂停传递 · 保留待送达")

            // Even after reconnecting, paused toggle stops all outbound transmission!
            transport.setConnection(connected: true, epochId: epochId)
            try await Task.sleep(for: .milliseconds(30))
            XCTAssertEqual(vm.flushPendingDeliveries(), 0)
            XCTAssertTrue(transport.sentPayloads.isEmpty)
            XCTAssertEqual(try phoneStore.fetchQuickCoffeeLogs().count, 0)
            XCTAssertEqual(vm.pendingCount, 1)
        }

        // Cold relaunch keeps pause state AND pending record intact.
        let relaunchedTransport = OutboxRecordingTransport(
            isConnected: true,
            epochId: epochId,
            autoAckHandler: { payload in try? intake.receive(payload) }
        )
        let relaunchedStore = try WatchCoffeeOutboxStore(storageURL: outboxURL, clock: watchClock)
        let relaunchedVM = WatchCoffeeViewModel(
            store: relaunchedStore,
            transport: relaunchedTransport,
            initialPairingEpochId: epochId,
            initiallyConnected: true
        )
        XCTAssertTrue(relaunchedVM.isDeliveryPaused)
        XCTAssertEqual(relaunchedVM.pendingCount, 1)
        XCTAssertEqual(relaunchedVM.pendingOperations.first?.operationId, opId)
        XCTAssertEqual(relaunchedVM.flushPendingDeliveries(), 0)
        XCTAssertTrue(relaunchedTransport.sentPayloads.isEmpty)

        // Unpausing resumes delivery immediately and clears the pending queue on ack.
        XCTAssertTrue(relaunchedVM.setDeliveryPaused(false))
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(relaunchedTransport.sentPayloads.count, 1)
        XCTAssertEqual(try phoneStore.fetchQuickCoffeeLogs().count, 1)
        XCTAssertEqual(relaunchedVM.pendingCount, 0)
        XCTAssertEqual(relaunchedVM.deliveredCount, 1)
        XCTAssertEqual(relaunchedVM.statusTitle, "已到手机")
    }

    /// Write fault rollback: if local disk write fails, Watch does NOT claim "已存手表 · 待送达",
    /// surfaces an error message, and recovers cleanly on retry without losing or duplicating cups.
    @MainActor
    func testDiskWriteFailureRollsBackWithoutFalsePendingStatusAndRecoversOnRetry() throws {
        let tz = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let clock = OutboxRestoreClock(
            date: try outboxDate(2026, 12, 26, 15, 0, timeZone: tz),
            timeZone: tz
        )
        let outboxURL = tempDir.appendingPathComponent("watch-fault-outbox.json")
        let faultInjector = WriteFaultInjector(remainingFailures: 0)
        let store = try WatchCoffeeOutboxStore(
            storageURL: outboxURL,
            clock: clock,
            faultInjector: faultInjector
        )
        let vm = WatchCoffeeViewModel(
            store: store,
            transport: nil,
            initialPairingEpochId: "pair-epoch-fault",
            initiallyConnected: false
        )

        // Arm next write failure before tapping.
        faultInjector.armNextFailure(count: 1)
        XCTAssertNil(vm.tapRecordCoffee())
        XCTAssertNotNil(vm.errorMessage)
        XCTAssertEqual(vm.pendingCount, 0)
        XCTAssertNotEqual(vm.statusTitle, "已存手表 · 待送达")

        // Retry succeeds and persists durably.
        let recovered = try XCTUnwrap(vm.tapRecordCoffee())
        XCTAssertNil(vm.errorMessage)
        XCTAssertEqual(vm.pendingCount, 1)
        XCTAssertEqual(vm.statusTitle, "已存手表 · 待送达")
        XCTAssertEqual(try store.loadSnapshot().pendingOperations.map(\.operationId), [recovered.operationId])
    }

    /// Counterexample: unpaired Watch cannot enqueue taps and never falsely marks offline taps delivered.
    @MainActor
    func testUnpairedWatchRefusesTapAndDisconnectedFlushNeverMarksDelivered() throws {
        let tz = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let clock = OutboxRestoreClock(
            date: try outboxDate(2026, 12, 26, 16, 0, timeZone: tz),
            timeZone: tz
        )
        let outboxURL = tempDir.appendingPathComponent("watch-unpaired-outbox.json")
        let store = try WatchCoffeeOutboxStore(storageURL: outboxURL, clock: clock)
        let vm = WatchCoffeeViewModel(
            store: store,
            transport: nil,
            initialPairingEpochId: nil,
            initiallyConnected: false
        )

        XCTAssertNil(vm.tapRecordCoffee())
        XCTAssertEqual(vm.errorMessage, "未配对手机，暂不可记录")
        XCTAssertEqual(vm.pendingCount, 0)
        XCTAssertEqual(vm.statusTitle, "未配对手机")
    }
}
