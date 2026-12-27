import Foundation
import Observation

@MainActor
@Observable
public final class SpendViewModel {
    public private(set) var snapshot: SpendReconciliationSnapshot
    public var filter: SpendFilterCriteria = SpendFilterCriteria() {
        didSet {
            guard !isBatchUpdatingFilter, oldValue != filter else { return }
            recomputeSnapshot()
        }
    }
    private var isBatchUpdatingFilter = false
    public var expandedCurrencies: Set<String> = []
    public private(set) var errorMessage: String?
    public private(set) var noticeMessage: String?
    /// True once `reload()` has read from SQLite at least once.
    public private(set) var hasLoadedOnce = false

    private var cachedSourceEntries: [SpendSourceEntryRecord] = []
    private var cachedLocalEntries: [TimelineEntry] = []
    private var cachedLocalResults: [LocalResult] = []
    private var cachedLinks: [SpendCandidateLink] = []

    private var store: (any SpendStore)?
    private let storeFactory: (@Sendable () throws -> any SpendStore)?

    public init(store: any SpendStore) {
        self.store = store
        self.storeFactory = nil
        self.snapshot = Self.emptySnapshot()
    }

    public init(storeFactory: @escaping @Sendable () throws -> any SpendStore) {
        self.store = nil
        self.storeFactory = storeFactory
        self.snapshot = Self.emptySnapshot()
    }

    @discardableResult
    public func reload(applying newFilter: SpendFilterCriteria? = nil) -> Bool {
        guard let activeStore = ensureStore() else {
            errorMessage = "无法打开本机消费核对档案，请重试"
            return false
        }
        do {
            cachedSourceEntries = try activeStore.fetchSpendSourceEntries()
            cachedLocalEntries = try activeStore.fetchEntries()
            cachedLocalResults = try activeStore.fetchAllLocalResults()
            cachedLinks = try activeStore.fetchSpendCandidateLinks()
            hasLoadedOnce = true
            errorMessage = nil
            if let newFilter {
                isBatchUpdatingFilter = true
                filter = newFilter
                isBatchUpdatingFilter = false
            }
            recomputeSnapshot()
            return true
        } catch {
            errorMessage = "读取消费核对数据失败，请重试"
            return false
        }
    }

    public func toggleCurrencyExpanded(_ currency: String) {
        let code = SpendMoney.normalizedCurrency(currency)
        if expandedCurrencies.contains(code) {
            expandedCurrencies.remove(code)
        } else {
            expandedCurrencies.insert(code)
        }
    }

    public func isCurrencyExpanded(_ currency: String) -> Bool {
        expandedCurrencies.contains(SpendMoney.normalizedCurrency(currency))
    }

    public func setStatusFilter(_ status: SpendStatusFilter) {
        filter.status = status
    }

    public func setCurrencyFilter(_ currency: String?) {
        filter.currency = currency.map { SpendMoney.normalizedCurrency($0) }
    }

    public func setCategoryFilter(_ category: String?) {
        let trimmed = category?.trimmingCharacters(in: .whitespacesAndNewlines)
        filter.category = (trimmed?.isEmpty == false) ? trimmed : nil
    }

    public func resetFilters() {
        filter = SpendFilterCriteria()
    }

    /// Eligible source rows that a local candidate can be manually linked to (same currency,
    /// not already linked to a different local candidate). Never auto-selects by amount.
    public func linkableSourceRows(for candidate: SpendLocalCandidate) -> [SpendAuditRow] {
        snapshot.allRows.filter { row in
            row.currency == candidate.currency
                && (row.linkedCandidateId == nil || row.linkedCandidateId == candidate.id)
        }
    }

    @discardableResult
    public func linkCandidate(_ candidateId: UUID, to row: SpendAuditRow) -> Bool {
        guard let activeStore = ensureStore() else {
            errorMessage = "无法打开本机消费核对档案，请重试"
            return false
        }
        do {
            _ = try activeStore.linkExpenseCandidate(
                localResultId: candidateId,
                sourceId: row.sourceId,
                sourceEntryId: row.entryId
            )
            errorMessage = nil
            noticeMessage = "已手动关联到来源条目「\(row.title)」（\(row.entryId)），不重复加总，原账源未改动"
            return reload()
        } catch TimelineStoreError.spendLinkConflict(let message) {
            errorMessage = message
            noticeMessage = nil
            return false
        } catch TimelineStoreError.invalidSpendLink(let message) {
            errorMessage = message
            noticeMessage = nil
            return false
        } catch {
            errorMessage = "关联失败，请重试"
            noticeMessage = nil
            return false
        }
    }

    @discardableResult
    public func detachCandidate(_ candidateId: UUID) -> Bool {
        guard let activeStore = ensureStore() else {
            errorMessage = "无法打开本机消费核对档案，请重试"
            return false
        }
        do {
            _ = try activeStore.detachExpenseCandidate(localResultId: candidateId)
            errorMessage = nil
            noticeMessage = "已取消关联，原账源条目保持不变"
            return reload()
        } catch {
            errorMessage = "取消关联失败，请重试"
            noticeMessage = nil
            return false
        }
    }

    public func dismissMessages() {
        errorMessage = nil
        noticeMessage = nil
    }

    private func recomputeSnapshot() {
        snapshot = SpendReconciliationEngine.reconcile(
            sourceEntries: cachedSourceEntries,
            localEntries: cachedLocalEntries,
            localResults: cachedLocalResults,
            links: cachedLinks,
            filter: filter
        )
    }

    private func ensureStore() -> (any SpendStore)? {
        if let existing = store {
            return existing
        }
        guard let storeFactory else { return nil }
        do {
            let opened = try storeFactory()
            store = opened
            return opened
        } catch {
            return nil
        }
    }

    private static func emptySnapshot() -> SpendReconciliationSnapshot {
        SpendReconciliationSnapshot(
            coverage: SpendCoverageWindow(
                startDay: nil,
                endDay: nil,
                distinctDayCount: 0,
                undatedRowCount: 0,
                hasEntriesBeforeBoundary: false
            ),
            currencySummaries: [],
            allRows: [],
            availableCurrencies: [],
            availableCategories: [],
            unlinkedCandidates: [],
            linkedCandidates: [],
            anomalies: [],
            budgetRollups: [],
            totalSourceExpenseCount: 0
        )
    }
}
