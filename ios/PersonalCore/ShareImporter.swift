import Foundation

public struct ShareDrainSummary: Equatable, Sendable {
    public var importedRequestIds: [String]
    public var replayedRequestIds: [String]
    public var rejectedRequestIds: [String]
    public var failedRequestIds: [String]
    public var errorMessage: String?

    public init(
        importedRequestIds: [String] = [],
        replayedRequestIds: [String] = [],
        rejectedRequestIds: [String] = [],
        failedRequestIds: [String] = [],
        errorMessage: String? = nil
    ) {
        self.importedRequestIds = importedRequestIds
        self.replayedRequestIds = replayedRequestIds
        self.rejectedRequestIds = rejectedRequestIds
        self.failedRequestIds = failedRequestIds
        self.errorMessage = errorMessage
    }

    public var didImportAny: Bool { !importedRequestIds.isEmpty }
}

public struct SharedLinkImporter: Sendable {
    public let queue: ShareHandoffQueue

    public init(queue: ShareHandoffQueue) {
        self.queue = queue
    }

    @discardableResult
    public func drain(into store: any SavedLinksStore, clock: any TimelineClock) -> ShareDrainSummary {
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

        for file in sorted {
            guard let handoff = file.handoff else {
                if (try? queue.reject(file)) != nil {
                    summary.rejectedRequestIds.append(file.fileName)
                } else {
                    summary.failedRequestIds.append(file.fileName)
                }
                continue
            }
            do {
                _ = try SharedLinkValidator.validate(urlText: handoff.url)
            } catch {
                if (try? queue.reject(file)) != nil {
                    summary.rejectedRequestIds.append(handoff.requestId)
                } else {
                    summary.failedRequestIds.append(handoff.requestId)
                }
                continue
            }
            do {
                let outcome = try store.importSharedLink(handoff)
                try? queue.removeProcessed(file)
                if outcome.wasReplay {
                    summary.replayedRequestIds.append(handoff.requestId)
                } else {
                    summary.importedRequestIds.append(handoff.requestId)
                }
            } catch {
                summary.failedRequestIds.append(handoff.requestId)
                summary.errorMessage = "有分享内容未能导入本机，请重试"
            }
        }

        if let links = try? store.fetchSavedLinks() {
            try? queue.writeIndex(links.map { ShareKnownLink(id: $0.id.uuidString, url: $0.url) })
        }
        return summary
    }
}
