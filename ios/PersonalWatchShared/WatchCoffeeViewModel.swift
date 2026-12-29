import Foundation
import Observation

/// Watch-side view model managing one-tap local coffee capture, persistent outbox restoration,
/// delivery pause rollback, pairing-epoch isolation, and iPhone receipt acknowledgement.
@MainActor
@Observable
public final class WatchCoffeeViewModel {
    public private(set) var operations: [WatchCoffeeOperation] = []
    public private(set) var activePairedDeviceEpochId: String?
    public private(set) var isConnected: Bool = false
    public private(set) var isDeliveryPaused: Bool = false
    public private(set) var lastOperationId: UUID?
    public private(set) var errorMessage: String?

    private let store: WatchCoffeeOutboxStore
    private let transport: (any WatchCoffeeOutboundTransport)?

    public init(
        store: WatchCoffeeOutboxStore,
        transport: (any WatchCoffeeOutboundTransport)? = nil,
        initialPairingEpochId: String? = nil,
        initiallyConnected: Bool = false
    ) {
        self.store = store
        self.transport = transport
        self.isConnected = transport?.isConnected ?? initiallyConnected

        if let snapshot = try? store.loadSnapshot() {
            applySnapshot(snapshot)
        }
        if let initialEpoch = initialPairingEpochId ?? transport?.activePairedDeviceEpochId {
            if activePairedDeviceEpochId == nil {
                if let updated = try? store.updatePairingEpoch(initialEpoch) {
                    applySnapshot(updated)
                }
            }
        }
        bindTransport()
    }

    public var pendingOperations: [WatchCoffeeOperation] {
        operations.filter { $0.state == .pendingOnWatch }
    }

    public var deliveredOperations: [WatchCoffeeOperation] {
        operations.filter { $0.state == .deliveredToPhone }
    }

    public var unpairedBlockedOperations: [WatchCoffeeOperation] {
        operations.filter { $0.state == .unpairedBlocked }
    }

    public var pendingCount: Int { pendingOperations.count }
    public var deliveredCount: Int { deliveredOperations.count }
    public var blockedCount: Int { unpairedBlockedOperations.count }

    /// Clear, everyday Chinese status pill that distinguishes local persistence vs phone receipt
    /// vs paused delivery vs unpaired hold. Never reports "已到手机" while offline or unacknowledged.
    public var statusTitle: String {
        if activePairedDeviceEpochId == nil {
            if !unpairedBlockedOperations.isEmpty {
                return "已解除配对 · 未外发"
            }
            return "未配对手机"
        }
        if isDeliveryPaused && !pendingOperations.isEmpty {
            return "已暂停传递 · 保留待送达"
        }
        if isDeliveryPaused {
            return "已暂停传递"
        }
        if !pendingOperations.isEmpty {
            return "已存手表 · 待送达"
        }
        if let lastId = lastOperationId,
           let lastOp = operations.first(where: { $0.operationId == lastId }) {
            return lastOp.state.displayTitle
        }
        if !deliveredOperations.isEmpty {
            return "已到手机"
        }
        if !unpairedBlockedOperations.isEmpty {
            return "已切换配对 · 旧记录未外发"
        }
        return "点一次记一杯"
    }

    public var statusDetailText: String {
        if isDeliveryPaused {
            if pendingCount > 0 {
                return "已停止向手机传递，手表仍保留 \(pendingCount) 条未送达记录"
            }
            return "已停止向手机传递，新记录仅留在手表"
        }
        if pendingCount > 0 {
            return isConnected
                ? "待手机确认回执：\(pendingCount) 杯"
                : "当前未连手机，\(pendingCount) 杯已存手表"
        }
        if deliveredCount > 0 {
            return "手机已确认收到 \(deliveredCount) 杯"
        }
        if blockedCount > 0 {
            return "换配对或解绑前的 \(blockedCount) 条记录不会发往新手机"
        }
        return isConnected ? "已连手机，轻点即可记录" : "离线也可先存手表"
    }

    public var statusSystemImage: String {
        if isDeliveryPaused {
            return "pause.circle.fill"
        }
        if pendingCount > 0 {
            return "clock.arrow.circlepath"
        }
        if deliveredCount > 0 {
            return "checkmark.circle.fill"
        }
        if activePairedDeviceEpochId == nil || blockedCount > 0 {
            return "exclamationmark.triangle.fill"
        }
        return "cup.and.saucer.fill"
    }

    /// Reloads persisted outbox state from disk (called on cold launch / restore).
    @discardableResult
    public func reloadFromDisk() -> Bool {
        do {
            let snapshot = try store.loadSnapshot()
            applySnapshot(snapshot)
            errorMessage = nil
            return true
        } catch {
            errorMessage = Self.displayError(for: error)
            return false
        }
    }

    /// Primary one-tap coffee capture on Watch:
    /// 1. Durably writes `.pendingOnWatch` to disk FIRST.
    /// 2. Updates visible Watch state ("已存手表 · 待送达").
    /// 3. Only if connected, paired, and not paused, attempts delivery via transport.
    @discardableResult
    public func tapRecordCoffee(
        operationId: UUID = UUID(),
        caffeineMg: Int? = nil
    ) -> WatchCoffeeOperation? {
        do {
            let op = try store.enqueueTap(operationId: operationId, caffeineMg: caffeineMg)
            lastOperationId = op.operationId
            let snapshot = try store.loadSnapshot()
            applySnapshot(snapshot)
            errorMessage = nil
            if isConnected && !isDeliveryPaused {
                _ = flushPendingDeliveries()
            }
            return operations.first(where: { $0.operationId == op.operationId }) ?? op
        } catch {
            errorMessage = Self.displayError(for: error)
            return nil
        }
    }

    /// Attempts to deliver all pending operations belonging to the active pairing epoch.
    /// Strictly returns 0 without sending anything when disconnected, paused, or unpaired.
    @discardableResult
    public func flushPendingDeliveries() -> Int {
        guard isConnected,
              !isDeliveryPaused,
              let transport,
              let activeEpoch = activePairedDeviceEpochId,
              !activeEpoch.isEmpty else {
            return 0
        }
        guard let deliverable = try? store.deliverablePendingOperations(), !deliverable.isEmpty else {
            return 0
        }
        var sentCount = 0
        for op in deliverable {
            guard op.pairedDeviceEpochId == activeEpoch else { continue }
            if transport.sendOperation(op.transferPayload) {
                _ = try? store.recordDeliveryAttempt(operationId: op.operationId)
                sentCount += 1
            }
        }
        if let refreshed = try? store.loadSnapshot() {
            applySnapshot(refreshed)
        }
        return sentCount
    }

    /// Applies an ack from iPhone and updates the Watch outbox & visible status.
    @discardableResult
    public func receiveAck(_ ack: WatchCoffeeAck) -> WatchCoffeeOperation? {
        do {
            let updated = try store.applyAck(ack)
            let snapshot = try store.loadSnapshot()
            applySnapshot(snapshot)
            if let updated {
                lastOperationId = updated.operationId
            }
            errorMessage = nil
            return updated
        } catch {
            errorMessage = Self.displayError(for: error)
            return nil
        }
    }

    /// Explicit rollback control: stop transmitting while preserving all undelivered records on Watch.
    @discardableResult
    public func setDeliveryPaused(_ paused: Bool) -> Bool {
        do {
            let snapshot = try store.setDeliveryPaused(paused)
            applySnapshot(snapshot)
            errorMessage = nil
            if !paused && isConnected {
                _ = flushPendingDeliveries()
            }
            return true
        } catch {
            errorMessage = Self.displayError(for: error)
            return false
        }
    }

    /// Updates connection & pairing epoch. Unpairing or switching to a new paired phone permanently
    /// blocks old pending records from ever being replayed to the new/unpaired device.
    public func updateConnectionState(connected: Bool, pairedDeviceEpochId: String?) {
        do {
            let snapshot = try store.updatePairingEpoch(pairedDeviceEpochId)
            applySnapshot(snapshot)
            isConnected = connected
            errorMessage = nil
            if connected && !isDeliveryPaused {
                _ = flushPendingDeliveries()
            }
        } catch {
            errorMessage = Self.displayError(for: error)
        }
    }

    private func bindTransport() {
        guard let transport else { return }
        transport.onAckReceived = { [weak self] ack in
            Task { @MainActor in
                _ = self?.receiveAck(ack)
            }
        }
        transport.onConnectionStateChanged = { [weak self] connected, epochId in
            Task { @MainActor in
                self?.updateConnectionState(connected: connected, pairedDeviceEpochId: epochId)
            }
        }
        transport.activate()
    }

    private func applySnapshot(_ snapshot: WatchCoffeeOutboxSnapshot) {
        operations = snapshot.operations
        activePairedDeviceEpochId = snapshot.activePairedDeviceEpochId
        isDeliveryPaused = snapshot.isDeliveryPaused
    }

    private static func displayError(for error: Error) -> String {
        switch error {
        case WatchCoffeeError.unpairedCannotRecord:
            return "未配对手机，暂不可记录"
        case WatchCoffeeError.invalidDose:
            return "剂量需要填写大于 0 的整数"
        case WatchCoffeeError.diskWriteFailed(let msg):
            return msg
        case WatchCoffeeError.storageUnavailable(let msg):
            return msg
        case WatchCoffeeError.operationNotFound:
            return "未找到该条手表记录"
        default:
            return "手表记录失败，请重试"
        }
    }
}
