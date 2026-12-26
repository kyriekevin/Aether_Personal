import SwiftUI
import PersonalCore

private struct FixedLaunchClock: TimelineClock {
    let date: Date
    let timeZone: TimeZone

    func now() -> Date { date }
    func currentTimeZone() -> TimeZone { timeZone }
}

@main
struct PersonalApp: App {
    @State private var viewModel: TimelineViewModel

    init() {
        let args = ProcessInfo.processInfo.arguments
        let storeURL = Self.resolveStoreURL(arguments: args)

        if args.contains("--personal-reset-store") {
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

        do {
            let store = try SQLiteTimelineStore(
                storageURL: storeURL,
                clock: clock,
                faultInjector: faultInjector
            )
            let vm = TimelineViewModel(store: store)
            vm.loadEntries()
            _viewModel = State(initialValue: vm)
        } catch {
            // Fallback to isolated temporary directory if primary container is unavailable
            let fallbackURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("personal-fallback.sqlite")
            let fallbackStore = try! SQLiteTimelineStore(
                storageURL: fallbackURL,
                clock: clock,
                faultInjector: faultInjector
            )
            let vm = TimelineViewModel(store: fallbackStore)
            vm.loadEntries()
            _viewModel = State(initialValue: vm)
        }
    }

    var body: some Scene {
        WindowGroup {
            TimelineScreen(viewModel: viewModel)
                .tint(.indigo)
        }
    }

    private static func resolveStoreURL(arguments: [String]) -> URL {
        if let customPath = stringValue(after: "--personal-store-path", in: arguments), !customPath.isEmpty {
            return URL(fileURLWithPath: customPath)
        }
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return appSupport
            .appendingPathComponent("Personal", isDirectory: true)
            .appendingPathComponent("personal.sqlite")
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
}
