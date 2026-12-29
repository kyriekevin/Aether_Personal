import CryptoKit
import Darwin
import Foundation

public struct BridgeExchangeDatasetCategory: Equatable, Sendable {
    public let categoryKey: String
    public let categoryName: String
    public let kind: String
    public let fields: [String]
}

public struct BridgeExchangeDatasetEntry: Equatable, Sendable {
    public let id: String
    public let categoryKey: String
    public let title: String
    public let status: String
    public let phase: String
    public let values: [String: JSONValue]
    public let created: String?
    public let updated: String?
}

public struct BridgeExchangeDataset: Equatable, Sendable {
    public let sourceInstance: String
    public let spaceId: String
    public let spaceName: String
    public let observedAt: String
    public let categories: [BridgeExchangeDatasetCategory]
    public let entries: [BridgeExchangeDatasetEntry]

    public static func parse(data: Data) throws -> BridgeExchangeDataset {
        let parsedAny: Any
        do {
            parsedAny = try JSONSerialization.jsonObject(with: data, options: [])
        } catch {
            throw BridgeError(code: .invalidSchema, message: "合成数据集不是有效的 JSON")
        }
        guard let root = JSONValue.from(any: parsedAny).objectValue,
              let sourceInstance = root["source_instance"]?.stringValue, !sourceInstance.isEmpty,
              let spaceId = root["space_id"]?.stringValue, !spaceId.isEmpty,
              let spaceName = root["space_name"]?.stringValue, !spaceName.isEmpty,
              let observedAt = root["observed_at"]?.stringValue, !observedAt.isEmpty,
              let catValues = root["categories"]?.arrayValue,
              let entryValues = root["entries"]?.arrayValue else {
            throw BridgeError(code: .invalidSchema, message: "合成数据集缺少必要顶层字段")
        }

        var categories: [BridgeExchangeDatasetCategory] = []
        for item in catValues {
            guard let obj = item.objectValue,
                  let key = obj["category_key"]?.stringValue, !key.isEmpty,
                  let name = obj["category_name"]?.stringValue, !name.isEmpty,
                  let fieldArr = obj["fields"]?.arrayValue else {
                throw BridgeError(code: .invalidSchema, message: "合成数据集分类格式无效")
            }
            let kind = obj["kind"]?.stringValue ?? "business"
            let fields = fieldArr.compactMap(\.stringValue)
            categories.append(BridgeExchangeDatasetCategory(
                categoryKey: key,
                categoryName: name,
                kind: kind,
                fields: fields
            ))
        }

        var entries: [BridgeExchangeDatasetEntry] = []
        for item in entryValues {
            guard let obj = item.objectValue,
                  let id = obj["id"]?.stringValue, !id.isEmpty,
                  let categoryKey = obj["category_key"]?.stringValue, !categoryKey.isEmpty,
                  let title = obj["title"]?.stringValue,
                  let values = obj["values"]?.objectValue else {
                throw BridgeError(code: .invalidSchema, message: "合成数据集条目格式无效")
            }
            entries.append(BridgeExchangeDatasetEntry(
                id: id,
                categoryKey: categoryKey,
                title: title,
                status: obj["status"]?.stringValue ?? "在用",
                phase: obj["phase"]?.stringValue ?? "doing",
                values: values,
                created: obj["created"]?.stringValue,
                updated: obj["updated"]?.stringValue
            ))
        }

        return BridgeExchangeDataset(
            sourceInstance: sourceInstance,
            spaceId: spaceId,
            spaceName: spaceName,
            observedAt: observedAt,
            categories: categories,
            entries: entries
        )
    }
}

public struct BridgeExchangeEnvelopeHeader: Equatable, Sendable, Codable {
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

public struct BridgeExchangeEnvelope: Equatable, Sendable, Codable {
    public let header: BridgeExchangeEnvelopeHeader
    public let ciphertextBase64: String
    public let tagBase64: String
    public let hmacHex: String

    enum CodingKeys: String, CodingKey {
        case header
        case ciphertextBase64 = "ciphertext_base64"
        case tagBase64 = "tag_base64"
        case hmacHex = "hmac_hex"
    }
}

public struct BridgeExchangeWireAck: Equatable, Sendable, Codable {
    public let status: String
    public let code: String?
    public let message: String
    public let transferBatchId: String?
    public let packageVersion: Int?

    enum CodingKeys: String, CodingKey {
        case status
        case code
        case message
        case transferBatchId = "transfer_batch_id"
        case packageVersion = "package_version"
    }
}

public enum PairedExchangeBridgeService {
    public static let verifyDomainPrefix = "personal.pa24.verify.v1"
    public static let encDomainPrefix = "personal.pa24.enc.v1"
    public static let macDomainPrefix = "personal.pa24.mac.v1"
    public static let maxFrameBytes = 16 * 1024 * 1024

    public static func isStrictLoopbackHost(_ rawHost: String) -> Bool {
        let host = rawHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return host == "127.0.0.1" || host == "localhost"
    }

    public static func pairedSourceInstance(for senderDeviceId: String) -> String {
        "paired-exchange:\(senderDeviceId.trimmingCharacters(in: .whitespacesAndNewlines))"
    }

    public static func assertSyntheticPathAllowed(_ path: String) throws {
        let expanded = SpacesMCPClient.expandTildeAgainstRealHome(path)
        let resolved = URL(fileURLWithPath: expanded).resolvingSymlinksInPath().path
        let forbiddenPersona = URL(
            fileURLWithPath: SpacesMCPClient.expandTildeAgainstRealHome("~/.persona")
        ).resolvingSymlinksInPath().path
        if resolved == forbiddenPersona || resolved.hasPrefix(forbiddenPersona + "/") {
            throw BridgeError(
                code: .accessDenied,
                message: "配对刷新仅允许使用合成数据集，禁止读取真实 ~/.persona 目录"
            )
        }
    }

    public static func verificationCode(peerDeviceId: String, pairingSecretHex: String) -> String {
        let input = "\(verifyDomainPrefix)|\(peerDeviceId)|\(pairingSecretHex.lowercased())"
        let digest = SHA256.hash(data: Data(input.utf8))
        var number: UInt32 = 0
        for byte in digest.prefix(4) {
            number = (number << 8) | UInt32(byte)
        }
        return String(format: "%06u", number % 1_000_000)
    }

    /// Strict single-category & field allow-list filtering BEFORE encryption (AC1).
    public static func prepareSingleCategoryPackageData(
        from dataset: BridgeExchangeDataset,
        selectedCategoryKey: String,
        allowedFields: [String],
        observedAtOverride: String? = nil,
        sourceInstanceOverride: String? = nil
    ) throws -> (data: Data, categoryName: String, effectiveFields: [String], entryCount: Int, observedAt: String) {
        let normalizedKey = selectedCategoryKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedKey.isEmpty,
              let category = dataset.categories.first(where: { $0.categoryKey == normalizedKey }) else {
            throw BridgeError(code: .notFound, message: "所选分类 \(selectedCategoryKey) 不存在")
        }
        guard category.kind == "business" else {
            throw BridgeError(code: .accessDenied, message: "禁止外发非业务分类 \(category.categoryKey)")
        }
        let effectiveSourceInstance: String
        if let override = sourceInstanceOverride?.trimmingCharacters(in: .whitespacesAndNewlines), !override.isEmpty {
            effectiveSourceInstance = override
        } else {
            effectiveSourceInstance = dataset.sourceInstance
        }

        let observedAt = observedAtOverride ?? dataset.observedAt
        let declaredFields = Set(category.fields)
        let effectiveFields = Set(
            allowedFields
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && declaredFields.contains($0) }
        ).sorted()

        let filteredEntries = dataset.entries
            .filter { $0.categoryKey == normalizedKey }
            .sorted { $0.id < $1.id }

        var entriesJSON: [JSONValue] = []
        var fpEntryValues: [JSONValue] = []
        entriesJSON.reserveCapacity(filteredEntries.count)
        fpEntryValues.reserveCapacity(filteredEntries.count)

        for entry in filteredEntries {
            var filteredValues: [String: JSONValue] = [:]
            for field in effectiveFields {
                if let val = entry.values[field] {
                    filteredValues[field] = val
                }
            }
            let fpInput = JSONValue.object([
                "category_key": .string(normalizedKey),
                "id": .string(entry.id),
                "phase": .string(entry.phase),
                "status": .string(entry.status),
                "title": .string(entry.title),
                "values": .object(filteredValues)
            ])
            let fp = sha256Hex(of: Data(fpInput.canonicalJSONString().utf8))

            var entryObj: [String: JSONValue] = [
                "id": .string(entry.id),
                "space_id": .string(dataset.spaceId),
                "category_key": .string(normalizedKey),
                "title": .string(entry.title),
                "status": .string(entry.status),
                "phase": .string(entry.phase),
                "values": .object(filteredValues),
                "fingerprint": .string(fp),
                "observed_at": .string(observedAt)
            ]
            if let created = entry.created { entryObj["created"] = .string(created) }
            if let updated = entry.updated { entryObj["updated"] = .string(updated) }
            entriesJSON.append(.object(entryObj))

            var fpObj: [String: JSONValue] = [
                "category_key": .string(normalizedKey),
                "fingerprint": .string(fp),
                "id": .string(entry.id),
                "phase": .string(entry.phase),
                "space_id": .string(dataset.spaceId),
                "status": .string(entry.status),
                "title": .string(entry.title),
                "values": .object(filteredValues)
            ]
            if let created = entry.created { fpObj["created"] = .string(created) }
            if let updated = entry.updated { fpObj["updated"] = .string(updated) }
            fpEntryValues.append(.object(fpObj))
        }

        let fpPayload = JSONValue.object([
            "entry_count": .int(Int64(filteredEntries.count)),
            "entries": .array(fpEntryValues),
            "observed_at": .string(observedAt),
            "source_instance": .string(effectiveSourceInstance),
            "space_id": .string(dataset.spaceId)
        ])
        let contentFP = sha256Hex(of: Data(fpPayload.canonicalJSONString().utf8))

        let root = JSONValue.object([
            "package_version": .int(1),
            "kind": .string("personal.readonly-space-package"),
            "source_instance": .string(effectiveSourceInstance),
            "space": .object([
                "id": .string(dataset.spaceId),
                "name": .string(dataset.spaceName)
            ]),
            "observed_at": .string(observedAt),
            "scope": .object([
                "complete": .bool(true),
                "categories": .array([
                    .object([
                        "space_id": .string(dataset.spaceId),
                        "category_key": .string(category.categoryKey),
                        "category_name": .string(category.categoryName),
                        "kind": .string(category.kind),
                        "fields": .array(effectiveFields.map { .string($0) })
                    ])
                ])
            ]),
            "entry_count": .int(Int64(filteredEntries.count)),
            "content_fingerprint": .string(contentFP),
            "entries": .array(entriesJSON)
        ])

        return (
            Data(root.canonicalJSONString().utf8),
            category.categoryName,
            effectiveFields,
            filteredEntries.count,
            observedAt
        )
    }

    public static func sealEnvelope(
        dataset: BridgeExchangeDataset,
        selectedCategoryKey: String,
        allowedFields: [String],
        senderDeviceId: String,
        senderDisplayName: String,
        recipientDeviceId: String,
        pairingSecretHex: String,
        packageVersion: Int,
        transferBatchId: String = UUID().uuidString.lowercased(),
        observedAtOverride: String? = nil
    ) throws -> BridgeExchangeEnvelope {
        guard packageVersion >= 1 else {
            throw BridgeError(code: .invalidArguments, message: "--version 必须是大于等于 1 的整数")
        }
        guard let pairingKeyData = dataFromHex(pairingSecretHex), pairingKeyData.count == 32 else {
            throw BridgeError(code: .invalidArguments, message: "--pairing-secret 必须是 64 位十六进制密钥（32 字节）")
        }
        let normalizedCategoryKey = selectedCategoryKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedSenderId = senderDeviceId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedSenderId.isEmpty else {
            throw BridgeError(code: .invalidArguments, message: "--peer-device-id 不能为空")
        }

        let prepared = try prepareSingleCategoryPackageData(
            from: dataset,
            selectedCategoryKey: normalizedCategoryKey,
            allowedFields: allowedFields,
            observedAtOverride: observedAtOverride,
            sourceInstanceOverride: pairedSourceInstance(for: normalizedSenderId)
        )

        let saltData = SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }
        let nonce = ChaChaPoly.Nonce()
        let nonceData = Data(nonce)

        let header = BridgeExchangeEnvelopeHeader(
            protocolVersion: BridgeExchangeEnvelopeHeader.currentProtocolVersion,
            transferBatchId: transferBatchId,
            senderDeviceId: normalizedSenderId,
            senderDisplayName: senderDisplayName,
            recipientDeviceId: recipientDeviceId,
            categoryKey: normalizedCategoryKey,
            categoryName: prepared.categoryName,
            allowedFields: prepared.effectiveFields,
            packageVersion: packageVersion,
            entryCount: prepared.entryCount,
            observedAt: prepared.observedAt,
            saltHex: hexString(from: saltData),
            nonceHex: hexString(from: nonceData)
        )

        let (encKey, macKey) = deriveSessionKeys(
            pairingKeyData: pairingKeyData,
            salt: saltData,
            header: header
        )
        let aadData = canonicalAADData(for: header)
        let sealedBox = try ChaChaPoly.seal(
            prepared.data,
            using: encKey,
            nonce: nonce,
            authenticating: aadData
        )
        var macInput = Data()
        macInput.append(aadData)
        macInput.append(sealedBox.ciphertext)
        macInput.append(sealedBox.tag)
        let mac = HMAC<SHA256>.authenticationCode(for: macInput, using: macKey)

        return BridgeExchangeEnvelope(
            header: header,
            ciphertextBase64: sealedBox.ciphertext.base64EncodedString(),
            tagBase64: sealedBox.tag.base64EncodedString(),
            hmacHex: hexString(from: Data(mac))
        )
    }

    public static func sendEnvelopeOverLoopback(
        _ envelope: BridgeExchangeEnvelope,
        host: String,
        port: UInt16,
        truncateAfterBytes: Int? = nil
    ) throws -> BridgeExchangeWireAck {
        guard isStrictLoopbackHost(host) else {
            throw BridgeError(
                code: .accessDenied,
                message: "仅允许本机回环地址（127.0.0.1 / localhost），已拒绝公网地址：\(host)"
            )
        }
        let payloadData = try JSONEncoder().encode(envelope)
        guard !payloadData.isEmpty, payloadData.count <= maxFrameBytes else {
            throw BridgeError(code: .invalidArguments, message: "传输信封超出单帧大小上限")
        }
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw BridgeError(code: .backendError, message: "无法创建本机回环连接")
        }
        defer { Darwin.close(fd) }
        var noSigPipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
        var tv = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: INADDR_LOOPBACK.bigEndian)

        let connectResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard connectResult == 0 else {
            throw BridgeError(code: .backendError, message: "无法连接接收端 127.0.0.1:\(port)")
        }

        let len = UInt32(payloadData.count)
        var framed = Data(capacity: 4 + payloadData.count)
        framed.append(UInt8((len >> 24) & 0xFF))
        framed.append(UInt8((len >> 16) & 0xFF))
        framed.append(UInt8((len >> 8) & 0xFF))
        framed.append(UInt8(len & 0xFF))
        framed.append(payloadData)

        let sendSlice: Data
        let isTruncated: Bool
        if let truncateAfterBytes, truncateAfterBytes >= 0, truncateAfterBytes < framed.count {
            sendSlice = framed.prefix(truncateAfterBytes)
            isTruncated = true
        } else {
            sendSlice = framed
            isTruncated = false
        }

        var offset = 0
        while offset < sendSlice.count {
            let n: Int = sendSlice.withUnsafeBytes { rawBuf in
                guard let base = rawBuf.baseAddress else { return -1 }
                return Darwin.send(fd, base.advanced(by: offset), sendSlice.count - offset, 0)
            }
            if n < 0 {
                if errno == EINTR { continue }
                throw BridgeError(code: .backendError, message: "本机回环发送中断")
            }
            if n == 0 {
                throw BridgeError(code: .backendError, message: "本机回环连接提前关闭")
            }
            offset += n
        }

        if isTruncated {
            Darwin.shutdown(fd, SHUT_WR)
        }

        guard let ackLengthBytes = readExact(4, from: fd), ackLengthBytes.count == 4 else {
            throw BridgeError(code: .backendError, message: "传输中断：未收到接收端完整回执")
        }
        let ackLen = (UInt32(ackLengthBytes[0]) << 24)
            | (UInt32(ackLengthBytes[1]) << 16)
            | (UInt32(ackLengthBytes[2]) << 8)
            | UInt32(ackLengthBytes[3])
        guard ackLen > 0, Int(ackLen) <= maxFrameBytes,
              let ackPayload = readExact(Int(ackLen), from: fd) else {
            throw BridgeError(code: .backendError, message: "接收端回执不完整")
        }
        do {
            return try JSONDecoder().decode(BridgeExchangeWireAck.self, from: ackPayload)
        } catch {
            throw BridgeError(code: .backendError, message: "接收端回执格式无效")
        }
    }

    public static func canonicalAADData(for header: BridgeExchangeEnvelopeHeader) -> Data {
        let obj = JSONValue.object([
            "allowed_fields": .array(header.allowedFields.sorted().map { .string($0) }),
            "category_key": .string(header.categoryKey),
            "category_name": .string(header.categoryName),
            "entry_count": .int(Int64(header.entryCount)),
            "nonce_hex": .string(header.nonceHex.lowercased()),
            "observed_at": .string(header.observedAt),
            "package_version": .int(Int64(header.packageVersion)),
            "protocol_version": .int(Int64(header.protocolVersion)),
            "recipient_device_id": .string(header.recipientDeviceId),
            "salt_hex": .string(header.saltHex.lowercased()),
            "sender_device_id": .string(header.senderDeviceId),
            "sender_display_name": .string(header.senderDisplayName),
            "transfer_batch_id": .string(header.transferBatchId)
        ])
        return Data(obj.canonicalJSONString().utf8)
    }

    private static func deriveSessionKeys(
        pairingKeyData: Data,
        salt: Data,
        header: BridgeExchangeEnvelopeHeader
    ) -> (encKey: SymmetricKey, macKey: SymmetricKey) {
        let ikm = SymmetricKey(data: pairingKeyData)
        let suffix = "\(header.senderDeviceId)|\(header.recipientDeviceId)|\(header.categoryKey)|\(header.transferBatchId)"
        let encKey = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: ikm,
            salt: salt,
            info: Data("\(encDomainPrefix)|\(suffix)".utf8),
            outputByteCount: 32
        )
        let macKey = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: ikm,
            salt: salt,
            info: Data("\(macDomainPrefix)|\(suffix)".utf8),
            outputByteCount: 32
        )
        return (encKey, macKey)
    }

    private static func readExact(_ count: Int, from fd: Int32) -> Data? {
        guard count >= 0, count <= maxFrameBytes else { return nil }
        var data = Data(count: count)
        var offset = 0
        while offset < count {
            let n: Int = data.withUnsafeMutableBytes { rawBuf in
                guard let base = rawBuf.baseAddress else { return -1 }
                return Darwin.recv(fd, base.advanced(by: offset), count - offset, 0)
            }
            if n < 0 {
                if errno == EINTR { continue }
                return nil
            }
            if n == 0 { return nil }
            offset += n
        }
        return data
    }

    public static func sha256Hex(of data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public static func hexString(from data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }

    public static func dataFromHex(_ hex: String) -> Data? {
        let trimmed = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count % 2 == 0, !trimmed.isEmpty else { return nil }
        var bytes = Data(capacity: trimmed.count / 2)
        var idx = trimmed.startIndex
        while idx < trimmed.endIndex {
            let nextIdx = trimmed.index(idx, offsetBy: 2)
            guard let byte = UInt8(trimmed[idx..<nextIdx], radix: 16) else { return nil }
            bytes.append(byte)
            idx = nextIdx
        }
        return bytes
    }
}
