import Foundation

public enum ReceiptStatus: String, Sendable, Equatable {
    case savedLocally = "saved_locally"

    public var displayTitle: String {
        switch self {
        case .savedLocally:
            return "已存本机"
        }
    }
}

public enum EventDatePrecision: String, Sendable, Equatable {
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

public struct EventCalendarDay: Hashable, Sendable, Comparable, CustomStringConvertible {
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

public enum EventOccurrence: Equatable, Hashable, Sendable {
    case instant(Date)
    case dateOnly(EventCalendarDay)
    case undated

    public init(precision: EventDatePrecision, date: Date, timeZone: TimeZone) {
        switch precision {
        case .instant:
            self = .instant(date)
        case .dateOnly:
            self = .dateOnly(EventCalendarDay(date: date, timeZone: timeZone))
        case .undated:
            self = .undated
        }
    }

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

    /// Instant carried only by timed occurrences. Pure-date and undated occurrences carry none.
    public var instant: Date? {
        guard case .instant(let date) = self else { return nil }
        return date
    }

    /// Within the same calendar day: timed first, then pure date, then undated.
    public var orderingTier: Int {
        switch self {
        case .instant:
            return 0
        case .dateOnly:
            return 1
        case .undated:
            return 2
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
    public let originalTimeZone: EventTimeZone
    public let receivedAt: Date
    public let receiptStatus: ReceiptStatus
    public let currentVersionNumber: Int
    /// Highest version ever created for this entry, including versions left behind after an undo.
    public let highestVersionNumber: Int

    public init(
        id: UUID,
        captureId: UUID,
        requestId: String,
        rawText: String,
        summary: String,
        occurrence: EventOccurrence,
        originalOccurrence: EventOccurrence? = nil,
        originalTimeZone: EventTimeZone,
        receivedAt: Date,
        receiptStatus: ReceiptStatus,
        currentVersionNumber: Int = 1,
        highestVersionNumber: Int = 1
    ) {
        self.id = id
        self.captureId = captureId
        self.requestId = requestId
        self.rawText = rawText
        self.summary = summary
        self.occurrence = occurrence
        self.originalOccurrence = originalOccurrence ?? occurrence
        self.originalTimeZone = originalTimeZone
        self.receivedAt = receivedAt
        self.receiptStatus = receiptStatus
        self.currentVersionNumber = currentVersionNumber
        self.highestVersionNumber = highestVersionNumber
    }

    public var originalTimeZoneId: String { originalTimeZone.identifier }

    public var originalUtcOffsetSeconds: Int { originalTimeZone.utcOffsetSeconds }

    public var datePrecision: EventDatePrecision {
        occurrence.precision
    }

    public var resolvedTimeZone: TimeZone {
        originalTimeZone.resolved
    }

    /// Occurrence instant, present only for timed entries. Pure-date and undated entries carry no instant,
    /// so callers cannot accidentally read a fabricated epoch/1970 value.
    public var occurredAt: Date? {
        occurrence.instant
    }

    /// Calendar day this entry belongs to in its original time zone. Nil for undated entries.
    public var eventDay: EventCalendarDay? {
        occurrence.calendarDay(in: resolvedTimeZone)
    }

    public var isCorrected: Bool {
        currentVersionNumber != 1
    }

    public var hasVersionHistory: Bool {
        highestVersionNumber > 1
    }

    public var wasRevertedToOriginal: Bool {
        highestVersionNumber > 1 && currentVersionNumber == 1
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
        if let left = lhs.occurrence.instant, let right = rhs.occurrence.instant {
            if left != right { return left > right }
        } else if lhs.occurrence.orderingTier != rhs.occurrence.orderingTier {
            return lhs.occurrence.orderingTier < rhs.occurrence.orderingTier
        }
        return lhs.id.uuidString < rhs.id.uuidString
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
    case localResultNotFound
    case staleLocalResultRevision
    case localResultNotEditable
    case invalidLocalResult(String)
    case emptyLocalResultBatch
    case invalidSharedLink(String)
    case invalidPhotoRecommendation(String)
    case invalidQuickCoffee(String)
    case quickCoffeeNotFound
    case staleNoteParseSnapshot
    case noteParseNotFound
    case invalidNoteParse(String)
    case matterNotFound
    case staleMatterRevision
    case illegalMatterTransition(String)
    case invalidMatter(String)
    case spendLinkNotFound
    case invalidSpendLink(String)
    case spendLinkConflict(String)
    case invalidScreenshotExtraction(String)
    case screenshotExtractionNotFound
    case invalidPlace(String)
    case placeNotFound
    case unregisteredPrivacyData([String])
    case privacyExportFailed(String)
    case privacyWipeFailed(String)
    case privacyPartialDeletion(String)
    case stalePrivacyWipeEpoch
    case invalidTodayPreference(String)
    case invalidExperimentRecord(String)
    case experimentLinkConflict(String)
    case deviceNotFound
    case deviceBindingNotFound
    case invalidDeviceAsset(String)
    case invalidSpendAsk(String)
    case spendAskSourceRevoked
    case preferenceNotFound
    case stalePreferenceRevision
    case stalePreferenceMemoryEpoch
    case invalidPreference(String)
    case savedLinkNotFound
    case briefNotFound
    case invalidBrief(String)
    case briefGenerationDisabled
    case staleBriefSourceEpoch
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

public protocol TimelineStore: Sendable {
    func saveCapture(rawText: String, requestId: String) throws -> SaveReceipt
    func saveCapture(rawText: String, requestId: String, occurrence: EventOccurrence) throws -> SaveReceipt
    func fetchEntries() throws -> [TimelineEntry]
    func fetchEntry(id: UUID) throws -> TimelineEntry?
    func correctEntryDate(id: UUID, occurrence: EventOccurrence) throws -> TimelineEntry
    func undoCorrection(id: UUID) throws -> TimelineEntry
    func addLocalResults(entryId: UUID, drafts: [LocalResultDraft], requestId: String) throws -> LocalResultsAddReceipt
    func editLocalResult(_ guardToken: LocalResultGuard, kind: LocalResultKind) throws -> LocalResult
    func rejectLocalResult(_ guardToken: LocalResultGuard) throws
    func confirmLocalResults(entryId: UUID, items: [LocalResultGuard], requestId: String) throws -> LocalConfirmationReceipt
    func undoLocalResult(_ guardToken: LocalResultGuard) throws -> LocalResult
    func fetchLocalResults(entryId: UUID) throws -> [LocalResult]
    func fetchAllLocalResults() throws -> [LocalResult]
    func fetchReceipts(entryId: UUID) throws -> [LocalConfirmationReceipt]
    func fetchAllReceipts() throws -> [LocalConfirmationReceipt]
}
