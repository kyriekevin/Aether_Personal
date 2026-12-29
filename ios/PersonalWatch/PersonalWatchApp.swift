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

private struct WatchCoffeeStartupErrorView: View {
    let message: String

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "cup.and.saucer.fill")
                        .foregroundStyle(.indigo)
                        .accessibilityHidden(true)
                    Text("咖啡捷径")
                        .font(.headline)
                }
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("watch.coffee.error")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("watch.coffee.screen")
    }
}

@main
struct PersonalWatchApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var viewModel: WatchCoffeeViewModel?
    private let startupErrorMessage: String?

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
        let transport: any WatchCoffeeOutboundTransport
        if forceOffline {
            transport = WatchOfflineDemoTransport(epochId: customEpoch)
        } else {
            let provider: (@Sendable () -> String?)? = customEpoch.map { epoch in
                { @Sendable in epoch }
            }
            transport = WCSessionWatchCoffeeTransport(epochIdProvider: provider)
        }

        switch Self.makeStore(primaryURL: outboxURL, clock: clock) {
        case .success(let store):
            let vm = WatchCoffeeViewModel(
                store: store,
                transport: transport,
                initialPairingEpochId: customEpoch,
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
            startupErrorMessage = nil
        case .failure(let error):
            _viewModel = State(initialValue: nil)
            startupErrorMessage = Self.displayStartupError(error)
        }
        #else
        let primaryURL = (try? WatchCoffeeOutboxStore.defaultStorageURL())
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("watch-coffee-outbox.json")
        switch Self.makeStore(primaryURL: primaryURL, clock: SystemTimelineClock()) {
        case .success(let store):
            let transport = WCSessionWatchCoffeeTransport()
            let vm = WatchCoffeeViewModel(
                store: store,
                transport: transport,
                initialPairingEpochId: nil,
                initiallyConnected: transport.isConnected
            )
            _viewModel = State(initialValue: vm)
            startupErrorMessage = nil
        case .failure(let error):
            _viewModel = State(initialValue: nil)
            startupErrorMessage = Self.displayStartupError(error)
        }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            if let viewModel {
                WatchCoffeeQuickView(viewModel: viewModel)
                    .onChange(of: scenePhase) { _, newPhase in
                        guard newPhase == .active else { return }
                        viewModel.handleSceneBecameActive()
                    }
            } else {
                WatchCoffeeStartupErrorView(
                    message: startupErrorMessage ?? "手表本地存储初始化失败，请稍后重试"
                )
            }
        }
    }

    private static func makeStore(
        primaryURL: URL,
        clock: any TimelineClock
    ) -> Result<WatchCoffeeOutboxStore, Error> {
        do {
            return .success(try WatchCoffeeOutboxStore(storageURL: primaryURL, clock: clock))
        } catch {
            let fallbackURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("PersonalWatchFallback", isDirectory: true)
                .appendingPathComponent("watch-coffee-outbox.json")
            do {
                return .success(try WatchCoffeeOutboxStore(storageURL: fallbackURL, clock: clock))
            } catch let fallbackError {
                return .failure(fallbackError)
            }
        }
    }

    private static func displayStartupError(_ error: Error) -> String {
        switch error {
        case WatchCoffeeError.storageUnavailable(let msg):
            return msg
        case WatchCoffeeError.diskWriteFailed(let msg):
            return msg
        default:
            return "手表本地存储初始化失败，请稍后重试"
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
