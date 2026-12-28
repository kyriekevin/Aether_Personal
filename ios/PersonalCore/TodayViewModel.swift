import Foundation
import Observation

/// Local-only state for the quiet PA-09 Today screen.
/// Reads due matters, user-pinned cards (never reordered by suggestions), and low-frequency
/// 「那年今日」 memories strictly from local SQLite projections.
@MainActor
@Observable
public final class TodayViewModel {
    public private(set) var snapshot: TodaySnapshot
    public private(set) var errorMessage: String?
    public private(set) var noticeMessage: String?

    private var store: (any TodayStore)?
    private let storeFactory: (@Sendable () throws -> any TodayStore)?
    private let clock: any TimelineClock

    private init(
        store: (any TodayStore)?,
        storeFactory: (@Sendable () throws -> any TodayStore)?,
        clock: any TimelineClock
    ) {
        self.store = store
        self.storeFactory = storeFactory
        self.clock = clock
        let now = clock.now()
        let today = EventCalendarDay(date: now, timeZone: clock.currentTimeZone())
        self.snapshot = TodaySnapshot.empty(today: today, evaluationDate: now)
    }

    public convenience init(
        store: any TodayStore,
        clock: any TimelineClock = SystemTimelineClock()
    ) {
        self.init(store: store, storeFactory: nil, clock: clock)
    }

    public convenience init(
        storeFactory: @escaping @Sendable () throws -> any TodayStore,
        clock: any TimelineClock = SystemTimelineClock()
    ) {
        self.init(store: nil, storeFactory: storeFactory, clock: clock)
    }

    public var now: Date { clock.now() }
    public var timeZone: TimeZone { clock.currentTimeZone() }
    public var today: EventCalendarDay { EventCalendarDay(date: clock.now(), timeZone: clock.currentTimeZone()) }

    @discardableResult
    public func reload() -> Bool {
        guard let activeStore = ensureStore() else { return false }
        do {
            snapshot = try activeStore.fetchTodaySnapshot(at: clock.now(), timeZone: clock.currentTimeZone())
            errorMessage = nil
            return true
        } catch {
            errorMessage = "无法读取今日视图，请重试"
            return false
        }
    }

    public func clearMessages() {
        errorMessage = nil
        noticeMessage = nil
    }

    /// Reorders one pinned card up or down in the user's explicit layout and persists immediately.
    @discardableResult
    public func movePinnedCard(_ kind: TodayPinnedCardKind, direction: TodayCardMoveDirection) -> Bool {
        guard let activeStore = ensureStore() else { return false }
        var cards = snapshot.pinnedCards
        guard let index = cards.firstIndex(where: { $0.kind == kind }) else { return false }
        let targetIndex: Int
        switch direction {
        case .up:
            guard index > 0 else { return false }
            targetIndex = index - 1
        case .down:
            guard index + 1 < cards.count else { return false }
            targetIndex = index + 1
        }
        cards.swapAt(index, targetIndex)
        let reindexed = cards.enumerated().map { pos, item in
            TodayPinnedCardConfig(
                kind: item.kind,
                position: pos,
                isHidden: item.isHidden,
                updatedAt: item.updatedAt
            )
        }
        do {
            _ = try activeStore.saveTodayPinnedCards(reindexed)
            errorMessage = nil
            noticeMessage = "已更新固定卡片顺序"
            return reload()
        } catch {
            errorMessage = "未能保存卡片排序，请重试"
            return false
        }
    }

    /// Hides or restores a pinned card without touching any underlying data.
    @discardableResult
    public func setPinnedCardHidden(_ kind: TodayPinnedCardKind, isHidden: Bool) -> Bool {
        guard let activeStore = ensureStore() else { return false }
        let updated = snapshot.pinnedCards.map { item in
            item.kind == kind
                ? TodayPinnedCardConfig(
                    kind: item.kind,
                    position: item.position,
                    isHidden: isHidden,
                    updatedAt: item.updatedAt
                )
                : item
        }
        do {
            _ = try activeStore.saveTodayPinnedCards(updated)
            errorMessage = nil
            noticeMessage = isHidden ? "已隐藏「\(kind.displayTitle)」，原有数据不受影响" : "已恢复显示「\(kind.displayTitle)」"
            return reload()
        } catch {
            errorMessage = "未能保存卡片显示状态，请重试"
            return false
        }
    }

    /// Dismisses a due matter from Today's display for today ONLY without altering or completing it.
    @discardableResult
    public func dismissMatterForToday(matterId: UUID) -> Bool {
        guard let activeStore = ensureStore() else { return false }
        do {
            try activeStore.dismissMatterForToday(matterId: matterId, on: today)
            errorMessage = nil
            noticeMessage = "今天先不显示这项事项，原事项状态未改变"
            return reload()
        } catch {
            errorMessage = "未能忽略今日展示，请重试"
            return false
        }
    }

    /// Enables or disables the low-frequency 「那年今日」 card across restarts.
    @discardableResult
    public func setOnThisDayEnabled(_ enabled: Bool) -> Bool {
        guard let activeStore = ensureStore() else { return false }
        do {
            _ = try activeStore.setOnThisDayEnabled(enabled)
            errorMessage = nil
            noticeMessage = enabled ? "已开启「那年今日」" : "已关闭「那年今日」，重启后保持关闭"
            return reload()
        } catch {
            errorMessage = "未能保存「那年今日」设置，请重试"
            return false
        }
    }

    /// Adds a persistent inclusive mute range during which 「那年今日」 will not appear.
    @discardableResult
    public func addOnThisDayMuteRange(
        startDay: EventCalendarDay,
        endDay: EventCalendarDay,
        label: String? = nil
    ) -> TodayOnThisDayMuteRange? {
        guard let activeStore = ensureStore() else { return nil }
        do {
            let created = try activeStore.addOnThisDayMuteRange(startDay: startDay, endDay: endDay, label: label)
            errorMessage = nil
            noticeMessage = "已屏蔽 \(created.rangeDisplayText) 期间的「那年今日」"
            _ = reload()
            return created
        } catch TimelineStoreError.invalidTodayPreference(let reason) {
            errorMessage = reason
            return nil
        } catch {
            errorMessage = "未能保存屏蔽时间段，请重试"
            return nil
        }
    }

    /// Removes a persisted 「那年今日」 mute range.
    @discardableResult
    public func removeOnThisDayMuteRange(id: UUID) -> Bool {
        guard let activeStore = ensureStore() else { return false }
        do {
            try activeStore.removeOnThisDayMuteRange(id: id)
            errorMessage = nil
            noticeMessage = "已移除该屏蔽时间段"
            return reload()
        } catch {
            errorMessage = "未能移除屏蔽时间段，请重试"
            return false
        }
    }

    public func resetAfterPrivacyWipe() {
        errorMessage = nil
        noticeMessage = nil
        _ = reload()
    }

    private func ensureStore() -> (any TodayStore)? {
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
