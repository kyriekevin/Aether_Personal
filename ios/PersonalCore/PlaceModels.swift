import Foundation

public enum PlaceVisitStatus: String, CaseIterable, Sendable, Equatable, Hashable, Identifiable {
    case wantToGo = "want_to_go"
    case visited = "visited"
    case canceled = "canceled"

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .wantToGo:
            return "想去"
        case .visited:
            return "已到访"
        case .canceled:
            return "已取消"
        }
    }

    public var systemImage: String {
        switch self {
        case .wantToGo:
            return "bookmark.fill"
        case .visited:
            return "checkmark.circle.fill"
        case .canceled:
            return "xmark.circle.fill"
        }
    }

    public var countsAsVisited: Bool {
        self == .visited
    }
}

public enum PlaceFilterStatus: String, CaseIterable, Sendable, Equatable, Hashable, Identifiable {
    case all
    case wantToGo = "want_to_go"
    case visited = "visited"
    case canceled = "canceled"

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .all:
            return "全部"
        case .wantToGo:
            return "想去"
        case .visited:
            return "已到访"
        case .canceled:
            return "已取消"
        }
    }

    public var systemImage: String {
        switch self {
        case .all:
            return "line.3.horizontal.decrease.circle"
        case .wantToGo:
            return "bookmark.fill"
        case .visited:
            return "checkmark.circle.fill"
        case .canceled:
            return "xmark.circle.fill"
        }
    }

    public var visitStatus: PlaceVisitStatus? {
        switch self {
        case .all:
            return nil
        case .wantToGo:
            return .wantToGo
        case .visited:
            return .visited
        case .canceled:
            return .canceled
        }
    }

    public func matches(_ status: PlaceVisitStatus) -> Bool {
        switch self {
        case .all:
            return true
        case .wantToGo:
            return status == .wantToGo
        case .visited:
            return status == .visited
        case .canceled:
            return status == .canceled
        }
    }
}

public struct Place: Identifiable, Sendable, Equatable, Hashable {
    public let id: UUID
    public let name: String
    public let city: String
    public let status: PlaceVisitStatus
    public let firstVisitedDay: EventCalendarDay?
    public let savedLinkId: UUID?
    public let sourceTitle: String
    public let sourceUrl: String
    public let sourceExcerpt: String
    public let linkMarkedUnavailable: Bool
    public let revision: Int
    public let createdAt: Date
    public let updatedAt: Date

    public init(
        id: UUID,
        name: String,
        city: String,
        status: PlaceVisitStatus,
        firstVisitedDay: EventCalendarDay?,
        savedLinkId: UUID?,
        sourceTitle: String,
        sourceUrl: String,
        sourceExcerpt: String,
        linkMarkedUnavailable: Bool,
        revision: Int,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.name = name
        self.city = city
        self.status = status
        self.firstVisitedDay = firstVisitedDay
        self.savedLinkId = savedLinkId
        self.sourceTitle = sourceTitle
        self.sourceUrl = sourceUrl
        self.sourceExcerpt = sourceExcerpt
        self.linkMarkedUnavailable = linkMarkedUnavailable
        self.revision = revision
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var hasSourceExcerpt: Bool {
        !sourceExcerpt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var sourceExcerptDisplayText: String {
        hasSourceExcerpt ? sourceExcerpt : SharedLinkPresentation.missingExcerptText
    }

    public var hasSourceUrl: Bool {
        !sourceUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var sourceTitleDisplayText: String {
        let trimmed = sourceTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return trimmed
        }
        if hasSourceUrl {
            return SharedLinkPresentation.sourceDisplayText(from: "", for: sourceUrl)
        }
        return SharedLinkPresentation.missingSourceText
    }

    public var firstVisitedDayText: String? {
        firstVisitedDay?.isoString
    }
}

public struct PlaceCityVisitCount: Identifiable, Sendable, Equatable, Hashable {
    public let city: String
    public let count: Int
    public var id: String { city }

    public init(city: String, count: Int) {
        self.city = city
        self.count = count
    }
}

public struct PlaceYearVisitCount: Identifiable, Sendable, Equatable, Hashable {
    public let year: Int
    public let count: Int
    public var id: Int { year }

    public init(year: Int, count: Int) {
        self.year = year
        self.count = count
    }
}

public struct PlaceCityYearVisitCount: Identifiable, Sendable, Equatable, Hashable {
    public let city: String
    public let year: Int
    public let count: Int
    public var id: String { "\(city)#\(year)" }

    public init(city: String, year: Int, count: Int) {
        self.city = city
        self.year = year
        self.count = count
    }
}

public struct PlaceVisitStats: Sendable, Equatable {
    public let totalVisitedCount: Int
    public let byCity: [PlaceCityVisitCount]
    public let byYear: [PlaceYearVisitCount]
    public let byCityAndYear: [PlaceCityYearVisitCount]

    public static let empty = PlaceVisitStats(
        totalVisitedCount: 0,
        byCity: [],
        byYear: [],
        byCityAndYear: []
    )

    public init(
        totalVisitedCount: Int,
        byCity: [PlaceCityVisitCount],
        byYear: [PlaceYearVisitCount],
        byCityAndYear: [PlaceCityYearVisitCount]
    ) {
        self.totalVisitedCount = totalVisitedCount
        self.byCity = byCity
        self.byYear = byYear
        self.byCityAndYear = byCityAndYear
    }

    public static func compute(from places: [Place]) -> PlaceVisitStats {
        let visitedPlaces = places.filter { $0.status.countsAsVisited }
        var cityCounts: [String: Int] = [:]
        var yearCounts: [Int: Int] = [:]
        var cityYearCounts: [CityYearKey: Int] = [:]

        for place in visitedPlaces {
            cityCounts[place.city, default: 0] += 1
            if let year = place.firstVisitedDay?.year {
                yearCounts[year, default: 0] += 1
                cityYearCounts[CityYearKey(city: place.city, year: year), default: 0] += 1
            }
        }

        let byCity = cityCounts
            .map { PlaceCityVisitCount(city: $0.key, count: $0.value) }
            .sorted { lhs, rhs in
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                return lhs.city < rhs.city
            }

        let byYear = yearCounts
            .map { PlaceYearVisitCount(year: $0.key, count: $0.value) }
            .sorted { $0.year > $1.year }

        let byCityAndYear = cityYearCounts
            .map { PlaceCityYearVisitCount(city: $0.key.city, year: $0.key.year, count: $0.value) }
            .sorted { lhs, rhs in
                if lhs.year != rhs.year { return lhs.year > rhs.year }
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                return lhs.city < rhs.city
            }

        return PlaceVisitStats(
            totalVisitedCount: visitedPlaces.count,
            byCity: byCity,
            byYear: byYear,
            byCityAndYear: byCityAndYear
        )
    }

    private struct CityYearKey: Hashable {
        let city: String
        let year: Int
    }
}

public protocol PlaceStore: Sendable {
    func createPlace(
        name: String,
        city: String,
        savedLinkId: UUID?,
        sourceTitle: String,
        sourceUrl: String,
        sourceExcerpt: String,
        linkMarkedUnavailable: Bool
    ) throws -> Place
    func updatePlaceDetails(id: UUID, name: String, city: String) throws -> Place
    func confirmPlaceVisited(id: UUID, visitedDay: EventCalendarDay?) throws -> Place
    func undoPlaceVisit(id: UUID) throws -> Place
    func cancelPlacePlan(id: UUID) throws -> Place
    func restorePlaceToWantToGo(id: UUID) throws -> Place
    func setPlaceLinkUnavailable(id: UUID, unavailable: Bool) throws -> Place
    func fetchPlaces() throws -> [Place]
    func fetchPlace(id: UUID) throws -> Place?
    func fetchPlaces(savedLinkId: UUID) throws -> [Place]
    func filterPlaces(city: String?, status: PlaceFilterStatus, query: String) throws -> [Place]
}

public extension PlaceStore {
    func createPlace(
        name: String,
        city: String,
        from link: SavedLink,
        linkMarkedUnavailable: Bool = false
    ) throws -> Place {
        let excerptSnapshot = link.excerpts.map(\.text).joined(separator: "\n\n")
        return try createPlace(
            name: name,
            city: city,
            savedLinkId: link.id,
            sourceTitle: link.sourceDisplayText,
            sourceUrl: link.url,
            sourceExcerpt: excerptSnapshot,
            linkMarkedUnavailable: linkMarkedUnavailable
        )
    }
}
