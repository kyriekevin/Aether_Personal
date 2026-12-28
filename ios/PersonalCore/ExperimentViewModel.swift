import Foundation
import Observation

@MainActor
@Observable
public final class ExperimentViewModel {
    public private(set) var snapshot: ExperimentComparisonSnapshot
    public private(set) var errorMessage: String?
    public private(set) var noticeMessage: String?

    private var store: (any ExperimentStore)?
    private let storeFactory: (@Sendable () throws -> any ExperimentStore)?
    private let clock: any TimelineClock

    public init(store: any ExperimentStore, clock: any TimelineClock = SystemTimelineClock()) {
        self.store = store
        self.storeFactory = nil
        self.clock = clock
        self.snapshot = .unauthorized()
    }

    public init(
        storeFactory: @escaping @Sendable () throws -> any ExperimentStore,
        clock: any TimelineClock = SystemTimelineClock()
    ) {
        self.store = nil
        self.storeFactory = storeFactory
        self.clock = clock
        self.snapshot = .unauthorized()
    }

    public var today: EventCalendarDay {
        EventCalendarDay(date: clock.now(), timeZone: clock.currentTimeZone())
    }

    public func isCaffeineFreeDay(_ day: EventCalendarDay) -> Bool {
        snapshot.caffeineFreeDays.contains { $0.day == day }
    }

    @discardableResult
    public func reload() -> Bool {
        guard let activeStore = requireStore() else { return false }
        do {
            let healthSources = try activeStore.fetchExperimentHealthSources()
            let caffeineFreeDays = try activeStore.fetchExperimentCaffeineFreeDays()
            let evidenceLinks = try activeStore.fetchExperimentCoffeeEvidenceLinks()

            guard !healthSources.isEmpty else {
                // Immediately zero out chart, means, diff, and paired summary when no authorized health source exists.
                snapshot = .unauthorized(
                    caffeineFreeDays: caffeineFreeDays,
                    evidenceLinks: evidenceLinks
                )
                errorMessage = nil
                return true
            }

            let sourceEntries = try activeStore.fetchExperimentSourceEntries()
            let localEntries = try activeStore.fetchEntries()
            let localResults = try activeStore.fetchAllLocalResults()
            let quickCoffeeLogs = try activeStore.fetchQuickCoffeeLogs()

            snapshot = ExperimentComparisonEngine.evaluate(
                authorizedHealthSources: healthSources,
                sourceEntries: sourceEntries,
                localEntries: localEntries,
                localResults: localResults,
                quickCoffeeLogs: quickCoffeeLogs,
                caffeineFreeDays: caffeineFreeDays,
                evidenceLinks: evidenceLinks,
                defaultTimeZone: clock.currentTimeZone()
            )
            errorMessage = nil
            return true
        } catch {
            errorMessage = "读取晚咖啡与次日睡眠对比数据失败，请重试"
            return false
        }
    }

    @discardableResult
    public func markCaffeineFreeDay(_ day: EventCalendarDay, note: String = "") -> Bool {
        guard let activeStore = requireStore() else { return false }
        do {
            _ = try activeStore.setExperimentCaffeineFreeDay(day, note: note)
            errorMessage = nil
            noticeMessage = "已标记 \(day.isoString) 为明确无咖啡日"
            return reload()
        } catch {
            errorMessage = "保存明确无咖啡日失败，请重试"
            noticeMessage = nil
            return false
        }
    }

    @discardableResult
    public func removeCaffeineFreeDay(_ day: EventCalendarDay) -> Bool {
        guard let activeStore = requireStore() else { return false }
        do {
            try activeStore.removeExperimentCaffeineFreeDay(day)
            errorMessage = nil
            noticeMessage = "已取消 \(day.isoString) 的明确无咖啡标记（未记录日期将保持未知）"
            return reload()
        } catch {
            errorMessage = "取消明确无咖啡日失败，请重试"
            noticeMessage = nil
            return false
        }
    }

    @discardableResult
    public func linkCoffeeEvidence(
        localKind: ExperimentLocalCoffeeKind,
        localId: UUID,
        sourceId: String,
        sourceEntryId: String
    ) -> Bool {
        guard let activeStore = requireStore() else { return false }
        do {
            _ = try activeStore.linkExperimentCoffeeEvidence(
                localKind: localKind,
                localId: localId,
                sourceId: sourceId,
                sourceEntryId: sourceEntryId
            )
            errorMessage = nil
            noticeMessage = "已关联同杯咖啡来源，不会重复计入"
            return reload()
        } catch TimelineStoreError.experimentLinkConflict(let message) {
            errorMessage = message
            noticeMessage = nil
            return false
        } catch TimelineStoreError.invalidExperimentRecord(let message) {
            errorMessage = message
            noticeMessage = nil
            return false
        } catch {
            errorMessage = "关联咖啡来源失败，请重试"
            noticeMessage = nil
            return false
        }
    }

    /// AC3: Revokes ALL authorized health/sleep imported Space sources, clearing imported entries,
    /// detaching coffee evidence links, and immediately clearing all in-memory comparison charts,
    /// means, differences, and summaries.
    @discardableResult
    public func revokeAllHealthAccess() -> Bool {
        guard let activeStore = requireStore() else { return false }
        do {
            let healthSources = try activeStore.fetchExperimentHealthSources()
            for source in healthSources {
                try activeStore.revokeSource(id: source.id)
            }
            errorMessage = nil
            noticeMessage = "已撤销健康来源授权，已清除全部对比图、均值与摘要（本机原文不受影响）"
            return reload()
        } catch {
            errorMessage = "撤销健康来源授权失败，请重试"
            noticeMessage = nil
            return false
        }
    }

    public func resetAfterPrivacyWipe() {
        snapshot = .unauthorized()
        errorMessage = nil
        noticeMessage = nil
        _ = reload()
    }

    public func dismissMessages() {
        errorMessage = nil
        noticeMessage = nil
    }

    private func requireStore() -> (any ExperimentStore)? {
        if let existing = store {
            return existing
        }
        guard let storeFactory else {
            errorMessage = "无法打开本机实验对比档案，请重试"
            return nil
        }
        do {
            let opened = try storeFactory()
            store = opened
            return opened
        } catch {
            errorMessage = "无法打开本机实验对比档案，请重试"
            return nil
        }
    }
}
