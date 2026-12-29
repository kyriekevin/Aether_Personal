import XCTest
import CryptoKit
import SQLite3
import UniformTypeIdentifiers
import PersonalCore
@testable import Personal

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

/// Suspensible photo library used to verify PA-21 stale-response protection:
/// a photo recommendation starts BEFORE confirmed wipe and finishes AFTER wipe.
private final class GatedDelayedPhotoLibrary: PhotoLibraryProviding, @unchecked Sendable {
    private let assets: [PhotoAssetCandidate]
    private let lock = NSLock()
    private var startedContinuation: CheckedContinuation<Void, Never>?
    private var releaseContinuations: [CheckedContinuation<Void, Never>] = []
    private var didStart = false
    private var didRelease = false

    init(assets: [PhotoAssetCandidate]) {
        self.assets = assets
    }

    func authorizationState() -> PhotoAuthorizationState { .authorized }
    func requestAuthorization() async -> PhotoAuthorizationState { .authorized }
    func fetchPhotoCandidates() async throws -> [PhotoAssetCandidate] { assets }

    func waitUntilThumbnailStarted() async {
        await withCheckedContinuation { cont in
            let alreadyStarted = lock.withLock {
                if didStart { return true }
                startedContinuation = cont
                return false
            }
            if alreadyStarted { cont.resume() }
        }
    }

    func releaseThumbnail() {
        let conts: [CheckedContinuation<Void, Never>] = lock.withLock {
            didRelease = true
            let pending = releaseContinuations
            releaseContinuations.removeAll()
            return pending
        }
        for cont in conts {
            cont.resume()
        }
    }

    func loadThumbnailData(forLocalIdentifier localIdentifier: String, targetPixelSize: Int) async throws -> Data? {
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
                releaseContinuations.append(cont)
                return false
            }
            if alreadyReleased { cont.resume() }
        }
        return Data([0xFF, 0xD8, 0xFF, 0xD9])
    }
}

/// Suspensible screenshot OCR recognizer used to verify PA-21 stale-response protection:
/// an OCR task starts BEFORE confirmed wipe and finishes AFTER reset/wipe.
private final class GatedDelayedScreenshotRecognizer: ScreenshotRecognizer, @unchecked Sendable {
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

    func releaseRecognition() {
        let cont: CheckedContinuation<Void, Never>? = lock.withLock {
            didRelease = true
            let c = releaseContinuation
            releaseContinuation = nil
            return c
        }
        cont?.resume()
    }

    func recognize(imageData: Data) async throws -> ScreenshotRecognitionResult {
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

        let sha = VisionReceiptRecognizer.sha256Hex(of: imageData)
        let candidate = ScreenshotAmountCandidate(
            id: "cand-128",
            amountCents: 12800,
            label: "实付",
            role: .actualPaid,
            isRecommendedActual: true,
            observationId: "obs-1",
            boundingBox: NormalizedBoundingBox(x: 0.1, y: 0.1, width: 0.4, height: 0.1),
            confidence: 0.99,
            matchedText: "实付 ¥128.00"
        )
        return ScreenshotRecognitionResult(
            contentSha256: sha,
            status: .recognized,
            sharpnessScore: 100.0,
            observations: [],
            candidates: [candidate],
            recommendedCandidate: candidate,
            ignoredInstructionSnippets: [],
            uncertainReason: nil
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
        let expectedRegisteredModuleIds: Set<String> = [
            "captures",
            "events",
            "event_versions",
            "receipts",
            "local_results",
            "local_result_receipts",
            "local_result_receipt_items",
            "quick_coffee_logs",
            "matters",
            "matter_history",
            "spend_candidate_links",
            "saved_links",
            "saved_link_excerpts",
            "saved_link_requests",
            "screenshot_extractions",
            "places",
            "photo_hidden_days",
            "entry_review_metadata",
            "today_pinned_cards",
            "today_dismissed_matters",
            "today_on_this_day_settings",
            "today_on_this_day_mutes",
            "experiment_caffeine_free_days",
            "experiment_coffee_evidence_links",
            "device_repair_bindings",
            "device_lifecycle_dates",
            "spend_ask_records",
            "personal_preferences",
            "preference_revisions",
            "research_briefs",
            "research_brief_versions",
            "research_brief_version_sources",
            "research_brief_paragraphs",
            "research_brief_citations",
            "paired_exchange_devices",
            "space_sources",
            "space_entries",
            "space_search_index",
            "note_parse_requests",
            "note_parse_candidates",
            "photo_recommendations",
            "spend_ask_source_refs",
            "preference_scope_index",
            "preference_context_cache",
            "preference_suppressions",
            "paired_exchange_transfers",
            "privacy_meta",
            "screenshots_attachments",
            "share_handoff_queue"
        ]
        XCTAssertEqual(Set(decoded.registeredModules.map(\.id)), expectedRegisteredModuleIds)
        XCTAssertEqual(decoded.registeredModules.count, expectedRegisteredModuleIds.count)
        let photoModule = try XCTUnwrap(decoded.registeredModules.first { $0.id == "photo_recommendations" })
        XCTAssertEqual(
            Set(photoModule.deletionScopes),
            Set([.importedSourcesAndCaches, .ownPersonalData, .allLocalData])
        )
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

    @MainActor
    func testFreeExploration_SelectiveScopeDeletionPreservesOutOfScopeDataAcrossRestart() throws {
        // Part A: Clear importedSourcesAndCaches -> own notes, results, user_replaced photo overrides,
        // protected screenshot files, saved links, places, matters, coffee & pending handoffs remain intact;
        // spend link detached; imported spaces, search index, parse cache & automatic photo cache cleared.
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

        // Preview for importedSourcesAndCaches MUST count only automatic photo cache (1), not user_replaced (1)!
        let previewA = try storeA.previewDeletion(scope: .importedSourcesAndCaches, shareQueue: queueA)
        let photoCacheImpact = try XCTUnwrap(previewA.affectedItems.first { $0.id == "derived.photo_cache" })
        XCTAssertEqual(photoCacheImpact.count, 1, "Preview must count ONLY automatic photo cache, excluding own user_replaced overrides")

        // Verify SpacesViewModel search keeps surviving local hits after partial wipe
        let spacesVM = SpacesViewModel(store: storeA, clock: makeClock())
        XCTAssertTrue(spacesVM.loadSources())
        spacesVM.searchQuery = "午饭"
        XCTAssertTrue(spacesVM.searchHits.contains {
            if case .localEntry = $0 { return true }
            return false
        })

        let wipeA = try storeA.confirmDeletion(scope: .importedSourcesAndCaches, shareQueue: queueA)
        XCTAssertEqual(wipeA.newWipeEpoch, 1)

        XCTAssertTrue(spacesVM.loadSources())
        XCTAssertTrue(spacesVM.sources.isEmpty)
        XCTAssertEqual(spacesVM.searchHits.count, 1, "Surviving local timeline search hit must not be dropped on loadSources()")
        if case .localEntry(let entry) = spacesVM.searchHits.first {
            XCTAssertTrue(entry.rawText.contains("午饭"))
        } else {
            XCTFail("Expected surviving local timeline search hit")
        }

        // Reopen cold
        let reopenedA = try makeStore(fileName: fileA)
        XCTAssertEqual(try reopenedA.fetchSources().count, 0)
        XCTAssertEqual(try reopenedA.searchSourceEntries(query: "外来").count, 0)
        XCTAssertEqual(try reopenedA.fetchParseReceipts(entryId: seededA.ownEntry1Id).count, 0)
        // Own user_replaced photo override MUST SURVIVE while automatic photo cache is wiped!
        let survivingPhotosA = try reopenedA.fetchPhotoRecommendations()
        XCTAssertEqual(survivingPhotosA.count, 1)
        XCTAssertEqual(survivingPhotosA.first?.photoLocalIdentifier, "USER-REPLACED-PHOTO-ID")
        XCTAssertEqual(survivingPhotosA.first?.source, .userReplaced)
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
        XCTAssertEqual(try reopenedA.fetchHiddenPhotoDays().count, 1)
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

        // Part B: Clear ownPersonalData -> own tables (including user_replaced photo override),
        // attachments & share queue cleared, WHILE imported external space source, search & auto photo cache stay intact!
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
        XCTAssertEqual(try reopenedB.fetchHiddenPhotoDays().count, 0)
        let survivingPhotosB = try reopenedB.fetchPhotoRecommendations()
        XCTAssertEqual(survivingPhotosB.map(\.photoLocalIdentifier), ["AUTO-CACHE-PHOTO-SECRET-ID"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: seededB.protectedImageURL.path))
        XCTAssertEqual(try queueB.pendingFiles().count, 0)
        // Imported external space stays untouched!
        XCTAssertEqual(try reopenedB.fetchSources().count, 1)
        XCTAssertEqual(try reopenedB.searchSourceEntries(query: "外来").count, 1)
    }

    // MARK: - Pre-commit SQLite Rollback vs Post-commit Partial Deletion Reporting

    @MainActor
    func testRollbackAndPostCommitPartialDeletionFailureReporting() throws {
        // (a) Pre-commit SQLite WriteFaultInjector rollback leaves ALL rows & files untouched
        let rollbackFile = "rollback-privacy.sqlite"
        let seedStore = try makeStore(fileName: rollbackFile)
        let rollbackQueue = makeShareQueue(name: "rollback-queue")
        let extURL = tempDir.appendingPathComponent("rollback-ext.json")
        let seeded = try seedComprehensiveOwnAndExternalData(
            store: seedStore,
            shareQueue: rollbackQueue,
            externalFixtureURL: extURL
        )
        let inventoryBefore = try seedStore.fetchPrivacyInventory(shareQueue: rollbackQueue)

        let faultStore = try makeStore(
            fileName: rollbackFile,
            faultInjector: WriteFaultInjector(remainingFailures: 1)
        )
        var callbackCount = 0
        let rollbackVM = PrivacyViewModel(
            store: faultStore,
            shareQueue: rollbackQueue,
            clock: makeClock(),
            onDidConfirmDeletion: { _ in callbackCount += 1 }
        )
        XCTAssertNotNil(rollbackVM.beginDeletionPreview(scope: .allLocalData))
        XCTAssertNil(rollbackVM.confirmActiveDeletion())
        XCTAssertEqual(rollbackVM.deletionErrorMessage, "清除失败，原始数据未受影响，请重试")
        XCTAssertNotNil(rollbackVM.activeDeletionPreview, "Pre-commit rollback keeps preview available for retry")
        XCTAssertEqual(callbackCount, 0)
        XCTAssertEqual(try seedStore.fetchPrivacyWipeEpoch(), 0)
        XCTAssertEqual(try seedStore.fetchPrivacyInventory(shareQueue: rollbackQueue), inventoryBefore)
        XCTAssertTrue(FileManager.default.fileExists(atPath: seeded.protectedImageURL.path))

        // (b) Post-commit file cleanup failure reports partial completion, dismisses stale preview,
        // invokes onDidConfirmDeletion, and reloads live disk inventory!
        let partialDir = tempDir.appendingPathComponent("partial-case", isDirectory: true)
        try FileManager.default.createDirectory(at: partialDir, withIntermediateDirectories: true)
        let partialStore = try SQLiteTimelineStore(
            storageURL: partialDir.appendingPathComponent("partial.sqlite"),
            clock: makeClock()
        )
        let partialQueue = makeShareQueue(name: "partial-queue")
        let partialExt = tempDir.appendingPathComponent("partial-ext.json")
        let partialSeeded = try seedComprehensiveOwnAndExternalData(
            store: partialStore,
            shareQueue: partialQueue,
            externalFixtureURL: partialExt
        )
        let screenshotsDir = partialSeeded.protectedImageURL.deletingLastPathComponent()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: screenshotsDir.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: screenshotsDir.path)
        }

        var notifiedScopes: [PrivacyDeletionScope] = []
        let partialVM = PrivacyViewModel(
            store: partialStore,
            shareQueue: partialQueue,
            clock: makeClock(),
            onDidConfirmDeletion: { scope in notifiedScopes.append(scope) }
        )
        XCTAssertTrue(partialVM.loadInventory())
        XCTAssertNotNil(partialVM.beginDeletionPreview(scope: .allLocalData))
        XCTAssertNil(partialVM.confirmActiveDeletion())
        XCTAssertNil(partialVM.activeDeletionPreview, "Partial failure MUST dismiss stale preview")
        XCTAssertEqual(
            partialVM.deletionErrorMessage,
            "部分完成：本机数据库记录已清除，但部分缓存或附件未能删除，已回读最新状态"
        )
        XCTAssertEqual(notifiedScopes, [.allLocalData], "Partial failure MUST still notify ViewModels to reload cleared DB state")
        // Live disk state was reloaded: SQLite rows are 0 (wipe epoch advanced to 1), while leftover screenshot file is 1!
        XCTAssertEqual(try partialStore.fetchPrivacyWipeEpoch(), 1)
        XCTAssertEqual(try partialStore.fetchEntries().count, 0)
        let liveInventory = try XCTUnwrap(partialVM.inventory)
        XCTAssertEqual(liveInventory.ownCategories.first(where: { $0.id == "own.entries" })?.itemCount, 0)
        XCTAssertEqual(liveInventory.ownCategories.first(where: { $0.id == "own.screenshot_files" })?.itemCount, 1)
        XCTAssertEqual(liveInventory.importedSourceTotalCount, 0)
    }

    // MARK: - Share Index Non-Resurrection After Wipe

    @MainActor
    func testShareImporterDoesNotRecreateDeletedIndexAfterWipe() throws {
        let store = try makeStore(fileName: "share-index-wipe.sqlite")
        let queue = makeShareQueue(name: "share-index-wipe-queue")
        let extURL = tempDir.appendingPathComponent("share-index-ext.json")
        _ = try seedComprehensiveOwnAndExternalData(store: store, shareQueue: queue, externalFixtureURL: extURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: queue.indexURL.path))

        let savedLinksVM = SavedLinksViewModel(store: store, queue: queue)
        let privacyVM = PrivacyViewModel(
            store: store,
            shareQueue: queue,
            clock: makeClock(),
            onDidConfirmDeletion: { _ in
                _ = savedLinksVM.loadLinks()
            }
        )
        XCTAssertNotNil(privacyVM.beginDeletionPreview(scope: .allLocalData))
        XCTAssertNotNil(privacyVM.confirmActiveDeletion())

        // onDidConfirmDeletion ran savedLinksVM.loadLinks() BEFORE loadInventory():
        // saved-links-index.json must NOT bounce back!
        XCTAssertFalse(FileManager.default.fileExists(atPath: queue.indexURL.path))
        XCTAssertEqual(privacyVM.inventory?.derivedCacheAndPendingTotalCount, 0)

        // Simulate cold restart drain + foreground importPendingShares()
        let reopened = try makeStore(fileName: "share-index-wipe.sqlite")
        let relaunchedSavedLinksVM = SavedLinksViewModel(store: reopened, queue: queue)
        XCTAssertTrue(relaunchedSavedLinksVM.loadLinks())
        _ = relaunchedSavedLinksVM.importPendingShares()
        XCTAssertFalse(FileManager.default.fileExists(atPath: queue.indexURL.path))
        let postRestartInventory = try reopened.fetchPrivacyInventory(shareQueue: queue)
        XCTAssertEqual(postRestartInventory.ownPersonalTotalCount, 0)
        XCTAssertEqual(postRestartInventory.importedSourceTotalCount, 0)
        XCTAssertEqual(postRestartInventory.derivedCacheAndPendingTotalCount, 0)
    }

    // MARK: - Stale Async Guards for PhotoReviewViewModel & ScreenshotViewModel

    @MainActor
    func testStalePreWipePhotoRecommendationAndOCRTasksCannotResurrectState() async throws {
        let store = try makeStore(fileName: "stale-async-guards.sqlite")
        let day = EventCalendarDay(year: 2026, month: 12, day: 26)
        _ = try store.saveCapture(
            rawText: "今天拍了两张照片准备回顾",
            requestId: "stale-photo-note",
            occurrence: .instant(fixedDate)
        )

        // Two assets on the same day so PhotoRecommendationEngine calls loadThumbnailData (sharpness tie-break)
        let photoAssets = [
            PhotoAssetCandidate(localIdentifier: "PHOTO-A", creationDate: fixedDate, pixelWidth: 1000, pixelHeight: 1000),
            PhotoAssetCandidate(localIdentifier: "PHOTO-B", creationDate: fixedDate, pixelWidth: 1000, pixelHeight: 1000)
        ]
        let delayedLibrary = GatedDelayedPhotoLibrary(assets: photoAssets)
        let photoVM = PhotoReviewViewModel(store: store, photoLibrary: delayedLibrary, clock: makeClock())
        let reviewLoaded = await photoVM.loadReview()
        XCTAssertTrue(reviewLoaded)
        XCTAssertFalse(photoVM.dayCards.isEmpty)

        // Start photo recommendation generation BEFORE wipe
        let inFlightPhotoTask = Task { @MainActor in
            await photoVM.generateRecommendationIfNeeded(for: day)
        }
        await delayedLibrary.waitUntilThumbnailStarted()

        // Start screenshot OCR task BEFORE wipe
        let timelineVM = TimelineViewModel(store: store, clock: makeClock())
        let delayedRecognizer = GatedDelayedScreenshotRecognizer()
        let screenshotVM = ScreenshotViewModel(
            timelineViewModel: timelineVM,
            store: store,
            recognizer: delayedRecognizer
        )
        let sampleImage = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x10, 0x20, 0x30])
        let inFlightOCRTask = Task { @MainActor in
            await screenshotVM.processSelectedImageData(sampleImage)
        }
        await delayedRecognizer.waitUntilStarted()
        XCTAssertEqual(screenshotVM.phase, .recognizing)

        // Confirm privacy wipe while BOTH tasks are in-flight
        let privacyVM = PrivacyViewModel(
            store: store,
            clock: makeClock(),
            onDidConfirmDeletion: { _ in
                photoVM.resetAfterPrivacyWipe()
                screenshotVM.resetSession()
                _ = screenshotVM.loadExtractions()
            }
        )
        XCTAssertNotNil(privacyVM.beginDeletionPreview(scope: .allLocalData))
        XCTAssertNotNil(privacyVM.confirmActiveDeletion())
        XCTAssertEqual(try store.fetchPrivacyWipeEpoch(), 1)

        // Release BOTH delayed async operations AFTER wipe
        delayedLibrary.releaseThumbnail()
        delayedRecognizer.releaseRecognition()
        await inFlightPhotoTask.value
        await inFlightOCRTask.value

        // Neither PhotoReviewViewModel nor ScreenshotViewModel nor SQLite may be resurrected!
        XCTAssertTrue(photoVM.dayCards.isEmpty, "Pre-wipe in-flight photo recommendation must NOT repopulate dayCards")
        XCTAssertTrue(try store.fetchPhotoRecommendations().isEmpty, "Pre-wipe photo recommendation must NOT persist into SQLite")
        XCTAssertEqual(screenshotVM.phase, .idle, "Pre-wipe in-flight OCR must NOT resurrect reviewCandidates phase")
        XCTAssertNil(screenshotVM.currentImageData)
        XCTAssertNil(screenshotVM.selectedCandidateId)
        XCTAssertTrue(try store.fetchAllScreenshotExtractions().isEmpty)

        // Direct store-level stale epoch guard on savePhotoRecommendation must also reject pre-wipe epoch=0
        let staleRec = PhotoRecommendation(
            day: day,
            photoLocalIdentifier: "PHOTO-A",
            reason: .sharpest,
            source: .automatic
        )
        XCTAssertThrowsError(
            try store.savePhotoRecommendation(staleRec, expectedPrivacyWipeEpoch: 0)
        ) { error in
            XCTAssertEqual(error as? TimelineStoreError, .stalePrivacyWipeEpoch)
        }
        XCTAssertTrue(try store.fetchPhotoRecommendations().isEmpty)
    }

    // MARK: - Real .fileExporter Path: Payload, PersonalArchiveDocument, Completion, Cancel & Failure

    @MainActor
    func testFileExporterPayloadDocumentCompletionCancelAndFailure() throws {
        let store = try makeStore(fileName: "file-exporter-path.sqlite")
        let shareQueue = makeShareQueue(name: "file-exporter-queue")
        let extURL = tempDir.appendingPathComponent("file-exporter-ext.json")
        _ = try seedComprehensiveOwnAndExternalData(store: store, shareQueue: shareQueue, externalFixtureURL: extURL)

        let entriesBefore = try store.fetchEntries()
        // Deliberately do NOT call loadInventory() first to verify excludedImportedSourceCount comes
        // directly from the store snapshot, not from a raw "imported.sources" string lookup on inventory.
        let privacyVM = PrivacyViewModel(store: store, shareQueue: shareQueue, clock: makeClock())
        XCTAssertNil(privacyVM.inventory)

        let payload = try XCTUnwrap(privacyVM.prepareExportPayload())
        XCTAssertEqual(payload.excludedImportedSourceCount, 1)
        XCTAssertEqual(payload.archive.schemaVersion, PersonalArchiveExport.currentSchemaVersion)
        XCTAssertEqual(payload.archive.completeness, "complete")

        // Verify PersonalArchiveDocument encodes valid complete JSON via FileWrapper
        XCTAssertEqual(PersonalArchiveDocument.readableContentTypes, [.json])
        let document = PersonalArchiveDocument(data: payload.data)
        let wrapper = document.makeFileWrapper()
        let wrappedData = try XCTUnwrap(wrapper.regularFileContents)
        XCTAssertEqual(wrappedData, payload.data)
        let decoded = try JSONDecoder().decode(PersonalArchiveExport.self, from: wrappedData)
        XCTAssertEqual(decoded.entries.count, 3)
        let wrappedText = try XCTUnwrap(String(data: wrappedData, encoding: .utf8))
        XCTAssertFalse(wrappedText.contains("外来绝密正文-EXTERNAL-SECRET-BODY-9981"))

        // 1. Success completion
        let exportedURL = tempDir.appendingPathComponent("user-chosen-export.json")
        privacyVM.recordFileExporterCompletion(result: .success(exportedURL), payload: payload)
        let receipt = try XCTUnwrap(privacyVM.lastExportReceipt)
        XCTAssertEqual(receipt.excludedImportedSourceCount, 1)
        XCTAssertEqual(receipt.ownEntryCount, 3)
        XCTAssertEqual(receipt.byteCount, payload.data.count)
        XCTAssertEqual(receipt.destinationFileName, "user-chosen-export.json")
        XCTAssertNil(privacyVM.exportErrorMessage)
        XCTAssertTrue(privacyVM.statusBannerMessage?.contains("已排除 1 个外来来源") == true)

        // 2. User cancel (NSCocoaErrorDomain + NSUserCancelledError)
        let cocoaCancel = NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError)
        privacyVM.recordFileExporterCompletion(result: .failure(cocoaCancel), payload: payload)
        XCTAssertEqual(privacyVM.statusBannerMessage, "已取消导出，原始数据未受影响")
        XCTAssertNil(privacyVM.exportErrorMessage)
        XCTAssertEqual(try store.fetchEntries(), entriesBefore)

        // 3. Same numeric code under a NON-Cocoa domain MUST be treated as export failure, not user cancel
        let nonCocoaSameCode = NSError(domain: "NonCocoaErrorDomain", code: NSUserCancelledError)
        privacyVM.recordFileExporterCompletion(result: .failure(nonCocoaSameCode), payload: payload)
        XCTAssertEqual(privacyVM.exportErrorMessage, "导出文件保存失败，原始数据未受影响，请重试")
        XCTAssertNil(privacyVM.statusBannerMessage)
        XCTAssertEqual(try store.fetchEntries(), entriesBefore)

        // 4. Genuine export write failure preserves all original rows
        let writeFailure = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError)
        privacyVM.recordFileExporterCompletion(result: .failure(writeFailure), payload: payload)
        XCTAssertEqual(privacyVM.exportErrorMessage, "导出文件保存失败，原始数据未受影响，请重试")
        XCTAssertNil(privacyVM.statusBannerMessage)
        XCTAssertEqual(try store.fetchEntries(), entriesBefore)
    }

    // MARK: - Unregistered Table Disclosed in Preview & Blocks All-Local Wipe

    @MainActor
    func testUnregisteredTableDisclosedInPreviewAndBlocksAllLocalDeletion() throws {
        let fileName = "unregistered-delete.sqlite"
        let store = try makeStore(fileName: fileName)
        let shareQueue = makeShareQueue(name: "unregistered-delete-queue")
        let extURL = tempDir.appendingPathComponent("unregistered-delete-ext.json")
        _ = try seedComprehensiveOwnAndExternalData(store: store, shareQueue: shareQueue, externalFixtureURL: extURL)
        let entriesBefore = try store.fetchEntries()

        var rawDB: OpaquePointer?
        XCTAssertEqual(sqlite3_open(tempDir.appendingPathComponent(fileName).path, &rawDB), SQLITE_OK)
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

        let preview = try store.previewDeletion(scope: .allLocalData, shareQueue: shareQueue)
        XCTAssertTrue(preview.hasUnregisteredTables)
        XCTAssertEqual(preview.unregisteredTables, ["future_unregistered_module"])
        XCTAssertTrue(preview.preservedSummary.contains("future_unregistered_module"))

        XCTAssertThrowsError(try store.confirmDeletion(scope: .allLocalData, shareQueue: shareQueue)) { error in
            XCTAssertEqual(error as? TimelineStoreError, .unregisteredPrivacyData(["future_unregistered_module"]))
        }

        let privacyVM = PrivacyViewModel(store: store, shareQueue: shareQueue, clock: makeClock())
        let vmPreview = try XCTUnwrap(privacyVM.beginDeletionPreview(scope: .allLocalData))
        XCTAssertEqual(vmPreview.unregisteredTables, ["future_unregistered_module"])
        XCTAssertNil(privacyVM.confirmActiveDeletion())
        XCTAssertEqual(
            privacyVM.deletionErrorMessage,
            "发现未登记的数据类型（future_unregistered_module），禁止宣称完整清除全部本机数据"
        )
        XCTAssertEqual(try store.fetchPrivacyWipeEpoch(), 0)
        XCTAssertEqual(try store.fetchEntries(), entriesBefore)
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

    // MARK: - PA-20 Personal Preference Privacy Completeness Gate

    @MainActor
    func testPA20_PreferenceMemoryPrivacyInventoryExportExcludesForgottenAndSelectiveWipe() async throws {
        let store = try makeStore(fileName: "pa20-privacy-gate.sqlite")
        let shareQueue = makeShareQueue(name: "pa20-privacy-queue")
        let extURL = tempDir.appendingPathComponent("pa20-privacy-ext.json")
        _ = try seedComprehensiveOwnAndExternalData(store: store, shareQueue: shareQueue, externalFixtureURL: extURL)

        let vm = PreferenceMemoryViewModel(
            store: store,
            channel: UnavailablePreferenceSuggestionChannel(),
            clock: makeClock()
        )
        let note = try store.saveCapture(rawText: "这次坐飞机喜欢窗边，平时不吃香菜", requestId: "pa20-priv-note")
        let candidates = vm.scanNoteForCandidates(entryId: note.entry.id)
        XCTAssertEqual(candidates.count, 2)

        let windowPref = try XCTUnwrap(candidates.first(where: { $0.valueText.contains("窗边") }))
        let herbPref = try XCTUnwrap(candidates.first(where: { $0.valueText.contains("香菜") }))

        let approvedWindow = try XCTUnwrap(vm.approvePreference(id: windowPref.id, scope: .travel, valueText: "喜欢窗边", expiresOnDay: nil))
        let approvedHerb = try XCTUnwrap(vm.approvePreference(id: herbPref.id, scope: .dining, valueText: "不吃香菜", expiresOnDay: nil))
        let pendingCandidate = try XCTUnwrap(vm.proposeManualCandidate(valueText: "喜欢安静角落", scope: .general, requestId: "pa20-priv-pending"))
        XCTAssertEqual(pendingCandidate.status, .pending)
        _ = await vm.runScopedSuggestion(scope: .travel)

        // Forget "不吃香菜" -> MUST NOT appear anywhere in PersonalArchiveExport JSON!
        XCTAssertNotNil(vm.forgetPreference(id: approvedHerb.id))

        let inv = try store.fetchPrivacyInventory(shareQueue: shareQueue)
        XCTAssertFalse(inv.hasUnregisteredTables)
        XCTAssertEqual(inv.categories.first(where: { $0.id == "own.personal_preferences" })?.itemCount, 2)

        let payload = try store.encodePersonalArchiveExportJSON()
        XCTAssertEqual(payload.archive.personalPreferences.count, 1)
        XCTAssertEqual(payload.archive.personalPreferences.first?.valueText, approvedWindow.valueText)
        let exportText = try XCTUnwrap(String(data: payload.data, encoding: .utf8))
        XCTAssertTrue(exportText.contains("喜欢窗边"))
        XCTAssertFalse(exportText.contains(approvedHerb.id.uuidString))
        XCTAssertFalse(exportText.contains(pendingCandidate.id.uuidString))
        XCTAssertFalse(exportText.contains("喜欢安静角落"))
        XCTAssertFalse(payload.archive.personalPreferences.contains(where: { $0.valueText == "不吃香菜" }))
        XCTAssertFalse(payload.archive.personalPreferences.contains(where: { $0.id == pendingCandidate.id.uuidString }))

        // Wipe `.importedSourcesAndCaches` -> clears preference_context_cache while preserving preferences & suppressions!
        _ = await vm.runScopedSuggestion(scope: .travel)
        XCTAssertFalse(try store.fetchSuggestionRuns(limit: 10).isEmpty)
        _ = try store.confirmDeletion(scope: .importedSourcesAndCaches, shareQueue: shareQueue)
        XCTAssertTrue(try store.fetchSuggestionRuns(limit: 10).isEmpty)
        XCTAssertEqual(try store.fetchAllPreferences().count, 2)
        XCTAssertEqual(try store.fetchActivePreferences(scope: .travel, on: EventCalendarDay(year: 2026, month: 12, day: 26)).count, 1)
        XCTAssertGreaterThanOrEqual(try store.fetchSuppressionCount(), 1)

        // Wipe `.ownPersonalData` -> removes ALL preferences, revisions, scope index, cache & suppressions cleanly (FK-safe)
        _ = try store.confirmDeletion(scope: .ownPersonalData, shareQueue: shareQueue)
        vm.resetAfterPrivacyWipe()
        XCTAssertTrue(try store.fetchAllPreferences().isEmpty)
        XCTAssertTrue(try store.fetchActivePreferences(scope: .travel, on: EventCalendarDay(year: 2026, month: 12, day: 26)).isEmpty)
        XCTAssertTrue(try store.fetchSuggestionRuns(limit: 10).isEmpty)
        XCTAssertEqual(try store.fetchSuppressionCount(), 0)
        XCTAssertTrue(vm.preferences.isEmpty)
    }

    // MARK: - PA-22 Research Briefs Privacy Completeness Gate

    @MainActor
    func testPA22_ResearchBriefsPrivacyInventoryExportExcludesRevokedAndSelectiveWipe() async throws {
        let store = try makeStore(fileName: "pa22-privacy-gate.sqlite")
        let shareQueue = makeShareQueue(name: "pa22-privacy-queue")
        let extURL = tempDir.appendingPathComponent("pa22-privacy-ext.json")
        _ = try seedComprehensiveOwnAndExternalData(store: store, shareQueue: shareQueue, externalFixtureURL: extURL)

        let linkA = try store.importSharedLink(
            SharedLinkHandoff(
                requestId: "pa22-priv-a",
                url: "https://example.local/priv-a",
                excerpt: "绝密待删摘录-REVOKED-SECRET-7712，用于验证删除后绝不进入导出。",
                source: "待删机密来源A",
                mode: .new,
                createdAt: makeClock().now()
            )
        ).link
        let linkB = try store.importSharedLink(
            SharedLinkHandoff(
                requestId: "pa22-priv-b",
                url: "https://example.local/priv-b",
                excerpt: "保留的合法研究摘录-SURVIVING-FACT-8834。",
                source: "保留研究来源B",
                mode: .new,
                createdAt: makeClock().now().addingTimeInterval(5)
            )
        ).link

        struct PrivacyTestBriefChannel: BriefSynthesisChannel {
            let channelVersion: String = "privacy-test-brief-v1"
            let isAvailable: Bool = true
            func synthesize(_ request: BriefSynthesisRequest) async throws -> BriefSynthesisResponse {
                let paragraphs: [BriefChannelParagraph] = request.selectedExcerpts.enumerated().compactMap { idx, ex in
                    guard let fact = BriefPromptInjectionGuard.factualClauses(in: ex.untrustedText).first,
                          let span = BriefCitationSpan.make(
                            savedLinkId: ex.savedLinkId,
                            sourceVersion: ex.sourceVersion,
                            in: ex.untrustedText,
                            matching: fact
                          ) else { return nil }
                    return BriefChannelParagraph(
                        paragraphKey: "priv-\(idx)",
                        bodyText: "来自「\(ex.sourceLabel)」：\(fact)。",
                        citations: [span]
                    )
                }
                return BriefSynthesisResponse(
                    channelVersion: channelVersion,
                    requestId: request.requestId,
                    suggestedTitle: request.topicTitle,
                    paragraphs: paragraphs
                )
            }
        }

        let briefsVM = ResearchBriefsViewModel(
            store: store,
            channel: PrivacyTestBriefChannel(),
            clock: makeClock()
        )
        let briefRaw = await briefsVM.generateBrief(
            from: [linkA, linkB],
            selectedIds: [linkA.id, linkB.id],
            topicTitle: "隐私门禁专题",
            requestId: "pa22-priv-gen-1"
        )
        let brief = try XCTUnwrap(briefRaw)
        XCTAssertEqual(brief.latestVersion?.paragraphs.count, 2)

        // Delete linkA -> revokes Paragraph 1 & redacts all linkA text on disk
        try store.deleteSavedLink(id: linkA.id)
        briefsVM.handleSavedLinksMutated()

        // 1. Inventory MUST have 0 unregistered SQLite tables and report 1 research brief
        let inventory = try store.fetchPrivacyInventory(shareQueue: shareQueue)
        XCTAssertFalse(inventory.hasUnregisteredTables, "Unregistered tables: \(inventory.unregisteredSQLiteTables)")
        XCTAssertEqual(inventory.categories.first(where: { $0.id == "own.research_briefs" })?.itemCount, 1)

        // 2. Personal archive export includes surviving brief paragraph & excludes ALL revoked/deleted content
        let payload = try store.encodePersonalArchiveExportJSON()
        XCTAssertEqual(payload.archive.researchBriefs.count, 1)
        let exportedBrief = try XCTUnwrap(payload.archive.researchBriefs.first)
        let exportedV1 = try XCTUnwrap(exportedBrief.versions.first)
        XCTAssertEqual(exportedV1.paragraphs.count, 1)
        XCTAssertEqual(exportedV1.sources.count, 1)
        XCTAssertEqual(exportedV1.sources.first?.savedLinkId, linkB.id.uuidString)

        let jsonText = try XCTUnwrap(String(data: payload.data, encoding: .utf8))
        XCTAssertTrue(jsonText.contains("SURVIVING-FACT-8834"))
        XCTAssertFalse(jsonText.contains("REVOKED-SECRET-7712"))
        XCTAssertFalse(jsonText.contains("待删机密来源A"))
        XCTAssertFalse(jsonText.contains(linkA.id.uuidString))

        // 3. Selective wipe `.importedSourcesAndCaches` MUST preserve own research briefs
        _ = try store.confirmDeletion(scope: .importedSourcesAndCaches, shareQueue: shareQueue)
        XCTAssertEqual(try store.fetchResearchBriefs().count, 1)

        // 4. Wipe `.ownPersonalData` MUST remove all 5 brief tables cleanly (FK-safe) & reset VM
        _ = try store.confirmDeletion(scope: .ownPersonalData, shareQueue: shareQueue)
        briefsVM.resetAfterPrivacyWipe()
        XCTAssertTrue(try store.fetchResearchBriefs().isEmpty)
        XCTAssertTrue(briefsVM.briefs.isEmpty)
    }

    @MainActor
    func testPA25_WatchOriginQuickCoffeeExportedAndClearedByOwnPersonalWipeAndResetsIntakeVM() throws {
        let storeURL = tempDir.appendingPathComponent("pa25-privacy.sqlite")
        let shareQueue = ShareHandoffQueue(baseDirectory: tempDir.appendingPathComponent("share-pa25", isDirectory: true))
        let clock = makeClock()
        let makeStore: @Sendable () throws -> SQLiteTimelineStore = {
            try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        }
        let store = try makeStore()
        let epochId = "pa25-privacy-epoch"
        let intakeVM = WatchCoffeeIntakeViewModel(
            storeFactory: makeStore,
            clock: clock,
            expectedPairedDeviceEpochId: epochId
        )

        let opId = UUID()
        let tapTime = clock.now()
        let tz = clock.currentTimeZone()
        let payload = WatchCoffeeTransferPayload(
            operationId: opId,
            pairedDeviceEpochId: epochId,
            occurredAtMs: Int64((tapTime.timeIntervalSince1970 * 1000.0).rounded()),
            occurredTimeZoneId: tz.identifier,
            occurredUtcOffsetSeconds: tz.secondsFromGMT(for: tapTime),
            localEventDayISO: EventCalendarDay(date: tapTime, timeZone: tz).isoString
        )
        let ack = try XCTUnwrap(intakeVM.handleIncomingPayload(payload))
        XCTAssertEqual(ack.status, .confirmed)
        XCTAssertEqual(intakeVM.watchReceivedCupCount, 1)
        XCTAssertEqual(intakeVM.lastIntakeStatusMessage, "已收到来自手表的 1 杯咖啡")

        // 1. Inventory has 0 unregistered tables and includes the Watch-origin cup under own.quick_coffee.
        let inventory = try store.fetchPrivacyInventory(shareQueue: shareQueue)
        XCTAssertFalse(inventory.hasUnregisteredTables, "Unregistered tables: \(inventory.unregisteredSQLiteTables)")
        XCTAssertEqual(inventory.categories.first(where: { $0.id == "own.quick_coffee" })?.itemCount, 1)

        // 2. Personal archive export includes the Watch-origin cup with its stable watch-coffee request_id.
        let exportPayload = try store.encodePersonalArchiveExportJSON()
        XCTAssertEqual(exportPayload.archive.quickCoffeeLogs.count, 1)
        XCTAssertEqual(
            exportPayload.archive.quickCoffeeLogs.first?.requestId,
            WatchCoffeeProtocol.quickCoffeeRequestId(for: opId)
        )

        // 3. Selective wipe `.importedSourcesAndCaches` MUST preserve the Watch-origin cup.
        _ = try store.confirmDeletion(scope: .importedSourcesAndCaches, shareQueue: shareQueue)
        XCTAssertEqual(try store.fetchQuickCoffeeLogs().count, 1)

        // 4. Wipe `.ownPersonalData` MUST remove Watch-origin quick_coffee_logs & reset WatchCoffeeIntakeViewModel.
        _ = try store.confirmDeletion(scope: .ownPersonalData, shareQueue: shareQueue)
        intakeVM.resetAfterPrivacyWipe()
        XCTAssertTrue(try store.fetchQuickCoffeeLogs().isEmpty)
        XCTAssertEqual(intakeVM.watchReceivedCupCount, 0)
        XCTAssertNil(intakeVM.lastWatchReceiptTimeText)
        XCTAssertNil(intakeVM.lastIntakeStatusMessage)
    }

    @MainActor
    func testPA24_OwnPersonalAndAllLocalDeletionClearNonEmptyPairedExchangeTablesAcrossRestart() throws {
        func seedPairedExchange(in store: SQLiteTimelineStore, peerId: String) throws -> String {
            try store.setPairedExchangeEnabled(true)
            let secret = PairedExchangeProtocol.generatePairingSecretHex()
            _ = try store.pairDevice(
                peerDeviceId: peerId,
                displayName: "隐私测试 Mac",
                recipientDeviceId: "iphone-pa21-pa24",
                pairingSecretHex: secret
            )
            let dataset = PairedExchangeDataset(
                sourceInstance: "paired-mac/pa24/\(peerId)",
                spaceId: "life-pa24-priv",
                spaceName: "合成隐私测试空间",
                observedAt: "2026-12-26T04:34:00Z",
                categories: [
                    PairedExchangeDatasetCategory(
                        categoryKey: "device",
                        categoryName: "数码设备",
                        fields: ["model"]
                    )
                ],
                entries: [
                    PairedExchangeDatasetEntry(
                        id: "dev-priv-01",
                        categoryKey: "device",
                        title: "MacBook Pro（隐私测试）",
                        status: "在用",
                        phase: "doing",
                        values: ["model": .string("M4 Pro")],
                        created: "2026-12-26T04:34:00Z",
                        updated: "2026-12-26T04:34:00Z"
                    )
                ]
            )
            let env = try PairedExchangeProtocol.sealEnvelope(
                dataset: dataset,
                selectedCategoryKey: "device",
                allowedFields: ["model"],
                senderDeviceId: peerId,
                senderDisplayName: "隐私测试 Mac",
                recipientDeviceId: "iphone-pa21-pa24",
                pairingSecretHex: secret,
                packageVersion: 1,
                transferBatchId: "priv-pa24-batch-\(peerId)"
            )
            let preview = try store.stageIncomingEnvelope(env)
            guard case .applied(let sourceId, _, _, _, _) = try store.confirmPendingExchange(preview) else {
                XCTFail("Expected paired exchange seed applied")
                return ""
            }
            return sourceId
        }

        // Case A: `.ownPersonalData` clears non-empty paired_exchange_devices & paired_exchange_transfers
        // without FK violations while keeping imported space_sources intact.
        let ownFile = "pa24-wipe-own.sqlite"
        let storeOwn = try makeStore(fileName: ownFile)
        let queueOwn = makeShareQueue(name: "pa24-own-q")
        _ = try seedPairedExchange(in: storeOwn, peerId: "mac-own-wipe")
        XCTAssertEqual(try storeOwn.fetchPairedDevices().count, 1)
        XCTAssertEqual(try storeOwn.fetchPairedExchangeTransfers().count, 1)
        XCTAssertEqual(try storeOwn.fetchSources().count, 1)

        _ = try storeOwn.confirmDeletion(scope: .ownPersonalData, shareQueue: queueOwn)
        let reopenedOwn = try makeStore(fileName: ownFile)
        XCTAssertEqual(try reopenedOwn.fetchPairedDevices().count, 0)
        XCTAssertEqual(try reopenedOwn.fetchPairedExchangeTransfers().count, 0)
        XCTAssertEqual(try reopenedOwn.fetchSources().count, 1)

        // Case B: `.allLocalData` clears non-empty paired_exchange_devices, paired_exchange_transfers,
        // AND imported space_sources cleanly across cold restart.
        let allFile = "pa24-wipe-all.sqlite"
        let storeAll = try makeStore(fileName: allFile)
        let queueAll = makeShareQueue(name: "pa24-all-q")
        _ = try seedPairedExchange(in: storeAll, peerId: "mac-all-wipe")
        let beforeAllInv = try storeAll.fetchPrivacyInventory(shareQueue: queueAll)
        XCTAssertEqual(beforeAllInv.categories.first(where: { $0.id == "own.paired_exchange_devices" })?.itemCount, 1)
        XCTAssertEqual(beforeAllInv.categories.first(where: { $0.id == "derived.paired_exchange_transfers" })?.itemCount, 1)

        _ = try storeAll.confirmDeletion(scope: .allLocalData, shareQueue: queueAll)
        let reopenedAll = try makeStore(fileName: allFile)
        XCTAssertEqual(try reopenedAll.fetchPairedDevices().count, 0)
        XCTAssertEqual(try reopenedAll.fetchPairedExchangeTransfers().count, 0)
        XCTAssertEqual(try reopenedAll.fetchSources().count, 0)
        let afterAllInv = try reopenedAll.fetchPrivacyInventory(shareQueue: queueAll)
        XCTAssertEqual(afterAllInv.ownPersonalTotalCount, 0)
        XCTAssertEqual(afterAllInv.importedSourceTotalCount, 0)
        XCTAssertEqual(afterAllInv.derivedCacheAndPendingTotalCount, 0)
    }
}
