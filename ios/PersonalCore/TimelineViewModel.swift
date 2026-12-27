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

    public func selectDay(_ day: EventCalendarDay) {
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

    public func latestLocalReceipt(for entryId: UUID) -> LocalConfirmationReceipt? {
        localReceiptsByEntry[entryId]?.first
    }

    public func coffeeCupCount(for entryId: UUID) -> Int {
        LocalResultSummary.coffeeCupCount(in: localResults(for: entryId))
    }

    public func confirmedPromiseCount(for entryId: UUID) -> Int {
        LocalResultSummary.confirmedPromiseCount(in: localResults(for: entryId))
    }

    public func pendingReviewExpenseCents(for entryId: UUID) -> Int {
        LocalResultSummary.pendingReviewExpenseCents(in: localResults(for: entryId))
    }

    public func clearLocalResultError() {
        localResultErrorMessage = nil
    }

    @discardableResult
    public func addLocalResults(entryId: UUID, drafts: [LocalResultDraft], requestId: String? = nil) -> LocalResultsAddReceipt? {
        guard let activeStore = ensureStore(failureMessage: "无法打开本机档案，请重试") else {
            localResultErrorMessage = "无法打开本机档案，请重试"
            return nil
        }
        do {
            let receipt = try activeStore.addLocalResults(
                entryId: entryId,
                drafts: drafts,
                requestId: requestId ?? UUID().uuidString
            )
            try refreshLocalResults(entryId: entryId, from: activeStore)
            localResultErrorMessage = nil
            return receipt
        } catch {
            localResultErrorMessage = Self.localResultErrorText(for: error, fallback: "未能保存本地结果，请重试")
            return nil
        }
    }

    @discardableResult
    public func editLocalResult(entryId: UUID, id: UUID, expectedRevision: Int, kind: LocalResultKind) -> Bool {
        mutateLocalResults(entryId: entryId, failureMessage: "未能保存修改，请重试") { store in
            _ = try store.editLocalResult(id: id, expectedRevision: expectedRevision, kind: kind)
        }
    }

    @discardableResult
    public func rejectLocalResult(entryId: UUID, id: UUID, expectedRevision: Int) -> Bool {
        mutateLocalResults(entryId: entryId, failureMessage: "未能拒绝建议，请重试") { store in
            try store.rejectLocalResult(id: id, expectedRevision: expectedRevision)
        }
    }

    @discardableResult
    public func confirmSuggestedResults(entryId: UUID, requestId: String? = nil) -> LocalConfirmationReceipt? {
        let suggested = localResults(for: entryId).filter { $0.state == .suggested }
        guard !suggested.isEmpty else {
            localResultErrorMessage = "没有待确认的本地结果"
            return nil
        }
        guard let activeStore = ensureStore(failureMessage: "无法打开本机档案，请重试") else {
            localResultErrorMessage = "无法打开本机档案，请重试"
            return nil
        }
        let items = suggested.map { LocalResultRevision(id: $0.id, expectedRevision: $0.revision) }
        let resolvedRequestId: String
        if let requestId {
            resolvedRequestId = requestId
        } else if let pending = pendingConfirmRequestIds[entryId] {
            resolvedRequestId = pending
        } else {
            resolvedRequestId = UUID().uuidString
        }
        do {
            let receipt = try activeStore.confirmLocalResults(
                entryId: entryId,
                items: items,
                requestId: resolvedRequestId
            )
            pendingConfirmRequestIds[entryId] = nil
            try refreshLocalResults(entryId: entryId, from: activeStore)
            localResultErrorMessage = nil
            return receipt
        } catch {
            if requestId == nil {
                pendingConfirmRequestIds[entryId] = resolvedRequestId
            }
            localResultErrorMessage = Self.localResultErrorText(for: error, fallback: "未能保存确认收据，请重试")
            return nil
        }
    }

    @discardableResult
    public func undoLocalResult(entryId: UUID, id: UUID, expectedRevision: Int) -> Bool {
        mutateLocalResults(entryId: entryId, failureMessage: "未能撤销确认，请重试") { store in
            _ = try store.undoLocalResult(id: id, expectedRevision: expectedRevision)
        }
    }

    private func refreshLocalResults(entryId: UUID, from store: any TimelineStore) throws {
        localResultsByEntry[entryId] = try store.fetchLocalResults(entryId: entryId)
        localReceiptsByEntry[entryId] = try store.fetchReceipts(entryId: entryId)
    }

    private func mutateLocalResults(
        entryId: UUID,
        failureMessage: String,
        _ operation: (any TimelineStore) throws -> Void
    ) -> Bool {
        guard let activeStore = ensureStore(failureMessage: "无法打开本机档案，请重试") else {
            localResultErrorMessage = "无法打开本机档案，请重试"
            return false
        }
        do {
            try operation(activeStore)
            try refreshLocalResults(entryId: entryId, from: activeStore)
            localResultErrorMessage = nil
            return true
        } catch {
            localResultErrorMessage = Self.localResultErrorText(for: error, fallback: failureMessage)
            return false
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
