import Foundation

/// Persistent Watch-side outbox store. Every tap is durably written atomically with complete file
/// protection BEFORE the Watch UI reports "已存手表 · 待送达", so killing the Watch process never
/// loses a pending coffee capture.
public final class WatchCoffeeOutboxStore: @unchecked Sendable {
    public let storageURL: URL
    private let clock: any TimelineClock
    private let faultInjector: WriteFaultInjector
    private let lock = NSLock()
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(
        storageURL: URL,
        clock: any TimelineClock = SystemTimelineClock(),
        faultInjector: WriteFaultInjector = WriteFaultInjector()
    ) throws {
        self.storageURL = storageURL
        self.clock = clock
        self.faultInjector = faultInjector

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .millisecondsSince1970
        self.encoder = encoder

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        self.decoder = decoder

        let directory = storageURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.complete]
        )
    }

    public static func defaultStorageURL() throws -> URL {
        guard let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first else {
            throw WatchCoffeeError.storageUnavailable("手表本地目录不可用")
        }
        return appSupport
            .appendingPathComponent("PersonalWatch", isDirectory: true)
            .appendingPathComponent("watch-coffee-outbox.json")
    }

    public func loadSnapshot() throws -> WatchCoffeeOutboxSnapshot {
        try lock.withLock {
            try readSnapshotLocked()
        }
    }

    /// Updates the active paired phone epoch.
    /// - If `newEpochId` is nil (unpaired) OR differs from an existing pending operation's
    ///   `pairedDeviceEpochId` (re-paired to a different phone), all pending operations bound to
    ///   the prior epoch transition immediately to `.unpairedBlocked` and are NEVER replayed.
    @discardableResult
    public func updatePairingEpoch(_ newEpochId: String?) throws -> WatchCoffeeOutboxSnapshot {
        let normalized = newEpochId?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedEpoch = (normalized?.isEmpty == true) ? nil : normalized

        return try lock.withLock {
            var snapshot = try readSnapshotLocked()
            var changed = snapshot.activePairedDeviceEpochId != resolvedEpoch
            snapshot.activePairedDeviceEpochId = resolvedEpoch

            for index in snapshot.operations.indices where snapshot.operations[index].state == .pendingOnWatch {
                if resolvedEpoch == nil || snapshot.operations[index].pairedDeviceEpochId != resolvedEpoch {
                    snapshot.operations[index].state = .unpairedBlocked
                    changed = true
                }
            }

            if changed {
                try writeSnapshotLocked(snapshot)
            }
            return snapshot
        }
    }

    /// Persists the explicit rollback toggle (`回退：停止传递，保留未送达记录`).
    @discardableResult
    public func setDeliveryPaused(_ paused: Bool) throws -> WatchCoffeeOutboxSnapshot {
        try lock.withLock {
            var snapshot = try readSnapshotLocked()
            if snapshot.isDeliveryPaused != paused {
                snapshot.isDeliveryPaused = paused
                try writeSnapshotLocked(snapshot)
            }
            return snapshot
        }
    }

    /// Persists a brand-new Watch coffee tap as `.pendingOnWatch`.
    /// Captures the Watch's occurrence instant, local time zone, and local calendar day.
    public func enqueueTap(
        operationId: UUID = UUID(),
        caffeineMg: Int? = nil
    ) throws -> WatchCoffeeOperation {
        if let caffeineMg, caffeineMg <= 0 {
            throw WatchCoffeeError.invalidDose
        }
        return try lock.withLock {
            var snapshot = try readSnapshotLocked()
            guard let epochId = snapshot.activePairedDeviceEpochId, !epochId.isEmpty else {
                throw WatchCoffeeError.unpairedCannotRecord
            }
            if let existing = snapshot.operations.first(where: { $0.operationId == operationId }) {
                return existing
            }
            let now = clock.now()
            let tz = clock.currentTimeZone()
            let occurredZone = EventTimeZone(timeZone: tz, at: now)
            let localDay = EventCalendarDay(date: now, timeZone: tz)
            let createdAtMs = Int64((now.timeIntervalSince1970 * 1000.0).rounded())

            let operation = WatchCoffeeOperation(
                operationId: operationId,
                pairedDeviceEpochId: epochId,
                occurredAt: now,
                occurredTimeZoneId: occurredZone.identifier,
                occurredUtcOffsetSeconds: occurredZone.utcOffsetSeconds,
                localEventDay: localDay,
                caffeineMg: caffeineMg,
                state: .pendingOnWatch,
                attemptCount: 0,
                createdAtMs: createdAtMs,
                deliveredAtMs: nil
            )
            snapshot.operations.append(operation)
            try writeSnapshotLocked(snapshot)
            return operation
        }
    }

    /// Increments the persisted delivery attempt counter for a still-pending operation.
    @discardableResult
    public func recordDeliveryAttempt(operationId: UUID) throws -> WatchCoffeeOperation {
        try lock.withLock {
            var snapshot = try readSnapshotLocked()
            guard let index = snapshot.operations.firstIndex(where: { $0.operationId == operationId }) else {
                throw WatchCoffeeError.operationNotFound
            }
            guard snapshot.operations[index].state == .pendingOnWatch else {
                return snapshot.operations[index]
            }
            snapshot.operations[index].attemptCount += 1
            try writeSnapshotLocked(snapshot)
            return snapshot.operations[index]
        }
    }

    /// Applies an acknowledgement returned by iPhone.
    /// - `.confirmed` transitions the matching pending operation to `.deliveredToPhone` and clears
    ///   it from `pendingOperations`.
    /// - `.rejectedPairingMismatch` transitions it to `.unpairedBlocked` so it stops retrying.
    @discardableResult
    public func applyAck(_ ack: WatchCoffeeAck) throws -> WatchCoffeeOperation? {
        try lock.withLock {
            var snapshot = try readSnapshotLocked()
            guard let index = snapshot.operations.firstIndex(where: { $0.operationId == ack.operationId }) else {
                return nil
            }
            var op = snapshot.operations[index]
            guard op.pairedDeviceEpochId == ack.pairedDeviceEpochId else {
                return op
            }
            switch ack.status {
            case .confirmed:
                guard op.state == .pendingOnWatch else {
                    return op
                }
                op.state = .deliveredToPhone
                op.deliveredAtMs = ack.confirmedAtMs
                snapshot.operations[index] = op
                try writeSnapshotLocked(snapshot)
                return op
            case .rejectedPairingMismatch:
                guard op.state == .pendingOnWatch else {
                    return op
                }
                op.state = .unpairedBlocked
                snapshot.operations[index] = op
                try writeSnapshotLocked(snapshot)
                return op
            case .rejectedInvalidPayload:
                return op
            }
        }
    }

    /// Returns only pending operations bound to the CURRENT active pairing epoch.
    public func deliverablePendingOperations() throws -> [WatchCoffeeOperation] {
        try lock.withLock {
            let snapshot = try readSnapshotLocked()
            guard !snapshot.isDeliveryPaused,
                  let activeEpoch = snapshot.activePairedDeviceEpochId,
                  !activeEpoch.isEmpty else {
                return []
            }
            return snapshot.operations.filter {
                $0.state == .pendingOnWatch && $0.pairedDeviceEpochId == activeEpoch
            }
        }
    }

    // MARK: - Private Locked Helpers

    private func readSnapshotLocked() throws -> WatchCoffeeOutboxSnapshot {
        let fm = FileManager.default
        guard fm.fileExists(atPath: storageURL.path) else {
            return WatchCoffeeOutboxSnapshot()
        }
        do {
            let data = try Data(contentsOf: storageURL)
            if data.isEmpty {
                return WatchCoffeeOutboxSnapshot()
            }
            return try decoder.decode(WatchCoffeeOutboxSnapshot.self, from: data)
        } catch {
            throw WatchCoffeeError.storageUnavailable("无法读取手表本地队列：\(error.localizedDescription)")
        }
    }

    private func writeSnapshotLocked(_ snapshot: WatchCoffeeOutboxSnapshot) throws {
        if faultInjector.consumeFailureIfArmed() {
            throw WatchCoffeeError.diskWriteFailed("手表本地保存失败（模拟故障），请重试")
        }
        do {
            let data = try encoder.encode(snapshot)
            try data.write(to: storageURL, options: [.atomic, .completeFileProtection])
        } catch {
            throw WatchCoffeeError.diskWriteFailed("手表本地保存失败：\(error.localizedDescription)")
        }
    }
}
