import XCTest
import PersonalCore

private final class OutboxRecordingTransport: WatchCoffeeOutboundTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var _isConnected: Bool
    private var _epochId: String?
    private var _sentPayloads: [WatchCoffeeTransferPayload] = []
    private var _cancelAllCalls: Int = 0
    private var _cancelledOperationIds: [UUID] = []
    private var _suspendedStates: [Bool] = []
    private let autoAckHandler: (@Sendable (WatchCoffeeTransferPayload) -> WatchCoffeeAck?)?

    var onAckReceived: (@Sendable (WatchCoffeeAck) -> Void)?
    var onConnectionStateChanged: (@Sendable (Bool, String?) -> Void)?
    var onReachabilityChanged: (@Sendable (Bool) -> Void)?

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
    var cancelAllCalls: Int { lock.withLock { _cancelAllCalls } }
    var cancelledOperationIds: [UUID] { lock.withLock { _cancelledOperationIds } }
    var suspendedStates: [Bool] { lock.withLock { _suspendedStates } }

    func activate() {}

    func setConnection(connected: Bool, epochId: String?) {
        lock.withLock {
            _isConnected = connected
            _epochId = epochId
        }
        onConnectionStateChanged?(connected, epochId)
    }

    func cancelOutstandingTransfers() {
        lock.withLock { _cancelAllCalls += 1 }
    }

    func cancelOutstandingTransfer(for operationId: UUID) {
        lock.withLock { _cancelledOperationIds.append(operationId) }
    }

    func setOutboundTransfersSuspended(_ suspended: Bool) {
        lock.withLock { _suspendedStates.append(suspended) }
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
        let tapTime = try makeWatchTestDate(2026, 12, 26, 12, 34, timeZone: tz)
        let clock = WatchTestClock(date: tapTime, timeZone: tz)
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
    /// Pausing delivery cancels outstanding OS transfers, stops all outbound transmission even when
    /// connected, preserves pending records across Watch kill & relaunch, and resumes cleanly.
    @MainActor
    func testRollback_PauseDeliveryCancelsTransfersStopsTransmissionAndPreservesAcrossRestart() async throws {
        let tz = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let tapTime = try makeWatchTestDate(2026, 12, 26, 14, 15, timeZone: tz)
        let watchClock = WatchTestClock(date: tapTime, timeZone: tz)
        let phoneClock = WatchTestClock(date: tapTime.addingTimeInterval(30), timeZone: tz)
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
            XCTAssertGreaterThanOrEqual(transport.cancelAllCalls, 1, "Pausing delivery must cancel outstanding OS transfers")
            XCTAssertEqual(transport.suspendedStates.last, true)

            // Even after reconnecting, paused toggle stops all outbound transmission!
            transport.setConnection(connected: true, epochId: epochId)
            try await Task.sleep(for: .milliseconds(30))
            XCTAssertEqual(vm.flushPendingDeliveries(force: true), 0)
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
        XCTAssertEqual(relaunchedTransport.suspendedStates.first, true)
        XCTAssertEqual(relaunchedVM.pendingCount, 1)
        XCTAssertEqual(relaunchedVM.pendingOperations.first?.operationId, opId)
        XCTAssertEqual(relaunchedVM.flushPendingDeliveries(force: true), 0)
        XCTAssertTrue(relaunchedTransport.sentPayloads.isEmpty)

        // Unpausing resumes delivery immediately, cancels OS transfer on ack, and clears the pending queue.
        XCTAssertTrue(relaunchedVM.setDeliveryPaused(false))
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(relaunchedTransport.sentPayloads.count, 1)
        XCTAssertTrue(relaunchedTransport.cancelledOperationIds.contains(opId))
        XCTAssertEqual(try phoneStore.fetchQuickCoffeeLogs().count, 1)
        XCTAssertEqual(relaunchedVM.pendingCount, 0)
        XCTAssertEqual(relaunchedVM.deliveredCount, 1)
        XCTAssertEqual(relaunchedVM.statusTitle, "已到手机")
        XCTAssertTrue(try relaunchedStore.loadSnapshot().operations.isEmpty, "Acked operation must be compacted from queue")
    }

    /// Cold relaunch after explicit unpair MUST preserve persisted `nil` unpaired state and NEVER
    /// overwrite it back to paired even if an initial fallback epoch argument is supplied.
    @MainActor
    func testUnpairPersistsAcrossColdRelaunchAndCancelsOutstandingTransfers() throws {
        let tz = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let clock = WatchTestClock(
            date: try makeWatchTestDate(2026, 12, 26, 15, 30, timeZone: tz),
            timeZone: tz
        )
        let outboxURL = tempDir.appendingPathComponent("watch-unpair-relaunch.json")
        let epochA = "pair-epoch-phone-A"

        do {
            let transport = OutboxRecordingTransport(isConnected: false, epochId: epochA)
            let store = try WatchCoffeeOutboxStore(storageURL: outboxURL, clock: clock)
            let vm = WatchCoffeeViewModel(
                store: store,
                transport: transport,
                initialPairingEpochId: epochA,
                initiallyConnected: false
            )
            _ = try XCTUnwrap(vm.tapRecordCoffee())
            XCTAssertEqual(vm.pendingCount, 1)

            vm.updateConnectionState(connected: false, pairedDeviceEpochId: nil)
            XCTAssertNil(vm.activePairedDeviceEpochId)
            XCTAssertEqual(vm.pendingCount, 0)
            XCTAssertEqual(vm.blockedCount, 1)
            XCTAssertEqual(vm.statusTitle, "已解除配对 · 未外发")
            XCTAssertGreaterThanOrEqual(transport.cancelAllCalls, 1)
        }

        // Cold relaunch: even if caller supplies an initialPairingEpochId, persisted `nil` MUST survive!
        let relaunchedStore = try WatchCoffeeOutboxStore(storageURL: outboxURL, clock: clock)
        let relaunchedVM = WatchCoffeeViewModel(
            store: relaunchedStore,
            transport: nil,
            initialPairingEpochId: "stale-default-epoch",
            initiallyConnected: false
        )
        XCTAssertNil(relaunchedVM.activePairedDeviceEpochId)
        XCTAssertEqual(relaunchedVM.pendingCount, 0)
        XCTAssertEqual(relaunchedVM.blockedCount, 1)
        XCTAssertEqual(relaunchedVM.statusTitle, "已解除配对 · 未外发")
        XCTAssertNil(relaunchedVM.tapRecordCoffee(), "Persisted unpaired Watch must refuse taps after relaunch")
    }

    /// Outbox compaction (`回执后清队列`) + bounded recent receipts (capped at 20 per epoch) +
    /// background-safe file protection.
    @MainActor
    func testOutboxCompactsAcknowledgedOperationsAndBoundsRecentReceiptsTo20() throws {
        let tz = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let baseDate = try makeWatchTestDate(2026, 12, 26, 8, 0, timeZone: tz)
        let clock = WatchTestClock(date: baseDate, timeZone: tz)
        let outboxURL = tempDir.appendingPathComponent("watch-compact-outbox.json")
        let epochId = "pair-epoch-compact"

        let store = try WatchCoffeeOutboxStore(storageURL: outboxURL, clock: clock)
        _ = try store.updatePairingEpoch(epochId)

        let totalOps = 25
        for idx in 0..<totalOps {
            clock.set(date: baseDate.addingTimeInterval(Double(idx) * 60))
            let op = try store.enqueueTap()
            let ack = WatchCoffeeAck(
                operationId: op.operationId,
                pairedDeviceEpochId: epochId,
                status: .confirmed,
                phoneLogId: UUID(),
                wasDeduplicated: false,
                confirmedAtMs: Int64((clock.now().timeIntervalSince1970 * 1000.0).rounded()) + 1_000
            )
            _ = try store.applyAck(ack)
        }

        let snapshot = try store.loadSnapshot()
        XCTAssertTrue(snapshot.operations.isEmpty, "Acknowledged operations must be removed from pending queue")
        XCTAssertEqual(snapshot.activeDeliveredCount, totalOps)
        XCTAssertEqual(
            snapshot.activeRecentDeliveredReceipts.count,
            WatchCoffeeEpochDeliverySummary.maxRecentReceipts,
            "Recent receipts per epoch must stay bounded at 20 for O(1) outbox size"
        )
    }

    /// Duplicate launch flush race guard: simultaneous `activationDidCompleteWith` + `scenePhase == .active`
    /// flush calls must NOT double-send the same pending operation or double-increment `attemptCount`.
    @MainActor
    func testDuplicateLaunchFlushGuardPreventsDoubleSendWhileExplicitForceRetries() throws {
        let tz = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let clock = WatchTestClock(
            date: try makeWatchTestDate(2026, 12, 26, 11, 0, timeZone: tz),
            timeZone: tz
        )
        let outboxURL = tempDir.appendingPathComponent("watch-dedup-flush.json")
        let epochId = "pair-epoch-dedup-flush"

        let transport = OutboxRecordingTransport(isConnected: true, epochId: epochId, autoAckHandler: nil)
        let store = try WatchCoffeeOutboxStore(storageURL: outboxURL, clock: clock)
        let vm = WatchCoffeeViewModel(
            store: store,
            transport: transport,
            initialPairingEpochId: epochId,
            initiallyConnected: true,
            flushDedupWindow: .seconds(5)
        )

        let op = try XCTUnwrap(vm.tapRecordCoffee())
        XCTAssertEqual(transport.sentPayloads.count, 1)
        XCTAssertEqual(vm.pendingOperations.first?.attemptCount, 1)

        // Rapid second automatic flush (e.g. scenePhase == .active right after activationDidCompleteWith)
        // must be deduped without double-sending or double-incrementing attemptCount.
        vm.handleSceneBecameActive()
        XCTAssertEqual(vm.flushPendingDeliveries(force: false), 0)
        XCTAssertEqual(transport.sentPayloads.count, 1)
        XCTAssertEqual(vm.pendingOperations.first?.operationId, op.operationId)
        XCTAssertEqual(vm.pendingOperations.first?.attemptCount, 1)

        // Explicit manual retry (`force: true`) still retries immediately.
        XCTAssertEqual(vm.flushPendingDeliveries(force: true), 1)
        XCTAssertEqual(transport.sentPayloads.count, 2)
        XCTAssertEqual(vm.pendingOperations.first?.attemptCount, 2)
    }

    /// Write fault rollback: if local disk write fails, Watch does NOT claim "已存手表 · 待送达",
    /// surfaces an error message, and recovers cleanly on retry without losing or duplicating cups.
    @MainActor
    func testDiskWriteFailureRollsBackWithoutFalsePendingStatusAndRecoversOnRetry() throws {
        let tz = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let clock = WatchTestClock(
            date: try makeWatchTestDate(2026, 12, 26, 15, 0, timeZone: tz),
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

        faultInjector.armNextFailure(count: 1)
        XCTAssertNil(vm.tapRecordCoffee())
        XCTAssertNotNil(vm.errorMessage)
        XCTAssertEqual(vm.pendingCount, 0)
        XCTAssertNotEqual(vm.statusTitle, "已存手表 · 待送达")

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
        let clock = WatchTestClock(
            date: try makeWatchTestDate(2026, 12, 26, 16, 0, timeZone: tz),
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
