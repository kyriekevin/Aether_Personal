import XCTest
import PersonalCore

private final class WatchTestClock: TimelineClock, @unchecked Sendable {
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

/// Deterministic Watch↔iPhone loopback transport for unit tests supporting disconnect,
/// dropped acknowledgements, and pairing epoch switches without mocking internal state.
private final class LoopbackWatchCoffeeTransport: WatchCoffeeOutboundTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var _isConnected: Bool
    private var _epochId: String?
    private var _dropNextAckCount: Int = 0
    private var _sentPayloads: [WatchCoffeeTransferPayload] = []
    private var _droppedAcks: [WatchCoffeeAck] = []
    private let intake: WatchCoffeeIntakeService

    var onAckReceived: (@Sendable (WatchCoffeeAck) -> Void)?
    var onConnectionStateChanged: (@Sendable (Bool, String?) -> Void)?

    init(
        intake: WatchCoffeeIntakeService,
        isConnected: Bool,
        epochId: String?
    ) {
        self.intake = intake
        self._isConnected = isConnected
        self._epochId = epochId
    }

    var isConnected: Bool { lock.withLock { _isConnected } }
    var activePairedDeviceEpochId: String? { lock.withLock { _epochId } }
    var sentPayloads: [WatchCoffeeTransferPayload] { lock.withLock { _sentPayloads } }
    var droppedAcks: [WatchCoffeeAck] { lock.withLock { _droppedAcks } }

    func activate() {}

    func dropNextAcks(_ count: Int) {
        lock.withLock { _dropNextAckCount = max(0, count) }
    }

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

        guard let ack = try? intake.receive(payload) else {
            return true
        }
        let shouldDrop: Bool = lock.withLock {
            if _dropNextAckCount > 0 {
                _dropNextAckCount -= 1
                _droppedAcks.append(ack)
                return true
            }
            return false
        }
        if !shouldDrop {
            onAckReceived?(ack)
        }
        return true
    }
}

private func watchDate(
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

final class WatchIntakeTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("personal-pa25-intake-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    /// AC2: Watch taps once while disconnected -> reconnects -> first ack from iPhone is dropped ->
    /// Watch retries sending the SAME stable operationId -> iPhone still has EXACTLY 1 cup
    /// (reusing PA-06 storage) and Watch transitions to "已到手机" with 0 pending records.
    @MainActor
    func testAC2_DroppedAckRetryProducesSingleCupOnPhoneAndDeliveredOnWatch() async throws {
        let tz = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let tapTime = try watchDate(2026, 12, 26, 12, 34, timeZone: tz)
        let watchClock = WatchTestClock(date: tapTime, timeZone: tz)
        let phoneClock = WatchTestClock(date: tapTime.addingTimeInterval(60), timeZone: tz)

        let epochId = "pair-epoch-alpha"
        let phoneURL = tempDir.appendingPathComponent("phone-ac2.sqlite")
        let outboxURL = tempDir.appendingPathComponent("watch-ac2.json")
        let phoneStore = try SQLiteTimelineStore(storageURL: phoneURL, clock: phoneClock)
        let intake = WatchCoffeeIntakeService(
            store: phoneStore,
            clock: phoneClock,
            expectedPairedDeviceEpochId: epochId
        )
        let transport = LoopbackWatchCoffeeTransport(
            intake: intake,
            isConnected: false,
            epochId: epochId
        )
        let outbox = try WatchCoffeeOutboxStore(storageURL: outboxURL, clock: watchClock)
        let watchVM = WatchCoffeeViewModel(
            store: outbox,
            transport: transport,
            initialPairingEpochId: epochId,
            initiallyConnected: false
        )

        // 1) Tap once while disconnected: stays pending on Watch, 0 cups on phone.
        let op = try XCTUnwrap(watchVM.tapRecordCoffee())
        XCTAssertEqual(op.state, .pendingOnWatch)
        XCTAssertEqual(watchVM.statusTitle, "已存手表 · 待送达")
        XCTAssertEqual(watchVM.pendingCount, 1)
        XCTAssertEqual(try phoneStore.fetchQuickCoffeeLogs().count, 0)

        // 2) Reconnect, drop the first ack from phone!
        transport.dropNextAcks(1)
        transport.setConnection(connected: true, epochId: epochId)
        try await Task.sleep(for: .milliseconds(30))

        // First delivery reached phone, but ack was dropped so Watch still shows pending.
        XCTAssertEqual(transport.droppedAcks.count, 1)
        XCTAssertEqual(transport.droppedAcks.first?.wasDeduplicated, false)
        XCTAssertEqual(watchVM.pendingCount, 1)
        XCTAssertEqual(watchVM.statusTitle, "已存手表 · 待送达")

        // 3) Watch retries the same operationId -> ack succeeds now, phone STILL has 1 cup.
        let retried = watchVM.flushPendingDeliveries()
        XCTAssertEqual(retried, 1)
        try await Task.sleep(for: .milliseconds(30))

        let phoneLogs = try phoneStore.fetchQuickCoffeeLogs()
        XCTAssertEqual(
            phoneLogs.count,
            1,
            "手机收到两杯：重发相同 operationId 时手机必须幂等保留 1 杯"
        )
        let cup = try XCTUnwrap(phoneLogs.first)
        XCTAssertTrue(cup.isFromWatch)
        XCTAssertEqual(cup.requestId, WatchCoffeeProtocol.quickCoffeeRequestId(for: op.operationId))
        XCTAssertEqual(cup.state, .confirmed)
        XCTAssertNil(cup.caffeineMg)
        XCTAssertEqual(watchVM.pendingCount, 0)
        XCTAssertEqual(watchVM.deliveredCount, 1)
        XCTAssertEqual(watchVM.statusTitle, "已到手机")
        XCTAssertEqual(watchVM.deliveredOperations.first?.attemptCount, 2)

        // Cold restart of both phone and watch preserves exact counts.
        let reopenedPhone = try SQLiteTimelineStore(storageURL: phoneURL, clock: phoneClock)
        XCTAssertEqual(try reopenedPhone.fetchQuickCoffeeLogs().count, 1)
        let reopenedWatch = try WatchCoffeeOutboxStore(storageURL: outboxURL, clock: watchClock)
        let snapshot = try reopenedWatch.loadSnapshot()
        XCTAssertEqual(snapshot.pendingOperations.count, 0)
        XCTAssertEqual(snapshot.deliveredOperations.count, 1)
    }

    /// AC3 (part 1): Cross-midnight occurrence preservation.
    /// Watch taps at 23:55 on Day 1 (Asia/Shanghai); iPhone receives at 00:10 on Day 2.
    /// Cup MUST be filed under Day 1 (original Watch local date), NOT Day 2!
    @MainActor
    func testAC3_CrossMidnightTapPreservesOriginalWatchDateAndTimeZone() async throws {
        let tz = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let day1 = EventCalendarDay(year: 2026, month: 12, day: 26)
        let day2 = EventCalendarDay(year: 2026, month: 12, day: 27)
        let watchTapTime = try watchDate(2026, 12, 26, 23, 55, timeZone: tz)
        let phoneReceiveTime = try watchDate(2026, 12, 27, 0, 10, timeZone: tz)

        let watchClock = WatchTestClock(date: watchTapTime, timeZone: tz)
        let phoneClock = WatchTestClock(date: phoneReceiveTime, timeZone: tz)
        let epochId = "pair-epoch-midnight"

        let phoneStore = try SQLiteTimelineStore(
            storageURL: tempDir.appendingPathComponent("phone-midnight.sqlite"),
            clock: phoneClock
        )
        let intake = WatchCoffeeIntakeService(
            store: phoneStore,
            clock: phoneClock,
            expectedPairedDeviceEpochId: epochId
        )
        let transport = LoopbackWatchCoffeeTransport(
            intake: intake,
            isConnected: false,
            epochId: epochId
        )
        let outbox = try WatchCoffeeOutboxStore(
            storageURL: tempDir.appendingPathComponent("watch-midnight.json"),
            clock: watchClock
        )
        let watchVM = WatchCoffeeViewModel(
            store: outbox,
            transport: transport,
            initialPairingEpochId: epochId,
            initiallyConnected: false
        )

        _ = try XCTUnwrap(watchVM.tapRecordCoffee())
        XCTAssertEqual(watchVM.pendingOperations.first?.localEventDay, day1)

        // Deliver after midnight (Day 2 00:10).
        watchClock.set(date: phoneReceiveTime)
        transport.setConnection(connected: true, epochId: epochId)
        try await Task.sleep(for: .milliseconds(30))

        let phoneLogs = try phoneStore.fetchQuickCoffeeLogs()
        XCTAssertEqual(phoneLogs.count, 1)
        let cup = try XCTUnwrap(phoneLogs.first)
        XCTAssertEqual(cup.occurredDay, day1, "Cross-midnight cup must remain on original Watch Day 1")
        XCTAssertEqual(cup.occurredTimeText, "23:55")
        XCTAssertEqual(cup.originalTimeZone.identifier, "Asia/Shanghai")
        XCTAssertEqual(cup.receivedAt.timeIntervalSince1970, phoneReceiveTime.timeIntervalSince1970, accuracy: 0.001)

        let day1Snap = QuickCoffeeSummary.snapshot(on: day1, logs: phoneLogs, entries: [], localResults: [])
        let day2Snap = QuickCoffeeSummary.snapshot(on: day2, logs: phoneLogs, entries: [], localResults: [])
        XCTAssertEqual(day1Snap.totalCups, 1)
        XCTAssertEqual(day2Snap.totalCups, 0)
    }

    /// AC3 (part 2): Two independent Watch taps generate distinct operationIds and produce 2 cups on iPhone.
    @MainActor
    func testAC3_TwoIndependentWatchTapsProduceTwoDistinctCupsOnPhone() async throws {
        let tz = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let day = EventCalendarDay(year: 2026, month: 12, day: 26)
        let watchClock = WatchTestClock(date: try watchDate(2026, 12, 26, 9, 10, timeZone: tz), timeZone: tz)
        let phoneClock = WatchTestClock(date: try watchDate(2026, 12, 26, 9, 20, timeZone: tz), timeZone: tz)
        let epochId = "pair-epoch-two-taps"

        let phoneStore = try SQLiteTimelineStore(
            storageURL: tempDir.appendingPathComponent("phone-two.sqlite"),
            clock: phoneClock
        )
        let intake = WatchCoffeeIntakeService(
            store: phoneStore,
            clock: phoneClock,
            expectedPairedDeviceEpochId: epochId
        )
        let transport = LoopbackWatchCoffeeTransport(
            intake: intake,
            isConnected: false,
            epochId: epochId
        )
        let outbox = try WatchCoffeeOutboxStore(
            storageURL: tempDir.appendingPathComponent("watch-two.json"),
            clock: watchClock
        )
        let watchVM = WatchCoffeeViewModel(
            store: outbox,
            transport: transport,
            initialPairingEpochId: epochId,
            initiallyConnected: false
        )

        let op1 = try XCTUnwrap(watchVM.tapRecordCoffee())
        watchClock.set(date: try watchDate(2026, 12, 26, 9, 12, timeZone: tz))
        let op2 = try XCTUnwrap(watchVM.tapRecordCoffee())
        XCTAssertNotEqual(op1.operationId, op2.operationId)
        XCTAssertEqual(watchVM.pendingCount, 2)

        transport.setConnection(connected: true, epochId: epochId)
        try await Task.sleep(for: .milliseconds(30))

        let phoneLogs = try phoneStore.fetchQuickCoffeeLogs()
        XCTAssertEqual(phoneLogs.count, 2)
        XCTAssertEqual(
            QuickCoffeeSummary.snapshot(on: day, logs: phoneLogs, entries: [], localResults: []).totalCups,
            2
        )
        XCTAssertEqual(watchVM.pendingCount, 0)
        XCTAssertEqual(watchVM.deliveredCount, 2)
        XCTAssertEqual(watchVM.statusTitle, "已到手机")
    }

    /// AC3 (part 3): Unpairing or switching to a new paired phone MUST NOT replay old pending
    /// operations to the unpaired/new phone (0 outbound sends & phone-side rejection guard).
    @MainActor
    func testAC3_UnpairAndRepairToNewPhoneNeverReplaysOldPendingOperations() async throws {
        let tz = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let watchClock = WatchTestClock(date: try watchDate(2026, 12, 26, 10, 0, timeZone: tz), timeZone: tz)
        let phoneClock = WatchTestClock(date: try watchDate(2026, 12, 26, 10, 5, timeZone: tz), timeZone: tz)
        let epochA = "pair-epoch-phone-A"
        let epochB = "pair-epoch-phone-B"

        let phoneBStore = try SQLiteTimelineStore(
            storageURL: tempDir.appendingPathComponent("phone-B.sqlite"),
            clock: phoneClock
        )
        let intakeB = WatchCoffeeIntakeService(
            store: phoneBStore,
            clock: phoneClock,
            expectedPairedDeviceEpochId: epochB
        )
        let transport = LoopbackWatchCoffeeTransport(
            intake: intakeB,
            isConnected: false,
            epochId: epochA
        )
        let outboxURL = tempDir.appendingPathComponent("watch-rebind.json")
        let outbox = try WatchCoffeeOutboxStore(storageURL: outboxURL, clock: watchClock)
        let watchVM = WatchCoffeeViewModel(
            store: outbox,
            transport: transport,
            initialPairingEpochId: epochA,
            initiallyConnected: false
        )

        // Tap while paired with Phone A (offline).
        let oldOp = try XCTUnwrap(watchVM.tapRecordCoffee())
        XCTAssertEqual(watchVM.pendingCount, 1)

        // 1) Unpair from Phone A -> pending op becomes unpairedBlocked; 0 outbound sends.
        transport.setConnection(connected: false, epochId: nil)
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(watchVM.pendingCount, 0)
        XCTAssertEqual(watchVM.blockedCount, 1)
        XCTAssertEqual(watchVM.statusTitle, "已解除配对 · 未外发")
        XCTAssertEqual(watchVM.flushPendingDeliveries(), 0)
        XCTAssertTrue(transport.sentPayloads.isEmpty)

        // 2) Re-pair to a NEW Phone B and connect -> old record MUST NOT be replayed to Phone B!
        transport.setConnection(connected: true, epochId: epochB)
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(watchVM.flushPendingDeliveries(), 0)
        XCTAssertTrue(transport.sentPayloads.isEmpty, "Old pending record from Phone A must never be sent to Phone B")
        XCTAssertEqual(try phoneBStore.fetchQuickCoffeeLogs().count, 0)

        // 3) Phone B intake-side defense in depth: even if a stale Phone A payload arrived directly,
        //    Phone B rejects it without creating a cup.
        let rejectedAck = try intakeB.receive(oldOp.transferPayload)
        XCTAssertEqual(rejectedAck.status, .rejectedPairingMismatch)
        XCTAssertNil(rejectedAck.phoneLogId)
        XCTAssertEqual(try phoneBStore.fetchQuickCoffeeLogs().count, 0)

        // 4) A brand-new tap AFTER pairing with Phone B delivers normally to Phone B (1 cup).
        let newOp = try XCTUnwrap(watchVM.tapRecordCoffee())
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertNotEqual(newOp.operationId, oldOp.operationId)
        XCTAssertEqual(try phoneBStore.fetchQuickCoffeeLogs().count, 1)
        XCTAssertEqual(watchVM.deliveredCount, 1)
        XCTAssertEqual(watchVM.blockedCount, 1)
    }

    /// Free exploration counterexample (different synthetic dataset & cross-timezone):
    /// Watch in America/Los_Angeles (UTC-08:00) at 2026-12-26 23:40 -> iPhone in Asia/Shanghai
    /// (UTC+08:00) at 2026-12-27 16:05. Drop 2 acks, kill/relaunch Watch mid-retry, retry 3rd time,
    /// AND verify WatchConnectivity userInfo dictionary round-trip.
    @MainActor
    func testFreeExploration_CrossTimezoneLosAngelesWatchToShanghaiPhoneWithMultiDropAckAndRestart() async throws {
        let laTZ = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let shTZ = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let watchTapTime = try watchDate(2026, 12, 26, 23, 40, timeZone: laTZ)
        let phoneReceiveTime = try watchDate(2026, 12, 27, 16, 5, timeZone: shTZ)
        let watchDay = EventCalendarDay(year: 2026, month: 12, day: 26)
        let phoneDay = EventCalendarDay(year: 2026, month: 12, day: 27)
        let epochId = "pair-epoch-cross-tz"

        let watchClock = WatchTestClock(date: watchTapTime, timeZone: laTZ)
        let phoneClock = WatchTestClock(date: phoneReceiveTime, timeZone: shTZ)
        let phoneURL = tempDir.appendingPathComponent("phone-cross-tz.sqlite")
        let outboxURL = tempDir.appendingPathComponent("watch-cross-tz.json")

        let phoneStore = try SQLiteTimelineStore(storageURL: phoneURL, clock: phoneClock)
        let intake = WatchCoffeeIntakeService(
            store: phoneStore,
            clock: phoneClock,
            expectedPairedDeviceEpochId: epochId
        )

        let opId: UUID
        do {
            let transport = LoopbackWatchCoffeeTransport(
                intake: intake,
                isConnected: false,
                epochId: epochId
            )
            let outbox = try WatchCoffeeOutboxStore(storageURL: outboxURL, clock: watchClock)
            let watchVM = WatchCoffeeViewModel(
                store: outbox,
                transport: transport,
                initialPairingEpochId: epochId,
                initiallyConnected: false
            )

            let op = try XCTUnwrap(watchVM.tapRecordCoffee())
            opId = op.operationId

            // Verify userInfo dictionary round-trip used by real WCSession.
            let payloadDict = op.transferPayload.toUserInfoDictionary()
            let roundTripped = try XCTUnwrap(WatchCoffeeTransferPayload.fromUserInfoDictionary(payloadDict))
            XCTAssertEqual(roundTripped, op.transferPayload)

            // Drop 2 acks in a row.
            transport.dropNextAcks(2)
            transport.setConnection(connected: true, epochId: epochId)
            try await Task.sleep(for: .milliseconds(30))
            XCTAssertEqual(watchVM.flushPendingDeliveries(), 1)
            try await Task.sleep(for: .milliseconds(30))
            XCTAssertEqual(transport.droppedAcks.count, 2)
            XCTAssertEqual(watchVM.pendingCount, 1)
        }

        // Kill & relaunch Watch mid-retry, then retry 3rd time -> ack succeeds!
        let relaunchedTransport = LoopbackWatchCoffeeTransport(
            intake: intake,
            isConnected: true,
            epochId: epochId
        )
        let relaunchedOutbox = try WatchCoffeeOutboxStore(storageURL: outboxURL, clock: watchClock)
        let relaunchedVM = WatchCoffeeViewModel(
            store: relaunchedOutbox,
            transport: relaunchedTransport,
            initialPairingEpochId: epochId,
            initiallyConnected: true
        )
        XCTAssertEqual(relaunchedVM.pendingCount, 1)
        XCTAssertEqual(relaunchedVM.flushPendingDeliveries(), 1)
        try await Task.sleep(for: .milliseconds(30))

        // Verify Ack userInfo dictionary round-trip as well.
        let sampleAck = WatchCoffeeAck(
            operationId: opId,
            pairedDeviceEpochId: epochId,
            status: .confirmed,
            phoneLogId: try XCTUnwrap(try phoneStore.fetchQuickCoffeeLogs().first?.id),
            wasDeduplicated: true,
            confirmedAtMs: Int64((phoneReceiveTime.timeIntervalSince1970 * 1000.0).rounded())
        )
        XCTAssertEqual(WatchCoffeeAck.fromUserInfoDictionary(sampleAck.toUserInfoDictionary()), sampleAck)

        let phoneLogs = try phoneStore.fetchQuickCoffeeLogs()
        XCTAssertEqual(phoneLogs.count, 1, "3 total deliveries of same operationId must still equal 1 cup on phone")
        let cup = try XCTUnwrap(phoneLogs.first)
        XCTAssertEqual(cup.occurredDay, watchDay, "Must keep America/Los_Angeles local day 2026-12-26")
        XCTAssertNotEqual(cup.occurredDay, phoneDay)
        XCTAssertEqual(cup.occurredTimeText, "23:40")
        XCTAssertEqual(cup.originalTimeZone.identifier, "America/Los_Angeles")
        XCTAssertEqual(relaunchedVM.pendingCount, 0)
        XCTAssertEqual(relaunchedVM.deliveredCount, 1)
        XCTAssertEqual(relaunchedVM.statusTitle, "已到手机")
    }
}
