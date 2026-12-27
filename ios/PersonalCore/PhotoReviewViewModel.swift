import Foundation
import Observation

@MainActor
@Observable
public final class PhotoReviewViewModel {
    public private(set) var authorizationState: PhotoAuthorizationState = .notDetermined
    public private(set) var dayCards: [PhotoReviewDayCard] = []
    public private(set) var errorMessage: String?

    private var store: (any PhotoReviewStore)?
    private let storeFactory: (@Sendable () throws -> any PhotoReviewStore)?
    private let photoLibrary: any PhotoLibraryProviding
    private let clock: any TimelineClock

    private var cachedEntries: [TimelineEntry] = []
    private var cachedAssets: [PhotoAssetCandidate] = []
    private var recommendations: [EventCalendarDay: PhotoRecommendation] = [:]
    private var hiddenDays: Set<EventCalendarDay> = []
    private var thumbnails: [String: Data] = [:]
    private var didLoadAuthorized = false
    private var inFlightDays: Set<EventCalendarDay> = []

    private init(
        store: (any PhotoReviewStore)?,
        storeFactory: (@Sendable () throws -> any PhotoReviewStore)?,
        photoLibrary: any PhotoLibraryProviding,
        clock: any TimelineClock
    ) {
        self.store = store
        self.storeFactory = storeFactory
        self.photoLibrary = photoLibrary
        self.clock = clock
    }

    public convenience init(
        store: any PhotoReviewStore,
        photoLibrary: any PhotoLibraryProviding,
        clock: any TimelineClock = SystemTimelineClock()
    ) {
        self.init(store: store, storeFactory: nil, photoLibrary: photoLibrary, clock: clock)
    }

    public convenience init(
        storeFactory: @escaping @Sendable () throws -> any PhotoReviewStore,
        photoLibrary: any PhotoLibraryProviding,
        clock: any TimelineClock = SystemTimelineClock()
    ) {
        self.init(store: nil, storeFactory: storeFactory, photoLibrary: photoLibrary, clock: clock)
    }

    public var today: EventCalendarDay {
        EventCalendarDay(date: clock.now(), timeZone: clock.currentTimeZone())
    }

    public var canRequestAuthorization: Bool {
        authorizationState == .notDetermined
    }

    public var canRecheckAuthorization: Bool {
        authorizationState == .denied || authorizationState == .restricted
    }

    public var localOnlyNoticeText: String {
        "照片只在本机处理，不上传。"
    }

    @discardableResult
    public func loadReview() async -> Bool {
        guard let activeStore = ensureStore() else { return false }
        let state = photoLibrary.authorizationState()
        authorizationState = state
        do {
            let entries = try activeStore.fetchEntries()
            cachedEntries = entries
            guard state.isAuthorized else {
                applyUnauthorized(using: entries, state: state)
                return true
            }
            let assets = try await photoLibrary.fetchPhotoCandidates()
            let postState = photoLibrary.authorizationState()
            guard postState.isAuthorized else {
                authorizationState = postState
                applyUnauthorized(using: entries, state: postState)
                return true
            }
            cachedAssets = assets
            let storedRecommendations = try activeStore.fetchPhotoRecommendations()
            let storedHidden = try activeStore.fetchHiddenPhotoDays()
            recommendations = Dictionary(uniqueKeysWithValues: storedRecommendations.map { ($0.day, $0) })
            hiddenDays = storedHidden
            thumbnails = [:]
            buildAuthorizedCards(entries: entries, assets: assets)
            errorMessage = nil
            didLoadAuthorized = true
            return true
        } catch {
            errorMessage = "无法读取本机相册或档案，请重试"
            return false
        }
    }

    /// Lightweight launch check: if photo access is not authorized, clears cached identifiers,
    /// reasons and thumbnails immediately without touching the photo library. Authorized launches
    /// wait until the review page opens before reading any photo metadata.
    public func clearCacheIfNotAuthorized() {
        let state = photoLibrary.authorizationState()
        authorizationState = state
        guard !state.isAuthorized else { return }
        guard let activeStore = ensureStore() else { return }
        let entries = (try? activeStore.fetchEntries()) ?? []
        cachedEntries = entries
        applyUnauthorized(using: entries, state: state)
    }

    public func refreshForForeground() async {
        _ = await loadReview()
    }

    public func requestPhotoAuthorization() async {
        let newState = await photoLibrary.requestAuthorization()
        authorizationState = newState
        if newState.isAuthorized {
            _ = await loadReview()
            return
        }
        guard let activeStore = ensureStore() else { return }
        let entries = (try? activeStore.fetchEntries()) ?? cachedEntries
        cachedEntries = entries
        applyUnauthorized(using: entries, state: newState)
    }

    public func generateRecommendationIfNeeded(for day: EventCalendarDay) async {
        guard enforceAuthorization() else { return }
        if !didLoadAuthorized {
            _ = await loadReview()
            guard didLoadAuthorized, enforceAuthorization() else { return }
        }
        guard !inFlightDays.contains(day) else { return }
        guard let index = dayCards.firstIndex(where: { $0.day == day }) else { return }
        switch dayCards[index].photoState {
        case .textOnly:
            return
        case .recommended, .loading:
            break
        }
        guard let activeStore = ensureStore() else { return }
        let timeZone = clock.currentTimeZone()
        let dayAssets = PhotoRecommendationEngine.assets(on: day, in: cachedAssets, timeZone: timeZone)
        guard !dayAssets.isEmpty else {
            updateCard(day: day, state: .textOnly(.noPhotos))
            return
        }
        inFlightDays.insert(day)
        defer { inFlightDays.remove(day) }

        let dayAssetIds = Set(dayAssets.map(\.localIdentifier))
        if let existing = recommendations[day], dayAssetIds.contains(existing.photoLocalIdentifier) {
            if thumbnails[existing.photoLocalIdentifier] == nil {
                let data = try? await photoLibrary.loadThumbnailData(
                    forLocalIdentifier: existing.photoLocalIdentifier,
                    targetPixelSize: Self.displayThumbnailPixelSize
                )
                guard enforceAuthorization() else { return }
                if let data {
                    thumbnails[existing.photoLocalIdentifier] = data
                }
            }
            updateCard(
                day: day,
                state: .recommended(existing, thumbnailData: thumbnails[existing.photoLocalIdentifier])
            )
            return
        }

        let entriesForDay = cachedEntries.filter { $0.eventDay == day }
        let library = photoLibrary
        let selection = await PhotoRecommendationEngine.selectRepresentative(
            for: day,
            assets: cachedAssets,
            entries: entriesForDay,
            timeZone: timeZone,
            thumbnailLoader: { localIdentifier, targetPixelSize in
                try? await library.loadThumbnailData(
                    forLocalIdentifier: localIdentifier,
                    targetPixelSize: targetPixelSize
                )
            }
        )
        guard enforceAuthorization() else { return }
        guard let selection else {
            updateCard(day: day, state: .textOnly(.noPhotos))
            return
        }
        let recommendation = PhotoRecommendation(
            day: day,
            photoLocalIdentifier: selection.photoLocalIdentifier,
            reason: selection.reason,
            source: .automatic
        )
        do {
            try activeStore.savePhotoRecommendation(recommendation)
        } catch {
            errorMessage = "未能保存照片推荐，请重试"
            return
        }
        recommendations[day] = recommendation
        var displayData: Data?
        if let data = try? await photoLibrary.loadThumbnailData(
            forLocalIdentifier: recommendation.photoLocalIdentifier,
            targetPixelSize: Self.displayThumbnailPixelSize
        ) {
            displayData = data
        }
        guard enforceAuthorization() else { return }
        if let displayData {
            thumbnails[recommendation.photoLocalIdentifier] = displayData
        }
        errorMessage = nil
        updateCard(
            day: day,
            state: .recommended(recommendation, thumbnailData: thumbnails[recommendation.photoLocalIdentifier])
        )
    }

    /// Metadata and local thumbnails for the photos taken on `day`, sorted by capture time and id.
    /// Missing times/dimensions are surfaced as nil, never guessed.
    public func replacementCandidates(for day: EventCalendarDay) async -> [ReviewReplacementCandidate] {
        guard enforceAuthorization(), didLoadAuthorized else { return [] }
        let timeZone = clock.currentTimeZone()
        let dayAssets = PhotoRecommendationEngine.assets(on: day, in: cachedAssets, timeZone: timeZone)
            .sorted { lhs, rhs in
                let lhsDate = lhs.creationDate ?? .distantFuture
                let rhsDate = rhs.creationDate ?? .distantFuture
                if lhsDate != rhsDate { return lhsDate < rhsDate }
                return lhs.localIdentifier < rhs.localIdentifier
            }
        let eventTimeZone = EventTimeZone(timeZone: timeZone, at: clock.now())
        var result: [ReviewReplacementCandidate] = []
        for asset in dayAssets {
            let data = try? await photoLibrary.loadThumbnailData(
                forLocalIdentifier: asset.localIdentifier,
                targetPixelSize: Self.replacementThumbnailPixelSize
            )
            guard enforceAuthorization() else { return [] }
            let timeText = asset.creationDate.map { eventTimeZone.format($0, pattern: "HH:mm") }
            let dimensionText: String? = {
                guard let count = asset.pixelCount, count > 0 else { return nil }
                return "\(asset.pixelWidth) × \(asset.pixelHeight)"
            }()
            result.append(
                ReviewReplacementCandidate(
                    localIdentifier: asset.localIdentifier,
                    timeText: timeText,
                    dimensionText: dimensionText,
                    thumbnailData: data
                )
            )
        }
        return result
    }

    @discardableResult
    public func replacePhoto(for day: EventCalendarDay, withLocalIdentifier localIdentifier: String) async -> Bool {
        guard enforceAuthorization(), didLoadAuthorized else { return false }
        guard !hiddenDays.contains(day), let activeStore = ensureStore() else { return false }
        let dayAssets = PhotoRecommendationEngine.assets(on: day, in: cachedAssets, timeZone: clock.currentTimeZone())
        guard dayAssets.contains(where: { $0.localIdentifier == localIdentifier }) else {
            errorMessage = "找不到这张照片，请改用其他照片"
            return false
        }
        let previousIdentifier = recommendations[day]?.photoLocalIdentifier
        let recommendation = PhotoRecommendation(
            day: day,
            photoLocalIdentifier: localIdentifier,
            reason: PhotoRecommendationReason.userReplaced,
            source: .userReplaced
        )
        do {
            try activeStore.savePhotoRecommendation(recommendation)
        } catch {
            errorMessage = "未能保存照片替换，请重试"
            return false
        }
        let data = try? await photoLibrary.loadThumbnailData(
            forLocalIdentifier: localIdentifier,
            targetPixelSize: Self.displayThumbnailPixelSize
        )
        guard enforceAuthorization() else { return false }
        recommendations[day] = recommendation
        if let previousIdentifier, previousIdentifier != localIdentifier {
            thumbnails[previousIdentifier] = nil
        }
        if let data {
            thumbnails[localIdentifier] = data
        }
        errorMessage = nil
        updateCard(day: day, state: .recommended(recommendation, thumbnailData: thumbnails[localIdentifier]))
        return true
    }

    @discardableResult
    public func hideDay(_ day: EventCalendarDay) -> Bool {
        guard enforceAuthorization() else { return false }
        guard let index = dayCards.firstIndex(where: { $0.day == day }),
              case .recommended(let recommendation, _) = dayCards[index].photoState,
              let activeStore = ensureStore() else {
            return false
        }
        do {
            try activeStore.hidePhotoDay(day)
        } catch {
            errorMessage = "未能隐藏这天的照片推荐，请重试"
            return false
        }
        hiddenDays.insert(day)
        recommendations[day] = nil
        thumbnails[recommendation.photoLocalIdentifier] = nil
        errorMessage = nil
        updateCard(day: day, state: .textOnly(.hidden))
        return true
    }

    public func card(for day: EventCalendarDay) -> PhotoReviewDayCard? {
        dayCards.first { $0.day == day }
    }

    static let displayThumbnailPixelSize = 512
    static let replacementThumbnailPixelSize = 256

    /// Checks the authorization state without touching photo contents; downgrades and clears
    /// in-memory state when access was revoked.
    @discardableResult
    private func enforceAuthorization() -> Bool {
        let state = photoLibrary.authorizationState()
        if state.isAuthorized {
            authorizationState = state
            return true
        }
        authorizationState = state
        guard let activeStore = ensureStore() else { return false }
        let entries = (try? activeStore.fetchEntries()) ?? cachedEntries
        cachedEntries = entries
        applyUnauthorized(using: entries, state: state)
        return false
    }

    /// Downgrades to text cards immediately: clears in-memory thumbnails/assets/recommendations
    /// and deletes cached photo identifiers and reasons from the local archive. Never reads photos.
    private func applyUnauthorized(using entries: [TimelineEntry], state: PhotoAuthorizationState) {
        authorizationState = state
        cachedEntries = entries
        cachedAssets = []
        recommendations = [:]
        hiddenDays = []
        thumbnails = [:]
        didLoadAuthorized = false
        if let activeStore = ensureStore() {
            do {
                try activeStore.clearPhotoRecommendationCache()
                errorMessage = nil
            } catch {
                errorMessage = "未能清除相册推荐缓存，请重试"
            }
        }
        dayCards = makeEntryDayCards(entries: entries, photoState: .textOnly(.unauthorized(state)))
    }

    private func buildAuthorizedCards(entries: [TimelineEntry], assets: [PhotoAssetCandidate]) {
        let timeZone = clock.currentTimeZone()
        var photoDays = Set<EventCalendarDay>()
        for asset in assets {
            guard let creationDate = asset.creationDate else { continue }
            photoDays.insert(EventCalendarDay(date: creationDate, timeZone: timeZone))
        }
        let timelineEntriesByDay = Dictionary(grouping: entries.filter { $0.eventDay != nil }, by: { $0.eventDay! })
        let entryDays = Set(timelineEntriesByDay.keys)
        var allDays = photoDays.union(entryDays)
        if allDays.isEmpty {
            allDays.insert(today)
        }
        dayCards = allDays.sorted(by: >).map { day in
            let dayEntries = (timelineEntriesByDay[day] ?? []).map(Self.textEntry)
            let state: ReviewDayPhotoState
            if hiddenDays.contains(day) {
                state = .textOnly(.hidden)
            } else if !photoDays.contains(day) {
                state = .textOnly(.noPhotos)
            } else if let existing = recommendations[day],
                      PhotoRecommendationEngine.assets(on: day, in: assets, timeZone: timeZone)
                        .contains(where: { $0.localIdentifier == existing.photoLocalIdentifier }) {
                state = .recommended(existing, thumbnailData: thumbnails[existing.photoLocalIdentifier])
            } else {
                state = .loading
            }
            return PhotoReviewDayCard(day: day, entries: dayEntries, photoState: state)
        }
    }

    private func makeEntryDayCards(entries: [TimelineEntry], photoState: ReviewDayPhotoState) -> [PhotoReviewDayCard] {
        let timelineEntriesByDay = Dictionary(grouping: entries.filter { $0.eventDay != nil }, by: { $0.eventDay! })
        var days = Set(timelineEntriesByDay.keys)
        if days.isEmpty {
            days.insert(today)
        }
        return days.sorted(by: >).map { day in
            let dayEntries = (timelineEntriesByDay[day] ?? []).map(Self.textEntry)
            return PhotoReviewDayCard(day: day, entries: dayEntries, photoState: photoState)
        }
    }

    private static func textEntry(from entry: TimelineEntry) -> ReviewDayTextEntry {
        ReviewDayTextEntry(
            id: entry.id,
            timeText: entry.rowTimeText,
            rawText: entry.rawText
        )
    }

    private func updateCard(day: EventCalendarDay, state: ReviewDayPhotoState) {
        guard let index = dayCards.firstIndex(where: { $0.day == day }) else { return }
        let card = dayCards[index]
        dayCards[index] = PhotoReviewDayCard(day: card.day, entries: card.entries, photoState: state)
    }

    private func ensureStore() -> (any PhotoReviewStore)? {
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
}
