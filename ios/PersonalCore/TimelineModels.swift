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

public enum EventDatePrecision: String, Sendable, Equatable, Codable {
    case instant
    case dateOnly = "date_only"
    case undated

    public var displayTitle: String {
        switch self {
        case .instant:
            return "具体时间"
        case .dateOnly:
            return "仅日期"
        case .undated:
            return "无日期"
        }
    }
}

public struct EventCalendarDay: Hashable, Sendable, Comparable, Codable, CustomStringConvertible {
    public let year: Int
    public let month: Int
    public let day: Int

    public init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    public init(date: Date, timeZone: TimeZone) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        self.year = components.year ?? 1970
        self.month = components.month ?? 1
        self.day = components.day ?? 1
    }

    public init?(isoString: String) {
        let parts = isoString.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3,
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              let day = Int(parts[2]),
              (1...12).contains(month),
              (1...31).contains(day) else {
            return nil
        }
        self.year = year
        self.month = month
        self.day = day
    }

    public var isoString: String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }

    public var description: String { isoString }

    public var calendarMonth: EventMonth { EventMonth(year: year, month: month) }

    public static func < (lhs: EventCalendarDay, rhs: EventCalendarDay) -> Bool {
        if lhs.year != rhs.year { return lhs.year < rhs.year }
        if lhs.month != rhs.month { return lhs.month < rhs.month }
        return lhs.day < rhs.day
    }

    /// Pure calendar arithmetic uses a fixed UTC calendar only to count days; it never becomes a stored instant.
    private static let pureCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return calendar
    }()

    public func addingDays(_ delta: Int) -> EventCalendarDay {
        let calendar = Self.pureCalendar
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        guard let base = calendar.date(from: components),
              let shifted = calendar.date(byAdding: .day, value: delta, to: base) else {
            return self
        }
        let out = calendar.dateComponents([.year, .month, .day], from: shifted)
        return EventCalendarDay(year: out.year ?? year, month: out.month ?? month, day: out.day ?? day)
    }

    /// 1 = Monday ... 7 = Sunday (ISO ordering).
    public var weekdayMondayFirst: Int {
        let calendar = Self.pureCalendar
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        guard let date = calendar.date(from: components) else { return 1 }
        let weekday = calendar.component(.weekday, from: date)
        return weekday == 1 ? 7 : weekday - 1
    }

    /// Builds a picker binding date for this calendar day in `timeZone`. Only used to present dates in UI controls.
    public func pickerDate(in timeZone: TimeZone, hour: Int = 12, minute: Int = 0, second: Int = 0) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        components.second = second
        return calendar.date(from: components)
    }
}

public struct EventMonth: Hashable, Sendable, Comparable, Codable {
    public let year: Int
    public let month: Int

    public init(year: Int, month: Int) {
        self.year = year
        self.month = month
    }

    public init(containing day: EventCalendarDay) {
        self.year = day.year
        self.month = day.month
    }

    public var title: String {
        "\(year)年\(month)月"
    }

    public static func < (lhs: EventMonth, rhs: EventMonth) -> Bool {
        if lhs.year != rhs.year { return lhs.year < rhs.year }
        return lhs.month < rhs.month
    }

    public func addingMonths(_ delta: Int) -> EventMonth {
        let zeroBased = (year * 12 + (month - 1)) + delta
        let newYear = zeroBased >= 0 ? zeroBased / 12 : (zeroBased - 11) / 12
        let newMonth = zeroBased - newYear * 12 + 1
        return EventMonth(year: newYear, month: newMonth)
    }

    public var days: [EventCalendarDay] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = 1
        guard let first = calendar.date(from: components),
              let range = calendar.range(of: .day, in: .month, for: first) else {
            return []
        }
        return range.map { EventCalendarDay(year: year, month: month, day: $0) }
    }
}

public enum EventOccurrence: Equatable, Hashable, Sendable {
    case instant(Date)
    case dateOnly(EventCalendarDay)
    case undated

    public var precision: EventDatePrecision {
        switch self {
        case .instant:
            return .instant
        case .dateOnly:
            return .dateOnly
        case .undated:
            return .undated
        }
    }

    public func calendarDay(in timeZone: TimeZone) -> EventCalendarDay? {
        switch self {
        case .instant(let date):
            return EventCalendarDay(date: date, timeZone: timeZone)
        case .dateOnly(let day):
            return day
        case .undated:
            return nil
        }
    }
}

public struct TimelineEntry: Identifiable, Sendable, Equatable, Hashable {
    public let id: UUID
    public let captureId: UUID
    public let requestId: String
    public let rawText: String
    public let summary: String
    /// Current effective occurrence. Date edits replace this through a new version.
    public let occurrence: EventOccurrence
    /// First captured occurrence (version 1). Edits never change it.
    public let originalOccurrence: EventOccurrence
    /// Time zone captured with the original input. Corrections keep it.
    public let originalTimeZoneId: String
    public let originalUtcOffsetSeconds: Int
    public let receivedAt: Date
    public let receiptStatus: ReceiptStatus
    public let currentVersionNumber: Int
    public let latestVersionNumber: Int

    public init(
        id: UUID,
        captureId: UUID,
        requestId: String,
        rawText: String,
        summary: String,
        occurrence: EventOccurrence,
        originalOccurrence: EventOccurrence? = nil,
        originalTimeZoneId: String,
        originalUtcOffsetSeconds: Int,
        receivedAt: Date,
        receiptStatus: ReceiptStatus,
        currentVersionNumber: Int = 1,
        latestVersionNumber: Int = 1
    ) {
        self.id = id
        self.captureId = captureId
        self.requestId = requestId
        self.rawText = rawText
        self.summary = summary
        self.occurrence = occurrence
        self.originalOccurrence = originalOccurrence ?? occurrence
        self.originalTimeZoneId = originalTimeZoneId
        self.originalUtcOffsetSeconds = originalUtcOffsetSeconds
        self.receivedAt = receivedAt
        self.receiptStatus = receiptStatus
        self.currentVersionNumber = currentVersionNumber
        self.latestVersionNumber = latestVersionNumber
    }

    public var datePrecision: EventDatePrecision {
        occurrence.precision
    }

    public var resolvedTimeZone: TimeZone {
        TimeZone(identifier: originalTimeZoneId)
            ?? TimeZone(secondsFromGMT: originalUtcOffsetSeconds)
            ?? .current
    }

    /// Occurrence instant. Only meaningful when `datePrecision == .instant`; pure-date and undated entries carry no instant.
    public var occurredAt: Date {
        if case .instant(let date) = occurrence {
            return date
        }
        return Date(timeIntervalSince1970: 0)
    }

    /// Calendar day this entry belongs to in its original time zone. Nil for undated entries.
    public var eventDay: EventCalendarDay? {
        occurrence.calendarDay(in: resolvedTimeZone)
    }

    public var originalEventDay: EventCalendarDay? {
        originalOccurrence.calendarDay(in: resolvedTimeZone)
    }

    public var isCorrected: Bool {
        currentVersionNumber != 1
    }

    public var hasVersionHistory: Bool {
        latestVersionNumber > 1
    }

    public var wasRevertedToOriginal: Bool {
        latestVersionNumber > 1 && currentVersionNumber == 1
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

public enum TimelineFilter: String, CaseIterable, Sendable, Equatable, Identifiable {
    case all
    case timed
    case dateOnly = "date_only"
    case corrected

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all:
            return "全部"
        case .timed:
            return "含时间"
        case .dateOnly:
            return "仅日期"
        case .corrected:
            return "已修正"
        }
    }

    public func matches(_ entry: TimelineEntry) -> Bool {
        switch self {
        case .all:
            return true
        case .timed:
            return entry.datePrecision == .instant
        case .dateOnly:
            return entry.datePrecision == .dateOnly
        case .corrected:
            return entry.isCorrected
        }
    }
}

public enum TimelineOrdering {
    /// Newer event days first. Within a day: timed records newest first, then pure-date records, then
    /// undated records; every tie is broken by the stable persistent entry ID so restarts keep order.
    public static func isOrderedBefore(_ lhs: TimelineEntry, _ rhs: TimelineEntry) -> Bool {
        let lhsDay = lhs.eventDay
        let rhsDay = rhs.eventDay
        if lhsDay != rhsDay {
            guard let lhsDay else { return false }
            guard let rhsDay else { return true }
            return lhsDay > rhsDay
        }
        switch (lhs.occurrence, rhs.occurrence) {
        case (.instant(let left), .instant(let right)):
            if left != right { return left > right }
            return lhs.id.uuidString < rhs.id.uuidString
        case (.instant, _):
            return true
        case (_, .instant):
            return false
        case (.dateOnly, .dateOnly):
            return lhs.id.uuidString < rhs.id.uuidString
        case (.dateOnly, .undated):
            return true
        case (.undated, .dateOnly):
            return false
        case (.undated, .undated):
            return lhs.id.uuidString < rhs.id.uuidString
        }
    }

    public static func sorted(_ entries: [TimelineEntry]) -> [TimelineEntry] {
        entries.sorted(by: isOrderedBefore)
    }
}

public enum TimelineStoreError: Error, Sendable, Equatable {
    case emptyInput
    case diskWriteFailed(String)
    case storageUnavailable(String)
    case entryNotFound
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
    func saveCapture(rawText: String, requestId: String, occurrence: EventOccurrence) throws -> SaveReceipt
    func fetchEntries() throws -> [TimelineEntry]
    func fetchEntry(id: UUID) throws -> TimelineEntry?
    func correctEntryDate(id: UUID, occurrence: EventOccurrence) throws -> TimelineEntry
    func undoCorrection(id: UUID) throws -> TimelineEntry
}
