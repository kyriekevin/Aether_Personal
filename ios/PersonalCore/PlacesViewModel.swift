import Foundation
import Observation

/// Local-only state for the Places want-to-go & visited list (PA-14).
/// Never fetches web pages and never uses CoreLocation or MapKit.
@MainActor
@Observable
public final class PlacesViewModel {
    public var selectedCity: String? = nil {
        didSet {
            if !suppressFilterRecompute, selectedCity != oldValue {
                recomputeFilteredPlaces()
            }
        }
    }
    public var selectedStatus: PlaceFilterStatus = .all {
        didSet {
            if !suppressFilterRecompute, selectedStatus != oldValue {
                recomputeFilteredPlaces()
            }
        }
    }
    public var selectedYear: Int? = nil {
        didSet {
            if !suppressFilterRecompute, selectedYear != oldValue {
                recomputeFilteredPlaces()
            }
        }
    }
    public var searchText: String = "" {
        didSet {
            if !suppressFilterRecompute, searchText != oldValue {
                recomputeFilteredPlaces()
            }
        }
    }

    public private(set) var places: [Place] = []
    public private(set) var filteredPlaces: [Place] = []
    public private(set) var availableCities: [String] = []
    public private(set) var availableYears: [Int] = []
    public private(set) var visitStats: PlaceVisitStats = .empty
    public private(set) var errorMessage: String?

    @ObservationIgnored private var suppressFilterRecompute = false
    private var store: (any PlaceStore)?
    private let storeFactory: (@Sendable () throws -> any PlaceStore)?
    private let clock: any TimelineClock

    public var today: EventCalendarDay {
        EventCalendarDay(date: clock.now(), timeZone: clock.currentTimeZone())
    }

    public var timeZone: TimeZone {
        clock.currentTimeZone()
    }

    public var hasActiveFilters: Bool {
        !searchText.isEmpty || selectedCity != nil || selectedStatus != .all || selectedYear != nil
    }

    private init(
        store: (any PlaceStore)?,
        storeFactory: (@Sendable () throws -> any PlaceStore)?,
        clock: any TimelineClock
    ) {
        self.store = store
        self.storeFactory = storeFactory
        self.clock = clock
    }

    public convenience init(
        store: any PlaceStore,
        clock: any TimelineClock = SystemTimelineClock()
    ) {
        self.init(store: store, storeFactory: nil, clock: clock)
    }

    public convenience init(
        storeFactory: @escaping @Sendable () throws -> any PlaceStore,
        clock: any TimelineClock = SystemTimelineClock()
    ) {
        self.init(store: nil, storeFactory: storeFactory, clock: clock)
    }

    @discardableResult
    public func loadPlaces() -> Bool {
        guard let activeStore = ensureStore() else { return false }
        return reload(from: activeStore)
    }

    public func place(id: UUID) -> Place? {
        places.first { $0.id == id }
    }

    public func places(forSavedLinkId linkId: UUID) -> [Place] {
        places.filter { $0.savedLinkId == linkId }
    }

    @discardableResult
    public func createPlace(
        name: String,
        city: String,
        from link: SavedLink,
        linkMarkedUnavailable: Bool = false
    ) -> Place? {
        createPlace(
            name: name,
            city: city,
            source: PlaceSourceSnapshot(from: link, linkMarkedUnavailable: linkMarkedUnavailable)
        )
    }

    @discardableResult
    public func createPlace(
        name: String,
        city: String,
        source: PlaceSourceSnapshot = .empty
    ) -> Place? {
        guard let activeStore = ensureStore() else { return nil }
        do {
            let created = try activeStore.createPlace(
                name: name,
                city: city,
                source: source
            )
            errorMessage = nil
            _ = reload(from: activeStore)
            return created
        } catch {
            errorMessage = Self.userMessage(for: error, fallback: "无法保存地点，请重试")
            return nil
        }
    }

    @discardableResult
    public func updatePlaceDetails(id: UUID, name: String, city: String) -> Place? {
        guard let activeStore = ensureStore() else { return nil }
        do {
            let updated = try activeStore.updatePlaceDetails(id: id, name: name, city: city)
            errorMessage = nil
            _ = reload(from: activeStore)
            return updated
        } catch {
            errorMessage = Self.userMessage(for: error, fallback: "无法修改地点信息，请重试")
            return nil
        }
    }

    @discardableResult
    public func confirmVisited(id: UUID, visitedDay: EventCalendarDay? = nil) -> Place? {
        guard let activeStore = ensureStore() else { return nil }
        do {
            let updated = try activeStore.confirmPlaceVisited(id: id, visitedDay: visitedDay)
            errorMessage = nil
            _ = reload(from: activeStore)
            return updated
        } catch {
            errorMessage = Self.userMessage(for: error, fallback: "无法确认到访，请重试")
            return nil
        }
    }

    @discardableResult
    public func undoVisit(id: UUID) -> Place? {
        guard let activeStore = ensureStore() else { return nil }
        do {
            let updated = try activeStore.undoPlaceVisit(id: id)
            errorMessage = nil
            _ = reload(from: activeStore)
            return updated
        } catch {
            errorMessage = Self.userMessage(for: error, fallback: "无法撤销到访，请重试")
            return nil
        }
    }

    @discardableResult
    public func cancelPlan(id: UUID) -> Place? {
        guard let activeStore = ensureStore() else { return nil }
        do {
            let updated = try activeStore.cancelPlacePlan(id: id)
            errorMessage = nil
            _ = reload(from: activeStore)
            return updated
        } catch {
            errorMessage = Self.userMessage(for: error, fallback: "无法取消计划，请重试")
            return nil
        }
    }

    @discardableResult
    public func restoreToWantToGo(id: UUID) -> Place? {
        guard let activeStore = ensureStore() else { return nil }
        do {
            let updated = try activeStore.restorePlaceToWantToGo(id: id)
            errorMessage = nil
            _ = reload(from: activeStore)
            return updated
        } catch {
            errorMessage = Self.userMessage(for: error, fallback: "无法重新加入想去，请重试")
            return nil
        }
    }

    @discardableResult
    public func setLinkUnavailable(id: UUID, unavailable: Bool) -> Place? {
        guard let activeStore = ensureStore() else { return nil }
        do {
            let updated = try activeStore.setPlaceLinkUnavailable(id: id, unavailable: unavailable)
            errorMessage = nil
            _ = reload(from: activeStore)
            return updated
        } catch {
            errorMessage = Self.userMessage(for: error, fallback: "无法更新链接状态，请重试")
            return nil
        }
    }

    @discardableResult
    public func applyFilter(
        city: String?,
        status: PlaceFilterStatus? = nil,
        year: Int?? = nil,
        query: String? = nil
    ) -> Bool {
        guard let activeStore = ensureStore() else { return false }
        suppressFilterRecompute = true
        selectedCity = city
        if let status {
            selectedStatus = status
        }
        if let year {
            selectedYear = year
        }
        if let query {
            searchText = query
        }
        suppressFilterRecompute = false
        return recomputeFilteredPlaces(using: activeStore)
    }

    @discardableResult
    public func resetFilters() -> Bool {
        applyFilter(city: nil, status: .all, year: .some(nil), query: "")
    }

    private func ensureStore() -> (any PlaceStore)? {
        if let store { return store }
        guard let storeFactory else {
            errorMessage = "无法打开本机档案，请重试"
            return nil
        }
        do {
            let opened = try storeFactory()
            store = opened
            return opened
        } catch {
            errorMessage = "无法打开本机档案，请重试"
            return nil
        }
    }

    @discardableResult
    private func reload(from activeStore: any PlaceStore) -> Bool {
        do {
            let loaded = try activeStore.fetchPlaces()
            places = loaded
            availableCities = Array(Set(loaded.map(\.city))).sorted()
            visitStats = PlaceVisitStats.compute(from: loaded)
            availableYears = visitStats.byYear.map(\.year)
            suppressFilterRecompute = true
            if let currentCity = selectedCity, !availableCities.contains(currentCity) {
                selectedCity = nil
            }
            if let currentYear = selectedYear, !availableYears.contains(currentYear) {
                selectedYear = nil
            }
            suppressFilterRecompute = false
            return recomputeFilteredPlaces(using: activeStore)
        } catch {
            errorMessage = "无法读取地点清单，请重试"
            return false
        }
    }

    private func recomputeFilteredPlaces() {
        guard let activeStore = ensureStore() else {
            filteredPlaces = places
            return
        }
        _ = recomputeFilteredPlaces(using: activeStore)
    }

    @discardableResult
    private func recomputeFilteredPlaces(using activeStore: any PlaceStore) -> Bool {
        do {
            filteredPlaces = try activeStore.filterPlaces(
                city: selectedCity,
                status: selectedStatus,
                year: selectedYear,
                query: searchText
            )
            return true
        } catch {
            errorMessage = "无法筛选地点清单，请重试"
            filteredPlaces = []
            return false
        }
    }

    private static func userMessage(for error: Error, fallback: String) -> String {
        if case let TimelineStoreError.invalidPlace(message) = error {
            return message
        }
        if case TimelineStoreError.placeNotFound = error {
            return "未找到这个地点"
        }
        return fallback
    }
}
