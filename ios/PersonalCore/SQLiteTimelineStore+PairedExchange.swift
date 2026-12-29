import Foundation
import SQLite3

public protocol PairedExchangeStore: Sendable {
    func isPairedExchangeEnabled() throws -> Bool
    func setPairedExchangeEnabled(_ enabled: Bool) throws
    func pairDevice(
        peerDeviceId: String,
        displayName: String,
        recipientDeviceId: String,
        pairingSecretHex: String
    ) throws -> PairedExchangeDevice
    func fetchPairedDevices() throws -> [PairedExchangeDevice]
    func fetchPairedDevice(peerDeviceId: String) throws -> PairedExchangeDevice?
    func fetchPairedExchangeTransfers(peerDeviceId: String?) throws -> [PairedExchangeTransferRecord]
    func stageIncomingEnvelope(_ envelope: PairedExchangeEnvelope) throws -> PendingPairedExchangePreview
    func confirmPendingExchange(_ preview: PendingPairedExchangePreview) throws -> PairedExchangeApplyOutcome
    func disconnectPairedDevice(peerDeviceId: String) throws -> PairedDeviceDisconnectReceipt
}

extension SQLiteTimelineStore: PairedExchangeStore {
    /// Additive PA-24 tables: archives created by earlier tickets gain empty paired-exchange tables
    /// on open without altering any existing table or row.
    func createPairedExchangeTablesIfNeeded() throws {
        try exec("""
            CREATE TABLE IF NOT EXISTS paired_exchange_devices (
                peer_device_id TEXT PRIMARY KEY NOT NULL CHECK (length(trim(peer_device_id)) > 0),
                display_name TEXT NOT NULL CHECK (length(trim(display_name)) > 0),
                recipient_device_id TEXT NOT NULL CHECK (length(trim(recipient_device_id)) > 0),
                verification_code TEXT NOT NULL CHECK (length(trim(verification_code)) > 0),
                pairing_secret_hex TEXT,
                state TEXT NOT NULL CHECK (state IN ('active', 'revoked')),
                paired_at_ms INTEGER NOT NULL,
                revoked_at_ms INTEGER,
                revocation_notice TEXT,
                last_synced_at_ms INTEGER
            );
            CREATE TABLE IF NOT EXISTS paired_exchange_transfers (
                id TEXT PRIMARY KEY NOT NULL,
                transfer_batch_id TEXT NOT NULL,
                peer_device_id TEXT NOT NULL REFERENCES paired_exchange_devices(peer_device_id),
                category_key TEXT NOT NULL,
                category_name TEXT NOT NULL,
                allowed_fields_json TEXT NOT NULL,
                package_version INTEGER NOT NULL CHECK (package_version >= 1),
                source_id TEXT NOT NULL,
                entry_count INTEGER NOT NULL CHECK (entry_count >= 0),
                status TEXT NOT NULL CHECK (status IN ('applied', 'rejected_downgrade', 'rejected_revoked', 'failed_interrupted')),
                observed_at_text TEXT NOT NULL,
                completed_at_ms INTEGER NOT NULL,
                UNIQUE(peer_device_id, transfer_batch_id)
            );
            CREATE INDEX IF NOT EXISTS idx_paired_exchange_transfers_peer_cat
                ON paired_exchange_transfers(peer_device_id, category_key, package_version DESC);
            """)
    }

    public func isPairedExchangeEnabled() throws -> Bool {
        try lock.withLock {
            try isPairedExchangeEnabledLocked()
        }
    }

    func isPairedExchangeEnabledLocked() throws -> Bool {
        guard let db else { throw PairedExchangeError.storageFailed("Database closed") }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(
            db,
            "SELECT int_value FROM privacy_meta WHERE key = 'paired_exchange_enabled' LIMIT 1;",
            -1,
            &stmt,
            nil
        ) == SQLITE_OK, let stmt else {
            throw PairedExchangeError.storageFailed(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else {
            return false
        }
        return sqlite3_column_int64(stmt, 0) != 0
    }

    public func setPairedExchangeEnabled(_ enabled: Bool) throws {
        try lock.withLock {
            try withTransaction {
                try runStatement(
                    """
                    INSERT INTO privacy_meta (key, int_value) VALUES ('paired_exchange_enabled', ?)
                    ON CONFLICT(key) DO UPDATE SET int_value = excluded.int_value;
                    """
                ) { stmt in
                    sqlite3_bind_int64(stmt, 1, enabled ? 1 : 0)
                }
            }
            applyFileProtection()
        }
    }

    public func pairDevice(
        peerDeviceId: String,
        displayName: String,
        recipientDeviceId: String,
        pairingSecretHex: String
    ) throws -> PairedExchangeDevice {
        let trimmedPeer = peerDeviceId.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedRecipient = recipientDeviceId.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedSecret = pairingSecretHex.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        guard !trimmedPeer.isEmpty, !trimmedName.isEmpty, !trimmedRecipient.isEmpty else {
            throw PairedExchangeError.storageFailed("设备名称或标识不能为空")
        }
        guard let keyData = PairedExchangeProtocol.dataFromHex(normalizedSecret), keyData.count == 32 else {
            throw PairedExchangeError.invalidPairingSecret
        }

        let code = PairedExchangeProtocol.verificationCode(
            peerDeviceId: trimmedPeer,
            pairingSecretHex: normalizedSecret
        )

        return try lock.withLock {
            guard try isPairedExchangeEnabledLocked() else {
                throw PairedExchangeError.featureDisabled
            }
            let now = clock.now()
            let nowMs = Self.toEpochMs(now)
            try withTransaction {
                try runStatement(
                    """
                    INSERT INTO paired_exchange_devices (
                        peer_device_id, display_name, recipient_device_id, verification_code,
                        pairing_secret_hex, state, paired_at_ms, revoked_at_ms, revocation_notice, last_synced_at_ms
                    )
                    VALUES (?, ?, ?, ?, ?, 'active', ?, NULL, NULL, NULL)
                    ON CONFLICT(peer_device_id) DO UPDATE SET
                        display_name = excluded.display_name,
                        recipient_device_id = excluded.recipient_device_id,
                        verification_code = excluded.verification_code,
                        pairing_secret_hex = excluded.pairing_secret_hex,
                        state = 'active',
                        paired_at_ms = excluded.paired_at_ms,
                        revoked_at_ms = NULL,
                        revocation_notice = NULL,
                        last_synced_at_ms = NULL;
                    """
                ) { stmt in
                    sqlite3_bind_text(stmt, 1, trimmedPeer, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 2, trimmedName, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 3, trimmedRecipient, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 4, code, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 5, normalizedSecret, -1, sqliteTransient)
                    sqlite3_bind_int64(stmt, 6, nowMs)
                }
                // Clear prior transfer history for this peer on fresh/re-pairing so fresh v1
                // transfers and re-sent batches are never blocked by stale history.
                try runStatement("DELETE FROM paired_exchange_transfers WHERE peer_device_id = ?;") { stmt in
                    sqlite3_bind_text(stmt, 1, trimmedPeer, -1, sqliteTransient)
                }
                if faultInjector.consumeFailureIfArmed() {
                    throw PairedExchangeError.storageFailed("保存配对信息失败（模拟故障）")
                }
            }
            applyFileProtection()
            return PairedExchangeDevice(
                peerDeviceId: trimmedPeer,
                displayName: trimmedName,
                recipientDeviceId: trimmedRecipient,
                verificationCode: code,
                state: .active,
                pairedAt: now,
                revokedAt: nil,
                revocationNotice: nil,
                lastSyncedAt: nil
            )
        }
    }

    public func fetchPairedDevices() throws -> [PairedExchangeDevice] {
        try lock.withLock {
            try queryPairedDevicesLocked(peerDeviceId: nil)
        }
    }

    public func fetchPairedDevice(peerDeviceId: String) throws -> PairedExchangeDevice? {
        try lock.withLock {
            try queryPairedDevicesLocked(peerDeviceId: peerDeviceId).first
        }
    }

    public func fetchPairedExchangeTransfers(peerDeviceId: String? = nil) throws -> [PairedExchangeTransferRecord] {
        try lock.withLock {
            guard let db else { throw PairedExchangeError.storageFailed("Database closed") }
            let sql: String
            if peerDeviceId != nil {
                sql = """
                    SELECT id, transfer_batch_id, peer_device_id, category_key, category_name,
                           allowed_fields_json, package_version, source_id, entry_count, status,
                           observed_at_text, completed_at_ms
                    FROM paired_exchange_transfers
                    WHERE peer_device_id = ?
                    ORDER BY completed_at_ms DESC, package_version DESC;
                    """
            } else {
                sql = """
                    SELECT id, transfer_batch_id, peer_device_id, category_key, category_name,
                           allowed_fields_json, package_version, source_id, entry_count, status,
                           observed_at_text, completed_at_ms
                    FROM paired_exchange_transfers
                    ORDER BY completed_at_ms DESC, package_version DESC;
                    """
            }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw PairedExchangeError.storageFailed(lastErrorMessage())
            }
            defer { sqlite3_finalize(stmt) }
            if let peerDeviceId {
                sqlite3_bind_text(stmt, 1, peerDeviceId, -1, sqliteTransient)
            }
            var out: [PairedExchangeTransferRecord] = []
            while true {
                let step = sqlite3_step(stmt)
                if step == SQLITE_ROW {
                    guard let id = columnText(stmt, 0),
                          let batchId = columnText(stmt, 1),
                          let peerId = columnText(stmt, 2),
                          let categoryKey = columnText(stmt, 3),
                          let categoryName = columnText(stmt, 4),
                          let fieldsJSON = columnText(stmt, 5),
                          let sourceId = columnText(stmt, 7),
                          let statusRaw = columnText(stmt, 9),
                          let status = PairedExchangeTransferStatus(rawValue: statusRaw),
                          let observedAt = columnText(stmt, 10) else {
                        continue
                    }
                    let fields = (try? JSONDecoder().decode([String].self, from: Data(fieldsJSON.utf8))) ?? []
                    out.append(PairedExchangeTransferRecord(
                        id: id,
                        transferBatchId: batchId,
                        peerDeviceId: peerId,
                        categoryKey: categoryKey,
                        categoryName: categoryName,
                        allowedFields: fields,
                        packageVersion: Int(sqlite3_column_int64(stmt, 6)),
                        sourceId: sourceId,
                        entryCount: Int(sqlite3_column_int64(stmt, 8)),
                        status: status,
                        observedAt: observedAt,
                        completedAt: Self.fromEpochMs(sqlite3_column_int64(stmt, 11))
                    ))
                } else if step == SQLITE_DONE {
                    break
                } else {
                    throw PairedExchangeError.storageFailed(lastErrorMessage())
                }
            }
            return out
        }
    }

    public func stageIncomingEnvelope(_ envelope: PairedExchangeEnvelope) throws -> PendingPairedExchangePreview {
        try lock.withLock {
            guard try isPairedExchangeEnabledLocked() else {
                throw PairedExchangeError.featureDisabled
            }
            let header = envelope.header
            guard let credentials = try queryPairedDeviceCredentialsLocked(peerDeviceId: header.senderDeviceId) else {
                throw PairedExchangeError.unpairedOrUnknownDevice(header.senderDeviceId)
            }
            guard credentials.state == .active, let secretHex = credentials.pairingSecretHex else {
                throw PairedExchangeError.deviceRevoked(header.senderDeviceId)
            }

            let package = try PairedExchangeProtocol.openAndValidateEnvelope(
                envelope,
                expectedRecipientDeviceId: credentials.recipientDeviceId,
                pairingSecretHex: secretHex
            )

            let alreadyApplied = try isTransferBatchAppliedLocked(
                peerDeviceId: header.senderDeviceId,
                transferBatchId: header.transferBatchId
            )
            let latestVersion = try latestAppliedPackageVersionLocked(
                peerDeviceId: header.senderDeviceId,
                categoryKey: header.categoryKey
            )
            let latestObservedAt = try latestObservedAtForPeerCategoryLocked(
                peerDeviceId: header.senderDeviceId,
                categoryKey: header.categoryKey
            )
            let incomingObservedAtMs = Self.toEpochMs(package.observedAtDate)
            if !alreadyApplied {
                if let latestVersion, header.packageVersion < latestVersion {
                    throw PairedExchangeError.versionDowngradeRejected(
                        incomingVersion: header.packageVersion,
                        currentVersion: latestVersion
                    )
                }
                if let latestObservedAt, incomingObservedAtMs < latestObservedAt.ms {
                    throw PairedExchangeError.observedAtDowngradeRejected(
                        incomingObservedAt: package.observedAt,
                        currentObservedAt: latestObservedAt.text
                    )
                }
            }

            return PendingPairedExchangePreview(
                header: header,
                package: package,
                trustedSenderDisplayName: credentials.displayName,
                currentAppliedVersion: latestVersion,
                isDuplicateAlreadyApplied: alreadyApplied
            )
        }
    }

    public func confirmPendingExchange(_ preview: PendingPairedExchangePreview) throws -> PairedExchangeApplyOutcome {
        try lock.withLock {
            guard try isPairedExchangeEnabledLocked() else {
                throw PairedExchangeError.featureDisabled
            }
            let header = preview.header
            let package = preview.package
            guard let credentials = try queryPairedDeviceCredentialsLocked(peerDeviceId: header.senderDeviceId) else {
                throw PairedExchangeError.unpairedOrUnknownDevice(header.senderDeviceId)
            }
            guard credentials.state == .active, credentials.pairingSecretHex != nil else {
                throw PairedExchangeError.deviceRevoked(header.senderDeviceId)
            }
            guard header.recipientDeviceId == credentials.recipientDeviceId else {
                throw PairedExchangeError.recipientMismatch(
                    expected: credentials.recipientDeviceId,
                    actual: header.recipientDeviceId
                )
            }

            if try isTransferBatchAppliedLocked(
                peerDeviceId: header.senderDeviceId,
                transferBatchId: header.transferBatchId
            ) {
                return .duplicateIgnored(
                    sourceId: package.sourceId,
                    transferBatchId: header.transferBatchId,
                    packageVersion: header.packageVersion,
                    entryCount: package.entries.count
                )
            }

            let nowMs = Self.toEpochMs(clock.now())
            let observedAtMs = Self.toEpochMs(package.observedAtDate)

            if let latestVersion = try latestAppliedPackageVersionLocked(
                peerDeviceId: header.senderDeviceId,
                categoryKey: header.categoryKey
            ), header.packageVersion < latestVersion {
                throw PairedExchangeError.versionDowngradeRejected(
                    incomingVersion: header.packageVersion,
                    currentVersion: latestVersion
                )
            }
            if let latestObservedAt = try latestObservedAtForPeerCategoryLocked(
                peerDeviceId: header.senderDeviceId,
                categoryKey: header.categoryKey
            ), observedAtMs < latestObservedAt.ms {
                throw PairedExchangeError.observedAtDowngradeRejected(
                    incomingObservedAt: package.observedAt,
                    currentObservedAt: latestObservedAt.text
                )
            }

            let categoriesJSON = String(decoding: try JSONEncoder().encode(package.categories), as: UTF8.self)
            let allowedFieldsJSON = String(decoding: try JSONEncoder().encode(header.allowedFields.sorted()), as: UTF8.self)

            var categoryNames: [String: String] = [:]
            for category in package.categories {
                categoryNames[category.categoryKey] = category.categoryName
            }

            let priorSources = try queryPriorSourcesForPeerCategoryLocked(
                peerDeviceId: header.senderDeviceId,
                categoryKey: header.categoryKey,
                includingSourceId: package.sourceId
            )
            let replacedExisting = !priorSources.isEmpty
            let contentChanged = priorSources.contains {
                $0.id != package.sourceId || $0.contentFingerprint != package.contentFingerprint
            }
            let sourceIdsToDelete = Array(Set(priorSources.map(\.id)).union([package.sourceId])).sorted()
            let sourceIdsToReconcile = Array(Set(priorSources.map(\.id)).union([package.sourceId])).sorted()

            try withTransaction {
                try deleteSourceRows(ids: sourceIdsToDelete)
                try runStatement(
                    """
                    INSERT INTO space_sources (
                        id, source_instance, space_id, space_name, observed_at_text, observed_at_ms,
                        scope_id, categories_json, content_fingerprint, entry_count, is_stale, stale_reason, imported_at_ms
                    )
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0, NULL, ?);
                    """
                ) { stmt in
                    sqlite3_bind_text(stmt, 1, package.sourceId, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 2, package.sourceInstance, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 3, package.spaceId, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 4, package.spaceName, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 5, package.observedAt, -1, sqliteTransient)
                    sqlite3_bind_int64(stmt, 6, observedAtMs)
                    sqlite3_bind_text(stmt, 7, package.scopeId, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 8, categoriesJSON, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 9, package.contentFingerprint, -1, sqliteTransient)
                    sqlite3_bind_int64(stmt, 10, Int64(package.entries.count))
                    sqlite3_bind_int64(stmt, 11, nowMs)
                }

                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys]
                for (index, entry) in package.entries.enumerated() {
                    let valuesData = try encoder.encode(entry.values)
                    let valuesJSON = String(decoding: valuesData, as: UTF8.self)
                    let categoryName = categoryNames[entry.categoryKey] ?? entry.categoryKey
                    try runStatement(
                        """
                        INSERT INTO space_entries (
                            source_id, entry_id, category_key, category_name, title, status, phase,
                            values_json, fingerprint, observed_at_text, seq
                        )
                        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
                        """
                    ) { stmt in
                        sqlite3_bind_text(stmt, 1, package.sourceId, -1, sqliteTransient)
                        sqlite3_bind_text(stmt, 2, entry.id, -1, sqliteTransient)
                        sqlite3_bind_text(stmt, 3, entry.categoryKey, -1, sqliteTransient)
                        sqlite3_bind_text(stmt, 4, categoryName, -1, sqliteTransient)
                        sqlite3_bind_text(stmt, 5, entry.title, -1, sqliteTransient)
                        sqlite3_bind_text(stmt, 6, entry.status, -1, sqliteTransient)
                        sqlite3_bind_text(stmt, 7, entry.phase, -1, sqliteTransient)
                        sqlite3_bind_text(stmt, 8, valuesJSON, -1, sqliteTransient)
                        sqlite3_bind_text(stmt, 9, entry.fingerprint, -1, sqliteTransient)
                        sqlite3_bind_text(stmt, 10, entry.observedAt, -1, sqliteTransient)
                        sqlite3_bind_int64(stmt, 11, Int64(index))
                    }
                    let haystack = Self.makeSearchHaystack(entry: entry)
                    try runStatement(
                        "INSERT INTO space_search_index (source_id, entry_id, haystack) VALUES (?, ?, ?);"
                    ) { stmt in
                        sqlite3_bind_text(stmt, 1, package.sourceId, -1, sqliteTransient)
                        sqlite3_bind_text(stmt, 2, entry.id, -1, sqliteTransient)
                        sqlite3_bind_text(stmt, 3, haystack, -1, sqliteTransient)
                    }
                }

                if replacedExisting {
                    for sid in sourceIdsToReconcile {
                        try reconcileDeviceAssetsAfterSourceRefreshLocked(sourceId: sid, nowMs: nowMs)
                        if contentChanged {
                            try reconcileSpendAskRecordsAfterSourceRefreshLocked(sourceId: sid, nowMs: nowMs)
                        }
                    }
                }

                let transferRowId = "\(header.senderDeviceId)|\(header.transferBatchId)"
                try runStatement(
                    """
                    INSERT INTO paired_exchange_transfers (
                        id, transfer_batch_id, peer_device_id, category_key, category_name,
                        allowed_fields_json, package_version, source_id, entry_count, status,
                        observed_at_text, completed_at_ms
                    )
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, 'applied', ?, ?);
                    """
                ) { stmt in
                    sqlite3_bind_text(stmt, 1, transferRowId, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 2, header.transferBatchId, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 3, header.senderDeviceId, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 4, header.categoryKey, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 5, header.categoryName, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 6, allowedFieldsJSON, -1, sqliteTransient)
                    sqlite3_bind_int64(stmt, 7, Int64(header.packageVersion))
                    sqlite3_bind_text(stmt, 8, package.sourceId, -1, sqliteTransient)
                    sqlite3_bind_int64(stmt, 9, Int64(package.entries.count))
                    sqlite3_bind_text(stmt, 10, package.observedAt, -1, sqliteTransient)
                    sqlite3_bind_int64(stmt, 11, nowMs)
                }

                try runStatement(
                    "UPDATE paired_exchange_devices SET last_synced_at_ms = ? WHERE peer_device_id = ?;"
                ) { stmt in
                    sqlite3_bind_int64(stmt, 1, nowMs)
                    sqlite3_bind_text(stmt, 2, header.senderDeviceId, -1, sqliteTransient)
                }

                if faultInjector.consumeFailureIfArmed() {
                    throw PairedExchangeError.storageFailed("写入刷新数据失败（模拟故障），已保留上一版内容")
                }
            }

            applyFileProtection()
            return .applied(
                sourceId: package.sourceId,
                transferBatchId: header.transferBatchId,
                packageVersion: header.packageVersion,
                entryCount: package.entries.count,
                replacedExisting: replacedExisting
            )
        }
    }

    public func disconnectPairedDevice(peerDeviceId: String) throws -> PairedDeviceDisconnectReceipt {
        try lock.withLock {
            guard let existing = try queryPairedDevicesLocked(peerDeviceId: peerDeviceId).first else {
                throw PairedExchangeError.unpairedOrUnknownDevice(peerDeviceId)
            }
            let now = clock.now()
            let nowMs = Self.toEpochMs(now)
            let notice = PairedDeviceDisconnectReceipt.offlineNoRemoteWipeNotice

            let (clearedSourceIds, clearedEntryCount): ([String], Int) = try withTransaction {
                // 1. Mark device revoked and wipe local pairing key material so future transfers fail immediately.
                try runStatement(
                    """
                    UPDATE paired_exchange_devices
                    SET state = 'revoked',
                        pairing_secret_hex = NULL,
                        revoked_at_ms = ?,
                        revocation_notice = ?
                    WHERE peer_device_id = ?;
                    """
                ) { stmt in
                    sqlite3_bind_int64(stmt, 1, nowMs)
                    sqlite3_bind_text(stmt, 2, notice, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 3, peerDeviceId, -1, sqliteTransient)
                }

                // 2. Find ONLY space sources imported by this specific paired peer_device_id
                // (never touching another paired Mac's or manual PA-03's sources).
                let directSourceIds = try queryDistinctSourceIdsForPeerLocked(peerDeviceId: peerDeviceId)
                let peerBoundSourceIds = try querySourceIdsBySourceInstanceLocked(
                    sourceInstance: PairedExchangeProtocol.pairedSourceInstance(for: peerDeviceId)
                )
                let sortedSourceIds = Array(Set(directSourceIds).union(peerBoundSourceIds)).sorted()

                var totalEntriesCleared = 0
                for sid in sortedSourceIds {
                    totalEntriesCleared += try countSpaceEntriesForSourceLocked(sourceId: sid)
                }

                if !sortedSourceIds.isEmpty {
                    try detachSpendLinksForRevokedSourcesLocked(sourceIds: sortedSourceIds, nowMs: nowMs)
                    try detachExperimentCoffeeLinksForRevokedSourcesLocked(sourceIds: sortedSourceIds, nowMs: nowMs)
                    try detachDeviceRepairBindingsForRevokedSourcesLocked(sourceIds: sortedSourceIds, nowMs: nowMs)
                    try invalidateSpendAskRecordsForSourcesLocked(
                        sourceIds: sortedSourceIds,
                        reason: "对应配对 Mac 已断开，历史金额与凭证已清除",
                        nowMs: nowMs
                    )
                    try deleteSourceRows(ids: sortedSourceIds)
                }

                // 3. Clear prior transfer records for this peer so future re-pairing starts fresh.
                try runStatement("DELETE FROM paired_exchange_transfers WHERE peer_device_id = ?;") { stmt in
                    sqlite3_bind_text(stmt, 1, peerDeviceId, -1, sqliteTransient)
                }

                if faultInjector.consumeFailureIfArmed() {
                    throw PairedExchangeError.storageFailed("断开配对写入失败（模拟故障），请重试")
                }
                return (sortedSourceIds, totalEntriesCleared)
            }

            applyFileProtection()
            return PairedDeviceDisconnectReceipt(
                peerDeviceId: peerDeviceId,
                displayName: existing.displayName,
                clearedSourceIds: clearedSourceIds,
                clearedEntryCount: clearedEntryCount,
                revokedAt: now,
                notice: notice
            )
        }
    }

    // MARK: - Private Locked SQLite Helpers

    private struct PairedDeviceCredentials {
        let displayName: String
        let recipientDeviceId: String
        let state: PairedDeviceState
        let pairingSecretHex: String?
    }

    private struct ExistingPairedSourceRow {
        let id: String
        let observedAtMs: Int64
        let observedAtText: String
        let contentFingerprint: String
    }

    private func queryPairedDevicesLocked(peerDeviceId: String?) throws -> [PairedExchangeDevice] {
        guard let db else { throw PairedExchangeError.storageFailed("Database closed") }
        let sql: String
        if peerDeviceId != nil {
            sql = """
                SELECT peer_device_id, display_name, recipient_device_id, verification_code,
                       state, paired_at_ms, revoked_at_ms, revocation_notice, last_synced_at_ms
                FROM paired_exchange_devices
                WHERE peer_device_id = ?
                LIMIT 1;
                """
        } else {
            sql = """
                SELECT peer_device_id, display_name, recipient_device_id, verification_code,
                       state, paired_at_ms, revoked_at_ms, revocation_notice, last_synced_at_ms
                FROM paired_exchange_devices
                ORDER BY CASE state WHEN 'active' THEN 0 ELSE 1 END ASC, paired_at_ms DESC;
                """
        }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw PairedExchangeError.storageFailed(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        if let peerDeviceId {
            sqlite3_bind_text(stmt, 1, peerDeviceId, -1, sqliteTransient)
        }
        var devices: [PairedExchangeDevice] = []
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_ROW {
                guard let id = columnText(stmt, 0),
                      let name = columnText(stmt, 1),
                      let recipientId = columnText(stmt, 2),
                      let code = columnText(stmt, 3),
                      let stateRaw = columnText(stmt, 4),
                      let state = PairedDeviceState(rawValue: stateRaw) else {
                    continue
                }
                let pairedAt = Self.fromEpochMs(sqlite3_column_int64(stmt, 5))
                let revokedAt: Date? = sqlite3_column_type(stmt, 6) == SQLITE_NULL
                    ? nil
                    : Self.fromEpochMs(sqlite3_column_int64(stmt, 6))
                let notice = columnText(stmt, 7)
                let lastSyncedAt: Date? = sqlite3_column_type(stmt, 8) == SQLITE_NULL
                    ? nil
                    : Self.fromEpochMs(sqlite3_column_int64(stmt, 8))
                devices.append(PairedExchangeDevice(
                    peerDeviceId: id,
                    displayName: name,
                    recipientDeviceId: recipientId,
                    verificationCode: code,
                    state: state,
                    pairedAt: pairedAt,
                    revokedAt: revokedAt,
                    revocationNotice: notice,
                    lastSyncedAt: lastSyncedAt
                ))
            } else if step == SQLITE_DONE {
                break
            } else {
                throw PairedExchangeError.storageFailed(lastErrorMessage())
            }
        }
        return devices
    }

    private func queryPairedDeviceCredentialsLocked(peerDeviceId: String) throws -> PairedDeviceCredentials? {
        guard let db else { throw PairedExchangeError.storageFailed("Database closed") }
        let sql = """
            SELECT display_name, recipient_device_id, state, pairing_secret_hex
            FROM paired_exchange_devices
            WHERE peer_device_id = ?
            LIMIT 1;
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw PairedExchangeError.storageFailed(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, peerDeviceId, -1, sqliteTransient)
        let step = sqlite3_step(stmt)
        if step == SQLITE_ROW {
            guard let displayName = columnText(stmt, 0),
                  let recipient = columnText(stmt, 1),
                  let stateRaw = columnText(stmt, 2),
                  let state = PairedDeviceState(rawValue: stateRaw) else {
                return nil
            }
            let secret = columnText(stmt, 3)
            return PairedDeviceCredentials(
                displayName: displayName,
                recipientDeviceId: recipient,
                state: state,
                pairingSecretHex: secret
            )
        }
        if step == SQLITE_DONE {
            return nil
        }
        throw PairedExchangeError.storageFailed(lastErrorMessage())
    }

    private func isTransferBatchAppliedLocked(peerDeviceId: String, transferBatchId: String) throws -> Bool {
        guard let db else { throw PairedExchangeError.storageFailed("Database closed") }
        let sql = """
            SELECT 1 FROM paired_exchange_transfers
            WHERE peer_device_id = ? AND transfer_batch_id = ? AND status = 'applied'
            LIMIT 1;
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw PairedExchangeError.storageFailed(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, peerDeviceId, -1, sqliteTransient)
        sqlite3_bind_text(stmt, 2, transferBatchId, -1, sqliteTransient)
        let step = sqlite3_step(stmt)
        if step == SQLITE_ROW { return true }
        if step == SQLITE_DONE { return false }
        throw PairedExchangeError.storageFailed(lastErrorMessage())
    }

    private func latestAppliedPackageVersionLocked(peerDeviceId: String, categoryKey: String) throws -> Int? {
        guard let db else { throw PairedExchangeError.storageFailed("Database closed") }
        let sql = """
            SELECT MAX(package_version)
            FROM paired_exchange_transfers
            WHERE peer_device_id = ? AND category_key = ? AND status = 'applied';
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw PairedExchangeError.storageFailed(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, peerDeviceId, -1, sqliteTransient)
        sqlite3_bind_text(stmt, 2, categoryKey, -1, sqliteTransient)
        let step = sqlite3_step(stmt)
        if step == SQLITE_ROW {
            if sqlite3_column_type(stmt, 0) == SQLITE_NULL { return nil }
            return Int(sqlite3_column_int64(stmt, 0))
        }
        if step == SQLITE_DONE { return nil }
        throw PairedExchangeError.storageFailed(lastErrorMessage())
    }

    private func latestObservedAtForPeerCategoryLocked(
        peerDeviceId: String,
        categoryKey: String
    ) throws -> (ms: Int64, text: String)? {
        guard let db else { throw PairedExchangeError.storageFailed("Database closed") }
        var best: (ms: Int64, text: String)?

        // 1. Check applied transfer records for (peerDeviceId, categoryKey)
        let transferSQL = """
            SELECT observed_at_text
            FROM paired_exchange_transfers
            WHERE peer_device_id = ? AND category_key = ? AND status = 'applied';
            """
        var transferStmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, transferSQL, -1, &transferStmt, nil) == SQLITE_OK, let transferStmt else {
            throw PairedExchangeError.storageFailed(lastErrorMessage())
        }
        defer { sqlite3_finalize(transferStmt) }
        sqlite3_bind_text(transferStmt, 1, peerDeviceId, -1, sqliteTransient)
        sqlite3_bind_text(transferStmt, 2, categoryKey, -1, sqliteTransient)
        while true {
            let step = sqlite3_step(transferStmt)
            if step == SQLITE_ROW {
                if let text = columnText(transferStmt, 0),
                   let date = SpaceDateFormatter.parseISO8601(text) {
                    let ms = Self.toEpochMs(date)
                    if best == nil || ms > best!.ms {
                        best = (ms, text)
                    }
                }
            } else if step == SQLITE_DONE {
                break
            } else {
                throw PairedExchangeError.storageFailed(lastErrorMessage())
            }
        }

        // 2. Also check any existing space_sources for this (peerDeviceId, categoryKey)
        let priorSources = try queryPriorSourcesForPeerCategoryLocked(
            peerDeviceId: peerDeviceId,
            categoryKey: categoryKey,
            includingSourceId: nil
        )
        for source in priorSources {
            if best == nil || source.observedAtMs > best!.ms {
                best = (source.observedAtMs, source.observedAtText)
            }
        }
        return best
    }

    private func queryPriorSourcesForPeerCategoryLocked(
        peerDeviceId: String,
        categoryKey: String,
        includingSourceId: String?
    ) throws -> [ExistingPairedSourceRow] {
        guard let db else { throw PairedExchangeError.storageFailed("Database closed") }
        var candidateIds = Set<String>()

        if let includingSourceId {
            candidateIds.insert(includingSourceId)
        }

        // 1. Source IDs recorded in paired_exchange_transfers for (peerDeviceId, categoryKey)
        let transferSQL = """
            SELECT DISTINCT source_id
            FROM paired_exchange_transfers
            WHERE peer_device_id = ? AND category_key = ? AND status = 'applied';
            """
        var transferStmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, transferSQL, -1, &transferStmt, nil) == SQLITE_OK, let transferStmt else {
            throw PairedExchangeError.storageFailed(lastErrorMessage())
        }
        defer { sqlite3_finalize(transferStmt) }
        sqlite3_bind_text(transferStmt, 1, peerDeviceId, -1, sqliteTransient)
        sqlite3_bind_text(transferStmt, 2, categoryKey, -1, sqliteTransient)
        while true {
            let step = sqlite3_step(transferStmt)
            if step == SQLITE_ROW {
                if let sid = columnText(transferStmt, 0) {
                    candidateIds.insert(sid)
                }
            } else if step == SQLITE_DONE {
                break
            } else {
                throw PairedExchangeError.storageFailed(lastErrorMessage())
            }
        }

        // 2. Any space_sources bound to this peer's source_instance whose single category matches categoryKey
        let peerSourceInstance = PairedExchangeProtocol.pairedSourceInstance(for: peerDeviceId)
        var instStmt: OpaquePointer?
        guard sqlite3_prepare_v2(
            db,
            "SELECT id, categories_json FROM space_sources WHERE source_instance = ?;",
            -1,
            &instStmt,
            nil
        ) == SQLITE_OK, let instStmt else {
            throw PairedExchangeError.storageFailed(lastErrorMessage())
        }
        defer { sqlite3_finalize(instStmt) }
        sqlite3_bind_text(instStmt, 1, peerSourceInstance, -1, sqliteTransient)
        while true {
            let step = sqlite3_step(instStmt)
            if step == SQLITE_ROW {
                if let sid = columnText(instStmt, 0),
                   let catJSON = columnText(instStmt, 1),
                   let cats = try? JSONDecoder().decode([SpacePackageCategory].self, from: Data(catJSON.utf8)),
                   cats.count == 1,
                   cats[0].categoryKey == categoryKey {
                    candidateIds.insert(sid)
                }
            } else if step == SQLITE_DONE {
                break
            } else {
                throw PairedExchangeError.storageFailed(lastErrorMessage())
            }
        }

        var rows: [ExistingPairedSourceRow] = []
        for sid in candidateIds.sorted() {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(
                db,
                "SELECT observed_at_ms, observed_at_text, content_fingerprint FROM space_sources WHERE id = ? LIMIT 1;",
                -1,
                &stmt,
                nil
            ) == SQLITE_OK, let stmt else {
                throw PairedExchangeError.storageFailed(lastErrorMessage())
            }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, sid, -1, sqliteTransient)
            let step = sqlite3_step(stmt)
            if step == SQLITE_ROW {
                rows.append(ExistingPairedSourceRow(
                    id: sid,
                    observedAtMs: sqlite3_column_int64(stmt, 0),
                    observedAtText: columnText(stmt, 1) ?? "",
                    contentFingerprint: columnText(stmt, 2) ?? ""
                ))
            } else if step != SQLITE_DONE {
                throw PairedExchangeError.storageFailed(lastErrorMessage())
            }
        }
        return rows
    }

    private func querySourceIdsBySourceInstanceLocked(sourceInstance: String) throws -> [String] {
        guard let db else { throw PairedExchangeError.storageFailed("Database closed") }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(
            db,
            "SELECT id FROM space_sources WHERE source_instance = ?;",
            -1,
            &stmt,
            nil
        ) == SQLITE_OK, let stmt else {
            throw PairedExchangeError.storageFailed(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, sourceInstance, -1, sqliteTransient)
        var ids: [String] = []
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_ROW {
                if let rowId = columnText(stmt, 0) { ids.append(rowId) }
            } else if step == SQLITE_DONE {
                break
            } else {
                throw PairedExchangeError.storageFailed(lastErrorMessage())
            }
        }
        return ids
    }

    private func queryDistinctSourceIdsForPeerLocked(peerDeviceId: String) throws -> [String] {
        guard let db else { throw PairedExchangeError.storageFailed("Database closed") }
        let sql = "SELECT DISTINCT source_id FROM paired_exchange_transfers WHERE peer_device_id = ?;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw PairedExchangeError.storageFailed(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, peerDeviceId, -1, sqliteTransient)
        var ids: [String] = []
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_ROW {
                if let id = columnText(stmt, 0) { ids.append(id) }
            } else if step == SQLITE_DONE {
                break
            } else {
                throw PairedExchangeError.storageFailed(lastErrorMessage())
            }
        }
        return ids
    }

    private func countSpaceEntriesForSourceLocked(sourceId: String) throws -> Int {
        guard let db else { throw PairedExchangeError.storageFailed("Database closed") }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(
            db,
            "SELECT COUNT(*) FROM space_entries WHERE source_id = ?;",
            -1,
            &stmt,
            nil
        ) == SQLITE_OK, let stmt else {
            throw PairedExchangeError.storageFailed(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, sourceId, -1, sqliteTransient)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return 0 }
        return Int(sqlite3_column_int64(stmt, 0))
    }
}
