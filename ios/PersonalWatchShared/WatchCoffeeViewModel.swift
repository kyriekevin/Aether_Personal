import Foundation
import Observation

/// Watch-side view model managing one-tap local coffee capture, persistent outbox restoration,
/// delivery pause rollback, pairing-epoch isolation, and iPhone receipt acknowledgement.
@MainActor
@Observable
public final class WatchCoffeeViewModel {
    public private(set) var operations: [WatchCoffeeOperation] = []
    public private(set) var deliveredSummariesByEpoch: [String: WatchCoffeeEpochDeliverySummary] = [:]
    public private(set) var activePairedDeviceEpochId: String?
    public private(set) var isConnected: Bool = false
    public private(set) var isDeliveryPaused: Bool = false
    public private(set) var lastOperationId: UUID?
    public private(set) var errorMessage: String?

    private let store: WatchCoffeeOutboxStore
    private let transport: (any WatchCoffeeOutboundTransport)?
    private let flushDedupWindow: Duration
    private let continuousClock = ContinuousClock()
    private var isFlushing: Bool = false
    private var recentFlushTimestamps: [UUID: ContinuousClock.Instant] = [:]

    public init(
        store: WatchCoffeeOutboxStore,
        transport: (any WatchCoffeeOutboundTransport)? = nil,
        initialPairingEpochId: String? = nil,
        initiallyConnected: Bool = false,
        flushDedupWindow: Duration = .milliseconds(1_500)
    ) {
        self.store = store
        self.transport = transport
        self.flushDedupWindow = flushDedupWindow
        self.isConnected = transport?.isConnected ?? initiallyConnected

        let hadPersistedSnapshot = store.hasPersistedSnapshot
        if let snapshot = try? store.loadSnapshot() {
            applySnapshot(snapshot)
        }
        // Only seed an initial pairing epoch on a brand-new store that has no persisted file yet;
        // NEVER overwrite a persisted `nil` unpaired state back to paired on cold relaunch.
        if !hadPersistedSnapshot,
           let initialEpoch = initialPairingEpochId ?? transport?.activePairedDeviceEpochId,
           !initialEpoch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if let updated = try? store.updatePairingEpoch(initialEpoch) {
                applySnapshot(updated)
            }
        }
        transport?.setOutboundTransfersSuspended(isDeliveryPaused)
        bindTransport()
    }

    public var pendingOperations: [WatchCoffeeOperation] {
        operations.filter { $0.state == .pendingOnWatch }
    }

    public var unpairedBlockedOperations: [WatchCoffeeOperation] {
        operations.filter { $0.state == .unpairedBlocked }
    }

    /// Recent delivered receipts strictly scoped to the CURRENT `activePairedDeviceEpochId`.
    /// Re-pairing to a new phone starts at 0 and never displays an old phone's receipts.
    public var recentDeliveredReceipts: [WatchCoffeeDeliveredReceipt] {
        guard let epoch = activePairedDeviceEpochId, !epoch.isEmpty else { return [] }
        return deliveredSummariesByEpoch[epoch]?.recentReceipts ?? []
    }

    public var pendingCount: Int { pendingOperations.count }

    /// Delivered count strictly scoped to the CURRENT `activePairedDeviceEpochId`.
    public var deliveredCount: Int {
        guard let epoch = activePairedDeviceEpochId, !epoch.isEmpty else { return 0 }
        return deliveredSummariesByEpoch[epoch]?.deliveredCount ?? 0
    }

    public var blockedCount: Int { unpairedBlockedOperations.count }

    /// Clear, everyday Chinese status pill that distinguishes local persistence vs phone receipt
    /// vs paused delivery vs unpaired hold. Never reports "已到手机" while offline or unacknowledged,
    /// and never displays a prior phone's "已到手机" after switching to a new paired phone.
    public var statusTitle: String {
        guard let activeEpoch = activePairedDeviceEpochId, !activeEpoch.isEmpty else {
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
        if let lastId = lastOperationId {
            if let lastOp = operations.first(where: { $0.operationId == lastId && $0.pairedDeviceEpochId == activeEpoch }) {
                return lastOp.state.displayTitle
            }
            if let summary = deliveredSummariesByEpoch[activeEpoch],
               summary.lastDeliveredOperationId == lastId || summary.recentReceipts.contains(where: { $0.operationId == lastId }) {
                return WatchCoffeeOperationState.deliveredToPhone.displayTitle
            }
        }
        if deliveredCount > 0 {
            return WatchCoffeeOperationState.deliveredToPhone.displayTitle
        }
        if !unpairedBlockedOperations.isEmpty {
            return "已切换配对 · 旧记录未外发"
        }
        return "点一次记一杯"
    }

    public var statusDetailText: String {
        if activePairedDeviceEpochId == nil {
            if blockedCount > 0 {
                return "解除配对前的 \(blockedCount) 条记录不会外发"
            }
            return "请在已配对 iPhone 打开 Personal 完成连接"
        }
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

    /// Called on `scenePhase == .active`: reloads persisted state and triggers a dedup-guarded flush.
    public func handleSceneBecameActive() {
        _ = reloadFromDisk()
        _ = flushPendingDeliveries(force: false)
    }

    /// Primary one-tap coffee capture on Watch:
    /// 1. Durably writes `.pendingOnWatch` to disk FIRST.
    /// 2. Updates visible Watch state ("已存手表 · 待送达").
    /// 3. Only if connected, paired, and not paused, attempts delivery via transport.
    @discardableResult
    public func tapRecordCoffee(operationId: UUID = UUID()) -> WatchCoffeeOperation? {
        do {
            let op = try store.enqueueTap(operationId: operationId)
            lastOperationId = op.operationId
            let snapshot = try store.loadSnapshot()
            applySnapshot(snapshot)
            errorMessage = nil
            if isConnected && !isDeliveryPaused {
                _ = flushPendingDeliveries(force: false)
            }
            return operations.first(where: { $0.operationId == op.operationId }) ?? op
        } catch {
            errorMessage = Self.displayError(for: error)
            return nil
        }
    }

    /// Attempts to deliver all pending operations belonging to the active pairing epoch.
    /// Strictly returns 0 without sending anything when disconnected, paused, or unpaired.
    /// Uses an in-flight + short-window dedup guard when `force == false` so simultaneous launch
    /// callbacks (`activationDidCompleteWith` + `scenePhase == .active`) never double-send or
    /// double-increment `attemptCount`.
    @discardableResult
    public func flushPendingDeliveries(force: Bool = false) -> Int {
        guard !isFlushing,
              isConnected,
              !isDeliveryPaused,
              let transport,
              let activeEpoch = activePairedDeviceEpochId,
              !activeEpoch.isEmpty else {
            return 0
        }
        guard let deliverable = try? store.deliverablePendingOperations(), !deliverable.isEmpty else {
            return 0
        }
        isFlushing = true
        defer { isFlushing = false }

        let now = continuousClock.now
        var sentCount = 0
        for op in deliverable {
            guard op.pairedDeviceEpochId == activeEpoch else { continue }
            if !force,
               let lastSent = recentFlushTimestamps[op.operationId],
               lastSent.duration(to: now) < flushDedupWindow {
                continue
            }
            recentFlushTimestamps[op.operationId] = now
            if transport.sendOperation(op.transferPayload) {
                _ = try? store.recordDeliveryAttempt(operationId: op.operationId)
                sentCount += 1
            } else {
                recentFlushTimestamps.removeValue(forKey: op.operationId)
            }
        }
        if let refreshed = try? store.loadSnapshot() {
            applySnapshot(refreshed)
        }
        return sentCount
    }

    /// Applies an ack from iPhone, cancels any remaining OS transfer for that operation,
    /// clears it from the Watch pending queue, and updates visible status.
    @discardableResult
    public func receiveAck(_ ack: WatchCoffeeAck) -> WatchCoffeeOperation? {
        transport?.cancelOutstandingTransfer(for: ack.operationId)
        recentFlushTimestamps.removeValue(forKey: ack.operationId)
        do {
            let updated = try store.applyAck(ack)
            let snapshot = try store.loadSnapshot()
            applySnapshot(snapshot)
            if let updated, updated.pairedDeviceEpochId == activePairedDeviceEpochId {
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
    /// Immediately cancels any outstanding OS `transferUserInfo` so paused records cannot leak.
    @discardableResult
    public func setDeliveryPaused(_ paused: Bool) -> Bool {
        do {
            let snapshot = try store.setDeliveryPaused(paused)
            applySnapshot(snapshot)
            transport?.setOutboundTransfersSuspended(paused)
            if paused {
                transport?.cancelOutstandingTransfers()
            }
            errorMessage = nil
            if !paused && isConnected {
                _ = flushPendingDeliveries(force: false)
            }
            return true
        } catch {
            errorMessage = Self.displayError(for: error)
            return false
        }
    }

    /// Updates live connection state without changing the persisted pairing epoch (used when
    /// companion app is installed but pairing context handshake has not arrived yet).
    public func updateReachability(_ connected: Bool) {
        isConnected = connected
        if connected && !isDeliveryPaused {
            _ = flushPendingDeliveries(force: false)
        }
    }

    /// Updates connection & pairing epoch. Unpairing or switching to a new paired phone permanently
    /// blocks old pending records from ever being replayed and cancels all outstanding OS transfers.
    public func updateConnectionState(connected: Bool, pairedDeviceEpochId: String?) {
        let previousEpoch = activePairedDeviceEpochId
        let normalizedNew = pairedDeviceEpochId?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedNew = (normalizedNew?.isEmpty == true) ? nil : normalizedNew
        let epochChanged = previousEpoch != resolvedNew

        if resolvedNew == nil || epochChanged {
            transport?.cancelOutstandingTransfers()
            recentFlushTimestamps.removeAll()
            lastOperationId = nil
        }

        do {
            let snapshot = try store.updatePairingEpoch(resolvedNew)
            applySnapshot(snapshot)
            isConnected = connected
            errorMessage = nil
            if connected && !isDeliveryPaused {
                _ = flushPendingDeliveries(force: false)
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
        transport.onReachabilityChanged = { [weak self] connected in
            Task { @MainActor in
                self?.updateReachability(connected)
            }
        }
        transport.activate()
    }

    private func applySnapshot(_ snapshot: WatchCoffeeOutboxSnapshot) {
        operations = snapshot.operations
        deliveredSummariesByEpoch = snapshot.deliveredSummariesByEpoch
        activePairedDeviceEpochId = snapshot.activePairedDeviceEpochId
        isDeliveryPaused = snapshot.isDeliveryPaused
    }

    private static func displayError(for error: Error) -> String {
        switch error {
        case WatchCoffeeError.unpairedCannotRecord:
            return "未配对手机，暂不可记录"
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
