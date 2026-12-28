import Foundation

public struct ShareDrainSummary: Equatable, Sendable {
    public var importedRequestIds: [String]
    public var replayedRequestIds: [String]
    /// Rejected handoffs: the request id when the handoff decoded but was invalid, or the file
    /// name when the queued file was corrupt, unreadable or carried an unsupported version.
    public var rejectedItems: [String]
    /// Handoffs that could not be fully imported or moved: request id or file name as above.
    public var failedItems: [String]
    public var errorMessage: String?

    public init(
        importedRequestIds: [String] = [],
        replayedRequestIds: [String] = [],
        rejectedItems: [String] = [],
        failedItems: [String] = [],
        errorMessage: String? = nil
    ) {
        self.importedRequestIds = importedRequestIds
        self.replayedRequestIds = replayedRequestIds
        self.rejectedItems = rejectedItems
        self.failedItems = failedItems
        self.errorMessage = errorMessage
    }
}

public struct SharedLinkImporter: Sendable {
    public let queue: ShareHandoffQueue

    public init(queue: ShareHandoffQueue) {
        self.queue = queue
    }

    @discardableResult
    public func drain(into store: any SavedLinksStore) -> ShareDrainSummary {
        var summary = ShareDrainSummary()
        let pending: [SharePendingFile]
        do {
            pending = try queue.pendingFiles()
        } catch {
            summary.errorMessage = "无法读取分享交接队列，请重试"
            return summary
        }

        let sorted = pending.sorted { lhs, rhs in
            let left = lhs.handoff?.createdAtMs ?? Int64.max
            let right = rhs.handoff?.createdAtMs ?? Int64.max
            if left != right { return left < right }
            return lhs.fileName < rhs.fileName
        }

        var processed: [(file: SharePendingFile, requestId: String, wasReplay: Bool)] = []
        for file in sorted {
            guard let handoff = file.handoff else {
                if (try? queue.reject(file)) != nil {
                    summary.rejectedItems.append(file.fileName)
                } else {
                    summary.failedItems.append(file.fileName)
                }
                continue
            }
            do {
                _ = try SharedLinkValidator.validate(urlText: handoff.url)
            } catch {
                if (try? queue.reject(file)) != nil {
                    summary.rejectedItems.append(handoff.requestId)
                } else {
                    summary.failedItems.append(handoff.requestId)
                }
                continue
            }
            do {
                let outcome = try store.importSharedLink(handoff)
                processed.append((file, handoff.requestId, outcome.wasReplay))
            } catch {
                summary.failedItems.append(handoff.requestId)
                summary.errorMessage = "有分享内容未能导入本机，请重试"
            }
        }

        // The duplicate index is written atomically before any inbox handoff is removed, so a
        // failure or crash can never drop a link from the index while removing its pending file.
        // On failure the inbox keeps the handoffs and a retry replays them idempotently.
        // When the queue is empty, there are no saved links, and no index file exists on disk
        // (for example right after a confirmed privacy wipe or cold restart), do not recreate
        // an empty `saved-links-index.json` file.
        do {
            let links = try store.fetchSavedLinks()
            let knownLinks = links.map { ShareKnownLink(id: $0.id.uuidString, url: $0.url) }
            if !pending.isEmpty || !knownLinks.isEmpty || FileManager.default.fileExists(atPath: queue.indexURL.path) {
                try queue.writeIndex(knownLinks)
            }
        } catch {
            for item in processed {
                summary.failedItems.append(item.requestId)
            }
            if !processed.isEmpty {
                summary.errorMessage = "有分享内容未能导入本机，请重试"
            }
            return summary
        }

        for item in processed {
            do {
                try queue.removeProcessed(item.file)
                if item.wasReplay {
                    summary.replayedRequestIds.append(item.requestId)
                } else {
                    summary.importedRequestIds.append(item.requestId)
                }
            } catch {
                summary.failedItems.append(item.requestId)
                summary.errorMessage = "有分享内容未能导入本机，请重试"
            }
        }
        return summary
    }
}
