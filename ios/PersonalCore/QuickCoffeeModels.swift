import Foundation

/// State of one one-tap quick coffee log. A tap is recorded as `confirmed` immediately; undo
/// converges that same log to `undone` without deleting the record.
public enum QuickCoffeeState: String, Sendable, Equatable {
    case confirmed
    case undone
}

/// One one-tap coffee cup logged from the timeline quick action. Each gesture has its own stable
/// `requestId` so replaying the same operation stays idempotent while distinct taps each count.
/// `caffeineMg` is nil unless the caller explicitly supplied a dose; it is never estimated.
public struct QuickCoffeeLog: Identifiable, Sendable, Equatable, Hashable {
    public let id: UUID
    public let requestId: String
    public let occurredAt: Date
    public let originalTimeZone: EventTimeZone
    public let occurredDay: EventCalendarDay
    public let receivedAt: Date
    public let caffeineMg: Int?
    public let state: QuickCoffeeState
    public let revision: Int
    public let createdAt: Date
    public let updatedAt: Date

    public init(
        id: UUID,
        requestId: String,
        occurredAt: Date,
        originalTimeZone: EventTimeZone,
        occurredDay: EventCalendarDay,
        receivedAt: Date,
        caffeineMg: Int?,
        state: QuickCoffeeState,
        revision: Int,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.requestId = requestId
        self.occurredAt = occurredAt
        self.originalTimeZone = originalTimeZone
        self.occurredDay = occurredDay
        self.receivedAt = receivedAt
        self.caffeineMg = caffeineMg
        self.state = state
        self.revision = revision
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var occurredTimeText: String {
        originalTimeZone.format(occurredAt, pattern: "HH:mm")
    }

    public var doseText: String {
        if let caffeineMg {
            return "\(caffeineMg) 毫克"
        }
        return "未知"
    }
}

/// Receipt returned by a quick coffee tap. `wasDeduplicated` is true when the same operation
/// request id was replayed instead of creating a second cup.
public struct QuickCoffeeRecordReceipt: Sendable, Equatable {
    public let log: QuickCoffeeLog
    public let wasDeduplicated: Bool

    public init(log: QuickCoffeeLog, wasDeduplicated: Bool) {
        self.log = log
        self.wasDeduplicated = wasDeduplicated
    }
}

/// Domain source of one confirmed coffee row, with its user-facing title. Callers and tests
/// discriminate by source rather than matching on localized display text.
public enum QuickCoffeeDetailSource: String, Sendable, Equatable {
    case quickTap
    case watchTap
    case manualEntry

    public var title: String {
        switch self {
        case .quickTap:
            return "一点记"
        case .watchTap:
            return "来自手表"
        case .manualEntry:
            return "来自记录"
        }
    }
}

/// One row in the expanded today detail. Quick taps and confirmed coffee from manual notes are
/// listed separately so each source is counted once and mg is only shown when explicitly given.
public struct QuickCoffeeDetailItem: Identifiable, Sendable, Equatable {
    public let id: String
    public let source: QuickCoffeeDetailSource
    public let timeText: String
    public let cups: Int
    public let doseText: String

    public init(
        id: String,
        source: QuickCoffeeDetailSource,
        timeText: String,
        cups: Int,
        doseText: String
    ) {
        self.id = id
        self.source = source
        self.timeText = timeText
        self.cups = cups
        self.doseText = doseText
    }

    public var title: String { source.title }

    public var summaryText: String {
        "\(title) \(timeText) · \(cups) 杯 · 剂量 \(doseText)"
    }
}

/// Persistence seam for the timeline quick coffee action. Occurrence time and local day come from
/// the store clock; the app never accesses HealthKit or the network for this feature.
public protocol QuickCoffeeStore: Sendable {
    func recordQuickCoffee(requestId: String, caffeineMg: Int?) throws -> QuickCoffeeRecordReceipt
    func undoQuickCoffee(id: UUID) throws -> QuickCoffeeLog
    func fetchQuickCoffeeLogs() throws -> [QuickCoffeeLog]
}

/// Extended persistence seam used by Apple Watch intake to reuse PA-06 storage while preserving
/// the Watch's original occurrence instant, time zone, and local calendar day (AC3 cross-midnight).
public protocol WatchCoffeeIntakeStore: QuickCoffeeStore {
    func recordQuickCoffee(
        requestId: String,
        caffeineMg: Int?,
        occurredAt: Date,
        originalTimeZone: EventTimeZone,
        occurredDay: EventCalendarDay
    ) throws -> QuickCoffeeRecordReceipt

    func fetchPrivacyWipeEpoch() throws -> Int64
}

extension QuickCoffeeLog {
    /// True when this coffee log was received from the paired Apple Watch.
    public var isFromWatch: Bool {
        WatchCoffeeProtocol.isWatchRequestId(requestId)
    }
}

/// Immutable per-day input derived once from logs, entries and local results. Every count, dose
/// summary and detail row reads from this single snapshot so the AC3 counting rule (confirmed
/// quick cups on `day` plus each confirmed manual-entry coffee once) lives in one place.
public struct QuickCoffeeSnapshot: Sendable, Equatable {
    public let day: EventCalendarDay
    public let quickCupCount: Int
    public let manualCupCount: Int
    public let totalCups: Int
    public let doseSummaryText: String
    public let detailItems: [QuickCoffeeDetailItem]

    public init(
        day: EventCalendarDay,
        logs: [QuickCoffeeLog],
        entries: [TimelineEntry],
        localResults: [LocalResult]
    ) {
        let confirmedLogs = logs.filter { $0.state == .confirmed && $0.occurredDay == day }
        var entryIndexById: [UUID: (index: Int, entry: TimelineEntry)] = [:]
        for (index, entry) in entries.enumerated() where entryIndexById[entry.id] == nil {
            entryIndexById[entry.id] = (index, entry)
        }
        var rankedManualItems: [(entryIndex: Int, resultId: String, item: QuickCoffeeDetailItem)] = []
        for result in localResults {
            guard result.state == .confirmed,
                  case .coffee(let cups) = result.kind,
                  let found = entryIndexById[result.entryId],
                  found.entry.eventDay == day else {
                continue
            }
            rankedManualItems.append((
                entryIndex: found.index,
                resultId: result.id.uuidString,
                item: QuickCoffeeDetailItem(
                    id: "manual-\(result.id.uuidString)",
                    source: .manualEntry,
                    timeText: found.entry.rowTimeText,
                    cups: cups,
                    doseText: "未知"
                )
            ))
        }
        rankedManualItems.sort {
            if $0.entryIndex != $1.entryIndex {
                return $0.entryIndex < $1.entryIndex
            }
            return $0.resultId < $1.resultId
        }
        let manualItems = rankedManualItems.map(\.item)
        let quickItems = confirmedLogs.map { log in
            QuickCoffeeDetailItem(
                id: log.id.uuidString,
                source: log.isFromWatch ? .watchTap : .quickTap,
                timeText: log.occurredTimeText,
                cups: 1,
                doseText: log.doseText
            )
        }
        let manualCups = manualItems.reduce(0) { $0 + $1.cups }
        let total = confirmedLogs.count + manualCups

        let doseText: String
        if total == 0 {
            doseText = "尚无剂量记录"
        } else {
            let explicitMg = confirmedLogs.compactMap(\.caffeineMg).reduce(0, +)
            let unknownCups = confirmedLogs.filter { $0.caffeineMg == nil }.count + manualCups
            if explicitMg <= 0 {
                doseText = "剂量未知"
            } else if unknownCups == 0 {
                doseText = "已记录剂量 \(explicitMg) 毫克"
            } else {
                doseText = "已记录剂量 \(explicitMg) 毫克 · 其余 \(unknownCups) 杯未知"
            }
        }

        self.day = day
        self.quickCupCount = confirmedLogs.count
        self.manualCupCount = manualCups
        self.totalCups = total
        self.doseSummaryText = doseText
        self.detailItems = quickItems + manualItems
    }
}

/// Entry point for the shared per-day snapshot used by the timeline card, tap/undo action
/// announcements and tests.
public enum QuickCoffeeSummary {
    public static func snapshot(
        on day: EventCalendarDay,
        logs: [QuickCoffeeLog],
        entries: [TimelineEntry],
        localResults: [LocalResult]
    ) -> QuickCoffeeSnapshot {
        QuickCoffeeSnapshot(day: day, logs: logs, entries: entries, localResults: localResults)
    }
}
