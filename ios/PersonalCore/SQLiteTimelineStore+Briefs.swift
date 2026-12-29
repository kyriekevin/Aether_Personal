import Foundation
import SQLite3

extension SQLiteTimelineStore: ResearchBriefsStore {
    /// Additive PA-22 tables: archives created by earlier tickets gain empty research-brief tables
    /// on open without altering any existing table or row.
    func createResearchBriefTablesIfNeeded() throws {
        try exec("""
            CREATE TABLE IF NOT EXISTS research_briefs (
                id TEXT PRIMARY KEY NOT NULL,
                title TEXT NOT NULL CHECK (length(trim(title)) > 0),
                current_version_number INTEGER NOT NULL DEFAULT 1 CHECK (current_version_number >= 1),
                seq INTEGER NOT NULL,
                created_at_ms INTEGER NOT NULL,
                updated_at_ms INTEGER NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_research_briefs_updated
                ON research_briefs(updated_at_ms DESC, seq DESC);

            CREATE TABLE IF NOT EXISTS research_brief_versions (
                id TEXT PRIMARY KEY NOT NULL,
                brief_id TEXT NOT NULL REFERENCES research_briefs(id) ON DELETE CASCADE,
                version_number INTEGER NOT NULL CHECK (version_number >= 1),
                request_id TEXT NOT NULL UNIQUE,
                channel_version TEXT NOT NULL,
                excluded_link_only_json TEXT NOT NULL DEFAULT '[]',
                created_at_ms INTEGER NOT NULL,
                UNIQUE(brief_id, version_number)
            );
            CREATE INDEX IF NOT EXISTS idx_research_brief_versions_brief
                ON research_brief_versions(brief_id, version_number ASC);

            CREATE TABLE IF NOT EXISTS research_brief_version_sources (
                id TEXT PRIMARY KEY NOT NULL,
                version_id TEXT NOT NULL REFERENCES research_brief_versions(id) ON DELETE CASCADE,
                saved_link_id TEXT REFERENCES saved_links(id) ON DELETE SET NULL,
                source_title TEXT NOT NULL,
                excerpt_version INTEGER NOT NULL CHECK (excerpt_version >= 1),
                content_fingerprint TEXT NOT NULL,
                is_revoked INTEGER NOT NULL DEFAULT 0,
                seq INTEGER NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_research_brief_version_sources_version
                ON research_brief_version_sources(version_id, seq ASC);
            CREATE INDEX IF NOT EXISTS idx_research_brief_version_sources_link
                ON research_brief_version_sources(saved_link_id);

            CREATE TABLE IF NOT EXISTS research_brief_paragraphs (
                id TEXT PRIMARY KEY NOT NULL,
                version_id TEXT NOT NULL REFERENCES research_brief_versions(id) ON DELETE CASCADE,
                paragraph_index INTEGER NOT NULL CHECK (paragraph_index >= 0),
                paragraph_key TEXT NOT NULL,
                body_text TEXT NOT NULL,
                is_hidden_revoked INTEGER NOT NULL DEFAULT 0,
                UNIQUE(version_id, paragraph_index)
            );
            CREATE INDEX IF NOT EXISTS idx_research_brief_paragraphs_version
                ON research_brief_paragraphs(version_id, paragraph_index ASC);

            CREATE TABLE IF NOT EXISTS research_brief_citations (
                id TEXT PRIMARY KEY NOT NULL,
                paragraph_id TEXT NOT NULL REFERENCES research_brief_paragraphs(id) ON DELETE CASCADE,
                citation_index INTEGER NOT NULL CHECK (citation_index >= 0),
                saved_link_id TEXT REFERENCES saved_links(id) ON DELETE SET NULL,
                source_version INTEGER NOT NULL CHECK (source_version >= 1),
                source_title TEXT NOT NULL,
                quoted_span TEXT NOT NULL,
                utf16_location INTEGER NOT NULL,
                utf16_length INTEGER NOT NULL,
                is_revoked INTEGER NOT NULL DEFAULT 0,
                UNIQUE(paragraph_id, citation_index)
            );
            CREATE INDEX IF NOT EXISTS idx_research_brief_citations_paragraph
                ON research_brief_citations(paragraph_id, citation_index ASC);
            CREATE INDEX IF NOT EXISTS idx_research_brief_citations_link
                ON research_brief_citations(saved_link_id);
            """)
    }

    public func fetchBriefSourceEpoch() throws -> Int64 {
        try lock.withLock {
            try currentBriefSourceEpochLocked()
        }
    }

    func currentBriefSourceEpochLocked() throws -> Int64 {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(
            db,
            "SELECT int_value FROM privacy_meta WHERE key = 'brief_source_epoch' LIMIT 1;",
            -1,
            &stmt,
            nil
        ) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else { return 0 }
        return sqlite3_column_int64(stmt, 0)
    }

    @discardableResult
    func bumpBriefSourceEpochLocked() throws -> Int64 {
        try runStatement(
            """
            INSERT INTO privacy_meta (key, int_value) VALUES ('brief_source_epoch', 1)
            ON CONFLICT(key) DO UPDATE SET int_value = int_value + 1;
            """,
            bind: { _ in }
        )
        return try currentBriefSourceEpochLocked()
    }

    public func fetchBriefGenerationEnabled() throws -> Bool {
        try lock.withLock {
            try currentBriefGenerationEnabledLocked()
        }
    }

    private func currentBriefGenerationEnabledLocked() throws -> Bool {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(
            db,
            "SELECT int_value FROM privacy_meta WHERE key = 'brief_generation_enabled' LIMIT 1;",
            -1,
            &stmt,
            nil
        ) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else { return true }
        return sqlite3_column_int64(stmt, 0) != 0
    }

    public func setBriefGenerationEnabled(_ enabled: Bool) throws {
        try lock.withLock {
            try withTransaction {
                try runStatement(
                    """
                    INSERT INTO privacy_meta (key, int_value) VALUES ('brief_generation_enabled', ?)
                    ON CONFLICT(key) DO UPDATE SET int_value = excluded.int_value;
                    """
                ) { stmt in
                    sqlite3_bind_int64(stmt, 1, enabled ? 1 : 0)
                }
                if faultInjector.consumeFailureIfArmed() {
                    throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
                }
            }
            applyFileProtection()
        }
    }

    /// Updates a saved link's excerpt text atomically, incrementing `excerpt_version` and bumping
    /// `brief_source_epoch` so dependent briefs immediately mark themselves stale and in-flight
    /// brief generations abort cleanly. Identical no-op edits leave version and epoch untouched.
    public func updateSavedLinkExcerpt(linkId: UUID, newText: String) throws -> SavedLink {
        let trimmed = newText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw TimelineStoreError.invalidSharedLink("摘录正文不能为空")
        }

        return try lock.withLock {
            let updated: SavedLink = try withTransaction {
                guard let existing = try savedLinkLocked(id: linkId) else {
                    throw TimelineStoreError.savedLinkNotFound
                }
                // Skip bumping excerpt_version / brief_source_epoch on identical no-op edits.
                if existing.combinedExcerptText == trimmed {
                    return existing
                }
                let nowMs = Self.toEpochMs(clock.now())
                if let firstExcerpt = existing.excerpts.first {
                    try runStatement(
                        "UPDATE saved_link_excerpts SET text = ?, received_at_ms = ? WHERE id = ?;"
                    ) { stmt in
                        sqlite3_bind_text(stmt, 1, trimmed, -1, sqliteTransient)
                        sqlite3_bind_int64(stmt, 2, nowMs)
                        sqlite3_bind_text(stmt, 3, firstExcerpt.id.uuidString, -1, sqliteTransient)
                    }
                    if existing.excerpts.count > 1 {
                        try runStatement(
                            "DELETE FROM saved_link_excerpts WHERE link_id = ? AND id != ?;"
                        ) { stmt in
                            sqlite3_bind_text(stmt, 1, linkId.uuidString, -1, sqliteTransient)
                            sqlite3_bind_text(stmt, 2, firstExcerpt.id.uuidString, -1, sqliteTransient)
                        }
                    }
                } else {
                    try runStatement(
                        """
                        INSERT INTO saved_link_excerpts (id, link_id, request_id, text, received_at_ms, seq)
                        VALUES (?, ?, ?, ?, ?, 1);
                        """
                    ) { stmt in
                        sqlite3_bind_text(stmt, 1, UUID().uuidString, -1, sqliteTransient)
                        sqlite3_bind_text(stmt, 2, linkId.uuidString, -1, sqliteTransient)
                        sqlite3_bind_text(stmt, 3, "edit-\(UUID().uuidString)", -1, sqliteTransient)
                        sqlite3_bind_text(stmt, 4, trimmed, -1, sqliteTransient)
                        sqlite3_bind_int64(stmt, 5, nowMs)
                    }
                }

                try runStatement(
                    "UPDATE saved_links SET excerpt_version = excerpt_version + 1 WHERE id = ?;"
                ) { stmt in
                    sqlite3_bind_text(stmt, 1, linkId.uuidString, -1, sqliteTransient)
                }
                try bumpBriefSourceEpochLocked()

                if faultInjector.consumeFailureIfArmed() {
                    throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
                }

                guard let reloaded = try savedLinkLocked(id: linkId) else {
                    throw TimelineStoreError.savedLinkNotFound
                }
                return reloaded
            }
            applyFileProtection()
            return updated
        }
    }

    /// Toggles per-link research-brief sendability (`saved_links.brief_sendable`).
    /// Turning it OFF keeps the saved link intact while atomically revoking and hiding every brief
    /// paragraph citing that link and bumping `brief_source_epoch`.
    public func setSavedLinkBriefSendable(id: UUID, sendable: Bool) throws -> SavedLink {
        return try lock.withLock {
            let updated: SavedLink = try withTransaction {
                guard let existing = try savedLinkLocked(id: id) else {
                    throw TimelineStoreError.savedLinkNotFound
                }
                if existing.isSendableByUser == sendable {
                    return existing
                }
                try runStatement(
                    "UPDATE saved_links SET brief_sendable = ? WHERE id = ?;"
                ) { stmt in
                    sqlite3_bind_int64(stmt, 1, sendable ? 1 : 0)
                    sqlite3_bind_text(stmt, 2, id.uuidString, -1, sqliteTransient)
                }
                if !sendable {
                    try revokeResearchBriefReferencesLocked(forSavedLinkId: id)
                } else {
                    try bumpBriefSourceEpochLocked()
                }
                if faultInjector.consumeFailureIfArmed() {
                    throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
                }
                guard let reloaded = try savedLinkLocked(id: id) else {
                    throw TimelineStoreError.savedLinkNotFound
                }
                return reloaded
            }
            applyFileProtection()
            return updated
        }
    }

    /// Immediately redacts and hides every brief paragraph citing a deleted or revoked saved link so
    /// ZERO deleted/revoked-source text, quotes, or titles survive in active UI, cold restart, or
    /// personal exports. Paragraphs citing ONLY surviving sources remain completely intact.
    func revokeResearchBriefReferencesLocked(forSavedLinkId linkId: UUID) throws {
        let linkIdText = linkId.uuidString

        // 1. Identify all paragraphs that cite the deleted/revoked link and hide + redact them on disk.
        try runStatement(
            """
            UPDATE research_brief_paragraphs
            SET is_hidden_revoked = 1,
                body_text = ''
            WHERE id IN (
                SELECT DISTINCT paragraph_id
                FROM research_brief_citations
                WHERE saved_link_id = ?
            );
            """
        ) { stmt in
            sqlite3_bind_text(stmt, 1, linkIdText, -1, sqliteTransient)
        }

        // 2. Redact all citations pointing to the deleted/revoked link (and any citations inside now-hidden paragraphs).
        try runStatement(
            """
            UPDATE research_brief_citations
            SET is_revoked = 1,
                saved_link_id = NULL,
                source_title = '',
                quoted_span = '',
                utf16_location = 0,
                utf16_length = 0
            WHERE saved_link_id = ?
               OR paragraph_id IN (
                   SELECT id FROM research_brief_paragraphs WHERE is_hidden_revoked = 1
               );
            """
        ) { stmt in
            sqlite3_bind_text(stmt, 1, linkIdText, -1, sqliteTransient)
        }

        // 3. Redact version source rows referencing the deleted/revoked link so zero title/fingerprint remains.
        try runStatement(
            """
            UPDATE research_brief_version_sources
            SET is_revoked = 1,
                saved_link_id = NULL,
                source_title = '',
                content_fingerprint = ''
            WHERE saved_link_id = ?;
            """
        ) { stmt in
            sqlite3_bind_text(stmt, 1, linkIdText, -1, sqliteTransient)
        }

        // 4. Scrub any matching `savedLinkId` entries from `research_brief_versions.excluded_link_only_json`
        // so deleted link-only IDs/titles never linger on disk.
        try scrubExcludedLinkOnlyJSONLocked(removingSavedLinkId: linkId)

        try bumpBriefSourceEpochLocked()
    }

    private func scrubExcludedLinkOnlyJSONLocked(removingSavedLinkId linkId: UUID) throws {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        var stmt: OpaquePointer?
        let selectSQL = """
            SELECT id, excluded_link_only_json
            FROM research_brief_versions
            WHERE excluded_link_only_json != '[]';
            """
        guard sqlite3_prepare_v2(db, selectSQL, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        var updates: [(versionId: String, cleanedJSON: String)] = []
        let decoder = JSONDecoder()
        let encoder = JSONEncoder()
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let versionId = columnText(stmt, 0),
                  let rawJSON = columnText(stmt, 1) else { continue }
            if let decoded = try? decoder.decode([BriefLinkOnlyExclusion].self, from: Data(rawJSON.utf8)) {
                let filtered = decoded.filter { $0.savedLinkId != linkId }
                if filtered.count != decoded.count {
                    let encoded: String
                    if filtered.isEmpty {
                        encoded = "[]"
                    } else if let data = try? encoder.encode(filtered),
                              let str = String(data: data, encoding: .utf8) {
                        encoded = str
                    } else {
                        encoded = "[]"
                    }
                    updates.append((versionId, encoded))
                }
            } else if rawJSON.localizedCaseInsensitiveContains(linkId.uuidString) {
                updates.append((versionId, "[]"))
            }
        }
        sqlite3_finalize(stmt)

        for update in updates {
            try runStatement(
                "UPDATE research_brief_versions SET excluded_link_only_json = ? WHERE id = ?;"
            ) { updateStmt in
                sqlite3_bind_text(updateStmt, 1, update.cleanedJSON, -1, sqliteTransient)
                sqlite3_bind_text(updateStmt, 2, update.versionId, -1, sqliteTransient)
            }
        }
    }

    public func saveResearchBriefVersion(
        briefId: UUID?,
        title: String,
        requestId: String,
        channelVersion: String,
        sources: [BriefSourceSnapshot],
        paragraphs: [ValidatedBriefParagraph],
        excludedLinkOnlyItems: [BriefLinkOnlyExclusion],
        expectedSourceEpoch: Int64? = nil,
        expectedPrivacyWipeEpoch: Int64? = nil
    ) throws -> ResearchBriefSaveOutcome {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedRequestId = requestId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else {
            throw TimelineStoreError.invalidBrief("简报标题不能为空")
        }
        guard !trimmedRequestId.isEmpty else {
            throw TimelineStoreError.invalidBrief("请求标识不能为空")
        }
        guard !sources.isEmpty, !paragraphs.isEmpty else {
            throw TimelineStoreError.invalidBrief("简报必须包含有效来源摘录与已校验段落")
        }

        return try lock.withLock {
            let outcome: ResearchBriefSaveOutcome = try withTransaction {
                // Idempotent replay check by request_id BEFORE mutating anything.
                if let replay = try findBriefVersionByRequestIdLocked(trimmedRequestId) {
                    return ResearchBriefSaveOutcome(
                        brief: replay.brief,
                        savedVersion: replay.version,
                        wasReplay: true
                    )
                }

                guard try currentBriefGenerationEnabledLocked() else {
                    throw TimelineStoreError.briefGenerationDisabled
                }
                if let expectedPrivacyWipeEpoch {
                    let currentWipeEpoch = try currentPrivacyWipeEpochLocked()
                    guard currentWipeEpoch == expectedPrivacyWipeEpoch else {
                        throw TimelineStoreError.stalePrivacyWipeEpoch
                    }
                }
                if let expectedSourceEpoch {
                    let currentSourceEpoch = try currentBriefSourceEpochLocked()
                    guard currentSourceEpoch == expectedSourceEpoch else {
                        throw TimelineStoreError.staleBriefSourceEpoch
                    }
                }

                // Verify all referenced saved links still exist, remain sendable, and match exact version & fingerprint.
                for src in sources {
                    guard let live = try savedLinkLocked(id: src.savedLinkId),
                          live.isSendableForBrief,
                          live.excerptVersion == src.excerptVersion,
                          live.contentFingerprint == src.contentFingerprint else {
                        throw TimelineStoreError.staleBriefSourceEpoch
                    }
                }

                let nowMs = Self.toEpochMs(clock.now())
                let targetBriefId: UUID
                let nextVersionNumber: Int

                if let briefId {
                    guard let existingCurrentVersion = try currentVersionNumberForBriefLocked(briefId) else {
                        throw TimelineStoreError.briefNotFound
                    }
                    targetBriefId = briefId
                    nextVersionNumber = existingCurrentVersion + 1
                    try runStatement(
                        """
                        UPDATE research_briefs
                        SET title = ?, current_version_number = ?, updated_at_ms = ?
                        WHERE id = ?;
                        """
                    ) { stmt in
                        sqlite3_bind_text(stmt, 1, trimmedTitle, -1, sqliteTransient)
                        sqlite3_bind_int64(stmt, 2, Int64(nextVersionNumber))
                        sqlite3_bind_int64(stmt, 3, nowMs)
                        sqlite3_bind_text(stmt, 4, briefId.uuidString, -1, sqliteTransient)
                    }
                } else {
                    targetBriefId = UUID()
                    nextVersionNumber = 1
                    let nextSeq = try nextSequenceLocked(table: "research_briefs") { .storageUnavailable($0) }
                    try runStatement(
                        """
                        INSERT INTO research_briefs (id, title, current_version_number, seq, created_at_ms, updated_at_ms)
                        VALUES (?, ?, 1, ?, ?, ?);
                        """
                    ) { stmt in
                        sqlite3_bind_text(stmt, 1, targetBriefId.uuidString, -1, sqliteTransient)
                        sqlite3_bind_text(stmt, 2, trimmedTitle, -1, sqliteTransient)
                        sqlite3_bind_int64(stmt, 3, nextSeq)
                        sqlite3_bind_int64(stmt, 4, nowMs)
                        sqlite3_bind_int64(stmt, 5, nowMs)
                    }
                }

                let versionId = UUID()
                let excludedJSON: String
                if let encoded = try? JSONEncoder().encode(excludedLinkOnlyItems),
                   let str = String(data: encoded, encoding: .utf8) {
                    excludedJSON = str
                } else {
                    excludedJSON = "[]"
                }

                try runStatement(
                    """
                    INSERT INTO research_brief_versions
                        (id, brief_id, version_number, request_id, channel_version, excluded_link_only_json, created_at_ms)
                    VALUES (?, ?, ?, ?, ?, ?, ?);
                    """
                ) { stmt in
                    sqlite3_bind_text(stmt, 1, versionId.uuidString, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 2, targetBriefId.uuidString, -1, sqliteTransient)
                    sqlite3_bind_int64(stmt, 3, Int64(nextVersionNumber))
                    sqlite3_bind_text(stmt, 4, trimmedRequestId, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 5, channelVersion, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 6, excludedJSON, -1, sqliteTransient)
                    sqlite3_bind_int64(stmt, 7, nowMs)
                }

                for (srcIdx, src) in sources.enumerated() {
                    try runStatement(
                        """
                        INSERT INTO research_brief_version_sources
                            (id, version_id, saved_link_id, source_title, excerpt_version, content_fingerprint, is_revoked, seq)
                        VALUES (?, ?, ?, ?, ?, ?, 0, ?);
                        """
                    ) { stmt in
                        sqlite3_bind_text(stmt, 1, UUID().uuidString, -1, sqliteTransient)
                        sqlite3_bind_text(stmt, 2, versionId.uuidString, -1, sqliteTransient)
                        sqlite3_bind_text(stmt, 3, src.savedLinkId.uuidString, -1, sqliteTransient)
                        sqlite3_bind_text(stmt, 4, src.sourceTitle, -1, sqliteTransient)
                        sqlite3_bind_int64(stmt, 5, Int64(src.excerptVersion))
                        sqlite3_bind_text(stmt, 6, src.contentFingerprint, -1, sqliteTransient)
                        sqlite3_bind_int64(stmt, 7, Int64(srcIdx))
                    }
                }

                for (pIdx, paragraph) in paragraphs.enumerated() {
                    let paragraphId = UUID()
                    try runStatement(
                        """
                        INSERT INTO research_brief_paragraphs
                            (id, version_id, paragraph_index, paragraph_key, body_text, is_hidden_revoked)
                        VALUES (?, ?, ?, ?, ?, 0);
                        """
                    ) { stmt in
                        sqlite3_bind_text(stmt, 1, paragraphId.uuidString, -1, sqliteTransient)
                        sqlite3_bind_text(stmt, 2, versionId.uuidString, -1, sqliteTransient)
                        sqlite3_bind_int64(stmt, 3, Int64(pIdx))
                        sqlite3_bind_text(stmt, 4, paragraph.paragraphKey, -1, sqliteTransient)
                        sqlite3_bind_text(stmt, 5, paragraph.bodyText, -1, sqliteTransient)
                    }

                    for (cIdx, citation) in paragraph.citations.enumerated() {
                        try runStatement(
                            """
                            INSERT INTO research_brief_citations
                                (id, paragraph_id, citation_index, saved_link_id, source_version, source_title,
                                 quoted_span, utf16_location, utf16_length, is_revoked)
                            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, 0);
                            """
                        ) { stmt in
                            sqlite3_bind_text(stmt, 1, UUID().uuidString, -1, sqliteTransient)
                            sqlite3_bind_text(stmt, 2, paragraphId.uuidString, -1, sqliteTransient)
                            sqlite3_bind_int64(stmt, 3, Int64(cIdx))
                            sqlite3_bind_text(stmt, 4, citation.savedLinkId.uuidString, -1, sqliteTransient)
                            sqlite3_bind_int64(stmt, 5, Int64(citation.sourceVersion))
                            sqlite3_bind_text(stmt, 6, citation.sourceTitle, -1, sqliteTransient)
                            sqlite3_bind_text(stmt, 7, citation.quotedSpan, -1, sqliteTransient)
                            sqlite3_bind_int64(stmt, 8, Int64(citation.utf16Location))
                            sqlite3_bind_int64(stmt, 9, Int64(citation.utf16Length))
                        }
                    }
                }

                if faultInjector.consumeFailureIfArmed() {
                    throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
                }

                guard let savedBrief = try fetchResearchBriefLocked(id: targetBriefId),
                      let savedVersion = savedBrief.version(number: nextVersionNumber) else {
                    throw TimelineStoreError.storageUnavailable("Corrupt research brief row")
                }
                return ResearchBriefSaveOutcome(
                    brief: savedBrief,
                    savedVersion: savedVersion,
                    wasReplay: false
                )
            }
            applyFileProtection()
            return outcome
        }
    }

    public func fetchResearchBriefs() throws -> [ResearchBrief] {
        try lock.withLock {
            try fetchResearchBriefsLocked(whereClause: nil, bind: nil)
        }
    }

    public func fetchResearchBrief(id: UUID) throws -> ResearchBrief? {
        try lock.withLock {
            try fetchResearchBriefLocked(id: id)
        }
    }

    public func deleteResearchBrief(id: UUID) throws {
        try lock.withLock {
            try withTransaction {
                try runStatement("DELETE FROM research_briefs WHERE id = ?;") { stmt in
                    sqlite3_bind_text(stmt, 1, id.uuidString, -1, sqliteTransient)
                }
                if faultInjector.consumeFailureIfArmed() {
                    throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
                }
            }
            applyFileProtection()
        }
    }

    // MARK: - Private Locked Helpers

    private func currentVersionNumberForBriefLocked(_ briefId: UUID) throws -> Int? {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(
            db,
            "SELECT current_version_number FROM research_briefs WHERE id = ? LIMIT 1;",
            -1,
            &stmt,
            nil
        ) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, briefId.uuidString, -1, sqliteTransient)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return Int(sqlite3_column_int64(stmt, 0))
    }

    private func findBriefVersionByRequestIdLocked(
        _ requestId: String
    ) throws -> (brief: ResearchBrief, version: ResearchBriefVersion)? {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(
            db,
            "SELECT brief_id, version_number FROM research_brief_versions WHERE request_id = ? LIMIT 1;",
            -1,
            &stmt,
            nil
        ) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, requestId, -1, sqliteTransient)
        guard sqlite3_step(stmt) == SQLITE_ROW,
              let briefIdText = columnText(stmt, 0),
              let briefId = UUID(uuidString: briefIdText) else {
            return nil
        }
        let versionNumber = Int(sqlite3_column_int64(stmt, 1))
        guard let brief = try fetchResearchBriefLocked(id: briefId),
              let version = brief.version(number: versionNumber) else {
            return nil
        }
        return (brief, version)
    }

    private func fetchResearchBriefLocked(id: UUID) throws -> ResearchBrief? {
        try fetchResearchBriefsLocked(whereClause: "WHERE id = ?") { stmt in
            sqlite3_bind_text(stmt, 1, id.uuidString, -1, sqliteTransient)
        }.first
    }

    private func fetchResearchBriefsLocked(
        whereClause: String?,
        bind: ((OpaquePointer) -> Void)?
    ) throws -> [ResearchBrief] {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        let sql = """
            SELECT id, title, current_version_number, created_at_ms, updated_at_ms
            FROM research_briefs
            \(whereClause ?? "ORDER BY updated_at_ms DESC, seq DESC")
            ;
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        bind?(stmt)

        var heads: [(id: UUID, title: String, currentVersion: Int, createdAt: Date, updatedAt: Date)] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let idText = columnText(stmt, 0),
                  let id = UUID(uuidString: idText),
                  let title = columnText(stmt, 1) else {
                continue
            }
            heads.append((
                id: id,
                title: title,
                currentVersion: Int(sqlite3_column_int64(stmt, 2)),
                createdAt: Self.fromEpochMs(sqlite3_column_int64(stmt, 3)),
                updatedAt: Self.fromEpochMs(sqlite3_column_int64(stmt, 4))
            ))
        }

        return try heads.map { head in
            let versions = try fetchVersionsForBriefLocked(briefId: head.id)
            return ResearchBrief(
                id: head.id,
                title: head.title,
                currentVersionNumber: head.currentVersion,
                createdAt: head.createdAt,
                updatedAt: head.updatedAt,
                versions: versions
            )
        }
    }

    private func fetchVersionsForBriefLocked(briefId: UUID) throws -> [ResearchBriefVersion] {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        let sql = """
            SELECT id, version_number, request_id, channel_version, excluded_link_only_json, created_at_ms
            FROM research_brief_versions
            WHERE brief_id = ?
            ORDER BY version_number ASC;
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, briefId.uuidString, -1, sqliteTransient)

        let decoder = JSONDecoder()
        var versionHeads: [(id: UUID, number: Int, requestId: String, channelVersion: String, excluded: [BriefLinkOnlyExclusion], createdAt: Date)] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let idText = columnText(stmt, 0),
                  let id = UUID(uuidString: idText),
                  let requestId = columnText(stmt, 2),
                  let channelVersion = columnText(stmt, 3) else {
                continue
            }
            let excludedJSON = columnText(stmt, 4) ?? "[]"
            let excluded = (try? decoder.decode([BriefLinkOnlyExclusion].self, from: Data(excludedJSON.utf8))) ?? []
            versionHeads.append((
                id: id,
                number: Int(sqlite3_column_int64(stmt, 1)),
                requestId: requestId,
                channelVersion: channelVersion,
                excluded: excluded,
                createdAt: Self.fromEpochMs(sqlite3_column_int64(stmt, 5))
            ))
        }

        return try versionHeads.map { head in
            let sources = try fetchSourcesForVersionLocked(versionId: head.id)
            let paragraphs = try fetchParagraphsForVersionLocked(versionId: head.id)
            return ResearchBriefVersion(
                id: head.id,
                briefId: briefId,
                versionNumber: head.number,
                requestId: head.requestId,
                channelVersion: head.channelVersion,
                createdAt: head.createdAt,
                sources: sources,
                paragraphs: paragraphs,
                excludedLinkOnlyItems: head.excluded
            )
        }
    }

    private func fetchSourcesForVersionLocked(versionId: UUID) throws -> [ResearchBriefVersionSource] {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        let sql = """
            SELECT id, saved_link_id, source_title, excerpt_version, content_fingerprint, is_revoked
            FROM research_brief_version_sources
            WHERE version_id = ?
            ORDER BY seq ASC;
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, versionId.uuidString, -1, sqliteTransient)

        var rows: [ResearchBriefVersionSource] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let idText = columnText(stmt, 0),
                  let id = UUID(uuidString: idText),
                  let title = columnText(stmt, 2),
                  let fingerprint = columnText(stmt, 4) else {
                continue
            }
            let linkId = columnText(stmt, 1).flatMap(UUID.init(uuidString:))
            rows.append(
                ResearchBriefVersionSource(
                    id: id,
                    versionId: versionId,
                    savedLinkId: linkId,
                    sourceTitle: title,
                    excerptVersion: Int(sqlite3_column_int64(stmt, 3)),
                    contentFingerprint: fingerprint,
                    isRevoked: sqlite3_column_int64(stmt, 5) != 0
                )
            )
        }
        return rows
    }

    private func fetchParagraphsForVersionLocked(versionId: UUID) throws -> [ResearchBriefParagraph] {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        let sql = """
            SELECT id, paragraph_index, paragraph_key, body_text, is_hidden_revoked
            FROM research_brief_paragraphs
            WHERE version_id = ?
            ORDER BY paragraph_index ASC;
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, versionId.uuidString, -1, sqliteTransient)

        var heads: [(id: UUID, index: Int, key: String, body: String, hidden: Bool)] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let idText = columnText(stmt, 0),
                  let id = UUID(uuidString: idText),
                  let key = columnText(stmt, 2),
                  let body = columnText(stmt, 3) else {
                continue
            }
            heads.append((
                id: id,
                index: Int(sqlite3_column_int64(stmt, 1)),
                key: key,
                body: body,
                hidden: sqlite3_column_int64(stmt, 4) != 0
            ))
        }

        return try heads.map { head in
            let citations = head.hidden ? [] : (try fetchCitationsForParagraphLocked(paragraphId: head.id))
            return ResearchBriefParagraph(
                id: head.id,
                versionId: versionId,
                paragraphIndex: head.index,
                paragraphKey: head.key,
                bodyText: head.hidden ? "" : head.body,
                isHiddenRevoked: head.hidden,
                citations: citations
            )
        }
    }

    private func fetchCitationsForParagraphLocked(paragraphId: UUID) throws -> [ResearchBriefCitation] {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        let sql = """
            SELECT id, citation_index, saved_link_id, source_version, source_title,
                   quoted_span, utf16_location, utf16_length, is_revoked
            FROM research_brief_citations
            WHERE paragraph_id = ?
            ORDER BY citation_index ASC;
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, paragraphId.uuidString, -1, sqliteTransient)

        var rows: [ResearchBriefCitation] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let idText = columnText(stmt, 0),
                  let id = UUID(uuidString: idText),
                  let sourceTitle = columnText(stmt, 4),
                  let quotedSpan = columnText(stmt, 5) else {
                continue
            }
            let isRevoked = sqlite3_column_int64(stmt, 8) != 0
            let linkId = isRevoked ? nil : columnText(stmt, 2).flatMap(UUID.init(uuidString:))
            rows.append(
                ResearchBriefCitation(
                    id: id,
                    paragraphId: paragraphId,
                    citationIndex: Int(sqlite3_column_int64(stmt, 1)),
                    savedLinkId: linkId,
                    sourceVersion: Int(sqlite3_column_int64(stmt, 3)),
                    sourceTitle: isRevoked ? "" : sourceTitle,
                    quotedSpan: isRevoked ? "" : quotedSpan,
                    utf16Location: isRevoked ? 0 : Int(sqlite3_column_int64(stmt, 6)),
                    utf16Length: isRevoked ? 0 : Int(sqlite3_column_int64(stmt, 7)),
                    isRevoked: isRevoked
                )
            )
        }
        return rows
    }
}
