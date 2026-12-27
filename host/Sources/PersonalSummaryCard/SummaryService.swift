import Foundation

public final class SummaryService {
    private var rawConfig: [String: String]
    private let extensionDataDir: String
    private let source: SummarySource
    private struct CachedSummary {
        let snapshot: SummarySnapshot
        let allowedPairs: Set<SpaceCategoryPair>
    }

    private var cached: CachedSummary?

    public init(rawConfig: [String: String], extensionDataDir: String, source: SummarySource) {
        self.rawConfig = rawConfig
        self.extensionDataDir = extensionDataDir
        self.source = source
    }

    public func updateConfiguration(_ rawConfig: [String: String]) {
        self.rawConfig = rawConfig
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
                let safeSnapshot = snapshot.filtered(to: allowed)
                cached = CachedSummary(snapshot: safeSnapshot, allowedPairs: allowed)
                return .fresh(safeSnapshot)
            case .permissionDenied:
                cached = nil
                return .permissionDenied
            case .unavailable:
                let allowed = Set(config.allowedPairs)
                if let cached {
                    let filtered = cached.snapshot.filtered(to: allowed)
                    if !filtered.categories.isEmpty {
                        if cached.allowedPairs != allowed {
                            self.cached = CachedSummary(snapshot: filtered, allowedPairs: allowed)
                        }
                        return .stale(filtered)
                    }
                    self.cached = nil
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
