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

    public var pair: SpaceCategoryPair {
        SpaceCategoryPair(spaceId: spaceId, categoryKey: categoryKey)
    }
}

/// Observation time shown on everyday surfaces as a friendly local date/time in the fixed
/// timezone from PRODUCT.md (Asia/Shanghai); technical ISO values stay out of the UI.
public struct ObservationTime: Equatable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public var displayText: String {
        guard let date = Self.parse(rawValue) else { return "时间未知" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? TimeZone(secondsFromGMT: 8 * 3600)
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: date) + "（Asia/Shanghai）"
    }

    private static func parse(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        if let date = standard.date(from: trimmed) { return date }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: trimmed)
    }
}

public struct SummarySnapshot: Equatable, Sendable {
    public let categories: [CategorySummary]
    public let observedAt: ObservationTime

    public init(categories: [CategorySummary], observedAt: ObservationTime) {
        self.categories = categories
        self.observedAt = observedAt
    }

    public func filtered(to allowed: Set<SpaceCategoryPair>) -> SummarySnapshot {
        SummarySnapshot(
            categories: categories.filter { allowed.contains($0.pair) },
            observedAt: observedAt
        )
    }
}

public struct SummaryCardConfig: Equatable, Sendable {
    public enum Key {
        public static let bridgePath = "bridge_path"
        public static let spacesBin = "spaces_bin"
        public static let dataDir = "data_dir"
        public static let allow = "allow"
    }

    public let bridgePath: String
    public let spacesBin: String
    public let dataDir: String
    public let allowedPairs: [SpaceCategoryPair]

    public init(
        bridgePath: String,
        spacesBin: String,
        dataDir: String,
        allowedPairs: [SpaceCategoryPair]
    ) {
        self.bridgePath = bridgePath
        self.spacesBin = spacesBin
        self.dataDir = dataDir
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

        let allowRaw = value(Key.allow)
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

        let bridgePath = value(Key.bridgePath)
        let dataDir = value(Key.dataDir)
        guard !bridgePath.isEmpty, !dataDir.isEmpty else { return .invalid }

        return .ready(SummaryCardConfig(
            bridgePath: bridgePath,
            spacesBin: value(Key.spacesBin),
            dataDir: dataDir,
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
