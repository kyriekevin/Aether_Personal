import Foundation
import Observation

@MainActor
@Observable
public final class StageReviewViewModel {
    public private(set) var preset: StageReviewPreset = .weekly
    public private(set) var mode: StageReviewMode = .personal
    public private(set) var activeRange: StageReviewRange
    public private(set) var summary: StageReviewSummary?
    public private(set) var errorMessage: String?
    public private(set) var narrativeStatus: StageReviewNarrativeStatus = .unavailableOffline

    private var store: (any StageReviewStore)?
    private let storeFactory: (@Sendable () throws -> any StageReviewStore)?
    private let clock: any TimelineClock

    private init(
        store: (any StageReviewStore)?,
        storeFactory: (@Sendable () throws -> any StageReviewStore)?,
        clock: any TimelineClock
    ) {
        self.store = store
        self.storeFactory = storeFactory
        self.clock = clock
        let today = EventCalendarDay(date: clock.now(), timeZone: clock.currentTimeZone())
        self.activeRange = StageReviewRange.week(containing: today)
    }

    public convenience init(
        store: any StageReviewStore,
        clock: any TimelineClock = SystemTimelineClock()
    ) {
        self.init(store: store, storeFactory: nil, clock: clock)
    }

    public convenience init(
        storeFactory: @escaping @Sendable () throws -> any StageReviewStore,
        clock: any TimelineClock = SystemTimelineClock()
    ) {
        self.init(store: nil, storeFactory: storeFactory, clock: clock)
    }

    public var today: EventCalendarDay {
        EventCalendarDay(date: clock.now(), timeZone: clock.currentTimeZone())
    }

    @discardableResult
    public func reload() -> Bool {
        guard let activeStore = ensureStore() else { return false }
        do {
            summary = try activeStore.buildStageReviewSummary(preset: preset, range: activeRange, mode: mode)
            errorMessage = nil
            return true
        } catch {
            errorMessage = "无法读取阶段回顾，请重试"
            return false
        }
    }

    public func clearError() {
        errorMessage = nil
    }

    public func selectPreset(_ newPreset: StageReviewPreset) {
        preset = newPreset
        switch newPreset {
        case .weekly:
            activeRange = StageReviewRange.week(containing: today)
        case .monthly:
            activeRange = StageReviewRange.month(containing: today)
        case .custom:
            break
        }
        _ = reload()
    }

    public func selectMode(_ newMode: StageReviewMode) {
        mode = newMode
        _ = reload()
    }

    @discardableResult
    public func applyCustomRange(startDay: EventCalendarDay, endDay: EventCalendarDay) -> Bool {
        guard let range = StageReviewRange.custom(startDay: startDay, endDay: endDay) else {
            errorMessage = StageReviewRange.invalidRangeMessage
            return false
        }
        preset = .custom
        activeRange = range
        return reload()
    }

    public func shiftPeriod(by delta: Int) {
        switch preset {
        case .weekly:
            activeRange = activeRange.shiftedWeeks(by: delta)
        case .monthly:
            activeRange = activeRange.shiftedMonths(by: delta)
        case .custom:
            return
        }
        _ = reload()
    }

    public func metadata(for entryId: UUID) -> EntryReviewMetadata {
        guard let activeStore = ensureStore(),
              let metadata = try? activeStore.fetchEntryReviewMetadata(entryId: entryId) else {
            return EntryReviewMetadata.default(for: entryId)
        }
        return metadata
    }

    @discardableResult
    public func setEntryMetadata(
        entryId: UUID,
        visibility: EntryReviewVisibility,
        curation: EntryReviewCuration
    ) -> Bool {
        guard let activeStore = ensureStore() else { return false }
        do {
            _ = try activeStore.setEntryReviewMetadata(
                entryId: entryId,
                visibility: visibility,
                curation: curation
            )
            errorMessage = nil
            return reload()
        } catch {
            errorMessage = "未能保存回顾标记，请重试"
            return false
        }
    }

    public func resetAfterPrivacyWipe() {
        summary = nil
        errorMessage = nil
        _ = reload()
    }

    public func filteredDayCards(from cards: [PhotoReviewDayCard]) -> [PhotoReviewDayCard] {
        guard let summary else { return [] }
        return summary.filteredDayCards(from: cards)
    }

    private func ensureStore() -> (any StageReviewStore)? {
        if let store { return store }
        guard let storeFactory else {
            errorMessage = "无法打开本机档案，请重试"
            return nil
        }
        do {
            let opened = try storeFactory()
            store = opened
            return opened
        } catch {
            errorMessage = "无法打开本机档案，请重试"
            return nil
        }
    }
}
