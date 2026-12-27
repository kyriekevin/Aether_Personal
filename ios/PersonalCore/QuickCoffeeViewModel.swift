import Foundation
import Observation

/// View model for the timeline one-tap coffee action. It keeps the persisted quick coffee logs,
/// exposes immediate tap/undo receipts and maps storage errors into short Chinese messages.
@MainActor
@Observable
public final class QuickCoffeeViewModel {
    public private(set) var logs: [QuickCoffeeLog] = []
    public private(set) var errorMessage: String?
    public private(set) var storageErrorMessage: String?

    /// Published local day used by the card and undo targeting. Reading `today` observes this
    /// stored value so a rollover refresh triggers a SwiftUI re-render.
    private var observedToday: EventCalendarDay

    private var store: (any QuickCoffeeStore)?
    private let storeFactory: (@Sendable () throws -> any QuickCoffeeStore)?
    private let clock: any TimelineClock
    private var pendingRecordRequestId: String?

    private static let storeUnavailableMessage = "无法打开本机档案，请重试"

    private init(
        store: (any QuickCoffeeStore)?,
        storeFactory: (@Sendable () throws -> any QuickCoffeeStore)?,
        clock: any TimelineClock
    ) {
        self.store = store
        self.storeFactory = storeFactory
        self.clock = clock
        self.observedToday = EventCalendarDay(date: clock.now(), timeZone: clock.currentTimeZone())
    }

    public convenience init(store: any QuickCoffeeStore, clock: any TimelineClock = SystemTimelineClock()) {
        self.init(store: store, storeFactory: nil, clock: clock)
    }

    public convenience init(
        storeFactory: @escaping @Sendable () throws -> any QuickCoffeeStore,
        clock: any TimelineClock = SystemTimelineClock()
    ) {
        self.init(store: nil, storeFactory: storeFactory, clock: clock)
    }

    /// Today's occurrence day. Reads the observed stored day so a midnight/foreground refresh
    /// invalidates SwiftUI views depending on it.
    public var today: EventCalendarDay { observedToday }

    /// Republishes `today` from the injected clock. Called on foreground/scene activation and at
    /// the next local midnight while active; returns true when the local day changed.
    @discardableResult
    public func refreshToday() -> Bool {
        let current = EventCalendarDay(date: clock.now(), timeZone: clock.currentTimeZone())
        guard current != observedToday else { return false }
        observedToday = current
        // Never carry a prior day's unresolved tap request across local midnight into a new day.
        pendingRecordRequestId = nil
        return true
    }

    /// Sleeps until the next local midnight and refreshes `today`, repeating while the task stays
    /// active. Cancelled by SwiftUI when the scene leaves the active state.
    public func runMidnightRefreshLoop() async {
        while !Task.isCancelled {
            let now = clock.now()
            let timeZone = clock.currentTimeZone()
            guard let nextMidnight = Self.nextLocalMidnight(after: now, timeZone: timeZone) else { return }
            let interval = nextMidnight.timeIntervalSince(now)
            guard interval > 0 else { return }
            try? await Task.sleep(for: .seconds(interval))
            if Task.isCancelled { return }
            refreshToday()
        }
    }

    private static func nextLocalMidnight(after date: Date, timeZone: TimeZone) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let startOfDay = calendar.startOfDay(for: date)
        return calendar.date(byAdding: .day, value: 1, to: startOfDay)
    }

    /// Most recent log created on `day`, used for today's immediate receipt row.
    private func latestLog(on day: EventCalendarDay) -> QuickCoffeeLog? {
        logs.last { $0.occurredDay == day }
    }

    public var latestTodayLog: QuickCoffeeLog? { latestLog(on: today) }

    /// True only when today's latest tap is confirmed and no pending tap identity is unresolved.
    /// While a committed tap awaits its receipt refresh/retry, undo stays suppressed so it can
    /// never target a stale earlier cup.
    public var canUndoLatestTap: Bool {
        pendingRecordRequestId == nil && latestTodayLog?.state == .confirmed
    }

    @discardableResult
    public func loadLogs() -> Bool {
        refreshToday()
        guard let activeStore = ensureStore() else {
            return false
        }
        do {
            logs = try activeStore.fetchQuickCoffeeLogs()
            storageErrorMessage = nil
            return true
        } catch {
            storageErrorMessage = "无法读取本机档案，请重试"
            return false
        }
    }

    /// Records one cup from one tap gesture. `requestId` is only supplied for explicit replay or
    /// retry of the same operation; ordinary taps generate a fresh identity per gesture.
    @discardableResult
    public func recordTap(requestId: String? = nil, caffeineMg: Int? = nil) -> QuickCoffeeRecordReceipt? {
        refreshToday()
        let explicitRequestId = requestId != nil
        let resolvedRequestId = requestId ?? pendingRecordRequestId ?? UUID().uuidString
        return withStore(
            failureMessage: "未能保存这一杯，请重试",
            onFailure: { error in
                if !explicitRequestId, !Self.isPreWriteValidationError(error) {
                    self.pendingRecordRequestId = resolvedRequestId
                }
                // The commit may have succeeded before the refresh failed: try to reload so the
                // display catches up, and keep undo suppressed through the pending identity.
                if let activeStore = self.store, let refreshed = try? activeStore.fetchQuickCoffeeLogs() {
                    self.logs = refreshed
                }
            }
        ) { activeStore in
            let receipt = try activeStore.recordQuickCoffee(requestId: resolvedRequestId, caffeineMg: caffeineMg)
            logs = try activeStore.fetchQuickCoffeeLogs()
            pendingRecordRequestId = nil
            errorMessage = nil
            storageErrorMessage = nil
            return receipt
        }
    }

    /// Immediately undoes the most recent tap of today's occurrence day. A day with no tap has
    /// nothing to undo, and repeating undo on an already undone latest tap converges to the same
    /// state without removing an earlier cup. Suppressed while a pending tap identity is unresolved.
    @discardableResult
    public func undoLastTap() -> QuickCoffeeLog? {
        refreshToday()
        guard pendingRecordRequestId == nil else { return nil }
        guard let latestToday = latestTodayLog else { return nil }
        return undoQuickCoffee(id: latestToday.id)
    }

    /// Undoes one specific quick coffee log by id (idempotent). Public read/mutation API for
    /// callers and tests that target an explicit cup; the main card only undoes today's latest tap.
    @discardableResult
    public func undoQuickCoffee(id: UUID) -> QuickCoffeeLog? {
        refreshToday()
        return withStore(failureMessage: "未能撤回这一杯，请重试") { activeStore in
            let updated = try activeStore.undoQuickCoffee(id: id)
            logs = try activeStore.fetchQuickCoffeeLogs()
            errorMessage = nil
            storageErrorMessage = nil
            return updated
        }
    }

    private static func isPreWriteValidationError(_ error: Error) -> Bool {
        if case TimelineStoreError.invalidQuickCoffee = error {
            return true
        }
        return false
    }

    private static func errorText(for error: Error, fallback: String) -> String {
        switch error {
        case TimelineStoreError.invalidQuickCoffee(let reason):
            return reason
        case TimelineStoreError.quickCoffeeNotFound:
            return "未找到这一杯记录"
        default:
            return fallback
        }
    }

    /// Shared store-open and error-mapping scaffolding for tap/undo operations.
    private func withStore<T>(
        failureMessage: String,
        onFailure: (Error) -> Void = { _ in },
        _ operation: (any QuickCoffeeStore) throws -> T
    ) -> T? {
        guard let activeStore = ensureStore() else {
            errorMessage = Self.storeUnavailableMessage
            return nil
        }
        do {
            return try operation(activeStore)
        } catch {
            onFailure(error)
            errorMessage = Self.errorText(for: error, fallback: failureMessage)
            return nil
        }
    }

    private func ensureStore() -> (any QuickCoffeeStore)? {
        if let existing = store {
            return existing
        }
        guard let storeFactory else {
            storageErrorMessage = Self.storeUnavailableMessage
            return nil
        }
        do {
            let opened = try storeFactory()
            store = opened
            return opened
        } catch {
            storageErrorMessage = Self.storeUnavailableMessage
            return nil
        }
    }
}
