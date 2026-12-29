import Foundation
import Observation

public struct SpaceNavigationTarget: Identifiable, Hashable, Sendable {
    public let id: String

    public init(id: String) {
        self.id = id
    }
}

@MainActor
@Observable
public final class SpacesViewModel {
    public private(set) var sources: [ImportedSpaceSource] = []
    public private(set) var preview: SpacePackage?
    public private(set) var importErrorMessage: String?
    public private(set) var importNotice: String?
    public var searchQuery: String = "" {
        didSet {
            guard oldValue != searchQuery else { return }
            performSearch()
        }
    }
    public private(set) var searchHits: [SpaceSearchHit] = []
    public var navigationTarget: SpaceNavigationTarget?
    public private(set) var activeSource: ImportedSpaceSource?
    public private(set) var activeEntries: [StoredSpaceEntry] = []
    public private(set) var storageErrorMessage: String?
    public private(set) var refreshingSourceId: String?

    private var store: (any PersonalStore)?
    private let storeFactory: (@Sendable () throws -> any PersonalStore)?
    private let clock: any TimelineClock
    public var onDidMutateSources: (@MainActor () -> Void)?

    public init(store: any PersonalStore, clock: any TimelineClock = SystemTimelineClock()) {
        self.store = store
        self.storeFactory = nil
        self.clock = clock
    }

    public init(
        storeFactory: @escaping @Sendable () throws -> any PersonalStore,
        clock: any TimelineClock = SystemTimelineClock()
    ) {
        self.store = nil
        self.storeFactory = storeFactory
        self.clock = clock
    }

    public func formatObserved(_ iso: String) -> String {
        SpaceDateFormatter.format(iso, timeZone: clock.currentTimeZone())
    }

    public var isRefreshingExistingSource: Bool {
        refreshingSourceId != nil
    }

    @discardableResult
    public func loadSources() -> Bool {
        guard let activeStore = ensureStore() else {
            storageErrorMessage = "无法打开只读空间档案，请重试"
            return false
        }
        do {
            sources = try activeStore.fetchSources()
            if let activeId = activeSource?.id, !sources.contains(where: { $0.id == activeId }) {
                activeSource = nil
                activeEntries = []
                navigationTarget = nil
            }
            if !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                performSearch()
            } else {
                searchHits = []
            }
            storageErrorMessage = nil
            return true
        } catch {
            storageErrorMessage = "无法读取只读空间，请重试"
            return false
        }
    }

    public func beginImport() {
        refreshingSourceId = nil
        preview = nil
        importErrorMessage = nil
        importNotice = nil
    }

    public func beginRefresh(sourceId: String) {
        refreshingSourceId = sourceId
        preview = nil
        importErrorMessage = nil
        importNotice = nil
    }

    public func handlePickedData(_ data: Data) {
        let refreshTarget = refreshingSourceId
        do {
            let package = try SpacePackageValidator.parse(data)
            preview = package
            importErrorMessage = nil
            importNotice = nil
        } catch {
            preview = nil
            refreshingSourceId = nil
            importNotice = nil
            let message: String
            let staleTarget: String?
            let staleReason: String
            if let packageError = error as? SpacePackageError {
                message = packageError.userMessage
                staleTarget = refreshTarget ?? packageError.partialSource?.sourceId
                staleReason = message
            } else {
                message = SpacePackageError.malformed("读取失败").userMessage
                staleTarget = refreshTarget
                staleReason = "无法读取所选文件"
            }
            importErrorMessage = message
            if let staleTarget {
                markStaleIfExists(id: staleTarget, reason: staleReason)
            }
            _ = loadSources()
            performSearch()
        }
    }

    public func handlePickerReadFailure() {
        let refreshTarget = refreshingSourceId
        refreshingSourceId = nil
        preview = nil
        importErrorMessage = "无法读取所选文件"
        importNotice = nil
        if let refreshTarget {
            markStaleIfExists(id: refreshTarget, reason: "无法读取所选文件")
        }
        _ = loadSources()
        performSearch()
    }

    public func cancelPreview() {
        preview = nil
        refreshingSourceId = nil
    }

    public func dismissError() {
        importErrorMessage = nil
    }

    @discardableResult
    public func confirmImport() -> SpaceImportOutcome? {
        guard let package = preview else { return nil }
        guard let activeStore = ensureStore() else {
            importErrorMessage = "无法打开只读空间档案，请重试"
            return nil
        }
        do {
            let outcome = try activeStore.applyPackage(package)
            preview = nil
            refreshingSourceId = nil
            switch outcome {
            case .imported(let sourceId, let entryCount, let replacedExisting):
                importErrorMessage = nil
                importNotice = replacedExisting
                    ? "已替换只读空间：共 \(entryCount) 条"
                    : "已导入只读空间：共 \(entryCount) 条"
                _ = loadSources()
                openSource(id: sourceId)
                performSearch()
                onDidMutateSources?()
            case .rejectedOlderVersion(_, let existingObservedAt):
                importErrorMessage = "已拒绝旧版文件：当前内容采集时间更新（\(formatObserved(existingObservedAt))），已保留当前内容"
                _ = loadSources()
                performSearch()
            }
            return outcome
        } catch {
            preview = nil
            refreshingSourceId = nil
            importErrorMessage = "导入失败，已保留原有内容"
            markStaleIfExists(id: package.sourceId, reason: "最近一次导入失败")
            _ = loadSources()
            performSearch()
            return nil
        }
    }

    public func openSource(id: String) {
        guard let activeStore = ensureStore() else { return }
        guard let source = sources.first(where: { $0.id == id }) ?? (try? activeStore.fetchSource(id: id)) else {
            return
        }
        activeSource = source
        activeEntries = (try? activeStore.fetchEntries(sourceId: id)) ?? []
        navigationTarget = SpaceNavigationTarget(id: id)
    }

    /// Read-only audit lookup used by drill-down sheets without mutating `SpacesScreen`'s navigation stack.
    public func sourceAuditDetails(sourceId: String) -> (source: ImportedSpaceSource, entries: [StoredSpaceEntry])? {
        guard let activeStore = ensureStore() else { return nil }
        guard let source = sources.first(where: { $0.id == sourceId }) ?? (try? activeStore.fetchSource(id: sourceId)) else {
            return nil
        }
        let entries = (try? activeStore.fetchEntries(sourceId: sourceId)) ?? []
        return (source, entries)
    }

    public func revokeSource(id: String) {
        guard let activeStore = ensureStore() else { return }
        do {
            try activeStore.revokeSource(id: id)
        } catch {
            importErrorMessage = "撤回来源失败，请重试"
            return
        }
        if activeSource?.id == id {
            activeSource = nil
            activeEntries = []
        }
        if navigationTarget?.id == id {
            navigationTarget = nil
        }
        _ = loadSources()
        if let active = activeSource, !sources.contains(where: { $0.id == active.id }) {
            activeSource = nil
            activeEntries = []
        }
        if let target = navigationTarget, !sources.contains(where: { $0.id == target.id }) {
            navigationTarget = nil
        }
        performSearch()
        onDidMutateSources?()
    }

    public func performSearch() {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty, let activeStore = ensureStore() else {
            searchHits = []
            return
        }
        let sourceHits = (try? activeStore.searchSourceEntries(query: searchQuery)) ?? []
        let localEntries = (try? activeStore.fetchEntries()) ?? []
        let localHits: [SpaceSearchHit] = localEntries
            .filter {
                $0.summary.lowercased().contains(query) || $0.rawText.lowercased().contains(query)
            }
            .map { .localEntry($0) }
        searchHits = sourceHits + localHits
    }

    private func markStaleIfExists(id: String, reason: String) {
        guard let activeStore = ensureStore() else { return }
        try? activeStore.markSourceStale(id: id, reason: reason)
    }

    private func ensureStore() -> (any PersonalStore)? {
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
}
