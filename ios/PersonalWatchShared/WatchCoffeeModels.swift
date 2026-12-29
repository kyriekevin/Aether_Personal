import Foundation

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
    public let caffeineMg: Int?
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
        caffeineMg: Int? = nil,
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
        self.caffeineMg = caffeineMg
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
            localEventDayISO: localEventDay.isoString,
            caffeineMg: caffeineMg
        )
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
    public let caffeineMg: Int?

    public init(
        protocolVersion: Int = WatchCoffeeProtocol.version,
        operationId: UUID,
        pairedDeviceEpochId: String,
        occurredAtMs: Int64,
        occurredTimeZoneId: String,
        occurredUtcOffsetSeconds: Int,
        localEventDayISO: String,
        caffeineMg: Int? = nil
    ) {
        self.protocolVersion = protocolVersion
        self.operationId = operationId
        self.pairedDeviceEpochId = pairedDeviceEpochId
        self.occurredAtMs = occurredAtMs
        self.occurredTimeZoneId = occurredTimeZoneId
        self.occurredUtcOffsetSeconds = occurredUtcOffsetSeconds
        self.localEventDayISO = localEventDayISO
        self.caffeineMg = caffeineMg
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
        var dict: [String: Any] = [
            "kind": "watch_coffee_op",
            "protocolVersion": protocolVersion,
            "operationId": operationId.uuidString,
            "pairedDeviceEpochId": pairedDeviceEpochId,
            "occurredAtMs": occurredAtMs,
            "occurredTimeZoneId": occurredTimeZoneId,
            "occurredUtcOffsetSeconds": occurredUtcOffsetSeconds,
            "localEventDayISO": localEventDayISO
        ]
        if let caffeineMg {
            dict["caffeineMg"] = caffeineMg
        }
        return dict
    }

    public static func fromUserInfoDictionary(_ dict: [String: Any]) -> WatchCoffeeTransferPayload? {
        guard (dict["kind"] as? String) == "watch_coffee_op",
              let protocolVersion = dict["protocolVersion"] as? Int,
              let opIdStr = dict["operationId"] as? String,
              let operationId = UUID(uuidString: opIdStr),
              let pairedEpoch = dict["pairedDeviceEpochId"] as? String,
              let occurredAtMs = (dict["occurredAtMs"] as? NSNumber)?.int64Value,
              let tzId = dict["occurredTimeZoneId"] as? String,
              let utcOffset = (dict["occurredUtcOffsetSeconds"] as? NSNumber)?.intValue,
              let dayISO = dict["localEventDayISO"] as? String else {
            return nil
        }
        let caffeineMg = (dict["caffeineMg"] as? NSNumber)?.intValue
        return WatchCoffeeTransferPayload(
            protocolVersion: protocolVersion,
            operationId: operationId,
            pairedDeviceEpochId: pairedEpoch,
            occurredAtMs: occurredAtMs,
            occurredTimeZoneId: tzId,
            occurredUtcOffsetSeconds: utcOffset,
            localEventDayISO: dayISO,
            caffeineMg: caffeineMg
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
            "kind": "watch_coffee_ack",
            "protocolVersion": protocolVersion,
            "operationId": operationId.uuidString,
            "pairedDeviceEpochId": pairedDeviceEpochId,
            "status": status.rawValue,
            "wasDeduplicated": wasDeduplicated,
            "confirmedAtMs": confirmedAtMs
        ]
        if let phoneLogId {
            dict["phoneLogId"] = phoneLogId.uuidString
        }
        return dict
    }

    public static func fromUserInfoDictionary(_ dict: [String: Any]) -> WatchCoffeeAck? {
        guard (dict["kind"] as? String) == "watch_coffee_ack",
              let protocolVersion = dict["protocolVersion"] as? Int,
              let opIdStr = dict["operationId"] as? String,
              let operationId = UUID(uuidString: opIdStr),
              let pairedEpoch = dict["pairedDeviceEpochId"] as? String,
              let statusRaw = dict["status"] as? String,
              let status = WatchCoffeeAckStatus(rawValue: statusRaw),
              let wasDeduplicated = dict["wasDeduplicated"] as? Bool,
              let confirmedAtMs = (dict["confirmedAtMs"] as? NSNumber)?.int64Value else {
            return nil
        }
        let phoneLogId = (dict["phoneLogId"] as? String).flatMap(UUID.init(uuidString:))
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
public struct WatchCoffeeOutboxSnapshot: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    public let schemaVersion: Int
    public var activePairedDeviceEpochId: String?
    public var isDeliveryPaused: Bool
    public var operations: [WatchCoffeeOperation]

    public init(
        schemaVersion: Int = WatchCoffeeOutboxSnapshot.currentSchemaVersion,
        activePairedDeviceEpochId: String? = nil,
        isDeliveryPaused: Bool = false,
        operations: [WatchCoffeeOperation] = []
    ) {
        self.schemaVersion = schemaVersion
        self.activePairedDeviceEpochId = activePairedDeviceEpochId
        self.isDeliveryPaused = isDeliveryPaused
        self.operations = operations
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
}

public enum WatchCoffeeError: Error, Sendable, Equatable {
    case unpairedCannotRecord
    case invalidDose
    case diskWriteFailed(String)
    case storageUnavailable(String)
    case operationNotFound
}
