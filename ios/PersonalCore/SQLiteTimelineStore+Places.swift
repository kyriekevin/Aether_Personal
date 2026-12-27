import Foundation
import SQLite3

extension SQLiteTimelineStore: PlaceStore {
    /// Additive PA-14 table: archives created by earlier tickets gain an empty `places` table on
    /// open without altering existing captures, events, saved links, matters, spend or screenshots.
    /// Each place has its own UUID identity (never merged by name), keeps an offline snapshot of
    /// its source link and user excerpt, and enforces that only `visited` rows carry a
    /// `first_visited_day`.
    func createPlaceTablesIfNeeded() throws {
        try exec("""
            CREATE TABLE IF NOT EXISTS places (
                id TEXT PRIMARY KEY NOT NULL,
                name TEXT NOT NULL CHECK (length(trim(name)) > 0),
                city TEXT NOT NULL CHECK (length(trim(city)) > 0),
                status TEXT NOT NULL CHECK (status IN ('want_to_go', 'visited', 'canceled')),
                first_visited_day TEXT CHECK (
                    (status = 'visited' AND first_visited_day IS NOT NULL AND length(trim(first_visited_day)) = 10) OR
                    (status != 'visited' AND first_visited_day IS NULL)
                ),
                saved_link_id TEXT,
                source_title TEXT NOT NULL,
                source_url TEXT NOT NULL,
                source_excerpt TEXT NOT NULL,
                link_marked_unavailable INTEGER NOT NULL DEFAULT 0 CHECK (link_marked_unavailable IN (0, 1)),
                revision INTEGER NOT NULL CHECK (revision >= 1),
                seq INTEGER NOT NULL,
                created_at_ms INTEGER NOT NULL,
                updated_at_ms INTEGER NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_places_city_status_seq
                ON places(city, status, seq DESC);
            CREATE INDEX IF NOT EXISTS idx_places_status_seq
                ON places(status, seq DESC);
            CREATE INDEX IF NOT EXISTS idx_places_saved_link
                ON places(saved_link_id, seq DESC);
            """)
    }

    /// Deletes a saved link while keeping every tagged `Place` and its offline excerpt/URL snapshot
    /// completely independent. Linked places are detached from the deleted `saved_link_id` and
    /// marked `link_marked_unavailable = 1`.
    public func deleteSavedLink(id: UUID) throws {
        lock.lock()
        defer { lock.unlock() }
        try withTransaction {
            let nowMs = Self.toEpochMs(clock.now())
            try runStatement(
                """
                UPDATE places
                SET saved_link_id = NULL,
                    link_marked_unavailable = 1,
                    revision = revision + 1,
                    updated_at_ms = ?
                WHERE saved_link_id = ?;
                """
            ) { stmt in
                sqlite3_bind_int64(stmt, 1, nowMs)
                sqlite3_bind_text(stmt, 2, id.uuidString, -1, sqliteTransient)
            }
            try runStatement("DELETE FROM saved_link_excerpts WHERE link_id = ?;") { stmt in
                sqlite3_bind_text(stmt, 1, id.uuidString, -1, sqliteTransient)
            }
            try runStatement("DELETE FROM saved_link_requests WHERE link_id = ?;") { stmt in
                sqlite3_bind_text(stmt, 1, id.uuidString, -1, sqliteTransient)
            }
            try runStatement("DELETE FROM saved_links WHERE id = ?;") { stmt in
                sqlite3_bind_text(stmt, 1, id.uuidString, -1, sqliteTransient)
            }
            if faultInjector.consumeFailureIfArmed() {
                throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
            }
        }
    }

    public func createPlace(
        name: String,
        city: String,
        savedLinkId: UUID?,
        sourceTitle: String,
        sourceUrl: String,
        sourceExcerpt: String,
        linkMarkedUnavailable: Bool
    ) throws -> Place {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw TimelineStoreError.invalidPlace("请填写地点名称")
        }
        let trimmedCity = city.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedCity.isEmpty else {
            throw TimelineStoreError.invalidPlace("请填写所在城市")
        }

        let trimmedTitle = sourceTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedUrl = sourceUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedExcerpt = sourceExcerpt.trimmingCharacters(in: .whitespacesAndNewlines)

        lock.lock()
        defer { lock.unlock() }
        return try withTransaction {
            let now = clock.now()
            let nowMs = Self.toEpochMs(now)
            let id = UUID()
            let nextSeq = try nextSequenceLocked(table: "places") { .diskWriteFailed($0) }

            try runStatement(
                """
                INSERT INTO places
                    (id, name, city, status, first_visited_day, saved_link_id,
                     source_title, source_url, source_excerpt, link_marked_unavailable,
                     revision, seq, created_at_ms, updated_at_ms)
                VALUES (?, ?, ?, ?, NULL, ?, ?, ?, ?, ?, 1, ?, ?, ?);
                """
            ) { stmt in
                sqlite3_bind_text(stmt, 1, id.uuidString, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 2, trimmedName, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 3, trimmedCity, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 4, PlaceVisitStatus.wantToGo.rawValue, -1, sqliteTransient)
                if let savedLinkId {
                    sqlite3_bind_text(stmt, 5, savedLinkId.uuidString, -1, sqliteTransient)
                } else {
                    sqlite3_bind_null(stmt, 5)
                }
                sqlite3_bind_text(stmt, 6, trimmedTitle, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 7, trimmedUrl, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 8, trimmedExcerpt, -1, sqliteTransient)
                sqlite3_bind_int64(stmt, 9, linkMarkedUnavailable ? 1 : 0)
                sqlite3_bind_int64(stmt, 10, nextSeq)
                sqlite3_bind_int64(stmt, 11, nowMs)
                sqlite3_bind_int64(stmt, 12, nowMs)
            }

            if faultInjector.consumeFailureIfArmed() {
                throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
            }
            guard let created = try placeLocked(id: id) else {
                throw TimelineStoreError.storageUnavailable("Corrupt place row in local archive")
            }
            return created
        }
    }

    public func updatePlaceDetails(id: UUID, name: String, city: String) throws -> Place {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw TimelineStoreError.invalidPlace("请填写地点名称")
        }
        let trimmedCity = city.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedCity.isEmpty else {
            throw TimelineStoreError.invalidPlace("请填写所在城市")
        }

        lock.lock()
        defer { lock.unlock() }
        return try withTransaction {
            guard try placeLocked(id: id) != nil else {
                throw TimelineStoreError.placeNotFound
            }
            let nowMs = Self.toEpochMs(clock.now())
            try runStatement(
                """
                UPDATE places
                SET name = ?, city = ?, revision = revision + 1, updated_at_ms = ?
                WHERE id = ?;
                """
            ) { stmt in
                sqlite3_bind_text(stmt, 1, trimmedName, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 2, trimmedCity, -1, sqliteTransient)
                sqlite3_bind_int64(stmt, 3, nowMs)
                sqlite3_bind_text(stmt, 4, id.uuidString, -1, sqliteTransient)
            }
            if faultInjector.consumeFailureIfArmed() {
                throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
            }
            guard let updated = try placeLocked(id: id) else {
                throw TimelineStoreError.storageUnavailable("Corrupt place row in local archive")
            }
            return updated
        }
    }

    public func confirmPlaceVisited(id: UUID, visitedDay: EventCalendarDay?) throws -> Place {
        lock.lock()
        defer { lock.unlock() }
        return try withTransaction {
            guard try placeLocked(id: id) != nil else {
                throw TimelineStoreError.placeNotFound
            }
            let now = clock.now()
            let resolvedDay = visitedDay ?? EventCalendarDay(date: now, timeZone: clock.currentTimeZone())
            let nowMs = Self.toEpochMs(now)
            try runStatement(
                """
                UPDATE places
                SET status = ?, first_visited_day = ?, revision = revision + 1, updated_at_ms = ?
                WHERE id = ?;
                """
            ) { stmt in
                sqlite3_bind_text(stmt, 1, PlaceVisitStatus.visited.rawValue, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 2, resolvedDay.isoString, -1, sqliteTransient)
                sqlite3_bind_int64(stmt, 3, nowMs)
                sqlite3_bind_text(stmt, 4, id.uuidString, -1, sqliteTransient)
            }
            if faultInjector.consumeFailureIfArmed() {
                throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
            }
            guard let updated = try placeLocked(id: id) else {
                throw TimelineStoreError.storageUnavailable("Corrupt place row in local archive")
            }
            return updated
        }
    }

    public func undoPlaceVisit(id: UUID) throws -> Place {
        try updatePlaceStatusLocked(id: id, to: .wantToGo)
    }

    public func cancelPlacePlan(id: UUID) throws -> Place {
        try updatePlaceStatusLocked(id: id, to: .canceled)
    }

    public func restorePlaceToWantToGo(id: UUID) throws -> Place {
        try updatePlaceStatusLocked(id: id, to: .wantToGo)
    }

    public func setPlaceLinkUnavailable(id: UUID, unavailable: Bool) throws -> Place {
        lock.lock()
        defer { lock.unlock() }
        return try withTransaction {
            guard try placeLocked(id: id) != nil else {
                throw TimelineStoreError.placeNotFound
            }
            let nowMs = Self.toEpochMs(clock.now())
            try runStatement(
                """
                UPDATE places
                SET link_marked_unavailable = ?, revision = revision + 1, updated_at_ms = ?
                WHERE id = ?;
                """
            ) { stmt in
                sqlite3_bind_int64(stmt, 1, unavailable ? 1 : 0)
                sqlite3_bind_int64(stmt, 2, nowMs)
                sqlite3_bind_text(stmt, 3, id.uuidString, -1, sqliteTransient)
            }
            if faultInjector.consumeFailureIfArmed() {
                throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
            }
            guard let updated = try placeLocked(id: id) else {
                throw TimelineStoreError.storageUnavailable("Corrupt place row in local archive")
            }
            return updated
        }
    }

    public func fetchPlaces() throws -> [Place] {
        lock.lock()
        defer { lock.unlock() }
        return try queryPlacesLocked(whereClause: nil, bind: nil)
    }

    public func fetchPlace(id: UUID) throws -> Place? {
        lock.lock()
        defer { lock.unlock() }
        return try placeLocked(id: id)
    }

    public func fetchPlaces(savedLinkId: UUID) throws -> [Place] {
        lock.lock()
        defer { lock.unlock() }
        return try queryPlacesLocked(whereClause: "WHERE saved_link_id = ?") { stmt in
            sqlite3_bind_text(stmt, 1, savedLinkId.uuidString, -1, sqliteTransient)
        }
    }

    public func filterPlaces(
        city: String?,
        status: PlaceFilterStatus,
        query: String
    ) throws -> [Place] {
        let trimmedCity = city?.trimmingCharacters(in: .whitespacesAndNewlines)
        let activeCity = (trimmedCity?.isEmpty == false) ? trimmedCity : nil
        let activeStatus = status.visitStatus
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)

        var conditions: [String] = []
        if activeCity != nil {
            conditions.append("city = ?")
        }
        if activeStatus != nil {
            conditions.append("status = ?")
        }
        let whereClause = conditions.isEmpty ? nil : "WHERE " + conditions.joined(separator: " AND ")

        let rows: [Place] = try {
            lock.lock()
            defer { lock.unlock() }
            return try queryPlacesLocked(whereClause: whereClause) { stmt in
                var index: Int32 = 1
                if let activeCity {
                    sqlite3_bind_text(stmt, index, activeCity, -1, sqliteTransient)
                    index += 1
                }
                if let activeStatus {
                    sqlite3_bind_text(stmt, index, activeStatus.rawValue, -1, sqliteTransient)
                    index += 1
                }
            }
        }()

        guard !trimmedQuery.isEmpty else {
            return rows
        }
        return rows.filter { place in
            place.name.localizedCaseInsensitiveContains(trimmedQuery)
                || place.city.localizedCaseInsensitiveContains(trimmedQuery)
                || place.sourceExcerpt.localizedCaseInsensitiveContains(trimmedQuery)
                || place.sourceTitle.localizedCaseInsensitiveContains(trimmedQuery)
        }
    }

    private func updatePlaceStatusLocked(id: UUID, to newStatus: PlaceVisitStatus) throws -> Place {
        lock.lock()
        defer { lock.unlock() }
        return try withTransaction {
            guard try placeLocked(id: id) != nil else {
                throw TimelineStoreError.placeNotFound
            }
            let nowMs = Self.toEpochMs(clock.now())
            try runStatement(
                """
                UPDATE places
                SET status = ?, first_visited_day = NULL, revision = revision + 1, updated_at_ms = ?
                WHERE id = ?;
                """
            ) { stmt in
                sqlite3_bind_text(stmt, 1, newStatus.rawValue, -1, sqliteTransient)
                sqlite3_bind_int64(stmt, 2, nowMs)
                sqlite3_bind_text(stmt, 3, id.uuidString, -1, sqliteTransient)
            }
            if faultInjector.consumeFailureIfArmed() {
                throw TimelineStoreError.diskWriteFailed("Disk write failed (injected fault)")
            }
            guard let updated = try placeLocked(id: id) else {
                throw TimelineStoreError.storageUnavailable("Corrupt place row in local archive")
            }
            return updated
        }
    }

    private func placeLocked(id: UUID) throws -> Place? {
        try queryPlacesLocked(whereClause: "WHERE id = ?") { stmt in
            sqlite3_bind_text(stmt, 1, id.uuidString, -1, sqliteTransient)
        }.first
    }

    private func queryPlacesLocked(
        whereClause: String?,
        bind: ((OpaquePointer) -> Void)?
    ) throws -> [Place] {
        guard let db else { throw TimelineStoreError.storageUnavailable("Database closed") }
        let sql = """
            SELECT id, name, city, status, first_visited_day, saved_link_id,
                   source_title, source_url, source_excerpt, link_marked_unavailable,
                   revision, created_at_ms, updated_at_ms
            FROM places
            \(whereClause ?? "")
            ORDER BY seq DESC;
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TimelineStoreError.storageUnavailable(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        bind?(stmt)

        var results: [Place] = []
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_ROW {
                results.append(try decodePlace(from: stmt))
            } else if step == SQLITE_DONE {
                break
            } else {
                throw TimelineStoreError.storageUnavailable(lastErrorMessage())
            }
        }
        return results
    }

    private func decodePlace(from stmt: OpaquePointer) throws -> Place {
        guard
            let idText = columnText(stmt, 0), let id = UUID(uuidString: idText),
            let name = columnText(stmt, 1),
            let city = columnText(stmt, 2),
            let statusText = columnText(stmt, 3), let status = PlaceVisitStatus(rawValue: statusText),
            let sourceTitle = columnText(stmt, 6),
            let sourceUrl = columnText(stmt, 7),
            let sourceExcerpt = columnText(stmt, 8)
        else {
            throw TimelineStoreError.storageUnavailable("Corrupt place row in local archive")
        }

        let firstVisitedDay: EventCalendarDay?
        if let dayText = columnText(stmt, 4) {
            guard let parsed = EventCalendarDay(isoString: dayText) else {
                throw TimelineStoreError.storageUnavailable("Corrupt first_visited_day in places")
            }
            firstVisitedDay = parsed
        } else {
            firstVisitedDay = nil
        }

        let savedLinkId: UUID?
        if let linkText = columnText(stmt, 5) {
            savedLinkId = UUID(uuidString: linkText)
        } else {
            savedLinkId = nil
        }

        let linkMarkedUnavailable = sqlite3_column_int64(stmt, 9) != 0
        let revision = Int(sqlite3_column_int64(stmt, 10))
        let createdAt = Self.fromEpochMs(sqlite3_column_int64(stmt, 11))
        let updatedAt = Self.fromEpochMs(sqlite3_column_int64(stmt, 12))

        return Place(
            id: id,
            name: name,
            city: city,
            status: status,
            firstVisitedDay: firstVisitedDay,
            savedLinkId: savedLinkId,
            sourceTitle: sourceTitle,
            sourceUrl: sourceUrl,
            sourceExcerpt: sourceExcerpt,
            linkMarkedUnavailable: linkMarkedUnavailable,
            revision: revision,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
    }
}
