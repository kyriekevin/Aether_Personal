import Foundation

public final class SummaryService {
    private let rawConfig: [String: String]
    private let extensionDataDir: String
    private let source: SummarySource
    private var cached: SummarySnapshot?

    public init(rawConfig: [String: String], extensionDataDir: String, source: SummarySource) {
        self.rawConfig = rawConfig
        self.extensionDataDir = extensionDataDir
        self.source = source
    }

    public var hasCachedSummary: Bool {
        cached != nil
    }

    public func clearCache() {
        cached = nil
    }

    public func render(contribution: String) -> JSONValue {
        let presentation = evaluate()
        return SummaryViewRenderer.view(for: presentation, contribution: contribution)
    }

    public func evaluate() -> SummaryPresentation {
        switch SummaryCardConfig.parse(rawConfig) {
        case .ready(let config):
            let outcome = source.fetch(config: config, childHome: resolvedChildHome())
            switch outcome {
            case .snapshot(let snapshot):
                let allowed = Set(config.allowedPairs)
                let filtered = snapshot.categories.filter { category in
                    allowed.contains(SpaceCategoryPair(spaceId: category.spaceId, categoryKey: category.categoryKey))
                }
                let safeSnapshot = SummarySnapshot(categories: filtered, observedAt: snapshot.observedAt)
                cached = safeSnapshot
                return .fresh(safeSnapshot)
            case .permissionDenied:
                cached = nil
                return .permissionDenied
            case .unavailable:
                if let cached {
                    return .stale(cached)
                }
                return .unavailable
            }
        case .noPermissions:
            cached = nil
            return .permissionDenied
        case .invalid:
            cached = nil
            return .unavailable
        }
    }

    private func resolvedChildHome() -> String {
        let dir = extensionDataDir.trimmingCharacters(in: .whitespacesAndNewlines)
        let home = dir.isEmpty
            ? NSTemporaryDirectory() + "personal-summary-extension-data"
            : dir
        try? FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
        return home
    }
}
