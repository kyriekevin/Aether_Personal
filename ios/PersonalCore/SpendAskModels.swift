import Foundation

public enum SpendAskProtocol {
    public static let currentVersion: Int = 1
    public static let defaultTimeoutSeconds: TimeInterval = 15.0
}

// MARK: - Constrained Query Intent & Time Windows (No Free-Form SQL)

public enum SpendAskMetric: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case spendTotal = "spend_total"

    public var displayTitle: String {
        switch self {
        case .spendTotal:
            return "消费合计与凭证"
        }
    }
}

public enum SpendAskWindowKind: String, Codable, Sendable, Equatable, Hashable, CaseIterable, Identifiable {
    case thisWeek = "this_week"
    case lastWeek = "last_week"
    case thisMonth = "this_month"
    case customRange = "custom_range"

    public var id: String { rawValue }

    public var shortTitle: String {
        switch self {
        case .thisWeek:
            return "本周"
        case .lastWeek:
            return "上周"
        case .thisMonth:
            return "本月"
        case .customRange:
            return "自定义日期"
        }
    }
}

/// Deterministic local-timezone half-open calendar window `[startDay, endDayExclusive)`.
/// Week windows always start at local Monday 00:00 (`weekdayMondayFirst == 1`).
public struct SpendAskResolvedWindow: Codable, Sendable, Equatable, Hashable {
    public let kind: SpendAskWindowKind
    public let startDayISO: String
    public let endDayExclusiveISO: String
    public let timeZoneId: String
    public let displayLabel: String

    public init(
        kind: SpendAskWindowKind,
        startDay: EventCalendarDay,
        endDayExclusive: EventCalendarDay,
        timeZoneId: String,
        displayLabel: String? = nil
    ) {
        self.kind = kind
        self.startDayISO = startDay.isoString
        self.endDayExclusiveISO = endDayExclusive.isoString
        self.timeZoneId = timeZoneId
        let endInclusive = endDayExclusive.addingDays(-1)
        if let displayLabel {
            self.displayLabel = displayLabel
        } else {
            self.displayLabel = "\(kind.shortTitle)（\(startDay.isoString) 至 \(endInclusive.isoString)）"
        }
    }

    public var startDay: EventCalendarDay? {
        EventCalendarDay(strictISOString: startDayISO)
    }

    public var endDayExclusive: EventCalendarDay? {
        EventCalendarDay(strictISOString: endDayExclusiveISO)
    }

    public var endDayInclusive: EventCalendarDay? {
        endDayExclusive?.addingDays(-1)
    }

    public func contains(_ day: EventCalendarDay) -> Bool {
        guard let start = startDay, let endExcl = endDayExclusive else { return false }
        return day >= start && day < endExcl
    }

    /// Resolves a constrained window anchored to `referenceDate` in `timeZone`.
    /// `.thisWeek` starts on local Monday (`weekdayMondayFirst == 1`, i.e., Monday 00:00 local time)
    /// and ends exclusively at next local Monday 00:00.
    public static func resolve(
        kind: SpendAskWindowKind,
        customStartDay: EventCalendarDay? = nil,
        customEndDayInclusive: EventCalendarDay? = nil,
        referenceDate: Date,
        timeZone: TimeZone
    ) -> SpendAskResolvedWindow? {
        let today = EventCalendarDay(date: referenceDate, timeZone: timeZone)
        let daysSinceMonday = today.weekdayMondayFirst - 1
        let thisMonday = today.addingDays(-daysSinceMonday)

        switch kind {
        case .thisWeek:
            let nextMonday = thisMonday.addingDays(7)
            return SpendAskResolvedWindow(
                kind: .thisWeek,
                startDay: thisMonday,
                endDayExclusive: nextMonday,
                timeZoneId: timeZone.identifier
            )
        case .lastWeek:
            let lastMonday = thisMonday.addingDays(-7)
            return SpendAskResolvedWindow(
                kind: .lastWeek,
                startDay: lastMonday,
                endDayExclusive: thisMonday,
                timeZoneId: timeZone.identifier
            )
        case .thisMonth:
            let firstOfMonth = EventCalendarDay(year: today.year, month: today.month, day: 1)
            let nextMonth = today.calendarMonth.addingMonths(1)
            let firstOfNextMonth = EventCalendarDay(year: nextMonth.year, month: nextMonth.month, day: 1)
            return SpendAskResolvedWindow(
                kind: .thisMonth,
                startDay: firstOfMonth,
                endDayExclusive: firstOfNextMonth,
                timeZoneId: timeZone.identifier
            )
        case .customRange:
            guard let start = customStartDay,
                  let endIncl = customEndDayInclusive,
                  start.isValidCalendarDate,
                  endIncl.isValidCalendarDate,
                  endIncl >= start else {
                return nil
            }
            return SpendAskResolvedWindow(
                kind: .customRange,
                startDay: start,
                endDayExclusive: endIncl.addingDays(1),
                timeZoneId: timeZone.identifier
            )
        }
    }
}

// MARK: - Sanitized Model Intent Boundary (Question-Only Payload)

/// Strict outbound intent request. Carries ONLY the user's question string plus local date/timezone
/// anchor — structurally incapable of carrying transaction rows, amounts, merchant titles, or Space entries.
public struct SpendAskIntentRequest: Codable, Sendable, Equatable, Hashable {
    public let protocolVersion: Int
    public let requestId: String
    public let question: String
    public let referenceLocalDay: String
    public let timeZoneId: String

    public init(
        protocolVersion: Int = SpendAskProtocol.currentVersion,
        requestId: String,
        question: String,
        referenceLocalDay: String,
        timeZoneId: String
    ) {
        self.protocolVersion = protocolVersion
        self.requestId = requestId
        self.question = question
        self.referenceLocalDay = referenceLocalDay
        self.timeZoneId = timeZoneId
    }
}

public struct SpendAskClarificationOption: Identifiable, Codable, Sendable, Equatable, Hashable {
    public let id: String
    public let label: String
    public let windowKind: SpendAskWindowKind
    public let customStartDayISO: String?
    public let customEndDayInclusiveISO: String?

    public init(
        id: String,
        label: String,
        windowKind: SpendAskWindowKind,
        customStartDayISO: String? = nil,
        customEndDayInclusiveISO: String? = nil
    ) {
        self.id = id
        self.label = label
        self.windowKind = windowKind
        self.customStartDayISO = customStartDayISO
        self.customEndDayInclusiveISO = customEndDayInclusiveISO
    }

    public static var defaultWindowOptions: [SpendAskClarificationOption] {
        [
            SpendAskClarificationOption(id: "this_week", label: "本周（周一零点起）", windowKind: .thisWeek),
            SpendAskClarificationOption(id: "last_week", label: "上周", windowKind: .lastWeek),
            SpendAskClarificationOption(id: "this_month", label: "本月", windowKind: .thisMonth)
        ]
    }
}

public enum SpendAskIntentResolution: Codable, Sendable, Equatable, Hashable {
    case resolved(
        metric: SpendAskMetric,
        windowKind: SpendAskWindowKind,
        customStartDayISO: String? = nil,
        customEndDayInclusiveISO: String? = nil
    )
    case needsClarification(
        prompt: String,
        options: [SpendAskClarificationOption]
    )
    case unsupported(reason: String)
}

public struct SpendAskIntentResponse: Codable, Sendable, Equatable {
    public let protocolVersion: Int
    public let channelVersion: String
    public let requestId: String
    public let resolution: SpendAskIntentResolution
    public let attemptedFreeFormSQL: String?

    public init(
        protocolVersion: Int = SpendAskProtocol.currentVersion,
        channelVersion: String,
        requestId: String,
        resolution: SpendAskIntentResolution,
        attemptedFreeFormSQL: String? = nil
    ) {
        self.protocolVersion = protocolVersion
        self.channelVersion = channelVersion
        self.requestId = requestId
        self.resolution = resolution
        self.attemptedFreeFormSQL = attemptedFreeFormSQL
    }
}

public enum SpendAskIntentChannelError: Error, Sendable, Equatable {
    case unavailable
    case timedOut
    case malformedOutput(String)
    case unauthorizedQuery(String)
    case cancelled
}

/// Explicit model intent channel boundary for PA-15.
/// Production ships ONLY `UnavailableSpendAskIntentChannel` (zero network calls) until an authorized
/// model endpoint and owner credentials are explicitly approved.
public protocol SpendAskIntentChannel: Sendable {
    var channelVersion: String { get }
    var isAvailable: Bool { get }
    func parseIntent(_ request: SpendAskIntentRequest) async throws -> SpendAskIntentResponse
}

/// Default production channel: makes ZERO outbound network calls and cleanly signals unavailable so
/// the user can pick a concrete time window manually using the same deterministic local engine.
public struct UnavailableSpendAskIntentChannel: SpendAskIntentChannel {
    public let channelVersion: String = "unavailable-v1"
    public let isAvailable: Bool = false

    public init() {}

    public func parseIntent(_ request: SpendAskIntentRequest) async throws -> SpendAskIntentResponse {
        throw SpendAskIntentChannelError.unavailable
    }
}

// MARK: - Immutable Answer, Citations & Coverage Models

public struct SpendAskCitation: Identifiable, Codable, Sendable, Equatable, Hashable {
    public var id: String { "\(sourceId)|\(entryId)" }
    public let sourceId: String
    public let sourceInstance: String
    public let spaceId: String
    public let spaceName: String
    public let categoryKey: String
    public let entryId: String
    public let title: String
    public let category: String
    public let dayISO: String
    public let currency: String
    public let rawAmountCents: Int
    public let effectiveAmountCents: Int
    public let classificationRaw: String
    public let reasonText: String
    public let evidenceRef: String?
    public let fingerprint: String
    public let observedAt: String

    public init(
        sourceId: String,
        sourceInstance: String,
        spaceId: String,
        spaceName: String,
        categoryKey: String,
        entryId: String,
        title: String,
        category: String,
        dayISO: String,
        currency: String,
        rawAmountCents: Int,
        effectiveAmountCents: Int,
        classificationRaw: String,
        reasonText: String,
        evidenceRef: String?,
        fingerprint: String,
        observedAt: String
    ) {
        self.sourceId = sourceId
        self.sourceInstance = sourceInstance
        self.spaceId = spaceId
        self.spaceName = spaceName
        self.categoryKey = categoryKey
        self.entryId = entryId
        self.title = title
        self.category = category
        self.dayISO = dayISO
        self.currency = currency
        self.rawAmountCents = rawAmountCents
        self.effectiveAmountCents = effectiveAmountCents
        self.classificationRaw = classificationRaw
        self.reasonText = reasonText
        self.evidenceRef = evidenceRef
        self.fingerprint = fingerprint
        self.observedAt = observedAt
    }

    public init(auditRow: SpendAuditRow, day: EventCalendarDay) {
        self.sourceId = auditRow.sourceId
        self.sourceInstance = auditRow.sourceInstance
        self.spaceId = auditRow.spaceId
        self.spaceName = auditRow.spaceName
        self.categoryKey = auditRow.provenance.categoryKey
        self.entryId = auditRow.entryId
        self.title = auditRow.title
        self.category = auditRow.category
        self.dayISO = day.isoString
        self.currency = auditRow.currency
        self.rawAmountCents = auditRow.rawAmountCents
        self.effectiveAmountCents = auditRow.effectiveAmountCents
        self.classificationRaw = auditRow.classification.rawValue
        self.reasonText = auditRow.reasonText
        self.evidenceRef = auditRow.evidenceRef
        self.fingerprint = auditRow.provenance.fingerprint
        self.observedAt = auditRow.observedAt
    }

    public var formattedEffectiveAmount: String {
        SpendMoney.format(cents: effectiveAmountCents, currency: currency)
    }

    public var formattedRawAmount: String {
        SpendMoney.format(cents: rawAmountCents, currency: currency)
    }

    public var provenanceLine: String {
        let fpPrefix = String(fingerprint.prefix(8))
        return "\(sourceInstance) · \(spaceId)/\(categoryKey)/\(entryId) · \(dayISO) · 指纹 \(fpPrefix) · 采集 \(observedAt)"
    }
}

/// Per-currency deterministic total paired with the EXACT immutable citation rows it sums over.
public struct SpendAskCurrencyTotal: Identifiable, Codable, Sendable, Equatable, Hashable {
    public var id: String { currency }
    public let currency: String
    public let effectiveTotalCents: Int
    public let citedRowCount: Int
    public let citations: [SpendAskCitation]

    public init(
        currency: String,
        effectiveTotalCents: Int,
        citedRowCount: Int,
        citations: [SpendAskCitation]
    ) {
        self.currency = currency
        self.effectiveTotalCents = effectiveTotalCents
        self.citedRowCount = citedRowCount
        self.citations = citations
    }

    public var displayName: String {
        SpendMoney.currencyDisplayName(currency)
    }

    public var formattedTotal: String {
        SpendMoney.format(cents: effectiveTotalCents, currency: currency)
    }

    public var citationsEffectiveSumCents: Int {
        citations.reduce(0) { $0 + $1.effectiveAmountCents }
    }

    public var isTotalConsistentWithCitations: Bool {
        effectiveTotalCents == citationsEffectiveSumCents && citedRowCount == citations.count
    }
}

public struct SpendAskCoverageInfo: Codable, Sendable, Equatable, Hashable {
    public let hasAnyImportedSpendData: Bool
    public let hasIncludedRowsInWindow: Bool
    public let windowImportedStartDayISO: String?
    public let windowImportedEndDayISO: String?
    public let distinctImportedDaysInWindow: Int
    public let expectedElapsedDaysInWindow: Int
    public let missingDayCount: Int
    public let excludedNonActualCountInWindow: Int
    public let needsReviewCountInWindow: Int
    public let undatedSourceCount: Int
    public let disclosureText: String
    public let gapNoticeText: String?

    public init(
        hasAnyImportedSpendData: Bool,
        hasIncludedRowsInWindow: Bool,
        windowImportedStartDayISO: String?,
        windowImportedEndDayISO: String?,
        distinctImportedDaysInWindow: Int,
        expectedElapsedDaysInWindow: Int,
        missingDayCount: Int,
        excludedNonActualCountInWindow: Int,
        needsReviewCountInWindow: Int,
        undatedSourceCount: Int,
        disclosureText: String,
        gapNoticeText: String?
    ) {
        self.hasAnyImportedSpendData = hasAnyImportedSpendData
        self.hasIncludedRowsInWindow = hasIncludedRowsInWindow
        self.windowImportedStartDayISO = windowImportedStartDayISO
        self.windowImportedEndDayISO = windowImportedEndDayISO
        self.distinctImportedDaysInWindow = distinctImportedDaysInWindow
        self.expectedElapsedDaysInWindow = expectedElapsedDaysInWindow
        self.missingDayCount = missingDayCount
        self.excludedNonActualCountInWindow = excludedNonActualCountInWindow
        self.needsReviewCountInWindow = needsReviewCountInWindow
        self.undatedSourceCount = undatedSourceCount
        self.disclosureText = disclosureText
        self.gapNoticeText = gapNoticeText
    }
}

public enum SpendAskAnswerStatus: String, Codable, Sendable, Equatable, Hashable {
    case answered = "answered"
    case emptyNoData = "empty_no_data"
    case invalidatedSourceRevoked = "invalidated_source_revoked"
}

/// Persisted Ask history card. Once invalidated by source revocation or privacy wipe,
/// `currencyTotals`, `coverage`, and `referencedSourceIds` are wiped completely in SQLite and memory.
public struct SpendAskRecord: Identifiable, Sendable, Equatable, Hashable {
    public let id: UUID
    public let requestId: String
    public let question: String
    public let window: SpendAskResolvedWindow
    public let status: SpendAskAnswerStatus
    public let channelVersion: String
    public let referencedSourceIds: [String]
    public let currencyTotals: [SpendAskCurrencyTotal]
    public let coverage: SpendAskCoverageInfo?
    public let invalidationReason: String?
    public let createdAt: Date
    public let updatedAt: Date

    public init(
        id: UUID = UUID(),
        requestId: String,
        question: String,
        window: SpendAskResolvedWindow,
        status: SpendAskAnswerStatus,
        channelVersion: String,
        referencedSourceIds: [String],
        currencyTotals: [SpendAskCurrencyTotal],
        coverage: SpendAskCoverageInfo?,
        invalidationReason: String? = nil,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.requestId = requestId
        self.question = question
        self.window = window
        self.status = status
        self.channelVersion = channelVersion
        self.referencedSourceIds = referencedSourceIds
        self.currencyTotals = currencyTotals
        self.coverage = coverage
        self.invalidationReason = invalidationReason
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var isInvalidated: Bool {
        status == .invalidatedSourceRevoked
    }

    public var allCitations: [SpendAskCitation] {
        guard status == .answered else { return [] }
        return currencyTotals.flatMap(\.citations)
    }

    public var totalCitedRowCount: Int {
        guard status == .answered else { return 0 }
        return currencyTotals.reduce(0) { $0 + $1.citedRowCount }
    }

    public var canExpandCitations: Bool {
        status == .answered && !allCitations.isEmpty
    }

    public func summary(forCurrency currency: String) -> SpendAskCurrencyTotal? {
        guard status == .answered else { return nil }
        let code = SpendMoney.normalizedCurrency(currency)
        return currencyTotals.first { $0.currency == code }
    }

    public var areAllCurrencyTotalsConsistentWithCitations: Bool {
        currencyTotals.allSatisfy(\.isTotalConsistentWithCitations)
    }
}

public protocol SpendAskStore: SpendStore {
    func saveSpendAskRecord(_ record: SpendAskRecord) throws -> SpendAskRecord
    func fetchSpendAskRecords() throws -> [SpendAskRecord]
    func fetchSpendAskRecord(id: UUID) throws -> SpendAskRecord?
}
