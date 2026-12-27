import Foundation

public struct SpaceCategoryPair: Hashable, Sendable {
    public let spaceId: String
    public let categoryKey: String

    public init(spaceId: String, categoryKey: String) {
        self.spaceId = spaceId
        self.categoryKey = categoryKey
    }

    public var rawValue: String {
        "\(spaceId):\(categoryKey)"
    }

    public static func parse(_ raw: String) -> SpaceCategoryPair? {
        let parts = raw.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        let spaceId = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
        let categoryKey = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !spaceId.isEmpty, !categoryKey.isEmpty else { return nil }
        guard !spaceId.contains(where: { $0.isWhitespace }), !categoryKey.contains(where: { $0.isWhitespace }) else {
            return nil
        }
        return SpaceCategoryPair(spaceId: spaceId, categoryKey: categoryKey)
    }
}

public struct CategorySummary: Equatable, Sendable {
    public let spaceId: String
    public let categoryKey: String
    public let categoryName: String
    public let count: Int

    public init(spaceId: String, categoryKey: String, categoryName: String, count: Int) {
        self.spaceId = spaceId
        self.categoryKey = categoryKey
        self.categoryName = categoryName
        self.count = count
    }
}

public struct SummarySnapshot: Equatable, Sendable {
    public let categories: [CategorySummary]
    public let observedAt: String

    public init(categories: [CategorySummary], observedAt: String) {
        self.categories = categories
        self.observedAt = observedAt
    }
}

public struct SummaryCardConfig: Equatable, Sendable {
    public let bridgePath: String
    public let spacesBin: String
    public let dataDir: String
    public let clock: String
    public let allowedPairs: [SpaceCategoryPair]

    public init(
        bridgePath: String,
        spacesBin: String,
        dataDir: String,
        clock: String,
        allowedPairs: [SpaceCategoryPair]
    ) {
        self.bridgePath = bridgePath
        self.spacesBin = spacesBin
        self.dataDir = dataDir
        self.clock = clock
        self.allowedPairs = allowedPairs
    }

    public enum ParseOutcome: Equatable, Sendable {
        case ready(SummaryCardConfig)
        case noPermissions
        case invalid
    }

    public static func parse(_ raw: [String: String]) -> ParseOutcome {
        func value(_ key: String) -> String {
            (raw[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let allowRaw = value("allow")
        if allowRaw.isEmpty {
            return .noPermissions
        }
        var pairs: [SpaceCategoryPair] = []
        for part in allowRaw.split(separator: ",", omittingEmptySubsequences: false) {
            let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            guard let pair = SpaceCategoryPair.parse(trimmed) else { return .invalid }
            if !pairs.contains(pair) {
                pairs.append(pair)
            }
        }
        guard !pairs.isEmpty else { return .invalid }

        let bridgePath = value("bridge_path")
        let dataDir = value("data_dir")
        guard !bridgePath.isEmpty, !dataDir.isEmpty else { return .invalid }

        return .ready(SummaryCardConfig(
            bridgePath: bridgePath,
            spacesBin: value("spaces_bin"),
            dataDir: dataDir,
            clock: value("clock"),
            allowedPairs: pairs
        ))
    }
}

public enum FetchOutcome: Equatable, Sendable {
    case snapshot(SummarySnapshot)
    case permissionDenied
    case unavailable
}

public enum SummaryPresentation: Equatable, Sendable {
    case fresh(SummarySnapshot)
    case stale(SummarySnapshot)
    case unavailable
    case permissionDenied
}

public protocol SummarySource: Sendable {
    func fetch(config: SummaryCardConfig, childHome: String) -> FetchOutcome
}
