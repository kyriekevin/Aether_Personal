import Foundation
import SQLite3

extension SQLiteTimelineStore: PrivacyControlStore {
    /// Additive PA-21 table: archives created by earlier tickets gain `privacy_meta` on open
    /// initialized with `privacy_wipe_epoch = 0` without altering any existing table or row.
    func createPrivacyMetaTablesIfNeeded() throws {
        try exec("""
            CREATE TABLE IF NOT EXISTS privacy_meta (
                key TEXT PRIMARY KEY NOT NULL,
                int_value INTEGER NOT NULL
            );
            INSERT OR IGNORE INTO privacy_meta (key, int_value) VALUES ('privacy_wipe_epoch', 0);
            """)
    }

    public func fetchPrivacyWipeEpoch() throws -> Int64 {
        lock.lock()
        defer { lock.unlock() }
        return try currentPrivacyWipeEpochLocked()
    }

    func currentPrivacyWipeEpochLocked() throws -> Int64 {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(
            db,
            "SELECT int_value FROM privacy_meta WHERE key = 'privacy_wipe_epoch' LIMIT 1;",
            -1,
            &stmt,
            nil
        ) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else {
            return 0
        }
        return sqlite3_column_int64(stmt, 0)
    }

    public func fetchPrivacyInventory(shareQueue: ShareHandoffQueue? = nil) throws -> PrivacyOwnershipInventory {
        lock.lock()
        defer { lock.unlock() }

        let discoveredTables = try discoverSQLiteTablesLocked()
        let unregistered = PrivacyDataRegistry.unregisteredTables(in: discoveredTables)
        let wipeEpoch = try currentPrivacyWipeEpochLocked()

        let entriesCount = try tableRowCountLocked("events")
        let localResultsCount = try tableRowCountLocked("local_results")
        let quickCoffeeCount = try tableRowCountLocked("quick_coffee_logs")
        let mattersCount = try tableRowCountLocked("matters")
        let spendLinksCount = try tableRowCountLocked("spend_candidate_links")
        let savedLinksCount = try tableRowCountLocked("saved_links")
        let screenshotRecordsCount = try tableRowCountLocked("screenshot_extractions")
        let screenshotFilesCount = countProtectedScreenshotFiles()
        let placesCount = try tableRowCountLocked("places")
        let photoHiddenCount = try tableRowCountLocked("photo_hidden_days")
        let photoUserOverridesCount = try queryCountLocked(
            "SELECT COUNT(*) FROM photo_recommendations WHERE source = 'user_replaced';"
        )

        let importedSourcesCount = try tableRowCountLocked("space_sources")
        let importedEntriesCount = try tableRowCountLocked("space_entries")
        let importedSearchIndexCount = try tableRowCountLocked("space_search_index")

        let parseRequestsCount = try tableRowCountLocked("note_parse_requests")
        let parseCandidatesCount = try tableRowCountLocked("note_parse_candidates")
        let photoAutoCacheCount = try queryCountLocked(
            "SELECT COUNT(*) FROM photo_recommendations WHERE source = 'automatic';"
        )
        let shareQueueFileCount = countShareQueueArtifacts(shareQueue: shareQueue)

        let categories: [PrivacyDataCategoryCount] = [
            // Own personal data
            PrivacyDataCategoryCount(
                id: "own.entries",
                displayName: "原文与时光记录",
                ownership: .ownPersonal,
                itemCount: entriesCount,
                unit: "条",
                exportIncluded: true,
                ownershipNote: "包含原文、时间修正历史与本地保存回执"
            ),
            PrivacyDataCategoryCount(
                id: "own.local_results",
                displayName: "本地拆分与确认结果",
                ownership: .ownPersonal,
                itemCount: localResultsCount,
                unit: "条",
                exportIncluded: true,
                ownershipNote: "支出候选、咖啡杯数与承诺等本人确认结果"
            ),
            PrivacyDataCategoryCount(
                id: "own.quick_coffee",
                displayName: "快捷咖啡记录",
                ownership: .ownPersonal,
                itemCount: quickCoffeeCount,
                unit: "条",
                exportIncluded: true,
                ownershipNote: "一键记咖啡的时间、杯数与剂量"
            ),
            PrivacyDataCategoryCount(
                id: "own.matters",
                displayName: "跟进事项",
                ownership: .ownPersonal,
                itemCount: mattersCount,
                unit: "项",
                exportIncluded: true,
                ownershipNote: "承诺升级的跟进事项与处理过程"
            ),
            PrivacyDataCategoryCount(
                id: "own.spend_links",
                displayName: "支出关联元数据",
                ownership: .ownPersonal,
                itemCount: spendLinksCount,
                unit: "条",
                exportIncluded: true,
                ownershipNote: "仅导出本机候选与外部账源 ID 的关联状态，不含外来正文"
            ),
            PrivacyDataCategoryCount(
                id: "own.saved_links",
                displayName: "收藏链接与摘录",
                ownership: .ownPersonal,
                itemCount: savedLinksCount,
                unit: "条",
                exportIncluded: true,
                ownershipNote: "保存的网页链接、摘录与去重记录"
            ),
            PrivacyDataCategoryCount(
                id: "own.screenshot_records",
                displayName: "截图金额核对记录",
                ownership: .ownPersonal,
                itemCount: screenshotRecordsCount,
                unit: "条",
                exportIncluded: true,
                ownershipNote: "识别并核对后的金额与元数据"
            ),
            PrivacyDataCategoryCount(
                id: "own.screenshot_files",
                displayName: "受保护截图附件",
                ownership: .ownPersonal,
                itemCount: screenshotFilesCount,
                unit: "份",
                exportIncluded: false,
                ownershipNote: "本机加密保存的截图原图（随自有数据一并清除）"
            ),
            PrivacyDataCategoryCount(
                id: "own.places",
                displayName: "地点清单与到访记录",
                ownership: .ownPersonal,
                itemCount: placesCount,
                unit: "处",
                exportIncluded: true,
                ownershipNote: "标记的地点、城市、到访状态与离线摘录快照"
            ),
            PrivacyDataCategoryCount(
                id: "own.photo_overrides",
                displayName: "照片回顾个人设置",
                ownership: .ownPersonal,
                itemCount: photoHiddenCount + photoUserOverridesCount,
                unit: "项",
                exportIncluded: true,
                ownershipNote: "你隐藏的日期与手动替换的代表照片记录"
            ),

            // Imported external read-only source copies
            PrivacyDataCategoryCount(
                id: "imported.sources",
                displayName: "已导入 Persona 空间",
                ownership: .importedSourceCopy,
                itemCount: importedSourcesCount,
                unit: "个",
                exportIncluded: false,
                ownershipNote: "外来只读来源摘要，严禁混入个人导出"
            ),
            PrivacyDataCategoryCount(
                id: "imported.entries",
                displayName: "外来只读条目副本",
                ownership: .importedSourceCopy,
                itemCount: importedEntriesCount,
                unit: "条",
                exportIncluded: false,
                ownershipNote: "原系统拥有的条目正文与字段值，不混入个人导出"
            ),
            PrivacyDataCategoryCount(
                id: "imported.search_index",
                displayName: "外来空间搜索索引",
                ownership: .importedSourceCopy,
                itemCount: importedSearchIndexCount,
                unit: "条",
                exportIncluded: false,
                ownershipNote: "外来条目的本机搜索缓存"
            ),

            // Derived local caches & pending tasks
            PrivacyDataCategoryCount(
                id: "derived.note_parse",
                displayName: "单条解析缓存",
                ownership: .derivedLocalCacheAndPending,
                itemCount: parseRequestsCount + parseCandidatesCount,
                unit: "条",
                exportIncluded: false,
                ownershipNote: "临时解析请求与待审建议缓存"
            ),
            PrivacyDataCategoryCount(
                id: "derived.photo_cache",
                displayName: "自动照片推荐缓存",
                ownership: .derivedLocalCacheAndPending,
                itemCount: photoAutoCacheCount,
                unit: "条",
                exportIncluded: false,
                ownershipNote: "自动挑选的每日照片标识缓存"
            ),
            PrivacyDataCategoryCount(
                id: "derived.share_queue",
                displayName: "待处理分享任务与查重索引",
                ownership: .derivedLocalCacheAndPending,
                itemCount: shareQueueFileCount,
                unit: "份",
                exportIncluded: false,
                ownershipNote: "分享扩展交接队列中的待导入/拒收文件与查重索引"
            )
        ]

        return PrivacyOwnershipInventory(
            categories: categories,
            unregisteredSQLiteTables: unregistered,
            wipeEpoch: wipeEpoch
        )
    }

    public func buildPersonalArchiveExport() throws -> PersonalArchiveExport {
        lock.lock()
        defer { lock.unlock() }
        return try buildPersonalArchiveExportLocked()
    }

    public func encodePersonalArchiveExportJSON() throws -> (archive: PersonalArchiveExport, data: Data) {
        lock.lock()
        let archive: PersonalArchiveExport
        do {
            archive = try buildPersonalArchiveExportLocked()
        } catch {
            lock.unlock()
            throw error
        }
        lock.unlock()

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data: Data
        do {
            data = try encoder.encode(archive)
        } catch {
            throw TimelineStoreError.privacyExportFailed("个人档案编码失败：\(error.localizedDescription)")
        }
        return (archive, data)
    }

    public func exportPersonalArchive(to destinationURL: URL) throws -> PersonalExportReceipt {
        let excludedImportedCount: Int
        let archive: PersonalArchiveExport
        let data: Data

        lock.lock()
        do {
            archive = try buildPersonalArchiveExportLocked()
            excludedImportedCount = try tableRowCountLocked("space_sources")
        } catch {
            lock.unlock()
            throw error
        }
        lock.unlock()

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        do {
            data = try encoder.encode(archive)
        } catch {
            throw TimelineStoreError.privacyExportFailed("个人档案编码失败：\(error.localizedDescription)")
        }

        if faultInjector.consumeFailureIfArmed() {
            throw TimelineStoreError.privacyExportFailed("导出写入失败（模拟故障），原始数据未受影响")
        }

        do {
            let parent = destinationURL.deletingLastPathComponent()
            if !FileManager.default.fileExists(atPath: parent.path) {
                try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            }
            try data.write(to: destinationURL, options: [.atomic, .completeFileProtection])
        } catch {
            throw TimelineStoreError.privacyExportFailed("无法写入导出文件：\(error.localizedDescription)")
        }

        return PersonalExportReceipt(
            schemaVersion: archive.schemaVersion,
            exportedAt: clock.now(),
            ownEntryCount: archive.entries.count,
            totalOwnRecordCount: archive.totalOwnRecordCount,
            excludedImportedSourceCount: excludedImportedCount,
            byteCount: data.count,
            destinationFileName: destinationURL.lastPathComponent
        )
    }

    public func previewDeletion(
        scope: PrivacyDeletionScope,
        shareQueue: ShareHandoffQueue? = nil
    ) throws -> PrivacyDeletionPreview {
        lock.lock()
        defer { lock.unlock() }
        return try computeDeletionPreviewLocked(scope: scope, shareQueue: shareQueue)
    }

    public func confirmDeletion(
        scope: PrivacyDeletionScope,
        shareQueue: ShareHandoffQueue? = nil
    ) throws -> PrivacyDeletionReceipt {
        lock.lock()
        defer { lock.unlock() }

        let preview = try computeDeletionPreviewLocked(scope: scope, shareQueue: shareQueue)
        let previousEpoch = try currentPrivacyWipeEpochLocked()
        let now = clock.now()
        let nowMs = Self.toEpochMs(now)

        let newEpoch: Int64 = try withTransaction {
            switch scope {
            case .importedSourcesAndCaches:
                try runStatement(
                    """
                    UPDATE spend_candidate_links
                    SET source_id = NULL, source_entry_id = NULL, state = 'detached',
                        revision = revision + 1, updated_at_ms = ?
                    WHERE state = 'linked';
                    """
                ) { stmt in
                    sqlite3_bind_int64(stmt, 1, nowMs)
                }
                try runStatement("DELETE FROM space_search_index;", bind: { _ in })
                try runStatement("DELETE FROM space_entries;", bind: { _ in })
                try runStatement("DELETE FROM space_sources;", bind: { _ in })
                try runStatement("DELETE FROM note_parse_candidates;", bind: { _ in })
                try runStatement("DELETE FROM note_parse_requests;", bind: { _ in })
                try runStatement("DELETE FROM photo_recommendations;", bind: { _ in })

            case .ownPersonalData:
                try deleteOwnPersonalTablesLocked(includeAllPhotoRecommendations: false)

            case .allLocalData:
                try deleteOwnPersonalTablesLocked(includeAllPhotoRecommendations: true)
                try runStatement("DELETE FROM space_search_index;", bind: { _ in })
                try runStatement("DELETE FROM space_entries;", bind: { _ in })
                try runStatement("DELETE FROM space_sources;", bind: { _ in })
            }

            try runStatement(
                """
                INSERT INTO privacy_meta (key, int_value) VALUES ('privacy_wipe_epoch', 1)
                ON CONFLICT(key) DO UPDATE SET int_value = int_value + 1;
                """,
                bind: { _ in }
            )

            if faultInjector.consumeFailureIfArmed() {
                throw TimelineStoreError.privacyWipeFailed("清除写入失败（模拟故障），原始数据已回滚")
            }

            return try currentPrivacyWipeEpochLocked()
        }

        // Flush and truncate WAL so cleared rows do not linger in the WAL file on disk.
        try checkpointTruncateWALLocked()

        // Remove file-backed storage after durable DB commit.
        if scope == .ownPersonalData || scope == .allLocalData {
            try clearProtectedScreenshotFiles()
            try clearShareQueueArtifacts(shareQueue: shareQueue)
        }

        applyFileProtection()

        return PrivacyDeletionReceipt(
            scope: scope,
            clearedItems: preview.affectedItems,
            totalClearedCount: preview.totalAffectedCount,
            previousWipeEpoch: previousEpoch,
            newWipeEpoch: newEpoch,
            completedAt: now,
            externalBoundaryDisclosure: preview.externalBoundaryDisclosure
        )
    }

    // MARK: - Internal & Private Locked Helpers

    private func deleteOwnPersonalTablesLocked(includeAllPhotoRecommendations: Bool) throws {
        // Strict FK leaf-to-root order so `PRAGMA foreign_keys = ON` always succeeds cleanly.
        try runStatement("DELETE FROM screenshot_extractions;", bind: { _ in })
        try runStatement("DELETE FROM spend_candidate_links;", bind: { _ in })
        try runStatement("DELETE FROM matter_history;", bind: { _ in })
        try runStatement("DELETE FROM matters;", bind: { _ in })
        try runStatement("DELETE FROM note_parse_candidates;", bind: { _ in })
        try runStatement("DELETE FROM note_parse_requests;", bind: { _ in })
        try runStatement("DELETE FROM local_result_receipt_items;", bind: { _ in })
        try runStatement("DELETE FROM local_result_receipts;", bind: { _ in })
        try runStatement("DELETE FROM local_results;", bind: { _ in })
        try runStatement("DELETE FROM receipts;", bind: { _ in })
        try runStatement("DELETE FROM event_versions;", bind: { _ in })
        try runStatement("DELETE FROM events;", bind: { _ in })
        try runStatement("DELETE FROM captures;", bind: { _ in })
        try runStatement("DELETE FROM quick_coffee_logs;", bind: { _ in })
        try runStatement("DELETE FROM saved_link_excerpts;", bind: { _ in })
        try runStatement("DELETE FROM saved_link_requests;", bind: { _ in })
        try runStatement("DELETE FROM saved_links;", bind: { _ in })
        try runStatement("DELETE FROM places;", bind: { _ in })
        try runStatement("DELETE FROM photo_hidden_days;", bind: { _ in })
        if includeAllPhotoRecommendations {
            try runStatement("DELETE FROM photo_recommendations;", bind: { _ in })
        } else {
            try runStatement("DELETE FROM photo_recommendations WHERE source = 'user_replaced';", bind: { _ in })
        }
    }

    private func checkpointTruncateWALLocked() throws {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA wal_checkpoint(TRUNCATE);", -1, &stmt, nil) == SQLITE_OK,
              let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        if sqlite3_column_int(stmt, 0) != 0 {
            throw TimelineStoreError.privacyWipeFailed("清理 WAL 日志时数据库忙，请重试")
        }
    }

    private func discoverSQLiteTablesLocked() throws -> [String] {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        let sql = "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name ASC;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        var names: [String] = []
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_ROW {
                if let name = columnText(stmt, 0) {
                    names.append(name)
                }
            } else if step == SQLITE_DONE {
                break
            } else {
                throw TimelineStoreError.storageUnavailable(lastErrorMessage())
            }
        }
        return names
    }

    private func verifyAllTablesRegisteredLocked() throws {
        let discovered = try discoverSQLiteTablesLocked()
        let unregistered = PrivacyDataRegistry.unregisteredTables(in: discovered)
        guard unregistered.isEmpty else {
            throw TimelineStoreError.unregisteredPrivacyData(unregistered)
        }
    }

    private func tableRowCountLocked(_ table: String) throws -> Int {
        try queryCountLocked("SELECT COUNT(*) FROM \(table);")
    }

    private func queryCountLocked(_ sql: String) throws -> Int {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        return Int(sqlite3_column_int64(stmt, 0))
    }

    private func computeDeletionPreviewLocked(
        scope: PrivacyDeletionScope,
        shareQueue: ShareHandoffQueue?
    ) throws -> PrivacyDeletionPreview {
        var items: [PrivacyDeletionImpactItem] = []

        func appendOwnItems() throws {
            let events = try tableRowCountLocked("events")
            let localResults = try tableRowCountLocked("local_results")
            let quickCoffee = try tableRowCountLocked("quick_coffee_logs")
            let matters = try tableRowCountLocked("matters")
            let spendLinks = try tableRowCountLocked("spend_candidate_links")
            let savedLinks = try tableRowCountLocked("saved_links")
            let screenshotRecords = try tableRowCountLocked("screenshot_extractions")
            let screenshotFiles = countProtectedScreenshotFiles()
            let places = try tableRowCountLocked("places")
            let photoHidden = try tableRowCountLocked("photo_hidden_days")
            let photoUserOverrides = try queryCountLocked(
                "SELECT COUNT(*) FROM photo_recommendations WHERE source = 'user_replaced';"
            )
            let parseCache = try tableRowCountLocked("note_parse_requests")
                + (try tableRowCountLocked("note_parse_candidates"))
            let shareFiles = countShareQueueArtifacts(shareQueue: shareQueue)

            items.append(contentsOf: [
                PrivacyDeletionImpactItem(id: "own.entries", displayName: "原文与时光记录", count: events, unit: "条", actionSummary: "清除"),
                PrivacyDeletionImpactItem(id: "own.local_results", displayName: "本地拆分与确认结果", count: localResults, unit: "条", actionSummary: "清除"),
                PrivacyDeletionImpactItem(id: "own.quick_coffee", displayName: "快捷咖啡记录", count: quickCoffee, unit: "条", actionSummary: "清除"),
                PrivacyDeletionImpactItem(id: "own.matters", displayName: "跟进事项与历史", count: matters, unit: "项", actionSummary: "清除"),
                PrivacyDeletionImpactItem(id: "own.spend_links", displayName: "支出关联元数据", count: spendLinks, unit: "条", actionSummary: "清除"),
                PrivacyDeletionImpactItem(id: "own.saved_links", displayName: "收藏链接与摘录", count: savedLinks, unit: "条", actionSummary: "清除"),
                PrivacyDeletionImpactItem(id: "own.screenshot_records", displayName: "截图金额核对记录", count: screenshotRecords, unit: "条", actionSummary: "清除"),
                PrivacyDeletionImpactItem(id: "own.screenshot_files", displayName: "受保护截图附件", count: screenshotFiles, unit: "份", actionSummary: "清除"),
                PrivacyDeletionImpactItem(id: "own.places", displayName: "地点清单与到访记录", count: places, unit: "处", actionSummary: "清除"),
                PrivacyDeletionImpactItem(id: "own.photo_overrides", displayName: "照片回顾个人设置", count: photoHidden + photoUserOverrides, unit: "项", actionSummary: "清除"),
                PrivacyDeletionImpactItem(id: "derived.note_parse", displayName: "单条解析缓存", count: parseCache, unit: "条", actionSummary: "清除"),
                PrivacyDeletionImpactItem(id: "derived.share_queue", displayName: "待处理分享任务与查重索引", count: shareFiles, unit: "份", actionSummary: "清除")
            ])
        }

        func appendImportedAndCacheItems(includeSpendDetach: Bool, includeParseCache: Bool, photoCacheOnlyAuto: Bool) throws {
            let sources = try tableRowCountLocked("space_sources")
            let spaceEntries = try tableRowCountLocked("space_entries")
            let searchIndex = try tableRowCountLocked("space_search_index")
            items.append(contentsOf: [
                PrivacyDeletionImpactItem(id: "imported.sources", displayName: "已导入 Persona 空间", count: sources, unit: "个", actionSummary: "清除"),
                PrivacyDeletionImpactItem(id: "imported.entries", displayName: "外来只读条目副本", count: spaceEntries, unit: "条", actionSummary: "清除"),
                PrivacyDeletionImpactItem(id: "imported.search_index", displayName: "外来空间搜索索引", count: searchIndex, unit: "条", actionSummary: "清除")
            ])
            if includeParseCache {
                let parseCache = try tableRowCountLocked("note_parse_requests")
                    + (try tableRowCountLocked("note_parse_candidates"))
                items.append(PrivacyDeletionImpactItem(id: "derived.note_parse", displayName: "单条解析缓存", count: parseCache, unit: "条", actionSummary: "清除"))
            }
            let photoCount: Int
            if photoCacheOnlyAuto {
                photoCount = try queryCountLocked("SELECT COUNT(*) FROM photo_recommendations WHERE source = 'automatic';")
            } else {
                photoCount = try tableRowCountLocked("photo_recommendations")
            }
            items.append(PrivacyDeletionImpactItem(id: "derived.photo_cache", displayName: "照片推荐缓存", count: photoCount, unit: "条", actionSummary: "清除"))
            if includeSpendDetach {
                let linkedSpend = try queryCountLocked("SELECT COUNT(*) FROM spend_candidate_links WHERE state = 'linked';")
                items.append(PrivacyDeletionImpactItem(
                    id: "own.spend_links.detach",
                    displayName: "已关联支出候选",
                    count: linkedSpend,
                    unit: "条",
                    actionSummary: "断开关联（保留本机候选）"
                ))
            }
        }

        let preservedSummary: String
        switch scope {
        case .importedSourcesAndCaches:
            try appendImportedAndCacheItems(includeSpendDetach: true, includeParseCache: true, photoCacheOnlyAuto: false)
            preservedSummary = "将保留全部本机自有原文、本地结果、快捷咖啡、事项、收藏、受保护截图附件与地点记录。"
        case .ownPersonalData:
            try appendOwnItems()
            preservedSummary = "将保留已导入的外来只读 Persona 空间副本与搜索索引。"
        case .allLocalData:
            try appendOwnItems()
            try appendImportedAndCacheItems(includeSpendDetach: false, includeParseCache: false, photoCacheOnlyAuto: true)
            preservedSummary = "本设备上的全部自有记录、外来只读副本、受保护附件、索引、缓存与待处理任务都将被清空。"
        }

        return PrivacyDeletionPreview(
            scope: scope,
            affectedItems: items,
            preservedSummary: preservedSummary,
            externalBoundaryDisclosure: PrivacyDeletionPreview.externalBoundaryDisclosureText
        )
    }

    // MARK: - Bulk Single-Pass Export (AC1, AC3, AC5)

    private func buildPersonalArchiveExportLocked() throws -> PersonalArchiveExport {
        // AC3 completeness gate: NEVER claim complete export if any unregistered SQLite table exists.
        try verifyAllTablesRegisteredLocked()

        let entries = try exportEntriesLocked()
        let localResults = try exportLocalResultsLocked()
        let localResultReceipts = try exportLocalResultReceiptsLocked()
        let quickCoffeeLogs = try exportQuickCoffeeLogsLocked()
        let matters = try exportMattersLocked()
        let spendLinks = try exportSpendLinksMetadataLocked()
        let savedLinks = try exportSavedLinksLocked()
        let screenshotExtractions = try exportScreenshotExtractionsLocked()
        let places = try exportPlacesLocked()
        let photoOverrides = try exportPhotoReviewOverridesLocked()

        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        return PersonalArchiveExport(
            schemaVersion: PersonalArchiveExport.currentSchemaVersion,
            exportedAt: isoFormatter.string(from: clock.now()),
            completeness: "complete",
            excludedBoundaries: [
                "imported_source_copies",
                "derived_local_caches",
                "credentials_and_tokens"
            ],
            registeredModules: PrivacyDataRegistry.allModules,
            entries: entries,
            localResults: localResults,
            localResultReceipts: localResultReceipts,
            quickCoffeeLogs: quickCoffeeLogs,
            matters: matters,
            spendLinks: spendLinks,
            savedLinks: savedLinks,
            screenshotExtractions: screenshotExtractions,
            places: places,
            photoReviewOverrides: photoOverrides
        )
    }

    private func exportEntriesLocked() throws -> [ExportedPersonalEntry] {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }

        // 1. Bulk load all event versions grouped by event_id
        var versionsByEvent: [String: [ExportedEventVersion]] = [:]
        do {
            var stmt: OpaquePointer?
            let sql = """
                SELECT id, event_id, version_number, occurred_at_ms, original_tz_id,
                       original_utc_offset_s, date_precision, occurred_day, created_at_ms
                FROM event_versions
                ORDER BY event_id ASC, version_number ASC;
                """
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw TimelineStoreError.storageUnavailable(lastErrorMessage())
            }
            defer { sqlite3_finalize(stmt) }
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let id = columnText(stmt, 0),
                      let eventId = columnText(stmt, 1),
                      let tzId = columnText(stmt, 4),
                      let precision = columnText(stmt, 6) else { continue }
                let occurredMs: Int64? = sqlite3_column_type(stmt, 3) == SQLITE_NULL ? nil : sqlite3_column_int64(stmt, 3)
                versionsByEvent[eventId, default: []].append(
                    ExportedEventVersion(
                        id: id,
                        versionNumber: Int(sqlite3_column_int64(stmt, 2)),
                        occurredAtMs: occurredMs,
                        originalTimeZoneId: tzId,
                        originalUtcOffsetSeconds: Int(sqlite3_column_int64(stmt, 5)),
                        datePrecision: precision,
                        occurredDay: columnText(stmt, 7),
                        createdAtMs: sqlite3_column_int64(stmt, 8)
                    )
                )
            }
        }

        // 2. Bulk load all save receipts grouped by event_id
        var receiptsByEvent: [String: [ExportedSaveReceipt]] = [:]
        do {
            var stmt: OpaquePointer?
            let sql = """
                SELECT id, event_id, request_id, status, saved_at_ms
                FROM receipts
                ORDER BY saved_at_ms ASC, id ASC;
                """
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw TimelineStoreError.storageUnavailable(lastErrorMessage())
            }
            defer { sqlite3_finalize(stmt) }
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let id = columnText(stmt, 0),
                      let eventId = columnText(stmt, 1),
                      let requestId = columnText(stmt, 2),
                      let status = columnText(stmt, 3) else { continue }
                receiptsByEvent[eventId, default: []].append(
                    ExportedSaveReceipt(
                        id: id,
                        requestId: requestId,
                        status: status,
                        savedAtMs: sqlite3_column_int64(stmt, 4)
                    )
                )
            }
        }

        // 3. Bulk load captures + events
        var results: [ExportedPersonalEntry] = []
        var stmt: OpaquePointer?
        let sql = """
            SELECT e.id, e.capture_id, c.request_id, c.raw_text, e.summary,
                   e.occurred_at_ms, e.original_tz_id, e.original_utc_offset_s,
                   e.received_at_ms, e.current_version
            FROM events e
            JOIN captures c ON c.id = e.capture_id
            ORDER BY e.seq ASC;
            """
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let eventId = columnText(stmt, 0),
                  let captureId = columnText(stmt, 1),
                  let requestId = columnText(stmt, 2),
                  let rawText = columnText(stmt, 3),
                  let summary = columnText(stmt, 4),
                  let tzId = columnText(stmt, 6) else { continue }
            let occurredMs: Int64? = sqlite3_column_type(stmt, 5) == SQLITE_NULL ? nil : sqlite3_column_int64(stmt, 5)
            results.append(
                ExportedPersonalEntry(
                    eventId: eventId,
                    captureId: captureId,
                    requestId: requestId,
                    rawText: rawText,
                    summary: summary,
                    occurredAtMs: occurredMs,
                    originalTimeZoneId: tzId,
                    originalUtcOffsetSeconds: Int(sqlite3_column_int64(stmt, 7)),
                    receivedAtMs: sqlite3_column_int64(stmt, 8),
                    currentVersion: Int(sqlite3_column_int64(stmt, 9)),
                    versions: versionsByEvent[eventId] ?? [],
                    receipts: receiptsByEvent[eventId] ?? []
                )
            )
        }
        return results
    }

    private func exportLocalResultsLocked() throws -> [ExportedLocalResult] {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        let sql = """
            SELECT id, entry_id, add_request_id, source_version_number, category,
                   value_cents, cups, promise_text, state, revision, created_at_ms, updated_at_ms
            FROM local_results
            ORDER BY seq ASC;
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        var out: [ExportedLocalResult] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let id = columnText(stmt, 0),
                  let entryId = columnText(stmt, 1),
                  let addReqId = columnText(stmt, 2),
                  let category = columnText(stmt, 4),
                  let state = columnText(stmt, 8) else { continue }
            let valueCents: Int? = sqlite3_column_type(stmt, 5) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(stmt, 5))
            let cups: Int? = sqlite3_column_type(stmt, 6) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(stmt, 6))
            out.append(
                ExportedLocalResult(
                    id: id,
                    entryId: entryId,
                    addRequestId: addReqId,
                    sourceVersionNumber: Int(sqlite3_column_int64(stmt, 3)),
                    category: category,
                    valueCents: valueCents,
                    cups: cups,
                    promiseText: columnText(stmt, 7),
                    state: state,
                    revision: Int(sqlite3_column_int64(stmt, 9)),
                    createdAtMs: sqlite3_column_int64(stmt, 10),
                    updatedAtMs: sqlite3_column_int64(stmt, 11)
                )
            )
        }
        return out
    }

    private func exportLocalResultReceiptsLocked() throws -> [ExportedLocalResultReceipt] {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        var itemsByReceipt: [String: [String]] = [:]
        do {
            var stmt: OpaquePointer?
            let sql = "SELECT receipt_id, result_id FROM local_result_receipt_items ORDER BY receipt_id ASC, seq ASC;"
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw TimelineStoreError.storageUnavailable(lastErrorMessage())
            }
            defer { sqlite3_finalize(stmt) }
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let receiptId = columnText(stmt, 0), let resultId = columnText(stmt, 1) {
                    itemsByReceipt[receiptId, default: []].append(resultId)
                }
            }
        }

        var out: [ExportedLocalResultReceipt] = []
        var stmt: OpaquePointer?
        let sql = "SELECT id, entry_id, request_id, confirmed_at_ms FROM local_result_receipts ORDER BY confirmed_at_ms ASC, id ASC;"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let id = columnText(stmt, 0),
                  let entryId = columnText(stmt, 1),
                  let requestId = columnText(stmt, 2) else { continue }
            out.append(
                ExportedLocalResultReceipt(
                    id: id,
                    entryId: entryId,
                    requestId: requestId,
                    confirmedAtMs: sqlite3_column_int64(stmt, 3),
                    resultIds: itemsByReceipt[id] ?? []
                )
            )
        }
        return out
    }

    private func exportQuickCoffeeLogsLocked() throws -> [ExportedQuickCoffeeLog] {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        let sql = """
            SELECT id, request_id, occurred_at_ms, original_tz_id, original_utc_offset_s,
                   occurred_day, received_at_ms, caffeine_mg, state, revision, created_at_ms, updated_at_ms
            FROM quick_coffee_logs
            ORDER BY seq ASC;
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        var out: [ExportedQuickCoffeeLog] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let id = columnText(stmt, 0),
                  let requestId = columnText(stmt, 1),
                  let tzId = columnText(stmt, 3),
                  let day = columnText(stmt, 5),
                  let state = columnText(stmt, 8) else { continue }
            let caffeine: Int? = sqlite3_column_type(stmt, 7) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(stmt, 7))
            out.append(
                ExportedQuickCoffeeLog(
                    id: id,
                    requestId: requestId,
                    occurredAtMs: sqlite3_column_int64(stmt, 2),
                    originalTimeZoneId: tzId,
                    originalUtcOffsetSeconds: Int(sqlite3_column_int64(stmt, 4)),
                    occurredDay: day,
                    receivedAtMs: sqlite3_column_int64(stmt, 6),
                    caffeineMg: caffeine,
                    state: state,
                    revision: Int(sqlite3_column_int64(stmt, 9)),
                    createdAtMs: sqlite3_column_int64(stmt, 10),
                    updatedAtMs: sqlite3_column_int64(stmt, 11)
                )
            )
        }
        return out
    }

    private func exportMattersLocked() throws -> [ExportedMatter] {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        var historyByMatter: [String: [ExportedMatterHistoryEvent]] = [:]
        do {
            var stmt: OpaquePointer?
            let sql = """
                SELECT id, matter_id, kind, from_state, to_state, detail, trigger_at_ms,
                       waiting_on, occurred_at_ms, original_tz_id, original_utc_offset_s
                FROM matter_history
                ORDER BY matter_id ASC, seq ASC;
                """
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw TimelineStoreError.storageUnavailable(lastErrorMessage())
            }
            defer { sqlite3_finalize(stmt) }
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let id = columnText(stmt, 0),
                      let matterId = columnText(stmt, 1),
                      let kind = columnText(stmt, 2),
                      let toState = columnText(stmt, 4),
                      let detail = columnText(stmt, 5),
                      let tzId = columnText(stmt, 9) else { continue }
                let triggerMs: Int64? = sqlite3_column_type(stmt, 6) == SQLITE_NULL ? nil : sqlite3_column_int64(stmt, 6)
                historyByMatter[matterId, default: []].append(
                    ExportedMatterHistoryEvent(
                        id: id,
                        kind: kind,
                        fromState: columnText(stmt, 3),
                        toState: toState,
                        detail: detail,
                        triggerAtMs: triggerMs,
                        waitingOn: columnText(stmt, 7),
                        occurredAtMs: sqlite3_column_int64(stmt, 8),
                        originalTimeZoneId: tzId,
                        originalUtcOffsetSeconds: Int(sqlite3_column_int64(stmt, 10))
                    )
                )
            }
        }

        var out: [ExportedMatter] = []
        var stmt: OpaquePointer?
        let sql = """
            SELECT id, source_local_result_id, source_entry_id, source_version_number, title,
                   next_step, state, trigger_at_ms, original_tz_id, original_utc_offset_s,
                   waiting_on, terminal_reason, paused_reason, revision, created_at_ms, updated_at_ms
            FROM matters
            ORDER BY seq ASC;
            """
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let id = columnText(stmt, 0),
                  let srcResultId = columnText(stmt, 1),
                  let srcEntryId = columnText(stmt, 2),
                  let title = columnText(stmt, 4),
                  let nextStep = columnText(stmt, 5),
                  let state = columnText(stmt, 6),
                  let tzId = columnText(stmt, 8) else { continue }
            let triggerMs: Int64? = sqlite3_column_type(stmt, 7) == SQLITE_NULL ? nil : sqlite3_column_int64(stmt, 7)
            out.append(
                ExportedMatter(
                    id: id,
                    sourceLocalResultId: srcResultId,
                    sourceEntryId: srcEntryId,
                    sourceVersionNumber: Int(sqlite3_column_int64(stmt, 3)),
                    title: title,
                    nextStep: nextStep,
                    state: state,
                    triggerAtMs: triggerMs,
                    originalTimeZoneId: tzId,
                    originalUtcOffsetSeconds: Int(sqlite3_column_int64(stmt, 9)),
                    waitingOn: columnText(stmt, 10),
                    terminalReason: columnText(stmt, 11),
                    pausedReason: columnText(stmt, 12),
                    revision: Int(sqlite3_column_int64(stmt, 13)),
                    createdAtMs: sqlite3_column_int64(stmt, 14),
                    updatedAtMs: sqlite3_column_int64(stmt, 15),
                    history: historyByMatter[id] ?? []
                )
            )
        }
        return out
    }

    /// Exports ONLY local link metadata (`spend_candidate_links`), NEVER joining `space_entries`.
    private func exportSpendLinksMetadataLocked() throws -> [ExportedSpendLinkMetadata] {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        let sql = """
            SELECT local_result_id, source_id, source_entry_id, state, revision, updated_at_ms
            FROM spend_candidate_links
            ORDER BY local_result_id ASC;
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        var out: [ExportedSpendLinkMetadata] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let localResultId = columnText(stmt, 0),
                  let state = columnText(stmt, 3) else { continue }
            out.append(
                ExportedSpendLinkMetadata(
                    localResultId: localResultId,
                    sourceId: columnText(stmt, 1),
                    sourceEntryId: columnText(stmt, 2),
                    state: state,
                    revision: Int(sqlite3_column_int64(stmt, 4)),
                    updatedAtMs: sqlite3_column_int64(stmt, 5)
                )
            )
        }
        return out
    }

    private func exportSavedLinksLocked() throws -> [ExportedSavedLink] {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }

        var excerptsByLink: [String: [ExportedSavedLinkExcerpt]] = [:]
        do {
            var stmt: OpaquePointer?
            let sql = "SELECT id, link_id, request_id, text, received_at_ms FROM saved_link_excerpts ORDER BY link_id ASC, seq ASC;"
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw TimelineStoreError.storageUnavailable(lastErrorMessage())
            }
            defer { sqlite3_finalize(stmt) }
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let id = columnText(stmt, 0),
                      let linkId = columnText(stmt, 1),
                      let requestId = columnText(stmt, 2),
                      let text = columnText(stmt, 3) else { continue }
                excerptsByLink[linkId, default: []].append(
                    ExportedSavedLinkExcerpt(
                        id: id,
                        requestId: requestId,
                        text: text,
                        receivedAtMs: sqlite3_column_int64(stmt, 4)
                    )
                )
            }
        }

        var requestsByLink: [String: [ExportedSavedLinkRequest]] = [:]
        do {
            var stmt: OpaquePointer?
            let sql = "SELECT request_id, link_id, mode, imported_at_ms FROM saved_link_requests ORDER BY imported_at_ms ASC, request_id ASC;"
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw TimelineStoreError.storageUnavailable(lastErrorMessage())
            }
            defer { sqlite3_finalize(stmt) }
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let requestId = columnText(stmt, 0),
                      let linkId = columnText(stmt, 1),
                      let mode = columnText(stmt, 2) else { continue }
                requestsByLink[linkId, default: []].append(
                    ExportedSavedLinkRequest(
                        requestId: requestId,
                        mode: mode,
                        importedAtMs: sqlite3_column_int64(stmt, 3)
                    )
                )
            }
        }

        var out: [ExportedSavedLink] = []
        var stmt: OpaquePointer?
        let sql = "SELECT id, url, source, received_at_ms, imported_at_ms FROM saved_links ORDER BY seq ASC;"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let id = columnText(stmt, 0),
                  let url = columnText(stmt, 1),
                  let source = columnText(stmt, 2) else { continue }
            out.append(
                ExportedSavedLink(
                    id: id,
                    url: url,
                    source: source,
                    receivedAtMs: sqlite3_column_int64(stmt, 3),
                    importedAtMs: sqlite3_column_int64(stmt, 4),
                    excerpts: excerptsByLink[id] ?? [],
                    requestReceipts: requestsByLink[id] ?? []
                )
            )
        }
        return out
    }

    private func exportScreenshotExtractionsLocked() throws -> [ExportedScreenshotExtraction] {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        let sql = """
            SELECT id, content_sha256, entry_id, local_result_id, protected_image_path,
                   amount_cents, selected_label, observations_json, candidates_json,
                   ignored_instructions_json, created_at_ms, updated_at_ms
            FROM screenshot_extractions
            ORDER BY seq ASC;
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        let decoder = JSONDecoder()
        var out: [ExportedScreenshotExtraction] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let id = columnText(stmt, 0),
                  let sha = columnText(stmt, 1),
                  let entryId = columnText(stmt, 2),
                  let localResultId = columnText(stmt, 3),
                  let path = columnText(stmt, 4),
                  let label = columnText(stmt, 6),
                  let obsJSON = columnText(stmt, 7),
                  let candJSON = columnText(stmt, 8),
                  let ignoredJSON = columnText(stmt, 9) else { continue }
            let observations = (try? decoder.decode([ScreenshotTextObservation].self, from: Data(obsJSON.utf8))) ?? []
            let candidates = (try? decoder.decode([ScreenshotAmountCandidate].self, from: Data(candJSON.utf8))) ?? []
            let ignored = (try? decoder.decode([String].self, from: Data(ignoredJSON.utf8))) ?? []
            out.append(
                ExportedScreenshotExtraction(
                    id: id,
                    contentSha256: sha,
                    entryId: entryId,
                    localResultId: localResultId,
                    protectedImagePath: path,
                    amountCents: Int(sqlite3_column_int64(stmt, 5)),
                    selectedLabel: label,
                    observations: observations,
                    candidates: candidates,
                    ignoredInstructions: ignored,
                    createdAtMs: sqlite3_column_int64(stmt, 10),
                    updatedAtMs: sqlite3_column_int64(stmt, 11)
                )
            )
        }
        return out
    }

    private func exportPlacesLocked() throws -> [ExportedPlace] {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        let sql = """
            SELECT id, name, city, status, first_visited_day, saved_link_id,
                   source_title, source_url, source_excerpt, link_marked_unavailable,
                   revision, created_at_ms, updated_at_ms
            FROM places
            ORDER BY seq ASC;
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        var out: [ExportedPlace] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let id = columnText(stmt, 0),
                  let name = columnText(stmt, 1),
                  let city = columnText(stmt, 2),
                  let status = columnText(stmt, 3),
                  let sourceTitle = columnText(stmt, 6),
                  let sourceUrl = columnText(stmt, 7),
                  let sourceExcerpt = columnText(stmt, 8) else { continue }
            out.append(
                ExportedPlace(
                    id: id,
                    name: name,
                    city: city,
                    status: status,
                    firstVisitedDay: columnText(stmt, 4),
                    savedLinkId: columnText(stmt, 5),
                    sourceTitle: sourceTitle,
                    sourceUrl: sourceUrl,
                    sourceExcerpt: sourceExcerpt,
                    linkMarkedUnavailable: sqlite3_column_int64(stmt, 9) != 0,
                    revision: Int(sqlite3_column_int64(stmt, 10)),
                    createdAtMs: sqlite3_column_int64(stmt, 11),
                    updatedAtMs: sqlite3_column_int64(stmt, 12)
                )
            )
        }
        return out
    }

    private func exportPhotoReviewOverridesLocked() throws -> ExportedPhotoReviewOverrides {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        var hiddenDays: [String] = []
        do {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT day FROM photo_hidden_days ORDER BY day ASC;", -1, &stmt, nil) == SQLITE_OK,
                  let stmt else {
                throw TimelineStoreError.storageUnavailable(lastErrorMessage())
            }
            defer { sqlite3_finalize(stmt) }
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let day = columnText(stmt, 0) {
                    hiddenDays.append(day)
                }
            }
        }

        // Only user_replaced overrides are exported; automatic photo recommendation cache is excluded.
        var overrides: [ExportedPhotoOverride] = []
        do {
            var stmt: OpaquePointer?
            let sql = """
                SELECT day, photo_local_identifier, reason_code, source
                FROM photo_recommendations
                WHERE source = 'user_replaced'
                ORDER BY day ASC;
                """
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw TimelineStoreError.storageUnavailable(lastErrorMessage())
            }
            defer { sqlite3_finalize(stmt) }
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let day = columnText(stmt, 0),
                      let localId = columnText(stmt, 1),
                      let reason = columnText(stmt, 2),
                      let source = columnText(stmt, 3) else { continue }
                overrides.append(
                    ExportedPhotoOverride(
                        day: day,
                        photoLocalIdentifier: localId,
                        reasonCode: reason,
                        source: source
                    )
                )
            }
        }
        return ExportedPhotoReviewOverrides(
            hiddenDays: hiddenDays,
            userReplacedRecommendations: overrides
        )
    }

    // MARK: - File-Backed Storage Helpers

    private var protectedScreenshotsDirectoryURL: URL {
        storageURL.deletingLastPathComponent().appendingPathComponent("screenshots", isDirectory: true)
    }

    private func countProtectedScreenshotFiles() -> Int {
        let fm = FileManager.default
        let dir = protectedScreenshotsDirectoryURL
        guard fm.fileExists(atPath: dir.path),
              let urls = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isRegularFileKey]) else {
            return 0
        }
        return urls.filter { url in
            (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }.count
    }

    private func clearProtectedScreenshotFiles() throws {
        let fm = FileManager.default
        let dir = protectedScreenshotsDirectoryURL
        guard fm.fileExists(atPath: dir.path) else { return }
        let urls = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        for url in urls {
            try fm.removeItem(at: url)
        }
    }

    private func countShareQueueArtifacts(shareQueue: ShareHandoffQueue?) -> Int {
        guard let shareQueue else { return 0 }
        let fm = FileManager.default
        var count = 0
        if fm.fileExists(atPath: shareQueue.inboxDirectory.path),
           let inbox = try? fm.contentsOfDirectory(at: shareQueue.inboxDirectory, includingPropertiesForKeys: nil) {
            count += inbox.filter { !$0.lastPathComponent.hasPrefix(".") }.count
        }
        if fm.fileExists(atPath: shareQueue.rejectedDirectory.path),
           let rejected = try? fm.contentsOfDirectory(at: shareQueue.rejectedDirectory, includingPropertiesForKeys: nil) {
            count += rejected.filter { !$0.lastPathComponent.hasPrefix(".") }.count
        }
        if fm.fileExists(atPath: shareQueue.indexURL.path) {
            count += 1
        }
        return count
    }

    private func clearShareQueueArtifacts(shareQueue: ShareHandoffQueue?) throws {
        guard let shareQueue else { return }
        let fm = FileManager.default
        for directory in [shareQueue.inboxDirectory, shareQueue.rejectedDirectory] {
            if fm.fileExists(atPath: directory.path) {
                let items = try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                for item in items {
                    try fm.removeItem(at: item)
                }
            }
        }
        if fm.fileExists(atPath: shareQueue.indexURL.path) {
            try fm.removeItem(at: shareQueue.indexURL)
        }
    }
}
