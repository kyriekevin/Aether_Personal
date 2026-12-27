import XCTest
import Foundation
import SQLite3
import PersonalCore

private struct SpendTestClock: TimelineClock {
    let date: Date
    let timeZone: TimeZone

    func now() -> Date { date }
    func currentTimeZone() -> TimeZone { timeZone }
}

final class SpendReconciliationTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("personal-pa10-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    private func makeClock() throws -> SpendTestClock {
        let tz = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        var comps = DateComponents()
        comps.calendar = Calendar(identifier: .gregorian)
        comps.timeZone = tz
        comps.year = 2026
        comps.month = 12
        comps.day = 26
        comps.hour = 12
        comps.minute = 34
        return SpendTestClock(date: try XCTUnwrap(comps.date), timeZone: tz)
    }

    private func makeStore(name: String = "spend.sqlite") throws -> SQLiteTimelineStore {
        let url = tempDir.appendingPathComponent(name)
        return try SQLiteTimelineStore(storageURL: url, clock: try makeClock())
    }

    private func makeFinancePackage(
        sourceInstance: String = "spaces-mcp/0.8.0/kapi-synth",
        spaceId: String = "finance",
        spaceName: String = "支付与财富",
        observedAt: String = "2026-12-26T04:34:00Z",
        expenseEntries: [(id: String, title: String, status: String, phase: String, values: [String: PackageValue])],
        budgetEntries: [(id: String, title: String, status: String, phase: String, values: [String: PackageValue])] = []
    ) throws -> SpacePackage {
        let data = try makeFinancePackageData(
            sourceInstance: sourceInstance,
            spaceId: spaceId,
            spaceName: spaceName,
            observedAt: observedAt,
            expenseEntries: expenseEntries,
            budgetEntries: budgetEntries
        )
        return try SpacePackageValidator.parse(data)
    }

    private func makeFinancePackageData(
        sourceInstance: String = "spaces-mcp/0.8.0/kapi-synth",
        spaceId: String = "finance",
        spaceName: String = "支付与财富",
        observedAt: String = "2026-12-26T04:34:00Z",
        expenseEntries: [(id: String, title: String, status: String, phase: String, values: [String: PackageValue])],
        budgetEntries: [(id: String, title: String, status: String, phase: String, values: [String: PackageValue])] = []
    ) throws -> Data {
        let expenseFields = Array(Set(expenseEntries.flatMap { $0.values.keys })).sorted()
        let budgetFields = Array(Set(budgetEntries.flatMap { $0.values.keys })).sorted()

        var categoriesJSON: [PackageValue] = []
        if !expenseEntries.isEmpty {
            categoriesJSON.append(.object([
                "space_id": .string(spaceId),
                "category_key": .string("expense"),
                "category_name": .string("消费明细"),
                "kind": .string("business"),
                "fields": .array(expenseFields.map { .string($0) })
            ]))
        }
        if !budgetEntries.isEmpty {
            categoriesJSON.append(.object([
                "space_id": .string(spaceId),
                "category_key": .string("budget"),
                "category_name": .string("分类预算"),
                "kind": .string("business"),
                "fields": .array(budgetFields.map { .string($0) })
            ]))
        }

        struct RawEntry {
            let id: String
            let categoryKey: String
            let title: String
            let status: String
            let phase: String
            let values: [String: PackageValue]
            let fingerprint: String
        }

        var rawEntries: [RawEntry] = []
        for item in expenseEntries {
            let fp = spaceSHA256Hex("expense|\(item.id)|\(item.title)|\(PackageValue.object(item.values).canonicalJSONString())")
            rawEntries.append(RawEntry(
                id: item.id,
                categoryKey: "expense",
                title: item.title,
                status: item.status,
                phase: item.phase,
                values: item.values,
                fingerprint: fp
            ))
        }
        for item in budgetEntries {
            let fp = spaceSHA256Hex("budget|\(item.id)|\(item.title)|\(PackageValue.object(item.values).canonicalJSONString())")
            rawEntries.append(RawEntry(
                id: item.id,
                categoryKey: "budget",
                title: item.title,
                status: item.status,
                phase: item.phase,
                values: item.values,
                fingerprint: fp
            ))
        }

        let sortedEntries = rawEntries.sorted { $0.id < $1.id }
        let fpEntryValues: [PackageValue] = sortedEntries.map { entry in
            .object([
                "category_key": .string(entry.categoryKey),
                "created": .string(observedAt),
                "fingerprint": .string(entry.fingerprint),
                "id": .string(entry.id),
                "phase": .string(entry.phase),
                "space_id": .string(spaceId),
                "status": .string(entry.status),
                "title": .string(entry.title),
                "updated": .string(observedAt),
                "values": .object(entry.values)
            ])
        }
        let fpPayload = PackageValue.object([
            "entry_count": .int(Int64(sortedEntries.count)),
            "entries": .array(fpEntryValues),
            "observed_at": .string(observedAt),
            "source_instance": .string(sourceInstance),
            "space_id": .string(spaceId)
        ])
        let contentFP = spaceSHA256Hex(fpPayload.canonicalJSONString())

        let entriesJSON: [PackageValue] = rawEntries.map { entry in
            .object([
                "id": .string(entry.id),
                "space_id": .string(spaceId),
                "category_key": .string(entry.categoryKey),
                "title": .string(entry.title),
                "status": .string(entry.status),
                "phase": .string(entry.phase),
                "values": .object(entry.values),
                "created": .string(observedAt),
                "updated": .string(observedAt),
                "fingerprint": .string(entry.fingerprint),
                "observed_at": .string(observedAt)
            ])
        }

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
                "categories": .array(categoriesJSON)
            ]),
            "entry_count": .int(Int64(rawEntries.count)),
            "content_fingerprint": .string(contentFP),
            "entries": .array(entriesJSON)
        ])
        return Data(root.canonicalJSONString().utf8)
    }

    private func confirmExpenseCandidate(
        in store: SQLiteTimelineStore,
        rawText: String,
        amountCents: Int,
        key: String
    ) throws -> LocalResult {
        let capture = try store.saveCapture(rawText: rawText, requestId: "cap-\(key)").entry
        let added = try store.addLocalResults(
            entryId: capture.id,
            drafts: [LocalResultDraft(kind: .expenseCandidate(amountCents: amountCents))],
            requestId: "add-\(key)"
        )
        let suggested = try XCTUnwrap(added.results.first)
        return try XCTUnwrap(
            store.confirmLocalResults(
                entryId: capture.id,
                items: [LocalResultGuard(suggested)],
                requestId: "cfm-\(key)"
            ).confirmedResults.first
        )
    }

    // MARK: - Slice 0 RED -> GREEN

    func testSlice0_RedGreen_LinkedCandidateAndBudgetRollupMustNotDoubleCountLunch() throws {
        let store = try makeStore()
        let pkg = try makeFinancePackage(
            expenseEntries: [
                (
                    id: "exp-lunch-286",
                    title: "周六午饭",
                    status: "已核",
                    phase: "done",
                    values: [
                        "date": .string("2026-12-26"),
                        "amount": .int(286),
                        "currency": .string("CNY"),
                        "category": .string("餐饮"),
                        "evidence_ref": .string("kapi:2026-12-26#lunch-1")
                    ]
                )
            ],
            budgetEntries: [
                (
                    id: "bud-dining",
                    title: "餐饮预算",
                    status: "active",
                    phase: "doing",
                    values: [
                        "category": .string("餐饮"),
                        "spent": .int(286),
                        "tx_count": .int(1),
                        "currency": .string("CNY")
                    ]
                )
            ]
        )
        _ = try store.applyPackage(pkg)

        let confirmed = try confirmExpenseCandidate(
            in: store,
            rawText: "午饭我付了 286，另喝一杯冰美式",
            amountCents: 28_600,
            key: "slice0"
        )

        _ = try store.linkExpenseCandidate(
            localResultId: confirmed.id,
            sourceId: pkg.sourceId,
            sourceEntryId: "exp-lunch-286"
        )

        let snapshot = SpendReconciliationEngine.reconcile(
            sourceEntries: try store.fetchSpendSourceEntries(),
            localEntries: try store.fetchEntries(),
            localResults: try store.fetchAllLocalResults(),
            links: try store.fetchSpendCandidateLinks()
        )

        let cny = try XCTUnwrap(snapshot.summary(forCurrency: "CNY"))
        XCTAssertEqual(
            cny.effectiveActualCents,
            28_600,
            "Linked lunch candidate + budget rollup must NOT double-count ¥286.00"
        )
        XCTAssertEqual(snapshot.unlinkedCandidates.count, 0)
        XCTAssertEqual(snapshot.linkedCandidates.count, 1)
        XCTAssertEqual(snapshot.budgetRollups.count, 1)
    }

    // MARK: - AC1: 1-to-1 Manual Linking, Detach/Undo Preserves Source, Same Amount Different IDs Never Auto-Merge

    func testAC1_ManualLink286NoDoubleCountDetachUndoPreservesSourceAndSameAmountNeverAutoMerges() throws {
        let store = try makeStore()
        let pkg = try makeFinancePackage(
            expenseEntries: [
                (
                    id: "exp-286-a",
                    title: "午饭",
                    status: "已核",
                    phase: "done",
                    values: [
                        "date": .string("2026-12-26"),
                        "amount": .int(286),
                        "currency": .string("CNY"),
                        "category": .string("餐饮"),
                        "evidence_ref": .string("kapi:2026-12-26#1")
                    ]
                ),
                (
                    id: "exp-286-b",
                    title: "午饭",
                    status: "已核",
                    phase: "done",
                    values: [
                        "date": .string("2026-12-26"),
                        "amount": .int(286),
                        "currency": .string("CNY"),
                        "category": .string("餐饮"),
                        "evidence_ref": .string("kapi:2026-12-26#2")
                    ]
                )
            ]
        )
        _ = try store.applyPackage(pkg)
        let sourceSnapshotBefore = try store.fetchEntries(sourceId: pkg.sourceId)

        let candidate1 = try confirmExpenseCandidate(
            in: store,
            rawText: "周六午饭 286",
            amountCents: 28_600,
            key: "ac1-c1"
        )
        let candidate2 = try confirmExpenseCandidate(
            in: store,
            rawText: "另一笔同价 286",
            amountCents: 28_600,
            key: "ac1-c2"
        )

        // Before linking: two 286 imported rows stay two distinct rows (572), candidates unlinked (never auto-merged!).
        let beforeLink = SpendReconciliationEngine.reconcile(
            sourceEntries: try store.fetchSpendSourceEntries(),
            localEntries: try store.fetchEntries(),
            localResults: try store.fetchAllLocalResults(),
            links: try store.fetchSpendCandidateLinks()
        )
        XCTAssertEqual(beforeLink.allRows.count, 2)
        XCTAssertEqual(beforeLink.summary(forCurrency: "CNY")?.effectiveActualCents, 57_200)
        XCTAssertEqual(beforeLink.unlinkedCandidates.count, 2)
        XCTAssertEqual(beforeLink.linkedCandidates.count, 0)

        // Link candidate1 to exp-286-a only.
        _ = try store.linkExpenseCandidate(
            localResultId: candidate1.id,
            sourceId: pkg.sourceId,
            sourceEntryId: "exp-286-a"
        )

        // Linking a second candidate to the SAME source row must fail with conflict (strict 1-to-1).
        XCTAssertThrowsError(
            try store.linkExpenseCandidate(
                localResultId: candidate2.id,
                sourceId: pkg.sourceId,
                sourceEntryId: "exp-286-a"
            )
        ) { error in
            guard case TimelineStoreError.spendLinkConflict = error else {
                return XCTFail("Expected spendLinkConflict, got \(error)")
            }
        }

        let afterLink = SpendReconciliationEngine.reconcile(
            sourceEntries: try store.fetchSpendSourceEntries(),
            localEntries: try store.fetchEntries(),
            localResults: try store.fetchAllLocalResults(),
            links: try store.fetchSpendCandidateLinks()
        )
        XCTAssertEqual(afterLink.summary(forCurrency: "CNY")?.effectiveActualCents, 57_200)
        XCTAssertEqual(afterLink.linkedCandidates.count, 1)
        XCTAssertEqual(afterLink.unlinkedCandidates.count, 1)
        let linkedRow = try XCTUnwrap(afterLink.allRows.first { $0.entryId == "exp-286-a" })
        let unlinkedRow = try XCTUnwrap(afterLink.allRows.first { $0.entryId == "exp-286-b" })
        XCTAssertEqual(linkedRow.linkedCandidateId, candidate1.id)
        XCTAssertTrue(linkedRow.reasonText.contains("已关联候选（不重复加总）"))
        XCTAssertNil(unlinkedRow.linkedCandidateId)

        // Detach link -> candidate returns to unlinked, imported source row stays untouched!
        let detached = try store.detachExpenseCandidate(localResultId: candidate1.id)
        XCTAssertEqual(detached.state, .detached)
        XCTAssertEqual(try store.fetchEntries(sourceId: pkg.sourceId), sourceSnapshotBefore)

        // Re-link then undo PA-05 candidate -> link detaches cleanly, imported source row STILL intact!
        _ = try store.linkExpenseCandidate(
            localResultId: candidate1.id,
            sourceId: pkg.sourceId,
            sourceEntryId: "exp-286-a"
        )
        _ = try store.undoLocalResult(LocalResultGuard(candidate1))
        let afterUndo = SpendReconciliationEngine.reconcile(
            sourceEntries: try store.fetchSpendSourceEntries(),
            localEntries: try store.fetchEntries(),
            localResults: try store.fetchAllLocalResults(),
            links: try store.fetchSpendCandidateLinks()
        )
        XCTAssertEqual(afterUndo.linkedCandidates.count, 0)
        XCTAssertEqual(afterUndo.unlinkedCandidates.count, 1) // only candidate2 remains confirmed
        XCTAssertEqual(afterUndo.summary(forCurrency: "CNY")?.effectiveActualCents, 57_200)
        XCTAssertEqual(try store.fetchEntries(sourceId: pkg.sourceId), sourceSnapshotBefore)
    }

    // MARK: - AC2: Reimbursable Original 100 + Delta 30 + Refund -10 = 20; Budget Rollup Comparison Only

    func testAC2_ReimbursementOriginal100Delta30RefundMinus10Yields20AndBudgetRollupNotAdded() throws {
        let store = try makeStore()
        let pkg = try makeFinancePackage(
            expenseEntries: [
                (
                    id: "exp-reimb-orig",
                    title: "合成外套原单",
                    status: "已核",
                    phase: "done",
                    values: [
                        "date": .string("2026-12-26"),
                        "amount": .int(100),
                        "currency": .string("CNY"),
                        "category": .string("购物"),
                        "tags": .array([.string("部分报销")]),
                        "evidence_ref": .string("kapi:2026-12-26#orig-100")
                    ]
                ),
                (
                    id: "exp-reimb-diff",
                    title: "报销差额",
                    status: "已核",
                    phase: "done",
                    values: [
                        "date": .string("2026-12-26"),
                        "amount": .int(30),
                        "currency": .string("CNY"),
                        "category": .string("购物"),
                        "reimbursement_role": .string("reimbursement_diff"),
                        "original_expense_id": .string("exp-reimb-orig"),
                        "evidence_ref": .string("kapi:2026-12-26#diff-30")
                    ]
                ),
                (
                    id: "exp-reimb-refund",
                    title: "报销回款",
                    status: "已核",
                    phase: "done",
                    values: [
                        "date": .string("2026-12-26"),
                        "amount": .int(-10),
                        "currency": .string("CNY"),
                        "category": .string("购物"),
                        "tags": .array([.string("报销回款")]),
                        "original_expense_id": .string("exp-reimb-orig"),
                        "evidence_ref": .string("kapi:2026-12-26#refund-10")
                    ]
                )
            ],
            budgetEntries: [
                (
                    id: "bud-shopping",
                    title: "购物分类预算",
                    status: "active",
                    phase: "doing",
                    values: [
                        "category": .string("购物"),
                        "spent": .int(20),
                        "limit": .int(500),
                        "tx_count": .int(3),
                        "currency": .string("CNY")
                    ]
                )
            ]
        )
        _ = try store.applyPackage(pkg)

        let snapshot = SpendReconciliationEngine.reconcile(
            sourceEntries: try store.fetchSpendSourceEntries(),
            localEntries: try store.fetchEntries(),
            localResults: try store.fetchAllLocalResults(),
            links: try store.fetchSpendCandidateLinks()
        )

        let cny = try XCTUnwrap(snapshot.summary(forCurrency: "CNY"))
        XCTAssertEqual(cny.effectiveActualCents, 2_000, "100 excluded + 30 delta + (-10) refund MUST equal ¥20.00 (2000 cents)")
        XCTAssertEqual(cny.formattedEffectiveActual, "¥20.00")
        XCTAssertEqual(snapshot.anomalies.count, 0)
        XCTAssertEqual(snapshot.budgetRollups.count, 1)
        XCTAssertEqual(snapshot.budgetRollups.first?.spentCents, 2_000)

        let origRow = try XCTUnwrap(cny.rows.first { $0.entryId == "exp-reimb-orig" })
        let diffRow = try XCTUnwrap(cny.rows.first { $0.entryId == "exp-reimb-diff" })
        let refundRow = try XCTUnwrap(cny.rows.first { $0.entryId == "exp-reimb-refund" })

        XCTAssertEqual(origRow.classification, .reimbursableOriginalExcluded)
        XCTAssertEqual(origRow.effectiveAmountCents, 0)
        XCTAssertEqual(diffRow.classification, .reimbursementDeltaIncluded)
        XCTAssertEqual(diffRow.effectiveAmountCents, 3_000)
        XCTAssertEqual(refundRow.classification, .reimbursementRefundIncluded)
        XCTAssertEqual(refundRow.effectiveAmountCents, -1_000)
    }

    // MARK: - AC3: Unknown Tag, Cross-Day Missing Original, Missing Voucher & Void/Unverified/Other-Payer/Plan

    func testAC3_AnomaliesAndExclusionsNeverFakedAsVerifiedActuals() throws {
        let store = try makeStore()
        let pkg = try makeFinancePackage(
            expenseEntries: [
                // 1. Valid baseline expense (¥50.00)
                (
                    id: "exp-valid-50",
                    title: "有效早餐",
                    status: "已核",
                    phase: "done",
                    values: [
                        "date": .string("2026-12-26"),
                        "amount": .int(50),
                        "currency": .string("CNY"),
                        "category": .string("餐饮"),
                        "evidence_ref": .string("kapi:2026-12-26#ok")
                    ]
                ),
                // 2. Unknown reimbursement tag ("部分报销中")
                (
                    id: "exp-unknown-tag",
                    title: "待定报销单",
                    status: "已核",
                    phase: "done",
                    values: [
                        "date": .string("2026-12-26"),
                        "amount": .int(100),
                        "currency": .string("CNY"),
                        "category": .string("购物"),
                        "tags": .array([.string("部分报销中")]),
                        "evidence_ref": .string("kapi:2026-12-26#unk")
                    ]
                ),
                // 3. Cross-day reimbursement diff with missing original_expense_id
                (
                    id: "exp-crossday-diff",
                    title: "报销差额",
                    status: "已核",
                    phase: "done",
                    values: [
                        "date": .string("2026-12-25"),
                        "amount": .int(35),
                        "currency": .string("CNY"),
                        "category": .string("交通"),
                        "reimbursement_role": .string("reimbursement_diff"),
                        "evidence_ref": .string("kapi:2026-12-25#diff-orphan")
                    ]
                ),
                // 4. Basic Persona expense lacking raw evidence/voucher
                (
                    id: "exp-missing-voucher",
                    title: "无凭证消费",
                    status: "done",
                    phase: "done",
                    values: [
                        "date": .string("2026-12-26"),
                        "amount": .int(88),
                        "currency": .string("CNY"),
                        "category": .string("餐饮"),
                        "note": .string("仅基础字段")
                    ]
                ),
                // 5. Void (作废)
                (
                    id: "exp-void",
                    title: "已作废单",
                    status: "作废",
                    phase: "done",
                    values: [
                        "date": .string("2026-12-26"),
                        "amount": .int(200),
                        "currency": .string("CNY"),
                        "category": .string("购物"),
                        "record_status": .string("void"),
                        "evidence_ref": .string("kapi:2026-12-26#void")
                    ]
                ),
                // 6. Unverified (未核对)
                (
                    id: "exp-unverified",
                    title: "未核对单",
                    status: "未核对",
                    phase: "doing",
                    values: [
                        "date": .string("2026-12-26"),
                        "amount": .int(60),
                        "currency": .string("CNY"),
                        "category": .string("餐饮"),
                        "record_status": .string("unverified")
                    ]
                ),
                // 7. Other-payer (他付)
                (
                    id: "exp-other-payer",
                    title: "朋友代付晚餐",
                    status: "已核",
                    phase: "done",
                    values: [
                        "date": .string("2026-12-26"),
                        "amount": .int(180),
                        "currency": .string("CNY"),
                        "category": .string("餐饮"),
                        "payer": .string("朋友"),
                        "evidence_ref": .string("kapi:2026-12-26#other")
                    ]
                ),
                // 8. Unoccurred plan (未发生计划)
                (
                    id: "exp-plan",
                    title: "周末聚餐计划",
                    status: "计划",
                    phase: "plan",
                    values: [
                        "date": .string("2026-12-27"),
                        "amount": .int(300),
                        "currency": .string("CNY"),
                        "category": .string("餐饮"),
                        "record_status": .string("unoccurred_plan")
                    ]
                )
            ]
        )
        _ = try store.applyPackage(pkg)

        let snapshot = SpendReconciliationEngine.reconcile(
            sourceEntries: try store.fetchSpendSourceEntries(),
            localEntries: try store.fetchEntries(),
            localResults: try store.fetchAllLocalResults(),
            links: try store.fetchSpendCandidateLinks()
        )

        // ONLY exp-valid-50 (¥50.00) counts toward effective actual!
        let cny = try XCTUnwrap(snapshot.summary(forCurrency: "CNY"))
        XCTAssertEqual(cny.effectiveActualCents, 5_000)

        let byId = Dictionary(uniqueKeysWithValues: cny.rows.map { ($0.entryId, $0) })
        XCTAssertEqual(byId["exp-unknown-tag"]?.anomalyKind, .unknownReimbursementTag)
        XCTAssertEqual(byId["exp-crossday-diff"]?.anomalyKind, .crossDayMissingOriginal)
        XCTAssertEqual(byId["exp-missing-voucher"]?.anomalyKind, .missingVoucher)
        XCTAssertEqual(byId["exp-unverified"]?.anomalyKind, .unverifiedStatus)
        XCTAssertEqual(byId["exp-void"]?.exclusionKind, .voided)
        XCTAssertEqual(byId["exp-other-payer"]?.exclusionKind, .otherPayer)
        XCTAssertEqual(byId["exp-plan"]?.exclusionKind, .unoccurredPlan)

        // All 4 review-required rows surfaced in anomalies list!
        let anomalyKinds = Set(snapshot.anomalies.map(\.kind))
        XCTAssertTrue(anomalyKinds.contains(.unknownReimbursementTag))
        XCTAssertTrue(anomalyKinds.contains(.crossDayMissingOriginal))
        XCTAssertTrue(anomalyKinds.contains(.missingVoucher))
        XCTAssertTrue(anomalyKinds.contains(.unverifiedStatus))
    }

    // MARK: - AC4: Multi-Currency Separation, Partial 2-Day Coverage & Zero Source Writes

    func testAC4_MultiCurrencyNeverSummedPartialTwoDayCoverageAndZeroSourceWrites() throws {
        let store = try makeStore()
        let pkg = try makeFinancePackage(
            expenseEntries: [
                (
                    id: "exp-cny-1",
                    title: "早餐",
                    status: "已核",
                    phase: "done",
                    values: [
                        "date": .string("2026-12-25"),
                        "amount": .string("19.99"),
                        "currency": .string("CNY"),
                        "category": .string("餐饮"),
                        "evidence_ref": .string("kapi:2026-12-25#1")
                    ]
                ),
                (
                    id: "exp-usd-1",
                    title: "云工具订阅",
                    status: "已核",
                    phase: "done",
                    values: [
                        "date": .string("2026-12-26"),
                        "amount": .string("12.50"),
                        "currency": .string("USD"),
                        "category": .string("软件"),
                        "evidence_ref": .string("kapi:2026-12-26#usd1")
                    ]
                ),
                (
                    id: "exp-jpy-1",
                    title: "交通卡充值",
                    status: "已核",
                    phase: "done",
                    values: [
                        "date": .string("2026-12-26"),
                        "amount": .int(1500),
                        "currency": .string("JPY"),
                        "category": .string("交通"),
                        "evidence_ref": .string("kapi:2026-12-26#jpy1")
                    ]
                )
            ]
        )
        _ = try store.applyPackage(pkg)
        let beforeEntries = try store.fetchEntries(sourceId: pkg.sourceId)

        let snapshot = SpendReconciliationEngine.reconcile(
            sourceEntries: try store.fetchSpendSourceEntries(),
            localEntries: try store.fetchEntries(),
            localResults: try store.fetchAllLocalResults(),
            links: try store.fetchSpendCandidateLinks()
        )

        // Exact integer cents per currency; NEVER summed across currencies!
        XCTAssertEqual(snapshot.currencySummaries.map(\.currency), ["CNY", "JPY", "USD"])
        XCTAssertEqual(snapshot.summary(forCurrency: "CNY")?.effectiveActualCents, 1_999)
        XCTAssertEqual(snapshot.summary(forCurrency: "USD")?.effectiveActualCents, 1_250)
        XCTAssertEqual(snapshot.summary(forCurrency: "JPY")?.effectiveActualCents, 150_000)

        // Coverage disclosure: 2 distinct days, explicitly labeled non-full-month!
        XCTAssertEqual(snapshot.coverage.distinctDayCount, 2)
        XCTAssertEqual(
            snapshot.coverage.disclosureText,
            "已导入范围：2026-12-25 至 2026-12-26（共 2 天，非完整月）"
        )
        XCTAssertTrue(snapshot.coverage.incrementalBoundaryText.contains("2026-12-13"))
        XCTAssertTrue(snapshot.coverage.incrementalBoundaryText.contains("只读对照"))

        // Zero source writes!
        XCTAssertEqual(try store.fetchEntries(sourceId: pkg.sourceId), beforeEntries)
    }

    // MARK: - Free-Exploration Counterexample: Multi-Currency + Partial Reimbursement + Revocation + Cold Restart

    func testCounterexample_MultiCurrencyPartialReimbursementSourceRevocationAndColdRestart() throws {
        let storeName = "spend-counterexample.sqlite"
        let store1 = try makeStore(name: storeName)
        let pkg = try makeFinancePackage(
            expenseEntries: [
                (
                    id: "ce-cny-lunch",
                    title: "团队午餐",
                    status: "已核",
                    phase: "done",
                    values: [
                        "date": .string("2026-12-26"),
                        "amount": .string("286.00"),
                        "currency": .string("CNY"),
                        "category": .string("餐饮"),
                        "evidence_ref": .string("kapi:2026-12-26#ce1")
                    ]
                ),
                (
                    id: "ce-usd-orig",
                    title: "差旅打车原单",
                    status: "已核",
                    phase: "done",
                    values: [
                        "date": .string("2026-12-26"),
                        "amount": .string("80.00"),
                        "currency": .string("USD"),
                        "category": .string("交通"),
                        "tags": .array([.string("部分报销")]),
                        "evidence_ref": .string("kapi:2026-12-26#ce-usd-orig")
                    ]
                ),
                (
                    id: "ce-usd-diff",
                    title: "报销差额",
                    status: "已核",
                    phase: "done",
                    values: [
                        "date": .string("2026-12-26"),
                        "amount": .string("15.50"),
                        "currency": .string("USD"),
                        "category": .string("交通"),
                        "reimbursement_role": .string("reimbursement_diff"),
                        "original_expense_id": .string("ce-usd-orig"),
                        "evidence_ref": .string("kapi:2026-12-26#ce-usd-diff")
                    ]
                )
            ]
        )
        _ = try store1.applyPackage(pkg)
        let candidate = try confirmExpenseCandidate(
            in: store1,
            rawText: "团队午餐 286",
            amountCents: 28_600,
            key: "ce-lunch"
        )
        _ = try store1.linkExpenseCandidate(
            localResultId: candidate.id,
            sourceId: pkg.sourceId,
            sourceEntryId: "ce-cny-lunch"
        )

        // Cold restart: reopen SQLite store and verify link + USD partial reimbursement persist accurately.
        let store2 = try makeStore(name: storeName)
        let afterRestart = SpendReconciliationEngine.reconcile(
            sourceEntries: try store2.fetchSpendSourceEntries(),
            localEntries: try store2.fetchEntries(),
            localResults: try store2.fetchAllLocalResults(),
            links: try store2.fetchSpendCandidateLinks()
        )
        XCTAssertEqual(afterRestart.summary(forCurrency: "CNY")?.effectiveActualCents, 28_600)
        XCTAssertEqual(afterRestart.summary(forCurrency: "USD")?.effectiveActualCents, 1_550)
        XCTAssertEqual(afterRestart.linkedCandidates.count, 1)

        // Revoke source -> source rows removed, link detached cleanly (no dangling source_id!), candidate returns unlinked!
        try store2.revokeSource(id: pkg.sourceId)
        let linksAfterRevoke = try store2.fetchSpendCandidateLinks()
        XCTAssertTrue(linksAfterRevoke.allSatisfy { $0.state == .detached && $0.sourceId == nil && $0.sourceEntryId == nil })

        let store3 = try makeStore(name: storeName)
        let afterRevokeRestart = SpendReconciliationEngine.reconcile(
            sourceEntries: try store3.fetchSpendSourceEntries(),
            localEntries: try store3.fetchEntries(),
            localResults: try store3.fetchAllLocalResults(),
            links: try store3.fetchSpendCandidateLinks()
        )
        XCTAssertEqual(afterRevokeRestart.totalSourceExpenseCount, 0)
        XCTAssertEqual(afterRevokeRestart.linkedCandidates.count, 0)
        XCTAssertEqual(afterRevokeRestart.unlinkedCandidates.count, 1)
    }

    // MARK: - Filters & Decimal Money Precision

    func testFilteringAndExactDecimalParsingWithoutBinaryFloatDrift() async throws {
        XCTAssertEqual(SpendMoney.parseDecimalStringToCents("19.99"), 1_999)
        XCTAssertEqual(SpendMoney.parseDecimalStringToCents("-10.05"), -1_005)
        XCTAssertEqual(SpendMoney.parseDecimalStringToCents("1,234.5"), 123_450)
        XCTAssertNil(SpendMoney.parseDecimalStringToCents("12.345"))
        XCTAssertEqual(SpendMoney.parseValueToCents(.double(19.99)), 1_999)
        XCTAssertEqual(SpendMoney.format(cents: -1_005, currency: "CNY"), "-¥10.05")
        XCTAssertEqual(SpendMoney.format(cents: 1_250, currency: "USD"), "$12.50")

        let store = try makeStore()
        let pkg = try makeFinancePackage(
            expenseEntries: [
                (
                    id: "f-dining",
                    title: "午餐",
                    status: "已核",
                    phase: "done",
                    values: [
                        "date": .string("2026-12-26"),
                        "amount": .int(45),
                        "currency": .string("CNY"),
                        "category": .string("餐饮"),
                        "evidence_ref": .string("kapi:1")
                    ]
                ),
                (
                    id: "f-orig",
                    title: "车票原单",
                    status: "已核",
                    phase: "done",
                    values: [
                        "date": .string("2026-12-26"),
                        "amount": .int(100),
                        "currency": .string("CNY"),
                        "category": .string("交通"),
                        "tags": .array([.string("部分报销")]),
                        "evidence_ref": .string("kapi:2")
                    ]
                ),
                (
                    id: "f-diff",
                    title: "报销差额",
                    status: "已核",
                    phase: "done",
                    values: [
                        "date": .string("2026-12-26"),
                        "amount": .int(20),
                        "currency": .string("CNY"),
                        "category": .string("交通"),
                        "reimbursement_role": .string("reimbursement_diff"),
                        "original_expense_id": .string("f-orig"),
                        "evidence_ref": .string("kapi:3")
                    ]
                )
            ]
        )
        _ = try store.applyPackage(pkg)

        let vm = await MainActor.run { SpendViewModel(store: store) }
        let loaded = await MainActor.run { vm.reload() }
        XCTAssertTrue(loaded)

        await MainActor.run { vm.setCategoryFilter("餐饮") }
        let diningTotal = await MainActor.run { vm.snapshot.summary(forCurrency: "CNY")?.effectiveActualCents }
        XCTAssertEqual(diningTotal, 4_500)

        await MainActor.run {
            vm.resetFilters()
            vm.setStatusFilter(.reimbursementAdjustments)
        }
        let adjRows = await MainActor.run { vm.snapshot.summary(forCurrency: "CNY")?.rows ?? [] }
        XCTAssertEqual(adjRows.map(\.entryId), ["f-diff"])
    }

    // MARK: - Legacy Archive Migration

    func testMigration_LegacyArchiveOpensWithAdditiveSpendLinksTableIntact() throws {
        let legacyURL = tempDir.appendingPathComponent("legacy-pa04.sqlite")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(legacyURL.path, &db), SQLITE_OK)
        let ddl = legacyDiskSchemaSQL(
            nullableOccurredAt: true,
            includesSpaceTables: true,
            includesVersionHistory: true
        )
        XCTAssertEqual(sqlite3_exec(db, ddl, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)

        let store = try SQLiteTimelineStore(storageURL: legacyURL, clock: try makeClock())
        XCTAssertTrue(try store.fetchSpendCandidateLinks().isEmpty)
        XCTAssertTrue(try store.fetchSpendSourceEntries().isEmpty)

        // Confirm write works on migrated archive.
        let pkg = try makeFinancePackage(
            expenseEntries: [
                (
                    id: "mig-1",
                    title: "迁移测试餐费",
                    status: "已核",
                    phase: "done",
                    values: [
                        "date": .string("2026-12-26"),
                        "amount": .int(58),
                        "currency": .string("CNY"),
                        "category": .string("餐饮"),
                        "evidence_ref": .string("kapi:mig")
                    ]
                )
            ]
        )
        _ = try store.applyPackage(pkg)
        let candidate = try confirmExpenseCandidate(
            in: store,
            rawText: "迁移测试餐费 58",
            amountCents: 5_800,
            key: "mig"
        )
        let link = try store.linkExpenseCandidate(
            localResultId: candidate.id,
            sourceId: pkg.sourceId,
            sourceEntryId: "mig-1"
        )
        XCTAssertEqual(link.state, .linked)
    }

    func testCommittedSyntheticFinanceFixtureValidatesAndReconcilesExactly() throws {
        let bundle = Bundle(for: SpendReconciliationTests.self)
        let resourceURL = try XCTUnwrap(bundle.resourceURL)
        let fixtureURL = resourceURL.appendingPathComponent("pa10-finance-synth.json")
        let data = try Data(contentsOf: fixtureURL)
        let pkg = try SpacePackageValidator.parse(data)

        let store = try makeStore(name: "fixture-check.sqlite")
        _ = try store.applyPackage(pkg)

        let snapshot = SpendReconciliationEngine.reconcile(
            sourceEntries: try store.fetchSpendSourceEntries(),
            localEntries: try store.fetchEntries(),
            localResults: try store.fetchAllLocalResults(),
            links: try store.fetchSpendCandidateLinks()
        )

        XCTAssertEqual(snapshot.coverage.disclosureText, "已导入范围：2026-12-25 至 2026-12-26（共 2 天，非完整月）")
        let cny = try XCTUnwrap(snapshot.summary(forCurrency: "CNY"))
        XCTAssertEqual(cny.effectiveActualCents, 30_600)
        XCTAssertEqual(cny.dayGroups.map(\.id), ["2026-12-26", "2026-12-25"])
        XCTAssertEqual(cny.dayGroups.first?.effectiveActualCents, 30_600)
        XCTAssertEqual(cny.dayGroups.last?.effectiveActualCents, 0)
        XCTAssertEqual(cny.includedRowCount + cny.anomalyRowCount + cny.excludedRowCount, cny.rows.count)
        XCTAssertEqual(snapshot.summary(forCurrency: "USD")?.effectiveActualCents, 1_250)
        XCTAssertEqual(snapshot.anomalies.count, 3)
        XCTAssertEqual(snapshot.budgetRollups.count, 1)

        // Verify exp-no-voucher has status == "已核" without evidence_ref and is STILL flagged missingVoucher.
        let noVoucherRow = try XCTUnwrap(cny.rows.first { $0.entryId == "exp-no-voucher" })
        XCTAssertEqual(noVoucherRow.anomalyKind, .missingVoucher)
        XCTAssertEqual(noVoucherRow.classification, .needsReviewAnomaly)
        XCTAssertFalse(noVoucherRow.isExcluded)
    }

    // MARK: - Review Finding Fixes: Day Groups, Undated Disclosure, Kapi Rules, Strict Evidence, Eligibility & Filter Consistency

    func testPerDayBreakdownUndatedSeparationAndUndatedOnlyCoverageDisclosure() throws {
        let store = try makeStore(name: "day-groups.sqlite")
        let pkg = try makeFinancePackage(
            expenseEntries: [
                (
                    id: "d-25",
                    title: "昨日咖啡",
                    status: "已核",
                    phase: "done",
                    values: [
                        "date": .string("2026-12-25"),
                        "amount": .int(28),
                        "currency": .string("CNY"),
                        "category": .string("餐饮"),
                        "evidence_ref": .string("kapi:25#1")
                    ]
                ),
                (
                    id: "d-26-a",
                    title: "今日午饭",
                    status: "已核",
                    phase: "done",
                    values: [
                        "date": .string("2026-12-26"),
                        "amount": .int(60),
                        "currency": .string("CNY"),
                        "category": .string("餐饮"),
                        "evidence_ref": .string("kapi:26#1")
                    ]
                ),
                (
                    id: "d-26-b",
                    title: "今日地铁",
                    status: "已核",
                    phase: "done",
                    values: [
                        "date": .string("2026-12-26"),
                        "amount": .int(8),
                        "currency": .string("CNY"),
                        "category": .string("交通"),
                        "evidence_ref": .string("kapi:26#2")
                    ]
                ),
                (
                    id: "d-undated",
                    title: "无日期支出",
                    status: "已核",
                    phase: "done",
                    values: [
                        "amount": .int(15),
                        "currency": .string("CNY"),
                        "category": .string("日用"),
                        "evidence_ref": .string("kapi:undated#1")
                    ]
                )
            ]
        )
        _ = try store.applyPackage(pkg)

        let snapshot = SpendReconciliationEngine.reconcile(
            sourceEntries: try store.fetchSpendSourceEntries(),
            localEntries: [],
            localResults: [],
            links: []
        )

        XCTAssertEqual(
            snapshot.coverage.disclosureText,
            "已导入范围：2026-12-25 至 2026-12-26（共 2 天，另含 1 条无日期流水，非完整月）"
        )
        let cny = try XCTUnwrap(snapshot.summary(forCurrency: "CNY"))
        XCTAssertEqual(cny.dayGroups.map(\.id), ["2026-12-26", "2026-12-25", "undated"])
        XCTAssertEqual(cny.dayGroups[0].effectiveActualCents, 6_800)
        XCTAssertEqual(cny.dayGroups[0].includedRowCount, 2)
        XCTAssertEqual(cny.dayGroups[1].effectiveActualCents, 2_800)
        XCTAssertEqual(cny.dayGroups[2].isUndated, true)
        XCTAssertEqual(cny.dayGroups[2].displayTitle, "无日期")
        XCTAssertEqual(cny.dayGroups[2].effectiveActualCents, 1_500)

        // Undated-only snapshot must NOT claim no rows were imported.
        let undatedOnlyStore = try makeStore(name: "undated-only.sqlite")
        let undatedPkg = try makeFinancePackage(
            expenseEntries: [
                (
                    id: "u-1",
                    title: "缺日期条目A",
                    status: "已核",
                    phase: "done",
                    values: [
                        "amount": .int(20),
                        "currency": .string("CNY"),
                        "category": .string("日用"),
                        "evidence_ref": .string("kapi:u1")
                    ]
                ),
                (
                    id: "u-2",
                    title: "缺日期条目B",
                    status: "已核",
                    phase: "done",
                    values: [
                        "amount": .int(30),
                        "currency": .string("CNY"),
                        "category": .string("日用"),
                        "evidence_ref": .string("kapi:u2")
                    ]
                )
            ]
        )
        _ = try undatedOnlyStore.applyPackage(undatedPkg)
        let undatedSnapshot = SpendReconciliationEngine.reconcile(
            sourceEntries: try undatedOnlyStore.fetchSpendSourceEntries(),
            localEntries: [],
            localResults: [],
            links: []
        )
        XCTAssertEqual(undatedSnapshot.coverage.distinctDayCount, 0)
        XCTAssertEqual(undatedSnapshot.coverage.undatedRowCount, 2)
        XCTAssertEqual(
            undatedSnapshot.coverage.disclosureText,
            "共 2 条无日期流水（缺时间单列，非完整月）"
        )
    }

    func testKapiReimbursementRules_KnownOriginalTagsStandaloneRefundMerchantRefundAndUnmatchedDiffOverage() throws {
        let store = try makeStore(name: "kapi-rules.sqlite")
        let pkg = try makeFinancePackage(
            expenseEntries: [
                // 1. Known original tags: 待报销, 全部报销, 已全额报销 (all excluded, zero unknown-tag anomalies)
                (
                    id: "orig-pending",
                    title: "待报销机票",
                    status: "已核",
                    phase: "done",
                    values: [
                        "date": .string("2026-12-24"),
                        "amount": .int(800),
                        "currency": .string("CNY"),
                        "category": .string("差旅"),
                        "tags": .array([.string("待报销")]),
                        "evidence_ref": .string("kapi:24#1")
                    ]
                ),
                (
                    id: "orig-all",
                    title: "全部报销酒店",
                    status: "已核",
                    phase: "done",
                    values: [
                        "date": .string("2026-12-24"),
                        "amount": .int(600),
                        "currency": .string("CNY"),
                        "category": .string("差旅"),
                        "tags": .array([.string("全部报销")]),
                        "evidence_ref": .string("kapi:24#2")
                    ]
                ),
                (
                    id: "orig-full-done",
                    title: "已全额报销打车",
                    status: "已核",
                    phase: "done",
                    values: [
                        "date": .string("2026-12-24"),
                        "amount": .int(120),
                        "currency": .string("CNY"),
                        "category": .string("交通"),
                        "tags": .array([.string("已全额报销")]),
                        "evidence_ref": .string("kapi:24#3")
                    ]
                ),
                // 2. Standalone explicit 报销回款 on a later day with NO same-day original -> deducts from actuals
                (
                    id: "refund-crossday-neg",
                    title: "报销回款",
                    status: "已核",
                    phase: "done",
                    values: [
                        "date": .string("2026-12-26"),
                        "amount": .int(-40),
                        "currency": .string("CNY"),
                        "category": .string("差旅"),
                        "tags": .array([.string("报销回款")]),
                        "evidence_ref": .string("kapi:26#ref1")
                    ]
                ),
                // Positive-entered explicit 报销回款 preserves rawAmountCents (+15) while effectiveAmountCents is -15
                (
                    id: "refund-crossday-pos-raw",
                    title: "报销回款（正数录入）",
                    status: "已核",
                    phase: "done",
                    values: [
                        "date": .string("2026-12-26"),
                        "amount": .int(15),
                        "currency": .string("CNY"),
                        "category": .string("差旅"),
                        "reimbursement_role": .string("reimbursement_refund"),
                        "evidence_ref": .string("kapi:26#ref2")
                    ]
                ),
                // 3. Ordinary verified negative merchant refund (NO reimbursement tag/role) -> includedActual, deducts normally
                (
                    id: "merchant-base",
                    title: "超市采购",
                    status: "已核",
                    phase: "done",
                    values: [
                        "date": .string("2026-12-26"),
                        "amount": .int(200),
                        "currency": .string("CNY"),
                        "category": .string("日用"),
                        "evidence_ref": .string("kapi:26#buy")
                    ]
                ),
                (
                    id: "merchant-refund",
                    title: "商家退货退款",
                    status: "已核",
                    phase: "done",
                    values: [
                        "date": .string("2026-12-26"),
                        "amount": .int(-25),
                        "currency": .string("CNY"),
                        "category": .string("日用"),
                        "evidence_ref": .string("kapi:26#ret")
                    ]
                ),
                // 4. Unmatched cross-day 报销差额 & 报销溢额 -> flagged .crossDayMissingOriginal
                (
                    id: "orphan-diff",
                    title: "报销差额",
                    status: "已核",
                    phase: "done",
                    values: [
                        "date": .string("2026-12-25"),
                        "amount": .int(30),
                        "currency": .string("CNY"),
                        "category": .string("差旅"),
                        "reimbursement_role": .string("reimbursement_diff"),
                        "evidence_ref": .string("kapi:25#diff")
                    ]
                ),
                (
                    id: "orphan-overage",
                    title: "报销溢额",
                    status: "已核",
                    phase: "done",
                    values: [
                        "date": .string("2026-12-25"),
                        "amount": .int(-12),
                        "currency": .string("CNY"),
                        "category": .string("差旅"),
                        "reimbursement_role": .string("reimbursement_overage"),
                        "evidence_ref": .string("kapi:25#over")
                    ]
                )
            ]
        )
        _ = try store.applyPackage(pkg)

        let snapshot = SpendReconciliationEngine.reconcile(
            sourceEntries: try store.fetchSpendSourceEntries(),
            localEntries: [],
            localResults: [],
            links: []
        )

        let cny = try XCTUnwrap(snapshot.summary(forCurrency: "CNY"))
        let byId = Dictionary(uniqueKeysWithValues: cny.rows.map { ($0.entryId, $0) })

        // 1. All 3 Kapi original tags recognized and excluded (no unknown tag anomaly)
        XCTAssertEqual(byId["orig-pending"]?.classification, .reimbursableOriginalExcluded)
        XCTAssertEqual(byId["orig-all"]?.classification, .reimbursableOriginalExcluded)
        XCTAssertEqual(byId["orig-full-done"]?.classification, .reimbursableOriginalExcluded)

        // 2. Standalone cross-day 报销回款 deducts cleanly and preserves rawAmountCents
        XCTAssertEqual(byId["refund-crossday-neg"]?.classification, .reimbursementRefundIncluded)
        XCTAssertEqual(byId["refund-crossday-neg"]?.rawAmountCents, -4_000)
        XCTAssertEqual(byId["refund-crossday-neg"]?.effectiveAmountCents, -4_000)

        XCTAssertEqual(byId["refund-crossday-pos-raw"]?.classification, .reimbursementRefundIncluded)
        XCTAssertEqual(byId["refund-crossday-pos-raw"]?.rawAmountCents, 1_500)
        XCTAssertEqual(byId["refund-crossday-pos-raw"]?.effectiveAmountCents, -1_500)

        // 3. Ordinary negative merchant refund stays includedActual (NOT misclassified as reimbursement refund)
        XCTAssertEqual(byId["merchant-refund"]?.classification, .includedActual)
        XCTAssertEqual(byId["merchant-refund"]?.rawAmountCents, -2_500)
        XCTAssertEqual(byId["merchant-refund"]?.effectiveAmountCents, -2_500)
        XCTAssertNil(byId["merchant-refund"]?.anomalyKind)

        // 4. Unmatched cross-day diff and overage remain flagged .crossDayMissingOriginal
        XCTAssertEqual(byId["orphan-diff"]?.anomalyKind, .crossDayMissingOriginal)
        XCTAssertEqual(byId["orphan-overage"]?.anomalyKind, .crossDayMissingOriginal)
        XCTAssertEqual(snapshot.anomalies.count, 2)

        // Effective actual = 200 - 25 (merchant) - 40 - 15 (standalone refunds) = ¥120.00 (12_000 cents)
        XCTAssertEqual(cny.effectiveActualCents, 12_000)
        // Mutually exclusive count invariant
        XCTAssertEqual(cny.includedRowCount + cny.anomalyRowCount + cny.excludedRowCount, cny.rows.count)
        XCTAssertEqual(cny.includedRowCount, 4)
        XCTAssertEqual(cny.anomalyRowCount, 2)
        XCTAssertEqual(cny.excludedRowCount, 3)
    }

    func testStrictRawEvidenceCheckRejectsBareVerifiedStatusWithoutVoucher() throws {
        let store = try makeStore(name: "strict-evidence.sqlite")
        let pkg = try makeFinancePackage(
            expenseEntries: [
                (
                    id: "bare-yihe",
                    title: "无凭证已核状态",
                    status: "已核",
                    phase: "done",
                    values: [
                        "date": .string("2026-12-26"),
                        "amount": .int(75),
                        "currency": .string("CNY"),
                        "category": .string("餐饮"),
                        "reconciliation_status": .string("verified")
                    ]
                ),
                (
                    id: "empty-voucher",
                    title: "空凭证字符串",
                    status: "已核",
                    phase: "done",
                    values: [
                        "date": .string("2026-12-26"),
                        "amount": .int(50),
                        "currency": .string("CNY"),
                        "category": .string("餐饮"),
                        "evidence_ref": .string("   ")
                    ]
                ),
                (
                    id: "valid-voucher",
                    title: "有凭证消费",
                    status: "done",
                    phase: "done",
                    values: [
                        "date": .string("2026-12-26"),
                        "amount": .int(42),
                        "currency": .string("CNY"),
                        "category": .string("餐饮"),
                        "voucher": .string("kapi:26#v1")
                    ]
                )
            ]
        )
        _ = try store.applyPackage(pkg)

        let snapshot = SpendReconciliationEngine.reconcile(
            sourceEntries: try store.fetchSpendSourceEntries(),
            localEntries: [],
            localResults: [],
            links: []
        )

        let cny = try XCTUnwrap(snapshot.summary(forCurrency: "CNY"))
        XCTAssertEqual(cny.effectiveActualCents, 4_200)
        XCTAssertEqual(cny.includedRowCount, 1)
        XCTAssertEqual(cny.anomalyRowCount, 2)
        XCTAssertEqual(cny.excludedRowCount, 0)
        XCTAssertEqual(cny.includedRowCount + cny.anomalyRowCount + cny.excludedRowCount, cny.rows.count)

        let byId = Dictionary(uniqueKeysWithValues: cny.rows.map { ($0.entryId, $0) })
        XCTAssertEqual(byId["bare-yihe"]?.anomalyKind, .missingVoucher)
        XCTAssertEqual(byId["empty-voucher"]?.anomalyKind, .missingVoucher)
        XCTAssertEqual(byId["valid-voucher"]?.classification, .includedActual)
        // Verify full SpaceProvenance is preserved on SpendAuditRow
        let validRow = try XCTUnwrap(byId["valid-voucher"])
        XCTAssertEqual(validRow.provenance.sourceInstance, "spaces-mcp/0.8.0/kapi-synth")
        XCTAssertEqual(validRow.provenance.spaceId, "finance")
        XCTAssertEqual(validRow.provenance.categoryKey, "expense")
        XCTAssertEqual(validRow.provenance.entryId, "valid-voucher")
        XCTAssertFalse(validRow.provenance.fingerprint.isEmpty)
        XCTAssertEqual(validRow.provenance.observedAt, "2026-12-26T04:34:00Z")
        XCTAssertTrue(validRow.provenanceLine.contains(String(validRow.provenance.fingerprint.prefix(8))))
    }

    func testCandidateLinkingRestrictedToSameCurrencyEligibleActualsInViewModelAndStore() async throws {
        let store = try makeStore(name: "link-eligibility.sqlite")
        let pkg = try makeFinancePackage(
            expenseEntries: [
                (
                    id: "eligible-cny",
                    title: "可关联午饭",
                    status: "已核",
                    phase: "done",
                    values: [
                        "date": .string("2026-12-26"),
                        "amount": .int(286),
                        "currency": .string("CNY"),
                        "category": .string("餐饮"),
                        "evidence_ref": .string("kapi:1")
                    ]
                ),
                (
                    id: "foreign-usd",
                    title: "美元订阅",
                    status: "已核",
                    phase: "done",
                    values: [
                        "date": .string("2026-12-26"),
                        "amount": .int(20),
                        "currency": .string("USD"),
                        "category": .string("软件"),
                        "evidence_ref": .string("kapi:2")
                    ]
                ),
                (
                    id: "void-cny",
                    title: "作废单",
                    status: "作废",
                    phase: "done",
                    values: [
                        "date": .string("2026-12-26"),
                        "amount": .int(286),
                        "currency": .string("CNY"),
                        "category": .string("餐饮"),
                        "record_status": .string("void"),
                        "evidence_ref": .string("kapi:3")
                    ]
                ),
                (
                    id: "other-payer-cny",
                    title: "他付聚餐",
                    status: "已核",
                    phase: "done",
                    values: [
                        "date": .string("2026-12-26"),
                        "amount": .int(286),
                        "currency": .string("CNY"),
                        "category": .string("餐饮"),
                        "payer": .string("朋友"),
                        "evidence_ref": .string("kapi:4")
                    ]
                ),
                (
                    id: "plan-cny",
                    title: "未发生计划",
                    status: "计划",
                    phase: "plan",
                    values: [
                        "date": .string("2026-12-26"),
                        "amount": .int(286),
                        "currency": .string("CNY"),
                        "category": .string("餐饮"),
                        "record_status": .string("unoccurred_plan")
                    ]
                ),
                (
                    id: "reimb-orig-cny",
                    title: "报销原单",
                    status: "已核",
                    phase: "done",
                    values: [
                        "date": .string("2026-12-26"),
                        "amount": .int(286),
                        "currency": .string("CNY"),
                        "category": .string("差旅"),
                        "tags": .array([.string("部分报销")]),
                        "evidence_ref": .string("kapi:5")
                    ]
                ),
                (
                    id: "no-voucher-cny",
                    title: "缺凭证消费",
                    status: "已核",
                    phase: "done",
                    values: [
                        "date": .string("2026-12-26"),
                        "amount": .int(286),
                        "currency": .string("CNY"),
                        "category": .string("餐饮")
                    ]
                )
            ]
        )
        _ = try store.applyPackage(pkg)

        let candidate = try confirmExpenseCandidate(
            in: store,
            rawText: "午饭 286",
            amountCents: 28_600,
            key: "elig"
        )

        // ViewModel linkableSourceRows MUST return ONLY eligible-cny!
        let vm = await MainActor.run { SpendViewModel(store: store) }
        _ = await MainActor.run { vm.reload() }
        let firstUnlinked = await MainActor.run { vm.snapshot.unlinkedCandidates.first }
        let localCand = try XCTUnwrap(firstUnlinked)
        let linkableIds = await MainActor.run { vm.linkableSourceRows(for: localCand).map(\.entryId) }
        XCTAssertEqual(linkableIds, ["eligible-cny"])

        // Store persistence boundary MUST reject every non-eligible / mismatched-currency row!
        for rejectedId in ["foreign-usd", "void-cny", "other-payer-cny", "plan-cny", "reimb-orig-cny", "no-voucher-cny"] {
            XCTAssertThrowsError(
                try store.linkExpenseCandidate(
                    localResultId: candidate.id,
                    sourceId: pkg.sourceId,
                    sourceEntryId: rejectedId
                ),
                "Store must reject linking candidate to ineligible row \(rejectedId)"
            ) { error in
                guard case TimelineStoreError.invalidSpendLink = error else {
                    return XCTFail("Expected invalidSpendLink for \(rejectedId), got \(error)")
                }
            }
        }

        // Eligible same-currency actual succeeds.
        let link = try store.linkExpenseCandidate(
            localResultId: candidate.id,
            sourceId: pkg.sourceId,
            sourceEntryId: "eligible-cny"
        )
        XCTAssertEqual(link.state, .linked)
    }

    func testFiltersApplyConsistentlyAcrossSummariesCandidatesAnomaliesAndBudgetRollups() throws {
        let store = try makeStore(name: "filter-consistency.sqlite")
        let pkg = try makeFinancePackage(
            expenseEntries: [
                (
                    id: "cny-dining",
                    title: "午餐",
                    status: "已核",
                    phase: "done",
                    values: [
                        "date": .string("2026-12-26"),
                        "amount": .int(100),
                        "currency": .string("CNY"),
                        "category": .string("餐饮"),
                        "evidence_ref": .string("kapi:1")
                    ]
                ),
                (
                    id: "cny-anomaly",
                    title: "缺凭证交通",
                    status: "已核",
                    phase: "done",
                    values: [
                        "date": .string("2026-12-26"),
                        "amount": .int(45),
                        "currency": .string("CNY"),
                        "category": .string("交通")
                    ]
                ),
                (
                    id: "usd-soft",
                    title: "云工具",
                    status: "已核",
                    phase: "done",
                    values: [
                        "date": .string("2026-12-26"),
                        "amount": .int(10),
                        "currency": .string("USD"),
                        "category": .string("软件"),
                        "evidence_ref": .string("kapi:2")
                    ]
                )
            ],
            budgetEntries: [
                (
                    id: "bud-cny-dining",
                    title: "餐饮预算",
                    status: "active",
                    phase: "doing",
                    values: [
                        "category": .string("餐饮"),
                        "spent": .int(100),
                        "currency": .string("CNY")
                    ]
                ),
                (
                    id: "bud-usd-soft",
                    title: "软件预算",
                    status: "active",
                    phase: "doing",
                    values: [
                        "category": .string("软件"),
                        "spent": .int(10),
                        "currency": .string("USD")
                    ]
                )
            ]
        )
        _ = try store.applyPackage(pkg)

        let linkedCand = try confirmExpenseCandidate(in: store, rawText: "午餐 100", amountCents: 10_000, key: "fc-1")
        _ = try confirmExpenseCandidate(in: store, rawText: "待核对咖啡 35", amountCents: 3_500, key: "fc-2")
        _ = try store.linkExpenseCandidate(localResultId: linkedCand.id, sourceId: pkg.sourceId, sourceEntryId: "cny-dining")

        let sourceEntries = try store.fetchSpendSourceEntries()
        let localEntries = try store.fetchEntries()
        let localResults = try store.fetchAllLocalResults()
        let links = try store.fetchSpendCandidateLinks()

        // Filter to USD: only USD summary, USD rollup; zero CNY anomalies/candidates!
        let usdOnly = SpendReconciliationEngine.reconcile(
            sourceEntries: sourceEntries,
            localEntries: localEntries,
            localResults: localResults,
            links: links,
            filter: SpendFilterCriteria(currency: "USD")
        )
        XCTAssertEqual(usdOnly.currencySummaries.map(\.currency), ["USD"])
        XCTAssertEqual(usdOnly.budgetRollups.map(\.entryId), ["bud-usd-soft"])
        XCTAssertTrue(usdOnly.anomalies.isEmpty)
        XCTAssertTrue(usdOnly.unlinkedCandidates.isEmpty)
        XCTAssertTrue(usdOnly.linkedCandidates.isEmpty)

        // Filter to category "餐饮": keeps linked lunch candidate & dining rollup, hides 交通 anomaly and unlinked candidate.
        let diningOnly = SpendReconciliationEngine.reconcile(
            sourceEntries: sourceEntries,
            localEntries: localEntries,
            localResults: localResults,
            links: links,
            filter: SpendFilterCriteria(category: "餐饮")
        )
        XCTAssertEqual(diningOnly.budgetRollups.map(\.entryId), ["bud-cny-dining"])
        XCTAssertTrue(diningOnly.anomalies.isEmpty)
        XCTAssertEqual(diningOnly.linkedCandidates.count, 1)
        XCTAssertTrue(diningOnly.unlinkedCandidates.isEmpty)

        // Filter to status .includedActual: hides anomalies and unlinked candidates, keeps linked actual candidate.
        let includedOnly = SpendReconciliationEngine.reconcile(
            sourceEntries: sourceEntries,
            localEntries: localEntries,
            localResults: localResults,
            links: links,
            filter: SpendFilterCriteria(status: .includedActual)
        )
        XCTAssertTrue(includedOnly.anomalies.isEmpty)
        XCTAssertTrue(includedOnly.unlinkedCandidates.isEmpty)
        XCTAssertEqual(includedOnly.linkedCandidates.count, 1)
    }
}
