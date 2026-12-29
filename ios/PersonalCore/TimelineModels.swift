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
