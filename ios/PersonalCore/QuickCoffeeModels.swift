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

/// One row in the expanded today detail. Quick taps and confirmed coffee from manual notes are
/// listed separately so each source is counted once and mg is only shown when explicitly given.
public struct QuickCoffeeDetailItem: Identifiable, Sendable, Equatable {
    public let id: String
    public let title: String
    public let timeText: String
    public let cups: Int
    public let doseText: String

    public init(
        id: String,
        title: String,
        timeText: String,
        cups: Int,
        doseText: String
    ) {
        self.id = id
        self.title = title
        self.timeText = timeText
        self.cups = cups
        self.doseText = doseText
    }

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

/// Derived counts and detail over quick taps and the existing local-result coffee entries.
/// Counts always include only confirmed cups on the requested occurrence local day.
public enum QuickCoffeeSummary {
    /// Confirmed quick cups on `day`.
    public static func quickCupCount(on day: EventCalendarDay, logs: [QuickCoffeeLog]) -> Int {
        logs.filter { $0.state == .confirmed && $0.occurredDay == day }.count
    }

    /// Confirmed coffee cups that belong to a manual entry whose occurrence local day is `day`.
    /// Each confirmed local-result coffee row is counted exactly once.
    public static func manualCoffeeCupCount(
        on day: EventCalendarDay,
        entries: [TimelineEntry],
        localResults: [LocalResult]
    ) -> Int {
        let entriesById = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return localResults.reduce(0) { total, result in
            guard result.state == .confirmed,
                  case .coffee(let cups) = result.kind,
                  let entry = entriesById[result.entryId],
                  entry.eventDay == day else {
                return total
            }
            return total + cups
        }
    }

    /// Today's total confirmed cups: quick taps plus confirmed manual-entry coffee, each once.
    public static func confirmedCupCount(
        on day: EventCalendarDay,
        logs: [QuickCoffeeLog],
        entries: [TimelineEntry],
        localResults: [LocalResult]
    ) -> Int {
        quickCupCount(on: day, logs: logs)
            + manualCoffeeCupCount(on: day, entries: entries, localResults: localResults)
    }

    /// Summary line for explicitly recorded caffeine. Never invents milligrams for unknown cups.
    public static func doseSummaryText(
        on day: EventCalendarDay,
        logs: [QuickCoffeeLog],
        entries: [TimelineEntry],
        localResults: [LocalResult]
    ) -> String {
        let confirmedLogs = logs.filter { $0.state == .confirmed && $0.occurredDay == day }
        let manualCups = manualCoffeeCupCount(on: day, entries: entries, localResults: localResults)
        let totalCups = confirmedLogs.count + manualCups
        guard totalCups > 0 else { return "尚无剂量记录" }
        let explicitMg = confirmedLogs.compactMap(\.caffeineMg).reduce(0, +)
        let unknownCups = confirmedLogs.filter { $0.caffeineMg == nil }.count + manualCups
        if explicitMg <= 0 {
            return "剂量未知"
        }
        if unknownCups == 0 {
            return "已记录剂量 \(explicitMg) 毫克"
        }
        return "已记录剂量 \(explicitMg) 毫克 · 其余 \(unknownCups) 杯未知"
    }

    /// Expanded detail rows for confirmed cups on `day` (quick taps and manual-entry coffee).
    /// Undone quick taps and suggested/undone manual coffee are excluded; manual coffee never
    /// invents a dose.
    public static func detailItems(
        on day: EventCalendarDay,
        logs: [QuickCoffeeLog],
        entries: [TimelineEntry],
        localResults: [LocalResult]
    ) -> [QuickCoffeeDetailItem] {
        let quickItems = logs.filter { $0.state == .confirmed && $0.occurredDay == day }.map { log in
            QuickCoffeeDetailItem(
                id: log.id.uuidString,
                title: "一点记",
                timeText: log.occurredTimeText,
                cups: 1,
                doseText: log.doseText
            )
        }
        let entriesById = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let manualItems = localResults.compactMap { result -> QuickCoffeeDetailItem? in
            guard result.state == .confirmed,
                  case .coffee(let cups) = result.kind,
                  let entry = entriesById[result.entryId],
                  entry.eventDay == day else {
                return nil
            }
            return QuickCoffeeDetailItem(
                id: "manual-\(result.id.uuidString)",
                title: "来自记录",
                timeText: entry.rowTimeText,
                cups: cups,
                doseText: "未知"
            )
        }
        return quickItems + manualItems
    }
}
