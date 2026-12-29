import Foundation
#if canImport(WatchConnectivity)
import WatchConnectivity
#endif

/// Outbound transport seam on Watch side (implemented by `WCSessionWatchCoffeeTransport` for real
/// paired WatchConnectivity, and by deterministic fault-injecting transports in unit/UI tests).
public protocol WatchCoffeeOutboundTransport: AnyObject, Sendable {
    var isConnected: Bool { get }
    var activePairedDeviceEpochId: String? { get }
    var onAckReceived: (@Sendable (WatchCoffeeAck) -> Void)? { get set }
    var onConnectionStateChanged: (@Sendable (Bool, String?) -> Void)? { get set }
    /// Called when live reachability changes while the companion pairing context is still pending
    /// (preserves persisted pairing epoch instead of triggering an unpair).
    var onReachabilityChanged: (@Sendable (Bool) -> Void)? { get set }

    func activate()
    /// Sends one coffee operation payload to the paired iPhone. Returns true iff the transport
    /// accepted the payload for delivery (does NOT mean iPhone has confirmed receipt yet!).
    @discardableResult
    func sendOperation(_ payload: WatchCoffeeTransferPayload) -> Bool
    /// Cancels all outstanding OS queued operation transfers (called on pause / unpair / epoch change).
    func cancelOutstandingTransfers()
    /// Cancels any outstanding OS queued transfer for an acknowledged operation ID.
    func cancelOutstandingTransfer(for operationId: UUID)
    /// Marks outbound queued fallback transfers suspended while user pause rollback is active.
    func setOutboundTransfersSuspended(_ suspended: Bool)
}

public extension WatchCoffeeOutboundTransport {
    var onReachabilityChanged: (@Sendable (Bool) -> Void)? {
        get { nil }
        set {}
    }
    func cancelOutstandingTransfers() {}
    func cancelOutstandingTransfer(for operationId: UUID) {}
    func setOutboundTransfersSuspended(_ suspended: Bool) {}
}

/// Phone-side transport seam for receiving Watch payloads and returning durable acks.
public protocol PhoneCoffeeInboundTransport: AnyObject, Sendable {
    var isWatchConnected: Bool { get }
    var onOperationReceived: (@Sendable (WatchCoffeeTransferPayload) -> WatchCoffeeAck?)? { get set }
    var onWatchConnectionStateChanged: (@Sendable (Bool) -> Void)? { get set }

    func activate()
    func sendAck(_ ack: WatchCoffeeAck)
}

#if canImport(WatchConnectivity)
/// Real `WatchConnectivity` (`WCSession.default`) adapter used by `PersonalWatch` (watchOS) and
/// `Personal` (iOS). Uses ONLY local paired WatchConnectivity — ZERO cellular networking or speech APIs.
public final class WCSessionWatchCoffeeTransport: NSObject, WatchCoffeeOutboundTransport, PhoneCoffeeInboundTransport, WCSessionDelegate, @unchecked Sendable {
    public static let phonePairingEpochDefaultsKey = "local.personal.watch.pairingEpochId"

    private let lock = NSLock()
    private let epochIdOverrideProvider: (@Sendable () -> String?)?
    private var _isConnected: Bool = false
    private var _activeEpochId: String?
    private var _isOutboundSuspended: Bool = false
    private var _onAckReceived: (@Sendable (WatchCoffeeAck) -> Void)?
    private var _onOperationReceived: (@Sendable (WatchCoffeeTransferPayload) -> WatchCoffeeAck?)?
    private var _onWatchConnectionStateChanged: (@Sendable (Bool, String?) -> Void)?
    private var _onWatchReachabilityChanged: (@Sendable (Bool) -> Void)?
    private var _onPhoneConnectionStateChanged: (@Sendable (Bool) -> Void)?

    public init(epochIdProvider: (@Sendable () -> String?)? = nil) {
        self.epochIdOverrideProvider = epochIdProvider
        super.init()
    }

    /// Generates and persists a unique per-iPhone UUID pairing epoch in `UserDefaults`.
    /// Every iPhone installation owns its own persistent epoch so re-pairing a Watch to a
    /// different phone produces a different UUID and blocks replay of old records.
    public static func persistentPhonePairingEpochId(defaults: UserDefaults = .standard) -> String {
        if let existing = defaults.string(forKey: phonePairingEpochDefaultsKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !existing.isEmpty {
            return existing
        }
        let generated = UUID().uuidString.lowercased()
        defaults.set(generated, forKey: phonePairingEpochDefaultsKey)
        return generated
    }

    /// Returns the Watch's currently known pairing epoch from `WCSession.receivedApplicationContext`,
    /// or `nil` if unsupported / companion not installed / handshake not yet received.
    public static func watchReceivedPairingEpochId() -> String? {
        guard WCSession.isSupported() else { return nil }
        #if os(watchOS)
        let session = WCSession.default
        guard session.activationState == .activated, session.isCompanionAppInstalled else {
            return nil
        }
        let raw = session.receivedApplicationContext[WatchCoffeeWireKey.pairingEpochId] as? String
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (trimmed?.isEmpty == false) ? trimmed : nil
        #else
        return nil
        #endif
    }

    public var isConnected: Bool {
        lock.withLock { _isConnected }
    }

    public var isWatchConnected: Bool {
        lock.withLock { _isConnected }
    }

    public var activePairedDeviceEpochId: String? {
        lock.withLock { _activeEpochId }
    }

    public var onAckReceived: (@Sendable (WatchCoffeeAck) -> Void)? {
        get { lock.withLock { _onAckReceived } }
        set { lock.withLock { _onAckReceived = newValue } }
    }

    public var onOperationReceived: (@Sendable (WatchCoffeeTransferPayload) -> WatchCoffeeAck?)? {
        get { lock.withLock { _onOperationReceived } }
        set { lock.withLock { _onOperationReceived = newValue } }
    }

    public var onConnectionStateChanged: (@Sendable (Bool, String?) -> Void)? {
        get { lock.withLock { _onWatchConnectionStateChanged } }
        set { lock.withLock { _onWatchConnectionStateChanged = newValue } }
    }

    public var onReachabilityChanged: (@Sendable (Bool) -> Void)? {
        get { lock.withLock { _onWatchReachabilityChanged } }
        set { lock.withLock { _onWatchReachabilityChanged = newValue } }
    }

    public var onWatchConnectionStateChanged: (@Sendable (Bool) -> Void)? {
        get { lock.withLock { _onPhoneConnectionStateChanged } }
        set { lock.withLock { _onPhoneConnectionStateChanged = newValue } }
    }

    public func activate() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        session.activate()
        if session.activationState == .activated {
            refreshState(from: session)
        }
    }

    public func setOutboundTransfersSuspended(_ suspended: Bool) {
        lock.withLock { _isOutboundSuspended = suspended }
        if suspended {
            cancelOutstandingTransfers()
        }
    }

    @discardableResult
    public func sendOperation(_ payload: WatchCoffeeTransferPayload) -> Bool {
        guard WCSession.isSupported() else { return false }
        let session = WCSession.default
        guard session.activationState == .activated else { return false }
        let (suspended, currentEpoch) = lock.withLock { (_isOutboundSuspended, _activeEpochId) }
        guard !suspended else { return false }
        if let currentEpoch, currentEpoch != payload.pairedDeviceEpochId {
            return false
        }

        let userInfo = payload.toUserInfoDictionary()
        if session.isReachable {
            session.sendMessage(
                userInfo,
                replyHandler: { [weak self] reply in
                    if let ack = WatchCoffeeAck.fromUserInfoDictionary(reply) {
                        self?.cancelOutstandingTransfer(for: ack.operationId)
                        self?.onAckReceived?(ack)
                    }
                },
                errorHandler: { [weak self] _ in
                    guard let self else { return }
                    guard self.canQueueFallbackTransfer(for: payload.pairedDeviceEpochId),
                          !self.hasOutstandingTransfer(for: payload.operationId, in: session) else {
                        return
                    }
                    // Fallback to queued local WatchConnectivity delivery when live message drops.
                    session.transferUserInfo(userInfo)
                }
            )
            return true
        }
        guard !hasOutstandingTransfer(for: payload.operationId, in: session) else {
            return false
        }
        session.transferUserInfo(userInfo)
        return true
    }

    public func cancelOutstandingTransfers() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        for transfer in session.outstandingUserInfoTransfers {
            if (transfer.userInfo[WatchCoffeeWireKey.kind] as? String) == WatchCoffeeWireKey.kindOperation {
                transfer.cancel()
            }
        }
    }

    public func cancelOutstandingTransfer(for operationId: UUID) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        let targetId = operationId.uuidString
        for transfer in session.outstandingUserInfoTransfers {
            if (transfer.userInfo[WatchCoffeeWireKey.kind] as? String) == WatchCoffeeWireKey.kindOperation,
               (transfer.userInfo[WatchCoffeeWireKey.operationId] as? String)?
                .caseInsensitiveCompare(targetId) == .orderedSame {
                transfer.cancel()
            }
        }
    }

    public func sendAck(_ ack: WatchCoffeeAck) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        let userInfo = ack.toUserInfoDictionary()
        if session.isReachable {
            session.sendMessage(userInfo, replyHandler: nil, errorHandler: { _ in
                session.transferUserInfo(userInfo)
            })
        } else {
            session.transferUserInfo(userInfo)
        }
    }

    private func canQueueFallbackTransfer(for payloadEpochId: String) -> Bool {
        lock.withLock {
            guard !_isOutboundSuspended else { return false }
            guard let activeEpoch = _activeEpochId, activeEpoch == payloadEpochId else {
                return false
            }
            return true
        }
    }

    private func hasOutstandingTransfer(for operationId: UUID, in session: WCSession) -> Bool {
        let targetId = operationId.uuidString
        return session.outstandingUserInfoTransfers.contains { transfer in
            (transfer.userInfo[WatchCoffeeWireKey.kind] as? String) == WatchCoffeeWireKey.kindOperation
                && (transfer.userInfo[WatchCoffeeWireKey.operationId] as? String)?
                    .caseInsensitiveCompare(targetId) == .orderedSame
        }
    }

    private func normalizedEpoch(_ raw: String?) -> String? {
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (trimmed?.isEmpty == false) ? trimmed : nil
    }

    private func refreshState(from session: WCSession, receivedContextOverride: [String: Any]? = nil) {
        guard session.activationState == .activated else {
            // Activation is still in progress: never treat `.notActivated` as an unpair event,
            // otherwise pending offline records would be falsely marked `.unpairedBlocked`.
            lock.withLock { _isConnected = false }
            return
        }

        #if os(watchOS)
        let connected = session.isReachable
        let companionInstalled = session.isCompanionAppInstalled
        let context = receivedContextOverride ?? session.receivedApplicationContext
        let contextEpoch = normalizedEpoch(context[WatchCoffeeWireKey.pairingEpochId] as? String)
        let overrideEpoch = normalizedEpoch(epochIdOverrideProvider?())

        if !companionInstalled {
            cancelOutstandingTransfers()
            let watchCb = lock.withLock { () -> (@Sendable (Bool, String?) -> Void)? in
                _isConnected = false
                _activeEpochId = nil
                return _onWatchConnectionStateChanged
            }
            watchCb?(false, nil)
            return
        }

        if let resolvedEpoch = overrideEpoch ?? contextEpoch {
            let (previousEpoch, watchCb) = lock.withLock { () -> (String?, (@Sendable (Bool, String?) -> Void)?) in
                let prev = _activeEpochId
                _isConnected = connected
                _activeEpochId = resolvedEpoch
                return (prev, _onWatchConnectionStateChanged)
            }
            if let previousEpoch, previousEpoch != resolvedEpoch {
                cancelOutstandingTransfers()
            }
            watchCb?(connected, resolvedEpoch)
        } else {
            // Companion app is installed, but pairingEpochId context has not arrived yet.
            // Update live reachability only; preserve any persisted pairing epoch (or persisted nil).
            let reachabilityCb = lock.withLock { () -> (@Sendable (Bool) -> Void)? in
                _isConnected = connected
                return _onWatchReachabilityChanged
            }
            reachabilityCb?(connected)
        }
        #else
        let isPaired = session.isPaired
        let connected = isPaired && session.isWatchAppInstalled
        let epoch: String?
        if isPaired {
            let resolved = normalizedEpoch(epochIdOverrideProvider?()) ?? Self.persistentPhonePairingEpochId()
            epoch = resolved
            publishPhonePairingEpoch(resolved, via: session)
        } else {
            epoch = nil
        }

        let (watchCb, phoneCb) = lock.withLock { () -> ((@Sendable (Bool, String?) -> Void)?, (@Sendable (Bool) -> Void)?) in
            _isConnected = connected
            _activeEpochId = epoch
            return (_onWatchConnectionStateChanged, _onPhoneConnectionStateChanged)
        }
        watchCb?(connected, epoch)
        phoneCb?(connected)
        #endif
    }

    #if os(iOS)
    private func publishPhonePairingEpoch(_ epoch: String, via session: WCSession) {
        guard session.activationState == .activated, session.isPaired else { return }
        try? session.updateApplicationContext([WatchCoffeeWireKey.pairingEpochId: epoch])
    }
    #endif

    // MARK: - WCSessionDelegate

    public func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        refreshState(from: session)
    }

    public func sessionReachabilityDidChange(_ session: WCSession) {
        refreshState(from: session)
    }

    public func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        refreshState(from: session, receivedContextOverride: applicationContext)
    }

    #if os(iOS)
    public func sessionDidBecomeInactive(_ session: WCSession) {
        let phoneCb = lock.withLock { () -> (@Sendable (Bool) -> Void)? in
            _isConnected = false
            return _onPhoneConnectionStateChanged
        }
        phoneCb?(false)
    }

    public func sessionDidDeactivate(_ session: WCSession) {
        let phoneCb = lock.withLock { () -> (@Sendable (Bool) -> Void)? in
            _isConnected = false
            return _onPhoneConnectionStateChanged
        }
        phoneCb?(false)
        session.activate()
    }

    public func sessionWatchStateDidChange(_ session: WCSession) {
        refreshState(from: session)
    }
    #endif

    #if os(watchOS)
    public func sessionCompanionAppInstalledDidChange(_ session: WCSession) {
        refreshState(from: session)
    }
    #endif

    public func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        handleIncomingDictionary(userInfo, replyHandler: nil)
    }

    public func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        handleIncomingDictionary(message, replyHandler: nil)
    }

    public func session(
        _ session: WCSession,
        didReceiveMessage message: [String: Any],
        replyHandler: @escaping ([String: Any]) -> Void
    ) {
        handleIncomingDictionary(message, replyHandler: replyHandler)
    }

    private func handleIncomingDictionary(
        _ dict: [String: Any],
        replyHandler: (([String: Any]) -> Void)?
    ) {
        if let ack = WatchCoffeeAck.fromUserInfoDictionary(dict) {
            cancelOutstandingTransfer(for: ack.operationId)
            onAckReceived?(ack)
            replyHandler?([:])
            return
        }
        if let payload = WatchCoffeeTransferPayload.fromUserInfoDictionary(dict) {
            if let ack = onOperationReceived?(payload) {
                if let replyHandler {
                    replyHandler(ack.toUserInfoDictionary())
                } else {
                    sendAck(ack)
                }
            } else {
                replyHandler?([:])
            }
        }
    }
}

#endif
