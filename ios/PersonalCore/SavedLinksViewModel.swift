import Foundation
import Observation

/// Main app state for the offline saved-link collection: drains the share handoff queue on
/// launch/foreground and filters saved links locally by excerpt, source or original URL.
@MainActor
@Observable
public final class SavedLinksViewModel {
    public var searchText: String = "" {
        didSet { recomputeResults() }
    }
    public private(set) var links: [SavedLink] = []
    public private(set) var results: [SavedLink] = []
    public private(set) var errorMessage: String?
    public private(set) var importNotice: String?
    public private(set) var lastDrainSummary: ShareDrainSummary?

    private var store: (any SavedLinksStore)?
    private let storeFactory: (@Sendable () throws -> any SavedLinksStore)?
    private let queue: ShareHandoffQueue?
    private let clock: any TimelineClock

    private init(
        store: (any SavedLinksStore)?,
        storeFactory: (@Sendable () throws -> any SavedLinksStore)?,
        queue: ShareHandoffQueue?,
        clock: any TimelineClock
    ) {
        self.store = store
        self.storeFactory = storeFactory
        self.queue = queue
        self.clock = clock
    }

    public convenience init(
        store: any SavedLinksStore,
        queue: ShareHandoffQueue?,
        clock: any TimelineClock = SystemTimelineClock()
    ) {
        self.init(store: store, storeFactory: nil, queue: queue, clock: clock)
    }

    public convenience init(
        storeFactory: @escaping @Sendable () throws -> any SavedLinksStore,
        queue: ShareHandoffQueue?,
        clock: any TimelineClock = SystemTimelineClock()
    ) {
        self.init(store: nil, storeFactory: storeFactory, queue: queue, clock: clock)
    }

    /// Opens the store, drains pending handoffs into it and loads the collection. Returns false
    /// only when the local archive itself cannot be opened or read.
    @discardableResult
    public func loadLinks() -> Bool {
        guard let activeStore = ensureStore() else { return false }
        _ = drain(into: activeStore)
        return reloadLinks(from: activeStore)
    }

    /// Called when the app returns to the foreground: imports any handoffs the share extension
    /// wrote while the app was in the background, then refreshes the visible collection.
    @discardableResult
    public func importPendingShares() -> ShareDrainSummary {
        guard let activeStore = ensureStore() else {
            return ShareDrainSummary(errorMessage: errorMessage)
        }
        let summary = drain(into: activeStore)
        _ = reloadLinks(from: activeStore)
        return summary
    }

    public func search(_ query: String) {
        searchText = query
    }

    public func link(id: UUID) -> SavedLink? {
        links.first { $0.id == id }
    }

    public func clearError() {
        errorMessage = nil
    }

    private func ensureStore() -> (any SavedLinksStore)? {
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

    private func drain(into activeStore: any SavedLinksStore) -> ShareDrainSummary {
        guard let queue else {
            lastDrainSummary = nil
            return ShareDrainSummary()
        }
        let previousDrainHadError = lastDrainSummary?.errorMessage != nil
        let summary = SharedLinkImporter(queue: queue).drain(into: activeStore, clock: clock)
        lastDrainSummary = summary
        if let notice = Self.noticeText(for: summary) {
            importNotice = notice
        }
        if let message = summary.errorMessage {
            errorMessage = message
        } else if previousDrainHadError {
            errorMessage = nil
        }
        return summary
    }

    private func reloadLinks(from activeStore: any SavedLinksStore) -> Bool {
        do {
            links = try activeStore.fetchSavedLinks()
            recomputeResults()
            return true
        } catch {
            errorMessage = "无法读取本机收藏，请重试"
            return false
        }
    }

    private func recomputeResults() {
        guard let store else {
            results = links
            return
        }
        results = (try? store.searchSavedLinks(query: searchText)) ?? []
    }

    private static func noticeText(for summary: ShareDrainSummary) -> String? {
        var parts: [String] = []
        if !summary.importedRequestIds.isEmpty {
            parts.append("已导入 \(summary.importedRequestIds.count) 条分享")
        }
        if !summary.rejectedRequestIds.isEmpty {
            parts.append("已忽略 \(summary.rejectedRequestIds.count) 条不受支持的分享（仅支持 http/https）")
        }
        return parts.isEmpty ? nil : parts.joined(separator: "；")
    }
}
