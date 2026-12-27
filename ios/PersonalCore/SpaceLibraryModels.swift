import Foundation

public struct SpaceProvenance: Equatable, Sendable, Hashable {
    public let sourceInstance: String
    public let spaceId: String
    public let scopeId: String
    public let categoryKey: String
    public let entryId: String
    public let fingerprint: String
    public let observedAt: String

    public init(
        sourceInstance: String,
        spaceId: String,
        scopeId: String,
        categoryKey: String,
        entryId: String,
        fingerprint: String,
        observedAt: String
    ) {
        self.sourceInstance = sourceInstance
        self.spaceId = spaceId
        self.scopeId = scopeId
        self.categoryKey = categoryKey
        self.entryId = entryId
        self.fingerprint = fingerprint
        self.observedAt = observedAt
    }

    public var sourceId: String {
        SpaceSourceIdentity.make(
            sourceInstance: sourceInstance,
            spaceId: spaceId,
            scopeId: scopeId
        )
    }
}

public struct StoredSpaceEntry: Identifiable, Equatable, Sendable {
    public let id: String
    public let categoryKey: String
    public let categoryName: String
    public let title: String
    public let status: String
    public let phase: String
    public let values: [String: PackageValue]
    public let provenance: SpaceProvenance

    public init(
        id: String,
        categoryKey: String,
        categoryName: String,
        title: String,
        status: String,
        phase: String,
        values: [String: PackageValue],
        provenance: SpaceProvenance
    ) {
        self.id = id
        self.categoryKey = categoryKey
        self.categoryName = categoryName
        self.title = title
        self.status = status
        self.phase = phase
        self.values = values
        self.provenance = provenance
    }

    public var sourceId: String { provenance.sourceId }

    public var formattedValues: String {
        SpacePresentation.formattedValues(values)
    }
}

public struct ImportedSpaceSource: Identifiable, Equatable, Sendable {
    public let id: String
    public let sourceInstance: String
    public let spaceId: String
    public let spaceName: String
    public let scopeId: String
    public let observedAt: String
    public let observedAtDate: Date
    public let categories: [SpacePackageCategory]
    public let contentFingerprint: String
    public let entryCount: Int
    public let isStale: Bool
    public let staleReason: String?
    public let importedAt: Date

    public init(
        id: String,
        sourceInstance: String,
        spaceId: String,
        spaceName: String,
        scopeId: String,
        observedAt: String,
        observedAtDate: Date,
        categories: [SpacePackageCategory],
        contentFingerprint: String,
        entryCount: Int,
        isStale: Bool,
        staleReason: String?,
        importedAt: Date
    ) {
        self.id = id
        self.sourceInstance = sourceInstance
        self.spaceId = spaceId
        self.spaceName = spaceName
        self.scopeId = scopeId
        self.observedAt = observedAt
        self.observedAtDate = observedAtDate
        self.categories = categories
        self.contentFingerprint = contentFingerprint
        self.entryCount = entryCount
        self.isStale = isStale
        self.staleReason = staleReason
        self.importedAt = importedAt
    }
}

public enum SpaceImportOutcome: Equatable, Sendable {
    case imported(sourceId: String, entryCount: Int, replacedExisting: Bool)
    case rejectedOlderVersion(sourceId: String, existingObservedAt: String)
}

public enum SpaceStoreError: Error, Equatable, Sendable {
    case storageFailed(String)
    case sourceNotFound(String)
}

public enum SpaceSearchHit: Equatable, Sendable, Identifiable {
    case sourceEntry(sourceId: String, entry: StoredSpaceEntry)
    case localEntry(TimelineEntry)

    public var id: String {
        switch self {
        case .sourceEntry(let sourceId, let entry):
            return "source|\(sourceId)|\(entry.id)"
        case .localEntry(let entry):
            return "local|\(entry.id.uuidString)"
        }
    }

    public var title: String {
        switch self {
        case .sourceEntry(_, let entry):
            return entry.title
        case .localEntry(let entry):
            return entry.summary
        }
    }

    public var kindLabel: String {
        switch self {
        case .sourceEntry:
            return "来源"
        case .localEntry:
            return "本机"
        }
    }

    public var isSourceEntry: Bool {
        if case .sourceEntry = self { return true }
        return false
    }
}

public protocol SpaceStore: Sendable {
    func applyPackage(_ package: SpacePackage) throws -> SpaceImportOutcome
    func fetchSources() throws -> [ImportedSpaceSource]
    func fetchSource(id: String) throws -> ImportedSpaceSource?
    func fetchEntries(sourceId: String) throws -> [StoredSpaceEntry]
    func markSourceStale(id: String, reason: String) throws
    func revokeSource(id: String) throws
    func searchSourceEntries(query: String) throws -> [SpaceSearchHit]
}

public protocol PersonalStore: TimelineStore, SpaceStore {}

public enum SpaceDateFormatter {
    private static let gregorianCalendar = Calendar(identifier: .gregorian)

    public static func parseISO8601(_ value: String) -> Date? {
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        if let date = standard.date(from: value) {
            return date
        }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value)
    }

    public static func format(_ iso: String, timeZone: TimeZone) -> String {
        guard let date = parseISO8601(iso) else { return iso }
        let formatter = DateFormatter()
        formatter.calendar = gregorianCalendar
        formatter.locale = Locale(identifier: "zh_Hans_CN")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }
}
