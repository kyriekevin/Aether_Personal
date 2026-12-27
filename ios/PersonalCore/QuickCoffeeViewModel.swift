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
    public private(set) var lastReceipt: QuickCoffeeRecordReceipt?

    private var store: (any QuickCoffeeStore)?
    private let storeFactory: (@Sendable () throws -> any QuickCoffeeStore)?
    private let clock: any TimelineClock
    private var pendingRecordRequestId: String?

    private init(
        store: (any QuickCoffeeStore)?,
        storeFactory: (@Sendable () throws -> any QuickCoffeeStore)?,
        clock: any TimelineClock
    ) {
        self.store = store
        self.storeFactory = storeFactory
        self.clock = clock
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

    public var today: EventCalendarDay {
        EventCalendarDay(date: clock.now(), timeZone: clock.currentTimeZone())
    }

    /// Most recently created log (by creation order).
    public var latestLog: QuickCoffeeLog? { logs.last }

    /// Most recent log created on `day`, used for today's immediate receipt row.
    public func latestLog(on day: EventCalendarDay) -> QuickCoffeeLog? {
        logs.last { $0.occurredDay == day }
    }

    public var latestTodayLog: QuickCoffeeLog? { latestLog(on: today) }

    public var canUndoLatestTap: Bool {
        latestTodayLog?.state == .confirmed
    }

    public func clearError() {
        errorMessage = nil
    }

    @discardableResult
    public func loadLogs() -> Bool {
        guard let activeStore = ensureStore(failureMessage: "无法打开本机档案，请重试") else {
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
        let explicitRequestId = requestId != nil
        let resolvedRequestId = requestId ?? pendingRecordRequestId ?? UUID().uuidString
        guard let activeStore = ensureStore(failureMessage: "无法打开本机档案，请重试") else {
            errorMessage = "无法打开本机档案，请重试"
            return nil
        }
        do {
            let receipt = try activeStore.recordQuickCoffee(requestId: resolvedRequestId, caffeineMg: caffeineMg)
            logs = try activeStore.fetchQuickCoffeeLogs()
            lastReceipt = receipt
            pendingRecordRequestId = nil
            errorMessage = nil
            return receipt
        } catch {
            if !explicitRequestId {
                pendingRecordRequestId = resolvedRequestId
            }
            errorMessage = Self.errorText(for: error, fallback: "未能保存这一杯，请重试")
            return nil
        }
    }

    /// Immediately undoes the most recent tap of today's occurrence day. A day with no tap has
    /// nothing to undo, and repeating undo on an already undone latest tap converges to the same
    /// state without removing an earlier cup.
    @discardableResult
    public func undoLastTap() -> QuickCoffeeLog? {
        guard let activeStore = ensureStore(failureMessage: "无法打开本机档案，请重试") else {
            errorMessage = "无法打开本机档案，请重试"
            return nil
        }
        guard let latestToday = latestTodayLog else {
            return nil
        }
        do {
            let updated = try activeStore.undoQuickCoffee(id: latestToday.id)
            logs = try activeStore.fetchQuickCoffeeLogs()
            errorMessage = nil
            return updated
        } catch {
            errorMessage = Self.errorText(for: error, fallback: "未能撤回这一杯，请重试")
            return nil
        }
    }

    /// Undoes one specific quick coffee log by id (idempotent).
    @discardableResult
    public func undoQuickCoffee(id: UUID) -> QuickCoffeeLog? {
        guard let activeStore = ensureStore(failureMessage: "无法打开本机档案，请重试") else {
            errorMessage = "无法打开本机档案，请重试"
            return nil
        }
        do {
            let updated = try activeStore.undoQuickCoffee(id: id)
            logs = try activeStore.fetchQuickCoffeeLogs()
            errorMessage = nil
            return updated
        } catch {
            errorMessage = Self.errorText(for: error, fallback: "未能撤回这一杯，请重试")
            return nil
        }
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

    private func ensureStore(failureMessage: String) -> (any QuickCoffeeStore)? {
        if let existing = store {
            return existing
        }
        guard let storeFactory else {
            storageErrorMessage = failureMessage
            return nil
        }
        do {
            let opened = try storeFactory()
            store = opened
            return opened
        } catch {
            storageErrorMessage = failureMessage
            return nil
        }
    }
}
