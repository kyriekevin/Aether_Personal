import Foundation

public enum ReceiptStatus: String, Sendable, Equatable, Codable {
    case savedLocally = "saved_locally"

    public var displayTitle: String {
        switch self {
        case .savedLocally:
            return "已存本机"
        }
    }
}

public struct TimelineEntry: Identifiable, Sendable, Equatable, Hashable {
    public let id: UUID
    public let captureId: UUID
    public let requestId: String
    public let rawText: String
    public let summary: String
    public let occurredAt: Date
    public let originalTimeZoneId: String
    public let originalUtcOffsetSeconds: Int
    public let receivedAt: Date
    public let receiptStatus: ReceiptStatus

    public init(
        id: UUID,
        captureId: UUID,
        requestId: String,
        rawText: String,
        summary: String,
        occurredAt: Date,
        originalTimeZoneId: String,
        originalUtcOffsetSeconds: Int,
        receivedAt: Date,
        receiptStatus: ReceiptStatus
    ) {
        self.id = id
        self.captureId = captureId
        self.requestId = requestId
        self.rawText = rawText
        self.summary = summary
        self.occurredAt = occurredAt
        self.originalTimeZoneId = originalTimeZoneId
        self.originalUtcOffsetSeconds = originalUtcOffsetSeconds
        self.receivedAt = receivedAt
        self.receiptStatus = receiptStatus
    }
}

public struct SaveReceipt: Sendable, Equatable {
    public let receiptId: UUID
    public let entry: TimelineEntry
    public let wasDeduplicated: Bool

    public init(receiptId: UUID, entry: TimelineEntry, wasDeduplicated: Bool) {
        self.receiptId = receiptId
        self.entry = entry
        self.wasDeduplicated = wasDeduplicated
    }
}

public enum TimelineStoreError: Error, Sendable, Equatable {
    case emptyInput
    case diskWriteFailed(String)
    case storageUnavailable(String)
}

public protocol TimelineClock: Sendable {
    func now() -> Date
    func currentTimeZone() -> TimeZone
}

public struct SystemTimelineClock: TimelineClock {
    public init() {}
    public func now() -> Date { Date() }
    public func currentTimeZone() -> TimeZone { TimeZone.current }
}

public final class WriteFaultInjector: @unchecked Sendable {
    private let lock = NSLock()
    private var remainingFailures: Int

    public init(remainingFailures: Int = 0) {
        self.remainingFailures = max(0, remainingFailures)
    }

    public func armFailures(_ count: Int) {
        lock.lock()
        defer { lock.unlock() }
        remainingFailures = max(0, count)
    }

    public func consumeFailureIfArmed() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard remainingFailures > 0 else { return false }
        remainingFailures -= 1
        return true
    }
}

public protocol TimelineStore: Sendable {
    func saveCapture(rawText: String, requestId: String) throws -> SaveReceipt
    func fetchEntries() throws -> [TimelineEntry]
    func fetchEntry(id: UUID) throws -> TimelineEntry?
}
