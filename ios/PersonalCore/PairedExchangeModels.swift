import Foundation

// MARK: - Synthetic Multi-Category Source Dataset (Mac Sender Input)

public struct PairedExchangeDatasetCategory: Equatable, Sendable, Codable {
    public let categoryKey: String
    public let categoryName: String
    public let kind: String
    public let fields: [String]

    public init(
        categoryKey: String,
        categoryName: String,
        kind: String = SpacePackage.businessCategoryKind,
        fields: [String]
    ) {
        self.categoryKey = categoryKey
        self.categoryName = categoryName
        self.kind = kind
        self.fields = fields
    }

    enum CodingKeys: String, CodingKey {
        case categoryKey = "category_key"
        case categoryName = "category_name"
        case kind
        case fields
    }
}

public struct PairedExchangeDatasetEntry: Equatable, Sendable, Codable {
    public let id: String
    public let categoryKey: String
    public let title: String
    public let status: String
    public let phase: String
    public let values: [String: PackageValue]
    public let created: String?
    public let updated: String?

    public init(
        id: String,
        categoryKey: String,
        title: String,
        status: String = "在用",
        phase: String = "doing",
        values: [String: PackageValue],
        created: String? = nil,
        updated: String? = nil
    ) {
        self.id = id
        self.categoryKey = categoryKey
        self.title = title
        self.status = status
        self.phase = phase
        self.values = values
        self.created = created
        self.updated = updated
    }

    enum CodingKeys: String, CodingKey {
        case id
        case categoryKey = "category_key"
        case title
        case status
        case phase
        case values
        case created
        case updated
    }
}

public struct PairedExchangeDataset: Equatable, Sendable, Codable {
    public let sourceInstance: String
    public let spaceId: String
    public let spaceName: String
    public let observedAt: String
    public let categories: [PairedExchangeDatasetCategory]
    public let entries: [PairedExchangeDatasetEntry]

    public init(
        sourceInstance: String,
        spaceId: String,
        spaceName: String,
        observedAt: String,
        categories: [PairedExchangeDatasetCategory],
        entries: [PairedExchangeDatasetEntry]
    ) {
        self.sourceInstance = sourceInstance
        self.spaceId = spaceId
        self.spaceName = spaceName
        self.observedAt = observedAt
        self.categories = categories
        self.entries = entries
    }

    enum CodingKeys: String, CodingKey {
        case sourceInstance = "source_instance"
        case spaceId = "space_id"
        case spaceName = "space_name"
        case observedAt = "observed_at"
        case categories
        case entries
    }
}

// MARK: - Paired Device & Transfer Domain Models

public enum PairedDeviceState: String, Codable, Sendable, Equatable {
    case active
    case revoked
}

public struct PairedExchangeDevice: Identifiable, Equatable, Sendable, Codable {
    public var id: String { peerDeviceId }

    public let peerDeviceId: String
    public let displayName: String
    public let recipientDeviceId: String
    public let verificationCode: String
    public let state: PairedDeviceState
    public let pairedAt: Date
    public let revokedAt: Date?
    public let revocationNotice: String?
    public let lastSyncedAt: Date?

    public init(
        peerDeviceId: String,
        displayName: String,
        recipientDeviceId: String,
        verificationCode: String,
        state: PairedDeviceState,
        pairedAt: Date,
        revokedAt: Date? = nil,
        revocationNotice: String? = nil,
        lastSyncedAt: Date? = nil
    ) {
        self.peerDeviceId = peerDeviceId
        self.displayName = displayName
        self.recipientDeviceId = recipientDeviceId
        self.verificationCode = verificationCode
        self.state = state
        self.pairedAt = pairedAt
        self.revokedAt = revokedAt
        self.revocationNotice = revocationNotice
        self.lastSyncedAt = lastSyncedAt
    }
}

public enum PairedExchangeTransferStatus: String, Codable, Sendable, Equatable {
    case applied
}

public struct PairedExchangeStatusBadge: Equatable, Sendable {
    public let text: String
    public let systemImage: String
    public let isProminent: Bool

    public init(text: String, systemImage: String, isProminent: Bool) {
        self.text = text
        self.systemImage = systemImage
        self.isProminent = isProminent
    }
}

public struct PairedExchangeTransferRecord: Identifiable, Equatable, Sendable, Codable {
    public let id: String
    public let transferBatchId: String
    public let peerDeviceId: String
    public let categoryKey: String
    public let categoryName: String
    public let allowedFields: [String]
    public let packageVersion: Int
    public let sourceId: String
    public let entryCount: Int
    public let status: PairedExchangeTransferStatus
    public let observedAt: String
    public let completedAt: Date

    public init(
        id: String,
        transferBatchId: String,
        peerDeviceId: String,
        categoryKey: String,
        categoryName: String,
        allowedFields: [String],
        packageVersion: Int,
        sourceId: String,
        entryCount: Int,
        status: PairedExchangeTransferStatus,
        observedAt: String,
        completedAt: Date
    ) {
        self.id = id
        self.transferBatchId = transferBatchId
        self.peerDeviceId = peerDeviceId
        self.categoryKey = categoryKey
        self.categoryName = categoryName
        self.allowedFields = allowedFields
        self.packageVersion = packageVersion
        self.sourceId = sourceId
        self.entryCount = entryCount
        self.status = status
        self.observedAt = observedAt
        self.completedAt = completedAt
    }
}

// MARK: - Encrypted Envelope

public struct PairedExchangeEnvelopeHeader: Equatable, Sendable, Codable {
    public static let currentProtocolVersion = 1

    public let protocolVersion: Int
    public let transferBatchId: String
    public let senderDeviceId: String
    public let senderDisplayName: String
    public let recipientDeviceId: String
    public let categoryKey: String
    public let categoryName: String
    public let allowedFields: [String]
    public let packageVersion: Int
    public let entryCount: Int
    public let observedAt: String
    public let saltHex: String
    public let nonceHex: String

    public init(
        protocolVersion: Int = PairedExchangeEnvelopeHeader.currentProtocolVersion,
        transferBatchId: String,
        senderDeviceId: String,
        senderDisplayName: String,
        recipientDeviceId: String,
        categoryKey: String,
        categoryName: String,
        allowedFields: [String],
        packageVersion: Int,
        entryCount: Int,
        observedAt: String,
        saltHex: String,
        nonceHex: String
    ) {
        self.protocolVersion = protocolVersion
        self.transferBatchId = transferBatchId
        self.senderDeviceId = senderDeviceId
        self.senderDisplayName = senderDisplayName
        self.recipientDeviceId = recipientDeviceId
        self.categoryKey = categoryKey
        self.categoryName = categoryName
        self.allowedFields = allowedFields
        self.packageVersion = packageVersion
        self.entryCount = entryCount
        self.observedAt = observedAt
        self.saltHex = saltHex
        self.nonceHex = nonceHex
    }

    enum CodingKeys: String, CodingKey {
        case protocolVersion = "protocol_version"
        case transferBatchId = "transfer_batch_id"
        case senderDeviceId = "sender_device_id"
        case senderDisplayName = "sender_display_name"
        case recipientDeviceId = "recipient_device_id"
        case categoryKey = "category_key"
        case categoryName = "category_name"
        case allowedFields = "allowed_fields"
        case packageVersion = "package_version"
        case entryCount = "entry_count"
        case observedAt = "observed_at"
        case saltHex = "salt_hex"
        case nonceHex = "nonce_hex"
    }
}

public struct PairedExchangeEnvelope: Equatable, Sendable, Codable {
    public let header: PairedExchangeEnvelopeHeader
    public let ciphertextBase64: String
    public let tagBase64: String
    public let hmacHex: String

    public init(
        header: PairedExchangeEnvelopeHeader,
        ciphertextBase64: String,
        tagBase64: String,
        hmacHex: String
    ) {
        self.header = header
        self.ciphertextBase64 = ciphertextBase64
        self.tagBase64 = tagBase64
        self.hmacHex = hmacHex
    }

    enum CodingKeys: String, CodingKey {
        case header
        case ciphertextBase64 = "ciphertext_base64"
        case tagBase64 = "tag_base64"
        case hmacHex = "hmac_hex"
    }
}

// MARK: - Pending Preview & Outcomes

public struct PendingPairedExchangePreview: Identifiable, Equatable, Sendable {
    public var id: String { "\(header.senderDeviceId)|\(header.transferBatchId)" }

    public let header: PairedExchangeEnvelopeHeader
    public let package: SpacePackage
    public let trustedSenderDisplayName: String
    public let currentAppliedVersion: Int?
    public let isDuplicateAlreadyApplied: Bool

    public init(
        header: PairedExchangeEnvelopeHeader,
        package: SpacePackage,
        trustedSenderDisplayName: String? = nil,
        currentAppliedVersion: Int?,
        isDuplicateAlreadyApplied: Bool
    ) {
        self.header = header
        self.package = package
        self.trustedSenderDisplayName = trustedSenderDisplayName ?? header.senderDisplayName
        self.currentAppliedVersion = currentAppliedVersion
        self.isDuplicateAlreadyApplied = isDuplicateAlreadyApplied
    }
}

public enum PairedExchangeApplyOutcome: Equatable, Sendable {
    case applied(
        sourceId: String,
        transferBatchId: String,
        packageVersion: Int,
        entryCount: Int,
        replacedExisting: Bool
    )
    case duplicateIgnored(
        sourceId: String,
        transferBatchId: String,
        packageVersion: Int,
        entryCount: Int
    )
}

public struct PairedDeviceDisconnectReceipt: Equatable, Sendable {
    public static let offlineNoRemoteWipeNotice =
        "已断开并清空本机缓存。若 Mac 当前离线，本次撤权无法远程擦除 Mac 上的原有数据，且后续刷新将被本机拒绝。"

    public let peerDeviceId: String
    public let displayName: String
    public let clearedSourceIds: [String]
    public let clearedEntryCount: Int
    public let revokedAt: Date
    public let notice: String

    public init(
        peerDeviceId: String,
        displayName: String,
        clearedSourceIds: [String],
        clearedEntryCount: Int,
        revokedAt: Date,
        notice: String = PairedDeviceDisconnectReceipt.offlineNoRemoteWipeNotice
    ) {
        self.peerDeviceId = peerDeviceId
        self.displayName = displayName
        self.clearedSourceIds = clearedSourceIds
        self.clearedEntryCount = clearedEntryCount
        self.revokedAt = revokedAt
        self.notice = notice
    }
}

public enum PairedExchangeError: Error, Equatable, Sendable {
    case featureDisabled
    case publicNetworkDisallowed(String)
    case categoryNotFound(String)
    case multipleCategoriesDisallowed(Int)
    case unselectedCategoryDetected(String)
    case disallowedFieldDetected(String)
    case unpairedOrUnknownDevice(String)
    case deviceRevoked(String)
    case recipientMismatch(expected: String, actual: String)
    case invalidPairingSecret
    case authenticationFailed(String)
    case interruptedTransfer(String)
    case packageValidationFailed(SpacePackageError)
    case versionDowngradeRejected(incomingVersion: Int, currentVersion: Int)
    case observedAtDowngradeRejected(incomingObservedAt: String, currentObservedAt: String)
    case storageFailed(String)

    public var userMessage: String {
        switch self {
        case .featureDisabled:
            return "配对设备刷新已关闭，已退回文件手动导入"
        case .publicNetworkDisallowed:
            return "仅限本机安全环回验证（双机局域网需两台签名设备授权后开放），已拒绝外部地址"
        case .categoryNotFound:
            return "所选分类不存在，已取消发送"
        case .multipleCategoriesDisallowed:
            return "每次刷新只能发送一个分类，已拒收多分类包"
        case .unselectedCategoryDetected:
            return "检测到未选分类的内容，已整包拒收"
        case .disallowedFieldDetected(let field):
            if let localized = PairedExchangeFieldCopy.knownDisplayName(for: field) {
                return "检测到未授权填写项（\(localized)），已整包拒收"
            }
            return "检测到未授权的填写项，已整包拒收"
        case .unpairedOrUnknownDevice:
            return "发送方尚未与本机配对，已拒绝接收"
        case .deviceRevoked:
            return "该 Mac 已断开配对，本机已拒绝本次刷新"
        case .recipientMismatch:
            return "接收设备与本机不一致，已拒绝接收"
        case .invalidPairingSecret:
            return "配对密钥无效，请重新配对"
        case .authenticationFailed:
            return "传输校验未通过或数据已损坏，已保留原有内容"
        case .interruptedTransfer:
            return "传输中断，已保留上一版内容；可重试同一批次完成接收"
        case .packageValidationFailed(let pkgErr):
            return pkgErr.userMessage
        case .versionDowngradeRejected(let incoming, let current):
            return "收到较旧版本（第 \(incoming) 版），已拒绝覆盖当前第 \(current) 版"
        case .observedAtDowngradeRejected:
            return "收到采集时间早于当前版本的刷新包，已拒绝覆盖较新内容"
        case .storageFailed:
            return "本机写入失败，已保留原有内容，请重试"
        }
    }
}

public enum PairedExchangeFieldCopy {
    public static func knownDisplayName(for fieldKey: String) -> String? {
        switch fieldKey {
        case "model": return "型号"
        case "serial": return "序列号"
        case "purchased_on": return "购入日期"
        case "retired_on": return "停用日期"
        case "note": return "备注"
        case "warranty_until": return "保修截止"
        case "color": return "颜色"
        case "storage": return "容量"
        case "author": return "作者"
        default: return nil
        }
    }

    public static func displayName(for fieldKey: String) -> String {
        knownDisplayName(for: fieldKey) ?? fieldKey
    }

    public static func summaryLine(for allowedFields: [String]) -> String {
        let base = ["标题", "状态"]
        let mapped = allowedFields.sorted().map { displayName(for: $0) }
        return (base + mapped).joined(separator: "、")
    }

    public static func formattedValues(_ values: [String: PackageValue]) -> String {
        values.keys.sorted().compactMap { key in
            guard let val = values[key] else { return nil }
            return "\(displayName(for: key))：\(val.displayString)"
        }.joined(separator: " · ")
    }
}
