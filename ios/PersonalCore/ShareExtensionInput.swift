import Foundation

/// Page information Safari hands to the share extension through the JS preprocessing file:
/// the page address, its title and the text the user selected. Nothing else is read.
public struct SharePageHint: Equatable, Sendable {
    public let title: String?
    public let url: String?
    public let selection: String?

    public init(title: String?, url: String?, selection: String?) {
        self.title = title
        self.url = url
        self.selection = selection
    }
}

/// Raw pieces collected from an `NSExtensionItem` before resolving them into a share input.
/// Business rules live here so they can be tested without the extension host.
public struct ShareExtensionPayload: Equatable, Sendable {
    public static let preprocessingResultsKey = "NSExtensionJavaScriptPreprocessingResultsKey"

    public var pageURL: String?
    public var pageTitle: String?
    public var selection: String?
    public var attributedTitle: String?
    public var attachmentURLs: [String]
    public var textPieces: [String]

    public init(
        pageURL: String? = nil,
        pageTitle: String? = nil,
        selection: String? = nil,
        attributedTitle: String? = nil,
        attachmentURLs: [String] = [],
        textPieces: [String] = []
    ) {
        self.pageURL = pageURL
        self.pageTitle = pageTitle
        self.selection = selection
        self.attributedTitle = attributedTitle
        self.attachmentURLs = attachmentURLs
        self.textPieces = textPieces
    }

    public static func page(fromPreprocessingPlist plist: [String: Any]) -> SharePageHint? {
        guard let results = plist[preprocessingResultsKey] as? [String: Any] else { return nil }
        let title = Self.trimmed(results["title"] as? String)
        let url = Self.trimmed(results["url"] as? String)
        let selection = Self.trimmed(results["selection"] as? String)
        guard !url.isEmpty || !title.isEmpty || !selection.isEmpty else { return nil }
        return SharePageHint(
            title: title.isEmpty ? nil : title,
            url: url.isEmpty ? nil : url,
            selection: selection.isEmpty ? nil : selection
        )
    }

    public mutating func mergePage(_ hint: SharePageHint) {
        if Self.trimmed(pageURL).isEmpty { pageURL = hint.url }
        if Self.trimmed(pageTitle).isEmpty { pageTitle = hint.title }
        if Self.trimmed(selection).isEmpty { selection = hint.selection }
    }

    /// Resolves the shared link, the excerpt (only text the user shared or selected) and its
    /// source. Throws when no link exists or the scheme is not http/https. Never invents a
    /// summary when no excerpt is present.
    public func resolvedInput() throws -> ShareSaveInput {
        let page = Self.trimmed(pageURL)
        let attachment = attachmentURLs.map(Self.trimmed).first { !$0.isEmpty } ?? ""
        let rawURL = !page.isEmpty ? page : attachment
        guard !rawURL.isEmpty else { throw ShareHandoffError.emptyURL }
        let validatedURL = try SharedLinkValidator.validate(urlText: rawURL)

        let pageTitleText = Self.trimmed(pageTitle)
        let attributed = Self.trimmed(attributedTitle)
        let title = !pageTitleText.isEmpty ? pageTitleText : attributed

        let selectionText = Self.trimmed(selection)
        let excluded: Set<String> = Set(
            [title, page, attachment, rawURL].filter { !$0.isEmpty }
        )
        var seen = Set<String>()
        var extraTexts: [String] = []
        for piece in textPieces.map(Self.trimmed) {
            guard !piece.isEmpty,
                  !excluded.contains(piece),
                  piece != selectionText,
                  seen.insert(piece).inserted else { continue }
            extraTexts.append(piece)
        }

        let excerpt = !selectionText.isEmpty ? selectionText : extraTexts.joined(separator: "\n\n")
        return ShareSaveInput(url: validatedURL, excerpt: excerpt, source: title)
    }

    private static func trimmed(_ value: String?) -> String {
        (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
