import Foundation
import SQLite3

extension SQLiteTimelineStore: ScreenshotStore {
    /// Additive PA-13 table: archives created by PA-01..PA-10 gain an empty `screenshot_extractions`
    /// table on open without altering captures, events, local results or space sources.
    func createScreenshotTablesIfNeeded() throws {
        try exec("""
            CREATE TABLE IF NOT EXISTS screenshot_extractions (
                id TEXT PRIMARY KEY NOT NULL,
                content_sha256 TEXT NOT NULL UNIQUE CHECK (length(trim(content_sha256)) > 0),
                entry_id TEXT NOT NULL REFERENCES events(id),
                local_result_id TEXT NOT NULL REFERENCES local_results(id),
                protected_image_path TEXT NOT NULL CHECK (length(trim(protected_image_path)) > 0),
                amount_cents INTEGER NOT NULL CHECK (amount_cents > 0),
                selected_label TEXT NOT NULL CHECK (length(trim(selected_label)) > 0),
                observations_json TEXT NOT NULL,
                candidates_json TEXT NOT NULL,
                ignored_instructions_json TEXT NOT NULL,
                seq INTEGER NOT NULL,
                created_at_ms INTEGER NOT NULL,
                updated_at_ms INTEGER NOT NULL
            );
            CREATE UNIQUE INDEX IF NOT EXISTS idx_screenshot_extractions_sha256
                ON screenshot_extractions(content_sha256);
            CREATE INDEX IF NOT EXISTS idx_screenshot_extractions_local_result
                ON screenshot_extractions(local_result_id);
            """)
    }

    public func protectedScreenshotURL(relativePath: String) -> URL {
        let baseDir = storageURL.deletingLastPathComponent()
        return baseDir.appendingPathComponent(relativePath)
    }

    public func loadProtectedScreenshotData(relativePath: String) throws -> Data? {
        let url = protectedScreenshotURL(relativePath: relativePath)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try Data(contentsOf: url)
    }

    public func fetchScreenshotExtraction(contentSha256: String) throws -> ScreenshotExtractionRecord? {
        let trimmed = contentSha256.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return try queryScreenshotExtractionsLocked(whereClause: "WHERE content_sha256 = ? ORDER BY seq ASC LIMIT 1") { stmt in
            sqlite3_bind_text(stmt, 1, trimmed, -1, sqliteTransient)
        }.first
    }

    public func fetchScreenshotExtraction(id: UUID) throws -> ScreenshotExtractionRecord? {
        lock.lock()
        defer { lock.unlock() }
        return try queryScreenshotExtractionsLocked(whereClause: "WHERE id = ? LIMIT 1") { stmt in
            sqlite3_bind_text(stmt, 1, id.uuidString, -1, sqliteTransient)
        }.first
    }

    public func fetchScreenshotExtraction(localResultId: UUID) throws -> ScreenshotExtractionRecord? {
        lock.lock()
        defer { lock.unlock() }
        return try queryScreenshotExtractionsLocked(whereClause: "WHERE local_result_id = ? LIMIT 1") { stmt in
            sqlite3_bind_text(stmt, 1, localResultId.uuidString, -1, sqliteTransient)
        }.first
    }

    public func fetchAllScreenshotExtractions() throws -> [ScreenshotExtractionRecord] {
        lock.lock()
        defer { lock.unlock() }
        return try queryScreenshotExtractionsLocked(whereClause: "ORDER BY seq DESC", bind: nil)
    }

    public func saveScreenshotExtraction(
        contentSha256: String,
        imageData: Data,
        amountCents: Int,
        selectedLabel: String,
        observations: [ScreenshotTextObservation],
        candidates: [ScreenshotAmountCandidate],
        ignoredInstructions: [String],
        noteSummary: String? = nil
    ) throws -> ScreenshotExtractionCommitReceipt {
        let normalizedSha = contentSha256.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalizedSha.isEmpty else {
            throw TimelineStoreError.invalidScreenshotExtraction("缺少图片指纹")
        }
        guard !imageData.isEmpty else {
            throw TimelineStoreError.invalidScreenshotExtraction("图片内容为空")
        }
        guard amountCents > 0 else {
            throw TimelineStoreError.invalidScreenshotExtraction("金额必须大于 0")
        }
        let trimmedLabel = selectedLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedLabel = trimmedLabel.isEmpty ? "实付" : trimmedLabel

        let observationsJSON = try encodeJSONString(observations)
        let candidatesJSON = try encodeJSONString(candidates)
        let ignoredJSON = try encodeJSONString(ignoredInstructions)

        lock.lock()
        defer { lock.unlock() }

        return try withTransaction {
            if let existing = try screenshotExtractionLocked(contentSha256: normalizedSha),
               let existingEntry = try currentEntryLocked(id: existing.entryId),
               let existingResult = try localResultLocked(id: existing.localResultId) {
                return ScreenshotExtractionCommitReceipt(
                    extraction: existing,
                    entry: existingEntry,
                    localResult: existingResult,
                    wasDuplicate: true
                )
            }

            let now = clock.now()
            let tz = clock.currentTimeZone()
            let nowMs = Self.toEpochMs(now)
            let extractionId = UUID()
            let captureId = UUID()
            let eventId = UUID()
            let versionId = UUID()
            let receiptId = UUID()
            let localResultId = UUID()
            let localReceiptId = UUID()
            let requestId = "screenshot-\(extractionId.uuidString)"
            let amountText = LocalResultKind.formatCNY(cents: amountCents)
            let rawText = noteSummary?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                ? noteSummary!.trimmingCharacters(in: .whitespacesAndNewlines)
                : "截图待核对金额：\(resolvedLabel) \(amountText)"
            let summary = Self.makeSummary(from: rawText)
            let occurrence = EventOccurrence.instant(now)
            let values = Self.occurrenceRowValues(occurrence, timeZone: tz, referenceDate: now)

            // Persist a sandboxed copy of the original screenshot with complete file protection.
            let relativePath = "screenshots/\(extractionId.uuidString)-\(normalizedSha.prefix(16)).png"
            try writeProtectedScreenshotFile(data: imageData, relativePath: relativePath)

            let eventSeq = try queryNextSequence()
            try runStatement(
                """
                INSERT INTO captures (id, request_id, raw_text, occurred_at_ms, original_tz_id, original_utc_offset_s, received_at_ms)
                VALUES (?, ?, ?, ?, ?, ?, ?);
                """
            ) { stmt in
                sqlite3_bind_text(stmt, 1, captureId.uuidString, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 2, requestId, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 3, rawText, -1, sqliteTransient)
                self.bindOptionalInt64(stmt, 4, values.occurredAtMs)
                sqlite3_bind_text(stmt, 5, values.timeZone.identifier, -1, sqliteTransient)
                sqlite3_bind_int64(stmt, 6, Int64(values.timeZone.utcOffsetSeconds))
                sqlite3_bind_int64(stmt, 7, nowMs)
            }

            try runStatement(
                """
                INSERT INTO events (id, capture_id, summary, occurred_at_ms, original_tz_id, original_utc_offset_s, received_at_ms, seq, current_version)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, 1);
                """
            ) { stmt in
                sqlite3_bind_text(stmt, 1, eventId.uuidString, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 2, captureId.uuidString, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 3, summary, -1, sqliteTransient)
                self.bindOptionalInt64(stmt, 4, values.occurredAtMs)
                sqlite3_bind_text(stmt, 5, values.timeZone.identifier, -1, sqliteTransient)
                sqlite3_bind_int64(stmt, 6, Int64(values.timeZone.utcOffsetSeconds))
                sqlite3_bind_int64(stmt, 7, nowMs)
                sqlite3_bind_int64(stmt, 8, eventSeq)
            }

            try insertVersionRow(
                versionId: versionId.uuidString,
                eventId: eventId.uuidString,
                versionNumber: 1,
                values: values,
                createdAtMs: nowMs
            )

            try runStatement(
                """
                INSERT INTO receipts (id, capture_id, event_id, request_id, status, saved_at_ms)
                VALUES (?, ?, ?, ?, ?, ?);
                """
            ) { stmt in
                sqlite3_bind_text(stmt, 1, receiptId.uuidString, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 2, captureId.uuidString, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 3, eventId.uuidString, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 4, requestId, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 5, ReceiptStatus.savedLocally.rawValue, -1, sqliteTransient)
                sqlite3_bind_int64(stmt, 6, nowMs)
            }

            let localSeq = try queryNextLocalResultSequenceLocked()
            try runStatement(
                """
                INSERT INTO local_results
                    (id, entry_id, add_request_id, source_version_number, category, value_cents, cups, promise_text, state, revision, seq, created_at_ms, updated_at_ms)
                VALUES (?, ?, ?, 1, 'expense_candidate', ?, NULL, NULL, 'confirmed', 1, ?, ?, ?);
                """
            ) { stmt in
                sqlite3_bind_text(stmt, 1, localResultId.uuidString, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 2, eventId.uuidString, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 3, requestId, -1, sqliteTransient)
                sqlite3_bind_int64(stmt, 4, Int64(amountCents))
                sqlite3_bind_int64(stmt, 5, localSeq)
                sqlite3_bind_int64(stmt, 6, nowMs)
                sqlite3_bind_int64(stmt, 7, nowMs)
            }

            try runStatement(
                """
                INSERT INTO local_result_receipts (id, entry_id, request_id, confirmed_at_ms)
                VALUES (?, ?, ?, ?);
                """
            ) { stmt in
                sqlite3_bind_text(stmt, 1, localReceiptId.uuidString, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 2, eventId.uuidString, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 3, "confirm-\(requestId)", -1, sqliteTransient)
                sqlite3_bind_int64(stmt, 4, nowMs)
            }

            try runStatement(
                """
                INSERT INTO local_result_receipt_items (receipt_id, result_id, seq)
                VALUES (?, ?, 1);
                """
            ) { stmt in
                sqlite3_bind_text(stmt, 1, localReceiptId.uuidString, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 2, localResultId.uuidString, -1, sqliteTransient)
            }

            let extractionSeq = try nextSequenceLocked(table: "screenshot_extractions") { .diskWriteFailed($0) }
            try runStatement(
                """
                INSERT INTO screenshot_extractions
                    (id, content_sha256, entry_id, local_result_id, protected_image_path, amount_cents, selected_label, observations_json, candidates_json, ignored_instructions_json, seq, created_at_ms, updated_at_ms)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
                """
            ) { stmt in
                sqlite3_bind_text(stmt, 1, extractionId.uuidString, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 2, normalizedSha, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 3, eventId.uuidString, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 4, localResultId.uuidString, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 5, relativePath, -1, sqliteTransient)
                sqlite3_bind_int64(stmt, 6, Int64(amountCents))
                sqlite3_bind_text(stmt, 7, resolvedLabel, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 8, observationsJSON, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 9, candidatesJSON, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 10, ignoredJSON, -1, sqliteTransient)
                sqlite3_bind_int64(stmt, 11, extractionSeq)
                sqlite3_bind_int64(stmt, 12, nowMs)
                sqlite3_bind_int64(stmt, 13, nowMs)
            }

            if faultInjector.consumeFailureIfArmed() {
                throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
            }

            guard let entry = try currentEntryLocked(id: eventId),
                  let localResult = try localResultLocked(id: localResultId),
                  let extraction = try screenshotExtractionLocked(id: extractionId) else {
                throw TimelineStoreError.storageUnavailable("Corrupt screenshot extraction row")
            }

            return ScreenshotExtractionCommitReceipt(
                extraction: extraction,
                entry: entry,
                localResult: localResult,
                wasDuplicate: false
            )
        }
    }

    public func updateScreenshotExtractionAmount(
        extractionId: UUID,
        amountCents: Int
    ) throws -> ScreenshotExtractionCommitReceipt {
        guard amountCents > 0 else {
            throw TimelineStoreError.invalidScreenshotExtraction("金额必须大于 0")
        }
        lock.lock()
        defer { lock.unlock() }
        return try withTransaction {
            guard let existing = try screenshotExtractionLocked(id: extractionId) else {
                throw TimelineStoreError.screenshotExtractionNotFound
            }
            let nowMs = Self.toEpochMs(clock.now())
            try runStatement(
                """
                UPDATE local_results
                SET value_cents = ?, revision = revision + 1, updated_at_ms = ?
                WHERE id = ?;
                """
            ) { stmt in
                sqlite3_bind_int64(stmt, 1, Int64(amountCents))
                sqlite3_bind_int64(stmt, 2, nowMs)
                sqlite3_bind_text(stmt, 3, existing.localResultId.uuidString, -1, sqliteTransient)
            }
            try runStatement(
                """
                UPDATE screenshot_extractions
                SET amount_cents = ?, updated_at_ms = ?
                WHERE id = ?;
                """
            ) { stmt in
                sqlite3_bind_int64(stmt, 1, Int64(amountCents))
                sqlite3_bind_int64(stmt, 2, nowMs)
                sqlite3_bind_text(stmt, 3, extractionId.uuidString, -1, sqliteTransient)
            }
            if faultInjector.consumeFailureIfArmed() {
                throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
            }
            guard let updated = try screenshotExtractionLocked(id: extractionId),
                  let entry = try currentEntryLocked(id: updated.entryId),
                  let localResult = try localResultLocked(id: updated.localResultId) else {
                throw TimelineStoreError.storageUnavailable("Corrupt screenshot extraction row")
            }
            return ScreenshotExtractionCommitReceipt(
                extraction: updated,
                entry: entry,
                localResult: localResult,
                wasDuplicate: false
            )
        }
    }

    /// Called inside `editLocalResult` transaction so editing a linked PA-05 expense candidate
    /// keeps `screenshot_extractions.amount_cents` synchronized.
    func syncScreenshotExtractionAmountLocked(localResultId: UUID, amountCents: Int, nowMs: Int64) throws {
        try runStatement(
            """
            UPDATE screenshot_extractions
            SET amount_cents = ?, updated_at_ms = ?
            WHERE local_result_id = ?;
            """
        ) { stmt in
            sqlite3_bind_int64(stmt, 1, Int64(amountCents))
            sqlite3_bind_int64(stmt, 2, nowMs)
            sqlite3_bind_text(stmt, 3, localResultId.uuidString, -1, sqliteTransient)
        }
    }

    // MARK: - Private Locked Helpers

    private func writeProtectedScreenshotFile(data: Data, relativePath: String) throws {
        let targetURL = protectedScreenshotURL(relativePath: relativePath)
        let dir = targetURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: dir,
            withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.complete]
        )
        try data.write(to: targetURL, options: [.atomic, .completeFileProtection])
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.complete],
            ofItemAtPath: targetURL.path
        )
    }

    private func screenshotExtractionLocked(id: UUID) throws -> ScreenshotExtractionRecord? {
        try queryScreenshotExtractionsLocked(whereClause: "WHERE id = ? LIMIT 1") { stmt in
            sqlite3_bind_text(stmt, 1, id.uuidString, -1, sqliteTransient)
        }.first
    }

    private func screenshotExtractionLocked(contentSha256: String) throws -> ScreenshotExtractionRecord? {
        try queryScreenshotExtractionsLocked(whereClause: "WHERE content_sha256 = ? ORDER BY seq ASC LIMIT 1") { stmt in
            sqlite3_bind_text(stmt, 1, contentSha256, -1, sqliteTransient)
        }.first
    }

    private func queryScreenshotExtractionsLocked(
        whereClause: String,
        bind: ((OpaquePointer) -> Void)?
    ) throws -> [ScreenshotExtractionRecord] {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        let sql = """
            SELECT id, content_sha256, entry_id, local_result_id, protected_image_path,
                   amount_cents, selected_label, observations_json, candidates_json,
                   ignored_instructions_json, created_at_ms, updated_at_ms
            FROM screenshot_extractions
            \(whereClause);
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        bind?(stmt)

        var records: [ScreenshotExtractionRecord] = []
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_ROW {
                guard let idStr = columnText(stmt, 0), let id = UUID(uuidString: idStr),
                      let sha = columnText(stmt, 1),
                      let entryIdStr = columnText(stmt, 2), let entryId = UUID(uuidString: entryIdStr),
                      let resultIdStr = columnText(stmt, 3), let localResultId = UUID(uuidString: resultIdStr),
                      let protectedPath = columnText(stmt, 4),
                      let selectedLabel = columnText(stmt, 6),
                      let obsJSON = columnText(stmt, 7),
                      let candJSON = columnText(stmt, 8),
                      let ignoredJSON = columnText(stmt, 9) else {
                    throw TimelineStoreError.storageUnavailable("Corrupt screenshot extraction row")
                }
                let amountCents = Int(sqlite3_column_int64(stmt, 5))
                let createdAt = Self.fromEpochMs(sqlite3_column_int64(stmt, 10))
                let updatedAt = Self.fromEpochMs(sqlite3_column_int64(stmt, 11))
                let observations: [ScreenshotTextObservation] = (try? decodeJSONString(obsJSON)) ?? []
                let candidates: [ScreenshotAmountCandidate] = (try? decodeJSONString(candJSON)) ?? []
                let ignored: [String] = (try? decodeJSONString(ignoredJSON)) ?? []
                records.append(
                    ScreenshotExtractionRecord(
                        id: id,
                        contentSha256: sha,
                        entryId: entryId,
                        localResultId: localResultId,
                        protectedImagePath: protectedPath,
                        amountCents: amountCents,
                        selectedLabel: selectedLabel,
                        observations: observations,
                        candidates: candidates,
                        ignoredInstructions: ignored,
                        createdAt: createdAt,
                        updatedAt: updatedAt
                    )
                )
            } else if step == SQLITE_DONE {
                break
            } else {
                throw TimelineStoreError.storageUnavailable(lastErrorMessage())
            }
        }
        return records
    }

    private func encodeJSONString<T: Encodable>(_ value: T) throws -> String {
        let data = try JSONEncoder().encode(value)
        guard let text = String(data: data, encoding: .utf8) else {
            throw TimelineStoreError.invalidScreenshotExtraction("JSON 编码失败")
        }
        return text
    }

    private func decodeJSONString<T: Decodable>(_ text: String) throws -> T {
        let data = Data(text.utf8)
        return try JSONDecoder().decode(T.self, from: data)
    }
}
