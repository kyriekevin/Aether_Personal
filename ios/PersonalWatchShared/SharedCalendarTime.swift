import Foundation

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

    /// Strictly parses `YYYY-MM-DD` (exact 4-2-2 digits) and verifies the date actually exists on the
    /// Gregorian calendar (rejecting impossible dates such as `2026-02-31` or `2025-02-29`).
    public init?(strictISOString: String) {
        let trimmed = strictISOString.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: "-", omittingEmptySubsequences: false)
        guard trimmed.count == 10,
              parts.count == 3,
              parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              parts.allSatisfy({ $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }),
              let candidate = EventCalendarDay(isoString: trimmed),
              candidate.isValidCalendarDate else {
            return nil
        }
        self = candidate
    }

    /// Returns `true` iff `(year, month, day)` is a real Gregorian calendar day (GMT round-trip check).
    public var isValidCalendarDate: Bool {
        guard (1...9999).contains(year),
              (1...12).contains(month),
              (1...31).contains(day),
              let gmt = gmtCalendarDate else {
            return false
        }
        return EventCalendarDay(date: gmt, timeZone: .gmt) == self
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

    /// Monday-first weekday labels shared by the calendar grid, date strip, and day titles.
    public static let weekdayNamesMondayFirst = ["一", "二", "三", "四", "五", "六", "日"]

    /// Pure calendar arithmetic uses a fixed GMT calendar only to count days; it never becomes a stored instant.
    private static let pureCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()

    /// Midnight UTC representation used solely for pure calendar day arithmetic and coarse SQL range bounds;
    /// never stored as an event occurrence timestamp.
    public var gmtCalendarDate: Date? {
        Self.pureCalendar.date(from: DateComponents(year: year, month: month, day: day))
    }

    /// Exact number of whole calendar days from `self` to `other`.
    public func days(until other: EventCalendarDay) -> Int {
        guard let startDate = gmtCalendarDate,
              let endDate = other.gmtCalendarDate,
              let days = Self.pureCalendar.dateComponents([.day], from: startDate, to: endDate).day else {
            return 0
        }
        return days
    }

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

    /// `一` ... `日` for this day.
    public var weekdayShort: String {
        let index = min(max(weekdayMondayFirst, 1), 7) - 1
        return Self.weekdayNamesMondayFirst[index]
    }

    /// Heading label such as `2026年12月26日 周六`.
    public var dayTitle: String {
        "\(year)年\(month)月\(day)日 周\(weekdayShort)"
    }

    /// Builds a picker binding date for this calendar day in `timeZone`. Only used to present dates in UI controls.
    public func pickerDate(in timeZone: TimeZone) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = 12
        return calendar.date(from: components)
    }

    /// Moves `reference` onto this calendar day in `timeZone`, preserving its wall-clock time.
    public func date(in timeZone: TimeZone, preservingTimeOf reference: Date) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let time = calendar.dateComponents([.hour, .minute, .second], from: reference)
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = time.hour
        components.minute = time.minute
        components.second = time.second
        return calendar.date(from: components)
    }
}

public struct EventMonth: Hashable, Sendable, Comparable {
    public static let supportedYearRange = 1900...2200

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
        calendar.timeZone = .gmt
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

/// Captured time zone identity plus the recorded UTC offset, carried together wherever an
/// occurrence is displayed or stored.
public struct EventTimeZone: Hashable, Sendable {
    public let identifier: String
    public let utcOffsetSeconds: Int

    public init(identifier: String, utcOffsetSeconds: Int) {
        self.identifier = identifier
        self.utcOffsetSeconds = utcOffsetSeconds
    }

    public init(timeZone: TimeZone, at date: Date) {
        self.identifier = timeZone.identifier
        self.utcOffsetSeconds = timeZone.secondsFromGMT(for: date)
    }

    /// Resolves the zone deterministically: identifier first, then the recorded offset, then GMT.
    /// Never falls back to the device's current zone, which would depend on wall-clock state.
    public var resolved: TimeZone {
        TimeZone(identifier: identifier) ?? TimeZone(secondsFromGMT: utcOffsetSeconds) ?? .gmt
    }

    public var offsetText: String {
        let sign = utcOffsetSeconds >= 0 ? "+" : "-"
        let absSeconds = abs(utcOffsetSeconds)
        return String(format: "UTC%@%02d:%02d", sign, absSeconds / 3600, (absSeconds % 3600) / 60)
    }

    public var displayText: String {
        "\(identifier) (\(offsetText))"
    }

    public func format(_ date: Date, pattern: String) -> String {
        TimelineDateFormatterCache.shared.string(from: date, timeZone: self, pattern: pattern)
    }
}

private final class TimelineDateFormatterCache: @unchecked Sendable {
    static let shared = TimelineDateFormatterCache()

    private let lock = NSLock()
    private var formatters: [String: DateFormatter] = [:]

    func string(from date: Date, timeZone: EventTimeZone, pattern: String) -> String {
        let key = "\(timeZone.identifier)|\(timeZone.utcOffsetSeconds)|\(pattern)"
        lock.lock()
        defer { lock.unlock() }
        if let cached = formatters[key] {
            return cached.string(from: date)
        }
        let created = DateFormatter()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone.resolved
        created.calendar = calendar
        created.locale = Locale(identifier: "zh_Hans_CN")
        created.timeZone = timeZone.resolved
        created.dateFormat = pattern
        formatters[key] = created
        return created.string(from: date)
    }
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

    public func armNextFailure(count: Int = 1) {
        guard count > 0 else { return }
        lock.lock()
        defer { lock.unlock() }
        remainingFailures += count
    }

    public func consumeFailureIfArmed() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard remainingFailures > 0 else { return false }
        remainingFailures -= 1
        return true
    }
}
