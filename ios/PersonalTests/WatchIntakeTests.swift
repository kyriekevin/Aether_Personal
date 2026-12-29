import XCTest
import PersonalCore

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

private final class StubPhoneInboundTransport: PhoneCoffeeInboundTransport, @unchecked Sendable {
    var isWatchConnected: Bool = true
    var onOperationReceived: (@Sendable (WatchCoffeeTransferPayload) -> WatchCoffeeAck?)?
    var onWatchConnectionStateChanged: (@Sendable (Bool) -> Void)?

    func activate() {}
    func sendAck(_ ack: WatchCoffeeAck) {}

    @discardableResult
    func deliver(_ payload: WatchCoffeeTransferPayload) -> WatchCoffeeAck? {
        onOperationReceived?(payload)
    }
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
    /// (reusing PA-06 storage) and Watch transitions to "已到手机" with 0 pending records and compacted queue.
    @MainActor
    func testAC2_DroppedAckRetryProducesSingleCupOnPhoneAndDeliveredOnWatch() async throws {
        let tz = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let tapTime = try makeWatchTestDate(2026, 12, 26, 12, 34, timeZone: tz)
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

        // 3) Watch explicitly retries the same operationId -> ack succeeds now, phone STILL has 1 cup.
        let retried = watchVM.flushPendingDeliveries(force: true)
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
        XCTAssertEqual(watchVM.recentDeliveredReceipts.first?.attemptCount, 2)

        // Cold restart of both phone and watch preserves exact counts AND compacted outbox queue.
        let reopenedPhone = try SQLiteTimelineStore(storageURL: phoneURL, clock: phoneClock)
        XCTAssertEqual(try reopenedPhone.fetchQuickCoffeeLogs().count, 1)
        let reopenedWatch = try WatchCoffeeOutboxStore(storageURL: outboxURL, clock: watchClock)
        let snapshot = try reopenedWatch.loadSnapshot()
        XCTAssertTrue(snapshot.operations.isEmpty, "Acknowledged operations must be cleared from outbox queue")
        XCTAssertEqual(snapshot.activeDeliveredCount, 1)
    }

    /// AC3 (part 1): Cross-midnight occurrence preservation.
    @MainActor
    func testAC3_CrossMidnightTapPreservesOriginalWatchDateAndTimeZone() async throws {
        let tz = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let day1 = EventCalendarDay(year: 2026, month: 12, day: 26)
        let day2 = EventCalendarDay(year: 2026, month: 12, day: 27)
        let watchTapTime = try makeWatchTestDate(2026, 12, 26, 23, 55, timeZone: tz)
        let phoneReceiveTime = try makeWatchTestDate(2026, 12, 27, 0, 10, timeZone: tz)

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
        let watchClock = WatchTestClock(date: try makeWatchTestDate(2026, 12, 26, 9, 10, timeZone: tz), timeZone: tz)
        let phoneClock = WatchTestClock(date: try makeWatchTestDate(2026, 12, 26, 9, 20, timeZone: tz), timeZone: tz)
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
        watchClock.set(date: try makeWatchTestDate(2026, 12, 26, 9, 12, timeZone: tz))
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
    /// operations AND MUST scope `deliveredCount` / `statusTitle` to the NEW phone's epoch so the
    /// old phone's `"已到手机"` status is never displayed after re-pairing.
    @MainActor
    func testAC3_UnpairAndRepairToNewPhoneNeverReplaysOldPendingAndScopesDeliveredStatus() async throws {
        let tz = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let watchClock = WatchTestClock(date: try makeWatchTestDate(2026, 12, 26, 10, 0, timeZone: tz), timeZone: tz)
        let phoneClock = WatchTestClock(date: try makeWatchTestDate(2026, 12, 26, 10, 5, timeZone: tz), timeZone: tz)
        let epochA = "pair-epoch-phone-A"
        let epochB = "pair-epoch-phone-B"

        let phoneAStore = try SQLiteTimelineStore(
            storageURL: tempDir.appendingPathComponent("phone-A.sqlite"),
            clock: phoneClock
        )
        let intakeA = WatchCoffeeIntakeService(
            store: phoneAStore,
            clock: phoneClock,
            expectedPairedDeviceEpochId: epochA
        )
        let phoneBStore = try SQLiteTimelineStore(
            storageURL: tempDir.appendingPathComponent("phone-B.sqlite"),
            clock: phoneClock
        )
        let intakeB = WatchCoffeeIntakeService(
            store: phoneBStore,
            clock: phoneClock,
            expectedPairedDeviceEpochId: epochB
        )
        let outboxURL = tempDir.appendingPathComponent("watch-rebind.json")
        let outbox = try WatchCoffeeOutboxStore(storageURL: outboxURL, clock: watchClock)

        // First deliver 1 cup to Phone A so Phone A has deliveredCount == 1 ("已到手机").
        do {
            let transportA = LoopbackWatchCoffeeTransport(intake: intakeA, isConnected: true, epochId: epochA)
            let watchVMA = WatchCoffeeViewModel(
                store: outbox,
                transport: transportA,
                initialPairingEpochId: epochA,
                initiallyConnected: true
            )
            _ = try XCTUnwrap(watchVMA.tapRecordCoffee())
            try await Task.sleep(for: .milliseconds(30))
            XCTAssertEqual(watchVMA.deliveredCount, 1)
            XCTAssertEqual(watchVMA.statusTitle, "已到手机")
        }

        // Now go offline on Phone A, tap another cup, unpair, and re-pair to Phone B.
        let transportB = LoopbackWatchCoffeeTransport(
            intake: intakeB,
            isConnected: false,
            epochId: epochA
        )
        let watchVM = WatchCoffeeViewModel(
            store: outbox,
            transport: transportB,
            initialPairingEpochId: epochA,
            initiallyConnected: false
        )

        let oldOp = try XCTUnwrap(watchVM.tapRecordCoffee())
        XCTAssertEqual(watchVM.pendingCount, 1)

        // 1) Unpair from Phone A -> pending op becomes unpairedBlocked; 0 outbound sends.
        transportB.setConnection(connected: false, epochId: nil)
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(watchVM.pendingCount, 0)
        XCTAssertEqual(watchVM.deliveredCount, 0, "Unpaired Watch must not display prior phone's delivered count")
        XCTAssertEqual(watchVM.blockedCount, 1)
        XCTAssertEqual(watchVM.statusTitle, "已解除配对 · 未外发")
        XCTAssertEqual(watchVM.flushPendingDeliveries(force: true), 0)
        XCTAssertTrue(transportB.sentPayloads.isEmpty)

        // 2) Re-pair to a NEW Phone B and connect -> old record MUST NOT be replayed AND Phone A's
        //    "已到手机" status MUST NOT leak onto Phone B!
        transportB.setConnection(connected: true, epochId: epochB)
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(watchVM.flushPendingDeliveries(force: true), 0)
        XCTAssertTrue(transportB.sentPayloads.isEmpty, "Old pending record from Phone A must never be sent to Phone B")
        XCTAssertEqual(try phoneBStore.fetchQuickCoffeeLogs().count, 0)
        XCTAssertEqual(watchVM.deliveredCount, 0, "New Phone B starts at 0 delivered cups")
        XCTAssertTrue(watchVM.recentDeliveredReceipts.isEmpty)
        XCTAssertNotEqual(watchVM.statusTitle, "已到手机", "Must not show old Phone A's 已到手机 on new Phone B")
        XCTAssertEqual(watchVM.statusTitle, "已切换配对 · 旧记录未外发")

        // 3) Phone B intake-side defense in depth rejects stale Phone A payload.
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
        XCTAssertEqual(watchVM.statusTitle, "已到手机")
        XCTAssertEqual(watchVM.blockedCount, 1)
    }

    /// Out-of-order delivery ordering: `lastWatchReceiptTimeText` ("最近发生") must sort by
    /// `occurredAt`, NOT SQLite insertion `seq ASC`.
    @MainActor
    func testWatchIntakeSummarySortsLastReceiptTimeByOccurredAtNotInsertionOrder() throws {
        let tz = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let morningTime = try makeWatchTestDate(2026, 12, 26, 9, 15, timeZone: tz)
        let afternoonTime = try makeWatchTestDate(2026, 12, 26, 15, 45, timeZone: tz)
        let phoneClock = WatchTestClock(date: try makeWatchTestDate(2026, 12, 26, 16, 0, timeZone: tz), timeZone: tz)
        let phoneURL = tempDir.appendingPathComponent("phone-ordering.sqlite")
        let epochId = "pair-epoch-ordering"

        let makeStore: @Sendable () throws -> SQLiteTimelineStore = {
            try SQLiteTimelineStore(storageURL: phoneURL, clock: phoneClock)
        }
        let vm = WatchCoffeeIntakeViewModel(
            storeFactory: makeStore,
            clock: phoneClock,
            expectedPairedDeviceEpochId: epochId
        )

        // Deliver afternoon 15:45 cup FIRST, then delayed offline morning 09:15 cup SECOND.
        let afternoonPayload = WatchCoffeeTransferPayload(
            operationId: UUID(),
            pairedDeviceEpochId: epochId,
            occurredAtMs: Int64((afternoonTime.timeIntervalSince1970 * 1000.0).rounded()),
            occurredTimeZoneId: tz.identifier,
            occurredUtcOffsetSeconds: tz.secondsFromGMT(for: afternoonTime),
            localEventDayISO: "2026-12-26"
        )
        let morningPayload = WatchCoffeeTransferPayload(
            operationId: UUID(),
            pairedDeviceEpochId: epochId,
            occurredAtMs: Int64((morningTime.timeIntervalSince1970 * 1000.0).rounded()),
            occurredTimeZoneId: tz.identifier,
            occurredUtcOffsetSeconds: tz.secondsFromGMT(for: morningTime),
            localEventDayISO: "2026-12-26"
        )

        _ = try XCTUnwrap(vm.handleIncomingPayload(afternoonPayload))
        _ = try XCTUnwrap(vm.handleIncomingPayload(morningPayload))

        XCTAssertEqual(vm.watchReceivedCupCount, 2)
        XCTAssertEqual(
            vm.lastWatchReceiptTimeText,
            "12月26日 15:45",
            "最近发生 must reflect latest occurredAt (15:45), not latest inserted row (09:15)"
        )
    }

    /// Privacy wipe reset + everyday Chinese copy + `privacy_wipe_epoch` guard in async transport callback.
    @MainActor
    func testWatchIntakeResetAfterPrivacyWipeAndWipeEpochAsyncGuardAndEverydayCopy() async throws {
        let tz = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let tapTime = try makeWatchTestDate(2026, 12, 26, 12, 34, timeZone: tz)
        let phoneClock = WatchTestClock(date: tapTime, timeZone: tz)
        let phoneURL = tempDir.appendingPathComponent("phone-wipe-guard.sqlite")
        let epochId = "pair-epoch-wipe-guard"
        let makeStore: @Sendable () throws -> SQLiteTimelineStore = {
            try SQLiteTimelineStore(storageURL: phoneURL, clock: phoneClock)
        }

        let stubTransport = StubPhoneInboundTransport()
        let vm = WatchCoffeeIntakeViewModel(
            storeFactory: makeStore,
            clock: phoneClock,
            transport: stubTransport,
            expectedPairedDeviceEpochId: epochId
        )

        let payload = WatchCoffeeTransferPayload(
            operationId: UUID(),
            pairedDeviceEpochId: epochId,
            occurredAtMs: Int64((tapTime.timeIntervalSince1970 * 1000.0).rounded()),
            occurredTimeZoneId: tz.identifier,
            occurredUtcOffsetSeconds: tz.secondsFromGMT(for: tapTime),
            localEventDayISO: "2026-12-26"
        )

        // First & duplicate delivery verify everyday Chinese copy.
        _ = vm.handleIncomingPayload(payload)
        XCTAssertEqual(vm.lastIntakeStatusMessage, "已收到来自手表的 1 杯咖啡")
        _ = vm.handleIncomingPayload(payload)
        XCTAssertEqual(vm.lastIntakeStatusMessage, "已确认来自手表的同一杯记录，未重复计入")
        XCTAssertEqual(vm.watchReceivedCupCount, 1)

        // Explicit wipe resets all in-memory fields including lastIntakeStatusMessage.
        let store = try makeStore()
        _ = try store.confirmDeletion(scope: .ownPersonalData, shareQueue: nil)
        vm.resetAfterPrivacyWipe()
        XCTAssertNil(vm.lastIntakeStatusMessage)
        XCTAssertNil(vm.lastWatchReceiptTimeText)
        XCTAssertEqual(vm.watchReceivedCupCount, 0)

        // Race test: transport receives payload on background thread and schedules Task { @MainActor },
        // then privacy wipe increments `privacy_wipe_epoch` BEFORE the MainActor task runs.
        let racingPayload = WatchCoffeeTransferPayload(
            operationId: UUID(),
            pairedDeviceEpochId: epochId,
            occurredAtMs: Int64((tapTime.timeIntervalSince1970 * 1000.0).rounded()),
            occurredTimeZoneId: tz.identifier,
            occurredUtcOffsetSeconds: tz.secondsFromGMT(for: tapTime),
            localEventDayISO: "2026-12-26"
        )
        _ = stubTransport.deliver(racingPayload)
        _ = try store.confirmDeletion(scope: .allLocalData, shareQueue: nil)
        vm.resetAfterPrivacyWipe()
        try await Task.sleep(for: .milliseconds(50))

        XCTAssertNil(vm.lastIntakeStatusMessage, "Stale async transport callback must not resurrect status message after privacy wipe")
        XCTAssertNil(vm.lastWatchReceiptTimeText)
        XCTAssertEqual(vm.watchReceivedCupCount, 0)
    }

    /// Persistent per-iPhone UUID pairing epoch: generates & persists unique UUID per UserDefaults suite.
    func testPersistentPhonePairingEpochGeneratesUniqueStableUUIDPerInstall() throws {
        let suiteNameA = "local.personal.test.epochA.\(UUID().uuidString)"
        let suiteNameB = "local.personal.test.epochB.\(UUID().uuidString)"
        let defaultsA = try XCTUnwrap(UserDefaults(suiteName: suiteNameA))
        let defaultsB = try XCTUnwrap(UserDefaults(suiteName: suiteNameB))
        defer {
            defaultsA.removePersistentDomain(forName: suiteNameA)
            defaultsB.removePersistentDomain(forName: suiteNameB)
        }

        let epochA1 = WCSessionWatchCoffeeTransport.persistentPhonePairingEpochId(defaults: defaultsA)
        let epochA2 = WCSessionWatchCoffeeTransport.persistentPhonePairingEpochId(defaults: defaultsA)
        let epochB = WCSessionWatchCoffeeTransport.persistentPhonePairingEpochId(defaults: defaultsB)

        XCTAssertNotNil(UUID(uuidString: epochA1))
        XCTAssertEqual(epochA1, epochA2, "Same iPhone install must reuse its persisted pairingEpochId")
        XCTAssertNotEqual(epochA1, epochB, "Distinct iPhone installs must generate distinct pairingEpochIds")
    }

    /// Free exploration counterexample (different synthetic dataset & cross-timezone):
    /// Watch in America/Los_Angeles (UTC-08:00) at 2026-12-26 23:40 -> iPhone in Asia/Shanghai
    /// (UTC+08:00) at 2026-12-27 16:05. Drop 2 acks, kill/relaunch Watch mid-retry, retry 3rd time,
    /// AND verify WatchConnectivity userInfo dictionary round-trip.
    @MainActor
    func testFreeExploration_CrossTimezoneLosAngelesWatchToShanghaiPhoneWithMultiDropAckAndRestart() async throws {
        let laTZ = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let shTZ = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let watchTapTime = try makeWatchTestDate(2026, 12, 26, 23, 40, timeZone: laTZ)
        let phoneReceiveTime = try makeWatchTestDate(2026, 12, 27, 16, 5, timeZone: shTZ)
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

            let payloadDict = op.transferPayload.toUserInfoDictionary()
            let roundTripped = try XCTUnwrap(WatchCoffeeTransferPayload.fromUserInfoDictionary(payloadDict))
            XCTAssertEqual(roundTripped, op.transferPayload)

            transport.dropNextAcks(2)
            transport.setConnection(connected: true, epochId: epochId)
            try await Task.sleep(for: .milliseconds(30))
            XCTAssertEqual(watchVM.flushPendingDeliveries(force: true), 1)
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
        XCTAssertEqual(relaunchedVM.flushPendingDeliveries(force: true), 1)
        try await Task.sleep(for: .milliseconds(30))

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
