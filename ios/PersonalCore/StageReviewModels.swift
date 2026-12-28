import Foundation

/// Per-entry visibility controlling whether a record may appear in the shareable review mode.
/// Defaults to `.privateOnly` so personal records are never included in shareable reviews unless
/// explicitly marked `.shareable` by the owner.
public enum EntryReviewVisibility: String, Codable, Sendable, Equatable, Hashable, CaseIterable, Identifiable {
    case privateOnly = "private_only"
    case shareable = "shareable"

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .privateOnly:
            return "仅自己看"
        case .shareable:
            return "可分享"
        }
    }

    public var systemImage: String {
        switch self {
        case .privateOnly:
            return "lock.fill"
        case .shareable:
            return "person.2.fill"
        }
    }
}

/// Per-entry curation state controlling highlights and exclusion from all reviews.
public enum EntryReviewCuration: String, Codable, Sendable, Equatable, Hashable, CaseIterable, Identifiable {
    case normal = "normal"
    case featured = "featured"
    case hidden = "hidden"

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .normal:
            return "普通"
        case .featured:
            return "精选"
        case .hidden:
            return "隐藏"
        }
    }

    public var systemImage: String {
        switch self {
        case .normal:
            return "doc.text"
        case .featured:
            return "star.fill"
        case .hidden:
            return "eye.slash.fill"
        }
    }
}

/// Persisted review visibility and curation metadata for one timeline entry.
public struct EntryReviewMetadata: Sendable, Equatable, Hashable {
    public let entryId: UUID
    public let visibility: EntryReviewVisibility
    public let curation: EntryReviewCuration
    public let updatedAt: Date?

    public init(
        entryId: UUID,
        visibility: EntryReviewVisibility = .privateOnly,
        curation: EntryReviewCuration = .normal,
        updatedAt: Date? = nil
    ) {
        self.entryId = entryId
        self.visibility = visibility
        self.curation = curation
        self.updatedAt = updatedAt
    }

    public static func `default`(for entryId: UUID) -> EntryReviewMetadata {
        EntryReviewMetadata(entryId: entryId, visibility: .privateOnly, curation: .normal, updatedAt: nil)
    }
}

/// Stage period preset shown on the review screen.
public enum StageReviewPreset: String, CaseIterable, Sendable, Equatable, Hashable, Identifiable {
    case weekly
    case monthly
    case custom

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .weekly:
            return "周回顾"
        case .monthly:
            return "月回顾"
        case .custom:
            return "自定义"
        }
    }
}

/// Audience mode for deterministic stage review calculations.
public enum StageReviewMode: String, CaseIterable, Sendable, Equatable, Hashable, Identifiable {
    case personal
    case shareable

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .personal:
            return "个人完整版"
        case .shareable:
            return "可分享版本"
        }
    }

    public var systemImage: String {
        switch self {
        case .personal:
            return "person.crop.circle"
        case .shareable:
            return "square.and.arrow.up"
        }
    }

    public var detailText: String {
        switch self {
        case .personal:
            return "纳入区间内全部未隐藏的个人记录（含仅自己看与快捷咖啡）。"
        case .shareable:
            return "仅纳入标记为「可分享」且未隐藏的记录，已排除所有「仅自己看」与「隐藏」内容。"
        }
    }
}

/// Half-open local calendar day window `[startDay, endDay)` attributed by occurrence local day.
/// Pure calendar days are never converted into fabricated wall-clock instants.
public struct StageReviewRange: Equatable, Hashable, Sendable {
    public static let invalidRangeMessage = "结束日期必须晚于开始日期（左闭右开区间）"

    public let startDay: EventCalendarDay
    public let endDay: EventCalendarDay

    public init?(startDay: EventCalendarDay, endDay: EventCalendarDay) {
        guard startDay < endDay else { return nil }
        self.startDay = startDay
        self.endDay = endDay
    }

    /// Monday-first 7-day week `[monday, nextMonday)` containing `day`.
    public static func week(containing day: EventCalendarDay) -> StageReviewRange {
        let offsetFromMonday = day.weekdayMondayFirst - 1
        let monday = day.addingDays(-offsetFromMonday)
        let nextMonday = monday.addingDays(7)
        return StageReviewRange(startDay: monday, endDay: nextMonday)!
    }

    /// Full calendar month `[YYYY-MM-01, nextMonth-01)` containing `day`.
    public static func month(containing day: EventCalendarDay) -> StageReviewRange {
        let first = EventCalendarDay(year: day.year, month: day.month, day: 1)
        let next = day.calendarMonth.addingMonths(1)
        let nextFirst = EventCalendarDay(year: next.year, month: next.month, day: 1)
        return StageReviewRange(startDay: first, endDay: nextFirst)!
    }

    public static func custom(startDay: EventCalendarDay, endDay: EventCalendarDay) -> StageReviewRange? {
        StageReviewRange(startDay: startDay, endDay: endDay)
    }

    public func contains(_ day: EventCalendarDay) -> Bool {
        day >= startDay && day < endDay
    }

    /// Last included local calendar day (`endDay - 1`).
    public var inclusiveEndDay: EventCalendarDay {
        endDay.addingDays(-1)
    }

    /// Exact number of local calendar days in `[startDay, endDay)`.
    public var dayCount: Int {
        max(0, startDay.days(until: endDay))
    }

    public var halfOpenNotation: String {
        "[\(startDay.isoString), \(endDay.isoString))"
    }

    public func displayTitle(for preset: StageReviewPreset) -> String {
        switch preset {
        case .weekly:
            return "\(startDay.isoString) 至 \(inclusiveEndDay.isoString)"
        case .monthly:
            return startDay.calendarMonth.title
        case .custom:
            return "\(startDay.isoString) 至 \(endDay.isoString)（左闭右开）"
        }
    }

    public func shiftedWeeks(by delta: Int) -> StageReviewRange {
        let newStart = startDay.addingDays(delta * 7)
        let newEnd = newStart.addingDays(7)
        return StageReviewRange(startDay: newStart, endDay: newEnd) ?? self
    }

    public func shiftedMonths(by delta: Int) -> StageReviewRange {
        let shiftedMonth = startDay.calendarMonth.addingMonths(delta)
        let anchor = EventCalendarDay(year: shiftedMonth.year, month: shiftedMonth.month, day: 1)
        return StageReviewRange.month(containing: anchor)
    }
}

/// The four deterministic local statistics computed for every stage review.
public enum StageReviewMetricKind: String, CaseIterable, Sendable, Equatable, Hashable, Identifiable {
    case spendCandidateTotal = "spend_candidate_total"
    case coffeeCups = "coffee_cups"
    case completedCommitments = "completed_commitments"
    case recordedDays = "recorded_days"

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .spendCandidateTotal:
            return "支出候选合计"
        case .coffeeCups:
            return "咖啡杯数"
        case .completedCommitments:
            return "承诺完成数"
        case .recordedDays:
            return "记录天数"
        }
    }

    public var systemImage: String {
        switch self {
        case .spendCandidateTotal:
            return "yensign.circle"
        case .coffeeCups:
            return "cup.and.saucer"
        case .completedCommitments:
            return "checkmark.seal"
        case .recordedDays:
            return "calendar.badge.checkmark"
        }
    }

    public var missingValueDisplayText: String {
        switch self {
        case .spendCandidateTotal:
            return "暂无支出记录"
        case .coffeeCups, .completedCommitments, .recordedDays:
            return "暂无记录"
        }
    }

    public var basisDescription: String {
        switch self {
        case .spendCandidateTotal:
            return "口径：按发生地当地日归属的左闭右开区间内，符合当前可见性且未隐藏记录的已确认人民币支出候选合计（整数分），不含待确认/已撤销项，不计入正式账本；缺值显示暂无，不记为零。"
        case .coffeeCups:
            return "口径：区间内符合当前可见性且未隐藏记录的已确认咖啡杯数（个人完整版另含区间内已确认快捷咖啡记录；可分享版本自动排除默认仅自己看的快捷咖啡），只计杯数不推算毫克；缺值显示暂无，不记为零。"
        case .completedCommitments:
            return "口径：区间内符合当前可见性且未隐藏记录所关联、来源承诺仍为已确认且当前状态为「已完成」的跟进事项数（按原记录发生地当地日归属）；缺值显示暂无，不记为零。"
        case .recordedDays:
            return "口径：区间内至少有一条符合当前可见性且未隐藏记录（个人完整版含已确认快捷咖啡）的不同当地日数；缺值显示暂无，不记为零。"
        }
    }
}

public struct StageReviewSourceRecord: Identifiable, Sendable, Equatable, Hashable {
    public let id: String
    public let entryId: UUID?
    public let occurredDay: EventCalendarDay
    public let timeText: String
    public let title: String
    public let valueText: String
    public let subtitle: String
    public let visibility: EntryReviewVisibility
    public let curation: EntryReviewCuration

    public init(
        id: String,
        entryId: UUID?,
        occurredDay: EventCalendarDay,
        timeText: String,
        title: String,
        valueText: String,
        subtitle: String,
        visibility: EntryReviewVisibility,
        curation: EntryReviewCuration
    ) {
        self.id = id
        self.entryId = entryId
        self.occurredDay = occurredDay
        self.timeText = timeText
        self.title = title
        self.valueText = valueText
        self.subtitle = subtitle
        self.visibility = visibility
        self.curation = curation
    }
}

/// Typed deterministic metric value eliminating impossible dual-value states.
public enum StageReviewMetricValue: Sendable, Equatable, Hashable {
    case cnyCents(Int)
    case count(Int)
}

/// One deterministic metric value with its exact computation basis and drill-down source list.
/// Missing values remain `nil` (`hasData == false`) and never fabricate zero.
public struct StageReviewMetric: Identifiable, Sendable, Equatable {
    public var id: StageReviewMetricKind { kind }
    public let kind: StageReviewMetricKind
    public let value: StageReviewMetricValue?
    public let basisDescription: String
    public let sourceRecords: [StageReviewSourceRecord]

    public init(
        kind: StageReviewMetricKind,
        value: StageReviewMetricValue? = nil,
        basisDescription: String? = nil,
        sourceRecords: [StageReviewSourceRecord]
    ) {
        self.kind = kind
        self.value = value
        self.basisDescription = basisDescription ?? kind.basisDescription
        self.sourceRecords = sourceRecords
    }

    public var hasData: Bool {
        value != nil
    }

    public var valueCents: Int? {
        if case .cnyCents(let cents) = value {
            return cents
        }
        return nil
    }

    public var countValue: Int? {
        if case .count(let count) = value {
            return count
        }
        return nil
    }

    public var formattedValue: String {
        guard let value else { return kind.missingValueDisplayText }
        switch (kind, value) {
        case (.spendCandidateTotal, .cnyCents(let cents)):
            return LocalResultKind.formatCNY(cents: cents)
        case (.coffeeCups, .count(let count)):
            return "\(count) 杯"
        case (.completedCommitments, .count(let count)):
            return "\(count) 项"
        case (.recordedDays, .count(let count)):
            return "\(count) 天"
        default:
            return kind.missingValueDisplayText
        }
    }

    public var secondaryValueText: String? {
        guard let value else { return "缺值不记为零" }
        switch value {
        case .cnyCents(let cents):
            return "\(cents) 分（CNY 整数分）"
        case .count:
            return "\(sourceRecords.count) 条来源"
        }
    }
}

/// Featured highlight record surfaced inside a stage review.
public struct StageReviewFeaturedEntry: Identifiable, Sendable, Equatable, Hashable {
    public var id: UUID { entryId }
    public let entryId: UUID
    public let occurredDay: EventCalendarDay
    public let timeText: String
    public let rawText: String
    public let visibility: EntryReviewVisibility

    public init(
        entryId: UUID,
        occurredDay: EventCalendarDay,
        timeText: String,
        rawText: String,
        visibility: EntryReviewVisibility
    ) {
        self.entryId = entryId
        self.occurredDay = occurredDay
        self.timeText = timeText
        self.rawText = rawText
        self.visibility = visibility
    }
}

/// Optional AI narrative status. Release ships offline-only with zero network calls;
/// refusal or unavailability never falls back to an alternate channel.
public enum StageReviewNarrativeStatus: String, Sendable, Equatable {
    case unavailableOffline = "unavailable_offline"

    public var displayTitle: String {
        switch self {
        case .unavailableOffline:
            return "未接入模型（离线完整可用）"
        }
    }

    public var detailText: String {
        switch self {
        case .unavailableOffline:
            return "当前版本不发送任何网络请求，无需 AI 即可使用全部自动统计、来源回查与每日代表照片。"
        }
    }

    public var policyNotice: String {
        "AI 仅在许可的最少字段内做挑选与叙述，不得修改数字或新增事实。"
    }
}

/// Complete deterministic snapshot for one stage review query.
public struct StageReviewSummary: Sendable, Equatable {
    public let preset: StageReviewPreset
    public let range: StageReviewRange
    public let mode: StageReviewMode
    public let metrics: [StageReviewMetric]
    public let featuredEntries: [StageReviewFeaturedEntry]
    public let includedEntryCount: Int
    public let excludedHiddenCount: Int
    public let excludedPrivateCount: Int
    /// Included visible & non-hidden entry IDs per local day inside `range`, used to keep daily
    /// photo/text cards consistent with hidden/shareable filtering.
    public let includedEntryIdsByDay: [EventCalendarDay: Set<UUID>]

    public init(
        preset: StageReviewPreset,
        range: StageReviewRange,
        mode: StageReviewMode,
        metrics: [StageReviewMetric],
        featuredEntries: [StageReviewFeaturedEntry],
        includedEntryCount: Int,
        excludedHiddenCount: Int,
        excludedPrivateCount: Int,
        includedEntryIdsByDay: [EventCalendarDay: Set<UUID>]
    ) {
        self.preset = preset
        self.range = range
        self.mode = mode
        self.metrics = metrics
        self.featuredEntries = featuredEntries
        self.includedEntryCount = includedEntryCount
        self.excludedHiddenCount = excludedHiddenCount
        self.excludedPrivateCount = excludedPrivateCount
        self.includedEntryIdsByDay = includedEntryIdsByDay
    }

    public func metric(for kind: StageReviewMetricKind) -> StageReviewMetric {
        metrics.first(where: { $0.kind == kind })
            ?? StageReviewMetric(kind: kind, sourceRecords: [])
    }

    /// Filters PA-29 daily photo/text cards to the active half-open stage range and privacy mode.
    /// Hidden-only text days (`.noPhotos`, `.unauthorized`, `.hidden`) never leak as empty text cards.
    public func filteredDayCards(from cards: [PhotoReviewDayCard]) -> [PhotoReviewDayCard] {
        cards.compactMap { card in
            guard range.contains(card.day) else { return nil }
            let allowedEntryIds = includedEntryIdsByDay[card.day] ?? []
            let visibleEntries = card.entries.filter { allowedEntryIds.contains($0.id) }
            if mode == .shareable {
                // Shareable mode strictly excludes days with no shareable entries so private/hidden
                // days or private text never leak into the shareable view.
                guard !visibleEntries.isEmpty else { return nil }
                return PhotoReviewDayCard(day: card.day, entries: visibleEntries, photoState: card.photoState)
            }
            // Personal mode keeps visible photo days even without text (PA-29), and never leaks a
            // text-only day whose entries were all hidden.
            let hasVisiblePhoto: Bool
            switch card.photoState {
            case .recommended, .loading:
                hasVisiblePhoto = true
            case .textOnly:
                hasVisiblePhoto = false
            }
            if !card.entries.isEmpty && visibleEntries.isEmpty && !hasVisiblePhoto {
                return nil
            }
            return PhotoReviewDayCard(day: card.day, entries: visibleEntries, photoState: card.photoState)
        }
    }
}

/// Persistence & deterministic query seam for PA-31 stage reviews.
public protocol StageReviewStore: Sendable {
    func fetchEntryReviewMetadata(entryId: UUID) throws -> EntryReviewMetadata
    func setEntryReviewMetadata(
        entryId: UUID,
        visibility: EntryReviewVisibility,
        curation: EntryReviewCuration
    ) throws -> EntryReviewMetadata
    func buildStageReviewSummary(
        preset: StageReviewPreset,
        range: StageReviewRange,
        mode: StageReviewMode
    ) throws -> StageReviewSummary
}
