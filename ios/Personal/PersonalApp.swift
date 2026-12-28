import SwiftUI
import PersonalCore

#if DEBUG
private struct FixedLaunchClock: TimelineClock {
    let date: Date
    let timeZone: TimeZone

    func now() -> Date { date }
    func currentTimeZone() -> TimeZone { timeZone }
}
#endif

@main
struct PersonalApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var viewModel: TimelineViewModel
    @State private var spacesViewModel: SpacesViewModel
    @State private var savedLinksViewModel: SavedLinksViewModel
    @State private var photoReviewViewModel: PhotoReviewViewModel
    @State private var stageReviewViewModel: StageReviewViewModel
    @State private var quickCoffeeViewModel: QuickCoffeeViewModel
    @State private var noteParseViewModel: NoteParseViewModel
    @State private var matterViewModel: MatterViewModel
    @State private var spendViewModel: SpendViewModel
    @State private var screenshotViewModel: ScreenshotViewModel
    @State private var placesViewModel: PlacesViewModel
    @State private var privacyViewModel: PrivacyViewModel
    #if DEBUG
    private let screenshotFixtureProvider: DebugScreenshotFixtureProvider?
    private let privacyDebugExportDirectory: URL?
    #endif

    init() {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        let storeURLResult = Self.resolveStoreURL(arguments: args)

        if args.contains("--personal-reset-store"), case .success(let storeURL) = storeURLResult {
            let fm = FileManager.default
            for suffix in ["", "-wal", "-shm"] {
                let target = storeURL.path + suffix
                if fm.fileExists(atPath: target) {
                    try? fm.removeItem(atPath: target)
                }
            }
        }

        let failCount = Self.intValue(after: "--personal-fail-next-write", in: args) ?? 0
        let faultInjector = WriteFaultInjector(remainingFailures: failCount)
        let clock = Self.resolveClock(arguments: args)
        let shareQueue = Self.resolveShareQueue(arguments: args)
        let photoLibrary: any PhotoLibraryProviding = Self.resolvePhotoLibrary(arguments: args)
        let parseChannel: any NoteParseChannel = Self.resolveNoteParseChannel(arguments: args)
        let parseTimeout: Duration = Self.resolveNoteParseTimeout(arguments: args)
        #else
        let storeURLResult = Self.resolvePrimaryStoreURL()
        let faultInjector = WriteFaultInjector()
        let clock: any TimelineClock = SystemTimelineClock()
        let shareQueue = ShareHandoffQueue.defaultQueue()
        let photoLibrary: any PhotoLibraryProviding = PhotoKitPhotoLibrary()
        let parseChannel: any NoteParseChannel = UnavailableNoteParseChannel()
        let parseTimeout: Duration = .seconds(NoteParseProtocol.defaultTimeoutSeconds)
        #endif

        let makeStore: @Sendable () throws -> SQLiteTimelineStore = {
            let storeURL = try storeURLResult.get()
            return try SQLiteTimelineStore(
                storageURL: storeURL,
                clock: clock,
                faultInjector: faultInjector
            )
        }
        #if DEBUG
        if let packagePath = Self.stringValue(after: "--personal-import-package", in: args),
           !packagePath.isEmpty,
           let data = try? Data(contentsOf: URL(fileURLWithPath: packagePath)),
           let pkg = try? SpacePackageValidator.parse(data),
           let store = try? makeStore() {
            _ = try? store.applyPackage(pkg)
        }
        #endif
        let vm = TimelineViewModel(storeFactory: makeStore, clock: clock)
        vm.loadEntries()

        let spacesVM = SpacesViewModel(storeFactory: makeStore, clock: clock)
        spacesVM.loadSources()

        let savedLinksVM = SavedLinksViewModel(
            storeFactory: makeStore,
            queue: shareQueue
        )
        // Imports any handoffs the share extension saved while the app was not running.
        savedLinksVM.loadLinks()

        let photoReviewVM = PhotoReviewViewModel(
            storeFactory: makeStore,
            photoLibrary: photoLibrary,
            clock: clock
        )
        // Lightweight launch check: clears cached photo identifiers/reasons if access was revoked
        // while the app was closed; authorized launches do not read the photo library here.
        photoReviewVM.recheckAuthorization()

        let stageReviewVM = StageReviewViewModel(
            storeFactory: makeStore,
            clock: clock
        )
        stageReviewVM.reload()

        let quickCoffeeVM = QuickCoffeeViewModel(
            storeFactory: makeStore,
            clock: clock
        )
        quickCoffeeVM.loadLogs()

        let noteParseVM = NoteParseViewModel(
            timelineViewModel: vm,
            storeFactory: makeStore,
            channel: parseChannel,
            clock: clock,
            timeoutDuration: parseTimeout
        )

        let matterVM = MatterViewModel(
            storeFactory: makeStore,
            clock: clock
        )
        matterVM.loadMatters()

        let spendVM = SpendViewModel(storeFactory: makeStore)
        spendVM.reload()

        let screenshotVM = ScreenshotViewModel(
            timelineViewModel: vm,
            storeFactory: makeStore
        )
        screenshotVM.loadExtractions()

        let placesVM = PlacesViewModel(
            storeFactory: makeStore,
            clock: clock
        )
        placesVM.loadPlaces()

        let privacyVM = PrivacyViewModel(
            storeFactory: makeStore,
            shareQueue: shareQueue,
            clock: clock,
            onDidConfirmDeletion: { scope in
                switch scope {
                case .importedSourcesAndCaches:
                    noteParseVM.clearAllInMemoryState()
                    _ = spacesVM.loadSources()
                    photoReviewVM.resetAfterPrivacyWipe()
                    _ = spendVM.reload()
                case .ownPersonalData:
                    noteParseVM.clearAllInMemoryState()
                    _ = vm.loadEntries()
                    spacesVM.performSearch()
                    _ = savedLinksVM.loadLinks()
                    photoReviewVM.resetAfterPrivacyWipe()
                    stageReviewVM.resetAfterPrivacyWipe()
                    _ = quickCoffeeVM.loadLogs()
                    _ = matterVM.loadMatters()
                    _ = spendVM.reload()
                    screenshotVM.resetSession()
                    _ = screenshotVM.loadExtractions()
                    _ = placesVM.loadPlaces()
                case .allLocalData:
                    noteParseVM.clearAllInMemoryState()
                    _ = vm.loadEntries()
                    _ = spacesVM.loadSources()
                    _ = savedLinksVM.loadLinks()
                    photoReviewVM.resetAfterPrivacyWipe()
                    stageReviewVM.resetAfterPrivacyWipe()
                    _ = quickCoffeeVM.loadLogs()
                    _ = matterVM.loadMatters()
                    _ = spendVM.reload()
                    screenshotVM.resetSession()
                    _ = screenshotVM.loadExtractions()
                    _ = placesVM.loadPlaces()
                }
            }
        )
        privacyVM.loadInventory()

        _viewModel = State(initialValue: vm)
        _spacesViewModel = State(initialValue: spacesVM)
        _savedLinksViewModel = State(initialValue: savedLinksVM)
        _photoReviewViewModel = State(initialValue: photoReviewVM)
        _stageReviewViewModel = State(initialValue: stageReviewVM)
        _quickCoffeeViewModel = State(initialValue: quickCoffeeVM)
        _noteParseViewModel = State(initialValue: noteParseVM)
        _matterViewModel = State(initialValue: matterVM)
        _spendViewModel = State(initialValue: spendVM)
        _screenshotViewModel = State(initialValue: screenshotVM)
        _placesViewModel = State(initialValue: placesVM)
        _privacyViewModel = State(initialValue: privacyVM)
        #if DEBUG
        self.screenshotFixtureProvider = Self.resolveScreenshotFixtureProvider(arguments: args)
        self.privacyDebugExportDirectory = Self.resolvePrivacyDebugExportDirectory(arguments: args)
        #endif
    }

    var body: some Scene {
        WindowGroup {
            rootTimelineView
                .tint(.indigo)
            .onChange(of: scenePhase) { _, newPhase in
                guard newPhase == .active else { return }
                // Imports shares saved while the app was in the background.
                savedLinksViewModel.importPendingShares()
                // Lightweight photo authorization recheck: revoking downgrades to text cards and
                // clears cache; a full review load happens only while the review page is open.
                photoReviewViewModel.recheckAuthorization()
                stageReviewViewModel.reload()
                // Republish the quick coffee card's local day on foreground.
                quickCoffeeViewModel.refreshToday()
                // Re-evaluate due/actionable local matters against the current clock on foreground.
                matterViewModel.loadMatters()
                // Refresh read-only spend reconciliation view on foreground.
                spendViewModel.reload()
                // Refresh persisted local screenshot extractions on foreground.
                screenshotViewModel.loadExtractions()
                // Refresh persisted local places & visit statistics on foreground.
                placesViewModel.loadPlaces()
                // Refresh live privacy ownership counts on foreground.
                privacyViewModel.loadInventory()
            }
            .task(id: scenePhase) {
                guard scenePhase == .active else { return }
                quickCoffeeViewModel.refreshToday()
                // While active, refresh the quick coffee card's local day at each local midnight so
                // the today count/undo roll over in-session without relaunching.
                await quickCoffeeViewModel.runMidnightRefreshLoop()
            }
        }
    }

    @ViewBuilder
    private var rootTimelineView: some View {
        #if DEBUG
        TimelineScreen(
            viewModel: viewModel,
            spacesViewModel: spacesViewModel,
            savedLinksViewModel: savedLinksViewModel,
            photoReviewViewModel: photoReviewViewModel,
            stageReviewViewModel: stageReviewViewModel,
            quickCoffeeViewModel: quickCoffeeViewModel,
            noteParseViewModel: noteParseViewModel,
            matterViewModel: matterViewModel,
            spendViewModel: spendViewModel,
            screenshotViewModel: screenshotViewModel,
            placesViewModel: placesViewModel,
            privacyViewModel: privacyViewModel,
            screenshotFixtureProvider: screenshotFixtureProvider,
            privacyDebugExportDirectory: privacyDebugExportDirectory
        )
        #else
        TimelineScreen(
            viewModel: viewModel,
            spacesViewModel: spacesViewModel,
            savedLinksViewModel: savedLinksViewModel,
            photoReviewViewModel: photoReviewViewModel,
            stageReviewViewModel: stageReviewViewModel,
            quickCoffeeViewModel: quickCoffeeViewModel,
            noteParseViewModel: noteParseViewModel,
            matterViewModel: matterViewModel,
            spendViewModel: spendViewModel,
            screenshotViewModel: screenshotViewModel,
            placesViewModel: placesViewModel,
            privacyViewModel: privacyViewModel
        )
        #endif
    }

    private static func resolvePrimaryStoreURL() -> Result<URL, Error> {
        guard let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first else {
            return .failure(TimelineStoreError.storageUnavailable("Application Support directory unavailable"))
        }
        let url = appSupport
            .appendingPathComponent("Personal", isDirectory: true)
            .appendingPathComponent("personal.sqlite")
        return .success(url)
    }

    #if DEBUG
    private static func resolveStoreURL(arguments: [String]) -> Result<URL, Error> {
        if let customPath = stringValue(after: "--personal-store-path", in: arguments), !customPath.isEmpty {
            return .success(URL(fileURLWithPath: customPath))
        }
        return resolvePrimaryStoreURL()
    }

    private static func resolveShareQueue(arguments: [String]) -> ShareHandoffQueue? {
        if let customPath = stringValue(after: "--personal-share-queue-path", in: arguments), !customPath.isEmpty {
            return ShareHandoffQueue(baseDirectory: URL(fileURLWithPath: customPath, isDirectory: true))
        }
        return ShareHandoffQueue.defaultQueue()
    }

    private static func resolvePhotoLibrary(arguments: [String]) -> any PhotoLibraryProviding {
        if let fixtureDir = stringValue(after: "--personal-photo-fixture-dir", in: arguments), !fixtureDir.isEmpty {
            return DebugPhotoFixtureLibrary(directory: URL(fileURLWithPath: fixtureDir, isDirectory: true))
        }
        return PhotoKitPhotoLibrary()
    }

    private static func resolveScreenshotFixtureProvider(arguments: [String]) -> DebugScreenshotFixtureProvider? {
        guard let fixtureDir = stringValue(after: "--personal-screenshot-fixture-dir", in: arguments),
              !fixtureDir.isEmpty else {
            return nil
        }
        return DebugScreenshotFixtureProvider(directory: URL(fileURLWithPath: fixtureDir, isDirectory: true))
    }

    private static func resolvePrivacyDebugExportDirectory(arguments: [String]) -> URL? {
        guard let exportDir = stringValue(after: "--personal-privacy-export-dir", in: arguments),
              !exportDir.isEmpty else {
            return nil
        }
        return URL(fileURLWithPath: exportDir, isDirectory: true)
    }

    private static func resolveNoteParseChannel(arguments: [String]) -> any NoteParseChannel {
        if let modeRaw = stringValue(after: "--personal-parse-mode", in: arguments),
           let mode = DebugNoteParseMode(rawValue: modeRaw) {
            return DebugNoteParseChannel(mode: mode)
        }
        return UnavailableNoteParseChannel()
    }

    private static func resolveNoteParseTimeout(arguments: [String]) -> Duration {
        if let ms = intValue(after: "--personal-parse-timeout-ms", in: arguments), ms > 0 {
            return .milliseconds(ms)
        }
        return .seconds(NoteParseProtocol.defaultTimeoutSeconds)
    }

    private static func resolveClock(arguments: [String]) -> any TimelineClock {
        guard let iso = stringValue(after: "--personal-fixed-clock", in: arguments),
              let date = ISO8601DateFormatter().date(from: iso) else {
            return SystemTimelineClock()
        }
        let tzId = stringValue(after: "--personal-fixed-tz", in: arguments) ?? TimeZone.current.identifier
        let tz = TimeZone(identifier: tzId) ?? TimeZone.current
        return FixedLaunchClock(date: date, timeZone: tz)
    }

    private static func stringValue(after flag: String, in args: [String]) -> String? {
        guard let idx = args.firstIndex(of: flag), idx + 1 < args.count else { return nil }
        return args[idx + 1]
    }

    private static func intValue(after flag: String, in args: [String]) -> Int? {
        guard let raw = stringValue(after: flag, in: args) else { return nil }
        return Int(raw)
    }
    #endif
}
