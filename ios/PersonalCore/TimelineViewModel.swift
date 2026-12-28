import Foundation
import Observation

@MainActor
@Observable
public final class TimelineViewModel {
    public var draftText: String = ""
    public private(set) var entries: [TimelineEntry] = []
    public private(set) var saveErrorMessage: String?
    public private(set) var storageErrorMessage: String?
    public private(set) var currentRequestId: String = UUID().uuidString
    public private(set) var lastSavedEntry: TimelineEntry?

    /// Explicit occurrence chosen for the next capture; nil means "now" at submit time.
    public var draftOccurrence: EventOccurrence?

    public private(set) var selectedDay: EventCalendarDay
    public private(set) var lastNonEmptySelectedDay: EventCalendarDay?
    public private(set) var visibleMonth: EventMonth
    public private(set) var selectedFilter: TimelineFilter = .all
    public private(set) var isCalendarExpanded: Bool = false
    public private(set) var expandedEntryIds: Set<UUID> = []
    public private(set) var dayCounts: [EventCalendarDay: Int] = [:]
    public private(set) var correctionErrorMessage: String?

    public private(set) var localResultsByEntry: [UUID: [LocalResult]] = [:]
    public private(set) var localReceiptsByEntry: [UUID: [LocalConfirmationReceipt]] = [:]
    public private(set) var localResultErrorMessage: String?

    private var store: (any TimelineStore)?
    private let storeFactory: (@Sendable () throws -> any TimelineStore)?
    private let clock: any TimelineClock
    private var isSubmitting = false
    private var entriesByDay: [EventCalendarDay: [TimelineEntry]] = [:]
    private var storedUndatedEntries: [TimelineEntry] = []
    private var entriesById: [UUID: TimelineEntry] = [:]
    private var pendingConfirmRequestIds: [UUID: String] = [:]
    private var pendingAddRequestIds: [UUID: String] = [:]

    private init(
        store: (any TimelineStore)?,
        storeFactory: (@Sendable () throws -> any TimelineStore)?,
        clock: any TimelineClock
    ) {
        self.store = store
        self.storeFactory = storeFactory
        self.clock = clock
        let now = clock.now()
        let day = EventCalendarDay(date: now, timeZone: clock.currentTimeZone())
        self.selectedDay = day
        self.visibleMonth = EventMonth(containing: day)
    }

    public convenience init(store: any TimelineStore, clock: any TimelineClock = SystemTimelineClock()) {
        self.init(store: store, storeFactory: nil, clock: clock)
    }

    public convenience init(
        storeFactory: @escaping @Sendable () throws -> any TimelineStore,
        clock: any TimelineClock = SystemTimelineClock()
    ) {
        self.init(store: nil, storeFactory: storeFactory, clock: clock)
    }

    public var timeZone: TimeZone { clock.currentTimeZone() }

    public var now: Date { clock.now() }

    public var today: EventCalendarDay {
        EventCalendarDay(date: clock.now(), timeZone: clock.currentTimeZone())
    }

    /// Summary shown on the composer's occurrence picker; uses the injected clock, never wall time.
    public var draftOccurrenceSummary: String {
        let now = clock.now()
        let timeZone = EventTimeZone(timeZone: clock.currentTimeZone(), at: now)
        if let draftOccurrence {
            return draftOccurrence.displayText(style: .summary, timeZone: timeZone)
        }
        return EventOccurrence.instant(now).displayText(style: .full, timeZone: timeZone) + "（现在）"
    }

    public var hasAnyEntries: Bool { !entries.isEmpty }

    public var dayEntries: [TimelineEntry] {
        (entriesByDay[selectedDay] ?? []).filter { selectedFilter.matches($0) }
    }

    public var undatedEntries: [TimelineEntry] {
        storedUndatedEntries.filter { selectedFilter.matches($0) }
    }

    public func count(for day: EventCalendarDay) -> Int {
        dayCounts[day] ?? 0
    }

    public func entries(for day: EventCalendarDay) -> [TimelineEntry] {
        entriesByDay[day] ?? []
    }

    public func entry(id: UUID) -> TimelineEntry? {
        entriesById[id]
    }

    public func isExpanded(_ id: UUID) -> Bool {
        expandedEntryIds.contains(id)
    }

    public var canSubmit: Bool {
        !isSubmitting && !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var canRetry: Bool {
        saveErrorMessage != nil && canSubmit
    }

    @discardableResult
    public func loadEntries() -> Bool {
        guard let activeStore = ensureStore(failureMessage: "无法打开本机档案，请重试") else {
            return false
        }
        do {
            let loaded = try activeStore.fetchEntries()
            let localResults = try activeStore.fetchAllLocalResults()
            let receipts = try activeStore.fetchAllReceipts()
            applyEntries(loaded)
            applyLocalData(results: localResults, receipts: receipts)
            if let lastId = lastSavedEntry?.id, !loaded.contains(where: { $0.id == lastId }) {
                lastSavedEntry = nil
            }
            expandedEntryIds = expandedEntryIds.filter { id in loaded.contains(where: { $0.id == id }) }
            storageErrorMessage = nil
            return true
        } catch {
            storageErrorMessage = "无法读取本机档案，请重试"
            return false
        }
    }

    @discardableResult
    public func submitDraft() -> SaveReceipt? {
        guard canSubmit else { return nil }
        isSubmitting = true
        defer { isSubmitting = false }

        if store == nil {
            guard loadEntries(), store != nil else {
                saveErrorMessage = "未能存到本机，原内容已保留"
                return nil
            }
        }

        guard let activeStore = store else {
            saveErrorMessage = "未能存到本机，原内容已保留"
            return nil
        }

        let payload = draftText
        let requestId = currentRequestId
        let occurrence = draftOccurrence

        do {
            let receipt: SaveReceipt
            if let occurrence {
                receipt = try activeStore.saveCapture(rawText: payload, requestId: requestId, occurrence: occurrence)
            } else {
                receipt = try activeStore.saveCapture(rawText: payload, requestId: requestId)
            }
            var nextEntries = entries
            upsert(receipt.entry, into: &nextEntries)
            applyEntries(nextEntries)
            lastSavedEntry = receipt.entry
            saveErrorMessage = nil
            draftText = ""
            draftOccurrence = nil
            currentRequestId = UUID().uuidString
            if let savedDay = receipt.entry.eventDay {
                selectedDay = savedDay
                visibleMonth = EventMonth(containing: savedDay)
            }
            // Return to the saved entry: keep an active filter when it still shows the new entry,
            // otherwise fall back to 全部 so the receipt is never hidden behind a filter.
            if !selectedFilter.matches(receipt.entry) {
                selectedFilter = .all
            }
            return receipt
        } catch {
            saveErrorMessage = "未能存到本机，原内容已保留"
            return nil
        }
    }

    /// Saves a direct note from another surface (e.g. Today's quick-capture bar) without modifying
    /// `draftText` on the Timeline composer.
    @discardableResult
    public func submitDirectNote(_ rawText: String, requestId: String = UUID().uuidString) -> SaveReceipt? {
        guard !rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        if store == nil {
            guard loadEntries(), store != nil else {
                saveErrorMessage = "未能存到本机，原内容已保留"
                return nil
            }
        }
        guard let activeStore = store else {
            saveErrorMessage = "未能存到本机，原内容已保留"
            return nil
        }
        do {
            let receipt = try activeStore.saveCapture(rawText: rawText, requestId: requestId)
            var nextEntries = entries
            upsert(receipt.entry, into: &nextEntries)
            applyEntries(nextEntries)
            lastSavedEntry = receipt.entry
            saveErrorMessage = nil
            return receipt
        } catch {
            saveErrorMessage = "未能存到本机，原内容已保留"
            return nil
        }
    }

    public var emptyDayReturnTarget: EventCalendarDay? {
        if let lastNonEmpty = lastNonEmptySelectedDay, lastNonEmpty != selectedDay {
            return lastNonEmpty
        }
        if selectedDay != today {
            return today
        }
        return nil
    }

    public var isEmptyDayReturnToTodayFallback: Bool {
        emptyDayReturnTarget == today && lastNonEmptySelectedDay != today
    }

    public func selectDay(_ day: EventCalendarDay, departingDayHasPhotos: Bool = false) {
        if day != selectedDay, count(for: selectedDay) > 0 || departingDayHasPhotos {
            lastNonEmptySelectedDay = selectedDay
        }
        selectedDay = day
        visibleMonth = EventMonth(containing: day)
    }

    public func selectFilter(_ filter: TimelineFilter) {
        selectedFilter = filter
    }

    public func toggleCalendar() {
        isCalendarExpanded.toggle()
    }

    public func shiftVisibleMonth(by delta: Int) {
        visibleMonth = visibleMonth.addingMonths(delta)
    }

    public func shiftVisibleYear(by delta: Int) {
        let candidate = visibleMonth.addingMonths(delta * 12)
        guard EventMonth.supportedYearRange.contains(candidate.year) else { return }
        visibleMonth = candidate
    }

    public func jumpToMonth(_ month: EventMonth) {
        guard (1...12).contains(month.month),
              EventMonth.supportedYearRange.contains(month.year) else {
            return
        }
        visibleMonth = month
    }

    public func returnToSelectedDayMonth() {
        visibleMonth = EventMonth(containing: selectedDay)
    }

    public func returnFromEmptyDay() {
        if let target = emptyDayReturnTarget {
            selectDay(target)
        }
    }

    public func goToToday() {
        selectDay(today)
    }

    public func toggleExpanded(_ id: UUID) {
        if expandedEntryIds.contains(id) {
            expandedEntryIds.remove(id)
        } else {
            expandedEntryIds.insert(id)
        }
    }

    public func clearCorrectionError() {
        correctionErrorMessage = nil
    }

    public func localResults(for entryId: UUID) -> [LocalResult] {
        localResultsByEntry[entryId] ?? []
    }

    /// All local results across entries, flattened once for day-level summaries such as quick coffee.
    public var allLocalResults: [LocalResult] {
        localResultsByEntry.values.flatMap { $0 }
    }

    /// Shared per-day quick coffee snapshot (count, dose summary, detail rows) computed from this
    /// view model's entries/local results and the given logs.
    public func quickCoffeeSnapshot(on day: EventCalendarDay, logs: [QuickCoffeeLog]) -> QuickCoffeeSnapshot {
        QuickCoffeeSummary.snapshot(on: day, logs: logs, entries: entries, localResults: allLocalResults)
    }

    public func latestLocalReceipt(for entryId: UUID) -> LocalConfirmationReceipt? {
        localReceiptsByEntry[entryId]?.first
    }

    public func clearLocalResultError() {
        localResultErrorMessage = nil
    }

    /// Clears a pending add replay id when a fresh add sheet is opened, so a failed submission's
    /// request id is only reused for retries of that same sheet submission.
    public func resetPendingLocalResultsAdd(entryId: UUID) {
        pendingAddRequestIds[entryId] = nil
    }

    @discardableResult
    public func addLocalResults(entryId: UUID, drafts: [LocalResultDraft], requestId: String? = nil) -> LocalResultsAddReceipt? {
        let resolvedRequestId: String
        if let requestId {
            resolvedRequestId = requestId
        } else if let pending = pendingAddRequestIds[entryId] {
            resolvedRequestId = pending
        } else {
            resolvedRequestId = UUID().uuidString
        }
        let receipt = performLocalResults(
            entryId: entryId,
            fallbackMessage: "未能保存本地结果，请重试",
            onFailure: {
                if requestId == nil {
                    self.pendingAddRequestIds[entryId] = resolvedRequestId
                }
            }
        ) { store in
            try store.addLocalResults(entryId: entryId, drafts: drafts, requestId: resolvedRequestId)
        }
        if receipt != nil {
            pendingAddRequestIds[entryId] = nil
        }
        return receipt
    }

    @discardableResult
    public func editLocalResult(entryId: UUID, _ guardToken: LocalResultGuard, kind: LocalResultKind) -> Bool {
        performLocalResults(entryId: entryId, fallbackMessage: "未能保存修改，请重试") { store in
            try store.editLocalResult(guardToken, kind: kind)
        } != nil
    }

    @discardableResult
    public func rejectLocalResult(entryId: UUID, _ guardToken: LocalResultGuard) -> Bool {
        performLocalResults(entryId: entryId, fallbackMessage: "未能拒绝建议，请重试") { store in
            try store.rejectLocalResult(guardToken)
        } != nil
    }

    @discardableResult
    public func confirmSuggestedResults(entryId: UUID, requestId: String? = nil) -> LocalConfirmationReceipt? {
        let suggested = localResults(for: entryId).filter { $0.state == .suggested }
        guard !suggested.isEmpty else {
            localResultErrorMessage = "没有待确认的本地结果"
            return nil
        }
        let items = suggested.map(LocalResultGuard.init)
        let resolvedRequestId: String
        if let requestId {
            resolvedRequestId = requestId
        } else if let pending = pendingConfirmRequestIds[entryId] {
            resolvedRequestId = pending
        } else {
            resolvedRequestId = UUID().uuidString
        }
        let receipt = performLocalResults(
            entryId: entryId,
            fallbackMessage: "未能保存确认收据，请重试",
            onFailure: {
                if requestId == nil {
                    self.pendingConfirmRequestIds[entryId] = resolvedRequestId
                }
            }
        ) { store in
            try store.confirmLocalResults(entryId: entryId, items: items, requestId: resolvedRequestId)
        }
        if receipt != nil {
            pendingConfirmRequestIds[entryId] = nil
        }
        return receipt
    }

    @discardableResult
    public func undoLocalResult(entryId: UUID, _ guardToken: LocalResultGuard) -> Bool {
        performLocalResults(entryId: entryId, fallbackMessage: "未能撤销确认，请重试") { store in
            try store.undoLocalResult(guardToken)
        } != nil
    }

    private func refreshLocalResults(entryId: UUID, from store: any TimelineStore) throws {
        localResultsByEntry[entryId] = try store.fetchLocalResults(entryId: entryId)
        localReceiptsByEntry[entryId] = try store.fetchReceipts(entryId: entryId)
    }

    /// Shared scaffolding for local-result mutations: resolve the store, run the operation, refresh
    /// the entry's local results/receipts and map errors into the daily-Chinese error line.
    private func performLocalResults<T>(
        entryId: UUID,
        fallbackMessage: String,
        onFailure: (() -> Void)? = nil,
        _ operation: (any TimelineStore) throws -> T
    ) -> T? {
        guard let activeStore = ensureStore(failureMessage: "无法打开本机档案，请重试") else {
            localResultErrorMessage = "无法打开本机档案，请重试"
            return nil
        }
        do {
            let value = try operation(activeStore)
            try refreshLocalResults(entryId: entryId, from: activeStore)
            localResultErrorMessage = nil
            return value
        } catch {
            onFailure?()
            localResultErrorMessage = Self.localResultErrorText(for: error, fallback: fallbackMessage)
            return nil
        }
    }

    private func applyLocalData(results: [LocalResult], receipts: [LocalConfirmationReceipt]) {
        var resultsByEntry: [UUID: [LocalResult]] = [:]
        for result in results {
            resultsByEntry[result.entryId, default: []].append(result)
        }
        var receiptsByEntry: [UUID: [LocalConfirmationReceipt]] = [:]
        for receipt in receipts {
            receiptsByEntry[receipt.entryId, default: []].append(receipt)
        }
        localResultsByEntry = resultsByEntry
        localReceiptsByEntry = receiptsByEntry
    }

    private static func localResultErrorText(for error: Error, fallback: String) -> String {
        switch error {
        case TimelineStoreError.staleLocalResultRevision:
            return "内容已过期，请重新查看后再试"
        case TimelineStoreError.localResultNotFound:
            return "未找到这条本地结果"
        case TimelineStoreError.localResultNotEditable:
            return "当前状态不能执行操作"
        case TimelineStoreError.emptyLocalResultBatch:
            return "请至少添加一项"
        case TimelineStoreError.invalidLocalResult(let reason):
            return reason
        default:
            return fallback
        }
    }

    @discardableResult
    public func correctEntryDate(id: UUID, occurrence: EventOccurrence) -> Bool {
        mutateEntry(failureMessage: "未能保存日期修正，请重试") { store in
            try store.correctEntryDate(id: id, occurrence: occurrence)
        }
    }

    @discardableResult
    public func undoCorrection(id: UUID) -> Bool {
        mutateEntry(failureMessage: "未能撤销修正，请重试") { store in
            try store.undoCorrection(id: id)
        }
    }

    private func mutateEntry(
        failureMessage: String,
        _ operation: (any TimelineStore) throws -> TimelineEntry
    ) -> Bool {
        guard let activeStore = ensureStore(failureMessage: "无法打开本机档案，请重试") else {
            correctionErrorMessage = "无法打开本机档案，请重试"
            return false
        }
        do {
            let updated = try operation(activeStore)
            var nextEntries = entries
            upsert(updated, into: &nextEntries)
            applyEntries(nextEntries)
            correctionErrorMessage = nil
            return true
        } catch {
            correctionErrorMessage = failureMessage
            return false
        }
    }

    private func upsert(_ entry: TimelineEntry, into list: inout [TimelineEntry]) {
        if let index = list.firstIndex(where: { $0.id == entry.id }) {
            list[index] = entry
        } else {
            list.append(entry)
        }
    }

    private func applyEntries(_ loaded: [TimelineEntry]) {
        let ordered = TimelineOrdering.sorted(loaded)
        entries = ordered
        var grouped: [EventCalendarDay: [TimelineEntry]] = [:]
        var undated: [TimelineEntry] = []
        var counts: [EventCalendarDay: Int] = [:]
        var byId: [UUID: TimelineEntry] = [:]
        byId.reserveCapacity(ordered.count)
        for entry in ordered {
            byId[entry.id] = entry
            if let day = entry.eventDay {
                grouped[day, default: []].append(entry)
                counts[day, default: 0] += 1
            } else {
                undated.append(entry)
            }
        }
        entriesByDay = grouped
        storedUndatedEntries = undated
        dayCounts = counts
        entriesById = byId
    }

    private func ensureStore(failureMessage: String) -> (any TimelineStore)? {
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
