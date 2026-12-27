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
    @State private var viewModel: TimelineViewModel
    @State private var spacesViewModel: SpacesViewModel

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
        #else
        let storeURLResult = Self.resolvePrimaryStoreURL()
        let faultInjector = WriteFaultInjector()
        let clock: any TimelineClock = SystemTimelineClock()
        #endif

        let vm = TimelineViewModel {
            let storeURL = try storeURLResult.get()
            return try SQLiteTimelineStore(
                storageURL: storeURL,
                clock: clock,
                faultInjector: faultInjector
            )
        }
        vm.loadEntries()

        let spacesVM = SpacesViewModel(storeFactory: {
            let storeURL = try storeURLResult.get()
            return try SQLiteTimelineStore(
                storageURL: storeURL,
                clock: clock,
                faultInjector: faultInjector
            )
        }, clock: clock)
        spacesVM.loadSources()

        _viewModel = State(initialValue: vm)
        _spacesViewModel = State(initialValue: spacesVM)
    }

    var body: some Scene {
        WindowGroup {
            TimelineScreen(viewModel: viewModel, spacesViewModel: spacesViewModel)
                .tint(.indigo)
        }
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
