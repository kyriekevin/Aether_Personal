import XCTest
import SQLite3
import PersonalCore

private struct SavedLinksFixedClock: TimelineClock {
    let date: Date
    let timeZone: TimeZone

    func now() -> Date { date }
    func currentTimeZone() -> TimeZone { timeZone }
}

private final class FlakySavedLinksStore: SavedLinksStore, @unchecked Sendable {
    private let underlying: any SavedLinksStore
    private let lock = NSLock()
    private var remainingFailures: Int

    init(underlying: any SavedLinksStore, failNextImports: Int) {
        self.underlying = underlying
        self.remainingFailures = failNextImports
    }

    func importSharedLink(_ handoff: SharedLinkHandoff) throws -> SavedLinkImportOutcome {
        lock.lock()
        let shouldFail = remainingFailures > 0
        if shouldFail { remainingFailures -= 1 }
        lock.unlock()
        if shouldFail {
            throw TimelineStoreError.diskWriteFailed("Simulated import failure")
        }
        return try underlying.importSharedLink(handoff)
    }

    func fetchSavedLinks() throws -> [SavedLink] {
        try underlying.fetchSavedLinks()
    }

    func fetchSavedLink(id: UUID) throws -> SavedLink? {
        try underlying.fetchSavedLink(id: id)
    }

    func searchSavedLinks(query: String) throws -> [SavedLink] {
        try underlying.searchSavedLinks(query: query)
    }

    func updateSavedLinkExcerpt(linkId: UUID, newText: String) throws -> SavedLink {
        try underlying.updateSavedLinkExcerpt(linkId: linkId, newText: newText)
    }

    func setSavedLinkBriefSendable(id: UUID, sendable: Bool) throws -> SavedLink {
        try underlying.setSavedLinkBriefSendable(id: id, sendable: sendable)
    }

    func deleteSavedLink(id: UUID) throws {
        try underlying.deleteSavedLink(id: id)
    }
}

final class SavedLinksTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("personal-pa12-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    private func fixedClock(identifier: String = "Asia/Shanghai") throws -> SavedLinksFixedClock {
        let tz = try XCTUnwrap(TimeZone(identifier: identifier))
        var comps = DateComponents()
        comps.calendar = Calendar(identifier: .gregorian)
        comps.timeZone = tz
        comps.year = 2026
        comps.month = 12
        comps.day = 26
        comps.hour = 12
        comps.minute = 34
        comps.second = 0
        let date = try XCTUnwrap(comps.date)
        return SavedLinksFixedClock(date: date, timeZone: tz)
    }

    private func makeQueueURL() -> URL {
        tempDir.appendingPathComponent("ShareHandoff", isDirectory: true)
    }

    private func makeStoreURL(_ name: String = "personal.sqlite") -> URL {
        tempDir.appendingPathComponent(name)
    }

    // AC1: with the main app not running, saving from the share compose screen writes a protected
    // handoff and shows a local receipt; the next app launch imports one searchable link with the
    // original URL, and the entry survives a reopen.
    @MainActor
    func testAC1_ShareWithoutMainAppRunningSavesProtectedHandoffThenImportFindsOneEntryWithOriginalLink() throws {
        let clock = try fixedClock()
        let queue = ShareHandoffQueue(baseDirectory: makeQueueURL())
        let storeURL = makeStoreURL()
        let originalURL = "https://example.local/field-notes?page=2&ref=share#top"
        let excerpt = "离线摘录：地铁上读到的合成笔记"
        let requestId = "11111111-1111-1111-1111-111111111111"

        // Share extension side: the main app has never opened its store.
        XCTAssertFalse(FileManager.default.fileExists(atPath: storeURL.path))
        let model = ShareCaptureModel(
            input: ShareSaveInput(url: originalURL, excerpt: excerpt, source: "合成研究站"),
            queue: queue,
            clock: clock,
            requestId: requestId
        )
        model.save()

        guard case .saved(let receipt) = model.phase else {
            XCTFail("Expected local receipt after handoff write, got \(model.phase)")
            return
        }
        XCTAssertEqual(receipt.displayTitle, "已存本机")
        XCTAssertEqual(receipt.handoff.requestId, requestId)
        XCTAssertTrue(FileManager.default.fileExists(atPath: receipt.fileURL.path))

        // The handoff file is written with `.completeFileProtection` and `.protectionKey: .complete`
        // (enforced by iOS Data Protection on device). The iOS Simulator accepts the attribute call
        // but does not store or enforce a protection class; assert it when the platform reports one.
        let attributes = try FileManager.default.attributesOfItem(atPath: receipt.fileURL.path)
        if let protection = attributes[.protectionKey] as? FileProtectionType {
            XCTAssertEqual(protection, .complete)
        }
        XCTAssertEqual(attributes[.type] as? FileAttributeType, .typeRegular)

        let pending = try queue.pendingFiles()
        XCTAssertEqual(pending.count, 1)
        XCTAssertEqual(pending.first?.handoff?.requestId, requestId)
        XCTAssertEqual(pending.first?.handoff?.url, originalURL)
        XCTAssertEqual(pending.first?.handoff?.excerpt, excerpt)
        XCTAssertEqual(pending.first?.handoff?.source, "合成研究站")

        // Main app launch: drain the queue into the local archive.
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let importer = SharedLinkImporter(queue: queue)
        let summary = importer.drain(into: store)
        XCTAssertEqual(summary.importedRequestIds, [requestId])
        XCTAssertTrue(summary.rejectedItems.isEmpty)
        XCTAssertTrue(summary.failedItems.isEmpty)
        XCTAssertTrue(try queue.pendingFiles().isEmpty)

        // Offline search by excerpt finds exactly one entry whose detail keeps the original URL.
        let hits = try store.searchSavedLinks(query: "地铁上读到")
        XCTAssertEqual(hits.count, 1)
        let link = try XCTUnwrap(hits.first)
        XCTAssertEqual(link.url, originalURL, "Original URL including query and fragment must be preserved verbatim")
        XCTAssertEqual(link.source, "合成研究站")
        XCTAssertEqual(link.bodyNoticeText, "正文未取得，仅保留原链接")
        XCTAssertEqual(link.excerpts.map(\.text), [excerpt])
        XCTAssertEqual(link.receivedAt, clock.date)

        let detail = try XCTUnwrap(store.fetchSavedLink(id: link.id))
        XCTAssertEqual(detail.url, originalURL)
        XCTAssertEqual(detail.excerpts.first?.text, excerpt)

        // Share index for duplicate detection reflects the imported link.
        let known = try queue.knownLinks(excludingRequestId: nil)
        XCTAssertEqual(known.map(\.url), [originalURL])

        // Cold reopen: same archive still has the single entry and search works offline.
        let reopened = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let reopenedHits = try reopened.searchSavedLinks(query: "合成笔记")
        XCTAssertEqual(reopenedHits.count, 1)
        XCTAssertEqual(reopenedHits.first?.id, link.id)
        XCTAssertEqual(reopenedHits.first?.url, originalURL)
        XCTAssertEqual(try reopened.fetchSavedLinks().count, 1)
    }

    // AC2: replaying the same handoff request (same request id) stays one entry and one excerpt,
    // both when the inbox file is processed twice and when the extension retries the same request.
    @MainActor
    func testAC2_ReplayedHandoffAndSameRequestIdRetryStayOneEntry() throws {
        let clock = try fixedClock()
        let queue = ShareHandoffQueue(baseDirectory: makeQueueURL())
        let storeURL = makeStoreURL()
        let url = "https://example.local/replay?q=1&lang=zh"
        let excerpt = "重放摘录：同一次交接只留一条"
        let requestId = "22222222-2222-2222-2222-222222222222"

        let model = ShareCaptureModel(
            input: ShareSaveInput(url: url, excerpt: excerpt, source: "重放站点"),
            queue: queue,
            clock: clock,
            requestId: requestId
        )
        model.save()
        guard case .saved(let receipt) = model.phase else {
            XCTFail("Expected saved receipt, got \(model.phase)")
            return
        }
        let originalFileData = try Data(contentsOf: receipt.fileURL)

        // The extension retries the same stable request id while the handoff is still pending:
        // it must not prompt as a duplicate of itself and must keep a single handoff file.
        let retryModel = ShareCaptureModel(
            input: ShareSaveInput(url: url, excerpt: excerpt, source: "重放站点"),
            queue: queue,
            clock: clock,
            requestId: requestId
        )
        retryModel.save()
        guard case .saved = retryModel.phase else {
            XCTFail("Retry with the same request id should still report saved, got \(retryModel.phase)")
            return
        }
        XCTAssertEqual(try queue.pendingFiles().count, 1, "Same request id overwrites its own handoff only")

        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let importer = SharedLinkImporter(queue: queue)
        let first = importer.drain(into: store)
        XCTAssertEqual(first.importedRequestIds, [requestId])
        XCTAssertEqual(try store.fetchSavedLinks().count, 1)

        // Simulate a crash between the SQLite commit and removing the inbox file: the same handoff
        // file is still there on the next launch.
        try originalFileData.write(to: queue.fileURL(forRequestId: requestId), options: [.atomic])
        let replay = importer.drain(into: store)
        XCTAssertEqual(replay.replayedRequestIds, [requestId])
        XCTAssertTrue(replay.importedRequestIds.isEmpty)

        let links = try store.fetchSavedLinks()
        XCTAssertEqual(links.count, 1)
        XCTAssertEqual(links.first?.excerpts.map(\.text), [excerpt])
        XCTAssertEqual(try store.searchSavedLinks(query: "同一次交接").count, 1)

        // Direct replay at the store seam also returns the same link without a second excerpt.
        let directHandoff = SharedLinkHandoff(
            requestId: requestId,
            url: url,
            excerpt: excerpt,
            source: "重放站点",
            mode: .new,
            createdAt: clock.date
        )
        let directOutcome = try store.importSharedLink(directHandoff)
        XCTAssertTrue(directOutcome.wasReplay)
        XCTAssertEqual(directOutcome.link.id, links.first?.id)
        let reopened = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        XCTAssertEqual(try reopened.fetchSavedLinks().count, 1)
        XCTAssertEqual(try reopened.fetchSavedLinks().first?.excerpts.count, 1)
    }

    // AC2: actively sharing the same URL again prompts append-or-independent and keeps the new
    // excerpt choice in both paths; two pending shares of the same URL before app launch also merge
    // only through an explicit append choice.
    @MainActor
    func testAC2_ActiveReshareSameURLPromptsAppendOrIndependentAndKeepsNewExcerpt() throws {
        let clock = try fixedClock()
        let laterClock = SavedLinksFixedClock(
            date: clock.date.addingTimeInterval(120),
            timeZone: clock.timeZone
        )
        let queue = ShareHandoffQueue(baseDirectory: makeQueueURL())
        let storeURL = makeStoreURL()
        let url = "https://example.local/essay?id=7&ref=first"
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let importer = SharedLinkImporter(queue: queue)

        let first = ShareCaptureModel(
            input: ShareSaveInput(url: url, excerpt: "第一次摘录：开头的观点", source: "合成专栏"),
            queue: queue,
            clock: clock,
            requestId: "33333333-3333-3333-3333-333333333331"
        )
        first.save()
        guard case .saved = first.phase else {
            XCTFail("First share of a new URL must save directly, got \(first.phase)")
            return
        }
        _ = importer.drain(into: store)
        let firstLink = try XCTUnwrap(try store.fetchSavedLinks().first)

        // Second active share of the exact same URL: saving asks before writing anything.
        let second = ShareCaptureModel(
            input: ShareSaveInput(url: url, excerpt: "第二次摘录：新的重点", source: "合成专栏"),
            queue: queue,
            clock: laterClock,
            requestId: "33333333-3333-3333-3333-333333333332"
        )
        second.save()
        guard case .duplicatePrompt(let match) = second.phase else {
            XCTFail("Re-sharing the same URL must prompt append-or-independent, got \(second.phase)")
            return
        }
        XCTAssertEqual(match.url, url)
        XCTAssertEqual(match.id, firstLink.id.uuidString)
        XCTAssertTrue(try queue.pendingFiles().isEmpty, "Prompt must not write a handoff before the choice")
        XCTAssertFalse(second.canSave)

        second.chooseAppend()
        guard case .saved(let appendedReceipt) = second.phase else {
            XCTFail("Choosing append should save the handoff, got \(second.phase)")
            return
        }
        XCTAssertEqual(appendedReceipt.handoff.requestId, "33333333-3333-3333-3333-333333333332")
        let appendDrain = importer.drain(into: store)
        XCTAssertEqual(appendDrain.importedRequestIds, ["33333333-3333-3333-3333-333333333332"])
        let afterAppend = try store.fetchSavedLinks()
        XCTAssertEqual(afterAppend.count, 1, "Appending keeps one collection entry for the URL")
        XCTAssertEqual(afterAppend.first?.id, firstLink.id)
        XCTAssertEqual(afterAppend.first?.excerpts.map(\.text), ["第一次摘录：开头的观点", "第二次摘录：新的重点"])
        let appendHits = try store.searchSavedLinks(query: "新的重点")
        XCTAssertEqual(appendHits.count, 1)
        XCTAssertEqual(appendHits.first?.excerpts.count, 2)

        // Third active share of the same URL, saved independently: a second entry keeps its excerpt.
        let third = ShareCaptureModel(
            input: ShareSaveInput(url: url, excerpt: "第三次摘录：独立保存", source: "合成专栏"),
            queue: queue,
            clock: SavedLinksFixedClock(date: clock.date.addingTimeInterval(240), timeZone: clock.timeZone),
            requestId: "33333333-3333-3333-3333-333333333333"
        )
        third.save()
        guard case .duplicatePrompt = third.phase else {
            XCTFail("Third active share must prompt again, got \(third.phase)")
            return
        }
        third.chooseSaveIndependently()
        guard case .saved = third.phase else {
            XCTFail("Choosing independent save should save the handoff, got \(third.phase)")
            return
        }
        _ = importer.drain(into: store)
        let afterIndependent = try store.fetchSavedLinks()
        XCTAssertEqual(afterIndependent.count, 2)
        XCTAssertEqual(afterIndependent.map(\.url), [url, url])
        XCTAssertTrue(afterIndependent.contains { $0.excerpts.map(\.text) == ["第三次摘录：独立保存"] })
        XCTAssertTrue(afterIndependent.contains { $0.excerpts.count == 2 })
        XCTAssertEqual(try store.searchSavedLinks(query: "独立保存").count, 1)
        XCTAssertEqual(try store.searchSavedLinks(query: "新的重点").count, 1)

        // Two active shares of the same URL queued before the app opens: the second prompts against
        // the pending handoff and merges only after an explicit append choice.
        let pendingURL = "https://example.local/pending?a=1"
        let pendingFirst = ShareCaptureModel(
            input: ShareSaveInput(url: pendingURL, excerpt: "排队摘录一", source: "排队站点"),
            queue: queue,
            clock: SavedLinksFixedClock(date: clock.date.addingTimeInterval(300), timeZone: clock.timeZone),
            requestId: "33333333-3333-3333-3333-333333333334"
        )
        pendingFirst.save()
        guard case .saved = pendingFirst.phase else {
            XCTFail("First pending share should save, got \(pendingFirst.phase)")
            return
        }
        let pendingSecond = ShareCaptureModel(
            input: ShareSaveInput(url: pendingURL, excerpt: "排队摘录二", source: "排队站点"),
            queue: queue,
            clock: SavedLinksFixedClock(date: clock.date.addingTimeInterval(360), timeZone: clock.timeZone),
            requestId: "33333333-3333-3333-3333-333333333335"
        )
        pendingSecond.save()
        guard case .duplicatePrompt = pendingSecond.phase else {
            XCTFail("Second pending share of the same URL must prompt, got \(pendingSecond.phase)")
            return
        }
        pendingSecond.chooseAppend()
        guard case .saved = pendingSecond.phase else {
            XCTFail("Appending to pending same-URL share should save, got \(pendingSecond.phase)")
            return
        }
        _ = importer.drain(into: store)
        let pendingHits = try store.searchSavedLinks(query: "排队摘录")
        XCTAssertEqual(pendingHits.count, 1)
        XCTAssertEqual(pendingHits.first?.excerpts.map(\.text), ["排队摘录一", "排队摘录二"])
    }

    // AC2: URLs that differ only in query parameters (or fragment) are not auto-merged and are
    // never rewritten or stripped.
    @MainActor
    func testAC2_DifferentQueryParamsAreNotAutoMergedAndOriginalQueryIsPreserved() throws {
        let clock = try fixedClock()
        let queue = ShareHandoffQueue(baseDirectory: makeQueueURL())
        let storeURL = makeStoreURL()
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let importer = SharedLinkImporter(queue: queue)
        let urlOne = "https://example.local/item?id=1&utm_source=share#sec"
        let urlTwo = "https://example.local/item?id=2&utm_source=share#sec"
        let urlThree = "https://example.local/item?id=1&utm_source=other#sec"
        let urlFour = "https://example.local/item"

        let samples: [(id: String, url: String, excerpt: String, offset: TimeInterval)] = [
            ("44444444-4444-4444-4444-444444444441", urlOne, "查询参数摘录一", 0),
            ("44444444-4444-4444-4444-444444444442", urlTwo, "查询参数摘录二", 30),
            ("44444444-4444-4444-4444-444444444443", urlThree, "查询参数摘录三", 60),
            ("44444444-4444-4444-4444-444444444444", urlFour, "无查询参数摘录", 90)
        ]
        for sample in samples {
            let model = ShareCaptureModel(
                input: ShareSaveInput(url: sample.url, excerpt: sample.excerpt, source: "查询站点"),
                queue: queue,
                clock: SavedLinksFixedClock(date: clock.date.addingTimeInterval(sample.offset), timeZone: clock.timeZone),
                requestId: sample.id
            )
            model.save()
            guard case .saved = model.phase else {
                XCTFail("Different query parameters must save without a duplicate prompt: \(sample.url) got \(model.phase)")
                return
            }
            _ = importer.drain(into: store)
        }

        let links = try store.fetchSavedLinks()
        XCTAssertEqual(links.count, 4)
        XCTAssertEqual(Set(links.map(\.url)), Set([urlOne, urlTwo, urlThree, urlFour]))
        XCTAssertEqual(try store.searchSavedLinks(query: "参数摘录二").map(\.url), [urlTwo])
        XCTAssertEqual(try store.searchSavedLinks(query: "utm_source=share").count, 2)
        XCTAssertEqual(try store.searchSavedLinks(query: "item?id=1").count, 2)
    }

    // Shared App Group container is reachable from the host app on the simulator.
    func testSharedAppGroupContainerIsAvailableToHostApp() throws {
        let base = try XCTUnwrap(
            ShareHandoffQueue.defaultBaseDirectory(),
            "App Group container group.local.personal.shared must be available"
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: base.deletingLastPathComponent().path))
        XCTAssertEqual(ShareHandoffQueue.appGroupIdentifier, "group.local.personal.shared")
    }

    // AC3: non-http(s) schemes are rejected by the extension without a receipt or handoff, and a
    // script-scheme handoff injected directly into the queue is rejected by the main app import
    // without creating a half entry.
    @MainActor
    func testAC3_ScriptAndNonHTTPSchemesAreRejectedWithoutReceiptOrHalfEntry() throws {
        let clock = try fixedClock()
        let queue = ShareHandoffQueue(baseDirectory: makeQueueURL())
        let storeURL = makeStoreURL()
        let rejectedURLs = [
            "javascript:alert(document.cookie)",
            "data:text/html,<h1>synthetic</h1>",
            "file:///tmp/synthetic.html",
            "ftp://example.local/synthetic.txt"
        ]
        for (index, url) in rejectedURLs.enumerated() {
            let model = ShareCaptureModel(
                input: ShareSaveInput(url: url, excerpt: "脚本摘录", source: "合成站点"),
                queue: queue,
                clock: clock,
                requestId: "55555555-5555-5555-5555-55555555555\(index)"
            )
            model.save()
            XCTAssertEqual(model.phase, .failed("只支持 http 和 https 链接，未保存"), "URL \(url) must be rejected")
            XCTAssertTrue(try queue.pendingFiles().isEmpty, "Rejected scheme must not write a handoff")
        }

        // Inject a handoff that bypassed extension validation (script scheme) directly into the inbox.
        let inbox = queue.inboxDirectory
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        let injectedId = "55555555-5555-5555-5555-555555555599"
        let injected = SharedLinkHandoff(
            requestId: injectedId,
            url: "javascript:alert(1)",
            excerpt: "注入脚本摘录",
            source: "注入站点",
            mode: .new,
            createdAt: clock.date
        )
        let encoder = JSONEncoder()
        try encoder.encode(injected).write(to: queue.fileURL(forRequestId: injectedId))

        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let importer = SharedLinkImporter(queue: queue)
        let summary = importer.drain(into: store)
        XCTAssertEqual(summary.rejectedItems, [injectedId])
        XCTAssertTrue(summary.importedRequestIds.isEmpty)
        XCTAssertEqual(try store.fetchSavedLinks().count, 0, "Rejected scheme must not create any entry")
        XCTAssertTrue(try queue.pendingFiles().isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: queue.rejectedDirectory.appendingPathComponent("\(injectedId).json").path))

        let reopened = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        XCTAssertEqual(try reopened.fetchSavedLinks().count, 0)
        XCTAssertTrue(try reopened.searchSavedLinks(query: "脚本摘录").isEmpty)
    }

    // AC3: sharing a URL without any selected text stores no excerpt and invents no summary;
    // the missing body is marked explicitly and the original link stays searchable.
    @MainActor
    func testAC3_URLWithoutExcerptGeneratesNoSummaryKeepsOriginalLinkAndMarksMissingBody() throws {
        let clock = try fixedClock()
        let queue = ShareHandoffQueue(baseDirectory: makeQueueURL())
        let storeURL = makeStoreURL()
        let url = "http://127.0.0.1:8765/synthetic/only-link?page=3&ref=share"
        let model = ShareCaptureModel(
            input: ShareSaveInput(url: url, excerpt: "   ", source: ""),
            queue: queue,
            clock: clock,
            requestId: "66666666-6666-6666-6666-666666666661"
        )
        model.save()
        guard case .saved = model.phase else {
            XCTFail("URL-only share should save, got \(model.phase)")
            return
        }
        XCTAssertEqual(model.excerptDisplayText, "未提供摘录")
        XCTAssertEqual(model.bodyNoticeText, "正文未取得，仅保留原链接")

        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let importer = SharedLinkImporter(queue: queue)
        let summary = importer.drain(into: store)
        XCTAssertEqual(summary.importedRequestIds, ["66666666-6666-6666-6666-666666666661"])

        let links = try store.fetchSavedLinks()
        XCTAssertEqual(links.count, 1)
        let link = try XCTUnwrap(links.first)
        XCTAssertEqual(link.url, url)
        XCTAssertEqual(link.source, "127.0.0.1:8765", "Source falls back to the URL host when no title is shared")
        XCTAssertTrue(link.excerpts.isEmpty, "No excerpt must not become a generated summary")
        XCTAssertEqual(link.excerptSummaryText, "未提供摘录")
        XCTAssertFalse(link.hasExcerpt)
        XCTAssertEqual(link.bodyNoticeText, "正文未取得，仅保留原链接")
        XCTAssertEqual(try store.searchSavedLinks(query: "only-link").count, 1)
        XCTAssertEqual(try store.searchSavedLinks(query: "127.0.0.1:8765").count, 1)
        XCTAssertTrue(try store.searchSavedLinks(query: "未提供摘录").isEmpty, "Marker text must not be stored as content")

        let reopened = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let restored = try XCTUnwrap(try reopened.fetchSavedLink(id: link.id))
        XCTAssertTrue(restored.excerpts.isEmpty)
        XCTAssertEqual(restored.url, url)
        XCTAssertEqual(restored.bodyNoticeText, "正文未取得，仅保留原链接")
    }

    // AC3: cancelling the share extension creates no handoff and no half entry, and finishing is
    // only reported after a successful save.
    @MainActor
    func testAC3_CancelCreatesNoHalfEntryAndFinishOnlyAfterSaved() throws {
        let clock = try fixedClock()
        let queue = ShareHandoffQueue(baseDirectory: makeQueueURL())
        let storeURL = makeStoreURL()
        var finishResults: [Bool] = []

        let cancelled = ShareCaptureModel(
            input: ShareSaveInput(url: "https://example.local/cancelled", excerpt: "取消摘录", source: "取消站点"),
            queue: queue,
            clock: clock,
            requestId: "77777777-7777-7777-7777-777777777771",
            onFinish: { finishResults.append($0) }
        )
        cancelled.cancel()
        XCTAssertEqual(finishResults, [false])
        cancelled.finish()
        XCTAssertEqual(finishResults, [false], "Finish must not report success before a saved receipt")
        XCTAssertTrue(try queue.pendingFiles().isEmpty, "Cancel must not leave a handoff file")

        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let importer = SharedLinkImporter(queue: queue)
        let summary = importer.drain(into: store)
        XCTAssertTrue(summary.importedRequestIds.isEmpty)
        XCTAssertEqual(try store.fetchSavedLinks().count, 0)
        let reopened = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        XCTAssertEqual(try reopened.fetchSavedLinks().count, 0)
    }

    // AC3: a failed handoff write reports failure (not success), leaves no partial file, and a
    // missing shared container also fails without a receipt.
    @MainActor
    func testAC3_HandoffFailureDoesNotReportSuccess() throws {
        let clock = try fixedClock()
        // Real filesystem failure: the queue base path is occupied by a regular file.
        let blockedBase = tempDir.appendingPathComponent("blocked-queue", isDirectory: true)
        try Data("not a directory".utf8).write(to: blockedBase)
        let failingQueue = ShareHandoffQueue(baseDirectory: blockedBase)
        var finishResults: [Bool] = []
        let model = ShareCaptureModel(
            input: ShareSaveInput(url: "https://example.local/fail-write?x=1", excerpt: "失败摘录", source: "失败站点"),
            queue: failingQueue,
            clock: clock,
            requestId: "88888888-8888-8888-8888-888888888881",
            onFinish: { finishResults.append($0) }
        )
        model.save()
        XCTAssertEqual(model.phase, .failed("未能存到本机，未保存任何内容，请重试"))
        if case .saved = model.phase {
            XCTFail("Failed handoff write must never report a saved receipt")
        }
        model.finish()
        XCTAssertTrue(finishResults.isEmpty)

        let store = try SQLiteTimelineStore(storageURL: makeStoreURL(), clock: clock)
        let importer = SharedLinkImporter(queue: failingQueue)
        let summary = importer.drain(into: store)
        XCTAssertTrue(summary.importedRequestIds.isEmpty)
        XCTAssertNotNil(summary.errorMessage)
        XCTAssertEqual(try store.fetchSavedLinks().count, 0)
        let reopened = try SQLiteTimelineStore(storageURL: tempDir.appendingPathComponent("personal.sqlite"), clock: clock)
        XCTAssertEqual(try reopened.fetchSavedLinks().count, 0)

        // No shared container at all: report failure, never success.
        let noContainer = ShareCaptureModel(
            input: ShareSaveInput(url: "https://example.local/no-container", excerpt: "无容器摘录", source: "站点"),
            queue: nil,
            clock: clock,
            requestId: "88888888-8888-8888-8888-888888888882"
        )
        noContainer.save()
        XCTAssertEqual(noContainer.phase, .failed("无法打开本机共享存储，未保存"))
    }

    // AC3: corrupted handoff files and a failed main-app import never report success or create a
    // half entry; a failed import stays pending for a later complete retry.
    @MainActor
    func testAC3_CorruptHandoffAndFailedImportDoNotCreateHalfEntryAndRetrySucceeds() throws {
        let clock = try fixedClock()
        let queue = ShareHandoffQueue(baseDirectory: makeQueueURL())
        let inbox = queue.inboxDirectory
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        let corruptName = "99999999-9999-9999-9999-999999999991.json"
        try Data("{\"requestId\":\"truncated".utf8).write(to: inbox.appendingPathComponent(corruptName))

        let model = ShareCaptureModel(
            input: ShareSaveInput(url: "https://example.local/retry?x=1", excerpt: "重试摘录", source: "重试站点"),
            queue: queue,
            clock: clock,
            requestId: "99999999-9999-9999-9999-999999999992"
        )
        model.save()
        guard case .saved = model.phase else {
            XCTFail("Expected saved handoff before import, got \(model.phase)")
            return
        }

        let storeURL = makeStoreURL()
        let realStore = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let flaky = FlakySavedLinksStore(underlying: realStore, failNextImports: 1)
        let importer = SharedLinkImporter(queue: queue)

        let failedDrain = importer.drain(into: flaky)
        XCTAssertEqual(failedDrain.rejectedItems, [corruptName])
        XCTAssertEqual(failedDrain.failedItems, ["99999999-9999-9999-9999-999999999992"])
        XCTAssertTrue(failedDrain.importedRequestIds.isEmpty)
        XCTAssertNotNil(failedDrain.errorMessage)
        XCTAssertEqual(try realStore.fetchSavedLinks().count, 0, "Failed import must not create a half entry")
        XCTAssertEqual(try queue.pendingFiles().count, 1, "Failed handoff stays pending for retry")

        let retryDrain = importer.drain(into: flaky)
        XCTAssertEqual(retryDrain.importedRequestIds, ["99999999-9999-9999-9999-999999999992"])
        XCTAssertNil(retryDrain.errorMessage)
        XCTAssertTrue(try queue.pendingFiles().isEmpty)
        let links = try realStore.fetchSavedLinks()
        XCTAssertEqual(links.count, 1)
        XCTAssertEqual(links.first?.excerpts.map(\.text), ["重试摘录"])

        // SQLite write-fault during import rolls back atomically: nothing on disk until a retry.
        let faultStoreURL = makeStoreURL("fault.sqlite")
        let faultStore = try SQLiteTimelineStore(
            storageURL: faultStoreURL,
            clock: clock,
            faultInjector: WriteFaultInjector(remainingFailures: 1)
        )
        let faultModel = ShareCaptureModel(
            input: ShareSaveInput(url: "https://example.local/fault?x=1", excerpt: "故障摘录", source: "故障站点"),
            queue: queue,
            clock: clock,
            requestId: "99999999-9999-9999-9999-999999999993"
        )
        faultModel.save()
        let faultDrain = importer.drain(into: faultStore)
        XCTAssertEqual(faultDrain.failedItems, ["99999999-9999-9999-9999-999999999993"])
        XCTAssertEqual(try faultStore.fetchSavedLinks().count, 0)
        XCTAssertEqual(try queue.pendingFiles().count, 1)

        let healthyStore = try SQLiteTimelineStore(storageURL: faultStoreURL, clock: clock)
        let recoveryDrain = importer.drain(into: healthyStore)
        XCTAssertEqual(recoveryDrain.importedRequestIds, ["99999999-9999-9999-9999-999999999993"])
        let recovered = try SQLiteTimelineStore(storageURL: faultStoreURL, clock: clock)
        XCTAssertEqual(try recovered.fetchSavedLinks().count, 1)
        XCTAssertEqual(try recovered.fetchSavedLinks().first?.excerpts.map(\.text), ["故障摘录"])
    }

    // A corrupt or unreadable duplicate index must fail the re-share visibly instead of silently
    // saving an independent entry without the duplicate prompt.
    @MainActor
    func testShareModel_UnreadableDuplicateIndexFailsInsteadOfSavingIndependent() throws {
        let clock = try fixedClock()
        let queue = ShareHandoffQueue(baseDirectory: makeQueueURL())
        try FileManager.default.createDirectory(at: queue.baseDirectory, withIntermediateDirectories: true)
        try Data("not-valid-index-json".utf8).write(to: queue.indexURL)

        let model = ShareCaptureModel(
            input: ShareSaveInput(
                url: "https://example.local/corrupt-index?x=1",
                excerpt: "损坏索引摘录",
                source: "索引站点"
            ),
            queue: queue,
            clock: clock,
            requestId: "dddddddd-dddd-dddd-dddd-dddddddddd01"
        )
        model.save()
        XCTAssertEqual(model.phase, .failed("无法确认已有收藏，未保存，请重试"))
        XCTAssertTrue(try queue.pendingFiles().isEmpty, "Lookup failure must not write a handoff")

        // A well-formed index with an unsupported version is also unreadable for lookup.
        let wrongVersionIndex = """
            {"version": 99, "links": [{"id": "x", "url": "https://example.local/old"}]}
            """
        try Data(wrongVersionIndex.utf8).write(to: queue.indexURL)
        let second = ShareCaptureModel(
            input: ShareSaveInput(
                url: "https://example.local/corrupt-index?x=2",
                excerpt: "版本不符索引摘录",
                source: "索引站点"
            ),
            queue: queue,
            clock: clock,
            requestId: "dddddddd-dddd-dddd-dddd-dddddddddd02"
        )
        second.save()
        XCTAssertEqual(second.phase, .failed("无法确认已有收藏，未保存，请重试"))
        XCTAssertTrue(try queue.pendingFiles().isEmpty)
    }

    // The duplicate index must be written durably before an inbox handoff is removed: when the
    // index write fails the handoff stays pending and is replayed on retry without duplicates.
    @MainActor
    func testDrain_IndexWriteFailureKeepsInboxPendingAndRetryReplaysWithoutDuplicates() throws {
        let clock = try fixedClock()
        let queue = ShareHandoffQueue(baseDirectory: makeQueueURL())
        let storeURL = makeStoreURL()
        let url = "https://example.local/index-write-failure?x=1"
        let requestId = "dddddddd-dddd-dddd-dddd-ddddddddddd1"

        let model = ShareCaptureModel(
            input: ShareSaveInput(url: url, excerpt: "索引写入失败摘录", source: "索引站点"),
            queue: queue,
            clock: clock,
            requestId: requestId
        )
        model.save()
        guard case .saved = model.phase else {
            XCTFail("Expected saved handoff, got \(model.phase)")
            return
        }

        // A real filesystem failure: the index path is occupied by a directory, so writing the
        // atomic index file fails.
        try FileManager.default.createDirectory(at: queue.indexURL, withIntermediateDirectories: true)

        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let importer = SharedLinkImporter(queue: queue)
        let failed = importer.drain(into: store)
        XCTAssertTrue(failed.importedRequestIds.isEmpty, "Import is not complete until the index is durable")
        XCTAssertEqual(failed.failedItems, [requestId])
        XCTAssertNotNil(failed.errorMessage)
        XCTAssertEqual(try store.fetchSavedLinks().count, 1, "Store commit is idempotent and already durable")
        XCTAssertEqual(
            try queue.pendingFiles().map(\.handoff?.requestId),
            [requestId],
            "Inbox handoff must stay pending when the index write fails"
        )

        // While the index is unreadable a re-share fails visibly instead of saving independently.
        let blockedReshare = ShareCaptureModel(
            input: ShareSaveInput(url: url, excerpt: "第二次摘录", source: "索引站点"),
            queue: queue,
            clock: clock,
            requestId: "dddddddd-dddd-dddd-dddd-ddddddddddd2"
        )
        blockedReshare.save()
        XCTAssertEqual(blockedReshare.phase, .failed("无法确认已有收藏，未保存，请重试"))

        // Repair the index path and retry: the pending handoff replays without a duplicate entry.
        try FileManager.default.removeItem(at: queue.indexURL)
        let retry = importer.drain(into: store)
        XCTAssertEqual(retry.replayedRequestIds, [requestId])
        XCTAssertTrue(retry.importedRequestIds.isEmpty)
        XCTAssertNil(retry.errorMessage)
        XCTAssertTrue(try queue.pendingFiles().isEmpty)
        XCTAssertEqual(try store.fetchSavedLinks().count, 1)
        XCTAssertEqual(try store.fetchSavedLinks().first?.excerpts.map(\.text), ["索引写入失败摘录"])
        XCTAssertEqual(try queue.knownLinks(excludingRequestId: nil).map(\.url), [url])

        // A new active re-share of the same URL is now detected from the durable index and prompts.
        let reshare = ShareCaptureModel(
            input: ShareSaveInput(url: url, excerpt: "第三次摘录", source: "索引站点"),
            queue: queue,
            clock: clock,
            requestId: "dddddddd-dddd-dddd-dddd-ddddddddddd3"
        )
        reshare.save()
        guard case .duplicatePrompt(let match) = reshare.phase else {
            XCTFail("Re-share after index repair must prompt, got \(reshare.phase)")
            return
        }
        XCTAssertEqual(match.url, url)
    }

    // Handoff protocol version is validated at the write boundary, on inbox decode and on store
    // import; unsupported versions are rejected without creating entries.
    @MainActor
    func testHandoffVersionMismatchIsRejectedByEnqueue() throws {
        let clock = try fixedClock()
        let queue = ShareHandoffQueue(baseDirectory: makeQueueURL())
        let wrong = SharedLinkHandoff(
            version: SharedLinkHandoff.currentVersion + 1,
            requestId: "dddddddd-dddd-dddd-dddd-dddddddddd10",
            url: "https://example.local/version?x=1",
            excerpt: "版本摘录",
            source: "版本站点",
            mode: .new,
            createdAt: clock.date
        )
        XCTAssertThrowsError(try queue.enqueue(wrong, savedAt: clock.date))
        XCTAssertTrue(try queue.pendingFiles().isEmpty)
    }

    @MainActor
    func testHandoffVersionMismatchInInboxIsRejectedByDrainAndStore() throws {
        let clock = try fixedClock()
        let queue = ShareHandoffQueue(baseDirectory: makeQueueURL())
        let inbox = queue.inboxDirectory
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        let wrongId = "dddddddd-dddd-dddd-dddd-dddddddddd11"
        let wrong = SharedLinkHandoff(
            version: SharedLinkHandoff.currentVersion + 1,
            requestId: wrongId,
            url: "https://example.local/version-injected?x=1",
            excerpt: "注入版本摘录",
            source: "版本站点",
            mode: .new,
            createdAt: clock.date
        )
        let encoder = JSONEncoder()
        try encoder.encode(wrong).write(to: queue.fileURL(forRequestId: wrongId))

        let store = try SQLiteTimelineStore(storageURL: makeStoreURL(), clock: clock)
        let summary = SharedLinkImporter(queue: queue).drain(into: store)
        XCTAssertEqual(summary.rejectedItems, ["\(wrongId).json"])
        XCTAssertTrue(summary.importedRequestIds.isEmpty)
        XCTAssertEqual(try store.fetchSavedLinks().count, 0)
        XCTAssertTrue(try queue.pendingFiles().isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: queue.rejectedDirectory.appendingPathComponent("\(wrongId).json").path))

        let directStore = try SQLiteTimelineStore(storageURL: makeStoreURL("direct.sqlite"), clock: clock)
        XCTAssertThrowsError(try directStore.importSharedLink(wrong))
        XCTAssertEqual(try directStore.fetchSavedLinks().count, 0)
    }

    // Free exploration with a different synthetic site, query parameters, Unicode excerpt and a
    // different reopen time zone.
    @MainActor
    func testFreeExploration_DifferentSyntheticSiteUnicodeExcerptReopenInAnotherTimeZone() throws {
        let shanghai = try fixedClock(identifier: "Asia/Shanghai")
        let newYork = try fixedClock(identifier: "America/New_York")
        let queue = ShareHandoffQueue(baseDirectory: makeQueueURL())
        let storeURL = makeStoreURL()
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: shanghai)
        let importer = SharedLinkImporter(queue: queue)
        let zhURL = "http://127.0.0.1:8765/synthetic/field-guide?lang=zh&ref=note#part-2"
        let enURL = "http://127.0.0.1:8765/synthetic/field-guide?lang=en&ref=note#part-2"
        let excerpt = "自由探索：周六在地铁上读到的一段合成摘录，含标点「引号」与数字 42。"

        let first = ShareCaptureModel(
            input: ShareSaveInput(url: zhURL, excerpt: excerpt, source: "合成站点 127.0.0.1:8765"),
            queue: queue,
            clock: shanghai,
            requestId: "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaa1"
        )
        first.save()
        guard case .saved = first.phase else {
            XCTFail("Expected saved, got \(first.phase)")
            return
        }
        _ = importer.drain(into: store)

        let second = ShareCaptureModel(
            input: ShareSaveInput(url: enURL, excerpt: "English synthetic note without CJK", source: "Synthetic Site"),
            queue: queue,
            clock: SavedLinksFixedClock(date: shanghai.date.addingTimeInterval(20), timeZone: shanghai.timeZone),
            requestId: "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaa2"
        )
        second.save()
        guard case .saved = second.phase else {
            XCTFail("Different query must not prompt: \(second.phase)")
            return
        }
        _ = importer.drain(into: store)

        let appended = ShareCaptureModel(
            input: ShareSaveInput(url: zhURL, excerpt: "补充摘录：离线也能找到。", source: "合成站点 127.0.0.1:8765"),
            queue: queue,
            clock: SavedLinksFixedClock(date: shanghai.date.addingTimeInterval(40), timeZone: shanghai.timeZone),
            requestId: "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaa3"
        )
        appended.save()
        guard case .duplicatePrompt = appended.phase else {
            XCTFail("Same URL must prompt on active re-share, got \(appended.phase)")
            return
        }
        appended.chooseAppend()
        guard case .saved = appended.phase else {
            XCTFail("Expected saved after append choice, got \(appended.phase)")
            return
        }
        _ = importer.drain(into: store)

        let reopened = try SQLiteTimelineStore(storageURL: storeURL, clock: newYork)
        XCTAssertEqual(try reopened.searchSavedLinks(query: "「引号」").count, 1)
        XCTAssertEqual(try reopened.searchSavedLinks(query: "ENGLISH SYNTHETIC").count, 1)
        XCTAssertEqual(try reopened.searchSavedLinks(query: "离线也能").count, 1)
        XCTAssertEqual(try reopened.searchSavedLinks(query: "lang=zh").count, 1)
        XCTAssertEqual(try reopened.searchSavedLinks(query: "field-guide").count, 2)
        let zhLink = try XCTUnwrap(try reopened.searchSavedLinks(query: "补充摘录").first)
        XCTAssertEqual(zhLink.url, zhURL)
        XCTAssertEqual(zhLink.excerpts.map(\.text), [excerpt, "补充摘录：离线也能找到。"])
        XCTAssertEqual(zhLink.source, "合成站点 127.0.0.1:8765")
        XCTAssertEqual(zhLink.bodyNoticeText, "正文未取得，仅保留原链接")
        let enLink = try XCTUnwrap(try reopened.searchSavedLinks(query: "English synthetic").first)
        XCTAssertEqual(enLink.url, enURL)
        XCTAssertEqual(enLink.source, "Synthetic Site")
    }

    // Migration: an archive created before PA-12 (PA-01/PA-04 schema, no saved-link tables) gains
    // the saved-link tables on open; old entries stay readable and searchable and new shares work.
    @MainActor
    func testMigration_PriorArchiveWithoutSavedLinkTablesOpensAndSupportsSavedLinks() throws {
        let clock = try fixedClock()
        let storeURL = makeStoreURL("legacy.sqlite")
        let nowMs = Int64(clock.date.timeIntervalSince1970 * 1000.0)
        try makeLegacyArchiveWithoutSavedLinks(at: storeURL, nowMs: nowMs)

        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let entries = try store.fetchEntries()
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.rawText, "旧版原文：迁移前的合成记录")

        // Existing capture behavior still works alongside saved links.
        let receipt = try store.saveCapture(rawText: "迁移后新写入的原文", requestId: "legacy-new-entry")
        XCTAssertEqual(receipt.entry.receiptStatus, .savedLocally)
        XCTAssertEqual(try store.fetchEntries().count, 2)

        let queue = ShareHandoffQueue(baseDirectory: makeQueueURL())
        let model = ShareCaptureModel(
            input: ShareSaveInput(url: "https://example.local/migrated?x=1", excerpt: "迁移后的分享摘录", source: "迁移站点"),
            queue: queue,
            clock: clock,
            requestId: "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbb1"
        )
        model.save()
        guard case .saved = model.phase else {
            XCTFail("Expected saved handoff, got \(model.phase)")
            return
        }
        let importer = SharedLinkImporter(queue: queue)
        let summary = importer.drain(into: store)
        XCTAssertEqual(summary.importedRequestIds, ["bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbb1"])

        let reopened = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        XCTAssertEqual(try reopened.fetchEntries().count, 2)
        XCTAssertEqual(try reopened.searchSavedLinks(query: "迁移后的分享").count, 1)
        XCTAssertEqual(try reopened.searchSavedLinks(query: "迁移后的分享").first?.url, "https://example.local/migrated?x=1")
    }

    // Schema compatibility: an archive created by the first PA-12 build, whose saved_links table
    // still had the NOT NULL DEFAULT 'unavailable' body_status column, opens under the simplified
    // schema, keeps its links readable and accepts new imports.
    @MainActor
    func testMigration_PriorSavedLinkArchiveWithBodyStatusColumnStillOpensAndImports() throws {
        let clock = try fixedClock()
        let storeURL = makeStoreURL("prior-pa12.sqlite")
        let nowMs = Int64(clock.date.timeIntervalSince1970 * 1000.0)
        try makePriorSavedLinkArchive(at: storeURL, nowMs: nowMs)

        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let existing = try store.fetchSavedLinks()
        XCTAssertEqual(existing.count, 1)
        XCTAssertEqual(existing.first?.url, "https://example.local/prior?x=1")
        XCTAssertEqual(existing.first?.bodyNoticeText, "正文未取得，仅保留原链接")
        XCTAssertEqual(existing.first?.excerpts.map(\.text), ["旧版收藏摘录"])

        let handoff = SharedLinkHandoff(
            requestId: "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee1",
            url: "https://example.local/after-migration?x=2",
            excerpt: "迁移后的新收藏摘录",
            source: "迁移站点",
            mode: .new,
            createdAt: clock.date
        )
        let outcome = try store.importSharedLink(handoff)
        XCTAssertFalse(outcome.wasReplay)
        XCTAssertEqual(try store.fetchSavedLinks().count, 2)
        XCTAssertEqual(try store.searchSavedLinks(query: "旧版收藏").count, 1)
        XCTAssertEqual(try store.searchSavedLinks(query: "迁移后的新收藏").count, 1)

        let reopened = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        XCTAssertEqual(try reopened.fetchSavedLinks().count, 2)
    }

    private func makePriorSavedLinkArchive(at url: URL, nowMs: Int64) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil), SQLITE_OK)
        defer { sqlite3_close(db) }
        let ddl = """
            PRAGMA journal_mode = WAL;
            CREATE TABLE saved_links (
                id TEXT PRIMARY KEY NOT NULL,
                url TEXT NOT NULL,
                source TEXT NOT NULL,
                body_status TEXT NOT NULL DEFAULT 'unavailable',
                received_at_ms INTEGER NOT NULL,
                imported_at_ms INTEGER NOT NULL,
                seq INTEGER NOT NULL,
                CHECK (length(trim(url)) > 0),
                CHECK (body_status IN ('unavailable'))
            );
            CREATE TABLE saved_link_excerpts (
                id TEXT PRIMARY KEY NOT NULL,
                link_id TEXT NOT NULL REFERENCES saved_links(id),
                request_id TEXT NOT NULL,
                text TEXT NOT NULL,
                received_at_ms INTEGER NOT NULL,
                seq INTEGER NOT NULL,
                CHECK (length(trim(text)) > 0)
            );
            CREATE TABLE saved_link_requests (
                request_id TEXT PRIMARY KEY NOT NULL,
                link_id TEXT NOT NULL REFERENCES saved_links(id),
                mode TEXT NOT NULL,
                imported_at_ms INTEGER NOT NULL
            );
            INSERT INTO saved_links (id, url, source, body_status, received_at_ms, imported_at_ms, seq)
            VALUES ('00000000-0000-4000-8000-000000000101', 'https://example.local/prior?x=1', '旧版站点', 'unavailable', \(nowMs), \(nowMs), 1);
            INSERT INTO saved_link_excerpts (id, link_id, request_id, text, received_at_ms, seq)
            VALUES ('00000000-0000-4000-8000-000000000102', '00000000-0000-4000-8000-000000000101', 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee0', '旧版收藏摘录', \(nowMs), 1);
            INSERT INTO saved_link_requests (request_id, link_id, mode, imported_at_ms)
            VALUES ('eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee0', '00000000-0000-4000-8000-000000000101', 'new', \(nowMs));
            """
        XCTAssertEqual(sqlite3_exec(db, ddl, nil, nil, nil), SQLITE_OK)
    }

    private func makeLegacyArchiveWithoutSavedLinks(at url: URL, nowMs: Int64) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil), SQLITE_OK)
        defer { sqlite3_close(db) }
        let ddl = """
            PRAGMA journal_mode = WAL;
            CREATE TABLE captures (
                id TEXT PRIMARY KEY NOT NULL,
                request_id TEXT NOT NULL UNIQUE,
                raw_text TEXT NOT NULL,
                occurred_at_ms INTEGER NOT NULL,
                original_tz_id TEXT NOT NULL,
                original_utc_offset_s INTEGER NOT NULL,
                received_at_ms INTEGER NOT NULL
            );
            CREATE TABLE events (
                id TEXT PRIMARY KEY NOT NULL,
                capture_id TEXT NOT NULL REFERENCES captures(id),
                summary TEXT NOT NULL,
                occurred_at_ms INTEGER NOT NULL,
                original_tz_id TEXT NOT NULL,
                original_utc_offset_s INTEGER NOT NULL,
                received_at_ms INTEGER NOT NULL,
                seq INTEGER NOT NULL
            );
            CREATE TABLE receipts (
                id TEXT PRIMARY KEY NOT NULL,
                capture_id TEXT NOT NULL REFERENCES captures(id),
                event_id TEXT NOT NULL REFERENCES events(id),
                request_id TEXT NOT NULL,
                status TEXT NOT NULL,
                saved_at_ms INTEGER NOT NULL
            );
            INSERT INTO captures VALUES ('00000000-0000-0000-0000-000000000001', 'legacy-req-1', '旧版原文：迁移前的合成记录', \(nowMs), 'Asia/Shanghai', 28800, \(nowMs));
            INSERT INTO events VALUES ('00000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-000000000001', '旧版原文', \(nowMs), 'Asia/Shanghai', 28800, \(nowMs), 1);
            INSERT INTO receipts VALUES ('00000000-0000-0000-0000-000000000003', '00000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000002', 'legacy-req-1', 'saved_locally', \(nowMs));
            """
        XCTAssertEqual(sqlite3_exec(db, ddl, nil, nil, nil), SQLITE_OK)
    }

    // Main app view model: opening the collection drains pending handoffs, reports the local
    // import, and filters offline by excerpt, source and URL; store failure is reported.
    @MainActor
    func testSavedLinksViewModel_LoadImportsPendingAndFiltersOfflineByExcerptSourceAndURL() throws {
        let clock = try fixedClock()
        let queue = ShareHandoffQueue(baseDirectory: makeQueueURL())
        let storeURL = makeStoreURL()
        let first = ShareCaptureModel(
            input: ShareSaveInput(
                url: "https://example.local/alpha?page=1",
                excerpt: "第一段摘录：地铁上读到的合成笔记",
                source: "合成研究站"
            ),
            queue: queue,
            clock: clock,
            requestId: "cccccccc-cccc-cccc-cccc-ccccccccccc1"
        )
        first.save()
        let second = ShareCaptureModel(
            input: ShareSaveInput(
                url: "https://example.local/beta?page=2",
                excerpt: "Second synthetic excerpt about coffee",
                source: "Synthetic Site B"
            ),
            queue: queue,
            clock: SavedLinksFixedClock(date: clock.date.addingTimeInterval(60), timeZone: clock.timeZone),
            requestId: "cccccccc-cccc-cccc-cccc-ccccccccccc2"
        )
        second.save()
        guard case .saved = first.phase, case .saved = second.phase else {
            XCTFail("Both handoffs should save")
            return
        }

        let vm = SavedLinksViewModel(
            storeFactory: { try SQLiteTimelineStore(storageURL: storeURL, clock: clock) },
            queue: queue
        )
        XCTAssertTrue(vm.loadLinks())
        XCTAssertNil(vm.errorMessage)
        XCTAssertEqual(vm.links.count, 2)
        XCTAssertEqual(vm.results.count, 2)
        XCTAssertEqual(vm.importNotice, "已导入 2 条分享")
        XCTAssertEqual(vm.lastDrainSummary?.importedRequestIds.count, 2)
        XCTAssertTrue(try queue.pendingFiles().isEmpty)

        vm.searchText = "地铁上读到"
        XCTAssertEqual(vm.results.map(\.url), ["https://example.local/alpha?page=1"])
        vm.searchText = "synthetic site b"
        XCTAssertEqual(vm.results.map(\.url), ["https://example.local/beta?page=2"])
        vm.searchText = "page=2"
        XCTAssertEqual(vm.results.map(\.url), ["https://example.local/beta?page=2"])
        vm.searchText = "不存在的词"
        XCTAssertTrue(vm.results.isEmpty)
        vm.searchText = "   "
        XCTAssertEqual(vm.results.count, 2)
        XCTAssertNotNil(vm.link(id: try XCTUnwrap(vm.links.first?.id)))

        // Reopening the view model loads the persisted collection without re-importing.
        let reopened = SavedLinksViewModel(
            storeFactory: { try SQLiteTimelineStore(storageURL: storeURL, clock: clock) },
            queue: queue
        )
        XCTAssertTrue(reopened.loadLinks())
        XCTAssertEqual(reopened.links.count, 2)
        XCTAssertNil(reopened.importNotice)
    }

    @MainActor
    func testSavedLinksViewModel_StoreAndQueueFailuresAreReportedWithoutCrashing() throws {
        let clock = try fixedClock()
        let failingStoreVM = SavedLinksViewModel(
            storeFactory: { throw TimelineStoreError.storageUnavailable("Simulated store failure") },
            queue: nil
        )
        XCTAssertFalse(failingStoreVM.loadLinks())
        XCTAssertEqual(failingStoreVM.errorMessage, "无法打开本机档案，请重试")
        XCTAssertTrue(failingStoreVM.links.isEmpty)

        // Queue path blocked by a regular file: collection still loads, import failure is reported.
        let storeURL = makeStoreURL()
        let blockedBase = tempDir.appendingPathComponent("blocked-vm-queue", isDirectory: true)
        try Data("not a directory".utf8).write(to: blockedBase)
        let blockedQueue = ShareHandoffQueue(baseDirectory: blockedBase)
        let vm = SavedLinksViewModel(
            storeFactory: { try SQLiteTimelineStore(storageURL: storeURL, clock: clock) },
            queue: blockedQueue
        )
        XCTAssertTrue(vm.loadLinks())
        XCTAssertNotNil(vm.errorMessage)
        XCTAssertTrue(vm.links.isEmpty)
    }

    // Extension input parsing: Safari's preprocessing plist supplies URL, title and selected text;
    // no selection yields no excerpt (no generated summary); script schemes are rejected; plain
    // text shares keep the user's text.
    func testShareExtensionPayload_SafariSelectionTextShareAndSchemeRules() throws {
        let plist: [String: Any] = [
            ShareExtensionPayload.preprocessingResultsKey: [
                "title": " 合成页面标题 ",
                "url": "https://example.local/page?x=1&y=2",
                "selection": " 用户选中的摘录文字 "
            ]
        ]
        let hint = try XCTUnwrap(ShareExtensionPayload.page(fromPreprocessingPlist: plist))
        XCTAssertEqual(hint.title, "合成页面标题")
        XCTAssertEqual(hint.url, "https://example.local/page?x=1&y=2")
        XCTAssertEqual(hint.selection, "用户选中的摘录文字")
        XCTAssertNil(ShareExtensionPayload.page(fromPreprocessingPlist: ["CFBundleName": "Other"]))

        var payload = ShareExtensionPayload(
            attachmentURLs: ["https://example.local/page?x=1&y=2"],
            textPieces: ["合成页面标题"]
        )
        payload.mergePage(hint)
        let safariInput = try payload.resolvedInput()
        XCTAssertEqual(safariInput.url, "https://example.local/page?x=1&y=2")
        XCTAssertEqual(safariInput.excerpt, "用户选中的摘录文字")
        XCTAssertEqual(safariInput.source, "合成页面标题")

        // Page with no selected text: the page title is not promoted to an excerpt or summary.
        var noSelection = ShareExtensionPayload(
            attachmentURLs: ["https://example.local/only-link?page=3"],
            textPieces: ["只有链接的页面标题"]
        )
        noSelection.mergePage(SharePageHint(title: "只有链接的页面标题", url: "https://example.local/only-link?page=3", selection: nil))
        let urlOnlyInput = try noSelection.resolvedInput()
        XCTAssertEqual(urlOnlyInput.url, "https://example.local/only-link?page=3")
        XCTAssertEqual(urlOnlyInput.excerpt, "")
        XCTAssertEqual(urlOnlyInput.source, "只有链接的页面标题")

        // No title at all: source stays empty so the model falls back to the URL host.
        let noTitle = ShareExtensionPayload(attachmentURLs: ["https://example.local/no-title"])
        let noTitleInput = try noTitle.resolvedInput()
        XCTAssertEqual(noTitleInput.excerpt, "")
        XCTAssertEqual(noTitleInput.source, "")

        // Text share from another app: the URL piece is dropped from the excerpt, user text kept.
        let textShare = ShareExtensionPayload(
            attachmentURLs: ["https://example.local/shared-text"],
            textPieces: [" 第一段用户文字 ", "https://example.local/shared-text", "第二段用户文字"]
        )
        let textInput = try textShare.resolvedInput()
        XCTAssertEqual(textInput.url, "https://example.local/shared-text")
        XCTAssertEqual(textInput.excerpt, "第一段用户文字\n\n第二段用户文字")

        // Missing URL and non-http(s) schemes are rejected.
        XCTAssertThrowsError(try ShareExtensionPayload().resolvedInput()) { error in
            XCTAssertEqual(error as? ShareHandoffError, .emptyURL)
        }
        let scriptAttachment = ShareExtensionPayload(attachmentURLs: ["javascript:alert(1)"], textPieces: ["脚本"])
        XCTAssertThrowsError(try scriptAttachment.resolvedInput()) { error in
            XCTAssertEqual(error as? ShareHandoffError, .unsupportedScheme("javascript:alert(1)"))
        }
        let scriptPage = ShareExtensionPayload(pageURL: "data:text/html,<h1>x</h1>", pageTitle: "脚本页", selection: "x")
        XCTAssertThrowsError(try scriptPage.resolvedInput()) { error in
            XCTAssertEqual(error as? ShareHandoffError, .unsupportedScheme("data:text/html,<h1>x</h1>"))
        }
    }
}
