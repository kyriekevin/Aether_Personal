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

    private var store: (any TimelineStore)?
    private let storeFactory: (@Sendable () throws -> any TimelineStore)?
    private let clock: any TimelineClock
    private var knownEntryIds: Set<UUID> = []
    private var isSubmitting = false
    private var entriesByDay: [EventCalendarDay: [TimelineEntry]] = [:]
    private var undatedEntries: [TimelineEntry] = []
    private var entriesById: [UUID: TimelineEntry] = [:]

    public init(store: any TimelineStore, clock: any TimelineClock = SystemTimelineClock()) {
        self.store = store
        self.storeFactory = nil
        self.clock = clock
        let now = clock.now()
        let day = EventCalendarDay(date: now, timeZone: clock.currentTimeZone())
        self.selectedDay = day
        self.visibleMonth = EventMonth(containing: day)
    }

    public init(
        storeFactory: @escaping @Sendable () throws -> any TimelineStore,
        clock: any TimelineClock = SystemTimelineClock()
    ) {
        self.store = nil
        self.storeFactory = storeFactory
        self.clock = clock
        let now = clock.now()
        let day = EventCalendarDay(date: now, timeZone: clock.currentTimeZone())
        self.selectedDay = day
        self.visibleMonth = EventMonth(containing: day)
    }

    public var timeZone: TimeZone { clock.currentTimeZone() }

    public var now: Date { clock.now() }

    public var today: EventCalendarDay {
        EventCalendarDay(date: clock.now(), timeZone: clock.currentTimeZone())
    }

    public var hasAnyEntries: Bool { !entries.isEmpty }

    public var dayEntries: [TimelineEntry] {
        (entriesByDay[selectedDay] ?? []).filter { selectedFilter.matches($0) }
    }

    public var undatedEntriesForDisplay: [TimelineEntry] {
        undatedEntries.filter { selectedFilter.matches($0) }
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
            knownEntryIds = Set(loaded.map(\.id))
            applyEntries(loaded)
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
            if knownEntryIds.insert(receipt.entry.id).inserted {
                nextEntries.append(receipt.entry)
            } else if let index = nextEntries.firstIndex(where: { $0.id == receipt.entry.id }) {
                nextEntries[index] = receipt.entry
            } else {
                nextEntries.append(receipt.entry)
            }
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
            selectedFilter = .all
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

    @discardableResult
    public func correctEntryDate(id: UUID, occurrence: EventOccurrence) -> Bool {
        guard let activeStore = ensureStore(failureMessage: "无法打开本机档案，请重试") else {
            correctionErrorMessage = "无法打开本机档案，请重试"
            return false
        }
        do {
            let updated = try activeStore.correctEntryDate(id: id, occurrence: occurrence)
            replaceEntry(updated)
            correctionErrorMessage = nil
            return true
        } catch {
            correctionErrorMessage = "未能保存日期修正，请重试"
            return false
        }
    }

    @discardableResult
    public func undoCorrection(id: UUID) -> Bool {
        guard let activeStore = ensureStore(failureMessage: "无法打开本机档案，请重试") else {
            correctionErrorMessage = "无法打开本机档案，请重试"
            return false
        }
        do {
            let updated = try activeStore.undoCorrection(id: id)
            replaceEntry(updated)
            correctionErrorMessage = nil
            return true
        } catch {
            correctionErrorMessage = "未能撤销修正，请重试"
            return false
        }
    }

    private func replaceEntry(_ updated: TimelineEntry) {
        var nextEntries = entries
        if let index = nextEntries.firstIndex(where: { $0.id == updated.id }) {
            nextEntries[index] = updated
        } else {
            nextEntries.append(updated)
        }
        applyEntries(nextEntries)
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
        undatedEntries = undated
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
