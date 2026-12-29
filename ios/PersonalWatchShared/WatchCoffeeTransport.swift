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

    func activate()
    /// Sends one coffee operation payload to the paired iPhone. Returns true iff the transport
    /// accepted the payload for delivery (does NOT mean iPhone has confirmed receipt yet!).
    @discardableResult
    func sendOperation(_ payload: WatchCoffeeTransferPayload) -> Bool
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
    private let lock = NSLock()
    private let epochIdProvider: @Sendable () -> String?
    private var _isConnected: Bool = false
    private var _activeEpochId: String?
    private var _onAckReceived: (@Sendable (WatchCoffeeAck) -> Void)?
    private var _onOperationReceived: (@Sendable (WatchCoffeeTransferPayload) -> WatchCoffeeAck?)?
    private var _onWatchConnectionStateChanged: (@Sendable (Bool, String?) -> Void)?
    private var _onPhoneConnectionStateChanged: (@Sendable (Bool) -> Void)?

    public init(epochIdProvider: @escaping @Sendable () -> String? = { WCSessionWatchCoffeeTransport.defaultPairingEpochId() }) {
        self.epochIdProvider = epochIdProvider
        super.init()
    }

    public static func defaultPairingEpochId() -> String? {
        guard WCSession.isSupported() else { return nil }
        #if os(watchOS)
        return "wc-paired-watch-session"
        #else
        let session = WCSession.default
        return session.isPaired ? "wc-paired-watch-session" : nil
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

    @discardableResult
    public func sendOperation(_ payload: WatchCoffeeTransferPayload) -> Bool {
        guard WCSession.isSupported() else { return false }
        let session = WCSession.default
        guard session.activationState == .activated else { return false }
        let userInfo = payload.toUserInfoDictionary()
        if session.isReachable {
            session.sendMessage(
                userInfo,
                replyHandler: { [weak self] reply in
                    if let ack = WatchCoffeeAck.fromUserInfoDictionary(reply) {
                        self?.onAckReceived?(ack)
                    }
                },
                errorHandler: { _ in
                    // Fallback to queued local WatchConnectivity delivery when live message drops.
                    session.transferUserInfo(userInfo)
                }
            )
            return true
        }
        session.transferUserInfo(userInfo)
        return true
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

    private func refreshState(from session: WCSession) {
        guard session.activationState == .activated else {
            // Activation is still in progress: never treat `.notActivated` as an unpair event,
            // otherwise pending offline records would be falsely marked `.unpairedBlocked`.
            lock.withLock { _isConnected = false }
            return
        }
        #if os(watchOS)
        let connected = session.isCompanionAppInstalled || session.isReachable
        let epoch: String? = epochIdProvider()
        #else
        let connected = session.isPaired && session.isWatchAppInstalled
        let epoch: String? = session.isPaired ? epochIdProvider() : nil
        #endif

        let (watchCb, phoneCb) = lock.withLock { () -> ((@Sendable (Bool, String?) -> Void)?, (@Sendable (Bool) -> Void)?) in
            _isConnected = connected
            _activeEpochId = epoch
            return (_onWatchConnectionStateChanged, _onPhoneConnectionStateChanged)
        }
        watchCb?(connected, epoch)
        phoneCb?(connected)
    }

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

    #if os(iOS)
    public func sessionDidBecomeInactive(_ session: WCSession) {
        refreshState(from: session)
    }

    public func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
        refreshState(from: session)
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
