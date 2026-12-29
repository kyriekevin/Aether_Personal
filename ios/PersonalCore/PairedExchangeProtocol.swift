import CryptoKit
import Foundation

public enum PairedExchangeProtocol {
    public static let verifyDomainPrefix = "personal.pa24.verify.v1"
    public static let encDomainPrefix = "personal.pa24.enc.v1"
    public static let macDomainPrefix = "personal.pa24.mac.v1"

    // MARK: - Loopback-Only Network Guard (Out of Scope: Public Network)

    public static func isStrictLoopbackHost(_ rawHost: String) -> Bool {
        let host = rawHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return host == "127.0.0.1" || host == "localhost"
    }

    public static func pairedSourceInstance(for senderDeviceId: String) -> String {
        "paired-exchange:\(senderDeviceId.trimmingCharacters(in: .whitespacesAndNewlines))"
    }

    // MARK: - Pairing Secret & 6-Digit Verification Fingerprint

    public static func generatePairingSecretHex() -> String {
        let key = SymmetricKey(size: .bits256)
        return key.withUnsafeBytes { bytes in
            bytes.map { String(format: "%02x", $0) }.joined()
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

    // MARK: - AC1 Strict Single-Category & Field Allow-List Filter (Before Encryption)

    public static func prepareSingleCategoryPackageData(
        from dataset: PairedExchangeDataset,
        selectedCategoryKey: String,
        allowedFields: [String],
        sourceInstanceOverride: String? = nil
    ) throws -> Data {
        let normalizedKey = selectedCategoryKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedKey.isEmpty,
              let category = dataset.categories.first(where: { $0.categoryKey == normalizedKey }) else {
            throw PairedExchangeError.categoryNotFound(selectedCategoryKey)
        }
        guard category.kind == SpacePackage.businessCategoryKind else {
            throw PairedExchangeError.unselectedCategoryDetected(category.categoryKey)
        }
        let effectiveSourceInstance = sourceInstanceOverride?.trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty == false
            ? sourceInstanceOverride!.trimmingCharacters(in: .whitespacesAndNewlines)
            : dataset.sourceInstance

        let categoryDeclaredFields = Set(category.fields)
        let permittedFieldSet = Set(
            allowedFields
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && categoryDeclaredFields.contains($0) }
        )
        let sortedPermittedFields = permittedFieldSet.sorted()

        let filteredEntries = dataset.entries
            .filter { $0.categoryKey == normalizedKey }
            .sorted { $0.id < $1.id }

        var packageEntries: [SpacePackageEntry] = []
        packageEntries.reserveCapacity(filteredEntries.count)
        var entriesJSON: [PackageValue] = []
        entriesJSON.reserveCapacity(filteredEntries.count)

        for entry in filteredEntries {
            var filteredValues: [String: PackageValue] = [:]
            for field in sortedPermittedFields {
                if let value = entry.values[field] {
                    filteredValues[field] = value
                }
            }
            let fpInput = PackageValue.object([
                "category_key": .string(normalizedKey),
                "id": .string(entry.id),
                "phase": .string(entry.phase),
                "status": .string(entry.status),
                "title": .string(entry.title),
                "values": .object(filteredValues)
            ])
            let fp = spaceSHA256Hex(fpInput.canonicalJSONString())
            packageEntries.append(SpacePackageEntry(
                id: entry.id,
                spaceId: dataset.spaceId,
                categoryKey: normalizedKey,
                title: entry.title,
                status: entry.status,
                phase: entry.phase,
                values: filteredValues,
                created: entry.created,
                updated: entry.updated,
                fingerprint: fp,
                observedAt: dataset.observedAt
            ))

            var entryObj: [String: PackageValue] = [
                "id": .string(entry.id),
                "space_id": .string(dataset.spaceId),
                "category_key": .string(normalizedKey),
                "title": .string(entry.title),
                "status": .string(entry.status),
                "phase": .string(entry.phase),
                "values": .object(filteredValues),
                "fingerprint": .string(fp),
                "observed_at": .string(dataset.observedAt)
            ]
            if let created = entry.created { entryObj["created"] = .string(created) }
            if let updated = entry.updated { entryObj["updated"] = .string(updated) }
            entriesJSON.append(.object(entryObj))
        }

        let contentFP = SpacePackageValidator.computeContentFingerprint(
            sourceInstance: effectiveSourceInstance,
            spaceId: dataset.spaceId,
            observedAt: dataset.observedAt,
            entries: packageEntries
        )

        let root = PackageValue.object([
            "package_version": .int(Int64(SpacePackage.currentVersion)),
            "kind": .string(SpacePackage.expectedKind),
            "source_instance": .string(effectiveSourceInstance),
            "space": .object([
                "id": .string(dataset.spaceId),
                "name": .string(dataset.spaceName)
            ]),
            "observed_at": .string(dataset.observedAt),
            "scope": .object([
                "complete": .bool(true),
                "categories": .array([
                    .object([
                        "space_id": .string(dataset.spaceId),
                        "category_key": .string(category.categoryKey),
                        "category_name": .string(category.categoryName),
                        "kind": .string(category.kind),
                        "fields": .array(sortedPermittedFields.map { .string($0) })
                    ])
                ])
            ]),
            "entry_count": .int(Int64(packageEntries.count)),
            "content_fingerprint": .string(contentFP),
            "entries": .array(entriesJSON)
        ])

        let data = Data(root.canonicalJSONString().utf8)
        // Sender self-validates against PA-03 full validator before encryption.
        do {
            _ = try SpacePackageValidator.parse(data)
        } catch let pkgErr as SpacePackageError {
            throw PairedExchangeError.packageValidationFailed(pkgErr)
        }
        return data
    }

    // MARK: - Authenticated Encryption (ChaChaPoly + HKDF<SHA256> + HMAC<SHA256>)

    public static func sealEnvelope(
        dataset: PairedExchangeDataset,
        selectedCategoryKey: String,
        allowedFields: [String],
        senderDeviceId: String,
        senderDisplayName: String,
        recipientDeviceId: String,
        pairingSecretHex: String,
        packageVersion: Int,
        transferBatchId: String = UUID().uuidString.lowercased()
    ) throws -> PairedExchangeEnvelope {
        let normalizedKey = selectedCategoryKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedSenderId = senderDeviceId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedKey.isEmpty,
              let category = dataset.categories.first(where: { $0.categoryKey == normalizedKey }) else {
            throw PairedExchangeError.categoryNotFound(selectedCategoryKey)
        }
        guard !normalizedSenderId.isEmpty else {
            throw PairedExchangeError.authenticationFailed("发送设备标识不能为空")
        }
        let plaintextData = try prepareSingleCategoryPackageData(
            from: dataset,
            selectedCategoryKey: normalizedKey,
            allowedFields: allowedFields,
            sourceInstanceOverride: pairedSourceInstance(for: normalizedSenderId)
        )
        let parsed = try SpacePackageValidator.parse(plaintextData)
        let effectiveFields = parsed.categories.first?.fields.sorted() ?? []

        return try sealRawPackageData(
            plaintextData,
            categoryKey: category.categoryKey,
            categoryName: category.categoryName,
            allowedFields: effectiveFields,
            entryCount: parsed.entryCount,
            observedAt: parsed.observedAt,
            senderDeviceId: normalizedSenderId,
            senderDisplayName: senderDisplayName,
            recipientDeviceId: recipientDeviceId,
            pairingSecretHex: pairingSecretHex,
            packageVersion: packageVersion,
            transferBatchId: transferBatchId
        )
    }

    /// Lower-level sealing helper (also used by security tests to construct adversarial payloads
    /// that test receiver-side rejection of smuggled categories/fields).
    public static func sealRawPackageData(
        _ plaintextData: Data,
        categoryKey: String,
        categoryName: String,
        allowedFields: [String],
        entryCount: Int,
        observedAt: String,
        senderDeviceId: String,
        senderDisplayName: String,
        recipientDeviceId: String,
        pairingSecretHex: String,
        packageVersion: Int,
        transferBatchId: String = UUID().uuidString.lowercased()
    ) throws -> PairedExchangeEnvelope {
        guard packageVersion >= 1 else {
            throw PairedExchangeError.authenticationFailed("版本号必须为正整数")
        }
        guard let pairingKeyData = dataFromHex(pairingSecretHex), pairingKeyData.count == 32 else {
            throw PairedExchangeError.invalidPairingSecret
        }
        let saltData = SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }
        let nonce = ChaChaPoly.Nonce()
        let nonceData = Data(nonce)

        let header = PairedExchangeEnvelopeHeader(
            protocolVersion: PairedExchangeEnvelopeHeader.currentProtocolVersion,
            transferBatchId: transferBatchId,
            senderDeviceId: senderDeviceId,
            senderDisplayName: senderDisplayName,
            recipientDeviceId: recipientDeviceId,
            categoryKey: categoryKey.trimmingCharacters(in: .whitespacesAndNewlines),
            categoryName: categoryName,
            allowedFields: allowedFields.sorted(),
            packageVersion: packageVersion,
            entryCount: entryCount,
            observedAt: observedAt,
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
            plaintextData,
            using: encKey,
            nonce: nonce,
            authenticating: aadData
        )
        var macInput = Data()
        macInput.append(aadData)
        macInput.append(sealedBox.ciphertext)
        macInput.append(sealedBox.tag)
        let mac = HMAC<SHA256>.authenticationCode(for: macInput, using: macKey)

        return PairedExchangeEnvelope(
            header: header,
            ciphertextBase64: sealedBox.ciphertext.base64EncodedString(),
            tagBase64: sealedBox.tag.base64EncodedString(),
            hmacHex: hexString(from: Data(mac))
        )
    }

    public static func openAndValidateEnvelope(
        _ envelope: PairedExchangeEnvelope,
        expectedRecipientDeviceId: String,
        pairingSecretHex: String
    ) throws -> SpacePackage {
        let header = envelope.header
        guard header.protocolVersion == PairedExchangeEnvelopeHeader.currentProtocolVersion else {
            throw PairedExchangeError.authenticationFailed("不支持的传输协议版本")
        }
        guard header.packageVersion >= 1 else {
            throw PairedExchangeError.authenticationFailed("传输包版本号无效")
        }
        guard header.recipientDeviceId == expectedRecipientDeviceId else {
            throw PairedExchangeError.recipientMismatch(
                expected: expectedRecipientDeviceId,
                actual: header.recipientDeviceId
            )
        }
        guard let pairingKeyData = dataFromHex(pairingSecretHex), pairingKeyData.count == 32 else {
            throw PairedExchangeError.invalidPairingSecret
        }
        guard let saltData = dataFromHex(header.saltHex), saltData.count == 16,
              let nonceData = dataFromHex(header.nonceHex), nonceData.count == 12,
              let ciphertext = Data(base64Encoded: envelope.ciphertextBase64),
              let tag = Data(base64Encoded: envelope.tagBase64), tag.count == 16,
              let expectedMAC = dataFromHex(envelope.hmacHex), expectedMAC.count == 32 else {
            throw PairedExchangeError.authenticationFailed("密文或校验码格式损坏")
        }

        let (encKey, macKey) = deriveSessionKeys(
            pairingKeyData: pairingKeyData,
            salt: saltData,
            header: header
        )
        let aadData = canonicalAADData(for: header)
        var macInput = Data()
        macInput.append(aadData)
        macInput.append(ciphertext)
        macInput.append(tag)
        guard HMAC<SHA256>.isValidAuthenticationCode(expectedMAC, authenticating: macInput, using: macKey) else {
            throw PairedExchangeError.authenticationFailed("设备身份或消息认证码校验失败")
        }

        let plaintextData: Data
        do {
            let nonce = try ChaChaPoly.Nonce(data: nonceData)
            let box = try ChaChaPoly.SealedBox(nonce: nonce, ciphertext: ciphertext, tag: tag)
            plaintextData = try ChaChaPoly.open(box, using: encKey, authenticating: aadData)
        } catch {
            throw PairedExchangeError.authenticationFailed("密文解密校验失败")
        }

        // Reuse full PA-03 package validator (allow-list, unknown keys, session markers, SHA-256 fingerprint)
        let package: SpacePackage
        do {
            package = try SpacePackageValidator.parse(plaintextData)
        } catch let pkgErr as SpacePackageError {
            throw PairedExchangeError.packageValidationFailed(pkgErr)
        }

        // Bind source_instance strictly to senderDeviceId to guarantee cross-peer and manual PA-03 isolation.
        let expectedSourceInstance = pairedSourceInstance(for: header.senderDeviceId)
        guard package.sourceInstance == expectedSourceInstance else {
            throw PairedExchangeError.authenticationFailed("来源实例与发送设备标识不一致")
        }

        // Defense-in-depth AC1 receiver verification: strictly single category + allow-listed fields only.
        guard package.categories.count == 1, let onlyCategory = package.categories.first else {
            throw PairedExchangeError.multipleCategoriesDisallowed(package.categories.count)
        }
        guard onlyCategory.categoryKey == header.categoryKey else {
            throw PairedExchangeError.unselectedCategoryDetected(onlyCategory.categoryKey)
        }
        guard onlyCategory.categoryName == header.categoryName else {
            throw PairedExchangeError.authenticationFailed("信封分类名称与包内分类名称不一致")
        }
        let headerFieldSet = Set(header.allowedFields)
        for field in onlyCategory.fields where !headerFieldSet.contains(field) {
            throw PairedExchangeError.disallowedFieldDetected(field)
        }
        guard package.entryCount == header.entryCount,
              package.entries.count == header.entryCount,
              package.observedAt == header.observedAt else {
            throw PairedExchangeError.authenticationFailed("信封摘要与包内条目数或观测时间不一致")
        }
        for entry in package.entries {
            guard entry.categoryKey == header.categoryKey else {
                throw PairedExchangeError.unselectedCategoryDetected(entry.categoryKey)
            }
            for key in entry.values.keys where !headerFieldSet.contains(key) {
                throw PairedExchangeError.disallowedFieldDetected(key)
            }
        }

        return package
    }

    // MARK: - Canonical AAD & Key Derivation Helpers

    public static func canonicalAADData(for header: PairedExchangeEnvelopeHeader) -> Data {
        let obj = PackageValue.object([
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
        header: PairedExchangeEnvelopeHeader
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
