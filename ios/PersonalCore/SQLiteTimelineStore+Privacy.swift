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
            INSERT OR IGNORE INTO privacy_meta (key, int_value) VALUES ('preference_memory_epoch', 0);
            INSERT OR IGNORE INTO privacy_meta (key, int_value) VALUES ('brief_source_epoch', 0);
            INSERT OR IGNORE INTO privacy_meta (key, int_value) VALUES ('brief_generation_enabled', 1);
            INSERT OR IGNORE INTO privacy_meta (key, int_value) VALUES ('paired_exchange_enabled', 1);
            """)
    }

    public func fetchPrivacyWipeEpoch() throws -> Int64 {
        try lock.withLock {
            try currentPrivacyWipeEpochLocked()
        }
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
        try lock.withLock {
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
            let reviewMetadataCount = try tableRowCountLocked("entry_review_metadata")
            let todayPreferencesCount = (try tableRowCountLocked("today_pinned_cards"))
                + (try tableRowCountLocked("today_dismissed_matters"))
                + (try tableRowCountLocked("today_on_this_day_settings"))
                + (try tableRowCountLocked("today_on_this_day_mutes"))
            let experimentCaffeineFreeCount = try tableRowCountLocked("experiment_caffeine_free_days")
            let experimentCoffeeLinksCount = try tableRowCountLocked("experiment_coffee_evidence_links")
            let deviceRepairBindingsCount = try tableRowCountLocked("device_repair_bindings")
            let deviceLifecycleDatesCount = try tableRowCountLocked("device_lifecycle_dates")
            let spendAskRecordsCount = try tableRowCountLocked("spend_ask_records")
            let personalPreferencesCount = try tableRowCountLocked("personal_preferences")
            let researchBriefsCount = try tableRowCountLocked("research_briefs")
            let pairedDevicesCount = try tableRowCountLocked("paired_exchange_devices")

            let importedSourcesCount = try tableRowCountLocked("space_sources")
            let importedEntriesCount = try tableRowCountLocked("space_entries")
            let importedSearchIndexCount = try tableRowCountLocked("space_search_index")

            let parseRequestsCount = try tableRowCountLocked("note_parse_requests")
            let parseCandidatesCount = try tableRowCountLocked("note_parse_candidates")
            let spendAskSourceRefsCount = try tableRowCountLocked("spend_ask_source_refs")
            let pairedTransfersCount = try tableRowCountLocked("paired_exchange_transfers")
            let preferenceCacheCount = (try tableRowCountLocked("preference_scope_index"))
                + (try tableRowCountLocked("preference_context_cache"))
                + (try tableRowCountLocked("preference_suppressions"))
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
                PrivacyDataCategoryCount(
                    id: "own.review_metadata",
                    displayName: "回顾可见性与精选标记",
                    ownership: .ownPersonal,
                    itemCount: reviewMetadataCount,
                    unit: "条",
                    exportIncluded: true,
                    ownershipNote: "记录的仅自己看/可分享与精选/隐藏标记"
                ),
                PrivacyDataCategoryCount(
                    id: "own.today_preferences",
                    displayName: "今日页布局与那年今日偏好",
                    ownership: .ownPersonal,
                    itemCount: todayPreferencesCount,
                    unit: "项",
                    exportIncluded: true,
                    ownershipNote: "固定卡片排序/隐藏状态、今日忽略记录及那年今日屏蔽设置"
                ),
                PrivacyDataCategoryCount(
                    id: "own.experiment_caffeine_free",
                    displayName: "明确无咖啡日记录",
                    ownership: .ownPersonal,
                    itemCount: experimentCaffeineFreeCount,
                    unit: "天",
                    exportIncluded: true,
                    ownershipNote: "你主动登记的明确无咖啡/无咖啡因对照日期"
                ),
                PrivacyDataCategoryCount(
                    id: "own.experiment_coffee_links",
                    displayName: "咖啡来源判重关联元数据",
                    ownership: .ownPersonal,
                    itemCount: experimentCoffeeLinksCount,
                    unit: "条",
                    exportIncluded: true,
                    ownershipNote: "仅导出本机咖啡与外来饮食 ID 的关联状态，不含外来正文"
                ),
                PrivacyDataCategoryCount(
                    id: "own.device_repair_bindings",
                    displayName: "设备维修关联元数据",
                    ownership: .ownPersonal,
                    itemCount: deviceRepairBindingsCount,
                    unit: "条",
                    exportIncluded: true,
                    ownershipNote: "仅导出本机维修事项与外来设备 ID 的关联状态，不含外来标题与正文"
                ),
                PrivacyDataCategoryCount(
                    id: "own.device_lifecycle_dates",
                    displayName: "设备启用与停用日期",
                    ownership: .ownPersonal,
                    itemCount: deviceLifecycleDatesCount,
                    unit: "条",
                    exportIncluded: true,
                    ownershipNote: "你为设备记录的本地启用与停用日期（纯日期）"
                ),
                PrivacyDataCategoryCount(
                    id: "own.spend_ask_records",
                    displayName: "消费提问元数据",
                    ownership: .ownPersonal,
                    itemCount: spendAskRecordsCount,
                    unit: "条",
                    exportIncluded: true,
                    ownershipNote: "仅导出问题、时间窗与状态元数据，严禁包含外部金额、商户标题与凭证"
                ),
                PrivacyDataCategoryCount(
                    id: "own.personal_preferences",
                    displayName: "个人偏好与修改记录",
                    ownership: .ownPersonal,
                    itemCount: personalPreferencesCount,
                    unit: "条",
                    exportIncluded: true,
                    ownershipNote: "仅导出已确认的个人偏好与修改记录，已忘记的偏好已彻底移除"
                ),
                PrivacyDataCategoryCount(
                    id: "own.research_briefs",
                    displayName: "专题研究简报",
                    ownership: .ownPersonal,
                    itemCount: researchBriefsCount,
                    unit: "份",
                    exportIncluded: true,
                    ownershipNote: "基于选中收藏摘录生成的带引用专题简报，不含已删除收藏的隐去段落"
                ),
                PrivacyDataCategoryCount(
                    id: "own.paired_exchange_devices",
                    displayName: "已配对设备连接元数据",
                    ownership: .ownPersonal,
                    itemCount: pairedDevicesCount,
                    unit: "台",
                    exportIncluded: true,
                    ownershipNote: "仅导出已配对 Mac 名称与连接状态，严禁导出配对密钥或外来内容"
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
                    id: "derived.spend_ask_source_refs",
                    displayName: "消费提问来源依赖索引",
                    ownership: .derivedLocalCacheAndPending,
                    itemCount: spendAskSourceRefsCount,
                    unit: "条",
                    exportIncluded: false,
                    ownershipNote: "用于来源撤权或清除时立即失效历史提问的本机依赖索引"
                ),
                PrivacyDataCategoryCount(
                    id: "derived.preference_cache",
                    displayName: "偏好索引与脱敏请求缓存",
                    ownership: .derivedLocalCacheAndPending,
                    itemCount: preferenceCacheCount,
                    unit: "条",
                    exportIncluded: false,
                    ownershipNote: "用于范围筛选与脱敏请求对比的本机派生缓存及防复活指纹，不混入个人导出"
                ),
                PrivacyDataCategoryCount(
                    id: "derived.paired_exchange_transfers",
                    displayName: "配对刷新批次与版本记录",
                    ownership: .derivedLocalCacheAndPending,
                    itemCount: pairedTransfersCount,
                    unit: "次",
                    exportIncluded: false,
                    ownershipNote: "仅用于防重复写入与阻止旧版覆盖新版的本机传输批次记录，不混入个人导出"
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
    }

    public func buildPersonalArchiveExport() throws -> PersonalArchiveExport {
        try lock.withLock {
            try buildPersonalArchiveExportLocked()
        }
    }

    public func encodePersonalArchiveExportJSON() throws -> PersonalArchiveExportPayload {
        try encodePersonalArchiveExport()
    }

    public func exportPersonalArchive(to destinationURL: URL) throws -> PersonalExportReceipt {
        let payload = try encodePersonalArchiveExport()

        if faultInjector.consumeFailureIfArmed() {
            throw TimelineStoreError.privacyExportFailed("导出写入失败（模拟故障），原始数据未受影响")
        }

        do {
            let parent = destinationURL.deletingLastPathComponent()
            if !FileManager.default.fileExists(atPath: parent.path) {
                try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            }
            try payload.data.write(to: destinationURL, options: [.atomic, .completeFileProtection])
        } catch {
            throw TimelineStoreError.privacyExportFailed("无法写入导出文件：\(error.localizedDescription)")
        }

        return PersonalExportReceipt(
            schemaVersion: payload.archive.schemaVersion,
            exportedAt: clock.now(),
            ownEntryCount: payload.archive.entries.count,
            totalOwnRecordCount: payload.archive.totalOwnRecordCount,
            excludedImportedSourceCount: payload.excludedImportedSourceCount,
            byteCount: payload.data.count,
            destinationFileName: destinationURL.lastPathComponent
        )
    }

    public func previewDeletion(
        scope: PrivacyDeletionScope,
        shareQueue: ShareHandoffQueue? = nil
    ) throws -> PrivacyDeletionPreview {
        try lock.withLock {
            try computeDeletionPreviewLocked(scope: scope, shareQueue: shareQueue)
        }
    }

    public func confirmDeletion(
        scope: PrivacyDeletionScope,
        shareQueue: ShareHandoffQueue? = nil
    ) throws -> PrivacyDeletionReceipt {
        try lock.withLock {
            if scope == .allLocalData {
                // Refuse claiming a complete all-local wipe if any unregistered SQLite table exists.
                try verifyAllTablesRegisteredLocked()
            }

            let preview = try computeDeletionPreviewLocked(scope: scope, shareQueue: shareQueue)
            let previousEpoch = try currentPrivacyWipeEpochLocked()
            let now = clock.now()
            let nowMs = Self.toEpochMs(now)

            // Phase 1: Atomic SQLite transaction. Any error here rolls back completely so original rows remain intact.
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
                    try runStatement(
                        """
                        UPDATE experiment_coffee_evidence_links
                        SET source_id = NULL, source_entry_id = NULL, state = 'detached',
                            revision = revision + 1, updated_at_ms = ?
                        WHERE state = 'linked';
                        """
                    ) { stmt in
                        sqlite3_bind_int64(stmt, 1, nowMs)
                    }
                    try detachAllBoundDeviceRepairBindingsLocked(nowMs: nowMs)
                    try deleteAllDeviceLifecycleDatesLocked()
                    try invalidateAllSpendAskRecordsForPrivacyWipeLocked(nowMs: nowMs)
                    try runStatement("DELETE FROM space_search_index;", bind: { _ in })
                    try runStatement("DELETE FROM space_entries;", bind: { _ in })
                    try runStatement("DELETE FROM space_sources;", bind: { _ in })
                    try runStatement("DELETE FROM paired_exchange_transfers;", bind: { _ in })
                    try runStatement("DELETE FROM paired_exchange_devices;", bind: { _ in })
                    try runStatement("DELETE FROM note_parse_candidates;", bind: { _ in })
                    try runStatement("DELETE FROM note_parse_requests;", bind: { _ in })
                    try runStatement("DELETE FROM preference_context_cache;", bind: { _ in })
                    // NEVER delete user_replaced overrides here — those belong to ownPersonal data.
                    try runStatement("DELETE FROM photo_recommendations WHERE source = 'automatic';", bind: { _ in })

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
                try bumpPreferenceMemoryEpochLocked()
                try bumpBriefSourceEpochLocked()

                if faultInjector.consumeFailureIfArmed() {
                    throw TimelineStoreError.privacyWipeFailed("清除失败，原始数据未受影响，请重试")
                }

                return try currentPrivacyWipeEpochLocked()
            }

            // Phase 2: Post-commit WAL truncate & file-backed storage cleanup.
            // Because the SQLite transaction is already durably committed, any failure here is
            // reported distinctly as `privacyPartialDeletion` so the UI never claims data was untouched.
            var postCommitFailures: [String] = []

            do {
                try checkpointTruncateWALLocked()
            } catch {
                postCommitFailures.append("wal:\(error.localizedDescription)")
            }

            if scope == .ownPersonalData || scope == .allLocalData {
                do {
                    try clearProtectedScreenshotFiles()
                } catch {
                    postCommitFailures.append("screenshots:\(error.localizedDescription)")
                }
                do {
                    try clearShareQueueArtifacts(shareQueue: shareQueue)
                } catch {
                    postCommitFailures.append("shareQueue:\(error.localizedDescription)")
                }
            }

            applyFileProtection()

            if !postCommitFailures.isEmpty {
                throw TimelineStoreError.privacyPartialDeletion(
                    "部分完成：本机数据库记录已清除，但部分缓存或附件未能删除，已回读最新状态"
                )
            }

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
    }

    // MARK: - Shared Export Encoding Helper

    private func encodePersonalArchiveExport() throws -> PersonalArchiveExportPayload {
        let (archive, excludedImportedCount) = try lock.withLock {
            let built = try buildPersonalArchiveExportLocked()
            let excluded = try tableRowCountLocked("space_sources")
            return (built, excluded)
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data: Data
        do {
            data = try encoder.encode(archive)
        } catch {
            throw TimelineStoreError.privacyExportFailed("个人档案编码失败：\(error.localizedDescription)")
        }
        return PersonalArchiveExportPayload(
            archive: archive,
            data: data,
            excludedImportedSourceCount: excludedImportedCount
        )
    }

    // MARK: - Internal & Private Locked Helpers

    private func deleteOwnPersonalTablesLocked(includeAllPhotoRecommendations: Bool) throws {
        // Strict FK leaf-to-root order so `PRAGMA foreign_keys = ON` always succeeds cleanly.
        try runStatement("DELETE FROM paired_exchange_transfers;", bind: { _ in })
        try runStatement("DELETE FROM paired_exchange_devices;", bind: { _ in })
        try runStatement("DELETE FROM preference_context_cache;", bind: { _ in })
        try runStatement("DELETE FROM preference_scope_index;", bind: { _ in })
        try runStatement("DELETE FROM preference_suppressions;", bind: { _ in })
        try runStatement("DELETE FROM preference_revisions;", bind: { _ in })
        try runStatement("DELETE FROM personal_preferences;", bind: { _ in })
        try runStatement("DELETE FROM spend_ask_source_refs;", bind: { _ in })
        try runStatement("DELETE FROM spend_ask_records;", bind: { _ in })
        try runStatement("DELETE FROM device_repair_bindings;", bind: { _ in })
        try runStatement("DELETE FROM device_lifecycle_dates;", bind: { _ in })
        try runStatement("DELETE FROM experiment_coffee_evidence_links;", bind: { _ in })
        try runStatement("DELETE FROM experiment_caffeine_free_days;", bind: { _ in })
        try runStatement("DELETE FROM today_dismissed_matters;", bind: { _ in })
        try runStatement("DELETE FROM today_pinned_cards;", bind: { _ in })
        try runStatement("DELETE FROM today_on_this_day_mutes;", bind: { _ in })
        try runStatement("DELETE FROM today_on_this_day_settings;", bind: { _ in })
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
        try runStatement("DELETE FROM entry_review_metadata;", bind: { _ in })
        try runStatement("DELETE FROM event_versions;", bind: { _ in })
        try runStatement("DELETE FROM events;", bind: { _ in })
        try runStatement("DELETE FROM captures;", bind: { _ in })
        try runStatement("DELETE FROM quick_coffee_logs;", bind: { _ in })
        try runStatement("DELETE FROM research_brief_citations;", bind: { _ in })
        try runStatement("DELETE FROM research_brief_paragraphs;", bind: { _ in })
        try runStatement("DELETE FROM research_brief_version_sources;", bind: { _ in })
        try runStatement("DELETE FROM research_brief_versions;", bind: { _ in })
        try runStatement("DELETE FROM research_briefs;", bind: { _ in })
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
            let reviewMetadata = try tableRowCountLocked("entry_review_metadata")
            let todayPreferences = (try tableRowCountLocked("today_pinned_cards"))
                + (try tableRowCountLocked("today_dismissed_matters"))
                + (try tableRowCountLocked("today_on_this_day_settings"))
                + (try tableRowCountLocked("today_on_this_day_mutes"))
            let experimentCaffeineFree = try tableRowCountLocked("experiment_caffeine_free_days")
            let experimentCoffeeLinks = try tableRowCountLocked("experiment_coffee_evidence_links")
            let deviceRepairBindings = try tableRowCountLocked("device_repair_bindings")
            let deviceLifecycleDates = try tableRowCountLocked("device_lifecycle_dates")
            let spendAskRecords = try tableRowCountLocked("spend_ask_records")
            let spendAskSourceRefs = try tableRowCountLocked("spend_ask_source_refs")
            let personalPreferences = try tableRowCountLocked("personal_preferences")
            let researchBriefs = try tableRowCountLocked("research_briefs")
            let pairedDevices = try tableRowCountLocked("paired_exchange_devices")
            let pairedTransfers = try tableRowCountLocked("paired_exchange_transfers")
            let preferenceDerivedCache = (try tableRowCountLocked("preference_scope_index"))
                + (try tableRowCountLocked("preference_context_cache"))
                + (try tableRowCountLocked("preference_suppressions"))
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
                PrivacyDeletionImpactItem(id: "own.review_metadata", displayName: "回顾可见性与精选标记", count: reviewMetadata, unit: "条", actionSummary: "清除"),
                PrivacyDeletionImpactItem(id: "own.today_preferences", displayName: "今日页布局与那年今日偏好", count: todayPreferences, unit: "项", actionSummary: "清除"),
                PrivacyDeletionImpactItem(id: "own.experiment_caffeine_free", displayName: "明确无咖啡日记录", count: experimentCaffeineFree, unit: "天", actionSummary: "清除"),
                PrivacyDeletionImpactItem(id: "own.experiment_coffee_links", displayName: "咖啡来源判重关联元数据", count: experimentCoffeeLinks, unit: "条", actionSummary: "清除"),
                PrivacyDeletionImpactItem(id: "own.device_repair_bindings", displayName: "设备维修关联元数据", count: deviceRepairBindings, unit: "条", actionSummary: "清除"),
                PrivacyDeletionImpactItem(id: "own.device_lifecycle_dates", displayName: "设备启用与停用日期", count: deviceLifecycleDates, unit: "条", actionSummary: "清除"),
                PrivacyDeletionImpactItem(id: "own.spend_ask_records", displayName: "消费提问历史记录", count: spendAskRecords, unit: "条", actionSummary: "清除"),
                PrivacyDeletionImpactItem(id: "own.personal_preferences", displayName: "个人偏好与修改记录", count: personalPreferences, unit: "条", actionSummary: "清除"),
                PrivacyDeletionImpactItem(id: "own.research_briefs", displayName: "专题研究简报", count: researchBriefs, unit: "份", actionSummary: "清除"),
                PrivacyDeletionImpactItem(id: "own.paired_exchange_devices", displayName: "已配对设备连接元数据", count: pairedDevices, unit: "台", actionSummary: "清除并抹除本机配对密钥"),
                PrivacyDeletionImpactItem(id: "derived.paired_exchange_transfers", displayName: "配对刷新批次与版本记录", count: pairedTransfers, unit: "次", actionSummary: "清除"),
                PrivacyDeletionImpactItem(id: "derived.spend_ask_source_refs", displayName: "消费提问来源依赖索引", count: spendAskSourceRefs, unit: "条", actionSummary: "清除"),
                PrivacyDeletionImpactItem(id: "derived.preference_cache", displayName: "偏好索引与脱敏请求缓存", count: preferenceDerivedCache, unit: "条", actionSummary: "清除"),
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
            let photoLabel: String
            if photoCacheOnlyAuto {
                photoCount = try queryCountLocked("SELECT COUNT(*) FROM photo_recommendations WHERE source = 'automatic';")
                photoLabel = "自动照片推荐缓存"
            } else {
                photoCount = try tableRowCountLocked("photo_recommendations")
                photoLabel = "照片推荐缓存"
            }
            items.append(PrivacyDeletionImpactItem(id: "derived.photo_cache", displayName: photoLabel, count: photoCount, unit: "条", actionSummary: "清除"))
            if includeSpendDetach {
                let linkedSpend = try queryCountLocked("SELECT COUNT(*) FROM spend_candidate_links WHERE state = 'linked';")
                items.append(PrivacyDeletionImpactItem(
                    id: "own.spend_links.detach",
                    displayName: "已关联支出候选",
                    count: linkedSpend,
                    unit: "条",
                    actionSummary: "断开关联（保留本机候选）"
                ))
                let linkedCoffee = try queryCountLocked("SELECT COUNT(*) FROM experiment_coffee_evidence_links WHERE state = 'linked';")
                items.append(PrivacyDeletionImpactItem(
                    id: "own.experiment_coffee_links.detach",
                    displayName: "已关联咖啡来源判重记录",
                    count: linkedCoffee,
                    unit: "条",
                    actionSummary: "断开关联（保留本机咖啡记录）"
                ))
                let boundDeviceRepairs = try queryCountLocked("SELECT COUNT(*) FROM device_repair_bindings WHERE state = 'bound';")
                items.append(PrivacyDeletionImpactItem(
                    id: "own.device_repair_bindings.detach",
                    displayName: "已关联设备维修事项",
                    count: boundDeviceRepairs,
                    unit: "条",
                    actionSummary: "断开关联并清除来源标题（保留本机事项）"
                ))
                let deviceLifecycleDates = try tableRowCountLocked("device_lifecycle_dates")
                items.append(PrivacyDeletionImpactItem(
                    id: "own.device_lifecycle_dates.revoke",
                    displayName: "关联外部设备的启用与停用日期",
                    count: deviceLifecycleDates,
                    unit: "条",
                    actionSummary: "随来源一并清除"
                ))
                let activeSpendAsks = try queryCountLocked(
                    "SELECT COUNT(*) FROM spend_ask_records WHERE status != 'invalidated_source_revoked';"
                )
                items.append(PrivacyDeletionImpactItem(
                    id: "own.spend_ask_records.invalidate",
                    displayName: "历史消费提问结果",
                    count: activeSpendAsks,
                    unit: "条",
                    actionSummary: "立即失效并清除金额与凭证缓存（保留提问元数据）"
                ))
                let spendAskRefs = try tableRowCountLocked("spend_ask_source_refs")
                items.append(PrivacyDeletionImpactItem(
                    id: "derived.spend_ask_source_refs",
                    displayName: "消费提问来源依赖索引",
                    count: spendAskRefs,
                    unit: "条",
                    actionSummary: "清除"
                ))
                let prefContextCache = try tableRowCountLocked("preference_context_cache")
                items.append(PrivacyDeletionImpactItem(
                    id: "derived.preference_context_cache",
                    displayName: "偏好脱敏请求预览缓存",
                    count: prefContextCache,
                    unit: "条",
                    actionSummary: "清除"
                ))
                let pairedDevicesCount = try tableRowCountLocked("paired_exchange_devices")
                items.append(PrivacyDeletionImpactItem(
                    id: "own.paired_exchange_devices.revoke",
                    displayName: "已配对设备与本机密钥",
                    count: pairedDevicesCount,
                    unit: "台",
                    actionSummary: "随来源一并断开并清除"
                ))
                let pairedTransfersCount = try tableRowCountLocked("paired_exchange_transfers")
                items.append(PrivacyDeletionImpactItem(
                    id: "derived.paired_exchange_transfers",
                    displayName: "配对刷新批次与版本记录",
                    count: pairedTransfersCount,
                    unit: "次",
                    actionSummary: "清除"
                ))
            }
        }

        var unregisteredForPreview: [String] = []
        let preservedSummary: String
        switch scope {
        case .importedSourcesAndCaches:
            try appendImportedAndCacheItems(includeSpendDetach: true, includeParseCache: true, photoCacheOnlyAuto: true)
            preservedSummary = "将保留全部本机自有原文、本地结果、快捷咖啡、事项、个人偏好与修改记录、专题简报、收藏、受保护截图附件、地点记录、照片回顾个人设置、回顾可见性与精选标记、今日页布局与那年今日偏好、明确无咖啡日与咖啡判重元数据、已断开的设备维修关联元数据（关联外部设备的启用与停用日期以及已配对设备连接与密钥将随来源一并清除），以及已失效的消费提问元数据（已清除金额与来源明细）。"
        case .ownPersonalData:
            try appendOwnItems()
            preservedSummary = "将保留已导入的外来只读 Persona 空间副本与搜索索引。"
        case .allLocalData:
            try appendOwnItems()
            try appendImportedAndCacheItems(includeSpendDetach: false, includeParseCache: false, photoCacheOnlyAuto: true)
            let discovered = try discoverSQLiteTablesLocked()
            unregisteredForPreview = PrivacyDataRegistry.unregisteredTables(in: discovered)
            if unregisteredForPreview.isEmpty {
                preservedSummary = "本设备上的全部自有记录、外来只读副本、受保护附件、索引、缓存与待处理任务都将被清空。"
            } else {
                preservedSummary = "发现未登记的数据表（\(unregisteredForPreview.joined(separator: "、"))），无法保证全部本机数据完全清除，禁止执行宣称完整的全部清除。"
            }
        }

        return PrivacyDeletionPreview(
            scope: scope,
            affectedItems: items,
            preservedSummary: preservedSummary,
            externalBoundaryDisclosure: PrivacyDeletionPreview.externalBoundaryDisclosureText,
            unregisteredTables: unregisteredForPreview
        )
    }

    // MARK: - Bulk Single-Pass Export (AC1, AC3, AC5)

    /// Shared SQLite export query helper that strictly verifies `SQLITE_DONE` on termination so
    /// a mid-scan I/O error can never silently emit a truncated `"complete"` archive.
    private func queryExportRowsLocked<T>(
        sql: String,
        context: String,
        map: (OpaquePointer) throws -> T?
    ) throws -> [T] {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.privacyExportFailed("读取\(context)失败：\(lastErrorMessage())")
        }
        defer { sqlite3_finalize(stmt) }
        var rows: [T] = []
        while true {
            let stepResult = sqlite3_step(stmt)
            if stepResult == SQLITE_ROW {
                if let mapped = try map(stmt) {
                    rows.append(mapped)
                }
            } else if stepResult == SQLITE_DONE {
                return rows
            } else {
                throw TimelineStoreError.privacyExportFailed("读取\(context)中断：\(lastErrorMessage())")
            }
        }
    }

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
        let reviewMetadata = try exportEntryReviewMetadataLocked()
        let todayPreferences = try exportTodayPreferencesLocked()
        let experimentPreferences = try exportExperimentPreferencesLocked()
        let deviceAssets = try exportDeviceAssetsLocked()
        let spendAskMetadata = try exportSpendAskMetadataLocked()
        let personalPreferences = try exportPersonalPreferencesLocked()
        let researchBriefs = try exportResearchBriefsLocked()
        let pairedExchangeDevices = try exportPairedExchangeDevicesMetadataLocked()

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
            photoReviewOverrides: photoOverrides,
            entryReviewMetadata: reviewMetadata,
            todayPreferences: todayPreferences,
            experimentPreferences: experimentPreferences,
            deviceAssets: deviceAssets,
            spendAskMetadata: spendAskMetadata,
            personalPreferences: personalPreferences,
            researchBriefs: researchBriefs,
            pairedExchangeDevices: pairedExchangeDevices
        )
    }

    private func exportEntriesLocked() throws -> [ExportedPersonalEntry] {
        // 1. Bulk load all event versions grouped by event_id
        let versionPairs: [(String, ExportedEventVersion)] = try queryExportRowsLocked(
            sql: """
                SELECT id, event_id, version_number, occurred_at_ms, original_tz_id,
                       original_utc_offset_s, date_precision, occurred_day, created_at_ms
                FROM event_versions
                ORDER BY event_id ASC, version_number ASC;
                """,
            context: "时间修正历史"
        ) { stmt in
            guard let id = columnText(stmt, 0),
                  let eventId = columnText(stmt, 1),
                  let tzId = columnText(stmt, 4),
                  let precision = columnText(stmt, 6) else { return nil }
            let occurredMs: Int64? = sqlite3_column_type(stmt, 3) == SQLITE_NULL ? nil : sqlite3_column_int64(stmt, 3)
            return (
                eventId,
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
        var versionsByEvent: [String: [ExportedEventVersion]] = [:]
        for (eventId, version) in versionPairs {
            versionsByEvent[eventId, default: []].append(version)
        }

        // 2. Bulk load all save receipts grouped by event_id
        let receiptPairs: [(String, ExportedSaveReceipt)] = try queryExportRowsLocked(
            sql: """
                SELECT id, event_id, request_id, status, saved_at_ms
                FROM receipts
                ORDER BY saved_at_ms ASC, id ASC;
                """,
            context: "本地保存回执"
        ) { stmt in
            guard let id = columnText(stmt, 0),
                  let eventId = columnText(stmt, 1),
                  let requestId = columnText(stmt, 2),
                  let status = columnText(stmt, 3) else { return nil }
            return (
                eventId,
                ExportedSaveReceipt(
                    id: id,
                    requestId: requestId,
                    status: status,
                    savedAtMs: sqlite3_column_int64(stmt, 4)
                )
            )
        }
        var receiptsByEvent: [String: [ExportedSaveReceipt]] = [:]
        for (eventId, receipt) in receiptPairs {
            receiptsByEvent[eventId, default: []].append(receipt)
        }

        // 3. Bulk load captures + events
        return try queryExportRowsLocked(
            sql: """
                SELECT e.id, e.capture_id, c.request_id, c.raw_text, e.summary,
                       e.occurred_at_ms, e.original_tz_id, e.original_utc_offset_s,
                       e.received_at_ms, e.current_version
                FROM events e
                JOIN captures c ON c.id = e.capture_id
                ORDER BY e.seq ASC;
                """,
            context: "原文与时光记录"
        ) { stmt in
            guard let eventId = columnText(stmt, 0),
                  let captureId = columnText(stmt, 1),
                  let requestId = columnText(stmt, 2),
                  let rawText = columnText(stmt, 3),
                  let summary = columnText(stmt, 4),
                  let tzId = columnText(stmt, 6) else { return nil }
            let occurredMs: Int64? = sqlite3_column_type(stmt, 5) == SQLITE_NULL ? nil : sqlite3_column_int64(stmt, 5)
            return ExportedPersonalEntry(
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
        }
    }

    private func exportLocalResultsLocked() throws -> [ExportedLocalResult] {
        try queryExportRowsLocked(
            sql: """
                SELECT id, entry_id, add_request_id, source_version_number, category,
                       value_cents, cups, promise_text, state, revision, created_at_ms, updated_at_ms
                FROM local_results
                ORDER BY seq ASC;
                """,
            context: "本地结果"
        ) { stmt in
            guard let id = columnText(stmt, 0),
                  let entryId = columnText(stmt, 1),
                  let addReqId = columnText(stmt, 2),
                  let category = columnText(stmt, 4),
                  let state = columnText(stmt, 8) else { return nil }
            let valueCents: Int? = sqlite3_column_type(stmt, 5) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(stmt, 5))
            let cups: Int? = sqlite3_column_type(stmt, 6) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(stmt, 6))
            return ExportedLocalResult(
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
        }
    }

    private func exportLocalResultReceiptsLocked() throws -> [ExportedLocalResultReceipt] {
        let itemPairs: [(String, String)] = try queryExportRowsLocked(
            sql: "SELECT receipt_id, result_id FROM local_result_receipt_items ORDER BY receipt_id ASC, seq ASC;",
            context: "本地结果回执明细"
        ) { stmt in
            guard let receiptId = columnText(stmt, 0), let resultId = columnText(stmt, 1) else { return nil }
            return (receiptId, resultId)
        }
        var itemsByReceipt: [String: [String]] = [:]
        for (receiptId, resultId) in itemPairs {
            itemsByReceipt[receiptId, default: []].append(resultId)
        }

        return try queryExportRowsLocked(
            sql: "SELECT id, entry_id, request_id, confirmed_at_ms FROM local_result_receipts ORDER BY confirmed_at_ms ASC, id ASC;",
            context: "本地结果确认回执"
        ) { stmt in
            guard let id = columnText(stmt, 0),
                  let entryId = columnText(stmt, 1),
                  let requestId = columnText(stmt, 2) else { return nil }
            return ExportedLocalResultReceipt(
                id: id,
                entryId: entryId,
                requestId: requestId,
                confirmedAtMs: sqlite3_column_int64(stmt, 3),
                resultIds: itemsByReceipt[id] ?? []
            )
        }
    }

    private func exportQuickCoffeeLogsLocked() throws -> [ExportedQuickCoffeeLog] {
        try queryExportRowsLocked(
            sql: """
                SELECT id, request_id, occurred_at_ms, original_tz_id, original_utc_offset_s,
                       occurred_day, received_at_ms, caffeine_mg, state, revision, created_at_ms, updated_at_ms
                FROM quick_coffee_logs
                ORDER BY seq ASC;
                """,
            context: "快捷咖啡记录"
        ) { stmt in
            guard let id = columnText(stmt, 0),
                  let requestId = columnText(stmt, 1),
                  let tzId = columnText(stmt, 3),
                  let day = columnText(stmt, 5),
                  let state = columnText(stmt, 8) else { return nil }
            let caffeine: Int? = sqlite3_column_type(stmt, 7) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(stmt, 7))
            return ExportedQuickCoffeeLog(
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
        }
    }

    private func exportMattersLocked() throws -> [ExportedMatter] {
        let historyPairs: [(String, ExportedMatterHistoryEvent)] = try queryExportRowsLocked(
            sql: """
                SELECT id, matter_id, kind, from_state, to_state, detail, trigger_at_ms,
                       waiting_on, occurred_at_ms, original_tz_id, original_utc_offset_s
                FROM matter_history
                ORDER BY matter_id ASC, seq ASC;
                """,
            context: "事项处理过程"
        ) { stmt in
            guard let id = columnText(stmt, 0),
                  let matterId = columnText(stmt, 1),
                  let kind = columnText(stmt, 2),
                  let toState = columnText(stmt, 4),
                  let detail = columnText(stmt, 5),
                  let tzId = columnText(stmt, 9) else { return nil }
            let triggerMs: Int64? = sqlite3_column_type(stmt, 6) == SQLITE_NULL ? nil : sqlite3_column_int64(stmt, 6)
            return (
                matterId,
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
        var historyByMatter: [String: [ExportedMatterHistoryEvent]] = [:]
        for (matterId, event) in historyPairs {
            historyByMatter[matterId, default: []].append(event)
        }

        return try queryExportRowsLocked(
            sql: """
                SELECT id, source_local_result_id, source_entry_id, source_version_number, title,
                       next_step, state, trigger_at_ms, original_tz_id, original_utc_offset_s,
                       waiting_on, terminal_reason, paused_reason, revision, created_at_ms, updated_at_ms
                FROM matters
                ORDER BY seq ASC;
                """,
            context: "跟进事项"
        ) { stmt in
            guard let id = columnText(stmt, 0),
                  let srcResultId = columnText(stmt, 1),
                  let srcEntryId = columnText(stmt, 2),
                  let title = columnText(stmt, 4),
                  let nextStep = columnText(stmt, 5),
                  let state = columnText(stmt, 6),
                  let tzId = columnText(stmt, 8) else { return nil }
            let triggerMs: Int64? = sqlite3_column_type(stmt, 7) == SQLITE_NULL ? nil : sqlite3_column_int64(stmt, 7)
            return ExportedMatter(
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
        }
    }

    /// Exports ONLY local link metadata (`spend_candidate_links`), NEVER joining `space_entries`.
    private func exportSpendLinksMetadataLocked() throws -> [ExportedSpendLinkMetadata] {
        try queryExportRowsLocked(
            sql: """
                SELECT local_result_id, source_id, source_entry_id, state, revision, updated_at_ms
                FROM spend_candidate_links
                ORDER BY local_result_id ASC;
                """,
            context: "支出关联元数据"
        ) { stmt in
            guard let localResultId = columnText(stmt, 0),
                  let state = columnText(stmt, 3) else { return nil }
            return ExportedSpendLinkMetadata(
                localResultId: localResultId,
                sourceId: columnText(stmt, 1),
                sourceEntryId: columnText(stmt, 2),
                state: state,
                revision: Int(sqlite3_column_int64(stmt, 4)),
                updatedAtMs: sqlite3_column_int64(stmt, 5)
            )
        }
    }

    private func exportSavedLinksLocked() throws -> [ExportedSavedLink] {
        let excerptPairs: [(String, ExportedSavedLinkExcerpt)] = try queryExportRowsLocked(
            sql: "SELECT id, link_id, request_id, text, received_at_ms FROM saved_link_excerpts ORDER BY link_id ASC, seq ASC;",
            context: "收藏摘录"
        ) { stmt in
            guard let id = columnText(stmt, 0),
                  let linkId = columnText(stmt, 1),
                  let requestId = columnText(stmt, 2),
                  let text = columnText(stmt, 3) else { return nil }
            return (
                linkId,
                ExportedSavedLinkExcerpt(
                    id: id,
                    requestId: requestId,
                    text: text,
                    receivedAtMs: sqlite3_column_int64(stmt, 4)
                )
            )
        }
        var excerptsByLink: [String: [ExportedSavedLinkExcerpt]] = [:]
        for (linkId, excerpt) in excerptPairs {
            excerptsByLink[linkId, default: []].append(excerpt)
        }

        let requestPairs: [(String, ExportedSavedLinkRequest)] = try queryExportRowsLocked(
            sql: "SELECT request_id, link_id, mode, imported_at_ms FROM saved_link_requests ORDER BY imported_at_ms ASC, request_id ASC;",
            context: "收藏去重记录"
        ) { stmt in
            guard let requestId = columnText(stmt, 0),
                  let linkId = columnText(stmt, 1),
                  let mode = columnText(stmt, 2) else { return nil }
            return (
                linkId,
                ExportedSavedLinkRequest(
                    requestId: requestId,
                    mode: mode,
                    importedAtMs: sqlite3_column_int64(stmt, 3)
                )
            )
        }
        var requestsByLink: [String: [ExportedSavedLinkRequest]] = [:]
        for (linkId, request) in requestPairs {
            requestsByLink[linkId, default: []].append(request)
        }

        return try queryExportRowsLocked(
            sql: "SELECT id, url, source, received_at_ms, imported_at_ms FROM saved_links ORDER BY seq ASC;",
            context: "收藏链接"
        ) { stmt in
            guard let id = columnText(stmt, 0),
                  let url = columnText(stmt, 1),
                  let source = columnText(stmt, 2) else { return nil }
            return ExportedSavedLink(
                id: id,
                url: url,
                source: source,
                receivedAtMs: sqlite3_column_int64(stmt, 3),
                importedAtMs: sqlite3_column_int64(stmt, 4),
                excerpts: excerptsByLink[id] ?? [],
                requestReceipts: requestsByLink[id] ?? []
            )
        }
    }

    private func exportScreenshotExtractionsLocked() throws -> [ExportedScreenshotExtraction] {
        let decoder = JSONDecoder()
        return try queryExportRowsLocked(
            sql: """
                SELECT id, content_sha256, entry_id, local_result_id, protected_image_path,
                       amount_cents, selected_label, observations_json, candidates_json,
                       ignored_instructions_json, created_at_ms, updated_at_ms
                FROM screenshot_extractions
                ORDER BY seq ASC;
                """,
            context: "截图金额核对记录"
        ) { stmt in
            guard let id = columnText(stmt, 0),
                  let sha = columnText(stmt, 1),
                  let entryId = columnText(stmt, 2),
                  let localResultId = columnText(stmt, 3),
                  let path = columnText(stmt, 4),
                  let label = columnText(stmt, 6),
                  let obsJSON = columnText(stmt, 7),
                  let candJSON = columnText(stmt, 8),
                  let ignoredJSON = columnText(stmt, 9) else { return nil }
            let observations = (try? decoder.decode([ScreenshotTextObservation].self, from: Data(obsJSON.utf8))) ?? []
            let candidates = (try? decoder.decode([ScreenshotAmountCandidate].self, from: Data(candJSON.utf8))) ?? []
            let ignored = (try? decoder.decode([String].self, from: Data(ignoredJSON.utf8))) ?? []
            return ExportedScreenshotExtraction(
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
        }
    }

    private func exportPlacesLocked() throws -> [ExportedPlace] {
        try queryExportRowsLocked(
            sql: """
                SELECT id, name, city, status, first_visited_day, saved_link_id,
                       source_title, source_url, source_excerpt, link_marked_unavailable,
                       revision, created_at_ms, updated_at_ms
                FROM places
                ORDER BY seq ASC;
                """,
            context: "地点清单与到访记录"
        ) { stmt in
            guard let id = columnText(stmt, 0),
                  let name = columnText(stmt, 1),
                  let city = columnText(stmt, 2),
                  let status = columnText(stmt, 3),
                  let sourceTitle = columnText(stmt, 6),
                  let sourceUrl = columnText(stmt, 7),
                  let sourceExcerpt = columnText(stmt, 8) else { return nil }
            return ExportedPlace(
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
        }
    }

    private func exportPhotoReviewOverridesLocked() throws -> ExportedPhotoReviewOverrides {
        let hiddenDays: [String] = try queryExportRowsLocked(
            sql: "SELECT day FROM photo_hidden_days ORDER BY day ASC;",
            context: "已隐藏的照片回顾日期"
        ) { stmt in
            columnText(stmt, 0)
        }

        // Only user_replaced overrides are exported; automatic photo recommendation cache is excluded.
        let overrides: [ExportedPhotoOverride] = try queryExportRowsLocked(
            sql: """
                SELECT day, photo_local_identifier, reason_code, source
                FROM photo_recommendations
                WHERE source = 'user_replaced'
                ORDER BY day ASC;
                """,
            context: "照片回顾手动替换记录"
        ) { stmt in
            guard let day = columnText(stmt, 0),
                  let localId = columnText(stmt, 1),
                  let reason = columnText(stmt, 2),
                  let source = columnText(stmt, 3) else { return nil }
            return ExportedPhotoOverride(
                day: day,
                photoLocalIdentifier: localId,
                reasonCode: reason,
                source: source
            )
        }
        return ExportedPhotoReviewOverrides(
            hiddenDays: hiddenDays,
            userReplacedRecommendations: overrides
        )
    }

    private func exportEntryReviewMetadataLocked() throws -> [ExportedEntryReviewMetadata] {
        try queryExportRowsLocked(
            sql: """
                SELECT entry_id, visibility, curation, updated_at_ms
                FROM entry_review_metadata
                ORDER BY entry_id ASC;
                """,
            context: "记录回顾可见性与精选标记"
        ) { stmt in
            guard let entryId = columnText(stmt, 0),
                  let visibility = columnText(stmt, 1),
                  let curation = columnText(stmt, 2) else { return nil }
            return ExportedEntryReviewMetadata(
                entryId: entryId,
                visibility: visibility,
                curation: curation,
                updatedAtMs: sqlite3_column_int64(stmt, 3)
            )
        }
    }

    private func exportTodayPreferencesLocked() throws -> ExportedTodayPreferences {
        let pinnedCards: [ExportedTodayPinnedCard] = try queryExportRowsLocked(
            sql: """
                SELECT card_key, position, is_hidden, updated_at_ms
                FROM today_pinned_cards
                ORDER BY position ASC, card_key ASC;
                """,
            context: "今日固定卡片布局"
        ) { stmt in
            guard let key = columnText(stmt, 0) else { return nil }
            return ExportedTodayPinnedCard(
                cardKey: key,
                position: Int(sqlite3_column_int64(stmt, 1)),
                isHidden: sqlite3_column_int64(stmt, 2) != 0,
                updatedAtMs: sqlite3_column_int64(stmt, 3)
            )
        }

        let dismissedMatters: [ExportedTodayDismissedMatter] = try queryExportRowsLocked(
            sql: """
                SELECT matter_id, dismissed_day, created_at_ms
                FROM today_dismissed_matters
                ORDER BY dismissed_day ASC, matter_id ASC;
                """,
            context: "今日忽略展示记录"
        ) { stmt in
            guard let matterId = columnText(stmt, 0),
                  let day = columnText(stmt, 1) else { return nil }
            return ExportedTodayDismissedMatter(
                matterId: matterId,
                dismissedDay: day,
                createdAtMs: sqlite3_column_int64(stmt, 2)
            )
        }

        let enabledRows: [Bool] = try queryExportRowsLocked(
            sql: """
                SELECT is_enabled
                FROM today_on_this_day_settings
                WHERE singleton_id = 1
                LIMIT 1;
                """,
            context: "那年今日开关设置"
        ) { stmt in
            sqlite3_column_int64(stmt, 0) != 0
        }

        let muteRanges: [ExportedTodayOnThisDayMute] = try queryExportRowsLocked(
            sql: """
                SELECT id, start_day, end_day, label, created_at_ms
                FROM today_on_this_day_mutes
                ORDER BY start_day ASC, end_day ASC, id ASC;
                """,
            context: "那年今日屏蔽时间段"
        ) { stmt in
            guard let id = columnText(stmt, 0),
                  let startDay = columnText(stmt, 1),
                  let endDay = columnText(stmt, 2) else { return nil }
            return ExportedTodayOnThisDayMute(
                id: id,
                startDay: startDay,
                endDay: endDay,
                label: columnText(stmt, 3),
                createdAtMs: sqlite3_column_int64(stmt, 4)
            )
        }

        return ExportedTodayPreferences(
            pinnedCards: pinnedCards,
            dismissedMatters: dismissedMatters,
            onThisDayEnabled: enabledRows.first,
            onThisDayMuteRanges: muteRanges
        )
    }

    private func exportExperimentPreferencesLocked() throws -> ExportedExperimentPreferences {
        let caffeineFreeDays: [ExportedExperimentCaffeineFreeDay] = try queryExportRowsLocked(
            sql: """
                SELECT day, note, created_at_ms, updated_at_ms
                FROM experiment_caffeine_free_days
                ORDER BY day ASC;
                """,
            context: "明确无咖啡日记录"
        ) { stmt in
            guard let day = columnText(stmt, 0),
                  let note = columnText(stmt, 1) else { return nil }
            return ExportedExperimentCaffeineFreeDay(
                day: day,
                note: note,
                createdAtMs: sqlite3_column_int64(stmt, 2),
                updatedAtMs: sqlite3_column_int64(stmt, 3)
            )
        }

        let coffeeLinks: [ExportedExperimentCoffeeLinkMetadata] = try queryExportRowsLocked(
            sql: """
                SELECT id, local_kind, local_id, source_id, source_entry_id, state, revision, updated_at_ms
                FROM experiment_coffee_evidence_links
                ORDER BY id ASC;
                """,
            context: "咖啡来源判重关联元数据"
        ) { stmt in
            guard let id = columnText(stmt, 0),
                  let localKind = columnText(stmt, 1),
                  let localId = columnText(stmt, 2),
                  let state = columnText(stmt, 5) else { return nil }
            return ExportedExperimentCoffeeLinkMetadata(
                id: id,
                localKind: localKind,
                localId: localId,
                sourceId: columnText(stmt, 3),
                sourceEntryId: columnText(stmt, 4),
                state: state,
                revision: Int(sqlite3_column_int64(stmt, 6)),
                updatedAtMs: sqlite3_column_int64(stmt, 7)
            )
        }

        return ExportedExperimentPreferences(
            caffeineFreeDays: caffeineFreeDays,
            coffeeEvidenceLinks: coffeeLinks
        )
    }

    private func exportDeviceAssetsLocked() throws -> ExportedDeviceAssetsData {
        // Strictly export metadata ONLY — NEVER export `derived_device_title` so zero external title leaks.
        let repairBindings: [ExportedDeviceRepairBindingMetadata] = try queryExportRowsLocked(
            sql: """
                SELECT matter_id, source_id, source_entry_id, state, revision, created_at_ms, updated_at_ms
                FROM device_repair_bindings
                ORDER BY matter_id ASC;
                """,
            context: "设备维修关联元数据"
        ) { stmt in
            guard let matterId = columnText(stmt, 0),
                  let state = columnText(stmt, 3) else { return nil }
            return ExportedDeviceRepairBindingMetadata(
                matterId: matterId,
                sourceId: columnText(stmt, 1),
                sourceEntryId: columnText(stmt, 2),
                state: state,
                revision: Int(sqlite3_column_int64(stmt, 4)),
                createdAtMs: sqlite3_column_int64(stmt, 5),
                updatedAtMs: sqlite3_column_int64(stmt, 6)
            )
        }

        let lifecycleDates: [ExportedDeviceLifecycleDate] = try queryExportRowsLocked(
            sql: """
                SELECT source_id, source_entry_id, start_day, retired_day, updated_at_ms
                FROM device_lifecycle_dates
                ORDER BY source_id ASC, source_entry_id ASC;
                """,
            context: "设备启用与停用日期"
        ) { stmt in
            guard let sourceId = columnText(stmt, 0),
                  let sourceEntryId = columnText(stmt, 1) else { return nil }
            return ExportedDeviceLifecycleDate(
                sourceId: sourceId,
                sourceEntryId: sourceEntryId,
                startDay: columnText(stmt, 2),
                retiredDay: columnText(stmt, 3),
                updatedAtMs: sqlite3_column_int64(stmt, 4)
            )
        }

        return ExportedDeviceAssetsData(
            repairBindings: repairBindings,
            lifecycleDates: lifecycleDates
        )
    }

    private func exportSpendAskMetadataLocked() throws -> [ExportedSpendAskMetadata] {
        // Strictly export metadata ONLY — NEVER export `currency_totals_json` or `coverage_json`
        // so zero external amounts, merchant titles, or voucher citations leak into personal exports.
        try queryExportRowsLocked(
            sql: """
                SELECT id, request_id, question, window_kind, window_start_day, window_end_day_exclusive,
                       window_tz_id, status, channel_version, created_at_ms, updated_at_ms
                FROM spend_ask_records
                ORDER BY created_at_ms DESC, id ASC;
                """,
            context: "消费提问元数据"
        ) { stmt in
            guard let id = columnText(stmt, 0),
                  let requestId = columnText(stmt, 1),
                  let question = columnText(stmt, 2),
                  let windowKind = columnText(stmt, 3),
                  let startDay = columnText(stmt, 4),
                  let endDayExcl = columnText(stmt, 5),
                  let tzId = columnText(stmt, 6),
                  let status = columnText(stmt, 7),
                  let channelVersion = columnText(stmt, 8) else { return nil }
            return ExportedSpendAskMetadata(
                id: id,
                requestId: requestId,
                question: question,
                windowKind: windowKind,
                windowStartDay: startDay,
                windowEndDayExclusive: endDayExcl,
                windowTimeZoneId: tzId,
                status: status,
                channelVersion: channelVersion,
                createdAtMs: sqlite3_column_int64(stmt, 9),
                updatedAtMs: sqlite3_column_int64(stmt, 10)
            )
        }
    }

    private func exportPersonalPreferencesLocked() throws -> [ExportedPersonalPreference] {
        // Export ONLY currently approved preferences; forgotten preferences are deleted from disk
        // and pending unconfirmed candidates are excluded from official personal archives.
        let revisionPairs: [(String, ExportedPreferenceRevision)] = try queryExportRowsLocked(
            sql: """
                SELECT r.id, r.preference_id, r.revision_number, r.kind,
                       r.previous_value, r.new_value, r.previous_scope, r.new_scope,
                       r.previous_expires_on_day, r.new_expires_on_day, r.note, r.created_at_ms
                FROM preference_revisions r
                JOIN personal_preferences p ON p.id = r.preference_id
                WHERE p.status = 'approved'
                ORDER BY r.preference_id ASC, r.revision_number ASC;
                """,
            context: "偏好修改记录"
        ) { stmt in
            guard let id = columnText(stmt, 0),
                  let prefId = columnText(stmt, 1),
                  let kind = columnText(stmt, 3),
                  let note = columnText(stmt, 10) else { return nil }
            return (
                prefId,
                ExportedPreferenceRevision(
                    id: id,
                    revisionNumber: Int(sqlite3_column_int64(stmt, 2)),
                    kind: kind,
                    previousValue: columnText(stmt, 4),
                    newValue: columnText(stmt, 5),
                    previousScope: columnText(stmt, 6),
                    newScope: columnText(stmt, 7),
                    previousExpiresOnDay: columnText(stmt, 8),
                    newExpiresOnDay: columnText(stmt, 9),
                    note: note,
                    createdAtMs: sqlite3_column_int64(stmt, 11)
                )
            )
        }
        var revisionsByPref: [String: [ExportedPreferenceRevision]] = [:]
        for (prefId, rev) in revisionPairs {
            revisionsByPref[prefId, default: []].append(rev)
        }

        return try queryExportRowsLocked(
            sql: """
                SELECT id, value_text, scope, source_origin, source_entry_id, source_quote,
                       expires_on_day, revision, created_at_ms, updated_at_ms
                FROM personal_preferences
                WHERE status = 'approved'
                ORDER BY seq ASC, id ASC;
                """,
            context: "个人偏好"
        ) { stmt in
            guard let id = columnText(stmt, 0),
                  let valueText = columnText(stmt, 1),
                  let scope = columnText(stmt, 2),
                  let origin = columnText(stmt, 3) else { return nil }
            return ExportedPersonalPreference(
                id: id,
                valueText: valueText,
                scope: scope,
                sourceOrigin: origin,
                sourceEntryId: columnText(stmt, 4),
                sourceQuote: columnText(stmt, 5),
                expiresOnDay: columnText(stmt, 6),
                revision: Int(sqlite3_column_int64(stmt, 7)),
                createdAtMs: sqlite3_column_int64(stmt, 8),
                updatedAtMs: sqlite3_column_int64(stmt, 9),
                revisions: revisionsByPref[id] ?? []
            )
        }
    }

    private func exportResearchBriefsLocked() throws -> [ExportedResearchBrief] {
        // Strictly exclude revoked/hidden paragraphs, revoked citations, and revoked version sources
        // so ZERO deleted-source content or metadata can leak into personal archive exports.
        let citationPairs: [(String, ExportedResearchBriefCitation)] = try queryExportRowsLocked(
            sql: """
                SELECT c.id, c.paragraph_id, c.citation_index, c.saved_link_id, c.source_version,
                       c.source_title, c.quoted_span, c.utf16_location, c.utf16_length
                FROM research_brief_citations c
                JOIN research_brief_paragraphs p ON p.id = c.paragraph_id
                WHERE c.is_revoked = 0
                  AND p.is_hidden_revoked = 0
                  AND c.saved_link_id IS NOT NULL
                ORDER BY c.paragraph_id ASC, c.citation_index ASC;
                """,
            context: "专题简报原文引用"
        ) { stmt in
            guard let id = columnText(stmt, 0),
                  let paragraphId = columnText(stmt, 1),
                  let savedLinkId = columnText(stmt, 3),
                  let sourceTitle = columnText(stmt, 5),
                  let quotedSpan = columnText(stmt, 6) else { return nil }
            return (
                paragraphId,
                ExportedResearchBriefCitation(
                    id: id,
                    citationIndex: Int(sqlite3_column_int64(stmt, 2)),
                    savedLinkId: savedLinkId,
                    sourceVersion: Int(sqlite3_column_int64(stmt, 4)),
                    sourceTitle: sourceTitle,
                    quotedSpan: quotedSpan,
                    utf16Location: Int(sqlite3_column_int64(stmt, 7)),
                    utf16Length: Int(sqlite3_column_int64(stmt, 8))
                )
            )
        }
        var citationsByParagraph: [String: [ExportedResearchBriefCitation]] = [:]
        for (pId, cit) in citationPairs {
            citationsByParagraph[pId, default: []].append(cit)
        }

        let paragraphPairs: [(String, ExportedResearchBriefParagraph)] = try queryExportRowsLocked(
            sql: """
                SELECT id, version_id, paragraph_index, paragraph_key, body_text
                FROM research_brief_paragraphs
                WHERE is_hidden_revoked = 0
                ORDER BY version_id ASC, paragraph_index ASC;
                """,
            context: "专题简报段落"
        ) { stmt in
            guard let id = columnText(stmt, 0),
                  let versionId = columnText(stmt, 1),
                  let key = columnText(stmt, 3),
                  let bodyText = columnText(stmt, 4) else { return nil }
            return (
                versionId,
                ExportedResearchBriefParagraph(
                    id: id,
                    paragraphIndex: Int(sqlite3_column_int64(stmt, 2)),
                    paragraphKey: key,
                    bodyText: bodyText,
                    citations: citationsByParagraph[id] ?? []
                )
            )
        }
        var paragraphsByVersion: [String: [ExportedResearchBriefParagraph]] = [:]
        for (vId, p) in paragraphPairs {
            paragraphsByVersion[vId, default: []].append(p)
        }

        let sourcePairs: [(String, ExportedResearchBriefVersionSource)] = try queryExportRowsLocked(
            sql: """
                SELECT id, version_id, saved_link_id, source_title, excerpt_version, content_fingerprint
                FROM research_brief_version_sources
                WHERE is_revoked = 0
                  AND saved_link_id IS NOT NULL
                ORDER BY version_id ASC, seq ASC;
                """,
            context: "专题简报来源版本记录"
        ) { stmt in
            guard let id = columnText(stmt, 0),
                  let versionId = columnText(stmt, 1),
                  let savedLinkId = columnText(stmt, 2),
                  let sourceTitle = columnText(stmt, 3),
                  let fingerprint = columnText(stmt, 5) else { return nil }
            return (
                versionId,
                ExportedResearchBriefVersionSource(
                    id: id,
                    savedLinkId: savedLinkId,
                    sourceTitle: sourceTitle,
                    excerptVersion: Int(sqlite3_column_int64(stmt, 4)),
                    contentFingerprint: fingerprint
                )
            )
        }
        var sourcesByVersion: [String: [ExportedResearchBriefVersionSource]] = [:]
        for (vId, src) in sourcePairs {
            sourcesByVersion[vId, default: []].append(src)
        }

        let versionPairs: [(String, ExportedResearchBriefVersion)] = try queryExportRowsLocked(
            sql: """
                SELECT id, brief_id, version_number, request_id, channel_version, created_at_ms
                FROM research_brief_versions
                ORDER BY brief_id ASC, version_number ASC;
                """,
            context: "专题简报版本历史"
        ) { stmt in
            guard let id = columnText(stmt, 0),
                  let briefId = columnText(stmt, 1),
                  let requestId = columnText(stmt, 3),
                  let channelVersion = columnText(stmt, 4) else { return nil }
            return (
                briefId,
                ExportedResearchBriefVersion(
                    id: id,
                    versionNumber: Int(sqlite3_column_int64(stmt, 2)),
                    requestId: requestId,
                    channelVersion: channelVersion,
                    createdAtMs: sqlite3_column_int64(stmt, 5),
                    sources: sourcesByVersion[id] ?? [],
                    paragraphs: paragraphsByVersion[id] ?? []
                )
            )
        }
        var versionsByBrief: [String: [ExportedResearchBriefVersion]] = [:]
        for (bId, v) in versionPairs {
            versionsByBrief[bId, default: []].append(v)
        }

        return try queryExportRowsLocked(
            sql: """
                SELECT id, title, current_version_number, created_at_ms, updated_at_ms
                FROM research_briefs
                ORDER BY seq ASC;
                """,
            context: "专题研究简报"
        ) { stmt in
            guard let id = columnText(stmt, 0),
                  let title = columnText(stmt, 1) else { return nil }
            return ExportedResearchBrief(
                id: id,
                title: title,
                currentVersionNumber: Int(sqlite3_column_int64(stmt, 2)),
                createdAtMs: sqlite3_column_int64(stmt, 3),
                updatedAtMs: sqlite3_column_int64(stmt, 4),
                versions: versionsByBrief[id] ?? []
            )
        }
    }

    private func exportPairedExchangeDevicesMetadataLocked() throws -> [ExportedPairedExchangeDeviceMetadata] {
        // Strictly metadata-only: NEVER export pairing_secret_hex, verification_code, or external entry payloads.
        try queryExportRowsLocked(
            sql: """
                SELECT peer_device_id, display_name, state, paired_at_ms, revoked_at_ms
                FROM paired_exchange_devices
                ORDER BY paired_at_ms ASC, peer_device_id ASC;
                """,
            context: "已配对设备连接元数据"
        ) { stmt in
            guard let peerId = columnText(stmt, 0),
                  let displayName = columnText(stmt, 1),
                  let state = columnText(stmt, 2) else { return nil }
            let revokedAtMs: Int64? = sqlite3_column_type(stmt, 4) == SQLITE_NULL
                ? nil
                : sqlite3_column_int64(stmt, 4)
            return ExportedPairedExchangeDeviceMetadata(
                peerDeviceId: peerId,
                displayName: displayName,
                state: state,
                pairedAtMs: sqlite3_column_int64(stmt, 3),
                revokedAtMs: revokedAtMs
            )
        }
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
