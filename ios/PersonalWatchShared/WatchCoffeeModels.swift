import Foundation

/// Shared WatchConnectivity wire & applicationContext keys used by Watch and iPhone.
public enum WatchCoffeeWireKey {
    public static let kind = "kind"
    public static let kindOperation = "watch_coffee_op"
    public static let kindAck = "watch_coffee_ack"
    public static let protocolVersion = "protocolVersion"
    public static let operationId = "operationId"
    public static let pairedDeviceEpochId = "pairedDeviceEpochId"
    public static let pairingEpochId = "pairingEpochId"
    public static let occurredAtMs = "occurredAtMs"
    public static let occurredTimeZoneId = "occurredTimeZoneId"
    public static let occurredUtcOffsetSeconds = "occurredUtcOffsetSeconds"
    public static let localEventDayISO = "localEventDayISO"
    public static let status = "status"
    public static let phoneLogId = "phoneLogId"
    public static let wasDeduplicated = "wasDeduplicated"
    public static let confirmedAtMs = "confirmedAtMs"
}

/// Protocol constants and helpers shared by the watchOS app and iOS receiver.
public enum WatchCoffeeProtocol {
    public static let version: Int = 1
    public static let requestIdPrefix: String = "watch-coffee:"

    /// Stable PA-06 `quick_coffee_logs.request_id` derived from a Watch operation ID.
    public static func quickCoffeeRequestId(for operationId: UUID) -> String {
        "\(requestIdPrefix)\(operationId.uuidString.lowercased())"
    }

    public static func isWatchRequestId(_ requestId: String) -> Bool {
        requestId.hasPrefix(requestIdPrefix)
    }

    public static func operationId(fromRequestId requestId: String) -> UUID? {
        guard isWatchRequestId(requestId) else { return nil }
        return UUID(uuidString: String(requestId.dropFirst(requestIdPrefix.count)))
    }
}

/// Lifecycle state of one Watch-initiated coffee capture operation.
public enum WatchCoffeeOperationState: String, Codable, Sendable, Equatable {
    case pendingOnWatch = "pending_on_watch"
    case deliveredToPhone = "delivered_to_phone"
    case unpairedBlocked = "unpaired_blocked"

    public var displayTitle: String {
        switch self {
        case .pendingOnWatch:
            return "已存手表 · 待送达"
        case .deliveredToPhone:
            return "已到手机"
        case .unpairedBlocked:
            return "已解除配对 · 未外发"
        }
    }
}

/// One Watch one-tap coffee operation persisted in the Watch local outbox.
/// Each tap generates its own stable `operationId` bound to the active `pairedDeviceEpochId`,
/// and captures both the exact occurrence instant and the Watch's local calendar day + time zone.
public struct WatchCoffeeOperation: Identifiable, Codable, Sendable, Equatable {
    public let operationId: UUID
    public let pairedDeviceEpochId: String
    public let occurredAt: Date
    public let occurredTimeZoneId: String
    public let occurredUtcOffsetSeconds: Int
    public let localEventDay: EventCalendarDay
    public var state: WatchCoffeeOperationState
    public var attemptCount: Int
    public let createdAtMs: Int64
    public var deliveredAtMs: Int64?

    public var id: UUID { operationId }

    public init(
        operationId: UUID,
        pairedDeviceEpochId: String,
        occurredAt: Date,
        occurredTimeZoneId: String,
        occurredUtcOffsetSeconds: Int,
        localEventDay: EventCalendarDay,
        state: WatchCoffeeOperationState,
        attemptCount: Int,
        createdAtMs: Int64,
        deliveredAtMs: Int64? = nil
    ) {
        self.operationId = operationId
        self.pairedDeviceEpochId = pairedDeviceEpochId
        self.occurredAt = occurredAt
        self.occurredTimeZoneId = occurredTimeZoneId
        self.occurredUtcOffsetSeconds = occurredUtcOffsetSeconds
        self.localEventDay = localEventDay
        self.state = state
        self.attemptCount = attemptCount
        self.createdAtMs = createdAtMs
        self.deliveredAtMs = deliveredAtMs
    }

    public var occurredTimeZone: EventTimeZone {
        EventTimeZone(identifier: occurredTimeZoneId, utcOffsetSeconds: occurredUtcOffsetSeconds)
    }

    public var occurredTimeText: String {
        occurredTimeZone.format(occurredAt, pattern: "HH:mm")
    }

    public var transferPayload: WatchCoffeeTransferPayload {
        WatchCoffeeTransferPayload(
            protocolVersion: WatchCoffeeProtocol.version,
            operationId: operationId,
            pairedDeviceEpochId: pairedDeviceEpochId,
            occurredAtMs: Int64((occurredAt.timeIntervalSince1970 * 1000.0).rounded()),
            occurredTimeZoneId: occurredTimeZoneId,
            occurredUtcOffsetSeconds: occurredUtcOffsetSeconds,
            localEventDayISO: localEventDay.isoString
        )
    }
}

/// Compact receipt retained in bounded per-epoch summary after an acknowledged operation is
/// cleared from the Watch outbox queue (`回执后清队列`).
public struct WatchCoffeeDeliveredReceipt: Identifiable, Codable, Sendable, Equatable {
    public let operationId: UUID
    public let pairedDeviceEpochId: String
    public let occurredAt: Date
    public let localEventDay: EventCalendarDay
    public let attemptCount: Int
    public let deliveredAtMs: Int64

    public var id: UUID { operationId }

    public init(
        operationId: UUID,
        pairedDeviceEpochId: String,
        occurredAt: Date,
        localEventDay: EventCalendarDay,
        attemptCount: Int,
        deliveredAtMs: Int64
    ) {
        self.operationId = operationId
        self.pairedDeviceEpochId = pairedDeviceEpochId
        self.occurredAt = occurredAt
        self.localEventDay = localEventDay
        self.attemptCount = attemptCount
        self.deliveredAtMs = deliveredAtMs
    }
}

/// O(1) bounded delivery summary scoped to a single paired-phone epoch.
public struct WatchCoffeeEpochDeliverySummary: Codable, Sendable, Equatable {
    public static let maxRecentReceipts = 20

    public var deliveredCount: Int
    public var lastDeliveredOperationId: UUID?
    public var lastDeliveredAtMs: Int64?
    public var recentReceipts: [WatchCoffeeDeliveredReceipt]

    public init(
        deliveredCount: Int = 0,
        lastDeliveredOperationId: UUID? = nil,
        lastDeliveredAtMs: Int64? = nil,
        recentReceipts: [WatchCoffeeDeliveredReceipt] = []
    ) {
        self.deliveredCount = deliveredCount
        self.lastDeliveredOperationId = lastDeliveredOperationId
        self.lastDeliveredAtMs = lastDeliveredAtMs
        self.recentReceipts = Array(recentReceipts.suffix(Self.maxRecentReceipts))
    }

    public mutating func record(_ receipt: WatchCoffeeDeliveredReceipt) {
        guard lastDeliveredOperationId != receipt.operationId,
              !recentReceipts.contains(where: { $0.operationId == receipt.operationId }) else {
            return
        }
        deliveredCount += 1
        lastDeliveredOperationId = receipt.operationId
        lastDeliveredAtMs = receipt.deliveredAtMs
        recentReceipts.append(receipt)
        if recentReceipts.count > Self.maxRecentReceipts {
            recentReceipts.removeFirst(recentReceipts.count - Self.maxRecentReceipts)
        }
    }
}

/// Wire payload sent from Watch to iPhone over WatchConnectivity (`transferUserInfo` / `sendMessage`).
public struct WatchCoffeeTransferPayload: Codable, Sendable, Equatable {
    public let protocolVersion: Int
    public let operationId: UUID
    public let pairedDeviceEpochId: String
    public let occurredAtMs: Int64
    public let occurredTimeZoneId: String
    public let occurredUtcOffsetSeconds: Int
    public let localEventDayISO: String

    public init(
        protocolVersion: Int = WatchCoffeeProtocol.version,
        operationId: UUID,
        pairedDeviceEpochId: String,
        occurredAtMs: Int64,
        occurredTimeZoneId: String,
        occurredUtcOffsetSeconds: Int,
        localEventDayISO: String
    ) {
        self.protocolVersion = protocolVersion
        self.operationId = operationId
        self.pairedDeviceEpochId = pairedDeviceEpochId
        self.occurredAtMs = occurredAtMs
        self.occurredTimeZoneId = occurredTimeZoneId
        self.occurredUtcOffsetSeconds = occurredUtcOffsetSeconds
        self.localEventDayISO = localEventDayISO
    }

    public var occurredAt: Date {
        Date(timeIntervalSince1970: Double(occurredAtMs) / 1000.0)
    }

    public var localEventDay: EventCalendarDay? {
        EventCalendarDay(strictISOString: localEventDayISO)
    }

    public var occurredTimeZone: EventTimeZone {
        EventTimeZone(identifier: occurredTimeZoneId, utcOffsetSeconds: occurredUtcOffsetSeconds)
    }

    /// Property-list safe dictionary for `WCSession.transferUserInfo` / `sendMessage`.
    public func toUserInfoDictionary() -> [String: Any] {
        [
            WatchCoffeeWireKey.kind: WatchCoffeeWireKey.kindOperation,
            WatchCoffeeWireKey.protocolVersion: protocolVersion,
            WatchCoffeeWireKey.operationId: operationId.uuidString,
            WatchCoffeeWireKey.pairedDeviceEpochId: pairedDeviceEpochId,
            WatchCoffeeWireKey.occurredAtMs: occurredAtMs,
            WatchCoffeeWireKey.occurredTimeZoneId: occurredTimeZoneId,
            WatchCoffeeWireKey.occurredUtcOffsetSeconds: occurredUtcOffsetSeconds,
            WatchCoffeeWireKey.localEventDayISO: localEventDayISO
        ]
    }

    public static func fromUserInfoDictionary(_ dict: [String: Any]) -> WatchCoffeeTransferPayload? {
        guard (dict[WatchCoffeeWireKey.kind] as? String) == WatchCoffeeWireKey.kindOperation,
              let protocolVersion = dict[WatchCoffeeWireKey.protocolVersion] as? Int,
              let opIdStr = dict[WatchCoffeeWireKey.operationId] as? String,
              let operationId = UUID(uuidString: opIdStr),
              let pairedEpoch = dict[WatchCoffeeWireKey.pairedDeviceEpochId] as? String,
              let occurredAtMs = (dict[WatchCoffeeWireKey.occurredAtMs] as? NSNumber)?.int64Value,
              let tzId = dict[WatchCoffeeWireKey.occurredTimeZoneId] as? String,
              let utcOffset = (dict[WatchCoffeeWireKey.occurredUtcOffsetSeconds] as? NSNumber)?.intValue,
              let dayISO = dict[WatchCoffeeWireKey.localEventDayISO] as? String else {
            return nil
        }
        return WatchCoffeeTransferPayload(
            protocolVersion: protocolVersion,
            operationId: operationId,
            pairedDeviceEpochId: pairedEpoch,
            occurredAtMs: occurredAtMs,
            occurredTimeZoneId: tzId,
            occurredUtcOffsetSeconds: utcOffset,
            localEventDayISO: dayISO
        )
    }
}

public enum WatchCoffeeAckStatus: String, Codable, Sendable, Equatable {
    case confirmed
    case rejectedPairingMismatch = "rejected_pairing_mismatch"
    case rejectedInvalidPayload = "rejected_invalid_payload"
}

/// Acknowledgement returned from iPhone back to Watch after durable local persistence.
public struct WatchCoffeeAck: Codable, Sendable, Equatable {
    public let protocolVersion: Int
    public let operationId: UUID
    public let pairedDeviceEpochId: String
    public let status: WatchCoffeeAckStatus
    public let phoneLogId: UUID?
    public let wasDeduplicated: Bool
    public let confirmedAtMs: Int64

    public init(
        protocolVersion: Int = WatchCoffeeProtocol.version,
        operationId: UUID,
        pairedDeviceEpochId: String,
        status: WatchCoffeeAckStatus,
        phoneLogId: UUID?,
        wasDeduplicated: Bool,
        confirmedAtMs: Int64
    ) {
        self.protocolVersion = protocolVersion
        self.operationId = operationId
        self.pairedDeviceEpochId = pairedDeviceEpochId
        self.status = status
        self.phoneLogId = phoneLogId
        self.wasDeduplicated = wasDeduplicated
        self.confirmedAtMs = confirmedAtMs
    }

    public func toUserInfoDictionary() -> [String: Any] {
        var dict: [String: Any] = [
            WatchCoffeeWireKey.kind: WatchCoffeeWireKey.kindAck,
            WatchCoffeeWireKey.protocolVersion: protocolVersion,
            WatchCoffeeWireKey.operationId: operationId.uuidString,
            WatchCoffeeWireKey.pairedDeviceEpochId: pairedDeviceEpochId,
            WatchCoffeeWireKey.status: status.rawValue,
            WatchCoffeeWireKey.wasDeduplicated: wasDeduplicated,
            WatchCoffeeWireKey.confirmedAtMs: confirmedAtMs
        ]
        if let phoneLogId {
            dict[WatchCoffeeWireKey.phoneLogId] = phoneLogId.uuidString
        }
        return dict
    }

    public static func fromUserInfoDictionary(_ dict: [String: Any]) -> WatchCoffeeAck? {
        guard (dict[WatchCoffeeWireKey.kind] as? String) == WatchCoffeeWireKey.kindAck,
              let protocolVersion = dict[WatchCoffeeWireKey.protocolVersion] as? Int,
              let opIdStr = dict[WatchCoffeeWireKey.operationId] as? String,
              let operationId = UUID(uuidString: opIdStr),
              let pairedEpoch = dict[WatchCoffeeWireKey.pairedDeviceEpochId] as? String,
              let statusRaw = dict[WatchCoffeeWireKey.status] as? String,
              let status = WatchCoffeeAckStatus(rawValue: statusRaw),
              let wasDeduplicated = dict[WatchCoffeeWireKey.wasDeduplicated] as? Bool,
              let confirmedAtMs = (dict[WatchCoffeeWireKey.confirmedAtMs] as? NSNumber)?.int64Value else {
            return nil
        }
        let phoneLogId = (dict[WatchCoffeeWireKey.phoneLogId] as? String).flatMap(UUID.init(uuidString:))
        return WatchCoffeeAck(
            protocolVersion: protocolVersion,
            operationId: operationId,
            pairedDeviceEpochId: pairedEpoch,
            status: status,
            phoneLogId: phoneLogId,
            wasDeduplicated: wasDeduplicated,
            confirmedAtMs: confirmedAtMs
        )
    }
}

/// Persisted snapshot of the Watch outbox container.
/// Acknowledged operations are removed from `operations` (`回执后清队列`) and summarized in
/// bounded per-epoch `deliveredSummariesByEpoch` so the persisted JSON stays O(1) bounded.
public struct WatchCoffeeOutboxSnapshot: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 2

    public let schemaVersion: Int
    public var activePairedDeviceEpochId: String?
    public var isDeliveryPaused: Bool
    public var operations: [WatchCoffeeOperation]
    public var deliveredSummariesByEpoch: [String: WatchCoffeeEpochDeliverySummary]

    public init(
        schemaVersion: Int = WatchCoffeeOutboxSnapshot.currentSchemaVersion,
        activePairedDeviceEpochId: String? = nil,
        isDeliveryPaused: Bool = false,
        operations: [WatchCoffeeOperation] = [],
        deliveredSummariesByEpoch: [String: WatchCoffeeEpochDeliverySummary] = [:]
    ) {
        self.schemaVersion = schemaVersion
        self.activePairedDeviceEpochId = activePairedDeviceEpochId
        self.isDeliveryPaused = isDeliveryPaused
        self.operations = operations
        self.deliveredSummariesByEpoch = deliveredSummariesByEpoch
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case activePairedDeviceEpochId
        case isDeliveryPaused
        case operations
        case deliveredSummariesByEpoch
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        self.activePairedDeviceEpochId = try container.decodeIfPresent(String.self, forKey: .activePairedDeviceEpochId)
        self.isDeliveryPaused = try container.decodeIfPresent(Bool.self, forKey: .isDeliveryPaused) ?? false
        let rawOperations = try container.decodeIfPresent([WatchCoffeeOperation].self, forKey: .operations) ?? []
        var summaries = try container.decodeIfPresent(
            [String: WatchCoffeeEpochDeliverySummary].self,
            forKey: .deliveredSummariesByEpoch
        ) ?? [:]

        // Migrate any v1 delivered rows out of `operations` into bounded per-epoch summaries.
        var activeOperations: [WatchCoffeeOperation] = []
        activeOperations.reserveCapacity(rawOperations.count)
        for op in rawOperations {
            if op.state == .deliveredToPhone {
                var summary = summaries[op.pairedDeviceEpochId] ?? WatchCoffeeEpochDeliverySummary()
                summary.record(
                    WatchCoffeeDeliveredReceipt(
                        operationId: op.operationId,
                        pairedDeviceEpochId: op.pairedDeviceEpochId,
                        occurredAt: op.occurredAt,
                        localEventDay: op.localEventDay,
                        attemptCount: op.attemptCount,
                        deliveredAtMs: op.deliveredAtMs ?? op.createdAtMs
                    )
                )
                summaries[op.pairedDeviceEpochId] = summary
            } else {
                activeOperations.append(op)
            }
        }
        self.schemaVersion = max(decodedVersion, Self.currentSchemaVersion)
        self.operations = activeOperations
        self.deliveredSummariesByEpoch = summaries
    }

    public var pendingOperations: [WatchCoffeeOperation] {
        operations.filter { $0.state == .pendingOnWatch }
    }

    public var unpairedBlockedOperations: [WatchCoffeeOperation] {
        operations.filter { $0.state == .unpairedBlocked }
    }

    public var activeEpochSummary: WatchCoffeeEpochDeliverySummary? {
        guard let epoch = activePairedDeviceEpochId, !epoch.isEmpty else { return nil }
        return deliveredSummariesByEpoch[epoch]
    }

    public var activeDeliveredCount: Int {
        activeEpochSummary?.deliveredCount ?? 0
    }

    public var activeRecentDeliveredReceipts: [WatchCoffeeDeliveredReceipt] {
        activeEpochSummary?.recentReceipts ?? []
    }
}

public enum WatchCoffeeError: Error, Sendable, Equatable {
    case unpairedCannotRecord
    case diskWriteFailed(String)
    case storageUnavailable(String)
    case operationNotFound
}
