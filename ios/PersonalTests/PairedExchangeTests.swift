import XCTest
import PersonalCore

private struct PairedExchangeFixedClock: TimelineClock {
    let date: Date
    let timeZone: TimeZone

    func now() -> Date { date }
    func currentTimeZone() -> TimeZone { timeZone }
}

final class PairedExchangeTests: XCTestCase {
    private var tempDir: URL!
    private var fixedDate: Date!
    private var shanghaiTZ: TimeZone!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("personal-pa24-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        shanghaiTZ = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        var comps = DateComponents()
        comps.calendar = Calendar(identifier: .gregorian)
        comps.timeZone = shanghaiTZ
        comps.year = 2026
        comps.month = 12
        comps.day = 26
        comps.hour = 12
        comps.minute = 34
        fixedDate = try XCTUnwrap(comps.date)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    private func makeClock() -> PairedExchangeFixedClock {
        PairedExchangeFixedClock(date: fixedDate, timeZone: shanghaiTZ)
    }

    private func makeStore(
        fileName: String = "pa24.sqlite",
        faultInjector: WriteFaultInjector = WriteFaultInjector()
    ) throws -> SQLiteTimelineStore {
        try SQLiteTimelineStore(
            storageURL: tempDir.appendingPathComponent(fileName),
            clock: makeClock(),
            faultInjector: faultInjector
        )
    }

    private func makeMultiCategorySyntheticDataset(
        observedAt: String = "2026-12-26T04:34:00Z",
        deviceTitles: [String] = ["MacBook Pro 14（合成）", "Studio Display（合成）"]
    ) -> PairedExchangeDataset {
        var entries: [PairedExchangeDatasetEntry] = []
        for (idx, title) in deviceTitles.enumerated() {
            entries.append(PairedExchangeDatasetEntry(
                id: String(format: "dev-mac-%03d", idx + 1),
                categoryKey: "device",
                title: title,
                status: "在用",
                phase: "doing",
                values: [
                    "model": .string("合成机型 M\(idx + 4)"),
                    "serial": .string(String(format: "SN-SYNTH-%03d", idx + 1)),
                    "purchased_on": .string("2025-03-10"),
                    "note": .string("日常工作用设备 #\(idx + 1)"),
                    "internal_secret_tag": .string("DO-NOT-SEND-INTERNAL-\(idx)")
                ],
                created: observedAt,
                updated: observedAt
            ))
        }
        entries.append(PairedExchangeDatasetEntry(
            id: "health-sleep-001",
            categoryKey: "health",
            title: "昨晚睡眠 7.5 小时",
            status: "已记录",
            phase: "done",
            values: [
                "sleep_hours": .double(7.5),
                "heart_rate": .int(58),
                "blood_oxygen": .int(99)
            ],
            created: observedAt,
            updated: observedAt
        ))
        entries.append(PairedExchangeDatasetEntry(
            id: "fin-bill-001",
            categoryKey: "finance",
            title: "信用卡账单 1280 元",
            status: "已入账",
            phase: "done",
            values: [
                "amount_cents": .int(128000),
                "merchant": .string("合成商户"),
                "card_last4": .string("9988")
            ],
            created: observedAt,
            updated: observedAt
        ))

        return PairedExchangeDataset(
            sourceInstance: "paired-mac/pa24/synth-mac-01",
            spaceId: "life-synth",
            spaceName: "合成个人空间",
            observedAt: observedAt,
            categories: [
                PairedExchangeDatasetCategory(
                    categoryKey: "device",
                    categoryName: "数码设备",
                    fields: ["model", "note", "purchased_on", "serial", "internal_secret_tag"]
                ),
                PairedExchangeDatasetCategory(
                    categoryKey: "health",
                    categoryName: "健康睡眠",
                    fields: ["sleep_hours", "heart_rate", "blood_oxygen"]
                ),
                PairedExchangeDatasetCategory(
                    categoryKey: "finance",
                    categoryName: "财务账单",
                    fields: ["amount_cents", "merchant", "card_last4"]
                )
            ],
            entries: entries
        )
    }

    // MARK: - AC1: Single Category Only (Zero Health & Finance Fields on Wire & SQLite Read-Back)

    func testAC1_OnlySelectedDeviceCategoryLeavesSenderAndPersistsWithZeroHealthOrFinanceFields() throws {
        let store = try makeStore()
        let secret = PairedExchangeProtocol.generatePairingSecretHex()
        let recipientId = "iphone-synth-owner"
        let peerId = "mac-synth-01"

        let device = try store.pairDevice(
            peerDeviceId: peerId,
            displayName: "合成 MacBook Pro",
            recipientDeviceId: recipientId,
            pairingSecretHex: secret
        )
        XCTAssertEqual(device.state, .active)
        XCTAssertEqual(device.verificationCode.count, 6)

        let dataset = makeMultiCategorySyntheticDataset()
        let allowedFields = ["model", "note", "purchased_on", "serial"]

        // 1. Verify outgoing filtered package before encryption has ZERO health/finance/disallowed fields
        let outgoingData = try PairedExchangeProtocol.prepareSingleCategoryPackageData(
            from: dataset,
            selectedCategoryKey: "device",
            allowedFields: allowedFields
        )
        let rawJSON = String(decoding: outgoingData, as: UTF8.self)
        XCTAssertFalse(rawJSON.contains("health"))
        XCTAssertFalse(rawJSON.contains("sleep_hours"))
        XCTAssertFalse(rawJSON.contains("finance"))
        XCTAssertFalse(rawJSON.contains("card_last4"))
        XCTAssertFalse(rawJSON.contains("DO-NOT-SEND-INTERNAL"))

        // 2. Seal encrypted envelope & stage on receiver (Step B preview — ZERO rows written before approval!)
        let envelope = try PairedExchangeProtocol.sealEnvelope(
            dataset: dataset,
            selectedCategoryKey: "device",
            allowedFields: allowedFields,
            senderDeviceId: peerId,
            senderDisplayName: "合成 MacBook Pro",
            recipientDeviceId: recipientId,
            pairingSecretHex: secret,
            packageVersion: 1,
            transferBatchId: "batch-ac1-v1"
        )
        // Wire envelope must not expose plaintext titles or secrets in ciphertext
        let wireJSON = String(decoding: try JSONEncoder().encode(envelope), as: UTF8.self)
        XCTAssertFalse(wireJSON.contains("MacBook Pro 14（合成）"), "Plaintext entry title must be encrypted on the wire")
        XCTAssertFalse(wireJSON.contains("sleep_hours"))
        XCTAssertFalse(wireJSON.contains("card_last4"))

        let preview = try store.stageIncomingEnvelope(envelope)
        XCTAssertEqual(preview.header.categoryKey, "device")
        XCTAssertEqual(preview.header.allowedFields, allowedFields.sorted())
        XCTAssertEqual(preview.package.entries.count, 2)
        // Before explicit user confirmation, SQLite space_sources MUST remain empty!
        XCTAssertEqual(try store.fetchSources().count, 0, "Preview must NOT write rows before explicit approval")

        // 3. Explicit user approval persists ONLY device entries
        let outcome = try store.confirmPendingExchange(preview)
        guard case .applied(let sourceId, let batchId, let version, let entryCount, let replaced) = outcome else {
            return XCTFail("Expected .applied outcome, got \(outcome)")
        }
        XCTAssertEqual(batchId, "batch-ac1-v1")
        XCTAssertEqual(version, 1)
        XCTAssertEqual(entryCount, 2)
        XCTAssertFalse(replaced)

        // Cold restart read-back
        let reopened = try makeStore()
        let entries = try reopened.fetchEntries(sourceId: sourceId)
        XCTAssertEqual(entries.count, 2)
        XCTAssertTrue(entries.allSatisfy { $0.categoryKey == "device" })
        for entry in entries {
            XCTAssertTrue(Set(entry.values.keys).isSubset(of: Set(allowedFields)))
            XCTAssertNil(entry.values["internal_secret_tag"])
            XCTAssertNil(entry.values["sleep_hours"])
            XCTAssertNil(entry.values["amount_cents"])
        }
        XCTAssertEqual(try reopened.searchSourceEntries(query: "睡眠").count, 0)
        XCTAssertEqual(try reopened.searchSourceEntries(query: "账单").count, 0)
        XCTAssertEqual(try reopened.searchSourceEntries(query: "MacBook").count, 1)
    }

    func testAC1_ReceiverRejectsAdversarialSmuggledMultiCategoryOrDisallowedFieldEnvelope() throws {
        let store = try makeStore()
        let secret = PairedExchangeProtocol.generatePairingSecretHex()
        let recipientId = "iphone-synth-owner"
        let peerId = "mac-synth-adversarial"

        _ = try store.pairDevice(
            peerDeviceId: peerId,
            displayName: "测试 Mac",
            recipientDeviceId: recipientId,
            pairingSecretHex: secret
        )

        // Build a valid PA-03 package containing TWO categories (device + health) and try to smuggle it under categoryKey="device"
        let obs = "2026-12-26T04:34:00Z"
        let devValues: [String: PackageValue] = ["model": .string("M4")]
        let healthValues: [String: PackageValue] = ["sleep_hours": .string("7.0h")]
        let devFP = spaceSHA256Hex("dev-1")
        let healthFP = spaceSHA256Hex("health-1")
        let fpPayload = PackageValue.object([
            "entry_count": .int(2),
            "entries": .array([
                .object(["category_key": .string("device"), "created": .string(obs), "fingerprint": .string(devFP), "id": .string("d1"), "phase": .string("doing"), "space_id": .string("s1"), "status": .string("在用"), "title": .string("Mac"), "updated": .string(obs), "values": .object(devValues)]),
                .object(["category_key": .string("health"), "created": .string(obs), "fingerprint": .string(healthFP), "id": .string("h1"), "phase": .string("done"), "space_id": .string("s1"), "status": .string("已记"), "title": .string("睡眠"), "updated": .string(obs), "values": .object(healthValues)])
            ]),
            "observed_at": .string(obs),
            "source_instance": .string("paired-mac/adv"),
            "space_id": .string("s1")
        ])
        let contentFP = spaceSHA256Hex(fpPayload.canonicalJSONString())
        let root = PackageValue.object([
            "package_version": .int(1),
            "kind": .string(SpacePackage.expectedKind),
            "source_instance": .string("paired-mac/adv"),
            "space": .object(["id": .string("s1"), "name": .string("合成")]),
            "observed_at": .string(obs),
            "scope": .object([
                "complete": .bool(true),
                "categories": .array([
                    .object(["space_id": .string("s1"), "category_key": .string("device"), "category_name": .string("设备"), "kind": .string("business"), "fields": .array([.string("model")])]),
                    .object(["space_id": .string("s1"), "category_key": .string("health"), "category_name": .string("健康"), "kind": .string("business"), "fields": .array([.string("sleep_hours")])])
                ])
            ]),
            "entry_count": .int(2),
            "content_fingerprint": .string(contentFP),
            "entries": .array([
                .object(["id": .string("d1"), "space_id": .string("s1"), "category_key": .string("device"), "title": .string("Mac"), "status": .string("在用"), "phase": .string("doing"), "values": .object(devValues), "created": .string(obs), "updated": .string(obs), "fingerprint": .string(devFP), "observed_at": .string(obs)]),
                .object(["id": .string("h1"), "space_id": .string("s1"), "category_key": .string("health"), "title": .string("睡眠"), "status": .string("已记"), "phase": .string("done"), "values": .object(healthValues), "created": .string(obs), "updated": .string(obs), "fingerprint": .string(healthFP), "observed_at": .string(obs)])
            ])
        ])
        let smuggledEnv = try PairedExchangeProtocol.sealRawPackageData(
            Data(root.canonicalJSONString().utf8),
            categoryKey: "device",
            categoryName: "数码设备",
            allowedFields: ["model"],
            entryCount: 2,
            observedAt: obs,
            senderDeviceId: peerId,
            senderDisplayName: "测试 Mac",
            recipientDeviceId: recipientId,
            pairingSecretHex: secret,
            packageVersion: 1,
            transferBatchId: "batch-smuggle-multi"
        )

        XCTAssertThrowsError(try store.stageIncomingEnvelope(smuggledEnv)) { error in
            XCTAssertEqual(error as? PairedExchangeError, .multipleCategoriesDisallowed(2))
        }
        XCTAssertEqual(try store.fetchSources().count, 0)
    }

    // MARK: - AC2: Real Loopback Interrupted Transfer Preserves v1, Same-Batch Retry Dedups, Older Version Rejected, Fault Rollback

    @MainActor
    func testAC2_LoopbackInterruptedTransferPreservesV1SameBatchRetryDedupsAndDowngradeRejected() throws {
        let store = try makeStore(fileName: "ac2.sqlite")
        let secret = PairedExchangeProtocol.generatePairingSecretHex()
        let peerId = "mac-ac2-01"
        let vm = PairedExchangeViewModel(
            store: store,
            clock: makeClock(),
            localRecipientDeviceId: "iphone-ac2-owner"
        )
        XCTAssertNotNil(vm.pairMac(peerDeviceId: peerId, displayName: "工作室 Mac", pairingSecretHex: secret))
        let port = try XCTUnwrap(vm.startLoopbackListener(port: 0))
        defer { vm.stopLoopbackListener() }

        let allowedFields = ["model", "note", "purchased_on", "serial"]

        // 1. Apply v1 (2 devices) over real 127.0.0.1 loopback transport
        let v1Dataset = makeMultiCategorySyntheticDataset(
            observedAt: "2026-12-26T04:00:00Z",
            deviceTitles: ["MacBook Pro v1", "iPad Pro v1"]
        )
        let envV1 = try PairedExchangeProtocol.sealEnvelope(
            dataset: v1Dataset,
            selectedCategoryKey: "device",
            allowedFields: allowedFields,
            senderDeviceId: peerId,
            senderDisplayName: "工作室 Mac",
            recipientDeviceId: vm.localRecipientDeviceId,
            pairingSecretHex: secret,
            packageVersion: 1,
            transferBatchId: "batch-ac2-v1"
        )
        let ackV1 = try PairedExchangeLoopbackClient.sendEnvelope(envV1, host: "127.0.0.1", port: port)
        XCTAssertEqual(ackV1.status, "staged_for_approval")
        waitUntil(timeout: 2.0) { vm.pendingPreview?.header.transferBatchId == "batch-ac2-v1" }
        guard case .applied(let sourceId, _, 1, 2, false) = vm.confirmPendingPreview() else {
            return XCTFail("Expected v1 applied")
        }
        XCTAssertEqual(try store.fetchEntries(sourceId: sourceId).map(\.title), ["MacBook Pro v1", "iPad Pro v1"])

        // 2. Send v2 (3 devices) WITH MID-STREAM TRUNCATION (interrupted transfer!)
        let v2Dataset = makeMultiCategorySyntheticDataset(
            observedAt: "2026-12-26T05:00:00Z",
            deviceTitles: ["MacBook Pro v2", "iPad Pro v2", "Mac mini v2"]
        )
        let envV2 = try PairedExchangeProtocol.sealEnvelope(
            dataset: v2Dataset,
            selectedCategoryKey: "device",
            allowedFields: allowedFields,
            senderDeviceId: peerId,
            senderDisplayName: "工作室 Mac",
            recipientDeviceId: vm.localRecipientDeviceId,
            pairingSecretHex: secret,
            packageVersion: 2,
            transferBatchId: "batch-ac2-v2"
        )
        let truncatedAck = try? PairedExchangeLoopbackClient.sendEnvelope(
            envV2,
            host: "127.0.0.1",
            port: port,
            truncateAfterBytes: 42
        )
        if let truncatedAck {
            XCTAssertEqual(truncatedAck.status, "interrupted")
        }
        waitUntil(timeout: 2.0) { vm.errorMessage != nil }
        XCTAssertNil(vm.pendingPreview)
        // v1 MUST remain 100% intact after interrupted v2!
        XCTAssertEqual(try store.fetchEntries(sourceId: sourceId).map(\.title), ["MacBook Pro v1", "iPad Pro v1"])

        // 3. Retry the EXACT SAME batch-ac2-v2 cleanly -> completes ONCE with 3 rows (0 duplicates!)
        let ackV2 = try PairedExchangeLoopbackClient.sendEnvelope(envV2, host: "127.0.0.1", port: port)
        XCTAssertEqual(ackV2.status, "staged_for_approval")
        waitUntil(timeout: 2.0) { vm.pendingPreview?.header.transferBatchId == "batch-ac2-v2" }
        guard case .applied(_, "batch-ac2-v2", 2, 3, true) = vm.confirmPendingPreview() else {
            return XCTFail("Expected v2 applied on retry")
        }
        XCTAssertEqual(try store.fetchEntries(sourceId: sourceId).count, 3)

        // 4. Replaying the exact same already-applied batch-ac2-v2 is idempotent -> 0 duplicate rows!
        let replayAck = try PairedExchangeLoopbackClient.sendEnvelope(envV2, host: "127.0.0.1", port: port)
        XCTAssertEqual(replayAck.status, "duplicate_staged")
        waitUntil(timeout: 2.0) { vm.pendingPreview?.isDuplicateAlreadyApplied == true }
        guard case .duplicateIgnored(_, "batch-ac2-v2", 2, 3) = vm.confirmPendingPreview() else {
            return XCTFail("Expected duplicateIgnored on replay")
        }
        XCTAssertEqual(try store.fetchEntries(sourceId: sourceId).count, 3)
        XCTAssertEqual(try store.fetchPairedExchangeTransfers(peerDeviceId: peerId).count, 2)

        // 5. Downgrade attempt: send a NEW batch carrying older packageVersion=1 after v2 -> REJECTED, v2 stays intact!
        let envDowngrade = try PairedExchangeProtocol.sealEnvelope(
            dataset: v1Dataset,
            selectedCategoryKey: "device",
            allowedFields: allowedFields,
            senderDeviceId: peerId,
            senderDisplayName: "工作室 Mac",
            recipientDeviceId: vm.localRecipientDeviceId,
            pairingSecretHex: secret,
            packageVersion: 1,
            transferBatchId: "batch-ac2-downgrade-v1"
        )
        let downgradeAck = try PairedExchangeLoopbackClient.sendEnvelope(envDowngrade, host: "127.0.0.1", port: port)
        XCTAssertEqual(downgradeAck.status, "rejected")
        XCTAssertEqual(downgradeAck.code, "version_downgrade")
        XCTAssertEqual(try store.fetchEntries(sourceId: sourceId).map(\.title), ["MacBook Pro v2", "iPad Pro v2", "Mac mini v2"])
    }

    func testAC2_WriteFaultInjectorRollsBackAtomicallyPreservingPreviousVersion() throws {
        let storeFile = "ac2-fault.sqlite"
        let cleanStore = try makeStore(fileName: storeFile)
        let secret = PairedExchangeProtocol.generatePairingSecretHex()
        _ = try cleanStore.pairDevice(
            peerDeviceId: "mac-fault",
            displayName: "测试 Mac",
            recipientDeviceId: "iphone-fault",
            pairingSecretHex: secret
        )

        let v1 = try PairedExchangeProtocol.sealEnvelope(
            dataset: makeMultiCategorySyntheticDataset(observedAt: "2026-12-26T04:00:00Z", deviceTitles: ["旧版设备 A"]),
            selectedCategoryKey: "device",
            allowedFields: ["model"],
            senderDeviceId: "mac-fault",
            senderDisplayName: "测试 Mac",
            recipientDeviceId: "iphone-fault",
            pairingSecretHex: secret,
            packageVersion: 1,
            transferBatchId: "fault-v1"
        )
        let p1 = try cleanStore.stageIncomingEnvelope(v1)
        guard case .applied(let sourceId, _, _, _, _) = try cleanStore.confirmPendingExchange(p1) else {
            return XCTFail("Expected v1 applied")
        }

        // Open failing store with 1 armed write fault and attempt v2
        let faultStore = try makeStore(fileName: storeFile, faultInjector: WriteFaultInjector(remainingFailures: 1))
        let v2 = try PairedExchangeProtocol.sealEnvelope(
            dataset: makeMultiCategorySyntheticDataset(observedAt: "2026-12-26T05:00:00Z", deviceTitles: ["新版设备 B", "新版设备 C"]),
            selectedCategoryKey: "device",
            allowedFields: ["model"],
            senderDeviceId: "mac-fault",
            senderDisplayName: "测试 Mac",
            recipientDeviceId: "iphone-fault",
            pairingSecretHex: secret,
            packageVersion: 2,
            transferBatchId: "fault-v2"
        )
        let p2 = try faultStore.stageIncomingEnvelope(v2)
        XCTAssertThrowsError(try faultStore.confirmPendingExchange(p2))

        // Previous v1 entries and transfer history MUST remain untouched; retry on same batch succeeds!
        XCTAssertEqual(try cleanStore.fetchEntries(sourceId: sourceId).map(\.title), ["旧版设备 A"])
        XCTAssertEqual(try cleanStore.fetchPairedExchangeTransfers(peerDeviceId: "mac-fault").count, 1)

        // Retry v2 now that fault was consumed -> atomic success!
        let retryOutcome = try faultStore.confirmPendingExchange(p2)
        guard case .applied(_, "fault-v2", 2, 2, true) = retryOutcome else {
            return XCTFail("Expected v2 applied on retry after rollback")
        }
        XCTAssertEqual(try cleanStore.fetchEntries(sourceId: sourceId).map(\.title), ["新版设备 B", "新版设备 C"])
    }

    // MARK: - AC3: Disconnect/Revoke Wipes Local Cache & Key, Rejects Future Transfers, Shows Offline No-Remote-Wipe Notice

    func testAC3_DisconnectRevokesKeyClearsCacheRejectsFutureTransfersAndStatesNoRemoteWipe() throws {
        let storeFile = "ac3.sqlite"
        let store = try makeStore(fileName: storeFile)
        let secret = PairedExchangeProtocol.generatePairingSecretHex()
        let peerId = "mac-ac3-01"
        let recipientId = "iphone-ac3-owner"

        _ = try store.pairDevice(
            peerDeviceId: peerId,
            displayName: "家用 Mac Studio",
            recipientDeviceId: recipientId,
            pairingSecretHex: secret
        )
        let env1 = try PairedExchangeProtocol.sealEnvelope(
            dataset: makeMultiCategorySyntheticDataset(),
            selectedCategoryKey: "device",
            allowedFields: ["model", "serial"],
            senderDeviceId: peerId,
            senderDisplayName: "家用 Mac Studio",
            recipientDeviceId: recipientId,
            pairingSecretHex: secret,
            packageVersion: 1,
            transferBatchId: "batch-ac3-v1"
        )
        let preview1 = try store.stageIncomingEnvelope(env1)
        _ = try store.confirmPendingExchange(preview1)
        XCTAssertEqual(try store.fetchSources().count, 1)
        XCTAssertEqual(try store.searchSourceEntries(query: "MacBook").count, 1)

        // Disconnect / revoke paired Mac
        let receipt = try store.disconnectPairedDevice(peerDeviceId: peerId)
        XCTAssertEqual(receipt.clearedSourceIds.count, 1)
        XCTAssertEqual(receipt.clearedEntryCount, 2)
        XCTAssertEqual(receipt.notice, PairedDeviceDisconnectReceipt.offlineNoRemoteWipeNotice)
        XCTAssertTrue(receipt.notice.contains("无法远程擦除 Mac 上的原有数据"))

        // Cold restart verifies local cache is 0 and device stays revoked with persisted notice
        let reopened = try makeStore(fileName: storeFile)
        XCTAssertEqual(try reopened.fetchSources().count, 0)
        XCTAssertEqual(try reopened.searchSourceEntries(query: "MacBook").count, 0)
        let revokedDevice = try XCTUnwrap(try reopened.fetchPairedDevice(peerDeviceId: peerId))
        XCTAssertEqual(revokedDevice.state, .revoked)
        XCTAssertEqual(revokedDevice.revocationNotice, PairedDeviceDisconnectReceipt.offlineNoRemoteWipeNotice)

        // Future transfer attempt from the revoked Mac MUST fail immediately with 0 rows written!
        let env2 = try PairedExchangeProtocol.sealEnvelope(
            dataset: makeMultiCategorySyntheticDataset(observedAt: "2026-12-26T06:00:00Z"),
            selectedCategoryKey: "device",
            allowedFields: ["model", "serial"],
            senderDeviceId: peerId,
            senderDisplayName: "家用 Mac Studio",
            recipientDeviceId: recipientId,
            pairingSecretHex: secret,
            packageVersion: 2,
            transferBatchId: "batch-ac3-v2-after-revoke"
        )
        XCTAssertThrowsError(try reopened.stageIncomingEnvelope(env2)) { error in
            XCTAssertEqual(error as? PairedExchangeError, .deviceRevoked(peerId))
        }
        XCTAssertEqual(try reopened.fetchSources().count, 0)
    }

    // MARK: - Rollback Switch, Public Network Guard, PA-21 Privacy & Free-Exploration Counterexample

    func testRollbackSwitchDisablesPairedExchangeWhileKeepingManualPA03ImportFunctional() throws {
        let storeFile = "rollback-switch.sqlite"
        let store = try makeStore(fileName: storeFile)
        let secret = PairedExchangeProtocol.generatePairingSecretHex()
        _ = try store.pairDevice(
            peerDeviceId: "mac-rb",
            displayName: "测试 Mac",
            recipientDeviceId: "iphone-rb",
            pairingSecretHex: secret
        )

        XCTAssertTrue(try store.isPairedExchangeEnabled())
        try store.setPairedExchangeEnabled(false)

        // Survives cold restart
        let reopened = try makeStore(fileName: storeFile)
        XCTAssertFalse(try reopened.isPairedExchangeEnabled())

        let env = try PairedExchangeProtocol.sealEnvelope(
            dataset: makeMultiCategorySyntheticDataset(),
            selectedCategoryKey: "device",
            allowedFields: ["model"],
            senderDeviceId: "mac-rb",
            senderDisplayName: "测试 Mac",
            recipientDeviceId: "iphone-rb",
            pairingSecretHex: secret,
            packageVersion: 1,
            transferBatchId: "rb-v1"
        )
        XCTAssertThrowsError(try reopened.stageIncomingEnvelope(env)) { error in
            XCTAssertEqual(error as? PairedExchangeError, .featureDisabled)
        }

        // Manual PA-03 synthetic package import remains 100% functional!
        let manualPkgData = try PairedExchangeProtocol.prepareSingleCategoryPackageData(
            from: makeMultiCategorySyntheticDataset(),
            selectedCategoryKey: "device",
            allowedFields: ["model", "serial"]
        )
        let manualPkg = try SpacePackageValidator.parse(manualPkgData)
        let manualOutcome = try reopened.applyPackage(manualPkg)
        guard case .imported(_, 2, false) = manualOutcome else {
            return XCTFail("Manual PA-03 import must stay 100% functional when paired exchange is disabled")
        }
    }

    func testPublicNetworkHostRefusedAndPA21ExportNeverLeaksPairingSecretOrExternalData() throws {
        // 1. Out of Scope: public network host refused BEFORE opening any socket
        XCTAssertFalse(PairedExchangeProtocol.isStrictLoopbackHost("api.example.com"))
        XCTAssertFalse(PairedExchangeProtocol.isStrictLoopbackHost("8.8.8.8"))
        XCTAssertTrue(PairedExchangeProtocol.isStrictLoopbackHost("127.0.0.1"))
        XCTAssertTrue(PairedExchangeProtocol.isStrictLoopbackHost("::1"))

        XCTAssertThrowsError(
            try PairedExchangeLoopbackClient.sendRawFrame(Data("{}".utf8), host: "api.example.com", port: 8443)
        ) { error in
            XCTAssertEqual(error as? PairedExchangeError, .publicNetworkDisallowed("api.example.com"))
        }

        // 2. PA-21 Privacy Completeness: metadata-only export NEVER leaks pairingSecretHex or verificationCode!
        let store = try makeStore(fileName: "pa21-pa24.sqlite")
        let secret = "deadbeef00112233445566778899aabbccddeeff00112233445566778899aabb"
        let device = try store.pairDevice(
            peerDeviceId: "mac-privacy",
            displayName: "隐私测试 Mac",
            recipientDeviceId: "iphone-privacy",
            pairingSecretHex: secret
        )
        let env = try PairedExchangeProtocol.sealEnvelope(
            dataset: makeMultiCategorySyntheticDataset(),
            selectedCategoryKey: "device",
            allowedFields: ["model"],
            senderDeviceId: "mac-privacy",
            senderDisplayName: "隐私测试 Mac",
            recipientDeviceId: "iphone-privacy",
            pairingSecretHex: secret,
            packageVersion: 1,
            transferBatchId: "priv-v1"
        )
        _ = try store.confirmPendingExchange(try store.stageIncomingEnvelope(env))

        let exportPayload = try store.encodePersonalArchiveExportJSON()
        let rawExport = String(decoding: exportPayload.data, as: UTF8.self)
        XCTAssertTrue(rawExport.contains("隐私测试 Mac"))
        XCTAssertFalse(rawExport.contains(secret), "Pairing secret MUST NEVER appear in personal export")
        XCTAssertFalse(rawExport.contains(device.verificationCode), "Verification code must not appear in personal export")
        XCTAssertFalse(rawExport.contains("MacBook Pro 14（合成）"), "External paired device entries must not appear in personal export")
        XCTAssertEqual(exportPayload.archive.pairedExchangeDevices.count, 1)
        XCTAssertTrue(exportPayload.archive.registeredModules.contains { $0.id == "paired_exchange_devices" })
        XCTAssertTrue(exportPayload.archive.registeredModules.contains { $0.id == "paired_exchange_transfers" })

        // Selective .importedSourcesAndCaches wipe clears paired devices & transfers without FK errors
        let wipeReceipt = try store.confirmDeletion(scope: .importedSourcesAndCaches, shareQueue: nil)
        XCTAssertGreaterThan(wipeReceipt.totalClearedCount, 0)
        XCTAssertEqual(try store.fetchPairedDevices().count, 0)
        XCTAssertEqual(try store.fetchPairedExchangeTransfers().count, 0)
        XCTAssertEqual(try store.fetchSources().count, 0)
    }

    func testFreeExploration_TamperedCiphertextRecipientMismatchAndBooksCategoryCounterexample() throws {
        let store = try makeStore(fileName: "explore.sqlite")
        let secret = PairedExchangeProtocol.generatePairingSecretHex()
        _ = try store.pairDevice(
            peerDeviceId: "mac-explore",
            displayName: "探索 Mac",
            recipientDeviceId: "iphone-owner-A",
            pairingSecretHex: secret
        )

        // Different synthetic input: CJK + emoji books category alongside finance
        let booksDataset = PairedExchangeDataset(
            sourceInstance: "paired-mac/pa24/books-explore",
            spaceId: "reading-synth",
            spaceName: "合成阅读书架",
            observedAt: "2026-12-26T08:00:00Z",
            categories: [
                PairedExchangeDatasetCategory(categoryKey: "book", categoryName: "书籍", fields: ["author", "note"]),
                PairedExchangeDatasetCategory(categoryKey: "finance", categoryName: "账单", fields: ["amount_cents"])
            ],
            entries: [
                PairedExchangeDatasetEntry(
                    id: "bk-01",
                    categoryKey: "book",
                    title: "设计心理学 📚",
                    status: "在读",
                    phase: "doing",
                    values: ["author": .string("唐·诺曼"), "note": .string("第 3 章很好读")],
                    created: "2026-12-26T08:00:00Z",
                    updated: "2026-12-26T08:00:00Z"
                ),
                PairedExchangeDatasetEntry(
                    id: "fin-99",
                    categoryKey: "finance",
                    title: "私密消费",
                    status: "已入账",
                    phase: "done",
                    values: ["amount_cents": .int(55000)],
                    created: "2026-12-26T08:00:00Z",
                    updated: "2026-12-26T08:00:00Z"
                )
            ]
        )

        // 1. Recipient mismatch rejected ("so that only my phone receives it")
        let wrongRecipientEnv = try PairedExchangeProtocol.sealEnvelope(
            dataset: booksDataset,
            selectedCategoryKey: "book",
            allowedFields: ["author", "note"],
            senderDeviceId: "mac-explore",
            senderDisplayName: "探索 Mac",
            recipientDeviceId: "iphone-stranger-B",
            pairingSecretHex: secret,
            packageVersion: 1,
            transferBatchId: "exp-wrong-rcpt"
        )
        XCTAssertThrowsError(try store.stageIncomingEnvelope(wrongRecipientEnv)) { error in
            XCTAssertEqual(error as? PairedExchangeError, .recipientMismatch(expected: "iphone-owner-A", actual: "iphone-stranger-B"))
        }

        // 2. Tampered HMAC/ciphertext rejected
        let validBookEnv = try PairedExchangeProtocol.sealEnvelope(
            dataset: booksDataset,
            selectedCategoryKey: "book",
            allowedFields: ["author", "note"],
            senderDeviceId: "mac-explore",
            senderDisplayName: "探索 Mac",
            recipientDeviceId: "iphone-owner-A",
            pairingSecretHex: secret,
            packageVersion: 1,
            transferBatchId: "exp-book-v1"
        )
        let tamperedEnv = PairedExchangeEnvelope(
            header: validBookEnv.header,
            ciphertextBase64: validBookEnv.ciphertextBase64,
            tagBase64: validBookEnv.tagBase64,
            hmacHex: String(repeating: "0", count: 64)
        )
        XCTAssertThrowsError(try store.stageIncomingEnvelope(tamperedEnv)) { error in
            guard case PairedExchangeError.authenticationFailed = error else {
                return XCTFail("Expected authenticationFailed, got \(error)")
            }
        }

        // 3. Valid book envelope succeeds with zero finance leakage
        let preview = try store.stageIncomingEnvelope(validBookEnv)
        guard case .applied(let sourceId, _, 1, 1, false) = try store.confirmPendingExchange(preview) else {
            return XCTFail("Expected book applied")
        }
        let stored = try store.fetchEntries(sourceId: sourceId)
        XCTAssertEqual(stored.map(\.title), ["设计心理学 📚"])
        XCTAssertEqual(try store.searchSourceEntries(query: "私密消费").count, 0)
    }

    @MainActor
    private func waitUntil(timeout: TimeInterval, condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
    }
}
