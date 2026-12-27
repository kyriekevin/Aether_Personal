import Foundation
import Observation

@MainActor
@Observable
public final class MatterViewModel {
    public private(set) var matters: [Matter] = []
    public private(set) var actionableMatters: [Matter] = []
    public private(set) var upcomingMatters: [Matter] = []
    public private(set) var closedOrPausedMatters: [Matter] = []
    public private(set) var historyByMatter: [UUID: [MatterHistoryEvent]] = [:]
    public private(set) var evaluationDate: Date
    public private(set) var errorMessage: String?
    public private(set) var storageErrorMessage: String?

    private var store: (any MatterStore)?
    private let storeFactory: (@Sendable () throws -> any MatterStore)?
    private let clock: any TimelineClock
    private var mattersById: [UUID: Matter] = [:]
    private var mattersBySourceLocalResultId: [UUID: Matter] = [:]

    private init(
        store: (any MatterStore)?,
        storeFactory: (@Sendable () throws -> any MatterStore)?,
        clock: any TimelineClock
    ) {
        self.store = store
        self.storeFactory = storeFactory
        self.clock = clock
        self.evaluationDate = clock.now()
    }

    public convenience init(store: any MatterStore, clock: any TimelineClock = SystemTimelineClock()) {
        self.init(store: store, storeFactory: nil, clock: clock)
    }

    public convenience init(
        storeFactory: @escaping @Sendable () throws -> any MatterStore,
        clock: any TimelineClock = SystemTimelineClock()
    ) {
        self.init(store: nil, storeFactory: storeFactory, clock: clock)
    }

    public var now: Date { clock.now() }

    public var timeZone: TimeZone { clock.currentTimeZone() }

    public var actionableCount: Int { actionableMatters.count }

    public func matter(id: UUID) -> Matter? {
        mattersById[id]
    }

    public func matter(forSourceLocalResultId localResultId: UUID) -> Matter? {
        mattersBySourceLocalResultId[localResultId]
    }

    public func history(for matterId: UUID) -> [MatterHistoryEvent] {
        historyByMatter[matterId] ?? []
    }

    public func clearError() {
        errorMessage = nil
    }

    @discardableResult
    public func loadMatters() -> Bool {
        guard let activeStore = ensureStore(failureMessage: "无法打开本机档案，请重试") else {
            return false
        }
        let now = clock.now()
        do {
            let actionable = try activeStore.fetchActionableMatters(at: now)
            let all = try activeStore.fetchMatters()
            applyLoaded(all: all, actionable: actionable, at: now)
            storageErrorMessage = nil
            return true
        } catch {
            storageErrorMessage = "无法读取本机事项，请重试"
            return false
        }
    }

    /// Lightweight refresh specifically for opening/updating the actionable list from the store.
    @discardableResult
    public func refreshActionableMatters() -> Bool {
        loadMatters()
    }

    @discardableResult
    public func loadHistory(for matterId: UUID) -> [MatterHistoryEvent] {
        guard let activeStore = ensureStore(failureMessage: "无法打开本机档案，请重试") else {
            return historyByMatter[matterId] ?? []
        }
        do {
            let events = try activeStore.fetchMatterHistory(matterId: matterId)
            historyByMatter[matterId] = events
            return events
        } catch {
            errorMessage = "无法读取完整过程，请重试"
            return historyByMatter[matterId] ?? []
        }
    }

    @discardableResult
    public func promotePromise(
        localResultId: UUID,
        nextStep: String? = nil,
        triggerAt: Date? = nil
    ) -> MatterPromotionReceipt? {
        guard let activeStore = ensureStore(failureMessage: "无法打开本机档案，请重试") else {
            errorMessage = "无法打开本机档案，请重试"
            return nil
        }
        do {
            let receipt = try activeStore.promotePromise(
                localResultId: localResultId,
                nextStep: nextStep,
                triggerAt: triggerAt
            )
            try reloadAfterMutation(matterId: receipt.matter.id, from: activeStore)
            errorMessage = nil
            return receipt
        } catch {
            errorMessage = Self.userMessage(for: error, fallback: "未能转为跟进事项，请重试")
            return nil
        }
    }

    @discardableResult
    public func setWaiting(
        matterId: UUID,
        waitingOn: String,
        triggerAt: Date,
        nextStep: String? = nil
    ) -> Matter? {
        mutateMatter(id: matterId, fallback: "未能保存等待条件，请重试") { store, guardToken in
            try store.setMatterWaiting(guardToken, waitingOn: waitingOn, triggerAt: triggerAt, nextStep: nextStep)
        }
    }

    @discardableResult
    public func snooze(
        matterId: UUID,
        until triggerAt: Date,
        nextStep: String? = nil
    ) -> Matter? {
        mutateMatter(id: matterId, fallback: "未能保存稍后处理，请重试") { store, guardToken in
            try store.snoozeMatter(guardToken, until: triggerAt, nextStep: nextStep)
        }
    }

    @discardableResult
    public func complete(matterId: UUID, note: String? = nil) -> Matter? {
        mutateMatter(id: matterId, fallback: "未能标记完成，请重试") { store, guardToken in
            try store.completeMatter(guardToken, note: note)
        }
    }

    @discardableResult
    public func abandon(matterId: UUID, reason: String) -> Matter? {
        mutateMatter(id: matterId, fallback: "未能放弃事项，请重试") { store, guardToken in
            try store.abandonMatter(guardToken, reason: reason)
        }
    }

    @discardableResult
    public func reopen(
        matterId: UUID,
        nextStep: String? = nil,
        triggerAt: Date? = nil
    ) -> Matter? {
        mutateMatter(id: matterId, fallback: "未能重新打开事项，请重试") { store, guardToken in
            try store.reopenMatter(guardToken, nextStep: nextStep, triggerAt: triggerAt)
        }
    }

    // MARK: - Private

    private func mutateMatter(
        id: UUID,
        fallback: String,
        _ operation: (any MatterStore, MatterGuard) throws -> Matter
    ) -> Matter? {
        guard let activeStore = ensureStore(failureMessage: "无法打开本机档案，请重试") else {
            errorMessage = "无法打开本机档案，请重试"
            return nil
        }
        guard let current = mattersById[id] ?? (try? activeStore.fetchMatter(id: id)) else {
            errorMessage = "未找到这项事项"
            return nil
        }
        do {
            let updated = try operation(activeStore, MatterGuard(current))
            try reloadAfterMutation(matterId: updated.id, from: activeStore)
            errorMessage = nil
            return updated
        } catch {
            errorMessage = Self.userMessage(for: error, fallback: fallback)
            return nil
        }
    }

    private func reloadAfterMutation(matterId: UUID, from store: any MatterStore) throws {
        let now = clock.now()
        let actionable = try store.fetchActionableMatters(at: now)
        let all = try store.fetchMatters()
        let history = try store.fetchMatterHistory(matterId: matterId)
        applyLoaded(all: all, actionable: actionable, at: now)
        historyByMatter[matterId] = history
    }

    private func applyLoaded(all: [Matter], actionable: [Matter], at referenceDate: Date) {
        evaluationDate = referenceDate
        matters = all
        actionableMatters = actionable

        let actionableIds = Set(actionable.map(\.id))
        var byId: [UUID: Matter] = [:]
        var bySource: [UUID: Matter] = [:]
        byId.reserveCapacity(all.count)
        bySource.reserveCapacity(all.count)

        var upcoming: [Matter] = []
        var closed: [Matter] = []
        for item in all {
            byId[item.id] = item
            bySource[item.sourceLocalResultId] = item
            if actionableIds.contains(item.id) {
                continue
            }
            if item.isUpcoming(at: referenceDate) {
                upcoming.append(item)
            } else if item.isClosedOrPaused {
                closed.append(item)
            }
        }
        upcoming.sort { lhs, rhs in
            let lTime = lhs.triggerAt ?? .distantFuture
            let rTime = rhs.triggerAt ?? .distantFuture
            if lTime != rTime { return lTime < rTime }
            return lhs.id.uuidString < rhs.id.uuidString
        }
        upcomingMatters = upcoming
        closedOrPausedMatters = closed
        mattersById = byId
        mattersBySourceLocalResultId = bySource
    }

    private func ensureStore(failureMessage: String) -> (any MatterStore)? {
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

    private static func userMessage(for error: Error, fallback: String) -> String {
        switch error {
        case TimelineStoreError.matterNotFound:
            return "未找到这项事项"
        case TimelineStoreError.staleMatterRevision:
            return "事项状态已更新，请刷新后再试"
        case TimelineStoreError.illegalMatterTransition(let reason):
            return reason
        case TimelineStoreError.invalidMatter(let reason):
            return reason
        case TimelineStoreError.localResultNotFound:
            return "未找到关联的原承诺"
        default:
            return fallback
        }
    }
}
