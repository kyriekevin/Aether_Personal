import Foundation

/// The 6 fixed-slot pinned card types available on the Today screen (PA-09).
public enum TodayPinnedCardKind: String, CaseIterable, Codable, Sendable, Equatable, Hashable, Identifiable {
    case quickCoffee = "quick_coffee"
    case mattersSummary = "matters_summary"
    case spendSummary = "spend_summary"
    case placesSummary = "places_summary"
    case savedLinksSummary = "saved_links_summary"
    case weeklyReviewSummary = "weekly_review_summary"

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .quickCoffee:
            return "一点记咖啡"
        case .mattersSummary:
            return "待跟进事项"
        case .spendSummary:
            return "近期支出"
        case .placesSummary:
            return "地点清单"
        case .savedLinksSummary:
            return "收藏摘录"
        case .weeklyReviewSummary:
            return "本周回顾"
        }
    }

    public var systemImage: String {
        switch self {
        case .quickCoffee:
            return "cup.and.saucer.fill"
        case .mattersSummary:
            return "checklist"
        case .spendSummary:
            return "yensign.circle"
        case .placesSummary:
            return "mappin.and.ellipse"
        case .savedLinksSummary:
            return "bookmark"
        case .weeklyReviewSummary:
            return "chart.bar.doc.horizontal"
        }
    }

    public var sourceDescription: String {
        switch self {
        case .quickCoffee:
            return "出处：本机快捷咖啡与今日记录（自动统计）"
        case .mattersSummary:
            return "出处：本机跟进事项（自动统计）"
        case .spendSummary:
            return "出处：本机支出候选与已导入只读账源（自动统计）"
        case .placesSummary:
            return "出处：本机地点清单（自动统计）"
        case .savedLinksSummary:
            return "出处：本机收藏链接与摘录"
        case .weeklyReviewSummary:
            return "出处：本机本周自动统计"
        }
    }

    public static let defaultOrder: [TodayPinnedCardKind] = [
        .quickCoffee,
        .mattersSummary,
        .spendSummary,
        .placesSummary,
        .savedLinksSummary,
        .weeklyReviewSummary
    ]
}

/// User-controlled persistent layout entry for one Today pinned card.
/// Suggestions or new matters must NEVER overwrite or reorder these entries.
public struct TodayPinnedCardConfig: Identifiable, Sendable, Equatable, Hashable {
    public var id: TodayPinnedCardKind { kind }
    public let kind: TodayPinnedCardKind
    public let position: Int
    public let isHidden: Bool
    public let updatedAt: Date?

    public init(
        kind: TodayPinnedCardKind,
        position: Int,
        isHidden: Bool = false,
        updatedAt: Date? = nil
    ) {
        self.kind = kind
        self.position = position
        self.isHidden = isHidden
        self.updatedAt = updatedAt
    }

    public static func defaults() -> [TodayPinnedCardConfig] {
        TodayPinnedCardKind.defaultOrder.enumerated().map { index, kind in
            TodayPinnedCardConfig(kind: kind, position: index, isHidden: false, updatedAt: nil)
        }
    }
}

/// Priority tier for a due matter surfaced on the Today screen.
/// Overdue matters always rank ahead of matters due later today.
public enum TodayDueUrgency: String, Sendable, Equatable, Hashable {
    case overdue
    case dueToday = "due_today"

    public var displayTitle: String {
        switch self {
        case .overdue:
            return "已到期"
        case .dueToday:
            return "今天将到期"
        }
    }

    public var systemImage: String {
        switch self {
        case .overdue:
            return "exclamationmark.circle.fill"
        case .dueToday:
            return "clock.badge.exclamationmark"
        }
    }

    public var sortRank: Int {
        switch self {
        case .overdue:
            return 0
        case .dueToday:
            return 1
        }
    }
}

/// One explainable priority matter row on the Today screen.
public struct TodayDueMatterItem: Identifiable, Sendable, Equatable, Hashable {
    public var id: UUID { matter.id }
    public let matter: Matter
    public let urgency: TodayDueUrgency
    public let reasonText: String
    public let dueTimeText: String

    public init(
        matter: Matter,
        urgency: TodayDueUrgency,
        reasonText: String,
        dueTimeText: String
    ) {
        self.matter = matter
        self.urgency = urgency
        self.reasonText = reasonText
        self.dueTimeText = dueTimeText
    }
}

/// Inclusive local calendar date range during which the low-frequency 「那年今日」 card is muted.
public struct TodayOnThisDayMuteRange: Identifiable, Sendable, Equatable, Hashable {
    public let id: UUID
    public let startDay: EventCalendarDay
    public let endDay: EventCalendarDay
    public let label: String?
    public let createdAt: Date

    public init(
        id: UUID,
        startDay: EventCalendarDay,
        endDay: EventCalendarDay,
        label: String? = nil,
        createdAt: Date
    ) {
        self.id = id
        self.startDay = startDay
        self.endDay = endDay
        self.label = label
        self.createdAt = createdAt
    }

    public func contains(_ day: EventCalendarDay) -> Bool {
        day >= startDay && day <= endDay
    }

    public var rangeDisplayText: String {
        if startDay == endDay {
            return startDay.isoString
        }
        return "\(startDay.isoString) 至 \(endDay.isoString)"
    }
}

/// Persistent settings for the low-frequency 「那年今日」 card (AC6).
public struct TodayOnThisDaySettings: Sendable, Equatable, Hashable {
    public let isEnabled: Bool
    public let mutedRanges: [TodayOnThisDayMuteRange]

    public init(
        isEnabled: Bool = true,
        mutedRanges: [TodayOnThisDayMuteRange] = []
    ) {
        self.isEnabled = isEnabled
        self.mutedRanges = mutedRanges
    }

    public func activeMuteRange(on day: EventCalendarDay) -> TodayOnThisDayMuteRange? {
        mutedRanges.first { $0.contains(day) }
    }

    public func isMuted(on day: EventCalendarDay) -> Bool {
        activeMuteRange(on: day) != nil
    }
}

/// One past-year entry whose occurrence local month & day matches today.
public struct TodayOnThisDayEntry: Identifiable, Sendable, Equatable, Hashable {
    public let id: UUID
    public let occurredDay: EventCalendarDay
    public let yearsAgo: Int
    public let timeText: String
    public let rawText: String

    public init(
        id: UUID,
        occurredDay: EventCalendarDay,
        yearsAgo: Int,
        timeText: String,
        rawText: String
    ) {
        self.id = id
        self.occurredDay = occurredDay
        self.yearsAgo = yearsAgo
        self.timeText = timeText
        self.rawText = rawText
    }
}

/// Complete deterministic projection rendered by `TodayScreen`.
public struct TodaySnapshot: Sendable, Equatable {
    public static let maxPriorityItems = 3

    public let today: EventCalendarDay
    public let evaluationDate: Date
    public let allDueMatters: [TodayDueMatterItem]
    public let topThreeMatters: [TodayDueMatterItem]
    public let waitingAndSnoozedCount: Int
    public let pinnedCards: [TodayPinnedCardConfig]
    public let onThisDaySettings: TodayOnThisDaySettings
    public let onThisDayEntries: [TodayOnThisDayEntry]
    public let currentWeekSummary: StageReviewSummary?

    public init(
        today: EventCalendarDay,
        evaluationDate: Date,
        allDueMatters: [TodayDueMatterItem],
        waitingAndSnoozedCount: Int = 0,
        pinnedCards: [TodayPinnedCardConfig],
        onThisDaySettings: TodayOnThisDaySettings,
        onThisDayEntries: [TodayOnThisDayEntry],
        currentWeekSummary: StageReviewSummary? = nil
    ) {
        self.today = today
        self.evaluationDate = evaluationDate
        self.allDueMatters = allDueMatters
        self.topThreeMatters = Array(allDueMatters.prefix(Self.maxPriorityItems))
        self.waitingAndSnoozedCount = waitingAndSnoozedCount
        self.pinnedCards = pinnedCards
        self.onThisDaySettings = onThisDaySettings
        self.onThisDayEntries = onThisDayEntries
        self.currentWeekSummary = currentWeekSummary
    }

    public var visiblePinnedCards: [TodayPinnedCardConfig] {
        pinnedCards.filter { !$0.isHidden }
    }

    public var hiddenPinnedCards: [TodayPinnedCardConfig] {
        pinnedCards.filter { $0.isHidden }
    }

    public var hasOverflowDueMatters: Bool {
        allDueMatters.count > Self.maxPriorityItems
    }

    public var overflowDueMatterCount: Int {
        max(0, allDueMatters.count - Self.maxPriorityItems)
    }

    public var isOnThisDayVisible: Bool {
        onThisDaySettings.isEnabled
            && !onThisDaySettings.isMuted(on: today)
            && !onThisDayEntries.isEmpty
    }

    public static func empty(today: EventCalendarDay, evaluationDate: Date) -> TodaySnapshot {
        TodaySnapshot(
            today: today,
            evaluationDate: evaluationDate,
            allDueMatters: [],
            pinnedCards: TodayPinnedCardConfig.defaults(),
            onThisDaySettings: TodayOnThisDaySettings(),
            onThisDayEntries: []
        )
    }
}

/// Deterministic formatting helpers shared by Today's pinned summary cards and unit tests.
public enum TodayPinnedCardCopy {
    /// Builds multi-currency main value and imported source note (including friendly collection
    /// `observedAt` timestamp) for the `spendSummary` pinned card without ever mixing currencies.
    public static func spendSummary(
        snapshot: SpendReconciliationSnapshot?,
        timeZone: TimeZone
    ) -> (mainValue: String, sourceNote: String) {
        let mainValue: String = {
            guard let snapshot else { return "暂无支出记录" }
            if !snapshot.currencySummaries.isEmpty {
                let totals = snapshot.currencySummaries
                    .map(\.formattedEffectiveActual)
                    .joined(separator: " / ")
                let unlinked = snapshot.unlinkedCandidates.count
                return unlinked > 0
                    ? "已核对 \(totals) · 待关联 \(unlinked) 笔"
                    : "已核对 \(totals)"
            }
            if !snapshot.unlinkedCandidates.isEmpty {
                return "待关联支出候选 \(snapshot.unlinkedCandidates.count) 笔"
            }
            return "暂无支出记录"
        }()

        let sourceNote: String = {
            guard let snapshot, snapshot.totalSourceExpenseCount > 0 else {
                return TodayPinnedCardKind.spendSummary.sourceDescription
            }
            var parts: [String] = [
                TodayPinnedCardKind.spendSummary.sourceDescription,
                "已导入范围 \(snapshot.totalSourceExpenseCount) 条"
            ]
            if let observedAt = snapshot.latestObservedAt {
                let formatted = SpaceDateFormatter.format(observedAt, timeZone: timeZone)
                parts.append("采集时间 \(formatted)")
            }
            return parts.joined(separator: " · ")
        }()

        return (mainValue, sourceNote)
    }
}

/// Move direction for accessible single-tap pinned card reordering.
public enum TodayCardMoveDirection: Sendable, Equatable {
    case up
    case down
}

/// Persistence & deterministic query seam for PA-09 Today screen.
public protocol TodayStore: Sendable {
    func fetchTodayPinnedCards() throws -> [TodayPinnedCardConfig]
    func saveTodayPinnedCards(_ cards: [TodayPinnedCardConfig]) throws -> [TodayPinnedCardConfig]
    func dismissMatterForToday(matterId: UUID, on day: EventCalendarDay) throws
    func fetchDismissedMatterIds(on day: EventCalendarDay) throws -> Set<UUID>
    func fetchOnThisDaySettings() throws -> TodayOnThisDaySettings
    func setOnThisDayEnabled(_ enabled: Bool) throws -> TodayOnThisDaySettings
    func addOnThisDayMuteRange(
        startDay: EventCalendarDay,
        endDay: EventCalendarDay,
        label: String?
    ) throws -> TodayOnThisDayMuteRange
    func removeOnThisDayMuteRange(id: UUID) throws
    func fetchOnThisDayEntries(for today: EventCalendarDay) throws -> [TodayOnThisDayEntry]
    func fetchTodaySnapshot(at referenceDate: Date, timeZone: TimeZone) throws -> TodaySnapshot
}
