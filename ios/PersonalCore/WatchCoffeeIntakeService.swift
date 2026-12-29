import Foundation

/// iPhone-side receiver for Apple Watch coffee captures.
/// Reuses PA-06 `WatchCoffeeIntakeStore` (`quick_coffee_logs`) without creating duplicate tables.
public final class WatchCoffeeIntakeService: @unchecked Sendable {
    private let store: any WatchCoffeeIntakeStore
    private let clock: any TimelineClock
    private let lock = NSLock()
    private var _expectedPairedDeviceEpochId: String?

    public init(
        store: any WatchCoffeeIntakeStore,
        clock: any TimelineClock = SystemTimelineClock(),
        expectedPairedDeviceEpochId: String? = nil
    ) {
        self.store = store
        self.clock = clock
        self._expectedPairedDeviceEpochId = expectedPairedDeviceEpochId
    }

    public var expectedPairedDeviceEpochId: String? {
        get { lock.withLock { _expectedPairedDeviceEpochId } }
        set { lock.withLock { _expectedPairedDeviceEpochId = newValue } }
    }

    public func receive(_ payload: WatchCoffeeTransferPayload) throws -> WatchCoffeeAck {
        let nowMs = Int64((clock.now().timeIntervalSince1970 * 1000.0).rounded())

        guard payload.protocolVersion == WatchCoffeeProtocol.version,
              let localDay = payload.localEventDay,
              !payload.pairedDeviceEpochId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return WatchCoffeeAck(
                operationId: payload.operationId,
                pairedDeviceEpochId: payload.pairedDeviceEpochId,
                status: .rejectedInvalidPayload,
                phoneLogId: nil,
                wasDeduplicated: false,
                confirmedAtMs: nowMs
            )
        }

        if let expectedEpoch = expectedPairedDeviceEpochId, expectedEpoch != payload.pairedDeviceEpochId {
            return WatchCoffeeAck(
                operationId: payload.operationId,
                pairedDeviceEpochId: payload.pairedDeviceEpochId,
                status: .rejectedPairingMismatch,
                phoneLogId: nil,
                wasDeduplicated: false,
                confirmedAtMs: nowMs
            )
        }

        // Stable idempotent request ID derived directly from Watch's `operationId`.
        // Reuses PA-06 `quick_coffee_logs.request_id UNIQUE` so retried deliveries after dropped
        // acknowledgements never create a second cup.
        let requestId = WatchCoffeeProtocol.quickCoffeeRequestId(for: payload.operationId)
        let receipt = try store.recordQuickCoffee(
            requestId: requestId,
            caffeineMg: payload.caffeineMg,
            occurredAt: payload.occurredAt,
            originalTimeZone: payload.occurredTimeZone,
            occurredDay: localDay
        )

        return WatchCoffeeAck(
            operationId: payload.operationId,
            pairedDeviceEpochId: payload.pairedDeviceEpochId,
            status: .confirmed,
            phoneLogId: receipt.log.id,
            wasDeduplicated: receipt.wasDeduplicated,
            confirmedAtMs: nowMs
        )
    }
}
