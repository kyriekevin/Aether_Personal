import Foundation

/// Lifecycle state of a local follow-up matter promoted from a confirmed promise.
public enum MatterState: String, Sendable, Equatable, Hashable, CaseIterable {
    case pending
    case waitingForReply = "waiting_for_reply"
    case snoozed
    case paused
    case done
    case abandoned

    public var isTerminal: Bool {
        self == .done || self == .abandoned
    }

    public var isActive: Bool {
        switch self {
        case .pending, .waitingForReply, .snoozed:
            return true
        case .paused, .done, .abandoned:
            return false
        }
    }

    public var displayTitle: String {
        switch self {
        case .pending:
            return "待处理"
        case .waitingForReply:
            return "等回复"
        case .snoozed:
            return "稍后处理"
        case .paused:
            return "已暂停"
        case .done:
            return "已完成"
        case .abandoned:
            return "已放弃"
        }
    }

    public var systemImage: String {
        switch self {
        case .pending:
            return "circle.inset.filled"
        case .waitingForReply:
            return "hourglass"
        case .snoozed:
            return "moon.zzz"
        case .paused:
            return "pause.circle.fill"
        case .done:
            return "checkmark.circle.fill"
        case .abandoned:
            return "xmark.circle.fill"
        }
    }

    /// Explicit legal state transition guard.
    /// Terminal states (`done`, `abandoned`) can ONLY leave via explicit `reopen` -> `.pending`.
    public func canTransition(to next: MatterState, viaReopen: Bool = false) -> Bool {
        if viaReopen {
            return isTerminal && next == .pending
        }
        switch self {
        case .pending, .waitingForReply, .snoozed:
            return next == .waitingForReply || next == .snoozed || next == .done || next == .abandoned || next == .paused
        case .paused:
            return next == .abandoned
        case .done, .abandoned:
            return false
        }
    }
}

/// Immutable timeline event recorded for every matter lifecycle step.
public enum MatterHistoryKind: String, Sendable, Equatable, Hashable, CaseIterable {
    case promoted
    case waitingSet = "waiting_set"
    case snoozed
    case completed
    case abandoned
    case reopened
    case sourceUndonePaused = "source_undone_paused"

    public var displayTitle: String {
        switch self {
        case .promoted:
            return "转为跟进事项"
        case .waitingSet:
            return "设置等待回复"
        case .snoozed:
            return "设置稍后处理"
        case .completed:
            return "标记完成"
        case .abandoned:
            return "放弃跟进"
        case .reopened:
            return "手动重新打开"
        case .sourceUndonePaused:
            return "原承诺撤回，事项已暂停"
        }
    }

    public var systemImage: String {
        switch self {
        case .promoted:
            return "arrow.up.forward.circle"
        case .waitingSet:
            return "hourglass"
        case .snoozed:
            return "moon.zzz"
        case .completed:
            return "checkmark.circle.fill"
        case .abandoned:
            return "xmark.circle.fill"
        case .reopened:
            return "arrow.counterclockwise.circle"
        case .sourceUndonePaused:
            return "pause.circle.fill"
        }
    }
}

public struct MatterHistoryEvent: Identifiable, Sendable, Equatable, Hashable {
    public let id: UUID
    public let matterId: UUID
    public let kind: MatterHistoryKind
    public let fromState: MatterState?
    public let toState: MatterState
    public let detail: String
    public let triggerAt: Date?
    public let waitingOn: String?
    public let occurredAt: Date
    public let timeZone: EventTimeZone
    public let seq: Int64

    public init(
        id: UUID,
        matterId: UUID,
        kind: MatterHistoryKind,
        fromState: MatterState?,
        toState: MatterState,
        detail: String,
        triggerAt: Date?,
        waitingOn: String?,
        occurredAt: Date,
        timeZone: EventTimeZone,
        seq: Int64
    ) {
        self.id = id
        self.matterId = matterId
        self.kind = kind
        self.fromState = fromState
        self.toState = toState
        self.detail = detail
        self.triggerAt = triggerAt
        self.waitingOn = waitingOn
        self.occurredAt = occurredAt
        self.timeZone = timeZone
        self.seq = seq
    }

    public var occurredAtText: String {
        timeZone.format(occurredAt, pattern: MatterTimeHelper.dateTimeFormatPattern)
    }
}

/// One durable local follow-up matter promoted 1-to-1 from a confirmed `.promise` `LocalResult`.
public struct Matter: Identifiable, Sendable, Equatable, Hashable {
    public let id: UUID
    public let sourceLocalResultId: UUID
    public let sourceEntryId: UUID
    public let sourceVersionNumber: Int
    public let title: String
    public let nextStep: String
    public let state: MatterState
    public let triggerAt: Date?
    public let timeZone: EventTimeZone
    public let waitingOn: String?
    public let terminalReason: String?
    public let pausedReason: String?
    public let revision: Int
    public let createdAt: Date
    public let updatedAt: Date

    public init(
        id: UUID,
        sourceLocalResultId: UUID,
        sourceEntryId: UUID,
        sourceVersionNumber: Int,
        title: String,
        nextStep: String,
        state: MatterState,
        triggerAt: Date?,
        timeZone: EventTimeZone,
        waitingOn: String?,
        terminalReason: String?,
        pausedReason: String?,
        revision: Int,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.sourceLocalResultId = sourceLocalResultId
        self.sourceEntryId = sourceEntryId
        self.sourceVersionNumber = sourceVersionNumber
        self.title = title
        self.nextStep = nextStep
        self.state = state
        self.triggerAt = triggerAt
        self.timeZone = timeZone
        self.waitingOn = waitingOn
        self.terminalReason = terminalReason
        self.pausedReason = pausedReason
        self.revision = revision
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public static let sourceUndonePausedMessage = "原承诺已撤回，事项已暂停"

    public func isActionable(at referenceDate: Date) -> Bool {
        switch state {
        case .pending:
            guard let triggerAt else { return true }
            return referenceDate >= triggerAt
        case .waitingForReply, .snoozed:
            guard let triggerAt else { return false }
            return referenceDate >= triggerAt
        case .paused, .done, .abandoned:
            return false
        }
    }

    public func isUpcoming(at referenceDate: Date) -> Bool {
        state.isActive && !isActionable(at: referenceDate)
    }

    public var isClosedOrPaused: Bool {
        state.isTerminal || state == .paused
    }

    public var triggerAtText: String? {
        guard let triggerAt else { return nil }
        return timeZone.format(triggerAt, pattern: MatterTimeHelper.dateTimeFormatPattern)
    }

    public func statusSummary(at referenceDate: Date) -> String {
        switch state {
        case .pending:
            if isActionable(at: referenceDate) {
                return "已到处理时间"
            }
            if let triggerAtText {
                return "预计 \(triggerAtText) 到时可处理"
            }
            return "待处理"
        case .waitingForReply:
            let target = waitingOn ?? "对方"
            if isActionable(at: referenceDate) {
                return "已到最迟约定时间，仍在等「\(target)」回复"
            }
            if let triggerAtText {
                return "等「\(target)」回复 · 最迟 \(triggerAtText)"
            }
            return "等「\(target)」回复"
        case .snoozed:
            if isActionable(at: referenceDate) {
                return "稍后处理时间已到"
            }
            if let triggerAtText {
                return "已稍后处理 · \(triggerAtText) 到时"
            }
            return "稍后处理"
        case .paused:
            return pausedReason ?? Self.sourceUndonePausedMessage
        case .done:
            if let terminalReason, !terminalReason.isEmpty {
                return "已完成：\(terminalReason)"
            }
            return "已完成"
        case .abandoned:
            if let terminalReason, !terminalReason.isEmpty {
                return "已放弃：\(terminalReason)"
            }
            return "已放弃"
        }
    }
}

public struct MatterGuard: Sendable, Equatable, Hashable {
    public let id: UUID
    public let expectedRevision: Int

    public init(id: UUID, expectedRevision: Int) {
        self.id = id
        self.expectedRevision = expectedRevision
    }

    public init(_ matter: Matter) {
        self.init(id: matter.id, expectedRevision: matter.revision)
    }
}

public struct MatterPromotionReceipt: Sendable, Equatable {
    public let matter: Matter
    public let wasDeduplicated: Bool

    public init(matter: Matter, wasDeduplicated: Bool) {
        self.matter = matter
        self.wasDeduplicated = wasDeduplicated
    }
}

/// Deterministic timezone-aware schedule helpers built strictly from injected clock inputs.
public enum MatterTimeHelper {
    /// Shared date/time display format across matter models, persistence details, and UI.
    public static let dateTimeFormatPattern = "yyyy-MM-dd HH:mm"

    /// Tonight at 20:00 in `timeZone`, or `now` if 20:00 has already passed today.
    public static func defaultTonightTrigger(from now: Date, in timeZone: TimeZone) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var components = calendar.dateComponents([.year, .month, .day], from: now)
        components.hour = 20
        components.minute = 0
        components.second = 0
        guard let tonight = calendar.date(from: components) else {
            return now
        }
        return now < tonight ? tonight : now
    }

    /// Next future deferred trigger: tonight at 20:00 in `timeZone` when `now` is strictly before
    /// 20:00, otherwise tomorrow morning at 09:00 in `timeZone`. Guaranteed to be after `now`.
    public static func nextDeferredTrigger(from now: Date, in timeZone: TimeZone) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var components = calendar.dateComponents([.year, .month, .day], from: now)
        components.hour = 20
        components.minute = 0
        components.second = 0
        if let tonight = calendar.date(from: components), now < tonight {
            return tonight
        }
        return tomorrowMorning(from: now, in: timeZone)
    }

    /// Waiting deadline N days from `now` in `timeZone`, keeping the same wall-clock time.
    public static func waitingDeadline(from now: Date, days: Int, in timeZone: TimeZone) -> Date {
        let clamped = max(1, days)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.date(byAdding: .day, value: clamped, to: now)
            ?? now.addingTimeInterval(TimeInterval(clamped * 86_400))
    }

    /// Snooze N hours from `now`.
    public static func snoozeHours(from now: Date, hours: Int) -> Date {
        now.addingTimeInterval(TimeInterval(max(1, hours) * 3_600))
    }

    /// Tomorrow morning at 09:00 in `timeZone`.
    public static func tomorrowMorning(from now: Date, in timeZone: TimeZone) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        guard let nextDay = calendar.date(byAdding: .day, value: 1, to: now) else {
            return now.addingTimeInterval(86_400)
        }
        var components = calendar.dateComponents([.year, .month, .day], from: nextDay)
        components.hour = 9
        components.minute = 0
        components.second = 0
        return calendar.date(from: components) ?? nextDay
    }
}

public protocol MatterStore: Sendable {
    func promotePromise(localResultId: UUID, nextStep: String?, triggerAt: Date?) throws -> MatterPromotionReceipt
    func setMatterWaiting(_ guardToken: MatterGuard, waitingOn: String, triggerAt: Date, nextStep: String?) throws -> Matter
    func snoozeMatter(_ guardToken: MatterGuard, until triggerAt: Date, nextStep: String?) throws -> Matter
    func completeMatter(_ guardToken: MatterGuard, note: String?) throws -> Matter
    func abandonMatter(_ guardToken: MatterGuard, reason: String) throws -> Matter
    func reopenMatter(_ guardToken: MatterGuard, nextStep: String?, triggerAt: Date?) throws -> Matter
    func fetchMatter(id: UUID) throws -> Matter?
    func fetchMatter(bySourceLocalResultId localResultId: UUID) throws -> Matter?
    func fetchMatters() throws -> [Matter]
    func fetchActionableMatters(at referenceDate: Date) throws -> [Matter]
    func fetchMatterHistory(matterId: UUID) throws -> [MatterHistoryEvent]
}
