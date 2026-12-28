import Foundation
import SQLite3

extension SQLiteTimelineStore: NoteParseStore {
    /// Additive PA-07 tables: opening archives from PA-01..PA-06/12/29 creates empty parse tables
    /// without altering existing captures, events, local results, receipts, sources, links or photos.
    func createNoteParseTablesIfNeeded() throws {
        try exec("""
            CREATE TABLE IF NOT EXISTS note_parse_requests (
                id TEXT PRIMARY KEY NOT NULL,
                request_id TEXT NOT NULL UNIQUE,
                entry_id TEXT NOT NULL REFERENCES events(id),
                input_version INTEGER NOT NULL CHECK (input_version >= 1),
                protocol_version INTEGER NOT NULL CHECK (protocol_version >= 1),
                channel_version TEXT NOT NULL CHECK (length(trim(channel_version)) > 0),
                status TEXT NOT NULL,
                candidate_count INTEGER NOT NULL CHECK (candidate_count >= 0),
                excluded_count INTEGER NOT NULL CHECK (excluded_count >= 0),
                sanitized_summary TEXT NOT NULL,
                local_result_snapshot_json TEXT NOT NULL DEFAULT '[]',
                privacy_wipe_epoch INTEGER NOT NULL DEFAULT 0,
                created_at_ms INTEGER NOT NULL,
                updated_at_ms INTEGER NOT NULL,
                seq INTEGER NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_note_parse_requests_entry
                ON note_parse_requests(entry_id, seq DESC);
            CREATE TABLE IF NOT EXISTS note_parse_candidates (
                id TEXT PRIMARY KEY NOT NULL,
                request_id TEXT NOT NULL REFERENCES note_parse_requests(request_id),
                entry_id TEXT NOT NULL REFERENCES events(id),
                candidate_key TEXT NOT NULL,
                source_version_number INTEGER NOT NULL CHECK (source_version_number >= 1),
                category TEXT NOT NULL,
                value_cents INTEGER,
                cups INTEGER,
                promise_text TEXT,
                span_location INTEGER NOT NULL CHECK (span_location >= 0),
                span_length INTEGER NOT NULL CHECK (span_length > 0),
                span_quote TEXT NOT NULL,
                disambiguation_prompt TEXT,
                disambiguation_options_json TEXT NOT NULL,
                selected_option_id TEXT,
                status TEXT NOT NULL CHECK (status IN ('pending', 'rejected', 'confirmed')),
                linked_local_result_id TEXT,
                seq INTEGER NOT NULL,
                UNIQUE(request_id, candidate_key)
            );
            CREATE INDEX IF NOT EXISTS idx_note_parse_candidates_request
                ON note_parse_candidates(request_id, seq ASC);
            """)
        // Safe additive migrations for archives created before newer columns existed.
        let columns = try tableColumnNames("note_parse_requests")
        if !columns.contains("local_result_snapshot_json") {
            try exec("ALTER TABLE note_parse_requests ADD COLUMN local_result_snapshot_json TEXT NOT NULL DEFAULT '[]';")
        }
        if !columns.contains("privacy_wipe_epoch") {
            try exec("ALTER TABLE note_parse_requests ADD COLUMN privacy_wipe_epoch INTEGER NOT NULL DEFAULT 0;")
        }
    }

    public func saveParseOutcome(
        receipt: NoteParseReceipt,
        candidates: [NoteParseCandidate],
        expectedBasis: NoteParseBasis?
    ) throws -> NoteParseSaveResult {
        let trimmedRequestId = receipt.requestId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedRequestId.isEmpty else {
            throw TimelineStoreError.invalidNoteParse("缺少解析请求标识")
        }

        lock.lock()
        defer { lock.unlock() }
        return try withTransaction {
            let currentWipeEpoch = try currentPrivacyWipeEpochLocked()
            if receipt.basis.privacyWipeEpoch != currentWipeEpoch {
                throw TimelineStoreError.stalePrivacyWipeEpoch
            }
            if let expectedBasis, expectedBasis.privacyWipeEpoch != currentWipeEpoch {
                throw TimelineStoreError.stalePrivacyWipeEpoch
            }

            guard let entry = try currentEntryLocked(id: receipt.entryId) else {
                throw TimelineStoreError.entryNotFound
            }

            // AC4 idempotency: if this exact request_id already saved candidates or reached a
            // terminal completed state, return the existing receipt + candidates without duplicates.
            if let existingReceipt = try parseReceiptByRequestIdLocked(requestId: trimmedRequestId) {
                let existingCandidates = try parseCandidatesLocked(entryId: receipt.entryId, requestId: trimmedRequestId)
                if !existingCandidates.isEmpty || existingReceipt.status == .confirmed || existingReceipt.status == .readyForReview {
                    return NoteParseSaveResult(
                        receipt: existingReceipt,
                        candidates: existingCandidates,
                        wasDeduplicated: true
                    )
                }
            }

            if let expectedBasis {
                let currentBasis = try currentParseBasisLocked(entry: entry)
                if currentBasis != expectedBasis {
                    throw TimelineStoreError.staleNoteParseSnapshot
                }
            }

            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let persistedSnapshot = expectedBasis?.localResultSnapshot ?? receipt.localResultSnapshot
            let snapshotJSON = try encodeSnapshotJSON(persistedSnapshot, encoder: encoder)

            let nowMs = Self.toEpochMs(clock.now())
            let createdMs = Self.toEpochMs(receipt.createdAt)
            let updatedMs = Self.toEpochMs(receipt.updatedAt)

            if let existing = try parseReceiptByRequestIdLocked(requestId: trimmedRequestId) {
                try runStatement(
                    """
                    UPDATE note_parse_requests
                    SET input_version = ?, status = ?, candidate_count = ?, excluded_count = ?,
                        sanitized_summary = ?, channel_version = ?, local_result_snapshot_json = ?,
                        privacy_wipe_epoch = ?, updated_at_ms = ?
                    WHERE request_id = ?;
                    """
                ) { stmt in
                    sqlite3_bind_int64(stmt, 1, Int64(receipt.inputVersion))
                    sqlite3_bind_text(stmt, 2, receipt.status.rawValue, -1, sqliteTransient)
                    sqlite3_bind_int64(stmt, 3, Int64(candidates.count))
                    sqlite3_bind_int64(stmt, 4, Int64(receipt.excludedCount))
                    sqlite3_bind_text(stmt, 5, receipt.sanitizedSummary, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 6, receipt.channelVersion, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 7, snapshotJSON, -1, sqliteTransient)
                    sqlite3_bind_int64(stmt, 8, currentWipeEpoch)
                    sqlite3_bind_int64(stmt, 9, max(nowMs, updatedMs))
                    sqlite3_bind_text(stmt, 10, existing.requestId, -1, sqliteTransient)
                }
            } else {
                let nextSeq = try nextSequenceLocked(table: "note_parse_requests") { .diskWriteFailed($0) }
                try runStatement(
                    """
                    INSERT INTO note_parse_requests
                        (id, request_id, entry_id, input_version, protocol_version, channel_version, status, candidate_count, excluded_count, sanitized_summary, local_result_snapshot_json, privacy_wipe_epoch, created_at_ms, updated_at_ms, seq)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
                    """
                ) { stmt in
                    sqlite3_bind_text(stmt, 1, receipt.id.uuidString, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 2, trimmedRequestId, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 3, receipt.entryId.uuidString, -1, sqliteTransient)
                    sqlite3_bind_int64(stmt, 4, Int64(receipt.inputVersion))
                    sqlite3_bind_int64(stmt, 5, Int64(receipt.protocolVersion))
                    sqlite3_bind_text(stmt, 6, receipt.channelVersion, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 7, receipt.status.rawValue, -1, sqliteTransient)
                    sqlite3_bind_int64(stmt, 8, Int64(candidates.count))
                    sqlite3_bind_int64(stmt, 9, Int64(receipt.excludedCount))
                    sqlite3_bind_text(stmt, 10, receipt.sanitizedSummary, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 11, snapshotJSON, -1, sqliteTransient)
                    sqlite3_bind_int64(stmt, 12, currentWipeEpoch)
                    sqlite3_bind_int64(stmt, 13, createdMs)
                    sqlite3_bind_int64(stmt, 14, updatedMs)
                    sqlite3_bind_int64(stmt, 15, nextSeq)
                }
            }

            for (index, candidate) in candidates.enumerated() {
                let columns = candidate.kind.storageColumns
                let optionsData = try encoder.encode(candidate.disambiguationOptions)
                let optionsJSON = String(decoding: optionsData, as: UTF8.self)
                try runStatement(
                    """
                    INSERT OR IGNORE INTO note_parse_candidates
                        (id, request_id, entry_id, candidate_key, source_version_number, category, value_cents, cups, promise_text, span_location, span_length, span_quote, disambiguation_prompt, disambiguation_options_json, selected_option_id, status, linked_local_result_id, seq)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
                    """
                ) { stmt in
                    sqlite3_bind_text(stmt, 1, candidate.id.uuidString, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 2, trimmedRequestId, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 3, candidate.entryId.uuidString, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 4, candidate.candidateKey, -1, sqliteTransient)
                    sqlite3_bind_int64(stmt, 5, Int64(candidate.sourceVersionNumber))
                    sqlite3_bind_text(stmt, 6, columns.category.rawValue, -1, sqliteTransient)
                    self.bindOptionalInt64(stmt, 7, columns.valueCents)
                    self.bindOptionalInt64(stmt, 8, columns.cups)
                    if let promiseText = columns.promiseText {
                        sqlite3_bind_text(stmt, 9, promiseText, -1, sqliteTransient)
                    } else {
                        sqlite3_bind_null(stmt, 9)
                    }
                    sqlite3_bind_int64(stmt, 10, Int64(candidate.evidenceSpan.utf16Location))
                    sqlite3_bind_int64(stmt, 11, Int64(candidate.evidenceSpan.utf16Length))
                    sqlite3_bind_text(stmt, 12, candidate.evidenceSpan.quotedText, -1, sqliteTransient)
                    if let prompt = candidate.disambiguationPrompt {
                        sqlite3_bind_text(stmt, 13, prompt, -1, sqliteTransient)
                    } else {
                        sqlite3_bind_null(stmt, 13)
                    }
                    sqlite3_bind_text(stmt, 14, optionsJSON, -1, sqliteTransient)
                    if let selectedId = candidate.selectedDisambiguationOptionId {
                        sqlite3_bind_text(stmt, 15, selectedId, -1, sqliteTransient)
                    } else {
                        sqlite3_bind_null(stmt, 15)
                    }
                    sqlite3_bind_text(stmt, 16, candidate.status.rawValue, -1, sqliteTransient)
                    if let linked = candidate.linkedLocalResultId {
                        sqlite3_bind_text(stmt, 17, linked.uuidString, -1, sqliteTransient)
                    } else {
                        sqlite3_bind_null(stmt, 17)
                    }
                    sqlite3_bind_int64(stmt, 18, Int64(index))
                }
            }

            if faultInjector.consumeFailureIfArmed() {
                throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
            }

            guard let savedReceipt = try parseReceiptByRequestIdLocked(requestId: trimmedRequestId) else {
                throw TimelineStoreError.storageUnavailable("Corrupt parse receipt row")
            }
            let savedCandidates = try parseCandidatesLocked(entryId: receipt.entryId, requestId: trimmedRequestId)
            return NoteParseSaveResult(receipt: savedReceipt, candidates: savedCandidates, wasDeduplicated: false)
        }
    }

    public func updateParseCandidateValue(id: UUID, kind: LocalResultKind) throws -> NoteParseCandidate {
        lock.lock()
        defer { lock.unlock() }
        return try withTransaction {
            guard let existing = try parseCandidateLocked(id: id) else {
                throw TimelineStoreError.noteParseNotFound
            }
            guard existing.status == .pending else {
                throw TimelineStoreError.localResultNotEditable
            }
            guard existing.category == kind.category else {
                throw TimelineStoreError.invalidLocalResult("不能改变建议类别")
            }
            let normalized = try validateLocalResultKind(kind)
            let columns = normalized.storageColumns
            try runStatement(
                """
                UPDATE note_parse_candidates
                SET value_cents = ?, cups = ?, promise_text = ?
                WHERE id = ?;
                """
            ) { stmt in
                self.bindOptionalInt64(stmt, 1, columns.valueCents)
                self.bindOptionalInt64(stmt, 2, columns.cups)
                if let promiseText = columns.promiseText {
                    sqlite3_bind_text(stmt, 3, promiseText, -1, sqliteTransient)
                } else {
                    sqlite3_bind_null(stmt, 3)
                }
                sqlite3_bind_text(stmt, 4, id.uuidString, -1, sqliteTransient)
            }
            if faultInjector.consumeFailureIfArmed() {
                throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
            }
            guard let updated = try parseCandidateLocked(id: id) else {
                throw TimelineStoreError.storageUnavailable("Corrupt parse candidate row")
            }
            return updated
        }
    }

    public func selectParseDisambiguation(candidateId: UUID, optionId: String) throws -> NoteParseCandidate {
        lock.lock()
        defer { lock.unlock() }
        return try withTransaction {
            guard let existing = try parseCandidateLocked(id: candidateId) else {
                throw TimelineStoreError.noteParseNotFound
            }
            guard existing.status == .pending else {
                throw TimelineStoreError.localResultNotEditable
            }
            guard let option = existing.disambiguationOptions.first(where: { $0.id == optionId }),
                  let resolvedKind = option.kind else {
                throw TimelineStoreError.invalidNoteParse("无效的指代选项")
            }
            let columns = resolvedKind.storageColumns
            try runStatement(
                """
                UPDATE note_parse_candidates
                SET category = ?, value_cents = ?, cups = ?, promise_text = ?, span_location = ?, span_length = ?, span_quote = ?, selected_option_id = ?
                WHERE id = ?;
                """
            ) { stmt in
                sqlite3_bind_text(stmt, 1, columns.category.rawValue, -1, sqliteTransient)
                self.bindOptionalInt64(stmt, 2, columns.valueCents)
                self.bindOptionalInt64(stmt, 3, columns.cups)
                if let promiseText = columns.promiseText {
                    sqlite3_bind_text(stmt, 4, promiseText, -1, sqliteTransient)
                } else {
                    sqlite3_bind_null(stmt, 4)
                }
                sqlite3_bind_int64(stmt, 5, Int64(option.evidenceSpan.utf16Location))
                sqlite3_bind_int64(stmt, 6, Int64(option.evidenceSpan.utf16Length))
                sqlite3_bind_text(stmt, 7, option.evidenceSpan.quotedText, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 8, optionId, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 9, candidateId.uuidString, -1, sqliteTransient)
            }
            if faultInjector.consumeFailureIfArmed() {
                throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
            }
            guard let updated = try parseCandidateLocked(id: candidateId) else {
                throw TimelineStoreError.storageUnavailable("Corrupt parse candidate row")
            }
            return updated
        }
    }

    public func rejectParseCandidate(id: UUID) throws -> NoteParseCandidate {
        lock.lock()
        defer { lock.unlock() }
        return try withTransaction {
            guard let existing = try parseCandidateLocked(id: id) else {
                throw TimelineStoreError.noteParseNotFound
            }
            if existing.status == .rejected {
                return existing
            }
            guard existing.status == .pending else {
                throw TimelineStoreError.localResultNotEditable
            }
            try runStatement("UPDATE note_parse_candidates SET status = ? WHERE id = ?;") { stmt in
                sqlite3_bind_text(stmt, 1, NoteParseCandidateStatus.rejected.rawValue, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 2, id.uuidString, -1, sqliteTransient)
            }
            if faultInjector.consumeFailureIfArmed() {
                throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
            }
            guard let updated = try parseCandidateLocked(id: id) else {
                throw TimelineStoreError.storageUnavailable("Corrupt parse candidate row")
            }
            return updated
        }
    }

    public func confirmParseCandidates(
        entryId: UUID,
        requestId: String,
        expectedBasis: NoteParseBasis
    ) throws -> NoteParseConfirmResult {
        lock.lock()
        defer { lock.unlock() }
        return try withTransaction {
            guard let entry = try currentEntryLocked(id: entryId) else {
                throw TimelineStoreError.entryNotFound
            }
            guard let parseReceipt = try parseReceiptByRequestIdLocked(requestId: requestId),
                  parseReceipt.entryId == entryId else {
                throw TimelineStoreError.noteParseNotFound
            }

            let confirmRequestId = "parse-confirm:\(requestId)"
            if let existingConfirmation = try existingReceiptByRequestLocked(requestId: confirmRequestId) {
                let candidates = try parseCandidatesLocked(entryId: entryId, requestId: requestId)
                return NoteParseConfirmResult(
                    confirmationReceipt: existingConfirmation,
                    parseReceipt: parseReceipt,
                    candidates: candidates
                )
            }

            let currentBasis = try currentParseBasisLocked(entry: entry)
            guard currentBasis == expectedBasis else {
                throw TimelineStoreError.staleNoteParseSnapshot
            }

            let candidates = try parseCandidatesLocked(entryId: entryId, requestId: requestId)
            let pending = candidates.filter { $0.status == .pending }
            guard !pending.isEmpty else {
                throw TimelineStoreError.emptyLocalResultBatch
            }
            if pending.contains(where: \.requiresDisambiguationSelection) {
                throw TimelineStoreError.invalidNoteParse("请先明确选择歧义金额对应的项")
            }

            let now = clock.now()
            let nowMs = Self.toEpochMs(now)
            var nextSeq = try queryNextLocalResultSequenceLocked()
            let addRequestId = "parse-add:\(requestId)"
            let receiptId = UUID()
            var createdResultIds: [UUID] = []
            createdResultIds.reserveCapacity(pending.count)

            for candidate in pending {
                let resultId = UUID()
                let columns = candidate.kind.storageColumns
                try runStatement(
                    """
                    INSERT INTO local_results
                        (id, entry_id, add_request_id, source_version_number, category, value_cents, cups, promise_text, state, revision, seq, created_at_ms, updated_at_ms)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
                    """
                ) { stmt in
                    sqlite3_bind_text(stmt, 1, resultId.uuidString, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 2, entryId.uuidString, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 3, addRequestId, -1, sqliteTransient)
                    sqlite3_bind_int64(stmt, 4, Int64(candidate.sourceVersionNumber))
                    sqlite3_bind_text(stmt, 5, columns.category.rawValue, -1, sqliteTransient)
                    self.bindOptionalInt64(stmt, 6, columns.valueCents)
                    self.bindOptionalInt64(stmt, 7, columns.cups)
                    if let promiseText = columns.promiseText {
                        sqlite3_bind_text(stmt, 8, promiseText, -1, sqliteTransient)
                    } else {
                        sqlite3_bind_null(stmt, 8)
                    }
                    sqlite3_bind_text(stmt, 9, LocalResultState.confirmed.rawValue, -1, sqliteTransient)
                    sqlite3_bind_int64(stmt, 10, 1)
                    sqlite3_bind_int64(stmt, 11, nextSeq)
                    sqlite3_bind_int64(stmt, 12, nowMs)
                    sqlite3_bind_int64(stmt, 13, nowMs)
                }
                nextSeq += 1
                createdResultIds.append(resultId)

                try runStatement(
                    "UPDATE note_parse_candidates SET status = ?, linked_local_result_id = ? WHERE id = ?;"
                ) { stmt in
                    sqlite3_bind_text(stmt, 1, NoteParseCandidateStatus.confirmed.rawValue, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 2, resultId.uuidString, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 3, candidate.id.uuidString, -1, sqliteTransient)
                }
            }

            try runStatement(
                "INSERT INTO local_result_receipts (id, entry_id, request_id, confirmed_at_ms) VALUES (?, ?, ?, ?);"
            ) { stmt in
                sqlite3_bind_text(stmt, 1, receiptId.uuidString, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 2, entryId.uuidString, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 3, confirmRequestId, -1, sqliteTransient)
                sqlite3_bind_int64(stmt, 4, nowMs)
            }
            for (index, resultId) in createdResultIds.enumerated() {
                try runStatement(
                    "INSERT INTO local_result_receipt_items (receipt_id, result_id, seq) VALUES (?, ?, ?);"
                ) { stmt in
                    sqlite3_bind_text(stmt, 1, receiptId.uuidString, -1, sqliteTransient)
                    sqlite3_bind_text(stmt, 2, resultId.uuidString, -1, sqliteTransient)
                    sqlite3_bind_int64(stmt, 3, Int64(index))
                }
            }

            let postConfirmBasis = try currentParseBasisLocked(entry: entry)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let postConfirmSnapshotJSON = try encodeSnapshotJSON(postConfirmBasis.localResultSnapshot, encoder: encoder)

            try runStatement(
                "UPDATE note_parse_requests SET status = ?, local_result_snapshot_json = ?, updated_at_ms = ? WHERE request_id = ?;"
            ) { stmt in
                sqlite3_bind_text(stmt, 1, NoteParseStatus.confirmed.rawValue, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 2, postConfirmSnapshotJSON, -1, sqliteTransient)
                sqlite3_bind_int64(stmt, 3, nowMs)
                sqlite3_bind_text(stmt, 4, requestId, -1, sqliteTransient)
            }

            if faultInjector.consumeFailureIfArmed() {
                throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
            }

            let confirmedResults = try receiptResultsLocked(receiptId: receiptId.uuidString)
            let confirmationReceipt = LocalConfirmationReceipt(
                id: receiptId,
                entryId: entryId,
                requestId: confirmRequestId,
                confirmedAt: now,
                confirmedResults: confirmedResults,
                wasDeduplicated: false
            )
            guard let updatedParseReceipt = try parseReceiptByRequestIdLocked(requestId: requestId) else {
                throw TimelineStoreError.storageUnavailable("Corrupt parse receipt row")
            }
            let updatedCandidates = try parseCandidatesLocked(entryId: entryId, requestId: requestId)
            return NoteParseConfirmResult(
                confirmationReceipt: confirmationReceipt,
                parseReceipt: updatedParseReceipt,
                candidates: updatedCandidates
            )
        }
    }

    public func fetchParseReceipts(entryId: UUID) throws -> [NoteParseReceipt] {
        lock.lock()
        defer { lock.unlock() }
        return try queryParseReceiptsLocked(whereClause: "WHERE entry_id = ?") { stmt in
            sqlite3_bind_text(stmt, 1, entryId.uuidString, -1, sqliteTransient)
        }
    }

    public func fetchParseCandidates(entryId: UUID, requestId: String) throws -> [NoteParseCandidate] {
        lock.lock()
        defer { lock.unlock() }
        return try parseCandidatesLocked(entryId: entryId, requestId: requestId)
    }

    public func fetchLatestParseState(entryId: UUID) throws -> (receipt: NoteParseReceipt, candidates: [NoteParseCandidate])? {
        lock.lock()
        defer { lock.unlock() }
        guard let latest = try queryParseReceiptsLocked(whereClause: "WHERE entry_id = ?", bind: { stmt in
            sqlite3_bind_text(stmt, 1, entryId.uuidString, -1, sqliteTransient)
        }).first else {
            return nil
        }
        let candidates = try parseCandidatesLocked(entryId: entryId, requestId: latest.requestId)
        return (latest, candidates)
    }

    // MARK: - Internal helpers

    private func currentParseBasisLocked(entry: TimelineEntry) throws -> NoteParseBasis {
        let currentResults = try queryLocalResultsLocked(whereClause: "WHERE entry_id = ?") { stmt in
            sqlite3_bind_text(stmt, 1, entry.id.uuidString, -1, sqliteTransient)
        }
        let wipeEpoch = try currentPrivacyWipeEpochLocked()
        return NoteParseBasis(
            entryVersion: entry.currentVersionNumber,
            localResultSnapshot: LocalResultRevisionSnapshot.capture(from: currentResults),
            privacyWipeEpoch: wipeEpoch
        )
    }

    private func encodeSnapshotJSON(
        _ snapshot: [LocalResultRevisionSnapshot],
        encoder: JSONEncoder
    ) throws -> String {
        let data = try encoder.encode(snapshot)
        return String(decoding: data, as: UTF8.self)
    }

    private func parseReceiptByRequestIdLocked(requestId: String) throws -> NoteParseReceipt? {
        try queryParseReceiptsLocked(whereClause: "WHERE request_id = ?") { stmt in
            sqlite3_bind_text(stmt, 1, requestId, -1, sqliteTransient)
        }.first
    }

    private func queryParseReceiptsLocked(
        whereClause: String,
        bind: (OpaquePointer) -> Void
    ) throws -> [NoteParseReceipt] {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        let sql = """
            SELECT id, request_id, entry_id, input_version, protocol_version, channel_version, status,
                   candidate_count, excluded_count, sanitized_summary, created_at_ms, updated_at_ms,
                   local_result_snapshot_json, privacy_wipe_epoch
            FROM note_parse_requests
            \(whereClause)
            ORDER BY seq DESC;
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        bind(stmt)

        let decoder = JSONDecoder()
        var receipts: [NoteParseReceipt] = []
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_ROW {
                guard let idStr = columnText(stmt, 0), let id = UUID(uuidString: idStr),
                      let requestId = columnText(stmt, 1),
                      let entryStr = columnText(stmt, 2), let entryId = UUID(uuidString: entryStr),
                      let channelVersion = columnText(stmt, 5),
                      let statusRaw = columnText(stmt, 6), let status = NoteParseStatus(rawValue: statusRaw),
                      let summary = columnText(stmt, 9) else {
                    throw TimelineStoreError.storageUnavailable("Corrupt parse receipt row")
                }
                let snapshotJSON = columnText(stmt, 12) ?? "[]"
                let snapshot = (try? decoder.decode([LocalResultRevisionSnapshot].self, from: Data(snapshotJSON.utf8))) ?? []
                let wipeEpoch = sqlite3_column_int64(stmt, 13)
                let basis = NoteParseBasis(
                    entryVersion: Int(sqlite3_column_int64(stmt, 3)),
                    localResultSnapshot: snapshot,
                    privacyWipeEpoch: wipeEpoch
                )
                receipts.append(
                    NoteParseReceipt(
                        id: id,
                        requestId: requestId,
                        entryId: entryId,
                        basis: basis,
                        protocolVersion: Int(sqlite3_column_int64(stmt, 4)),
                        channelVersion: channelVersion,
                        status: status,
                        candidateCount: Int(sqlite3_column_int64(stmt, 7)),
                        excludedCount: Int(sqlite3_column_int64(stmt, 8)),
                        sanitizedSummary: summary,
                        createdAt: Self.fromEpochMs(sqlite3_column_int64(stmt, 10)),
                        updatedAt: Self.fromEpochMs(sqlite3_column_int64(stmt, 11))
                    )
                )
            } else if step == SQLITE_DONE {
                break
            } else {
                throw TimelineStoreError.storageUnavailable(lastErrorMessage())
            }
        }
        return receipts
    }

    private func parseCandidateLocked(id: UUID) throws -> NoteParseCandidate? {
        try queryParseCandidatesLocked(whereClause: "WHERE id = ?") { stmt in
            sqlite3_bind_text(stmt, 1, id.uuidString, -1, sqliteTransient)
        }.first
    }

    private func parseCandidatesLocked(entryId: UUID, requestId: String) throws -> [NoteParseCandidate] {
        try queryParseCandidatesLocked(whereClause: "WHERE entry_id = ? AND request_id = ?") { stmt in
            sqlite3_bind_text(stmt, 1, entryId.uuidString, -1, sqliteTransient)
            sqlite3_bind_text(stmt, 2, requestId, -1, sqliteTransient)
        }
    }

    private func queryParseCandidatesLocked(
        whereClause: String,
        bind: (OpaquePointer) -> Void
    ) throws -> [NoteParseCandidate] {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        let sql = """
            SELECT id, request_id, entry_id, candidate_key, source_version_number, category,
                   value_cents, cups, promise_text, span_location, span_length, span_quote,
                   disambiguation_prompt, disambiguation_options_json, selected_option_id, status,
                   linked_local_result_id
            FROM note_parse_candidates
            \(whereClause)
            ORDER BY seq ASC;
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        bind(stmt)

        let decoder = JSONDecoder()
        var results: [NoteParseCandidate] = []
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_ROW {
                guard let idStr = columnText(stmt, 0), let id = UUID(uuidString: idStr),
                      let requestId = columnText(stmt, 1),
                      let entryStr = columnText(stmt, 2), let entryId = UUID(uuidString: entryStr),
                      let candidateKey = columnText(stmt, 3),
                      let categoryRaw = columnText(stmt, 5),
                      let spanQuote = columnText(stmt, 11),
                      let optionsJSON = columnText(stmt, 13),
                      let statusRaw = columnText(stmt, 15), let status = NoteParseCandidateStatus(rawValue: statusRaw) else {
                    throw TimelineStoreError.storageUnavailable("Corrupt parse candidate row")
                }
                let valueCents: Int64? = sqlite3_column_type(stmt, 6) == SQLITE_NULL ? nil : sqlite3_column_int64(stmt, 6)
                let cups: Int64? = sqlite3_column_type(stmt, 7) == SQLITE_NULL ? nil : sqlite3_column_int64(stmt, 7)
                let promiseText = columnText(stmt, 8)
                guard let kind = LocalResultKind.fromStorageColumns(
                    categoryRaw: categoryRaw,
                    valueCents: valueCents,
                    cups: cups,
                    promiseText: promiseText
                ) else {
                    throw TimelineStoreError.storageUnavailable("Corrupt parse candidate kind")
                }
                let options = (try? decoder.decode([NoteParseDisambiguationOption].self, from: Data(optionsJSON.utf8))) ?? []
                let linkedId = columnText(stmt, 16).flatMap(UUID.init(uuidString:))
                results.append(
                    NoteParseCandidate(
                        id: id,
                        requestId: requestId,
                        entryId: entryId,
                        candidateKey: candidateKey,
                        sourceVersionNumber: Int(sqlite3_column_int64(stmt, 4)),
                        kind: kind,
                        evidenceSpan: NoteParseEvidenceSpan(
                            utf16Location: Int(sqlite3_column_int64(stmt, 9)),
                            utf16Length: Int(sqlite3_column_int64(stmt, 10)),
                            quotedText: spanQuote
                        ),
                        disambiguationPrompt: columnText(stmt, 12),
                        disambiguationOptions: options,
                        selectedDisambiguationOptionId: columnText(stmt, 14),
                        status: status,
                        linkedLocalResultId: linkedId
                    )
                )
            } else if step == SQLITE_DONE {
                break
            } else {
                throw TimelineStoreError.storageUnavailable(lastErrorMessage())
            }
        }
        return results
    }
}
