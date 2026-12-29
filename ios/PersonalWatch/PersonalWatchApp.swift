import SwiftUI
import Foundation

#if DEBUG
private struct WatchFixedLaunchClock: TimelineClock {
    let date: Date
    let timeZone: TimeZone

    func now() -> Date { date }
    func currentTimeZone() -> TimeZone { timeZone }
}

private final class WatchOfflineDemoTransport: WatchCoffeeOutboundTransport, @unchecked Sendable {
    var isConnected: Bool { false }
    var activePairedDeviceEpochId: String?
    var onAckReceived: (@Sendable (WatchCoffeeAck) -> Void)?
    var onConnectionStateChanged: (@Sendable (Bool, String?) -> Void)?

    init(epochId: String?) {
        self.activePairedDeviceEpochId = epochId
    }

    func activate() {}

    @discardableResult
    func sendOperation(_ payload: WatchCoffeeTransferPayload) -> Bool {
        false
    }
}
#endif

@main
struct PersonalWatchApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var viewModel: WatchCoffeeViewModel

    init() {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        let outboxURL = Self.resolveOutboxURL(arguments: args)
        if args.contains("--watch-reset-outbox") {
            try? FileManager.default.removeItem(at: outboxURL)
        }
        let clock = Self.resolveClock(arguments: args)
        let customEpoch = Self.stringValue(after: "--watch-pairing-epoch", in: args)
        let forceOffline = args.contains("--watch-demo-offline")
        let transport: any WatchCoffeeOutboundTransport = forceOffline
            ? WatchOfflineDemoTransport(epochId: customEpoch ?? "wc-paired-watch-session")
            : WCSessionWatchCoffeeTransport(epochIdProvider: {
                customEpoch ?? WCSessionWatchCoffeeTransport.defaultPairingEpochId()
            })
        let store = (try? WatchCoffeeOutboxStore(storageURL: outboxURL, clock: clock))
            ?? (try! WatchCoffeeOutboxStore(
                storageURL: FileManager.default.temporaryDirectory.appendingPathComponent("watch-fallback.json"),
                clock: clock
            ))
        let vm = WatchCoffeeViewModel(
            store: store,
            transport: transport,
            initialPairingEpochId: customEpoch ?? "wc-paired-watch-session",
            initiallyConnected: !forceOffline && transport.isConnected
        )
        if args.contains("--watch-demo-auto-tap") {
            _ = vm.tapRecordCoffee()
        }
        if args.contains("--watch-demo-pause") {
            _ = vm.setDeliveryPaused(true)
        }
        if args.contains("--watch-demo-unpair") {
            vm.updateConnectionState(connected: false, pairedDeviceEpochId: nil)
        }
        _viewModel = State(initialValue: vm)
        #else
        let outboxURL = (try? WatchCoffeeOutboxStore.defaultStorageURL())
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("watch-coffee-outbox.json")
        let store = try! WatchCoffeeOutboxStore(storageURL: outboxURL, clock: SystemTimelineClock())
        let transport = WCSessionWatchCoffeeTransport()
        let vm = WatchCoffeeViewModel(
            store: store,
            transport: transport,
            initialPairingEpochId: WCSessionWatchCoffeeTransport.defaultPairingEpochId(),
            initiallyConnected: transport.isConnected
        )
        _viewModel = State(initialValue: vm)
        #endif
    }

    var body: some Scene {
        WindowGroup {
            WatchCoffeeQuickView(viewModel: viewModel)
                .onChange(of: scenePhase) { _, newPhase in
                    guard newPhase == .active else { return }
                    _ = viewModel.reloadFromDisk()
                    _ = viewModel.flushPendingDeliveries()
                }
        }
    }

    #if DEBUG
    private static func resolveOutboxURL(arguments: [String]) -> URL {
        if let customPath = stringValue(after: "--watch-outbox-path", in: arguments), !customPath.isEmpty {
            return URL(fileURLWithPath: customPath)
        }
        return (try? WatchCoffeeOutboxStore.defaultStorageURL())
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("watch-coffee-outbox.json")
    }

    private static func resolveClock(arguments: [String]) -> any TimelineClock {
        guard let iso = stringValue(after: "--watch-fixed-clock", in: arguments),
              let date = ISO8601DateFormatter().date(from: iso) else {
            return SystemTimelineClock()
        }
        let tzId = stringValue(after: "--watch-fixed-tz", in: arguments) ?? TimeZone.current.identifier
        let tz = TimeZone(identifier: tzId) ?? TimeZone.current
        return WatchFixedLaunchClock(date: date, timeZone: tz)
    }

    private static func stringValue(after flag: String, in args: [String]) -> String? {
        guard let idx = args.firstIndex(of: flag), idx + 1 < args.count else { return nil }
        return args[idx + 1]
    }
    #endif
}
