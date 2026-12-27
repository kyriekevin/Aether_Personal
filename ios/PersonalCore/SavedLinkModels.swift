import Foundation

/// Where the page body stands for a saved link. The share extension never fetches pages, so a
/// shared link only carries the URL and the text the user selected; that must be stated explicitly.
public enum SavedLinkBodyStatus: String, Sendable, Equatable, Codable {
    case unavailable

    public var displayTitle: String {
        switch self {
        case .unavailable:
            return "正文未取得，仅保留原链接"
        }
    }
}

public struct SavedLinkExcerpt: Identifiable, Sendable, Equatable, Hashable {
    public let id: UUID
    public let text: String
    public let receivedAt: Date

    public init(id: UUID = UUID(), text: String, receivedAt: Date) {
        self.id = id
        self.text = text
        self.receivedAt = receivedAt
    }
}

public struct SavedLink: Identifiable, Sendable, Equatable, Hashable {
    public let id: UUID
    /// Original URL verbatim: scheme, host, path, query and fragment are kept as shared.
    public let url: String
    public let source: String
    public let bodyStatus: SavedLinkBodyStatus
    public let receivedAt: Date
    public let excerpts: [SavedLinkExcerpt]

    public init(
        id: UUID,
        url: String,
        source: String,
        bodyStatus: SavedLinkBodyStatus = .unavailable,
        receivedAt: Date,
        excerpts: [SavedLinkExcerpt] = []
    ) {
        self.id = id
        self.url = url
        self.source = source
        self.bodyStatus = bodyStatus
        self.receivedAt = receivedAt
        self.excerpts = excerpts
    }

    public var bodyNoticeText: String { bodyStatus.displayTitle }

    public var hasExcerpt: Bool { !excerpts.isEmpty }

    /// First saved excerpt, or an explicit marker. Never synthesizes a summary from the URL.
    public var excerptSummaryText: String {
        excerpts.first?.text ?? "未提供摘录"
    }

    public var hostText: String {
        SharedLinkValidator.hostText(for: url)
    }

    public var sourceDisplayText: String {
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? hostText : trimmed
    }
}

public struct SavedLinkImportOutcome: Sendable, Equatable {
    public let link: SavedLink
    public let wasReplay: Bool
    public let didAppendExcerpt: Bool

    public init(link: SavedLink, wasReplay: Bool, didAppendExcerpt: Bool) {
        self.link = link
        self.wasReplay = wasReplay
        self.didAppendExcerpt = didAppendExcerpt
    }
}

/// Narrow seam for the offline saved-link collection so timeline-only test doubles stay small.
public protocol SavedLinksStore: Sendable {
    func importSharedLink(_ handoff: SharedLinkHandoff) throws -> SavedLinkImportOutcome
    func fetchSavedLinks() throws -> [SavedLink]
    func fetchSavedLink(id: UUID) throws -> SavedLink?
    func searchSavedLinks(query: String) throws -> [SavedLink]
}
