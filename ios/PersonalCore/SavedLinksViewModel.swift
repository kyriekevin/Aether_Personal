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
    /// Invoked whenever a saved link is edited, deleted, or newly imported so dependent modules
    /// (such as PA-22 research briefs) can immediately refresh stale badges or abort in-flight runs.
    public var onDidMutateLinks: (() -> Void)?

    private var store: (any SavedLinksStore)?
    private let storeFactory: (@Sendable () throws -> any SavedLinksStore)?
    private let queue: ShareHandoffQueue?

    private init(
        store: (any SavedLinksStore)?,
        storeFactory: (@Sendable () throws -> any SavedLinksStore)?,
        queue: ShareHandoffQueue?
    ) {
        self.store = store
        self.storeFactory = storeFactory
        self.queue = queue
    }

    public convenience init(
        store: any SavedLinksStore,
        queue: ShareHandoffQueue?
    ) {
        self.init(store: store, storeFactory: nil, queue: queue)
    }

    public convenience init(
        storeFactory: @escaping @Sendable () throws -> any SavedLinksStore,
        queue: ShareHandoffQueue?
    ) {
        self.init(store: nil, storeFactory: storeFactory, queue: queue)
    }

    /// Opens the store, drains pending handoffs into it and loads the collection. Returns false
    /// only when the local archive itself cannot be opened or read.
    @discardableResult
    public func loadLinks() -> Bool {
        guard let activeStore = ensureStore() else { return false }
        return drainAndReload(from: activeStore).loaded
    }

    /// Called when the app returns to the foreground: imports any handoffs the share extension
    /// wrote while the app was in the background, then refreshes the visible collection.
    @discardableResult
    public func importPendingShares() -> ShareDrainSummary {
        guard let activeStore = ensureStore() else {
            return ShareDrainSummary(errorMessage: errorMessage)
        }
        let outcome = drainAndReload(from: activeStore)
        if !outcome.summary.importedRequestIds.isEmpty {
            onDidMutateLinks?()
        }
        return outcome.summary
    }

    public func link(id: UUID) -> SavedLink? {
        links.first { $0.id == id }
    }

    @discardableResult
    public func updateExcerpt(linkId: UUID, newText: String) -> SavedLink? {
        guard let activeStore = ensureStore() else { return nil }
        do {
            let updated = try activeStore.updateSavedLinkExcerpt(linkId: linkId, newText: newText)
            errorMessage = nil
            _ = reloadLinks(from: activeStore)
            onDidMutateLinks?()
            return updated
        } catch TimelineStoreError.invalidSharedLink(let message) {
            errorMessage = message
            return nil
        } catch {
            errorMessage = "无法更新这条摘录，请重试"
            return nil
        }
    }

    public func clearError() {
        errorMessage = nil
    }

    @discardableResult
    public func setSavedLinkBriefSendable(id: UUID, sendable: Bool) -> SavedLink? {
        guard let activeStore = ensureStore() else { return nil }
        do {
            let updated = try activeStore.setSavedLinkBriefSendable(id: id, sendable: sendable)
            errorMessage = nil
            _ = reloadLinks(from: activeStore)
            onDidMutateLinks?()
            return updated
        } catch {
            errorMessage = "无法更新该收藏的简报发送权限，请重试"
            return nil
        }
    }

    @discardableResult
    public func deleteLink(id: UUID) -> Bool {
        guard let activeStore = ensureStore() else { return false }
        do {
            try activeStore.deleteSavedLink(id: id)
            errorMessage = nil
            let reloaded = reloadLinks(from: activeStore)
            onDidMutateLinks?()
            return reloaded
        } catch {
            errorMessage = "无法删除这条收藏，请重试"
            return false
        }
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

    private func drainAndReload(
        from activeStore: any SavedLinksStore
    ) -> (summary: ShareDrainSummary, loaded: Bool) {
        let summary = drain(into: activeStore)
        let loaded = reloadLinks(from: activeStore)
        return (summary, loaded)
    }

    private func drain(into activeStore: any SavedLinksStore) -> ShareDrainSummary {
        guard let queue else {
            lastDrainSummary = nil
            return ShareDrainSummary()
        }
        let previousDrainHadError = lastDrainSummary?.errorMessage != nil
        let summary = SharedLinkImporter(queue: queue).drain(into: activeStore)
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
        if !summary.rejectedItems.isEmpty {
            parts.append("已忽略 \(summary.rejectedItems.count) 条不受支持的分享（仅支持 http/https）")
        }
        return parts.isEmpty ? nil : parts.joined(separator: "；")
    }
}
