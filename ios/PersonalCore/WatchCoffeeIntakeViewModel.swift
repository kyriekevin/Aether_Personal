import Foundation
import Observation

/// iPhone-side coordinator for Apple Watch coffee intake.
/// Wires `WatchCoffeeIntakeService` + `PhoneCoffeeInboundTransport` (`WCSession`) into PA-06
/// `QuickCoffeeViewModel` and exposes clean Watch status for the `"我的"` screen without adding a 5th Tab.
@MainActor
@Observable
public final class WatchCoffeeIntakeViewModel {
    public private(set) var isWatchConnected: Bool = false
    public private(set) var watchReceivedCupCount: Int = 0
    public private(set) var lastWatchReceiptTimeText: String?
    public private(set) var lastIntakeStatusMessage: String?

    public var onDidReceiveWatchCoffee: (@MainActor () -> Void)?

    private let storeFactory: @Sendable () throws -> any WatchCoffeeIntakeStore
    private let clock: any TimelineClock
    private let transport: (any PhoneCoffeeInboundTransport)?
    private let expectedPairedDeviceEpochId: String?
    #if DEBUG
    private let dropCounterBox: DropCounterBox
    #endif

    #if DEBUG
    public init(
        storeFactory: @escaping @Sendable () throws -> any WatchCoffeeIntakeStore,
        clock: any TimelineClock = SystemTimelineClock(),
        transport: (any PhoneCoffeeInboundTransport)? = nil,
        expectedPairedDeviceEpochId: String? = nil,
        dropNextAckCount: Int = 0,
        onDidReceiveWatchCoffee: (@MainActor () -> Void)? = nil
    ) {
        self.storeFactory = storeFactory
        self.clock = clock
        self.transport = transport
        self.expectedPairedDeviceEpochId = expectedPairedDeviceEpochId
        self.dropCounterBox = DropCounterBox(remaining: dropNextAckCount)
        self.onDidReceiveWatchCoffee = onDidReceiveWatchCoffee
        self.isWatchConnected = transport?.isWatchConnected ?? false

        bindTransport()
        reloadSummary()
    }
    #else
    public init(
        storeFactory: @escaping @Sendable () throws -> any WatchCoffeeIntakeStore,
        clock: any TimelineClock = SystemTimelineClock(),
        transport: (any PhoneCoffeeInboundTransport)? = nil,
        expectedPairedDeviceEpochId: String? = nil,
        onDidReceiveWatchCoffee: (@MainActor () -> Void)? = nil
    ) {
        self.storeFactory = storeFactory
        self.clock = clock
        self.transport = transport
        self.expectedPairedDeviceEpochId = expectedPairedDeviceEpochId
        self.onDidReceiveWatchCoffee = onDidReceiveWatchCoffee
        self.isWatchConnected = transport?.isWatchConnected ?? false

        bindTransport()
        reloadSummary()
    }
    #endif

    public var connectionStatusText: String {
        isWatchConnected ? "已连接配对 Apple Watch" : "未连接 Apple Watch（离线记录会先存在手表里）"
    }

    public var summaryText: String {
        if watchReceivedCupCount == 0 {
            return "暂未收到手表记录"
        }
        if let lastTime = lastWatchReceiptTimeText {
            return "已从手表收到 \(watchReceivedCupCount) 杯（最近发生 \(lastTime)）"
        }
        return "已从手表收到 \(watchReceivedCupCount) 杯"
    }

    public func reloadSummary() {
        guard let store = try? storeFactory(),
              let logs = try? store.fetchQuickCoffeeLogs() else {
            return
        }
        let watchLogs = logs
            .filter { $0.isFromWatch && $0.state == .confirmed }
            .sorted { lhs, rhs in
                if lhs.occurredAt != rhs.occurredAt {
                    return lhs.occurredAt < rhs.occurredAt
                }
                return lhs.createdAt < rhs.createdAt
            }
        watchReceivedCupCount = watchLogs.count
        if let latest = watchLogs.last {
            lastWatchReceiptTimeText = "\(latest.occurredDay.month)月\(latest.occurredDay.day)日 \(latest.occurredTimeText)"
        } else {
            lastWatchReceiptTimeText = nil
        }
    }

    /// Clears all in-memory Watch intake UI state after a PA-21 privacy wipe and reloads from disk.
    public func resetAfterPrivacyWipe() {
        lastIntakeStatusMessage = nil
        lastWatchReceiptTimeText = nil
        watchReceivedCupCount = 0
        reloadSummary()
    }

    /// Processes an incoming Watch coffee transfer payload through the single shared intake path.
    @discardableResult
    public func handleIncomingPayload(_ payload: WatchCoffeeTransferPayload) -> WatchCoffeeAck? {
        #if DEBUG
        let dropBox: DropCounterBox? = dropCounterBox
        #else
        let dropBox: DropCounterBox? = nil
        #endif
        guard let outcome = Self.executeIntake(
            payload: payload,
            storeFactory: storeFactory,
            clock: clock,
            expectedPairedDeviceEpochId: expectedPairedDeviceEpochId,
            dropBox: dropBox
        ) else {
            return nil
        }
        applyIntakeOutcomeOnMainActor(outcome)
        return outcome.outboundAck
    }

    private func bindTransport() {
        guard let transport else { return }
        let factory = storeFactory
        let clockRef = clock
        let expectedEpoch = expectedPairedDeviceEpochId
        #if DEBUG
        let dropBox: DropCounterBox? = dropCounterBox
        #else
        let dropBox: DropCounterBox? = nil
        #endif

        transport.onOperationReceived = { [weak self] payload in
            guard let outcome = Self.executeIntake(
                payload: payload,
                storeFactory: factory,
                clock: clockRef,
                expectedPairedDeviceEpochId: expectedEpoch,
                dropBox: dropBox
            ) else {
                return nil
            }
            Task { @MainActor [weak self] in
                self?.applyIntakeOutcomeOnMainActor(outcome)
            }
            return outcome.outboundAck
        }
        transport.onWatchConnectionStateChanged = { [weak self] connected in
            Task { @MainActor [weak self] in
                self?.isWatchConnected = connected
            }
        }
        transport.activate()
    }

    private func applyIntakeOutcomeOnMainActor(_ outcome: IntakeExecutionOutcome) {
        if let currentStore = try? storeFactory(),
           let currentWipeEpoch = try? currentStore.fetchPrivacyWipeEpoch(),
           currentWipeEpoch != outcome.wipeEpoch {
            resetAfterPrivacyWipe()
            return
        }
        reloadSummary()
        onDidReceiveWatchCoffee?()
        switch outcome.ack.status {
        case .confirmed:
            lastIntakeStatusMessage = outcome.ack.wasDeduplicated
                ? "已确认来自手表的同一杯记录，未重复计入"
                : "已收到来自手表的 1 杯咖啡"
        case .rejectedPairingMismatch:
            lastIntakeStatusMessage = "未接收已更换配对的旧手表记录"
        case .rejectedInvalidPayload:
            break
        }
    }

    private struct IntakeExecutionOutcome: Sendable {
        let ack: WatchCoffeeAck
        let outboundAck: WatchCoffeeAck?
        let wipeEpoch: Int64
    }

    private nonisolated static func executeIntake(
        payload: WatchCoffeeTransferPayload,
        storeFactory: @Sendable () throws -> any WatchCoffeeIntakeStore,
        clock: any TimelineClock,
        expectedPairedDeviceEpochId: String?,
        dropBox: DropCounterBox?
    ) -> IntakeExecutionOutcome? {
        guard let store = try? storeFactory() else { return nil }
        let service = WatchCoffeeIntakeService(
            store: store,
            clock: clock,
            expectedPairedDeviceEpochId: expectedPairedDeviceEpochId
        )
        guard let ack = try? service.receive(payload) else { return nil }
        let wipeEpoch = (try? store.fetchPrivacyWipeEpoch()) ?? 0
        let shouldDrop = dropBox?.consumeIfArmed() ?? false
        return IntakeExecutionOutcome(
            ack: ack,
            outboundAck: shouldDrop ? nil : ack,
            wipeEpoch: wipeEpoch
        )
    }
}

private final class DropCounterBox: @unchecked Sendable {
    private let lock = NSLock()
    private var remaining: Int

    init(remaining: Int) {
        self.remaining = max(0, remaining)
    }

    func consumeIfArmed() -> Bool {
        lock.withLock {
            guard remaining > 0 else { return false }
            remaining -= 1
            return true
        }
    }
}
