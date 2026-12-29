import Foundation
import Observation

@MainActor
@Observable
public final class PairedExchangeViewModel {
    public private(set) var isFeatureEnabled: Bool = false
    public private(set) var devices: [PairedExchangeDevice] = []
    public private(set) var transfers: [PairedExchangeTransferRecord] = []
    public private(set) var pendingPreview: PendingPairedExchangePreview?
    public private(set) var statusMessage: String?
    public private(set) var disconnectNotice: String?
    public private(set) var errorMessage: String?
    public private(set) var listeningPort: UInt16?
    public private(set) var listenerGeneration: UInt64 = 0
    public let localRecipientDeviceId: String
    public let localRecipientDisplayName: String

    private var store: (any PairedExchangeStore)?
    private let storeFactory: (@Sendable () throws -> any PairedExchangeStore)?
    private let clock: any TimelineClock
    private var server: PairedExchangeLoopbackServer?
    public var onDidMutateSources: (@MainActor () -> Void)?

    public init(
        store: any PairedExchangeStore,
        clock: any TimelineClock = SystemTimelineClock(),
        localRecipientDeviceId: String = "iphone-personal-local",
        localRecipientDisplayName: String = "我的 iPhone"
    ) {
        self.store = store
        self.storeFactory = nil
        self.clock = clock
        self.localRecipientDeviceId = localRecipientDeviceId
        self.localRecipientDisplayName = localRecipientDisplayName
    }

    public init(
        storeFactory: @escaping @Sendable () throws -> any PairedExchangeStore,
        clock: any TimelineClock = SystemTimelineClock(),
        localRecipientDeviceId: String = "iphone-personal-local",
        localRecipientDisplayName: String = "我的 iPhone"
    ) {
        self.store = nil
        self.storeFactory = storeFactory
        self.clock = clock
        self.localRecipientDeviceId = localRecipientDeviceId
        self.localRecipientDisplayName = localRecipientDisplayName
    }

    public var activeDevice: PairedExchangeDevice? {
        devices.first { $0.state == .active }
    }

    public var latestAppliedTransfer: PairedExchangeTransferRecord? {
        guard let activePeerId = activeDevice?.peerDeviceId else { return nil }
        return transfers.first { $0.status == .applied && $0.peerDeviceId == activePeerId }
    }

    public var statusBadge: PairedExchangeStatusBadge {
        if !isFeatureEnabled {
            return PairedExchangeStatusBadge(
                text: "已关闭",
                systemImage: "slash.circle",
                isProminent: false
            )
        }
        if pendingPreview != nil {
            return PairedExchangeStatusBadge(
                text: "待确认刷新",
                systemImage: "checkmark.shield.fill",
                isProminent: true
            )
        }
        if activeDevice != nil {
            return PairedExchangeStatusBadge(
                text: "已配对",
                systemImage: "lock.shield.fill",
                isProminent: false
            )
        }
        return PairedExchangeStatusBadge(
            text: "未配对",
            systemImage: "link.badge.plus",
            isProminent: false
        )
    }

    /// Applies a loopback preview only if `generation` matches the current monotonic listener generation.
    public func applyLoopbackPreviewIfCurrent(
        generation: UInt64,
        preview: PendingPairedExchangePreview
    ) {
        guard generation == listenerGeneration else { return }
        pendingPreview = preview
        errorMessage = nil
        statusMessage = preview.isDuplicateAlreadyApplied
            ? "该批次（第 \(preview.header.packageVersion) 版）已接收，确认后不会重复写入"
            : "已收到来自「\(preview.trustedSenderDisplayName)」的单分类刷新，请核对填写项后确认"
    }

    /// Applies a loopback error message only if `generation` matches the current monotonic listener generation.
    public func applyLoopbackErrorIfCurrent(
        generation: UInt64,
        message: String
    ) {
        guard generation == listenerGeneration else { return }
        errorMessage = message
    }

    public func formatObserved(_ iso: String) -> String {
        SpaceDateFormatter.format(iso, timeZone: clock.currentTimeZone())
    }

    @discardableResult
    public func reload() -> Bool {
        guard let activeStore = ensureStore() else {
            errorMessage = "无法打开配对刷新记录，请重试"
            return false
        }
        do {
            isFeatureEnabled = try activeStore.isPairedExchangeEnabled()
            devices = try activeStore.fetchPairedDevices()
            transfers = try activeStore.fetchPairedExchangeTransfers(peerDeviceId: nil)
            if let revokedNotice = devices.first(where: { $0.state == .revoked })?.revocationNotice,
               activeDevice == nil,
               disconnectNotice == nil {
                disconnectNotice = revokedNotice
            }
            if !isFeatureEnabled {
                pendingPreview = nil
                stopLoopbackListener()
            }
            return true
        } catch {
            errorMessage = "读取配对设备状态失败，请重试"
            return false
        }
    }

    @discardableResult
    public func setFeatureEnabled(_ enabled: Bool) -> Bool {
        guard let activeStore = ensureStore() else {
            errorMessage = "无法保存配对刷新开关"
            return false
        }
        do {
            try activeStore.setPairedExchangeEnabled(enabled)
            isFeatureEnabled = enabled
            if !enabled {
                listenerGeneration &+= 1
                pendingPreview = nil
                stopLoopbackListener()
                statusMessage = "已关闭配对设备刷新，可继续在「空间」使用文件手动导入"
            } else {
                statusMessage = "已开启配对设备刷新"
            }
            errorMessage = nil
            return true
        } catch {
            errorMessage = "切换配对刷新开关失败"
            return false
        }
    }

    @discardableResult
    public func pairMac(
        peerDeviceId: String,
        displayName: String,
        pairingSecretHex: String
    ) -> PairedExchangeDevice? {
        guard let activeStore = ensureStore() else {
            errorMessage = "无法保存配对设备"
            return nil
        }
        do {
            let device = try activeStore.pairDevice(
                peerDeviceId: peerDeviceId,
                displayName: displayName,
                recipientDeviceId: localRecipientDeviceId,
                pairingSecretHex: pairingSecretHex
            )
            errorMessage = nil
            disconnectNotice = nil
            statusMessage = "已与「\(device.displayName)」完成配对（核对码 \(device.verificationCode)）"
            _ = reload()
            return device
        } catch let err as PairedExchangeError {
            errorMessage = err.userMessage
            return nil
        } catch {
            errorMessage = "设备配对失败，请重试"
            return nil
        }
    }

    @discardableResult
    public func stageEnvelope(_ envelope: PairedExchangeEnvelope) -> PendingPairedExchangePreview? {
        guard let activeStore = ensureStore() else {
            errorMessage = "无法验证配对刷新包"
            return nil
        }
        do {
            let preview = try activeStore.stageIncomingEnvelope(envelope)
            pendingPreview = preview
            errorMessage = nil
            if preview.isDuplicateAlreadyApplied {
                statusMessage = "该批次（第 \(preview.header.packageVersion) 版）已接收，确认后不会重复写入"
            } else {
                statusMessage = "已核验来自「\(preview.trustedSenderDisplayName)」的单分类刷新，请核对填写项后确认"
            }
            return preview
        } catch let err as PairedExchangeError {
            pendingPreview = nil
            errorMessage = err.userMessage
            return nil
        } catch {
            pendingPreview = nil
            errorMessage = "校验刷新数据失败，已保留原有内容"
            return nil
        }
    }

    @discardableResult
    public func stageEnvelopeData(_ data: Data) -> PendingPairedExchangePreview? {
        do {
            let envelope = try JSONDecoder().decode(PairedExchangeEnvelope.self, from: data)
            return stageEnvelope(envelope)
        } catch {
            pendingPreview = nil
            errorMessage = PairedExchangeError.interruptedTransfer("刷新数据不完整").userMessage
            return nil
        }
    }

    @discardableResult
    public func confirmPendingPreview() -> PairedExchangeApplyOutcome? {
        guard let preview = pendingPreview else { return nil }
        guard let activeStore = ensureStore() else {
            errorMessage = "无法写入刷新数据"
            return nil
        }
        do {
            let outcome = try activeStore.confirmPendingExchange(preview)
            pendingPreview = nil
            errorMessage = nil
            switch outcome {
            case .applied(_, _, let version, let entryCount, let replacedExisting):
                statusMessage = replacedExisting
                    ? "已更新「\(preview.header.categoryName)」至第 \(version) 版（共 \(entryCount) 条）"
                    : "已接收「\(preview.header.categoryName)」第 \(version) 版（共 \(entryCount) 条）"
                _ = reload()
                onDidMutateSources?()
            case .duplicateIgnored(_, _, let version, let entryCount):
                statusMessage = "同一批次（第 \(version) 版，共 \(entryCount) 条）此前已完成，未重复写入"
                _ = reload()
            }
            return outcome
        } catch let err as PairedExchangeError {
            if case .storageFailed = err {
                // Keep validated pendingPreview intact so the owner can retry directly from UI.
            } else {
                pendingPreview = nil
            }
            errorMessage = err.userMessage
            return nil
        } catch {
            // Keep validated pendingPreview intact on transient storage failures for immediate retry.
            errorMessage = "本机写入失败，已保留原有内容，请重试"
            return nil
        }
    }

    public func cancelPendingPreview() {
        pendingPreview = nil
        statusMessage = "已取消本次刷新，原有内容未改动"
        errorMessage = nil
    }

    @discardableResult
    public func disconnectDevice(peerDeviceId: String) -> PairedDeviceDisconnectReceipt? {
        guard let activeStore = ensureStore() else {
            errorMessage = "无法断开配对设备"
            return nil
        }
        do {
            let receipt = try activeStore.disconnectPairedDevice(peerDeviceId: peerDeviceId)
            listenerGeneration &+= 1
            pendingPreview = nil
            errorMessage = nil
            statusMessage = "已断开「\(receipt.displayName)」并清空本机授权缓存（\(receipt.clearedEntryCount) 条）"
            disconnectNotice = receipt.notice
            _ = reload()
            onDidMutateSources?()
            return receipt
        } catch let err as PairedExchangeError {
            errorMessage = err.userMessage
            return nil
        } catch {
            errorMessage = "断开配对失败，请重试"
            return nil
        }
    }

    public func dismissError() {
        errorMessage = nil
    }

    /// Starts a real strictly-loopback (`127.0.0.1`) listener so the Mac `pa-bridge` CLI process
    /// can deliver encrypted envelopes directly into this ViewModel/Store.
    @discardableResult
    public func startLoopbackListener(port requestedPort: UInt16 = 0) -> UInt16? {
        guard isFeatureEnabled else {
            errorMessage = PairedExchangeError.featureDisabled.userMessage
            return nil
        }
        guard let activeStore = ensureStore() else {
            errorMessage = "无法启动本机接收服务"
            return nil
        }
        stopLoopbackListener()
        let capturedGeneration = listenerGeneration

        let boxStore = activeStore
        let newServer = PairedExchangeLoopbackServer { [weak self] frameResult in
            switch frameResult {
            case .failure(let err):
                Task { @MainActor [weak self] in
                    self?.applyLoopbackErrorIfCurrent(generation: capturedGeneration, message: err.userMessage)
                }
                return PairedExchangeWireAck(
                    status: "interrupted",
                    code: "interrupted_transfer",
                    message: err.userMessage
                )
            case .success(let payloadData):
                let envelope: PairedExchangeEnvelope
                do {
                    envelope = try JSONDecoder().decode(PairedExchangeEnvelope.self, from: payloadData)
                } catch {
                    let msg = PairedExchangeError.interruptedTransfer("报文解析失败").userMessage
                    Task { @MainActor [weak self] in
                        self?.applyLoopbackErrorIfCurrent(generation: capturedGeneration, message: msg)
                    }
                    return PairedExchangeWireAck(
                        status: "rejected",
                        code: "malformed_envelope",
                        message: msg
                    )
                }
                do {
                    let preview = try boxStore.stageIncomingEnvelope(envelope)
                    Task { @MainActor [weak self] in
                        self?.applyLoopbackPreviewIfCurrent(generation: capturedGeneration, preview: preview)
                    }
                    return PairedExchangeWireAck(
                        status: preview.isDuplicateAlreadyApplied ? "duplicate_staged" : "staged_for_approval",
                        code: nil,
                        message: "已通过加密核验，等待机主在手机确认",
                        transferBatchId: preview.header.transferBatchId,
                        packageVersion: preview.header.packageVersion
                    )
                } catch let err as PairedExchangeError {
                    let code: String
                    switch err {
                    case .deviceRevoked: code = "device_revoked"
                    case .versionDowngradeRejected, .observedAtDowngradeRejected: code = "version_downgrade"
                    case .featureDisabled: code = "feature_disabled"
                    case .unselectedCategoryDetected, .multipleCategoriesDisallowed: code = "unselected_category"
                    case .disallowedFieldDetected: code = "disallowed_field"
                    default: code = "rejected"
                    }
                    Task { @MainActor [weak self] in
                        self?.applyLoopbackErrorIfCurrent(generation: capturedGeneration, message: err.userMessage)
                    }
                    return PairedExchangeWireAck(
                        status: "rejected",
                        code: code,
                        message: err.userMessage,
                        transferBatchId: envelope.header.transferBatchId,
                        packageVersion: envelope.header.packageVersion
                    )
                } catch {
                    let msg = "接收校验失败，已保留原有内容"
                    Task { @MainActor [weak self] in
                        self?.applyLoopbackErrorIfCurrent(generation: capturedGeneration, message: msg)
                    }
                    return PairedExchangeWireAck(
                        status: "rejected",
                        code: "internal_error",
                        message: msg
                    )
                }
            }
        }

        do {
            let actualPort = try newServer.start(port: requestedPort)
            self.server = newServer
            self.listeningPort = actualPort
            self.errorMessage = nil
            return actualPort
        } catch let err as PairedExchangeError {
            self.errorMessage = err.userMessage
            return nil
        } catch {
            self.errorMessage = "启动本机回环接收失败"
            return nil
        }
    }

    public func stopLoopbackListener() {
        listenerGeneration &+= 1
        server?.stop()
        server = nil
        listeningPort = nil
    }

    public func resetAfterPrivacyWipe() {
        listenerGeneration &+= 1
        pendingPreview = nil
        statusMessage = nil
        disconnectNotice = nil
        errorMessage = nil
        stopLoopbackListener()
        _ = reload()
    }

    private func ensureStore() -> (any PairedExchangeStore)? {
        if let existing = store { return existing }
        guard let storeFactory else { return nil }
        do {
            let opened = try storeFactory()
            store = opened
            return opened
        } catch {
            return nil
        }
    }
}
