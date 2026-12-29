import Foundation

/// User-facing copy and source resolution shared by the extension, the store and the collection.
/// The share extension never fetches pages, so a saved link only carries the URL and the text the
/// user shared; that is stated explicitly and never replaced by a generated summary.
public enum SharedLinkPresentation {
    public static let missingBodyNoticeText = "正文未取得，仅保留原链接"
    public static let missingExcerptText = "未提供摘录"
    public static let missingSourceText = "未提供来源"

    /// Trimmed shared source if present, otherwise the URL host. Used when writing a link.
    public static func resolvedSource(from rawSource: String, for urlText: String) -> String {
        let trimmed = rawSource.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return hostText(for: urlText)
    }

    /// Display form of `resolvedSource`: falls back to an explicit marker when even the URL has no host.
    public static func sourceDisplayText(from rawSource: String, for urlText: String) -> String {
        let resolved = resolvedSource(from: rawSource, for: urlText)
        return resolved.isEmpty ? missingSourceText : resolved
    }

    private static func hostText(for urlText: String) -> String {
        let url = (try? SharedLinkValidator.validate(urlText: urlText)) ?? urlText
        return SharedLinkValidator.hostText(for: url)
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
    public let receivedAt: Date
    public let excerpts: [SavedLinkExcerpt]
    /// Monotonically incremented whenever the saved link's excerpt text is edited or appended.
    public let excerptVersion: Int
    /// Whether the user allows this saved link's excerpt to be sent for research brief synthesis.
    public let isSendableByUser: Bool

    public init(
        id: UUID,
        url: String,
        source: String,
        receivedAt: Date,
        excerpts: [SavedLinkExcerpt] = [],
        excerptVersion: Int = 1,
        isSendableByUser: Bool = true
    ) {
        self.id = id
        self.url = url
        self.source = source
        self.receivedAt = receivedAt
        self.excerpts = excerpts
        self.excerptVersion = max(1, excerptVersion)
        self.isSendableByUser = isSendableByUser
    }

    public var bodyNoticeText: String { SharedLinkPresentation.missingBodyNoticeText }

    public var hasExcerpt: Bool { !excerpts.isEmpty }

    /// Full combined excerpt text verbatim (used as the exact citation source for PA-22 research briefs).
    public var combinedExcerptText: String {
        excerpts.map(\.text).joined(separator: "\n\n")
    }

    /// Stable SHA-256 fingerprint of `combinedExcerptText` for detecting source excerpt edits.
    public var contentFingerprint: String {
        BriefContentFingerprint.sha256Hex(of: combinedExcerptText)
    }

    /// True iff the user allows this saved link for brief synthesis AND it carries non-empty excerpt text.
    public var isSendableForBrief: Bool {
        isSendableByUser && hasExcerpt && !combinedExcerptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// First saved excerpt, or an explicit marker. Never synthesizes a summary from the URL.
    public var excerptSummaryText: String {
        excerpts.first?.text ?? SharedLinkPresentation.missingExcerptText
    }

    public var sourceDisplayText: String {
        SharedLinkPresentation.sourceDisplayText(from: source, for: url)
    }
}

public struct SavedLinkImportOutcome: Sendable, Equatable {
    public let link: SavedLink
    public let wasReplay: Bool

    public init(link: SavedLink, wasReplay: Bool) {
        self.link = link
        self.wasReplay = wasReplay
    }
}

/// Narrow seam for the offline saved-link collection so timeline-only test doubles stay small.
public protocol SavedLinksStore: Sendable {
    func importSharedLink(_ handoff: SharedLinkHandoff) throws -> SavedLinkImportOutcome
    func fetchSavedLinks() throws -> [SavedLink]
    func fetchSavedLink(id: UUID) throws -> SavedLink?
    func searchSavedLinks(query: String) throws -> [SavedLink]
    func updateSavedLinkExcerpt(linkId: UUID, newText: String) throws -> SavedLink
    func setSavedLinkBriefSendable(id: UUID, sendable: Bool) throws -> SavedLink
    func deleteSavedLink(id: UUID) throws
}
