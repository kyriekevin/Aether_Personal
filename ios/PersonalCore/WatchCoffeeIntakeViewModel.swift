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

    private let storeFactory: @Sendable () throws -> any WatchCoffeeIntakeStore
    private let clock: any TimelineClock
    private let transport: (any PhoneCoffeeInboundTransport)?
    private let expectedPairedDeviceEpochId: String?
    private let onDidReceiveWatchCoffee: (@MainActor () -> Void)?
    private var remainingDroppedAcks: Int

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
        self.remainingDroppedAcks = max(0, dropNextAckCount)
        self.onDidReceiveWatchCoffee = onDidReceiveWatchCoffee
        self.isWatchConnected = transport?.isWatchConnected ?? false

        bindTransport()
        reloadSummary()
    }

    public var connectionStatusText: String {
        isWatchConnected ? "已连接配对 Apple Watch" : "未连接 Apple Watch（手表离线记录会本地排队）"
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
        let watchLogs = logs.filter { $0.isFromWatch && $0.state == .confirmed }
        watchReceivedCupCount = watchLogs.count
        if let latest = watchLogs.last {
            lastWatchReceiptTimeText = "\(latest.occurredDay.month)月\(latest.occurredDay.day)日 \(latest.occurredTimeText)"
        } else {
            lastWatchReceiptTimeText = nil
        }
    }

    /// Processes an incoming Watch coffee transfer payload through `WatchCoffeeIntakeService`.
    @discardableResult
    public func handleIncomingPayload(_ payload: WatchCoffeeTransferPayload) -> WatchCoffeeAck? {
        guard let store = try? storeFactory() else { return nil }
        let service = WatchCoffeeIntakeService(
            store: store,
            clock: clock,
            expectedPairedDeviceEpochId: expectedPairedDeviceEpochId
        )
        guard let ack = try? service.receive(payload) else { return nil }
        reloadSummary()
        onDidReceiveWatchCoffee?()
        if ack.status == .confirmed {
            lastIntakeStatusMessage = ack.wasDeduplicated
                ? "已去重确认来自手表的咖啡记录"
                : "已收到来自手表的 1 杯咖啡"
        } else if ack.status == .rejectedPairingMismatch {
            lastIntakeStatusMessage = "已拦截配对不匹配的手表旧记录"
        }
        if remainingDroppedAcks > 0 {
            remainingDroppedAcks -= 1
            return nil
        }
        return ack
    }

    private func bindTransport() {
        guard let transport else { return }
        let factory = storeFactory
        let clockRef = clock
        let expectedEpoch = expectedPairedDeviceEpochId
        let dropBox = DropCounterBox(remaining: remainingDroppedAcks)

        transport.onOperationReceived = { [weak self] payload in
            guard let store = try? factory() else { return nil }
            let service = WatchCoffeeIntakeService(
                store: store,
                clock: clockRef,
                expectedPairedDeviceEpochId: expectedEpoch
            )
            guard let ack = try? service.receive(payload) else { return nil }
            Task { @MainActor [weak self] in
                self?.reloadSummary()
                self?.onDidReceiveWatchCoffee?()
                if ack.status == .confirmed {
                    self?.lastIntakeStatusMessage = ack.wasDeduplicated
                        ? "已去重确认来自手表的咖啡记录"
                        : "已收到来自手表的 1 杯咖啡"
                } else if ack.status == .rejectedPairingMismatch {
                    self?.lastIntakeStatusMessage = "已拦截配对不匹配的手表旧记录"
                }
            }
            if dropBox.consumeIfArmed() {
                return nil
            }
            return ack
        }
        transport.onWatchConnectionStateChanged = { [weak self] connected in
            Task { @MainActor [weak self] in
                self?.isWatchConnected = connected
            }
        }
        transport.activate()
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
