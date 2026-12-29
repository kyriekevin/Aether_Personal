import XCTest
import SQLite3
import PersonalCore
@testable import Personal

private struct SpendAskFixedClock: TimelineClock {
    let date: Date
    let timeZone: TimeZone

    func now() -> Date { date }
    func currentTimeZone() -> TimeZone { timeZone }
}

private final class StubSpendAskIntentChannel: SpendAskIntentChannel, @unchecked Sendable {
    let channelVersion: String
    let isAvailable: Bool
    private let handler: @Sendable (SpendAskIntentRequest) async throws -> SpendAskIntentResponse

    init(
        channelVersion: String = "stub-ask-v1",
        isAvailable: Bool = true,
        handler: @escaping @Sendable (SpendAskIntentRequest) async throws -> SpendAskIntentResponse
    ) {
        self.channelVersion = channelVersion
        self.isAvailable = isAvailable
        self.handler = handler
    }

    func parseIntent(_ request: SpendAskIntentRequest) async throws -> SpendAskIntentResponse {
        try await handler(request)
    }
}

final class SpendAskTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("personal-pa15-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    private func makeShanghaiDate(
        year: Int = 2026,
        month: Int = 12,
        day: Int = 23,
        hour: Int = 12,
        minute: Int = 34
    ) throws -> (Date, TimeZone) {
        let tz = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        var comps = DateComponents()
        comps.calendar = Calendar(identifier: .gregorian)
        comps.timeZone = tz
        comps.year = year
        comps.month = month
        comps.day = day
        comps.hour = hour
        comps.minute = minute
        return (try XCTUnwrap(comps.date), tz)
    }

    private func makeFinancePackage(
        sourceInstance: String = "spaces-mcp/0.8.0/kapi-pa15",
        spaceId: String = "finance-pa15",
        spaceName: String = "支付与财富（PA-15合成）",
        observedAt: String = "2026-12-23T04:34:00Z",
        entries: [(id: String, title: String, values: [String: PackageValue], status: String, phase: String)]
    ) throws -> SpacePackage {
        var entriesJSON: [PackageValue] = []
        var fpEntryValues: [PackageValue] = []

        let sortedItems = entries.sorted { $0.id < $1.id }
        for item in sortedItems {
            let fp = spaceSHA256Hex("\(sourceInstance)|\(spaceId)|\(item.id)|\(item.title)|\(PackageValue.object(item.values).canonicalJSONString())|\(observedAt)")
            entriesJSON.append(.object([
                "id": .string(item.id),
                "space_id": .string(spaceId),
                "category_key": .string("expense"),
                "title": .string(item.title),
                "status": .string(item.status),
                "phase": .string(item.phase),
                "values": .object(item.values),
                "created": .string(observedAt),
                "updated": .string(observedAt),
                "fingerprint": .string(fp),
                "observed_at": .string(observedAt)
            ]))
            fpEntryValues.append(.object([
                "category_key": .string("expense"),
                "created": .string(observedAt),
                "fingerprint": .string(fp),
                "id": .string(item.id),
                "phase": .string(item.phase),
                "space_id": .string(spaceId),
                "status": .string(item.status),
                "title": .string(item.title),
                "updated": .string(observedAt),
                "values": .object(item.values)
            ]))
        }

        let fpPayload = PackageValue.object([
            "entry_count": .int(Int64(sortedItems.count)),
            "entries": .array(fpEntryValues),
            "observed_at": .string(observedAt),
            "source_instance": .string(sourceInstance),
            "space_id": .string(spaceId)
        ])
        let contentFP = spaceSHA256Hex(fpPayload.canonicalJSONString())

        let root = PackageValue.object([
            "package_version": .int(1),
            "kind": .string(SpacePackage.expectedKind),
            "source_instance": .string(sourceInstance),
            "space": .object(["id": .string(spaceId), "name": .string(spaceName)]),
            "observed_at": .string(observedAt),
            "scope": .object([
                "complete": .bool(true),
                "categories": .array([
                    .object([
                        "space_id": .string(spaceId),
                        "category_key": .string("expense"),
                        "category_name": .string("消费明细"),
                        "kind": .string("business"),
                        "fields": .array([
                            .string("amount"),
                            .string("category"),
                            .string("currency"),
                            .string("date"),
                            .string("evidence_ref"),
                            .string("payer"),
                            .string("record_status"),
                            .string("reimbursement_role"),
                            .string("original_expense_id"),
                            .string("tags")
                        ])
                    ])
                ])
            ]),
            "entry_count": .int(Int64(sortedItems.count)),
            "content_fingerprint": .string(contentFP),
            "entries": .array(entriesJSON)
        ])

        return try SpacePackageValidator.parse(Data(root.canonicalJSONString().utf8))
    }

    private func makeAC1Package(
        sourceInstance: String = "spaces-mcp/0.8.0/kapi-pa15",
        spaceId: String = "finance-pa15",
        observedAt: String = "2026-12-23T04:34:00Z"
    ) throws -> SpacePackage {
        try makeFinancePackage(
            sourceInstance: sourceInstance,
            spaceId: spaceId,
            observedAt: observedAt,
            entries: [
                (
                    id: "exp-sun-90",
                    title: "上周日晚餐秘密店",
                    values: [
                        "date": .string("2026-12-20"),
                        "amount": .int(90),
                        "currency": .string("CNY"),
                        "category": .string("餐饮"),
                        "evidence_ref": .string("kapi:2026-12-20#sun-90")
                    ],
                    status: "已核",
                    phase: "done"
                ),
                (
                    id: "exp-mon-20",
                    title: "周一早餐铺",
                    values: [
                        "date": .string("2026-12-21"),
                        "amount": .int(20),
                        "currency": .string("CNY"),
                        "category": .string("餐饮"),
                        "evidence_ref": .string("kapi:2026-12-21#mon-20")
                    ],
                    status: "已核",
                    phase: "done"
                ),
                (
                    id: "exp-tue-30",
                    title: "周二午饭食堂",
                    values: [
                        "date": .string("2026-12-22"),
                        "amount": .int(30),
                        "currency": .string("CNY"),
                        "category": .string("餐饮"),
                        "evidence_ref": .string("kapi:2026-12-22#tue-30")
                    ],
                    status: "已核",
                    phase: "done"
                )
            ]
        )
    }

    // MARK: - Slice 0 & AC1: Monday 00:00 Window, Single Result Set, 0 New Spend Rows, Question-Only Payload

    func testSlice0_RedGreen_CitedVoucherSumMatchesAnswerTotalExactly() throws {
        let (now, tz) = try makeShanghaiDate(year: 2026, month: 12, day: 23, hour: 12, minute: 34)
        let storeURL = tempDir.appendingPathComponent("slice0.sqlite")
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: SpendAskFixedClock(date: now, timeZone: tz))
        _ = try store.applyPackage(try makeAC1Package())

        let window = try XCTUnwrap(
            SpendAskResolvedWindow.resolve(kind: .thisWeek, referenceDate: now, timeZone: tz)
        )
        XCTAssertEqual(window.startDayISO, "2026-12-21")
        XCTAssertEqual(window.endDayExclusiveISO, "2026-12-28")

        let record = SpendAskEngine.evaluate(
            question: "本周花了多少",
            requestId: "req-slice0",
            window: window,
            channelVersion: "test-v1",
            sourceEntries: try store.fetchSpendSourceEntries(),
            referenceDate: now,
            timeZone: tz
        )

        let cny = try XCTUnwrap(record.summary(forCurrency: "CNY"))
        let citedSumCents = cny.citations.reduce(0) { $0 + $1.effectiveAmountCents }
        XCTAssertEqual(
            cny.effectiveTotalCents,
            citedSumCents,
            "引用合计与答案不同：答案 \(cny.effectiveTotalCents) 分 vs 引用合计 \(citedSumCents) 分"
        )
        XCTAssertEqual(cny.effectiveTotalCents, 5000)
        XCTAssertEqual(cny.citedRowCount, 2)
        XCTAssertEqual(Set(cny.citations.map(\.entryId)), Set(["exp-mon-20", "exp-tue-30"]))
    }

    @MainActor
    func testAC1_TwoPhrasingsZeroNewRowsAndStrictlySanitizedQuestionOnlyPayload() async throws {
        let (now, tz) = try makeShanghaiDate(year: 2026, month: 12, day: 23, hour: 12, minute: 34)
        let clock = SpendAskFixedClock(date: now, timeZone: tz)
        let storeURL = tempDir.appendingPathComponent("ac1.sqlite")
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        _ = try store.applyPackage(try makeAC1Package())

        let initialEntriesCount = try store.fetchEntries().count
        let initialLocalResultsCount = try store.fetchAllLocalResults().count
        let initialSourceEntriesCount = try store.fetchSpendSourceEntries().count

        let channel = StubSpendAskIntentChannel { request in
            let resolution: SpendAskIntentResolution
            if request.question.contains("本周") || request.question.contains("这周") {
                resolution = .resolved(metric: .spendTotal, windowKind: .thisWeek)
            } else {
                resolution = .unsupported(reason: "未识别")
            }
            return SpendAskIntentResponse(
                channelVersion: "stub-ask-v1",
                requestId: request.requestId,
                resolution: resolution
            )
        }

        let vm = SpendAskViewModel(store: store, channel: channel, clock: clock)
        let rawR1 = await vm.submitQuestion("本周花了多少")
        let rawR2 = await vm.submitQuestion("这周一共消费多少")
        let r1 = try XCTUnwrap(rawR1)
        let r2 = try XCTUnwrap(rawR2)

        // Both phrasings yield exact 50.00 CNY and 2 cited rows (Monday 20 & Tuesday 30; Sunday 90 excluded).
        for rec in [r1, r2] {
            XCTAssertEqual(rec.status, .answered)
            XCTAssertTrue(rec.areAllCurrencyTotalsConsistentWithCitations)
            let cny = try XCTUnwrap(rec.summary(forCurrency: "CNY"))
            XCTAssertEqual(cny.effectiveTotalCents, 5000)
            XCTAssertEqual(cny.formattedTotal, "¥50.00")
            XCTAssertEqual(cny.citedRowCount, 2)
            XCTAssertEqual(Set(cny.citations.map(\.entryId)), Set(["exp-mon-20", "exp-tue-30"]))
        }

        // Asking a spend question MUST NOT create any new timeline capture, local result, or spend row.
        XCTAssertEqual(try store.fetchEntries().count, initialEntriesCount)
        XCTAssertEqual(try store.fetchAllLocalResults().count, initialLocalResultsCount)
        XCTAssertEqual(try store.fetchSpendSourceEntries().count, initialSourceEntriesCount)

        // Inspect outbound model payload: ONLY question string + local anchor, NEVER transactions/amounts/merchants/spaces.
        XCTAssertEqual(vm.outboundRequestCount, 2)
        let outbound = try XCTUnwrap(vm.lastOutboundRequest)
        let encoded = try JSONEncoder().encode(outbound)
        let jsonObject = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )
        XCTAssertEqual(
            Set(jsonObject.keys),
            Set(["protocolVersion", "requestId", "question", "referenceLocalDay", "timeZoneId"]),
            "Outbound intent payload must carry ONLY the 5 constrained question/anchor keys"
        )
        XCTAssertEqual(jsonObject["question"] as? String, "这周一共消费多少")
        XCTAssertEqual(jsonObject["referenceLocalDay"] as? String, "2026-12-23")
        XCTAssertEqual(jsonObject["timeZoneId"] as? String, "Asia/Shanghai")
        let payloadJSON = String(decoding: encoded, as: UTF8.self)
        for forbidden in ["周一早餐铺", "周二午饭食堂", "上周日晚餐秘密店", "exp-mon-20", "exp-tue-30", "finance-pa15", "kapi:2026-12-21", "5000"] {
            XCTAssertFalse(payloadJSON.contains(forbidden), "Outbound intent payload must NEVER contain \(forbidden)")
        }
    }

    // MARK: - AC2: Missing-Day Coverage, Ambiguous-Date Clarification, Empty Data Non-Zero, No Free-Form SQL

    @MainActor
    func testAC2_MissingDayCoverageAmbiguousClarificationEmptyDataNonZeroAndSQLRejected() async throws {
        // Anchor: Saturday 2026-12-26 Asia/Shanghai -> elapsed days in thisWeek = Mon 21..Sat 26 (6 days).
        // Imported rows exist only on Mon 21 & Tue 22 -> 4 missing days!
        let (now, tz) = try makeShanghaiDate(year: 2026, month: 12, day: 26, hour: 12, minute: 34)
        let clock = SpendAskFixedClock(date: now, timeZone: tz)
        let storeURL = tempDir.appendingPathComponent("ac2.sqlite")
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        _ = try store.applyPackage(try makeAC1Package())

        // Even a buggy channel that tries to guess `.thisWeek` for "最近花了多少" MUST be forced to clarify first!
        let guessingChannel = StubSpendAskIntentChannel { request in
            if request.question.contains("最近") || request.question.contains("这几天") {
                return SpendAskIntentResponse(
                    channelVersion: "stub-guessing-v1",
                    requestId: request.requestId,
                    resolution: .resolved(metric: .spendTotal, windowKind: .thisWeek)
                )
            }
            if request.question.contains("本周") {
                return SpendAskIntentResponse(
                    channelVersion: "stub-guessing-v1",
                    requestId: request.requestId,
                    resolution: .resolved(metric: .spendTotal, windowKind: .thisWeek)
                )
            }
            if request.question.contains("本月") {
                return SpendAskIntentResponse(
                    channelVersion: "stub-guessing-v1",
                    requestId: request.requestId,
                    resolution: .resolved(metric: .spendTotal, windowKind: .thisMonth)
                )
            }
            return SpendAskIntentResponse(
                channelVersion: "stub-guessing-v1",
                requestId: request.requestId,
                resolution: .resolved(
                    metric: .spendTotal,
                    windowKind: .customRange,
                    customStartDayISO: "2026-11-01",
                    customEndDayInclusiveISO: "2026-11-07"
                )
            )
        }

        let vm = SpendAskViewModel(store: store, channel: guessingChannel, clock: clock)

        // 1. Ambiguous time question ("最近花了多少") MUST prompt clarification FIRST, persisting 0 answers.
        let ambiguousResult = await vm.submitQuestion("最近花了多少")
        XCTAssertNil(ambiguousResult)
        let clarification = try XCTUnwrap(vm.pendingClarification)
        XCTAssertTrue(clarification.prompt.contains("时间范围不明确"))
        XCTAssertEqual(clarification.options.map(\.windowKind), [.thisWeek, .lastWeek, .thisMonth])
        XCTAssertEqual(try store.fetchSpendAskRecords().count, 0)

        // Selecting explicit option ("本周") computes the answer + missing-day coverage notice.
        let thisWeekOption = try XCTUnwrap(clarification.options.first { $0.windowKind == .thisWeek })
        let clarifiedRecord = try XCTUnwrap(vm.selectClarificationOption(thisWeekOption))
        XCTAssertNil(vm.pendingClarification)
        let coverage = try XCTUnwrap(clarifiedRecord.coverage)
        XCTAssertEqual(coverage.windowImportedStartDayISO, "2026-12-21")
        XCTAssertEqual(coverage.windowImportedEndDayISO, "2026-12-22")
        XCTAssertEqual(coverage.distinctImportedDaysInWindow, 2)
        XCTAssertEqual(coverage.expectedElapsedDaysInWindow, 6)
        XCTAssertEqual(coverage.missingDayCount, 4)
        XCTAssertTrue(coverage.disclosureText.contains("已导入范围：2026-12-21 至 2026-12-22"))
        XCTAssertTrue(coverage.gapNoticeText?.contains("缺少 4 天") == true)

        // 2. Empty window (2026-11-01..2026-11-07) -> status `.emptyNoData`, NEVER falsely reports 0.00!
        let rawEmptyWindowRec = await vm.submitQuestion("2026年11月第一周花了多少")
        let emptyWindowRec = try XCTUnwrap(rawEmptyWindowRec)
        XCTAssertEqual(emptyWindowRec.status, .emptyNoData)
        XCTAssertTrue(emptyWindowRec.currencyTotals.isEmpty, "Empty data must NOT fabricate a ¥0.00 currency total")
        XCTAssertFalse(emptyWindowRec.canExpandCitations)
        XCTAssertTrue(emptyWindowRec.coverage?.disclosureText.contains("暂无已导入流水") == true)

        // 3. Free-form SQL injection attempt MUST be rejected without querying or persisting.
        let countBeforeSQL = try store.fetchSpendAskRecords().count
        let sqlAttempt = await vm.submitQuestion("SELECT SUM(amount) FROM space_entries")
        XCTAssertNil(sqlAttempt)
        XCTAssertTrue(vm.errorMessage?.contains("SQL") == true)
        XCTAssertEqual(try store.fetchSpendAskRecords().count, countBeforeSQL)

        // 4. Completely empty store -> `.emptyNoData`, never 0.00.
        let emptyStoreURL = tempDir.appendingPathComponent("ac2-empty.sqlite")
        let emptyStore = try SQLiteTimelineStore(storageURL: emptyStoreURL, clock: clock)
        let emptyVM = SpendAskViewModel(store: emptyStore, channel: UnavailableSpendAskIntentChannel(), clock: clock)
        let emptyManual = try XCTUnwrap(emptyVM.runManualWindow(kind: .thisWeek, questionOverride: "本周花了多少"))
        XCTAssertEqual(emptyManual.status, .emptyNoData)
        XCTAssertTrue(emptyManual.currencyTotals.isEmpty)
        XCTAssertTrue(emptyManual.coverage?.disclosureText.contains("暂无已导入流水") == true)
    }

    // MARK: - Free-Exploration Counterexample: Multi-Currency, Refund Netting, Reimbursement & Exclusions

    func testCounterexample_MultiCurrencyRefundNettingReimbursementAndExclusions() throws {
        // Anchor: Saturday 2026-12-26 Asia/Shanghai (thisWeek = 2026-12-21 ..< 2026-12-28).
        let (now, tz) = try makeShanghaiDate(year: 2026, month: 12, day: 26, hour: 12, minute: 34)
        let storeURL = tempDir.appendingPathComponent("counterexample.sqlite")
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: SpendAskFixedClock(date: now, timeZone: tz))

        let pkg = try makeFinancePackage(entries: [
            // Included CNY actual: +88.50
            (
                id: "cx-dinner",
                title: "周三晚饭",
                values: [
                    "date": .string("2026-12-23"),
                    "amount": .string("88.50"),
                    "currency": .string("CNY"),
                    "category": .string("餐饮"),
                    "evidence_ref": .string("kapi:cx#1")
                ],
                status: "已核",
                phase: "done"
            ),
            // Included CNY merchant refund: -15.50
            (
                id: "cx-refund",
                title: "饮料退款",
                values: [
                    "date": .string("2026-12-24"),
                    "amount": .string("-15.50"),
                    "currency": .string("CNY"),
                    "category": .string("餐饮"),
                    "evidence_ref": .string("kapi:cx#2")
                ],
                status: "已核",
                phase: "done"
            ),
            // Verified reimbursable original (excluded): 200.00
            (
                id: "cx-reimb-orig",
                title: "出差高铁票原单",
                values: [
                    "date": .string("2026-12-24"),
                    "amount": .int(200),
                    "currency": .string("CNY"),
                    "category": .string("交通"),
                    "tags": .array([.string("部分报销")]),
                    "evidence_ref": .string("kapi:cx#3")
                ],
                status: "已核",
                phase: "done"
            ),
            // Paired reimbursement delta (included): +30.00
            (
                id: "cx-reimb-diff",
                title: "出差报销差额",
                values: [
                    "date": .string("2026-12-24"),
                    "amount": .int(30),
                    "currency": .string("CNY"),
                    "category": .string("交通"),
                    "reimbursement_role": .string("reimbursement_diff"),
                    "original_expense_id": .string("cx-reimb-orig"),
                    "evidence_ref": .string("kapi:cx#4")
                ],
                status: "已核",
                phase: "done"
            ),
            // Excluded: other payer 120.00
            (
                id: "cx-other-payer",
                title: "朋友请客聚餐",
                values: [
                    "date": .string("2026-12-25"),
                    "amount": .int(120),
                    "currency": .string("CNY"),
                    "category": .string("餐饮"),
                    "payer": .string("朋友"),
                    "evidence_ref": .string("kapi:cx#5")
                ],
                status: "已核",
                phase: "done"
            ),
            // Excluded: void 99.00
            (
                id: "cx-void",
                title: "已作废订单",
                values: [
                    "date": .string("2026-12-25"),
                    "amount": .int(99),
                    "currency": .string("CNY"),
                    "category": .string("购物"),
                    "record_status": .string("void"),
                    "evidence_ref": .string("kapi:cx#6")
                ],
                status: "作废",
                phase: "done"
            ),
            // Needs review: missing voucher 45.00
            (
                id: "cx-no-voucher",
                title: "无凭证记录",
                values: [
                    "date": .string("2026-12-25"),
                    "amount": .int(45),
                    "currency": .string("CNY"),
                    "category": .string("餐饮")
                ],
                status: "已核",
                phase: "done"
            ),
            // Separate currency USD: $12.50 (MUST NOT be added to CNY!)
            (
                id: "cx-usd",
                title: "云端同步工具",
                values: [
                    "date": .string("2026-12-26"),
                    "amount": .string("12.50"),
                    "currency": .string("USD"),
                    "category": .string("软件"),
                    "evidence_ref": .string("kapi:cx#7")
                ],
                status: "已核",
                phase: "done"
            )
        ])
        _ = try store.applyPackage(pkg)

        let window = try XCTUnwrap(SpendAskResolvedWindow.resolve(kind: .thisWeek, referenceDate: now, timeZone: tz))
        let record = SpendAskEngine.evaluate(
            question: "本周花了多少",
            requestId: "req-cx",
            window: window,
            channelVersion: "manual-local-v1",
            sourceEntries: try store.fetchSpendSourceEntries(),
            referenceDate: now,
            timeZone: tz
        )

        // Independent hand calculation:
        // CNY = 88.50 - 15.50 + 30.00 = 103.00 (10300 cents), 3 citations.
        // USD = 12.50 (1250 cents), 1 citation.
        // Excluded = 3 (reimb orig, other payer, void); NeedsReview = 1 (no voucher).
        XCTAssertEqual(record.status, .answered)
        XCTAssertEqual(record.currencyTotals.map(\.currency), ["CNY", "USD"])
        XCTAssertTrue(record.areAllCurrencyTotalsConsistentWithCitations)

        let cny = try XCTUnwrap(record.summary(forCurrency: "CNY"))
        XCTAssertEqual(cny.effectiveTotalCents, 10300)
        XCTAssertEqual(cny.formattedTotal, "¥103.00")
        XCTAssertEqual(cny.citedRowCount, 3)
        XCTAssertEqual(Set(cny.citations.map(\.entryId)), Set(["cx-dinner", "cx-refund", "cx-reimb-diff"]))

        let usd = try XCTUnwrap(record.summary(forCurrency: "USD"))
        XCTAssertEqual(usd.effectiveTotalCents, 1250)
        XCTAssertEqual(usd.formattedTotal, "$12.50")
        XCTAssertEqual(usd.citedRowCount, 1)
        XCTAssertEqual(usd.citations.map(\.entryId), ["cx-usd"])

        let cov = try XCTUnwrap(record.coverage)
        XCTAssertEqual(cov.excludedNonActualCountInWindow, 3)
        XCTAssertEqual(cov.needsReviewCountInWindow, 1)
    }

    // MARK: - AC3: Persistence, Cold Restart, Source Revocation, Refresh Drop & Privacy Wipe Zero Leak

    @MainActor
    func testAC3_ColdRestartSourceRevocationRefreshDropAndPrivacyWipeLeakZeroAmountsOrTitles() throws {
        let (now, tz) = try makeShanghaiDate(year: 2026, month: 12, day: 23, hour: 12, minute: 34)
        let clock = SpendAskFixedClock(date: now, timeZone: tz)
        let storeURL = tempDir.appendingPathComponent("ac3-revocation.sqlite")

        // 1. Seed source, evaluate and persist ask record.
        let pkg = try makeAC1Package()
        let store1 = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        _ = try store1.applyPackage(pkg)

        let vm1 = SpendAskViewModel(store: store1, channel: UnavailableSpendAskIntentChannel(), clock: clock)
        let saved = try XCTUnwrap(vm1.runManualWindow(kind: .thisWeek, questionOverride: "本周花了多少"))
        XCTAssertEqual(saved.status, .answered)
        XCTAssertTrue(vm1.toggleExpandCitations(for: saved.id))
        XCTAssertTrue(vm1.isExpanded(saved.id))

        // 2. Cold restart BEFORE revocation -> answer and 2 citations survive intact.
        let store2 = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let vm2 = SpendAskViewModel(store: store2, channel: UnavailableSpendAskIntentChannel(), clock: clock)
        XCTAssertTrue(vm2.reload())
        let reloadedBeforeRevoke = try XCTUnwrap(vm2.records.first { $0.id == saved.id })
        XCTAssertEqual(reloadedBeforeRevoke.status, .answered)
        XCTAssertEqual(reloadedBeforeRevoke.summary(forCurrency: "CNY")?.effectiveTotalCents, 5000)
        XCTAssertEqual(reloadedBeforeRevoke.totalCitedRowCount, 2)
        XCTAssertTrue(vm2.toggleExpandCitations(for: saved.id))

        // 3. Revoke the referenced source -> immediately invalidated in SQLite AND in memory after reload.
        try store2.revokeSource(id: pkg.sourceId)
        XCTAssertTrue(vm2.reload())

        let afterRevoke = try XCTUnwrap(vm2.records.first { $0.id == saved.id })
        XCTAssertEqual(afterRevoke.status, .invalidatedSourceRevoked)
        XCTAssertTrue(afterRevoke.isInvalidated)
        XCTAssertTrue(afterRevoke.currencyTotals.isEmpty)
        XCTAssertTrue(afterRevoke.allCitations.isEmpty)
        XCTAssertNil(afterRevoke.coverage)
        XCTAssertTrue(afterRevoke.referencedSourceIds.isEmpty)
        XCTAssertFalse(afterRevoke.canExpandCitations)
        XCTAssertFalse(vm2.isExpanded(saved.id))
        // Attempting to expand an invalidated record MUST be refused!
        XCTAssertFalse(vm2.toggleExpandCitations(for: saved.id))

        // 4. Cold restart AFTER revocation + direct SQLite inspection -> ZERO leaked amounts or merchant titles!
        let store3 = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)
        let persistedAfterRestart = try XCTUnwrap(try store3.fetchSpendAskRecord(id: saved.id))
        XCTAssertEqual(persistedAfterRestart.status, .invalidatedSourceRevoked)
        XCTAssertTrue(persistedAfterRestart.currencyTotals.isEmpty)
        XCTAssertTrue(persistedAfterRestart.allCitations.isEmpty)
        try assertNoLeakedStringsInSpendAskTables(
            at: storeURL,
            forbidden: ["周一早餐铺", "周二午饭食堂", "5000", "2000", "3000", "exp-mon-20", "exp-tue-30", "kapi:2026-12-21"]
        )

        // 5. Metadata-only personal archive export NEVER includes amounts, titles, or citations!
        let exportPayload = try store3.encodePersonalArchiveExportJSON()
        let exportText = String(decoding: exportPayload.data, as: UTF8.self)
        XCTAssertEqual(exportPayload.archive.spendAskMetadata.count, 1)
        XCTAssertEqual(exportPayload.archive.spendAskMetadata.first?.status, "invalidated_source_revoked")
        for forbidden in ["周一早餐铺", "周二午饭食堂", "5000", "exp-mon-20", "kapi:2026-12-21"] {
            XCTAssertFalse(exportText.contains(forbidden), "Export must NEVER leak \(forbidden)")
        }
    }

    @MainActor
    func testAC3_SourceRefreshDroppingCitedEntryAndPrivacyWipesInvalidateAndClearSafely() throws {
        let (now, tz) = try makeShanghaiDate(year: 2026, month: 12, day: 23, hour: 12, minute: 34)
        let clock = SpendAskFixedClock(date: now, timeZone: tz)
        let storeURL = tempDir.appendingPathComponent("ac3-refresh-privacy.sqlite")
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)

        let pkg1 = try makeAC1Package(observedAt: "2026-12-23T04:34:00Z")
        _ = try store.applyPackage(pkg1)

        let vm = SpendAskViewModel(store: store, channel: UnavailableSpendAskIntentChannel(), clock: clock)
        let rec1 = try XCTUnwrap(vm.runManualWindow(kind: .thisWeek, questionOverride: "本周花了多少"))
        XCTAssertEqual(rec1.status, .answered)

        // Replace source with a newer snapshot that drops `exp-tue-30` -> rec1 MUST immediately invalidate!
        let pkgNarrowed = try makeFinancePackage(
            sourceInstance: pkg1.sourceInstance,
            spaceId: pkg1.spaceId,
            observedAt: "2026-12-23T05:00:00Z",
            entries: [
                (
                    id: "exp-mon-20",
                    title: "周一早餐铺",
                    values: [
                        "date": .string("2026-12-21"),
                        "amount": .int(20),
                        "currency": .string("CNY"),
                        "category": .string("餐饮"),
                        "evidence_ref": .string("kapi:2026-12-21#mon-20")
                    ],
                    status: "已核",
                    phase: "done"
                )
            ]
        )
        _ = try store.applyPackage(pkgNarrowed)
        XCTAssertTrue(vm.reload())
        let rec1AfterRefresh = try XCTUnwrap(vm.records.first { $0.id == rec1.id })
        XCTAssertEqual(rec1AfterRefresh.status, .invalidatedSourceRevoked)
        XCTAssertTrue(rec1AfterRefresh.allCitations.isEmpty)

        // Ask again under narrowed source -> 20.00 CNY, 1 citation.
        let rec2 = try XCTUnwrap(vm.runManualWindow(kind: .thisWeek, questionOverride: "更新后再问本周"))
        XCTAssertEqual(rec2.status, .answered)
        XCTAssertEqual(rec2.summary(forCurrency: "CNY")?.effectiveTotalCents, 2000)

        // Privacy `.importedSourcesAndCaches` wipe invalidates rec2 and wipes all totals/refs while keeping metadata.
        let previewImported = try store.previewDeletion(scope: .importedSourcesAndCaches)
        XCTAssertTrue(previewImported.preservedSummary.contains("消费提问元数据"))
        _ = try store.confirmDeletion(scope: .importedSourcesAndCaches)
        vm.resetAfterPrivacyWipe()
        let rec2AfterImportedWipe = try XCTUnwrap(vm.records.first { $0.id == rec2.id })
        XCTAssertEqual(rec2AfterImportedWipe.status, .invalidatedSourceRevoked)
        XCTAssertTrue(rec2AfterImportedWipe.currencyTotals.isEmpty)
        try assertNoLeakedStringsInSpendAskTables(at: storeURL, forbidden: ["周一早餐铺", "2000", "exp-mon-20"])

        // Privacy `.ownPersonalData` wipe cleanly deletes spend_ask_source_refs and spend_ask_records (FK-safe).
        _ = try store.confirmDeletion(scope: .ownPersonalData)
        vm.resetAfterPrivacyWipe()
        XCTAssertTrue(vm.records.isEmpty)
        XCTAssertTrue(try store.fetchSpendAskRecords().isEmpty)
    }

    // MARK: - Fault Injection Rollback, Idempotent Retry & Default Unavailable Channel Zero-Outbound

    @MainActor
    func testFaultInjectionRollbackRetryAndDefaultUnavailableChannelZeroOutbound() async throws {
        let (now, tz) = try makeShanghaiDate(year: 2026, month: 12, day: 23, hour: 12, minute: 34)
        let clock = SpendAskFixedClock(date: now, timeZone: tz)
        let faultInjector = WriteFaultInjector()
        let storeURL = tempDir.appendingPathComponent("fault-retry.sqlite")
        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock, faultInjector: faultInjector)
        _ = try store.applyPackage(try makeAC1Package())

        // Default production channel makes ZERO outbound calls and exposes manual window fallback.
        let vm = SpendAskViewModel(store: store, channel: UnavailableSpendAskIntentChannel(), clock: clock)
        XCTAssertFalse(vm.isChannelAvailable)
        let unavailableResult = await vm.submitQuestion("本周花了多少")
        XCTAssertNil(unavailableResult)
        XCTAssertEqual(vm.outboundRequestCount, 0)
        XCTAssertNil(vm.lastOutboundRequest)
        XCTAssertTrue(vm.manualFallbackPrompt?.contains("零网络外发") == true)

        // Arm write fault on persist -> transaction rolls back cleanly with 0 rows, retry succeeds idempotently.
        faultInjector.armNextFailure(count: 1)
        let failed = vm.runManualWindow(kind: .thisWeek, questionOverride: "本周花了多少", requestId: "req-retry-1")
        XCTAssertNil(failed)
        XCTAssertTrue(vm.canRetryEvaluation)
        XCTAssertTrue(try store.fetchSpendAskRecords().isEmpty)

        let retried = try XCTUnwrap(vm.retryLastEvaluation())
        XCTAssertEqual(retried.requestId, "req-retry-1")
        XCTAssertEqual(retried.summary(forCurrency: "CNY")?.effectiveTotalCents, 5000)
        XCTAssertFalse(vm.canRetryEvaluation)
        XCTAssertEqual(try store.fetchSpendAskRecords().count, 1)

        // Replaying the same requestId is idempotent (no duplicate row).
        let replayed = try store.saveSpendAskRecord(retried)
        XCTAssertEqual(replayed.id, retried.id)
        XCTAssertEqual(try store.fetchSpendAskRecords().count, 1)
    }

    func testLegacyArchiveMigrationOpensWithoutAlteringExistingEntries() throws {
        let (now, tz) = try makeShanghaiDate(year: 2026, month: 12, day: 23, hour: 12, minute: 34)
        let legacyURL = tempDir.appendingPathComponent("legacy-pre-pa15.sqlite")

        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(legacyURL.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil), SQLITE_OK)
        defer { if let db { sqlite3_close(db) } }
        let ddl = legacyDiskSchemaSQL(nullableOccurredAt: true, includesSpaceTables: true, includesVersionHistory: true)
        XCTAssertEqual(sqlite3_exec(db, ddl, nil, nil, nil), SQLITE_OK)
        let nowMs = Int64((now.timeIntervalSince1970 * 1000.0).rounded())
        let capId = UUID().uuidString
        let evtId = UUID().uuidString
        let verId = UUID().uuidString
        let recId = UUID().uuidString
        let seedSQL = """
            INSERT INTO captures (id, request_id, raw_text, occurred_at_ms, original_tz_id, original_utc_offset_s, received_at_ms)
            VALUES ('\(capId)', 'legacy-req-1', '旧版原文保留', \(nowMs), 'Asia/Shanghai', 28800, \(nowMs));
            INSERT INTO events (id, capture_id, summary, occurred_at_ms, original_tz_id, original_utc_offset_s, received_at_ms, seq, current_version)
            VALUES ('\(evtId)', '\(capId)', '旧版原文保留', \(nowMs), 'Asia/Shanghai', 28800, \(nowMs), 1, 1);
            INSERT INTO event_versions (id, event_id, version_number, occurred_at_ms, original_tz_id, original_utc_offset_s, date_precision, occurred_day, created_at_ms)
            VALUES ('\(verId)', '\(evtId)', 1, \(nowMs), 'Asia/Shanghai', 28800, 'instant', '2026-12-23', \(nowMs));
            INSERT INTO receipts (id, capture_id, event_id, request_id, status, saved_at_ms)
            VALUES ('\(recId)', '\(capId)', '\(evtId)', 'legacy-req-1', 'saved_locally', \(nowMs));
            """
        XCTAssertEqual(sqlite3_exec(db, seedSQL, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        db = nil

        let reopened = try SQLiteTimelineStore(
            storageURL: legacyURL,
            clock: SpendAskFixedClock(date: now, timeZone: tz)
        )
        let entries = try reopened.fetchEntries()
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.rawText, "旧版原文保留")
        XCTAssertTrue(try reopened.fetchSpendAskRecords().isEmpty)
        let inv = try reopened.fetchPrivacyInventory()
        XCTAssertTrue(inv.unregisteredSQLiteTables.isEmpty)
    }

    // MARK: - Raw SQLite Leak Inspection Helper

    private func assertNoLeakedStringsInSpendAskTables(at storeURL: URL, forbidden: [String]) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(storeURL.path, &db, SQLITE_OPEN_READONLY, nil), SQLITE_OK)
        defer { if let db { sqlite3_close(db) } }

        var stmt: OpaquePointer?
        XCTAssertEqual(
            sqlite3_prepare_v2(
                db,
                "SELECT currency_totals_json, coverage_json, invalidation_reason FROM spend_ask_records;",
                -1,
                &stmt,
                nil
            ),
            SQLITE_OK
        )
        defer { sqlite3_finalize(stmt) }
        while sqlite3_step(stmt) == SQLITE_ROW {
            XCTAssertEqual(sqlite3_column_type(stmt, 0), SQLITE_NULL, "Revoked currency_totals_json MUST be SQL NULL")
            XCTAssertEqual(sqlite3_column_type(stmt, 1), SQLITE_NULL, "Revoked coverage_json MUST be SQL NULL")
            if let reasonPtr = sqlite3_column_text(stmt, 2) {
                let reason = String(cString: reasonPtr)
                for needle in forbidden {
                    XCTAssertFalse(reason.contains(needle), "invalidation_reason must not leak \(needle)")
                }
            }
        }

        var refStmt: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM spend_ask_source_refs;", -1, &refStmt, nil), SQLITE_OK)
        defer { sqlite3_finalize(refStmt) }
        XCTAssertEqual(sqlite3_step(refStmt), SQLITE_ROW)
        XCTAssertEqual(sqlite3_column_int64(refStmt, 0), 0, "Revoked spend_ask_source_refs MUST be empty")
    }
}
