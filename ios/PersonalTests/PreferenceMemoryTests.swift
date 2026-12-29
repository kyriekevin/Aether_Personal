import XCTest
import SQLite3
import PersonalCore

private final class MutableMemoryClock: TimelineClock, @unchecked Sendable {
    private let lock = NSLock()
    private var _date: Date
    private var _timeZone: TimeZone

    init(date: Date, timeZone: TimeZone) {
        self._date = date
        self._timeZone = timeZone
    }

    func setDate(_ date: Date) {
        lock.withLock { _date = date }
    }

    func now() -> Date { lock.withLock { _date } }
    func currentTimeZone() -> TimeZone { lock.withLock { _timeZone } }
}

private final class RecordingPreferenceSuggestionChannel: PreferenceSuggestionChannel, @unchecked Sendable {
    let channelVersion: String = "test-recording-v1"
    let isAvailable: Bool = true

    private let lock = NSLock()
    private var _recordedRequests: [PreferenceScopedSuggestionRequest] = []

    var recordedRequests: [PreferenceScopedSuggestionRequest] {
        lock.withLock { _recordedRequests }
    }

    func suggest(_ request: PreferenceScopedSuggestionRequest) async throws -> PreferenceScopedSuggestionResponse {
        lock.withLock { _recordedRequests.append(request) }
        let suggestion: String
        if request.appliedPreferences.isEmpty {
            suggestion = "通用\(request.scope.displayTitle)建议：未应用个人偏好"
        } else {
            let vals = request.appliedPreferences.map(\.valueText).joined(separator: "、")
            suggestion = "\(request.scope.displayTitle)建议（已应用：\(vals)）"
        }
        return PreferenceScopedSuggestionResponse(
            protocolVersion: request.protocolVersion,
            channelVersion: channelVersion,
            requestId: request.requestId,
            scope: request.scope,
            memoryEpoch: request.memoryEpoch,
            privacyWipeEpoch: request.privacyWipeEpoch,
            suggestionText: suggestion,
            referencedPreferenceIds: request.appliedPreferences.map(\.preferenceId)
        )
    }
}

private final class GatedDelayedPreferenceChannel: PreferenceSuggestionChannel, @unchecked Sendable {
    let channelVersion: String = "test-gated-delayed-v1"
    let isAvailable: Bool = true

    private let lock = NSLock()
    private var startedContinuation: CheckedContinuation<Void, Never>?
    private var releaseContinuation: CheckedContinuation<Void, Never>?
    private var didStart = false
    private var didRelease = false

    func waitUntilStarted() async {
        await withCheckedContinuation { cont in
            let alreadyStarted = lock.withLock {
                if didStart { return true }
                startedContinuation = cont
                return false
            }
            if alreadyStarted { cont.resume() }
        }
    }

    func release() {
        let cont: CheckedContinuation<Void, Never>? = lock.withLock {
            didRelease = true
            let c = releaseContinuation
            releaseContinuation = nil
            return c
        }
        cont?.resume()
    }

    func suggest(_ request: PreferenceScopedSuggestionRequest) async throws -> PreferenceScopedSuggestionResponse {
        let startCont: CheckedContinuation<Void, Never>? = lock.withLock {
            didStart = true
            let c = startedContinuation
            startedContinuation = nil
            return c
        }
        startCont?.resume()

        await withCheckedContinuation { cont in
            let alreadyReleased = lock.withLock {
                if didRelease { return true }
                releaseContinuation = cont
                return false
            }
            if alreadyReleased { cont.resume() }
        }

        let vals = request.appliedPreferences.map(\.valueText).joined(separator: "、")
        return PreferenceScopedSuggestionResponse(
            protocolVersion: request.protocolVersion,
            channelVersion: channelVersion,
            requestId: request.requestId,
            scope: request.scope,
            memoryEpoch: request.memoryEpoch,
            privacyWipeEpoch: request.privacyWipeEpoch,
            suggestionText: "延迟响应（带旧偏好：\(vals)）",
            referencedPreferenceIds: request.appliedPreferences.map(\.preferenceId)
        )
    }
}

final class PreferenceMemoryTests: XCTestCase {
    private var tempDir: URL!
    private var shanghaiTZ: TimeZone!
    private var baseDate: Date!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("personal-pa20-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        shanghaiTZ = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        baseDate = try makeLocalDate(year: 2026, month: 12, day: 26, hour: 12, minute: 34)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    private func makeLocalDate(year: Int, month: Int, day: Int, hour: Int, minute: Int) throws -> Date {
        var comps = DateComponents()
        comps.calendar = Calendar(identifier: .gregorian)
        comps.timeZone = shanghaiTZ
        comps.year = year
        comps.month = month
        comps.day = day
        comps.hour = hour
        comps.minute = minute
        return try XCTUnwrap(comps.date)
    }

    private func makeStore(
        fileName: String = "personal.sqlite",
        clock: (any TimelineClock)? = nil,
        faultInjector: WriteFaultInjector = WriteFaultInjector()
    ) throws -> SQLiteTimelineStore {
        let activeClock = clock ?? MutableMemoryClock(date: baseDate, timeZone: shanghaiTZ)
        return try SQLiteTimelineStore(
            storageURL: tempDir.appendingPathComponent(fileName),
            clock: activeClock,
            faultInjector: faultInjector
        )
    }

    // Spec RED -> GREEN: "删除后旧偏好仍进入请求"
    func testRedSlice0_ForgetPreferenceMustExcludeOldPreferenceFromNextScopedRequest() throws {
        let store = try makeStore(fileName: "red-slice0.sqlite")
        let today = EventCalendarDay(year: 2026, month: 12, day: 26)
        let savedNote = try store.saveCapture(rawText: "这次坐飞机喜欢窗边", requestId: "cap-red-0")
        let proposed = try store.proposePreferenceCandidate(
            valueText: "喜欢窗边",
            suggestedScope: .travel,
            sourceOrigin: .noteCandidate,
            sourceEntryId: savedNote.entry.id,
            sourceQuote: "这次坐飞机喜欢窗边",
            expiresOnDay: nil,
            requestId: "pref-red-0"
        )
        guard case .created(let candidate) = proposed else {
            return XCTFail("Expected newly created pending candidate")
        }
        let approved = try store.approvePreference(
            id: candidate.id,
            expectedRevision: candidate.revision,
            scope: .travel,
            valueText: "喜欢窗边",
            expiresOnDay: nil
        )

        // Forget the preference
        _ = try store.forgetPreference(id: approved.id, expectedRevision: approved.revision)

        // Next scoped request MUST contain 0 preferences (old preference must NOT leak into request)
        let activeAfterForget = try store.fetchActivePreferences(scope: .travel, on: today)
        let nextRequest = PreferenceContextAssembler.buildScopedRequest(
            requestId: "req-after-forget",
            scope: .travel,
            prompt: "帮我安排航班选座建议",
            localToday: today,
            memoryEpoch: try store.fetchPreferenceMemoryEpoch(),
            privacyWipeEpoch: try store.fetchPrivacyWipeEpoch(),
            indexedItems: activeAfterForget,
            totalStoredPreferences: try store.countAllPreferences()
        )
        XCTAssertTrue(
            nextRequest.appliedPreferences.isEmpty,
            "删除后旧偏好仍进入请求：期望忘记后旅行上下文为空，实际仍包含 \(nextRequest.appliedPreferences.map(\.valueText))"
        )
        XCTAssertFalse(nextRequest.canonicalSanitizedJSON().contains("喜欢窗边"))
    }

    // AC1: Saying "喜欢窗边" once does NOT auto-save as an active preference;
    // after explicit confirmation with scope "旅行", ONLY travel context includes "喜欢窗边"
    // and dining/work/spend/general contexts contain ZERO preferences.
    @MainActor
    func testAC1_OneOffNoteNotAutoSavedAndAfterApprovalOnlyTravelContextCarriesPreference() async throws {
        let clock = MutableMemoryClock(date: baseDate, timeZone: shanghaiTZ)
        let store = try makeStore(fileName: "ac1.sqlite", clock: clock)
        let channel = RecordingPreferenceSuggestionChannel()
        let vm = PreferenceMemoryViewModel(store: store, channel: channel, clock: clock)

        // Save a note mentioning "这次坐飞机喜欢窗边"
        let receipt = try store.saveCapture(rawText: "这次坐飞机喜欢窗边", requestId: "cap-ac1-1")
        XCTAssertTrue(try store.fetchAllPreferences().isEmpty, "Saving a note alone must NOT auto-create active preferences")

        // Even after scanning notes, it is ONLY a pending candidate — NEVER active in any request!
        let found = vm.scanNoteForCandidates(entryId: receipt.entry.id)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.status, .pending)
        XCTAssertEqual(found.first?.valueText, "喜欢窗边")
        XCTAssertEqual(found.first?.sourceEntryId, receipt.entry.id)

        let beforeRun = await vm.runScopedSuggestion(scope: .travel, stageLabel: "确认前 · 旅行")
        XCTAssertNotNil(beforeRun)
        XCTAssertEqual(beforeRun?.appliedPreferences.count, 0)
        XCTAssertFalse(beforeRun?.sanitizedPayloadJSON.contains("喜欢窗边") == true)

        // Explicitly confirm with scope .travel
        let candidate = try XCTUnwrap(found.first)
        let approved = vm.approvePreference(id: candidate.id, scope: .travel, valueText: "喜欢窗边", expiresOnDay: nil)
        XCTAssertEqual(approved?.status, .approved)
        XCTAssertEqual(approved?.scope, .travel)

        // Travel scope carries "喜欢窗边"
        let travelRun = await vm.runScopedSuggestion(scope: .travel, stageLabel: "确认后 · 旅行")
        XCTAssertEqual(travelRun?.appliedPreferences.map(\.valueText), ["喜欢窗边"])
        XCTAssertTrue(travelRun?.sanitizedPayloadJSON.contains("喜欢窗边") == true)
        XCTAssertTrue(travelRun?.suggestionText?.contains("喜欢窗边") == true)

        // Non-travel scopes (dining, work, spend, general) MUST contain ZERO preferences
        for otherScope in [PreferenceScope.dining, .work, .spend, .general] {
            let otherRun = await vm.runScopedSuggestion(scope: otherScope, stageLabel: "确认后 · \(otherScope.displayTitle)")
            XCTAssertEqual(otherRun?.appliedPreferences.count, 0, "Scope \(otherScope.rawValue) must not receive travel preference")
            XCTAssertFalse(otherRun?.sanitizedPayloadJSON.contains("喜欢窗边") == true)
        }

        // Verify sanitized payload never leaks raw note body ("这次坐飞机")
        let recordedTravel = try XCTUnwrap(channel.recordedRequests.first(where: { $0.appliedPreferences.count == 1 }))
        XCTAssertFalse(recordedTravel.canonicalSanitizedJSON().contains("这次坐飞机"))
    }

    // AC2: Editing "喜欢窗边" -> "喜欢走道" records revision history, atomically updates scope index/cache,
    // and next travel request contains ONLY "喜欢走道" (ZERO "窗边"), while other scopes contain neither.
    @MainActor
    func testAC2_EditPreferenceReplacesOldValueRecordsRevisionAndKeepsOtherScopesEmpty() async throws {
        let clock = MutableMemoryClock(date: baseDate, timeZone: shanghaiTZ)
        let store = try makeStore(fileName: "ac2.sqlite", clock: clock)
        let channel = RecordingPreferenceSuggestionChannel()
        let vm = PreferenceMemoryViewModel(store: store, channel: channel, clock: clock)

        let note = try store.saveCapture(rawText: "这次坐飞机喜欢窗边", requestId: "cap-ac2")
        let found = vm.scanNoteForCandidates(entryId: note.entry.id)
        let approved = try XCTUnwrap(vm.approvePreference(id: try XCTUnwrap(found.first?.id), scope: .travel, valueText: "喜欢窗边", expiresOnDay: nil))

        _ = await vm.runScopedSuggestion(scope: .travel, stageLabel: "修改前 · 旅行")

        // Edit from "喜欢窗边" to "喜欢走道"
        let updated = try XCTUnwrap(vm.updatePreference(id: approved.id, valueText: "喜欢走道", scope: .travel, expiresOnDay: nil))
        XCTAssertEqual(updated.valueText, "喜欢走道")
        XCTAssertEqual(updated.revision, approved.revision + 1)
        XCTAssertTrue(updated.revisions.contains(where: { $0.kind == .edited && $0.previousValue == "喜欢窗边" && $0.newValue == "喜欢走道" }))

        // Old cached run carrying "喜欢窗边" must have been purged from disk
        let cachedRunsAfterEdit = try store.fetchSuggestionRuns(limit: 20)
        XCTAssertTrue(cachedRunsAfterEdit.isEmpty, "Editing preference must purge stale disk cache carrying old value")

        // Next travel request contains ONLY "喜欢走道" and ZERO "窗边"
        let afterEditTravel = await vm.runScopedSuggestion(scope: .travel, stageLabel: "修改后 · 旅行")
        XCTAssertEqual(afterEditTravel?.appliedPreferences.map(\.valueText), ["喜欢走道"])
        XCTAssertFalse(afterEditTravel?.sanitizedPayloadJSON.contains("窗边") == true)
        XCTAssertTrue(afterEditTravel?.sanitizedPayloadJSON.contains("喜欢走道") == true)

        // Diff accurately captures removed "喜欢窗边" and added "喜欢走道"
        XCTAssertEqual(vm.latestDiff?.removedValues, ["喜欢窗边"])
        XCTAssertEqual(vm.latestDiff?.addedValues, ["喜欢走道"])

        // Other scopes contain neither
        for otherScope in [PreferenceScope.dining, .work, .spend, .general] {
            let otherRun = await vm.runScopedSuggestion(scope: otherScope)
            XCTAssertTrue(otherRun?.appliedPreferences.isEmpty == true)
            XCTAssertFalse(otherRun?.sanitizedPayloadJSON.contains("窗边") == true)
            XCTAssertFalse(otherRun?.sanitizedPayloadJSON.contains("走道") == true)
        }
    }

    // AC3 (Part 1 - Expiration): Once expiresOnDay < localToday, excluded from context assembly
    // and never resurrects across cold restart.
    @MainActor
    func testAC3_ExpiredPreferenceExcludedAndNeverResurrectsAfterColdRestart() async throws {
        let clock = MutableMemoryClock(date: baseDate, timeZone: shanghaiTZ)
        let storeURL = tempDir.appendingPathComponent("ac3-expiry.sqlite")
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let channel = RecordingPreferenceSuggestionChannel()
        let vm = PreferenceMemoryViewModel(store: store, channel: channel, clock: clock)

        let note = try store.saveCapture(rawText: "这次坐飞机喜欢窗边", requestId: "cap-exp")
        let found = vm.scanNoteForCandidates(entryId: note.entry.id)
        let expiryDay = EventCalendarDay(year: 2026, month: 12, day: 27) // Valid on 12-26 & 12-27; expired on 12-28
        let approved = try XCTUnwrap(vm.approvePreference(
            id: try XCTUnwrap(found.first?.id),
            scope: .travel,
            valueText: "喜欢窗边",
            expiresOnDay: expiryDay
        ))
        XCTAssertEqual(approved.expiresOnDay, expiryDay)

        // Valid on 2026-12-27 (inclusive)
        clock.setDate(try makeLocalDate(year: 2026, month: 12, day: 27, hour: 23, minute: 50))
        let onLastDay = await vm.runScopedSuggestion(scope: .travel)
        XCTAssertEqual(onLastDay?.appliedPreferences.map(\.valueText), ["喜欢窗边"])

        // Expired starting 2026-12-28 (strictly local day comparison, no fabricated timestamps)
        clock.setDate(try makeLocalDate(year: 2026, month: 12, day: 28, hour: 0, minute: 5))
        let onExpiredDay = await vm.runScopedSuggestion(scope: .travel)
        XCTAssertTrue(onExpiredDay?.appliedPreferences.isEmpty == true)
        XCTAssertFalse(onExpiredDay?.sanitizedPayloadJSON.contains("喜欢窗边") == true)

        // Cold restart on 2026-12-28: still excluded!
        let restartedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let restartedVM = PreferenceMemoryViewModel(store: restartedStore, channel: channel, clock: clock)
        XCTAssertTrue(restartedVM.reload())
        XCTAssertEqual(restartedVM.activeApprovedCount, 0)
        XCTAssertEqual(restartedVM.expiredApprovedCount, 1)
        let afterRestartRun = await restartedVM.runScopedSuggestion(scope: .travel)
        XCTAssertTrue(afterRestartRun?.appliedPreferences.isEmpty == true)

        // Original note remains completely intact!
        let intactNote = try restartedStore.fetchEntry(id: note.entry.id)
        XCTAssertEqual(intactNote?.rawText, "这次坐飞机喜欢窗边")
    }

    // AC3 (Part 2 - Forget + In-flight invalidation + Cold restart + Re-scan suppression + Original note intact)
    @MainActor
    func testAC3_ForgetPurgesIndexCacheInvalidatesInFlightResponseBlocksNoteResurrectionAndKeepsOriginalNoteIntact() async throws {
        let clock = MutableMemoryClock(date: baseDate, timeZone: shanghaiTZ)
        let storeURL = tempDir.appendingPathComponent("ac3-forget.sqlite")
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let delayedChannel = GatedDelayedPreferenceChannel()
        let vm = PreferenceMemoryViewModel(store: store, channel: delayedChannel, clock: clock)

        // 1. Original note -> pending -> approve ("喜欢窗边") -> edit ("喜欢走道")
        let note = try store.saveCapture(rawText: "这次坐飞机喜欢窗边", requestId: "cap-ac3-forget")
        let found = vm.scanNoteForCandidates(entryId: note.entry.id)
        let approved = try XCTUnwrap(vm.approvePreference(id: try XCTUnwrap(found.first?.id), scope: .travel, valueText: "喜欢窗边", expiresOnDay: nil))
        let edited = try XCTUnwrap(vm.updatePreference(id: approved.id, valueText: "喜欢走道", scope: .travel, expiresOnDay: nil))

        // 2. Start an in-flight suggestion carrying "喜欢走道"
        let inFlightTask = Task { @MainActor in
            await vm.runScopedSuggestion(scope: .travel, stageLabel: "在途请求", requestId: "req-in-flight-1")
        }
        await delayedChannel.waitUntilStarted()
        XCTAssertTrue(vm.isProcessingSuggestion)

        // 3. Forget while the request is in-flight!
        let receipt = try XCTUnwrap(vm.forgetPreference(id: edited.id))
        XCTAssertEqual(receipt.sourceEntryId, note.entry.id)
        XCTAssertFalse(vm.isProcessingSuggestion)
        XCTAssertTrue(vm.preferences.isEmpty)
        XCTAssertTrue(try store.fetchActivePreferences(scope: .travel, on: vm.today).isEmpty)
        XCTAssertTrue(try store.fetchSuggestionRuns(limit: 20).isEmpty)
        XCTAssertGreaterThanOrEqual(try store.fetchSuppressionCount(), 2) // Both "喜欢窗边" & "喜欢走道" suppressed!

        // 4. Release the delayed in-flight response AFTER forget -> MUST be discarded!
        delayedChannel.release()
        let inFlightResult = await inFlightTask.value
        XCTAssertNil(inFlightResult, "In-flight response started before forget must be discarded")
        XCTAssertNil(vm.latestRun)
        XCTAssertTrue(try store.fetchSuggestionRuns(limit: 20).isEmpty)

        // Also test direct store-level stale epoch rejection
        let staleRun = PreferenceSuggestionRun(
            requestId: "stale-direct-save",
            stageLabel: "过期写入",
            scope: .travel,
            prompt: "test",
            appliedPreferences: [
                PreferenceContextItem(preferenceId: edited.id, scope: .travel, valueText: "喜欢走道", expiresOnDayISO: nil, revision: edited.revision)
            ],
            sanitizedPayloadJSON: "{\"value\":\"喜欢走道\"}",
            suggestionText: "stale",
            channelStatus: .completedDebugDouble,
            channelVersion: "test",
            memoryEpoch: receipt.newMemoryEpoch - 1,
            createdAt: baseDate
        )
        XCTAssertThrowsError(
            try store.saveSuggestionRun(
                staleRun,
                expectedMemoryEpoch: receipt.newMemoryEpoch - 1,
                expectedPrivacyWipeEpoch: try store.fetchPrivacyWipeEpoch()
            )
        ) { error in
            XCTAssertEqual(error as? TimelineStoreError, .stalePreferenceMemoryEpoch)
        }

        // 5. Cold restart + re-scan the old original note -> MUST NOT resurrect "喜欢窗边" OR "喜欢走道"!
        let restartedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let recChannel = RecordingPreferenceSuggestionChannel()
        let restartedVM = PreferenceMemoryViewModel(store: restartedStore, channel: recChannel, clock: clock)
        XCTAssertTrue(restartedVM.reload())
        XCTAssertTrue(restartedVM.preferences.isEmpty)

        let rescanned = restartedVM.scanNoteForCandidates(entryId: note.entry.id)
        XCTAssertTrue(rescanned.isEmpty, "Re-scanning old original note must NEVER resurrect forgotten preference")
        XCTAssertEqual(restartedVM.scanAllNotesForCandidates(), 0)
        XCTAssertTrue(restartedVM.preferences.isEmpty)

        // Retry suggestion after restart -> 0 preferences
        let retryRun = await restartedVM.runScopedSuggestion(scope: .travel, stageLabel: "忘记后重试 · 旅行")
        XCTAssertEqual(retryRun?.appliedPreferences.count, 0)
        XCTAssertFalse(retryRun?.sanitizedPayloadJSON.contains("窗边") == true)
        XCTAssertFalse(retryRun?.sanitizedPayloadJSON.contains("走道") == true)

        // 6. Original note in `captures`/`events` remains completely intact and independently viewable!
        let intactNote = try restartedStore.fetchEntry(id: note.entry.id)
        XCTAssertEqual(intactNote?.rawText, "这次坐飞机喜欢窗边")
    }

    // AC4: Default production channel is UnavailablePreferenceSuggestionChannel (0 outbound calls),
    // cleanly generates offline sanitized preview & before-vs-after diff.
    @MainActor
    func testAC4_DefaultProductionChannelZeroOutboundAndOfflineSanitizedDiff() async throws {
        let clock = MutableMemoryClock(date: baseDate, timeZone: shanghaiTZ)
        let store = try makeStore(fileName: "ac4-offline.sqlite", clock: clock)
        let vm = PreferenceMemoryViewModel(
            store: store,
            channel: UnavailablePreferenceSuggestionChannel(),
            clock: clock
        )
        XCTAssertFalse(vm.isChannelAvailable)

        let before = await vm.runScopedSuggestion(scope: .travel, stageLabel: "确认前")
        XCTAssertEqual(before?.channelStatus, .previewOnlyOffline)
        XCTAssertEqual(vm.outboundRequestCount, 0)
        XCTAssertNil(vm.lastOutboundRequest)

        let cand = try XCTUnwrap(vm.proposeManualCandidate(valueText: "喜欢窗边", scope: .travel, requestId: "man-1"))
        _ = vm.approvePreference(id: cand.id, scope: .travel)

        let after = await vm.runScopedSuggestion(scope: .travel, stageLabel: "确认后")
        XCTAssertEqual(after?.channelStatus, .previewOnlyOffline)
        XCTAssertEqual(after?.appliedPreferences.map(\.valueText), ["喜欢窗边"])
        XCTAssertEqual(vm.outboundRequestCount, 0, "Unavailable production channel must make ZERO outbound calls")
        XCTAssertEqual(vm.latestDiff?.addedValues, ["喜欢窗边"])
    }

    // Fault rollback & retry recovery + requestId replay idempotency
    @MainActor
    func testFaultRollbackAndRequestIdReplayIdempotency() throws {
        let clock = MutableMemoryClock(date: baseDate, timeZone: shanghaiTZ)
        let faultInjector = WriteFaultInjector()
        let store = try makeStore(fileName: "fault-idemp.sqlite", clock: clock, faultInjector: faultInjector)

        // Idempotent replay on same requestId
        let first = try store.proposePreferenceCandidate(
            valueText: "喜欢安静咖啡馆",
            suggestedScope: .dining,
            sourceOrigin: .manual,
            sourceEntryId: nil,
            sourceQuote: nil,
            expiresOnDay: nil,
            requestId: "idemp-req-1"
        )
        let replay = try store.proposePreferenceCandidate(
            valueText: "喜欢安静咖啡馆",
            suggestedScope: .dining,
            sourceOrigin: .manual,
            sourceEntryId: nil,
            sourceQuote: nil,
            expiresOnDay: nil,
            requestId: "idemp-req-1"
        )
        guard case .created(let createdPref) = first, case .existing(let replayedPref) = replay else {
            return XCTFail("Expected .created then .existing on requestId replay")
        }
        XCTAssertEqual(createdPref.id, replayedPref.id)
        XCTAssertEqual(try store.countAllPreferences(), 1)

        // Approve cleanly
        let approved = try store.approvePreference(
            id: createdPref.id,
            expectedRevision: createdPref.revision,
            scope: .dining,
            valueText: nil,
            expiresOnDay: nil
        )

        // Arm fault for forget -> rolls back completely, active index & row remain intact!
        faultInjector.armNextFailure(count: 1)
        XCTAssertThrowsError(try store.forgetPreference(id: approved.id, expectedRevision: approved.revision))
        XCTAssertEqual(try store.countAllPreferences(), 1)
        XCTAssertEqual(try store.fetchActivePreferences(scope: .dining, on: EventCalendarDay(year: 2026, month: 12, day: 26)).count, 1)
        XCTAssertEqual(try store.fetchSuppressionCount(), 0)

        // Retry forget succeeds atomically
        _ = try store.forgetPreference(id: approved.id, expectedRevision: approved.revision)
        XCTAssertEqual(try store.countAllPreferences(), 0)
        XCTAssertEqual(try store.fetchActivePreferences(scope: .dining, on: EventCalendarDay(year: 2026, month: 12, day: 26)).count, 0)
        XCTAssertEqual(try store.fetchSuppressionCount(), 1)
    }

    // Free-exploration counterexample: different domain ("不吃香菜" in dining, scope changed to general,
    // unauthorized preference ID returned by rogue channel rejected by validator).
    @MainActor
    func testFreeExploration_DiningDietaryPreferenceScopeMoveAndRogueChannelRejection() async throws {
        let clock = MutableMemoryClock(date: baseDate, timeZone: shanghaiTZ)
        let store = try makeStore(fileName: "free-explore.sqlite", clock: clock)
        let channel = RecordingPreferenceSuggestionChannel()
        let vm = PreferenceMemoryViewModel(store: store, channel: channel, clock: clock)

        let note = try store.saveCapture(rawText: "今天吃火锅发现自己不吃香菜，但朋友点了香菜丸子", requestId: "cap-dining-1")
        let candidates = vm.scanNoteForCandidates(entryId: note.entry.id)
        XCTAssertEqual(candidates.count, 1)
        XCTAssertEqual(candidates.first?.valueText, "不吃香菜")
        XCTAssertEqual(candidates.first?.scope, .dining)

        let approved = try XCTUnwrap(vm.approvePreference(
            id: try XCTUnwrap(candidates.first?.id),
            scope: .dining,
            valueText: "不吃香菜",
            expiresOnDay: EventCalendarDay(year: 2027, month: 1, day: 15)
        ))

        // Dining carries "不吃香菜", travel does NOT
        let diningRun = await vm.runScopedSuggestion(scope: .dining)
        XCTAssertEqual(diningRun?.appliedPreferences.map(\.valueText), ["不吃香菜"])
        let travelRun = await vm.runScopedSuggestion(scope: .travel)
        XCTAssertTrue(travelRun?.appliedPreferences.isEmpty == true)

        // Move scope from dining -> general: dining now has 0, general has 1!
        let moved = try XCTUnwrap(vm.updatePreference(
            id: approved.id,
            valueText: "不吃香菜",
            scope: .general,
            expiresOnDay: EventCalendarDay(year: 2027, month: 1, day: 15)
        ))
        XCTAssertTrue(moved.revisions.contains(where: { $0.kind == .scopeChanged && $0.previousScope == .dining && $0.newScope == .general }))
        let diningAfterMove = await vm.runScopedSuggestion(scope: .dining)
        XCTAssertTrue(diningAfterMove?.appliedPreferences.isEmpty == true)
        let generalAfterMove = await vm.runScopedSuggestion(scope: .general)
        XCTAssertEqual(generalAfterMove?.appliedPreferences.map(\.valueText), ["不吃香菜"])

        // Validator rejects a rogue channel referencing an unauthorized preference ID
        let req = try XCTUnwrap(vm.refreshScopedPreviewOnly(scope: .travel))
        let rogueResponse = PreferenceScopedSuggestionResponse(
            protocolVersion: req.protocolVersion,
            channelVersion: "rogue-v1",
            requestId: req.requestId,
            scope: .travel,
            memoryEpoch: req.memoryEpoch,
            privacyWipeEpoch: req.privacyWipeEpoch,
            suggestionText: "偷塞了未授权偏好",
            referencedPreferenceIds: [approved.id]
        )
        XCTAssertThrowsError(try PreferenceContextAssembler.validateResponse(rogueResponse, for: req)) { error in
            XCTAssertEqual(error as? PreferenceSuggestionChannelError, .malformedOutput("unauthorized_preference_reference"))
        }
    }

    // Legacy archive migration: opening a pre-PA-20 archive creates empty preference tables without modifying existing notes.
    func testLegacyArchiveMigrationOpensCleanlyWithZeroUnregisteredTables() throws {
        let legacyURL = tempDir.appendingPathComponent("legacy-pre-pa20.sqlite")
        var rawDB: OpaquePointer?
        XCTAssertEqual(sqlite3_open(legacyURL.path, &rawDB), SQLITE_OK)
        let sql = legacyDiskSchemaSQL(
            nullableOccurredAt: true,
            includesSpaceTables: true,
            includesVersionHistory: true
        ) + """
        INSERT INTO captures (id, request_id, raw_text, occurred_at_ms, original_tz_id, original_utc_offset_s, received_at_ms)
        VALUES ('11111111-1111-4111-8111-111111111111', 'leg-pa20-1', '旧档案里关于航班的笔记', 1798259640000, 'Asia/Shanghai', 28800, 1798259640000);
        INSERT INTO events (id, capture_id, summary, occurred_at_ms, original_tz_id, original_utc_offset_s, received_at_ms, seq, current_version)
        VALUES ('22222222-2222-4222-8222-222222222222', '11111111-1111-4111-8111-111111111111', '旧档案里关于航班的笔记', 1798259640000, 'Asia/Shanghai', 28800, 1798259640000, 1, 1);
        INSERT INTO event_versions (id, event_id, version_number, occurred_at_ms, original_tz_id, original_utc_offset_s, date_precision, occurred_day, created_at_ms)
        VALUES ('33333333-3333-4333-8333-333333333333', '22222222-2222-4222-8222-222222222222', 1, 1798259640000, 'Asia/Shanghai', 28800, 'instant', NULL, 1798259640000);
        INSERT INTO receipts (id, capture_id, event_id, request_id, status, saved_at_ms)
        VALUES ('44444444-4444-4444-8444-444444444444', '11111111-1111-4111-8111-111111111111', '22222222-2222-4222-8222-222222222222', 'leg-pa20-1', 'saved_locally', 1798259640000);
        """
        var errMsg: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(rawDB, sql, nil, nil, &errMsg)
        if let errMsg { sqlite3_free(errMsg) }
        XCTAssertEqual(rc, SQLITE_OK)
        sqlite3_close(rawDB)

        let migrated = try SQLiteTimelineStore(
            storageURL: legacyURL,
            clock: MutableMemoryClock(date: baseDate, timeZone: shanghaiTZ)
        )
        XCTAssertEqual(try migrated.fetchEntries().count, 1)
        XCTAssertEqual(try migrated.fetchAllPreferences().count, 0)
        let inv = try migrated.fetchPrivacyInventory()
        XCTAssertFalse(inv.hasUnregisteredTables, "All PA-20 tables must be registered in PrivacyDataRegistry")
    }

    // Spec A1 (a): In-flight async response spanning midnight expiration MUST be discarded without persisting.
    @MainActor
    func testAC3_InFlightResponseSpanningMidnightExpirationDiscardedWithoutPersisting() async throws {
        let clock = MutableMemoryClock(
            date: try makeLocalDate(year: 2026, month: 12, day: 27, hour: 23, minute: 59),
            timeZone: shanghaiTZ
        )
        let store = try makeStore(fileName: "ac3-inflight-midnight.sqlite", clock: clock)
        let delayedChannel = GatedDelayedPreferenceChannel()
        let vm = PreferenceMemoryViewModel(store: store, channel: delayedChannel, clock: clock)

        let cand = try XCTUnwrap(vm.proposeManualCandidate(
            valueText: "喜欢窗边",
            scope: .travel,
            expiresOnDay: EventCalendarDay(year: 2026, month: 12, day: 27),
            requestId: "exp-inflight-1"
        ))
        let approved = try XCTUnwrap(vm.approvePreference(
            id: cand.id,
            scope: .travel,
            valueText: "喜欢窗边",
            expiresOnDay: EventCalendarDay(year: 2026, month: 12, day: 27)
        ))

        let inFlight = Task { @MainActor in
            await vm.runScopedSuggestion(scope: .travel, stageLabel: "跨午夜在途请求", requestId: "req-midnight-1")
        }
        await delayedChannel.waitUntilStarted()
        XCTAssertTrue(vm.isProcessingSuggestion)

        // Advance clock past local midnight to 2026-12-28 00:01 while response is still in flight!
        clock.setDate(try makeLocalDate(year: 2026, month: 12, day: 28, hour: 0, minute: 1))
        delayedChannel.release()

        let result = await inFlight.value
        XCTAssertNil(result, "In-flight response whose applied preference expired across midnight must be discarded")
        XCTAssertNil(vm.latestRun)
        XCTAssertTrue(try store.fetchSuggestionRuns(limit: 20).isEmpty)
        XCTAssertEqual(vm.activeApprovedCount, 0)
        XCTAssertEqual(vm.expiredApprovedCount, 1)

        // Direct validator check against post-midnight localToday also rejects expired applied preference
        let staleReq = PreferenceScopedSuggestionRequest(
            requestId: "req-validate-exp",
            scope: .travel,
            prompt: "test",
            localTodayISO: "2026-12-27",
            memoryEpoch: try store.fetchPreferenceMemoryEpoch(),
            privacyWipeEpoch: try store.fetchPrivacyWipeEpoch(),
            appliedPreferences: [
                PreferenceContextItem(
                    preferenceId: approved.id,
                    scope: .travel,
                    valueText: "喜欢窗边",
                    expiresOnDayISO: "2026-12-27",
                    revision: approved.revision
                )
            ],
            excludedPreferenceCount: 0
        )
        let resp = PreferenceScopedSuggestionResponse(
            channelVersion: "test",
            requestId: staleReq.requestId,
            scope: .travel,
            memoryEpoch: staleReq.memoryEpoch,
            privacyWipeEpoch: staleReq.privacyWipeEpoch,
            suggestionText: "stale",
            referencedPreferenceIds: [approved.id]
        )
        XCTAssertThrowsError(
            try PreferenceContextAssembler.validateResponse(
                resp,
                for: staleReq,
                currentLocalToday: EventCalendarDay(year: 2026, month: 12, day: 28)
            )
        ) { error in
            XCTAssertEqual(error as? PreferenceSuggestionChannelError, .malformedOutput("expired_preference_in_flight"))
        }

        // Direct store-level saveSuggestionRun also rejects expired applied preference
        let expiredRun = PreferenceSuggestionRun(
            requestId: "direct-expired-run",
            stageLabel: "过期写入",
            scope: .travel,
            prompt: "test",
            appliedPreferences: staleReq.appliedPreferences,
            sanitizedPayloadJSON: staleReq.canonicalSanitizedJSON(),
            suggestionText: "stale",
            channelStatus: .completedDebugDouble,
            channelVersion: "test",
            memoryEpoch: staleReq.memoryEpoch,
            createdAt: clock.now()
        )
        XCTAssertThrowsError(
            try store.saveSuggestionRun(
                expiredRun,
                expectedMemoryEpoch: staleReq.memoryEpoch,
                expectedPrivacyWipeEpoch: staleReq.privacyWipeEpoch
            )
        ) { error in
            XCTAssertEqual(error as? TimelineStoreError, .stalePreferenceMemoryEpoch)
        }
    }

    // Spec A1 (b): Cold-restarting directly after midnight expiration (WITHOUT running a new query first)
    // MUST purge expired scope index rows AND expired cached runs so no expired run resurfaces!
    @MainActor
    func testAC3_ColdRestartDirectlyAfterMidnightDoesNotResurfaceExpiredCachedRun() async throws {
        let clock = MutableMemoryClock(
            date: try makeLocalDate(year: 2026, month: 12, day: 27, hour: 20, minute: 0),
            timeZone: shanghaiTZ
        )
        let storeURL = tempDir.appendingPathComponent("ac3-cold-restart-midnight.sqlite")
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let channel = RecordingPreferenceSuggestionChannel()
        let vm = PreferenceMemoryViewModel(store: store, channel: channel, clock: clock)

        let cand = try XCTUnwrap(vm.proposeManualCandidate(
            valueText: "喜欢窗边",
            scope: .travel,
            expiresOnDay: EventCalendarDay(year: 2026, month: 12, day: 27),
            requestId: "exp-restart-1"
        ))
        _ = try XCTUnwrap(vm.approvePreference(
            id: cand.id,
            scope: .travel,
            valueText: "喜欢窗边",
            expiresOnDay: EventCalendarDay(year: 2026, month: 12, day: 27)
        ))

        // Persist a cached run on 2026-12-27 while preference is still active
        let runOn27 = await vm.runScopedSuggestion(scope: .travel, stageLabel: "过期前")
        XCTAssertEqual(runOn27?.appliedPreferences.map(\.valueText), ["喜欢窗边"])
        XCTAssertEqual(try store.fetchSuggestionRuns(limit: 20).count, 1)

        // Advance clock past midnight to 2026-12-28 and cold-restart WITHOUT running any new query!
        clock.setDate(try makeLocalDate(year: 2026, month: 12, day: 28, hour: 0, minute: 5))
        let restartedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let restartedVM = PreferenceMemoryViewModel(store: restartedStore, channel: channel, clock: clock)
        XCTAssertTrue(restartedVM.reload())

        XCTAssertNil(restartedVM.latestRun, "Cold restart after midnight must NOT resurface expired cached run")
        XCTAssertNil(restartedVM.latestDiff)
        XCTAssertEqual(restartedVM.activeApprovedCount, 0)
        XCTAssertEqual(restartedVM.expiredApprovedCount, 1)
        XCTAssertTrue(restartedVM.latestRequestPreview?.appliedPreferences.isEmpty == true)
        XCTAssertTrue(try restartedStore.fetchSuggestionRuns(limit: 20).isEmpty)
        XCTAssertTrue(try restartedStore.fetchActivePreferences(scope: .travel, on: restartedVM.today).isEmpty)
    }

    // Spec A3: Forgetting preference from Note A blocks automatic resurrection from OTHER pre-existing old Note B!
    @MainActor
    func testAC3_MultiNoteForgetSuppressionPreventsOtherPreExistingNoteFromResurrecting() throws {
        let clock = MutableMemoryClock(date: baseDate, timeZone: shanghaiTZ)
        let store = try makeStore(fileName: "ac3-multi-note-suppress.sqlite", clock: clock)
        let vm = PreferenceMemoryViewModel(store: store, clock: clock)

        // Two pre-existing old notes both mentioning "喜欢窗边"
        let noteA = try store.saveCapture(rawText: "坐飞机喜欢窗边", requestId: "cap-note-a")
        let noteB = try store.saveCapture(rawText: "高铁喜欢窗边", requestId: "cap-note-b")

        // Scan Note A, approve, then forget!
        let foundA = vm.scanNoteForCandidates(entryId: noteA.entry.id)
        XCTAssertEqual(foundA.count, 1)
        let approvedA = try XCTUnwrap(vm.approvePreference(id: try XCTUnwrap(foundA.first?.id), scope: .travel))
        XCTAssertNotNil(vm.forgetPreference(id: approvedA.id))

        // Scanning ALL notes (including pre-existing Note B) MUST NOT resurrect "喜欢窗边"!
        XCTAssertEqual(vm.scanAllNotesForCandidates(), 0)
        XCTAssertTrue(vm.preferences.isEmpty, "Pre-existing Note B must not resurrect forgotten preference from Note A")
        XCTAssertTrue(vm.scanNoteForCandidates(entryId: noteB.entry.id).isEmpty)

        // Both original notes remain intact!
        XCTAssertEqual(try store.fetchEntry(id: noteA.entry.id)?.rawText, "坐飞机喜欢窗边")
        XCTAssertEqual(try store.fetchEntry(id: noteB.entry.id)?.rawText, "高铁喜欢窗边")
    }

    // Spec C1: latestDiff cleared immediately on forgetPreference & updatePreference;
    // lastForgottenSourceEntryId preserved through post-forget retry and cleared on unrelated actions.
    @MainActor
    func testSpecC1_LatestDiffClearedImmediatelyOnForgetAndEditAndForgottenSourceClearedOnUnrelatedActions() async throws {
        let clock = MutableMemoryClock(date: baseDate, timeZone: shanghaiTZ)
        let store = try makeStore(fileName: "spec-c1-diff-clear.sqlite", clock: clock)
        let channel = RecordingPreferenceSuggestionChannel()
        let vm = PreferenceMemoryViewModel(store: store, channel: channel, clock: clock)

        let note = try store.saveCapture(rawText: "这次坐飞机喜欢窗边", requestId: "cap-c1")
        let found = vm.scanNoteForCandidates(entryId: note.entry.id)
        let cand = try XCTUnwrap(found.first)

        // Create a non-nil latestDiff via two runs (before & after approval)
        _ = await vm.runScopedSuggestion(scope: .travel, stageLabel: "确认前")
        let approved = try XCTUnwrap(vm.approvePreference(id: cand.id, scope: .travel))
        _ = await vm.runScopedSuggestion(scope: .travel, stageLabel: "确认后")
        XCTAssertNotNil(vm.latestDiff)

        // Update preference -> latestDiff MUST be nil immediately BEFORE retry!
        let edited = try XCTUnwrap(vm.updatePreference(id: approved.id, valueText: "喜欢走道", scope: .travel, expiresOnDay: nil))
        XCTAssertNil(vm.latestDiff, "Pre-edit latestDiff must be cleared immediately on updatePreference")
        XCTAssertNil(vm.latestRun)

        // Run post-edit suggestion -> fresh diff reflects edit
        _ = await vm.runScopedSuggestion(scope: .travel, stageLabel: "修改后")
        XCTAssertEqual(vm.latestDiff?.addedValues, ["喜欢走道"])
        XCTAssertEqual(vm.latestDiff?.removedValues, ["喜欢窗边"])

        // Forget preference -> latestDiff MUST be nil immediately BEFORE retry, lastForgottenSourceEntryId set!
        XCTAssertNotNil(vm.forgetPreference(id: edited.id))
        XCTAssertNil(vm.latestDiff, "Forgotten value must not linger in latestDiff before retry")
        XCTAssertNil(vm.latestRun)
        XCTAssertEqual(vm.lastForgottenSourceEntryId, note.entry.id)

        // Post-forget retry preserves lastForgottenSourceEntryId so user can inspect intact source note
        _ = await vm.runScopedSuggestion(scope: .travel, stageLabel: "忘记后重试")
        XCTAssertEqual(vm.lastForgottenSourceEntryId, note.entry.id)
        XCTAssertEqual(vm.latestDiff?.removedValues, ["喜欢走道"])

        // Unrelated action (proposeManualCandidate / approvePreference / scanAllNotesForCandidates) clears lastForgottenSourceEntryId
        let manual = try XCTUnwrap(vm.proposeManualCandidate(valueText: "偏好安静车厢", scope: .travel, requestId: "c1-man-1"))
        XCTAssertNil(vm.lastForgottenSourceEntryId)
        _ = vm.approvePreference(id: manual.id, scope: .travel)
        XCTAssertNil(vm.lastForgottenSourceEntryId)
        _ = vm.scanAllNotesForCandidates()
        XCTAssertNil(vm.lastForgottenSourceEntryId)
    }

    // Spec A4: Rollback switch ("回退：禁用偏好注入") forces empty appliedPreferences while preserving
    // stored preferences and original notes across cold restart.
    @MainActor
    func testRollbackSwitchDisablesPreferenceInjectionWhilePreservingPreferencesAndNotes() async throws {
        let clock = MutableMemoryClock(date: baseDate, timeZone: shanghaiTZ)
        let storeURL = tempDir.appendingPathComponent("rollback-switch.sqlite")
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let channel = RecordingPreferenceSuggestionChannel()
        let vm = PreferenceMemoryViewModel(store: store, channel: channel, clock: clock)

        let note = try store.saveCapture(rawText: "坐飞机喜欢窗边", requestId: "cap-rb")
        let found = vm.scanNoteForCandidates(entryId: note.entry.id)
        _ = try XCTUnwrap(vm.approvePreference(id: try XCTUnwrap(found.first?.id), scope: .travel))

        // Enabled by default: travel carries "喜欢窗边"
        XCTAssertTrue(vm.isPreferenceInjectionEnabled)
        let enabledRun = await vm.runScopedSuggestion(scope: .travel)
        XCTAssertEqual(enabledRun?.appliedPreferences.map(\.valueText), ["喜欢窗边"])

        // Disable injection (rollback switch): forces empty appliedPreferences while keeping preferences & notes
        vm.setPreferenceInjectionEnabled(false)
        XCTAssertFalse(vm.isPreferenceInjectionEnabled)
        XCTAssertEqual(vm.latestRequestPreview?.appliedPreferences.count, 0)
        let disabledRun = await vm.runScopedSuggestion(scope: .travel)
        XCTAssertTrue(disabledRun?.appliedPreferences.isEmpty == true)
        XCTAssertEqual(vm.approvedPreferences.count, 1)
        XCTAssertEqual(try store.fetchEntry(id: note.entry.id)?.rawText, "坐飞机喜欢窗边")

        // Persists disabled state across cold restart
        let restartedStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let restartedVM = PreferenceMemoryViewModel(store: restartedStore, channel: channel, clock: clock)
        XCTAssertTrue(restartedVM.reload())
        XCTAssertFalse(restartedVM.isPreferenceInjectionEnabled)
        let restartedDisabledRun = await restartedVM.runScopedSuggestion(scope: .travel)
        XCTAssertTrue(restartedDisabledRun?.appliedPreferences.isEmpty == true)

        // Re-enabling restores scoped injection
        restartedVM.setPreferenceInjectionEnabled(true)
        let restoredRun = await restartedVM.runScopedSuggestion(scope: .travel)
        XCTAssertEqual(restoredRun?.appliedPreferences.map(\.valueText), ["喜欢窗边"])
    }

    // Spec C3/C4 & Store Hygiene: no-op edit guard, approve requires .pending, already-expired approve
    // not indexed, and clause-first scope inference.
    @MainActor
    func testStoreGuards_NoOpEditDoubleApproveAlreadyExpiredAndClauseFirstScopeInference() async throws {
        let clock = MutableMemoryClock(date: baseDate, timeZone: shanghaiTZ)
        let store = try makeStore(fileName: "store-hygiene.sqlite", clock: clock)
        let channel = RecordingPreferenceSuggestionChannel()
        let vm = PreferenceMemoryViewModel(store: store, channel: channel, clock: clock)

        // Clause-first scope inference: multi-clause note infers travel for clause 1 and dining for clause 2
        let multiDetected = PreferenceContextAssembler.detectCandidates(in: "这次坐飞机喜欢窗边，平时不吃香菜")
        XCTAssertEqual(multiDetected.count, 2)
        XCTAssertEqual(multiDetected[0].valueText, "喜欢窗边")
        XCTAssertEqual(multiDetected[0].suggestedScope, .travel)
        XCTAssertEqual(multiDetected[1].valueText, "不吃香菜")
        XCTAssertEqual(multiDetected[1].suggestedScope, .dining)

        // Approve requires .pending
        let cand = try XCTUnwrap(vm.proposeManualCandidate(valueText: "喜欢窗边", scope: .travel, requestId: "hyg-1"))
        let approved = try XCTUnwrap(vm.approvePreference(id: cand.id, scope: .travel))
        XCTAssertThrowsError(
            try store.approvePreference(
                id: approved.id,
                expectedRevision: approved.revision,
                scope: .travel,
                valueText: "喜欢窗边",
                expiresOnDay: nil
            )
        ) { error in
            guard case TimelineStoreError.invalidPreference = error else {
                return XCTFail("Expected invalidPreference when approving already-approved preference, got \(error)")
            }
        }

        // No-op edit returns unchanged preference without bogus revision or cache wipe
        _ = await vm.runScopedSuggestion(scope: .travel, stageLabel: "编辑前")
        let epochBefore = try store.fetchPreferenceMemoryEpoch()
        let unchanged = try XCTUnwrap(vm.updatePreference(
            id: approved.id,
            valueText: "喜欢窗边",
            scope: .travel,
            expiresOnDay: nil
        ))
        XCTAssertEqual(unchanged.revision, approved.revision)
        XCTAssertEqual(unchanged.revisions.count, approved.revisions.count)
        XCTAssertEqual(try store.fetchPreferenceMemoryEpoch(), epochBefore)
        XCTAssertEqual(try store.fetchSuggestionRuns(limit: 10).count, 1)

        // Approving with an already-expired date must NOT insert into preference_scope_index
        let expiredDay = EventCalendarDay(year: 2026, month: 12, day: 20)
        let expCand = try XCTUnwrap(vm.proposeManualCandidate(
            valueText: "过去临时偏好",
            scope: .work,
            expiresOnDay: expiredDay,
            requestId: "hyg-exp"
        ))
        _ = try XCTUnwrap(vm.approvePreference(id: expCand.id, scope: .work, valueText: "过去临时偏好", expiresOnDay: expiredDay))
        XCTAssertTrue(try store.fetchActivePreferences(scope: .work, on: EventCalendarDay(year: 2026, month: 12, day: 19)).isEmpty)
    }

    // Channel error handling through runScopedSuggestion: .timedOut & .malformedOutput
    @MainActor
    func testChannelErrors_TimedOutAndMalformedOutputThroughRunScopedSuggestion() async throws {
        struct SlowTimeoutChannel: PreferenceSuggestionChannel {
            let channelVersion = "test-timeout-v1"
            let isAvailable = true
            func suggest(_ request: PreferenceScopedSuggestionRequest) async throws -> PreferenceScopedSuggestionResponse {
                try await Task.sleep(for: .seconds(5))
                throw PreferenceSuggestionChannelError.timedOut
            }
        }
        struct MalformedChannel: PreferenceSuggestionChannel {
            let channelVersion = "test-malformed-v1"
            let isAvailable = true
            func suggest(_ request: PreferenceScopedSuggestionRequest) async throws -> PreferenceScopedSuggestionResponse {
                throw PreferenceSuggestionChannelError.malformedOutput("invalid_json")
            }
        }

        let clock = MutableMemoryClock(date: baseDate, timeZone: shanghaiTZ)
        let store = try makeStore(fileName: "channel-errors.sqlite", clock: clock)

        let timeoutVM = PreferenceMemoryViewModel(
            store: store,
            channel: SlowTimeoutChannel(),
            clock: clock,
            timeoutDuration: .milliseconds(80)
        )
        let timedOutRun = await timeoutVM.runScopedSuggestion(scope: .travel)
        XCTAssertNil(timedOutRun)
        XCTAssertFalse(timeoutVM.isProcessingSuggestion)
        XCTAssertTrue(timeoutVM.errorMessage?.contains("超时") == true)
        XCTAssertNotNil(timeoutVM.latestRequestPreview)
        XCTAssertTrue(try store.fetchSuggestionRuns(limit: 10).isEmpty)

        let malformedVM = PreferenceMemoryViewModel(
            store: store,
            channel: MalformedChannel(),
            clock: clock
        )
        let malformedRun = await malformedVM.runScopedSuggestion(scope: .travel)
        XCTAssertNil(malformedRun)
        XCTAssertFalse(malformedVM.isProcessingSuggestion)
        XCTAssertTrue(malformedVM.errorMessage?.contains("格式无效") == true)
        XCTAssertTrue(try store.fetchSuggestionRuns(limit: 10).isEmpty)
    }
}
