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
    private var cachedAssetsByDay: [EventCalendarDay: [PhotoAssetCandidate]] = [:]
    private var recommendations: [EventCalendarDay: PhotoRecommendation] = [:]
    private var hiddenDays: Set<EventCalendarDay> = []
    private var thumbnails: [String: Data] = [:]
    private var visiblePhotoCountsByDay: [EventCalendarDay: Int] = [:]
    private var visiblePhotoCountsByMonth: [EventMonth: [EventCalendarDay: Int]] = [:]
    private var calendarDayPhotoStates: [EventCalendarDay: PhotoCalendarDayState] = [:]
    private var didLoadAuthorized = false
    private var hasClearedUnauthorizedCache = false
    private var inFlightDays: Set<EventCalendarDay> = []
    private var wipeGeneration: Int = 0
    private var activeLoadTasks: [UUID: Task<Bool, Never>] = [:]
    private var activeRecommendationTasks: [UUID: Task<Void, Never>] = [:]

    private enum ThumbnailLoadOutcome {
        case unauthorized
        case stale
        case loaded(Data?)
    }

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
        let generation = wipeGeneration
        let taskId = UUID()
        let task = Task { @MainActor [weak self] () -> Bool in
            guard let self else { return false }
            return await self.performLoadReview(generation: generation)
        }
        activeLoadTasks[taskId] = task
        defer { activeLoadTasks[taskId] = nil }
        return await task.value
    }

    private func performLoadReview(generation: Int) async -> Bool {
        guard let activeStore = ensureStore() else { return false }
        let state = photoLibrary.authorizationState()
        authorizationState = state
        do {
            let entries = try activeStore.fetchEntries()
            guard !Task.isCancelled, generation == wipeGeneration else { return false }
            cachedEntries = entries
            guard state.isAuthorized else {
                applyUnauthorized(using: entries, state: state)
                return true
            }
            let assets = try await photoLibrary.fetchPhotoCandidates()
            guard !Task.isCancelled, generation == wipeGeneration else { return false }
            let postState = photoLibrary.authorizationState()
            guard postState.isAuthorized else {
                downgradeToUnauthorized(state: postState, entries: entries)
                return true
            }
            cachedAssetsByDay = Self.groupAssetsByDay(assets, timeZone: clock.currentTimeZone())
            let storedRecommendations = try activeStore.fetchPhotoRecommendations()
            let storedHidden = try activeStore.fetchHiddenPhotoDays()
            guard !Task.isCancelled, generation == wipeGeneration else { return false }
            recommendations = Dictionary(uniqueKeysWithValues: storedRecommendations.map { ($0.day, $0) })
            hiddenDays = storedHidden
            thumbnails = [:]
            rebuildCalendarPhotoIndex()
            buildAuthorizedCards(entries: entries, assetsByDay: cachedAssetsByDay)
            errorMessage = nil
            didLoadAuthorized = true
            hasClearedUnauthorizedCache = false
            return true
        } catch {
            guard !Task.isCancelled, generation == wipeGeneration else { return false }
            errorMessage = "无法读取本机相册或档案，请重试"
            return false
        }
    }

    /// Clears all in-memory photo review cache & day cards after a confirmed privacy wipe and
    /// cancels any in-flight review or recommendation tasks so stale results cannot repopulate state.
    public func resetAfterPrivacyWipe() {
        wipeGeneration += 1
        for task in activeLoadTasks.values {
            task.cancel()
        }
        activeLoadTasks.removeAll()
        for task in activeRecommendationTasks.values {
            task.cancel()
        }
        activeRecommendationTasks.removeAll()
        cachedEntries = []
        cachedAssetsByDay = [:]
        recommendations = [:]
        hiddenDays = []
        thumbnails = [:]
        visiblePhotoCountsByDay = [:]
        visiblePhotoCountsByMonth = [:]
        calendarDayPhotoStates = [:]
        dayCards = []
        didLoadAuthorized = false
        inFlightDays = []
        errorMessage = nil
    }

    /// Lightweight launch/foreground check: reads only the authorization status. When access is not
    /// authorized it downgrades to text cards and clears cached identifiers, reasons and thumbnails
    /// once, without touching the photo library. When authorized it keeps existing cached state and
    /// does not read any photo metadata; the full `loadReview()` runs only while the review page is open.
    public func recheckAuthorization() {
        let state = photoLibrary.authorizationState()
        guard !state.isAuthorized else {
            authorizationState = state
            return
        }
        downgradeToUnauthorized(state: state)
    }

    public func requestPhotoAuthorization() async {
        let generation = wipeGeneration
        let newState = await photoLibrary.requestAuthorization()
        guard !Task.isCancelled, generation == wipeGeneration else { return }
        authorizationState = newState
        if newState.isAuthorized {
            _ = await loadReview()
            return
        }
        downgradeToUnauthorized(state: newState)
    }

    public func generateRecommendationIfNeeded(
        for day: EventCalendarDay,
        dayEntries: [TimelineEntry]? = nil
    ) async {
        let generation = wipeGeneration
        let taskId = UUID()
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.performGenerateRecommendationIfNeeded(
                for: day,
                dayEntries: dayEntries,
                generation: generation
            )
        }
        activeRecommendationTasks[taskId] = task
        defer { activeRecommendationTasks[taskId] = nil }
        await task.value
    }

    private func performGenerateRecommendationIfNeeded(
        for day: EventCalendarDay,
        dayEntries: [TimelineEntry]?,
        generation: Int
    ) async {
        guard !Task.isCancelled, generation == wipeGeneration else { return }
        guard let initialIndex = dayCards.firstIndex(where: { $0.day == day }) else { return }
        // Text-only cards (unauthorized, hidden, no photos) must not trigger authorization checks
        // or store cleanup; that is handled once by load/recheck paths.
        if case .textOnly = dayCards[initialIndex].photoState { return }
        guard ensureAuthorizedAccess() else { return }
        if !didLoadAuthorized {
            _ = await loadReview()
            guard !Task.isCancelled, generation == wipeGeneration else { return }
            guard didLoadAuthorized, ensureAuthorizedAccess() else { return }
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
        let expectedWipeEpoch = currentWipeEpoch(from: activeStore)
        let timeZone = clock.currentTimeZone()
        let dayAssets = cachedAssetsByDay[day] ?? []
        guard !dayAssets.isEmpty else {
            updateCard(day: day, state: .textOnly(.noPhotos))
            return
        }
        inFlightDays.insert(day)
        defer {
            if generation == wipeGeneration {
                inFlightDays.remove(day)
            }
        }

        let dayAssetIds = Set(dayAssets.map(\.localIdentifier))
        if let existing = recommendations[day], dayAssetIds.contains(existing.photoLocalIdentifier) {
            if thumbnails[existing.photoLocalIdentifier] == nil {
                switch await loadThumbnailIfAuthorized(
                    forLocalIdentifier: existing.photoLocalIdentifier,
                    targetPixelSize: Self.displayThumbnailPixelSize,
                    generation: generation
                ) {
                case .unauthorized, .stale:
                    return
                case .loaded(let data):
                    if let data {
                        thumbnails[existing.photoLocalIdentifier] = data
                    }
                }
            }
            guard !Task.isCancelled, generation == wipeGeneration else { return }
            updateCard(
                day: day,
                state: .recommended(existing, thumbnailData: thumbnails[existing.photoLocalIdentifier])
            )
            syncCalendarDayPhotoState(for: day)
            return
        }

        let entriesForDay = dayEntries ?? cachedEntries.filter { $0.eventDay == day }
        let library = photoLibrary
        let selection = await PhotoRecommendationEngine.selectRepresentative(
            for: day,
            assets: dayAssets,
            entries: entriesForDay,
            timeZone: timeZone,
            thumbnailLoader: { localIdentifier, targetPixelSize in
                try? await library.loadThumbnailData(
                    forLocalIdentifier: localIdentifier,
                    targetPixelSize: targetPixelSize
                )
            }
        )
        guard !Task.isCancelled, generation == wipeGeneration else { return }
        guard ensureAuthorizedAccess() else { return }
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
            try activeStore.savePhotoRecommendation(
                recommendation,
                expectedPrivacyWipeEpoch: expectedWipeEpoch
            )
        } catch TimelineStoreError.stalePrivacyWipeEpoch {
            return
        } catch {
            guard generation == wipeGeneration else { return }
            errorMessage = "未能保存照片推荐，请重试"
            return
        }
        guard !Task.isCancelled, generation == wipeGeneration else { return }
        recommendations[day] = recommendation
        switch await loadThumbnailIfAuthorized(
            forLocalIdentifier: recommendation.photoLocalIdentifier,
            targetPixelSize: Self.displayThumbnailPixelSize,
            generation: generation
        ) {
        case .unauthorized, .stale:
            return
        case .loaded(let displayData):
            if let displayData {
                thumbnails[recommendation.photoLocalIdentifier] = displayData
            }
        }
        guard !Task.isCancelled, generation == wipeGeneration else { return }
        errorMessage = nil
        updateCard(
            day: day,
            state: .recommended(recommendation, thumbnailData: thumbnails[recommendation.photoLocalIdentifier])
        )
        syncCalendarDayPhotoState(for: day)
    }

    /// Metadata and local thumbnails for the photos taken on `day`, sorted by capture time and id.
    /// Missing times/dimensions are surfaced as nil, never guessed.
    public func replacementCandidates(for day: EventCalendarDay) async -> [ReviewReplacementCandidate] {
        let generation = wipeGeneration
        guard ensureAuthorizedAccess(), didLoadAuthorized else { return [] }
        let timeZone = clock.currentTimeZone()
        let dayAssets = (cachedAssetsByDay[day] ?? [])
            .sorted { lhs, rhs in
                let lhsDate = lhs.creationDate ?? .distantFuture
                let rhsDate = rhs.creationDate ?? .distantFuture
                if lhsDate != rhsDate { return lhsDate < rhsDate }
                return lhs.localIdentifier < rhs.localIdentifier
            }
        let eventTimeZone = EventTimeZone(timeZone: timeZone, at: clock.now())
        var result: [ReviewReplacementCandidate] = []
        for asset in dayAssets {
            let data: Data?
            switch await loadThumbnailIfAuthorized(
                forLocalIdentifier: asset.localIdentifier,
                targetPixelSize: Self.replacementThumbnailPixelSize,
                generation: generation
            ) {
            case .unauthorized, .stale:
                return []
            case .loaded(let loaded):
                data = loaded
            }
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
        let generation = wipeGeneration
        guard ensureAuthorizedAccess(), didLoadAuthorized else { return false }
        guard !hiddenDays.contains(day), let activeStore = ensureStore() else { return false }
        let expectedWipeEpoch = currentWipeEpoch(from: activeStore)
        let dayAssets = cachedAssetsByDay[day] ?? []
        guard dayAssets.contains(where: { $0.localIdentifier == localIdentifier }) else {
            errorMessage = "找不到这张照片，请改用其他照片"
            return false
        }
        let previousIdentifier = recommendations[day]?.photoLocalIdentifier
        let recommendation = PhotoRecommendation(
            day: day,
            photoLocalIdentifier: localIdentifier,
            reason: .userReplaced,
            source: .userReplaced
        )
        do {
            try activeStore.savePhotoRecommendation(
                recommendation,
                expectedPrivacyWipeEpoch: expectedWipeEpoch
            )
        } catch TimelineStoreError.stalePrivacyWipeEpoch {
            return false
        } catch {
            errorMessage = "未能保存照片替换，请重试"
            return false
        }
        let data: Data?
        switch await loadThumbnailIfAuthorized(
            forLocalIdentifier: localIdentifier,
            targetPixelSize: Self.displayThumbnailPixelSize,
            generation: generation
        ) {
        case .unauthorized, .stale:
            return false
        case .loaded(let loaded):
            data = loaded
        }
        guard !Task.isCancelled, generation == wipeGeneration else { return false }
        recommendations[day] = recommendation
        if let previousIdentifier, previousIdentifier != localIdentifier {
            thumbnails[previousIdentifier] = nil
        }
        if let data {
            thumbnails[localIdentifier] = data
        }
        errorMessage = nil
        updateCard(day: day, state: .recommended(recommendation, thumbnailData: thumbnails[localIdentifier]))
        syncCalendarDayPhotoState(for: day)
        return true
    }

    @discardableResult
    public func hideDay(_ day: EventCalendarDay) -> Bool {
        guard ensureAuthorizedAccess() else { return false }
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
        removeDayFromCalendarPhotoIndex(day)
        errorMessage = nil
        updateCard(day: day, state: .textOnly(.hidden))
        return true
    }

    /// Read accessor for one local day's card; used by tests, benchmarks and single-day callers.
    public func card(for day: EventCalendarDay) -> PhotoReviewDayCard? {
        dayCards.first { $0.day == day }
    }

    // MARK: - PA-30 Photo Calendar Seam

    public var hasAnyVisiblePhotos: Bool {
        authorizationState.isAuthorized && !visiblePhotoCountsByDay.isEmpty
    }

    public func visiblePhotoCount(for day: EventCalendarDay) -> Int {
        guard authorizationState.isAuthorized else { return 0 }
        return visiblePhotoCountsByDay[day] ?? 0
    }

    public func hasVisiblePhoto(for day: EventCalendarDay) -> Bool {
        visiblePhotoCount(for: day) > 0
    }

    public func photoMarkedDays(in month: EventMonth) -> Set<EventCalendarDay> {
        guard authorizationState.isAuthorized else { return [] }
        return Set((visiblePhotoCountsByMonth[month] ?? [:]).keys)
    }

    public func calendarDayPhotoState(for day: EventCalendarDay) -> PhotoCalendarDayState {
        guard authorizationState.isAuthorized else { return .none }
        return calendarDayPhotoStates[day] ?? .none
    }

    @discardableResult
    public func loadCalendarPhotosIfNeeded() async -> Bool {
        let state = photoLibrary.authorizationState()
        guard state.isAuthorized else {
            downgradeToUnauthorized(state: state)
            return true
        }
        if didLoadAuthorized {
            authorizationState = state
            return true
        }
        return await loadReview()
    }

    public func loadCalendarDayPhotoIfNeeded(
        for day: EventCalendarDay,
        dayEntries: [TimelineEntry]? = nil
    ) async {
        guard ensureAuthorizedAccess() else { return }
        if !didLoadAuthorized {
            _ = await loadReview()
            guard didLoadAuthorized, ensureAuthorizedAccess() else { return }
        }
        guard hasVisiblePhoto(for: day) else {
            calendarDayPhotoStates[day] = nil
            return
        }
        await generateRecommendationIfNeeded(for: day, dayEntries: dayEntries)
        syncCalendarDayPhotoState(for: day)
    }

    private func rebuildCalendarPhotoIndex() {
        var countsByDay: [EventCalendarDay: Int] = [:]
        var countsByMonth: [EventMonth: [EventCalendarDay: Int]] = [:]
        var dayStates: [EventCalendarDay: PhotoCalendarDayState] = [:]
        for (day, assets) in cachedAssetsByDay where !assets.isEmpty && !hiddenDays.contains(day) {
            countsByDay[day] = assets.count
            countsByMonth[day.calendarMonth, default: [:]][day] = assets.count
            if let existing = recommendations[day],
               assets.contains(where: { $0.localIdentifier == existing.photoLocalIdentifier }) {
                dayStates[day] = .recommended(
                    existing,
                    thumbnailData: thumbnails[existing.photoLocalIdentifier],
                    photoCount: assets.count
                )
            } else {
                dayStates[day] = .loading(photoCount: assets.count)
            }
        }
        visiblePhotoCountsByDay = countsByDay
        visiblePhotoCountsByMonth = countsByMonth
        calendarDayPhotoStates = dayStates
    }

    private func removeDayFromCalendarPhotoIndex(_ day: EventCalendarDay) {
        visiblePhotoCountsByDay[day] = nil
        let month = day.calendarMonth
        if var monthCounts = visiblePhotoCountsByMonth[month] {
            monthCounts[day] = nil
            visiblePhotoCountsByMonth[month] = monthCounts.isEmpty ? nil : monthCounts
        }
        calendarDayPhotoStates[day] = nil
    }

    private func syncCalendarDayPhotoState(for day: EventCalendarDay) {
        guard authorizationState.isAuthorized else {
            calendarDayPhotoStates[day] = nil
            return
        }
        let count = visiblePhotoCountsByDay[day] ?? 0
        guard count > 0, !hiddenDays.contains(day) else {
            calendarDayPhotoStates[day] = nil
            return
        }
        if let existing = recommendations[day] {
            calendarDayPhotoStates[day] = .recommended(
                existing,
                thumbnailData: thumbnails[existing.photoLocalIdentifier],
                photoCount: count
            )
        } else {
            calendarDayPhotoStates[day] = .loading(photoCount: count)
        }
    }

    static let displayThumbnailPixelSize = 512
    static let replacementThumbnailPixelSize = 256

    /// Checks the authorization state without touching photo contents; downgrades and clears
    /// in-memory state when access was revoked.
    @discardableResult
    private func ensureAuthorizedAccess() -> Bool {
        let state = photoLibrary.authorizationState()
        if state.isAuthorized {
            authorizationState = state
            return true
        }
        downgradeToUnauthorized(state: state)
        return false
    }

    private func downgradeToUnauthorized(
        state: PhotoAuthorizationState,
        entries: [TimelineEntry]? = nil
    ) {
        let resolvedEntries: [TimelineEntry]
        if let entries {
            resolvedEntries = entries
        } else if let activeStore = ensureStore(), let fetched = try? activeStore.fetchEntries() {
            resolvedEntries = fetched
        } else {
            resolvedEntries = cachedEntries
        }
        cachedEntries = resolvedEntries
        applyUnauthorized(using: resolvedEntries, state: state)
    }

    /// Downgrades to text cards immediately: clears in-memory thumbnails/assets/recommendations
    /// and deletes cached photo identifiers and reasons from the local archive once per
    /// unauthorized episode. Never reads photos.
    private func applyUnauthorized(using entries: [TimelineEntry], state: PhotoAuthorizationState) {
        authorizationState = state
        cachedEntries = entries
        let needsStoreClear = !hasClearedUnauthorizedCache
            || didLoadAuthorized
            || !recommendations.isEmpty
            || !cachedAssetsByDay.isEmpty
            || !thumbnails.isEmpty
            || !hiddenDays.isEmpty
            || !visiblePhotoCountsByDay.isEmpty
            || !calendarDayPhotoStates.isEmpty
        cachedAssetsByDay = [:]
        recommendations = [:]
        hiddenDays = []
        thumbnails = [:]
        visiblePhotoCountsByDay = [:]
        visiblePhotoCountsByMonth = [:]
        calendarDayPhotoStates = [:]
        didLoadAuthorized = false
        if let activeStore = ensureStore() {
            if needsStoreClear {
                do {
                    try activeStore.clearPhotoRecommendationCache()
                    hasClearedUnauthorizedCache = true
                    errorMessage = nil
                } catch {
                    errorMessage = "未能清除相册推荐缓存，请重试"
                }
            }
        }
        let entriesByDay = Self.groupEntriesByDay(entries)
        dayCards = Self.makeDayCards(
            entriesByDay: entriesByDay,
            allDays: Set(entriesByDay.keys),
            fallbackDay: today,
            stateForDay: { _ in .textOnly(.unauthorized(state)) }
        )
    }

    private func buildAuthorizedCards(
        entries: [TimelineEntry],
        assetsByDay: [EventCalendarDay: [PhotoAssetCandidate]]
    ) {
        let entriesByDay = Self.groupEntriesByDay(entries)
        let photoDays = Set(assetsByDay.keys)
        let allDays = photoDays.union(entriesByDay.keys)
        dayCards = Self.makeDayCards(
            entriesByDay: entriesByDay,
            allDays: allDays,
            fallbackDay: today,
            stateForDay: { day in
                if hiddenDays.contains(day) {
                    return .textOnly(.hidden)
                }
                if !photoDays.contains(day) {
                    return .textOnly(.noPhotos)
                }
                if let existing = recommendations[day],
                   assetsByDay[day]?.contains(where: { $0.localIdentifier == existing.photoLocalIdentifier }) == true {
                    return .recommended(existing, thumbnailData: thumbnails[existing.photoLocalIdentifier])
                }
                return .loading
            }
        )
    }

    private static func groupAssetsByDay(
        _ assets: [PhotoAssetCandidate],
        timeZone: TimeZone
    ) -> [EventCalendarDay: [PhotoAssetCandidate]] {
        var result: [EventCalendarDay: [PhotoAssetCandidate]] = [:]
        for asset in assets {
            guard let creationDate = asset.creationDate else { continue }
            let day = EventCalendarDay(date: creationDate, timeZone: timeZone)
            result[day, default: []].append(asset)
        }
        return result
    }

    private static func groupEntriesByDay(
        _ entries: [TimelineEntry]
    ) -> [EventCalendarDay: [ReviewDayTextEntry]] {
        var result: [EventCalendarDay: [ReviewDayTextEntry]] = [:]
        for entry in entries {
            guard let day = entry.eventDay else { continue }
            result[day, default: []].append(textEntry(from: entry))
        }
        return result
    }

    private static func makeDayCards(
        entriesByDay: [EventCalendarDay: [ReviewDayTextEntry]],
        allDays: Set<EventCalendarDay>,
        fallbackDay: EventCalendarDay,
        stateForDay: (EventCalendarDay) -> ReviewDayPhotoState
    ) -> [PhotoReviewDayCard] {
        var days = allDays
        if days.isEmpty {
            days.insert(fallbackDay)
        }
        return days.sorted(by: >).map { day in
            PhotoReviewDayCard(
                day: day,
                entries: entriesByDay[day] ?? [],
                photoState: stateForDay(day)
            )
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

    /// Loads a thumbnail through the library boundary and re-checks authorization and wipe generation
    /// afterwards so a revocation or privacy wipe during loading clears cached state instead of
    /// keeping photo data in memory.
    private func loadThumbnailIfAuthorized(
        forLocalIdentifier localIdentifier: String,
        targetPixelSize: Int,
        generation: Int
    ) async -> ThumbnailLoadOutcome {
        let data = try? await photoLibrary.loadThumbnailData(
            forLocalIdentifier: localIdentifier,
            targetPixelSize: targetPixelSize
        )
        guard !Task.isCancelled, generation == wipeGeneration else { return .stale }
        guard ensureAuthorizedAccess() else { return .unauthorized }
        return .loaded(data)
    }

    private func currentWipeEpoch(from activeStore: any PhotoReviewStore) -> Int64? {
        guard let privacyStore = activeStore as? any PrivacyControlStore else { return nil }
        return try? privacyStore.fetchPrivacyWipeEpoch()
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
