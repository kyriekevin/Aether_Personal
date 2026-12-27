import XCTest
import CryptoKit
import SQLite3
import PersonalCore

private struct PrivacyFixedClock: TimelineClock {
    let date: Date
    let timeZone: TimeZone

    func now() -> Date { date }
    func currentTimeZone() -> TimeZone { timeZone }
}

/// Suspensible test channel used to verify AC2 stale-response protection:
/// a parse request starts BEFORE confirmed wipe, and its response arrives AFTER wipe.
private final class GatedDelayedNoteParseChannel: NoteParseChannel, @unchecked Sendable {
    let channelVersion: String = "gated-delayed-v1"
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

    func releaseResponse() {
        let cont: CheckedContinuation<Void, Never>? = lock.withLock {
            didRelease = true
            let c = releaseContinuation
            releaseContinuation = nil
            return c
        }
        cont?.resume()
    }

    func parse(_ request: NoteParseRequest) async throws -> NoteParseChannelResponse {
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

        let span = NoteParseEvidenceSpan.make(in: request.rawText, matching: "286")
            ?? NoteParseEvidenceSpan(utf16Location: 0, utf16Length: min(2, request.rawText.utf16.count), quotedText: String(request.rawText.prefix(2)))
        return NoteParseChannelResponse(
            protocolVersion: request.protocolVersion,
            channelVersion: channelVersion,
            requestId: request.requestId,
            entryId: request.entryId,
            basis: request.basis,
            candidates: [
                NoteParseChannelCandidate(
                    candidateKey: "cand-expense-286",
                    category: .expenseCandidate,
                    amountCents: 28600,
                    currencyCode: "CNY",
                    evidenceSpan: span
                )
            ]
        )
    }
}

final class PrivacyControlTests: XCTestCase {
    private var tempDir: URL!
    private var fixedDate: Date!
    private var shanghaiTZ: TimeZone!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("personal-pa21-tests-\(UUID().uuidString)", isDirectory: true)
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

    private func makeClock() -> PrivacyFixedClock {
        PrivacyFixedClock(date: fixedDate, timeZone: shanghaiTZ)
    }

    private func makeStore(
        fileName: String = "personal.sqlite",
        faultInjector: WriteFaultInjector = WriteFaultInjector()
    ) throws -> SQLiteTimelineStore {
        try SQLiteTimelineStore(
            storageURL: tempDir.appendingPathComponent(fileName),
            clock: makeClock(),
            faultInjector: faultInjector
        )
    }

    private func makeShareQueue(name: String = "ShareHandoff") -> ShareHandoffQueue {
        ShareHandoffQueue(baseDirectory: tempDir.appendingPathComponent(name, isDirectory: true))
    }

    private func makeExternalPackageData(
        title: String = "外来只读账单-EXTERNAL-TITLE-9981",
        secretBody: String = "外来绝密正文-EXTERNAL-SECRET-BODY-9981"
    ) throws -> Data {
        let sourceInstance = "spaces-mcp/0.8.0/pa21-synth"
        let spaceId = "finance"
        let spaceName = "合成消费只读空间"
        let observedAt = "2026-12-26T04:34:00Z"
        let values: [String: PackageValue] = [
            "amount": .int(286),
            "currency": .string("CNY"),
            "category": .string("餐饮"),
            "date": .string("2026-12-26"),
            "evidence_ref": .string("kapi:2026-12-26#ext-001"),
            "note": .string(secretBody),
            "api_token_secret": .string("SHOULD_NEVER_EXPORT_CREDENTIAL")
        ]
        let fields = values.keys.sorted()
        let entryId = "ext-expense-001"
        let entryFP = spaceSHA256Hex("expense|\(entryId)|\(title)|\(PackageValue.object(values).canonicalJSONString())")
        let fpEntry: PackageValue = .object([
            "category_key": .string("expense"),
            "created": .string(observedAt),
            "fingerprint": .string(entryFP),
            "id": .string(entryId),
            "phase": .string("done"),
            "space_id": .string(spaceId),
            "status": .string("已核"),
            "title": .string(title),
            "updated": .string(observedAt),
            "values": .object(values)
        ])
        let fpPayload = PackageValue.object([
            "entry_count": .int(1),
            "entries": .array([fpEntry]),
            "observed_at": .string(observedAt),
            "source_instance": .string(sourceInstance),
            "space_id": .string(spaceId)
        ])
        let contentFP = spaceSHA256Hex(fpPayload.canonicalJSONString())
        let root = PackageValue.object([
            "package_version": .int(1),
            "kind": .string(SpacePackage.expectedKind),
            "source_instance": .string(sourceInstance),
            "space": .object([
                "id": .string(spaceId),
                "name": .string(spaceName)
            ]),
            "observed_at": .string(observedAt),
            "scope": .object([
                "complete": .bool(true),
                "categories": .array([
                    .object([
                        "space_id": .string(spaceId),
                        "category_key": .string("expense"),
                        "category_name": .string("消费明细"),
                        "kind": .string("business"),
                        "fields": .array(fields.map { .string($0) })
                    ])
                ])
            ]),
            "entry_count": .int(1),
            "content_fingerprint": .string(contentFP),
            "entries": .array([
                .object([
                    "id": .string(entryId),
                    "space_id": .string(spaceId),
                    "category_key": .string("expense"),
                    "title": .string(title),
                    "status": .string("已核"),
                    "phase": .string("done"),
                    "values": .object(values),
                    "created": .string(observedAt),
                    "updated": .string(observedAt),
                    "fingerprint": .string(entryFP),
                    "observed_at": .string(observedAt)
                ])
            ])
        ])
        return Data(root.canonicalJSONString().utf8)
    }

    private func sha256Hex(of url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func seedComprehensiveOwnAndExternalData(
        store: SQLiteTimelineStore,
        shareQueue: ShareHandoffQueue,
        externalFixtureURL: URL
    ) throws -> (ownEntry1Id: UUID, expenseResultId: UUID, protectedImageURL: URL, externalSourceId: String) {
        // 1. Own note #1 with confirmed expense, coffee, promise + promoted matter
        let own1 = try store.saveCapture(
            rawText: "午饭我付了 286，另喝一杯冰美式，今晚把照片发给朋友",
            requestId: "pa21-own-1"
        )
        let added1 = try store.addLocalResults(
            entryId: own1.entry.id,
            drafts: [
                LocalResultDraft(kind: .expenseCandidate(amountCents: 28600)),
                LocalResultDraft(kind: .coffee(cups: 1)),
                LocalResultDraft(kind: .promise(text: "今晚把照片发给朋友"))
            ],
            requestId: "pa21-own-1-res"
        )
        let confirmed1 = try store.confirmLocalResults(
            entryId: own1.entry.id,
            items: added1.results.map { LocalResultGuard(id: $0.id, expectedRevision: $0.revision) },
            requestId: "pa21-own-1-confirm"
        )
        let expenseResult = try XCTUnwrap(confirmed1.confirmedResults.first { $0.category == .expenseCandidate })
        let promiseResult = try XCTUnwrap(confirmed1.confirmedResults.first { $0.category == .promise })
        _ = try store.promotePromise(localResultId: promiseResult.id, nextStep: "挑选合影发微信")

        // 2. Own note #2 with confirmed expense
        let own2 = try store.saveCapture(
            rawText: "地铁断网补记：买了一本设计书 79 元",
            requestId: "pa21-own-2"
        )
        let added2 = try store.addLocalResults(
            entryId: own2.entry.id,
            drafts: [LocalResultDraft(kind: .expenseCandidate(amountCents: 7900))],
            requestId: "pa21-own-2-res"
        )
        _ = try store.confirmLocalResults(
            entryId: own2.entry.id,
            items: added2.results.map { LocalResultGuard(id: $0.id, expectedRevision: $0.revision) },
            requestId: "pa21-own-2-confirm"
        )

        // 3. Quick coffee log
        _ = try store.recordQuickCoffee(requestId: "pa21-coffee-1", caffeineMg: 120)

        // 4. Saved link + Place
        let handoffImported = SharedLinkHandoff(
            requestId: "21000000-0000-4000-8000-000000000001",
            url: "https://example.local/coffee-guide",
            excerpt: "上海老洋房手冲咖啡摘录",
            source: "咖啡指南",
            mode: .new,
            createdAt: fixedDate
        )
        let linkOutcome = try store.importSharedLink(handoffImported)
        _ = try store.createPlace(
            name: "蓝瓶咖啡",
            city: "上海",
            source: PlaceSourceSnapshot(
                savedLinkId: linkOutcome.link.id,
                title: "咖啡指南",
                url: "https://example.local/coffee-guide",
                excerpt: "上海老洋房手冲咖啡摘录"
            )
        )

        // 5. Protected screenshot attachment + extraction
        let fakePNG = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x01, 0x02, 0x03, 0x04])
        let screenshotCommit = try store.saveScreenshotExtraction(
            ScreenshotExtractionDraft(
                contentSha256: VisionReceiptRecognizer.sha256Hex(of: fakePNG),
                imageData: fakePNG,
                amountCents: 12800,
                selectedLabel: "实付",
                observations: [],
                candidates: [],
                ignoredInstructions: []
            )
        )
        let protectedImageURL = store.protectedScreenshotURL(relativePath: screenshotCommit.extraction.protectedImagePath)

        // 6. Photo review: 1 automatic cache (must NOT export) + 1 user_replaced override (MUST export) + 1 hidden day
        try store.savePhotoRecommendation(
            PhotoRecommendation(
                day: EventCalendarDay(year: 2026, month: 12, day: 25),
                photoLocalIdentifier: "AUTO-CACHE-PHOTO-SECRET-ID",
                reason: .singlePhoto,
                source: .automatic
            )
        )
        try store.savePhotoRecommendation(
            PhotoRecommendation(
                day: EventCalendarDay(year: 2026, month: 12, day: 26),
                photoLocalIdentifier: "USER-REPLACED-PHOTO-ID",
                reason: .userReplaced,
                source: .userReplaced
            )
        )
        try store.hidePhotoDay(EventCalendarDay(year: 2026, month: 12, day: 24))

        // 7. Pending ShareHandoffQueue file & known-link index
        let pendingHandoff = SharedLinkHandoff(
            requestId: "21000000-0000-4000-8000-000000000002",
            url: "https://example.local/pending-share",
            excerpt: "待处理分享任务",
            source: "Safari",
            mode: .new,
            createdAt: fixedDate
        )
        _ = try shareQueue.enqueue(pendingHandoff, savedAt: fixedDate)
        try shareQueue.writeIndex([ShareKnownLink(id: linkOutcome.link.id.uuidString, url: linkOutcome.link.url)])

        // 8. External Persona space package file + import + link spend candidate metadata
        let pkgData = try makeExternalPackageData()
        try pkgData.write(to: externalFixtureURL, options: [.atomic])
        let pkg = try SpacePackageValidator.parse(pkgData)
        _ = try store.applyPackage(pkg)
        _ = try store.linkExpenseCandidate(
            localResultId: expenseResult.id,
            sourceId: pkg.sourceId,
            sourceEntryId: "ext-expense-001"
        )

        return (own1.entry.id, expenseResult.id, protectedImageURL, pkg.sourceId)
    }

    // MARK: - Slice 0 & AC1: Personal export includes ONLY own data, NEVER external body/values/caches/credentials

    func testSlice0_AC1_PersonalExportExcludesExternalImportedBodyAndValues() throws {
        let store = try makeStore()
        let shareQueue = makeShareQueue()
        let externalFileURL = tempDir.appendingPathComponent("external-source-fixture.json")

        let seeded = try seedComprehensiveOwnAndExternalData(
            store: store,
            shareQueue: shareQueue,
            externalFixtureURL: externalFileURL
        )

        // Export personal archive to an independent file on disk
        let exportURL = tempDir.appendingPathComponent("personal-export-v1.json")
        let receipt = try store.exportPersonalArchive(to: exportURL)

        let rawExportText = try String(contentsOf: exportURL, encoding: .utf8)
        // Strict negative assertions: ZERO external content, ZERO automatic cache, ZERO credentials
        XCTAssertFalse(
            rawExportText.contains("外来只读账单-EXTERNAL-TITLE-9981"),
            "External imported record title must NEVER leak into personal archive export"
        )
        XCTAssertFalse(
            rawExportText.contains("外来绝密正文-EXTERNAL-SECRET-BODY-9981"),
            "External imported record body/values must NEVER leak into personal archive export"
        )
        XCTAssertFalse(
            rawExportText.contains("SHOULD_NEVER_EXPORT_CREDENTIAL"),
            "External values/credentials must NEVER leak into personal archive export"
        )
        XCTAssertFalse(
            rawExportText.contains("AUTO-CACHE-PHOTO-SECRET-ID"),
            "Automatic derived photo recommendation cache must NOT leak into personal export"
        )

        // Independent JSON decode verifies complete versioned own personal data
        let decoded = try JSONDecoder().decode(PersonalArchiveExport.self, from: Data(rawExportText.utf8))
        XCTAssertEqual(decoded.schemaVersion, 1)
        XCTAssertEqual(decoded.completeness, "complete")
        XCTAssertEqual(receipt.excludedImportedSourceCount, 1)
        // 2 direct notes + 1 screenshot extraction note = 3 own entries
        XCTAssertEqual(receipt.ownEntryCount, 3)
        XCTAssertEqual(decoded.entries.count, 3)
        XCTAssertTrue(decoded.entries.contains { $0.rawText == "午饭我付了 286，另喝一杯冰美式，今晚把照片发给朋友" })
        XCTAssertTrue(decoded.entries.contains { $0.rawText == "地铁断网补记：买了一本设计书 79 元" })
        XCTAssertEqual(decoded.localResults.count, 5) // 3 + 1 + 1 screenshot expense
        XCTAssertEqual(Set(decoded.localResults.compactMap(\.valueCents)), Set([28600, 7900, 12800]))
        XCTAssertEqual(decoded.quickCoffeeLogs.count, 1)
        XCTAssertEqual(decoded.matters.count, 1)
        XCTAssertEqual(decoded.matters.first?.history.count, 1)
        // Spend link metadata ONLY (sourceId + sourceEntryId reference, zero remote body)
        XCTAssertEqual(decoded.spendLinks.count, 1)
        XCTAssertEqual(decoded.spendLinks.first?.localResultId, seeded.expenseResultId.uuidString)
        XCTAssertEqual(decoded.spendLinks.first?.sourceEntryId, "ext-expense-001")
        XCTAssertEqual(decoded.savedLinks.count, 1)
        XCTAssertEqual(decoded.places.count, 1)
        XCTAssertEqual(decoded.screenshotExtractions.count, 1)
        XCTAssertEqual(decoded.photoReviewOverrides.hiddenDays, ["2026-12-24"])
        XCTAssertEqual(decoded.photoReviewOverrides.userReplacedRecommendations.map(\.photoLocalIdentifier), ["USER-REPLACED-PHOTO-ID"])
        XCTAssertEqual(decoded.registeredModules.count, PrivacyDataRegistry.allModules.count)
    }

    // MARK: - AC2: Cancel leaves counts untouched; confirm clears all + cold restart = 0 + stale response rejected + external fixture unchanged

    @MainActor
    func testAC2_CancelUnchangedConfirmClearsColdRestartStaleResponseBlockedAndExternalFixtureUnchanged() async throws {
        let storeFileName = "ac2-privacy.sqlite"
        let store = try makeStore(fileName: storeFileName)
        let shareQueue = makeShareQueue(name: "ac2-share-queue")
        let externalFileURL = tempDir.appendingPathComponent("ac2-external-fixture.json")

        let seeded = try seedComprehensiveOwnAndExternalData(
            store: store,
            shareQueue: shareQueue,
            externalFixtureURL: externalFileURL
        )
        let externalHashBefore = try sha256Hex(of: externalFileURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: seeded.protectedImageURL.path))
        XCTAssertEqual(try shareQueue.pendingFiles().count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: shareQueue.indexURL.path))

        let timelineVM = TimelineViewModel(store: store, clock: makeClock())
        XCTAssertTrue(timelineVM.loadEntries())
        let delayedChannel = GatedDelayedNoteParseChannel()
        let parseVM = NoteParseViewModel(
            timelineViewModel: timelineVM,
            parseStore: store,
            channel: delayedChannel,
            clock: makeClock(),
            timeoutDuration: .seconds(15)
        )

        let privacyVM = PrivacyViewModel(
            store: store,
            shareQueue: shareQueue,
            clock: makeClock(),
            onDidConfirmDeletion: { _ in
                parseVM.clearAllInMemoryState()
                _ = timelineVM.loadEntries()
            }
        )
        XCTAssertTrue(privacyVM.loadInventory())
        let beforeInventory = try XCTUnwrap(privacyVM.inventory)
        XCTAssertGreaterThan(beforeInventory.ownPersonalTotalCount, 0)
        XCTAssertGreaterThan(beforeInventory.importedSourceTotalCount, 0)
        XCTAssertGreaterThan(beforeInventory.derivedCacheAndPendingTotalCount, 0)
        XCTAssertEqual(beforeInventory.wipeEpoch, 0)

        // 1. Preview deletion then CANCEL -> ZERO changes!
        let cancelPreview = try XCTUnwrap(privacyVM.beginDeletionPreview(scope: .allLocalData))
        XCTAssertTrue(cancelPreview.hasAnyAffectedData)
        XCTAssertEqual(
            cancelPreview.externalBoundaryDisclosure,
            "本机清除只删除本设备上的副本、附件、索引、缓存和待处理任务；不会删除原 Persona 空间、已导出的离线文件或未联网设备上的副本"
        )
        privacyVM.cancelDeletionPreview()
        XCTAssertNil(privacyVM.activeDeletionPreview)
        XCTAssertTrue(privacyVM.loadInventory())
        XCTAssertEqual(privacyVM.inventory, beforeInventory, "Canceling deletion preview must leave ALL counts & wipe epoch untouched")
        XCTAssertTrue(FileManager.default.fileExists(atPath: seeded.protectedImageURL.path))
        XCTAssertEqual(try shareQueue.pendingFiles().count, 1)

        // 2. Start an async parse request BEFORE confirmed wipe (in-flight at epoch 0)
        let inFlightTask = try XCTUnwrap(parseVM.startParseAfterConsent(entryId: seeded.ownEntry1Id))
        await delayedChannel.waitUntilStarted()

        // 3. Confirm ALL local data deletion while parse is in-flight
        _ = try XCTUnwrap(privacyVM.beginDeletionPreview(scope: .allLocalData))
        let receipt = try XCTUnwrap(privacyVM.confirmActiveDeletion())
        XCTAssertEqual(receipt.previousWipeEpoch, 0)
        XCTAssertEqual(receipt.newWipeEpoch, 1)
        XCTAssertGreaterThan(receipt.totalClearedCount, 0)

        // Release the delayed pre-wipe response AFTER wipe -> must NEVER resurrect data!
        delayedChannel.releaseResponse()
        await inFlightTask.value

        // Direct store-level stale response attempt with pre-wipe epoch=0 must also throw!
        let staleReceipt = NoteParseReceipt(
            requestId: "stale-post-wipe-req",
            entryId: seeded.ownEntry1Id,
            basis: NoteParseBasis(entryVersion: 1, localResultSnapshot: [], privacyWipeEpoch: 0),
            channelVersion: "delayed-v1",
            status: .readyForReview,
            candidateCount: 1,
            excludedCount: 0,
            sanitizedSummary: "stale",
            createdAt: fixedDate,
            updatedAt: fixedDate
        )
        XCTAssertThrowsError(
            try store.saveParseOutcome(receipt: staleReceipt, candidates: [], expectedBasis: staleReceipt.basis)
        ) { error in
            XCTAssertEqual(error as? TimelineStoreError, .stalePrivacyWipeEpoch)
        }

        // Verify attachments & ShareHandoffQueue files are gone
        XCTAssertFalse(FileManager.default.fileExists(atPath: seeded.protectedImageURL.path))
        XCTAssertEqual(try shareQueue.pendingFiles().count, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: shareQueue.indexURL.path))

        // 4. Cold restart: open fresh SQLiteTimelineStore on same file -> ZERO across every store & search!
        let reopened = try makeStore(fileName: storeFileName)
        XCTAssertEqual(try reopened.fetchPrivacyWipeEpoch(), 1)
        XCTAssertEqual(try reopened.fetchEntries().count, 0)
        XCTAssertEqual(try reopened.fetchAllLocalResults().count, 0)
        XCTAssertEqual(try reopened.fetchAllReceipts().count, 0)
        XCTAssertEqual(try reopened.fetchQuickCoffeeLogs().count, 0)
        XCTAssertEqual(try reopened.fetchMatters().count, 0)
        XCTAssertEqual(try reopened.fetchSpendCandidateLinks().count, 0)
        XCTAssertEqual(try reopened.fetchSavedLinks().count, 0)
        XCTAssertEqual(try reopened.fetchAllScreenshotExtractions().count, 0)
        XCTAssertEqual(try reopened.fetchPlaces().count, 0)
        XCTAssertEqual(try reopened.fetchPhotoRecommendations().count, 0)
        XCTAssertEqual(try reopened.fetchHiddenPhotoDays().count, 0)
        XCTAssertEqual(try reopened.fetchSources().count, 0)
        XCTAssertEqual(try reopened.searchSourceEntries(query: "外来").count, 0)
        XCTAssertEqual(try reopened.searchSourceEntries(query: "286").count, 0)
        XCTAssertEqual(try reopened.fetchParseReceipts(entryId: seeded.ownEntry1Id).count, 0)

        let postRestartInventory = try reopened.fetchPrivacyInventory(shareQueue: shareQueue)
        XCTAssertEqual(postRestartInventory.ownPersonalTotalCount, 0)
        XCTAssertEqual(postRestartInventory.importedSourceTotalCount, 0)
        XCTAssertEqual(postRestartInventory.derivedCacheAndPendingTotalCount, 0)

        // 5. External source package fixture file SHA-256 is 100% unchanged!
        let externalHashAfter = try sha256Hex(of: externalFileURL)
        XCTAssertEqual(externalHashAfter, externalHashBefore, "Local deletion must NEVER modify the external source fixture")
    }

    // MARK: - AC3: Export failure preserves original data; unregistered table blocks claiming complete export

    @MainActor
    func testAC3_ExportFailurePreservesOriginalDataAndUnregisteredTableBlocksCompleteExport() throws {
        let faultInjector = WriteFaultInjector(remainingFailures: 0)
        let store = try makeStore(fileName: "ac3-privacy.sqlite", faultInjector: faultInjector)
        let shareQueue = makeShareQueue(name: "ac3-share-queue")
        let externalFileURL = tempDir.appendingPathComponent("ac3-external.json")
        _ = try seedComprehensiveOwnAndExternalData(
            store: store,
            shareQueue: shareQueue,
            externalFixtureURL: externalFileURL
        )

        let inventoryBefore = try store.fetchPrivacyInventory(shareQueue: shareQueue)
        let entriesBefore = try store.fetchEntries()
        let resultsBefore = try store.fetchAllLocalResults()

        // 1. Export failure via injected write fault -> error thrown, ZERO data loss!
        let failingStore = try SQLiteTimelineStore(
            storageURL: tempDir.appendingPathComponent("ac3-privacy.sqlite"),
            clock: makeClock(),
            faultInjector: WriteFaultInjector(remainingFailures: 1)
        )
        let badURL = tempDir.appendingPathComponent("should-not-exist.json")
        XCTAssertThrowsError(try failingStore.exportPersonalArchive(to: badURL)) { error in
            guard case TimelineStoreError.privacyExportFailed = error else {
                return XCTFail("Expected privacyExportFailed, got \(error)")
            }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: badURL.path))
        XCTAssertEqual(try store.fetchEntries(), entriesBefore)
        XCTAssertEqual(try store.fetchAllLocalResults(), resultsBefore)
        XCTAssertEqual(try store.fetchPrivacyInventory(shareQueue: shareQueue), inventoryBefore)

        // 2. Export failure via unwritable destination directory (pointing at a regular file as directory)
        let blockerFile = tempDir.appendingPathComponent("not-a-directory")
        try Data("x".utf8).write(to: blockerFile)
        let impossiblePath = blockerFile.appendingPathComponent("export.json")
        let privacyVM = PrivacyViewModel(store: store, shareQueue: shareQueue, clock: makeClock())
        XCTAssertNil(privacyVM.exportDirectly(to: impossiblePath))
        XCTAssertNotNil(privacyVM.exportErrorMessage)
        XCTAssertEqual(try store.fetchEntries(), entriesBefore)
        XCTAssertEqual(try store.fetchPrivacyInventory(shareQueue: shareQueue), inventoryBefore)

        // 3. Unregistered SQLite table MUST block claiming complete export (AC3 completeness gate)
        var rawDB: OpaquePointer?
        let dbPath = tempDir.appendingPathComponent("ac3-privacy.sqlite").path
        XCTAssertEqual(sqlite3_open(dbPath, &rawDB), SQLITE_OK)
        defer { if let rawDB { sqlite3_close(rawDB) } }
        var errMsg: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(
            rawDB,
            "CREATE TABLE future_unregistered_module (id TEXT PRIMARY KEY NOT NULL, payload TEXT NOT NULL);",
            nil,
            nil,
            &errMsg
        )
        if let errMsg { sqlite3_free(errMsg) }
        XCTAssertEqual(rc, SQLITE_OK)

        XCTAssertThrowsError(try store.buildPersonalArchiveExport()) { error in
            XCTAssertEqual(error as? TimelineStoreError, .unregisteredPrivacyData(["future_unregistered_module"]))
        }

        let blockedExportURL = tempDir.appendingPathComponent("blocked-export.json")
        XCTAssertNil(privacyVM.exportDirectly(to: blockedExportURL))
        XCTAssertEqual(
            privacyVM.exportErrorMessage,
            "发现未登记的数据类型（future_unregistered_module），禁止宣称完整导出"
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: blockedExportURL.path))
        // Original data still untouched after blocked export
        XCTAssertEqual(try store.fetchEntries(), entriesBefore)
    }

    // MARK: - Free-Exploration Counterexample: Selective Scope Deletion Preserves Out-of-Scope Data Across Restart

    func testFreeExploration_SelectiveScopeDeletionPreservesOutOfScopeDataAcrossRestart() throws {
        // Part A: Clear importedSourcesAndCaches -> own notes, results, protected screenshot files,
        // saved links, places, matters, coffee & pending handoffs remain intact; spend link detached;
        // imported spaces, search index, parse cache & photo cache cleared.
        let fileA = "selective-imported.sqlite"
        let storeA = try makeStore(fileName: fileA)
        let queueA = makeShareQueue(name: "queue-a")
        let extURLA = tempDir.appendingPathComponent("ext-a.json")
        let seededA = try seedComprehensiveOwnAndExternalData(store: storeA, shareQueue: queueA, externalFixtureURL: extURLA)

        // Also seed a parse receipt on ownEntry1 to verify parse cache is wiped while entry survives
        let parseReceipt = NoteParseReceipt(
            requestId: "selective-parse-1",
            entryId: seededA.ownEntry1Id,
            basis: NoteParseBasis(entryVersion: 1, localResultSnapshot: [], privacyWipeEpoch: 0),
            channelVersion: "local-v1",
            status: .noActionableCandidates,
            candidateCount: 0,
            excludedCount: 0,
            sanitizedSummary: "ok",
            createdAt: fixedDate,
            updatedAt: fixedDate
        )
        _ = try storeA.saveParseOutcome(receipt: parseReceipt, candidates: [], expectedBasis: nil)

        let wipeA = try storeA.confirmDeletion(scope: .importedSourcesAndCaches, shareQueue: queueA)
        XCTAssertEqual(wipeA.newWipeEpoch, 1)

        // Reopen cold
        let reopenedA = try makeStore(fileName: fileA)
        XCTAssertEqual(try reopenedA.fetchSources().count, 0)
        XCTAssertEqual(try reopenedA.searchSourceEntries(query: "外来").count, 0)
        XCTAssertEqual(try reopenedA.fetchParseReceipts(entryId: seededA.ownEntry1Id).count, 0)
        XCTAssertEqual(try reopenedA.fetchPhotoRecommendations().count, 0)
        // Spend link detached (not deleted!)
        let linksA = try reopenedA.fetchSpendCandidateLinks()
        XCTAssertEqual(linksA.count, 1)
        XCTAssertEqual(linksA.first?.state, .detached)
        XCTAssertNil(linksA.first?.sourceId)
        // Own data & attachments completely preserved!
        XCTAssertEqual(try reopenedA.fetchEntries().count, 3)
        XCTAssertEqual(try reopenedA.fetchAllLocalResults().count, 5)
        XCTAssertEqual(try reopenedA.fetchMatters().count, 1)
        XCTAssertEqual(try reopenedA.fetchQuickCoffeeLogs().count, 1)
        XCTAssertEqual(try reopenedA.fetchSavedLinks().count, 1)
        XCTAssertEqual(try reopenedA.fetchPlaces().count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: seededA.protectedImageURL.path))
        XCTAssertEqual(try queueA.pendingFiles().count, 1)

        // Stale pre-wipe parse outcome for the STILL-EXISTING ownEntry1 (at old epoch=0) MUST be rejected
        // because wipe_epoch advanced to 1!
        let staleAfterCacheWipe = NoteParseReceipt(
            requestId: "stale-after-cache-wipe",
            entryId: seededA.ownEntry1Id,
            basis: NoteParseBasis(entryVersion: 1, localResultSnapshot: [], privacyWipeEpoch: 0),
            channelVersion: "local-v1",
            status: .readyForReview,
            candidateCount: 0,
            excludedCount: 0,
            sanitizedSummary: "stale",
            createdAt: fixedDate,
            updatedAt: fixedDate
        )
        XCTAssertThrowsError(
            try reopenedA.saveParseOutcome(receipt: staleAfterCacheWipe, candidates: [], expectedBasis: staleAfterCacheWipe.basis)
        ) { error in
            XCTAssertEqual(error as? TimelineStoreError, .stalePrivacyWipeEpoch)
        }
        XCTAssertEqual(try reopenedA.fetchParseReceipts(entryId: seededA.ownEntry1Id).count, 0)

        // Part B: Clear ownPersonalData -> own tables, attachments & share queue cleared,
        // WHILE imported external space source & search stay intact!
        let fileB = "selective-own.sqlite"
        let storeB = try makeStore(fileName: fileB)
        let queueB = makeShareQueue(name: "queue-b")
        let extURLB = tempDir.appendingPathComponent("ext-b.json")
        let seededB = try seedComprehensiveOwnAndExternalData(store: storeB, shareQueue: queueB, externalFixtureURL: extURLB)

        _ = try storeB.confirmDeletion(scope: .ownPersonalData, shareQueue: queueB)
        let reopenedB = try makeStore(fileName: fileB)
        XCTAssertEqual(try reopenedB.fetchEntries().count, 0)
        XCTAssertEqual(try reopenedB.fetchAllLocalResults().count, 0)
        XCTAssertEqual(try reopenedB.fetchPlaces().count, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: seededB.protectedImageURL.path))
        XCTAssertEqual(try queueB.pendingFiles().count, 0)
        // Imported external space stays untouched!
        XCTAssertEqual(try reopenedB.fetchSources().count, 1)
        XCTAssertEqual(try reopenedB.searchSourceEntries(query: "外来").count, 1)
    }

    // MARK: - Legacy Archive Migration

    func testLegacyArchiveMigrationOpensCleanlyAndExportsComplete() throws {
        let legacyURL = tempDir.appendingPathComponent("legacy-pa04.sqlite")
        var rawDB: OpaquePointer?
        XCTAssertEqual(sqlite3_open(legacyURL.path, &rawDB), SQLITE_OK)
        let sql = legacyDiskSchemaSQL(
            nullableOccurredAt: true,
            includesSpaceTables: true,
            includesVersionHistory: true
        ) + """
        INSERT INTO captures (id, request_id, raw_text, occurred_at_ms, original_tz_id, original_utc_offset_s, received_at_ms)
        VALUES ('11111111-1111-4111-8111-111111111111', 'legacy-req-1', '旧档案里的一条离线笔记', 1798259640000, 'Asia/Shanghai', 28800, 1798259640000);
        INSERT INTO events (id, capture_id, summary, occurred_at_ms, original_tz_id, original_utc_offset_s, received_at_ms, seq, current_version)
        VALUES ('22222222-2222-4222-8222-222222222222', '11111111-1111-4111-8111-111111111111', '旧档案里的一条离线笔记', 1798259640000, 'Asia/Shanghai', 28800, 1798259640000, 1, 1);
        INSERT INTO event_versions (id, event_id, version_number, occurred_at_ms, original_tz_id, original_utc_offset_s, date_precision, occurred_day, created_at_ms)
        VALUES ('33333333-3333-4333-8333-333333333333', '22222222-2222-4222-8222-222222222222', 1, 1798259640000, 'Asia/Shanghai', 28800, 'instant', NULL, 1798259640000);
        INSERT INTO receipts (id, capture_id, event_id, request_id, status, saved_at_ms)
        VALUES ('44444444-4444-4444-8444-444444444444', '11111111-1111-4111-8111-111111111111', '22222222-2222-4222-8222-222222222222', 'legacy-req-1', 'saved_locally', 1798259640000);
        """
        var errMsg: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(rawDB, sql, nil, nil, &errMsg)
        if let errMsg {
            let msg = String(cString: errMsg)
            sqlite3_free(errMsg)
            XCTFail("Legacy fixture SQL failed: \(msg)")
        }
        XCTAssertEqual(rc, SQLITE_OK)
        sqlite3_close(rawDB)

        let migrated = try SQLiteTimelineStore(storageURL: legacyURL, clock: makeClock())
        XCTAssertEqual(try migrated.fetchPrivacyWipeEpoch(), 0)
        let inventory = try migrated.fetchPrivacyInventory()
        XCTAssertFalse(inventory.hasUnregisteredTables)
        let exported = try migrated.buildPersonalArchiveExport()
        XCTAssertEqual(exported.entries.count, 1)
        XCTAssertEqual(exported.entries.first?.rawText, "旧档案里的一条离线笔记")
    }
}
