import Foundation

/// Deterministic, integer-cent finance reconciliation engine aligned with Atlas / Kapi rules.
/// - Never sums across different currencies (AC4); groups rows by day boundary with undated separated.
/// - Never auto-merges by amount; only explicit user-confirmed 1-to-1 links deduplicate a local candidate (AC1).
/// - Excludes explicitly marked verified reimbursable originals, includes paired deltas/overages and
///   explicit reimbursement refunds (including standalone cross-day refunds) (AC2).
/// - Flags unknown reimbursement tags, cross-day missing originals on diff/overage, and missing raw evidence/vouchers (AC3).
/// - Excludes void, other-payer, and unoccurred plan rows from effective actuals (AC3).
/// - Displays budget rollups strictly for comparison, never added to effective actuals (AC2).
public enum SpendReconciliationEngine {
    private static let voidMarkers: Set<String> = [
        "void", "voided", "作废", "已作废", "canceled", "cancelled"
    ]
    private static let otherPayerMarkers: Set<String> = [
        "other", "other_payer", "他付", "他人支付", "他人代付", "他人", "朋友", "代付", "company", "公司代付"
    ]
    private static let selfPayerMarkers: Set<String> = [
        "self", "me", "本人", "我", "自己"
    ]
    private static let planMarkers: Set<String> = [
        "plan", "planned", "unoccurred_plan", "未发生", "未发生计划", "计划", "待发生"
    ]
    private static let unverifiedStatusMarkers: Set<String> = [
        "unverified", "未核对", "待核对", "pending_review"
    ]
    private static let missingVoucherMarkers: Set<String> = [
        "missing_voucher", "缺凭证", "无凭证", "未核实"
    ]

    private static let knownOriginalRoles: Set<String> = [
        "reimbursable_original", "partial_reimbursement", "full_reimbursement", "over_reimbursement",
        "pending_reimbursement"
    ]
    private static let knownOriginalTags: Set<String> = [
        "待报销", "部分报销", "已报销", "全部报销", "全额报销", "已全额报销", "超额报销",
        "报销原单", "reimbursable_original"
    ]
    private static let knownDiffRoles: Set<String> = [
        "reimbursement_diff"
    ]
    private static let knownDiffTags: Set<String> = [
        "报销差额", "reimbursement_diff"
    ]
    private static let knownOverageRoles: Set<String> = [
        "reimbursement_overage"
    ]
    private static let knownOverageTags: Set<String> = [
        "报销溢额", "reimbursement_overage"
    ]
    private static let knownRefundRoles: Set<String> = [
        "reimbursement_refund", "reimbursement_income"
    ]
    private static let knownRefundTags: Set<String> = [
        "报销回款", "报销退款", "报销收入", "reimbursement_refund", "reimbursement_income"
    ]
    private static let neutralRoles: Set<String> = [
        "none", "normal", "standard"
    ]

    private struct ParsedExpenseCandidate {
        let record: SpendSourceEntryRecord
        let key: SpendSourceEntryKey
        let date: EventCalendarDay?
        let currency: String
        let category: String
        let rawAmountCents: Int?
        let tags: [String]
        let note: String?
        let originalExpenseId: String?
        let evidenceRef: String?
        let reconciliationStatus: String?
        let reimbursementRole: String?
        let recordStatus: String?
        let payer: String?
    }

    private enum PreliminaryOutcome {
        case resolved(
            rawCents: Int,
            effectiveCents: Int,
            classification: SpendRowClassification,
            reason: String,
            anomalyKind: SpendAnomalyKind?,
            exclusionKind: SpendExclusionKind?
        )
        case pendingDelta(rawCents: Int)
        case pendingOverage(rawCents: Int)
    }

    private struct EvaluatedExpense {
        let parsed: ParsedExpenseCandidate
        let outcome: PreliminaryOutcome
    }

    /// Evaluates a single imported source entry's currency and link-eligibility classification
    /// without double-parsing or duplicating rules.
    public static func evaluateLinkEligibility(
        for record: SpendSourceEntryRecord
    ) -> (currency: String, classification: SpendRowClassification) {
        let parsed = parseExpense(record, timeZone: .current)
        let outcome = preliminaryClassify(parsed)
        let classification: SpendRowClassification
        switch outcome {
        case .resolved(_, _, let resolvedClass, _, _, _):
            classification = resolvedClass
        case .pendingDelta:
            classification = .reimbursementDeltaIncluded
        case .pendingOverage:
            classification = .reimbursementRefundIncluded
        }
        return (parsed.currency, classification)
    }

    public static func reconcile(
        sourceEntries: [SpendSourceEntryRecord],
        localEntries: [TimelineEntry],
        localResults: [LocalResult],
        links: [SpendCandidateLink],
        filter: SpendFilterCriteria = SpendFilterCriteria(),
        timeZone: TimeZone = .current
    ) -> SpendReconciliationSnapshot {
        let entryById = Dictionary(uniqueKeysWithValues: localEntries.map { ($0.id, $0) })
        let linkByCandidateId = Dictionary(uniqueKeysWithValues: links.map { ($0.localResultId, $0) })

        // Active confirmed PA-05 expense candidates only.
        let confirmedCandidates = localResults.filter {
            $0.category == .expenseCandidate && $0.state == .confirmed
        }

        // Map active links by typed source key -> confirmed candidate.
        var activeLinkBySourceKey: [SpendSourceEntryKey: (LocalResult, SpendCandidateLink)] = [:]
        for candidate in confirmedCandidates {
            if let link = linkByCandidateId[candidate.id], let sourceKey = link.sourceKey {
                activeLinkBySourceKey[sourceKey] = (candidate, link)
            }
        }

        // Pass 1: parse, compute coverage, and run local classification ONCE per expense.
        var evaluatedExpenses: [EvaluatedExpense] = []
        var allBudgetRollups: [SpendBudgetRollup] = []
        evaluatedExpenses.reserveCapacity(sourceEntries.count)

        var distinctDays: Set<EventCalendarDay> = []
        var minDay: EventCalendarDay?
        var maxDay: EventCalendarDay?
        var undatedCount = 0
        var hasBeforeBoundary = false
        var verifiedOriginalIds: Set<String> = []
        var verifiedOriginalDaysByCurrency: [String: Set<EventCalendarDay>] = [:]
        var expenseTitleBySourceKey: [SpendSourceEntryKey: String] = [:]

        for record in sourceEntries {
            let key = record.entry.categoryKey.lowercased()
            if key == "expense" {
                let parsed = parseExpense(record, timeZone: timeZone)
                expenseTitleBySourceKey[parsed.key] = record.entry.title

                if let day = parsed.date {
                    distinctDays.insert(day)
                    if let currentMin = minDay {
                        if day < currentMin { minDay = day }
                    } else {
                        minDay = day
                    }
                    if let currentMax = maxDay {
                        if day > currentMax { maxDay = day }
                    } else {
                        maxDay = day
                    }
                    if day < SpendMoney.atlasIncrementalBoundaryDay {
                        hasBeforeBoundary = true
                    }
                } else {
                    undatedCount += 1
                }

                let outcome = preliminaryClassify(parsed)
                if case .resolved(_, _, .reimbursableOriginalExcluded, _, _, _) = outcome {
                    verifiedOriginalIds.insert(record.entry.id)
                    if let day = parsed.date {
                        verifiedOriginalDaysByCurrency[parsed.currency, default: []].insert(day)
                    }
                }
                evaluatedExpenses.append(EvaluatedExpense(parsed: parsed, outcome: outcome))
            } else if key == "budget" {
                if let rollup = parseBudgetRollup(record) {
                    allBudgetRollups.append(rollup)
                }
            }
        }

        let coverage = SpendCoverageWindow(
            startDay: minDay,
            endDay: maxDay,
            distinctDayCount: distinctDays.count,
            undatedRowCount: undatedCount,
            hasEntriesBeforeBoundary: hasBeforeBoundary
        )

        // Pass 2: finalize deferred original-dependent classifications (delta/overage) and build rows.
        var allRows: [SpendAuditRow] = []
        allRows.reserveCapacity(evaluatedExpenses.count)
        var rowBySourceKey: [SpendSourceEntryKey: SpendAuditRow] = [:]
        rowBySourceKey.reserveCapacity(evaluatedExpenses.count)
        var currencySet: Set<String> = []
        var categorySet: Set<String> = []

        for evaluated in evaluatedExpenses {
            let parsed = evaluated.parsed
            currencySet.insert(parsed.currency)
            categorySet.insert(parsed.category)

            let linkedPair = activeLinkBySourceKey[parsed.key]
            let linkedCandidateId = linkedPair?.0.id
            let linkedCandidateSummary = linkedPair.flatMap { entryById[$0.0.entryId]?.summary }

            let row = finalizeRow(
                evaluated,
                verifiedOriginalIds: verifiedOriginalIds,
                verifiedOriginalDaysByCurrency: verifiedOriginalDaysByCurrency,
                linkedCandidateId: linkedCandidateId,
                linkedCandidateSummary: linkedCandidateSummary
            )
            allRows.append(row)
            rowBySourceKey[parsed.key] = row
        }

        // Pass 3: classify local expense candidates into linked vs unlinked (detect broken links!).
        var allUnlinkedCandidates: [SpendLocalCandidate] = []
        var allLinkedCandidates: [SpendLocalCandidate] = []
        var brokenLinkAnomalies: [SpendAnomaly] = []

        for result in confirmedCandidates {
            guard case .expenseCandidate(let cents) = result.kind else { continue }
            let timelineEntry = entryById[result.entryId]
            let summaryText = timelineEntry?.summary ?? "本机支出候选"
            let entryDay = timelineEntry?.eventDay
            currencySet.insert(SpendMoney.defaultCurrency)

            if let link = linkByCandidateId[result.id], let sourceKey = link.sourceKey {
                if let targetTitle = expenseTitleBySourceKey[sourceKey] {
                    allLinkedCandidates.append(SpendLocalCandidate(
                        localResult: result,
                        entrySummary: summaryText,
                        entryDay: entryDay,
                        amountCents: cents,
                        currency: SpendMoney.defaultCurrency,
                        activeLink: link,
                        linkedSourceTitle: targetTitle,
                        isBrokenLink: false
                    ))
                } else {
                    let broken = SpendLocalCandidate(
                        localResult: result,
                        entrySummary: summaryText,
                        entryDay: entryDay,
                        amountCents: cents,
                        currency: SpendMoney.defaultCurrency,
                        activeLink: link,
                        linkedSourceTitle: nil,
                        isBrokenLink: true
                    )
                    allUnlinkedCandidates.append(broken)
                    brokenLinkAnomalies.append(SpendAnomaly(
                        id: "broken-link|\(result.id.uuidString)",
                        kind: .brokenCandidateLink,
                        title: summaryText,
                        detail: "已关联的来源条目（\(sourceKey.entryId)）已不可用，未自动改绑同名条目（需核对）",
                        currency: SpendMoney.defaultCurrency,
                        amountCents: cents,
                        provenanceLine: "本机候选 · 原关联 \(sourceKey.sourceId) / \(sourceKey.entryId)"
                    ))
                }
            } else {
                allUnlinkedCandidates.append(SpendLocalCandidate(
                    localResult: result,
                    entrySummary: summaryText,
                    entryDay: entryDay,
                    amountCents: cents,
                    currency: SpendMoney.defaultCurrency,
                    activeLink: nil,
                    linkedSourceTitle: nil,
                    isBrokenLink: false
                ))
            }
        }

        // Pass 4: apply active filters consistently to rows, anomalies, candidates, and budget rollups.
        let normalizedFilterCurrency = filter.currency.map { SpendMoney.normalizedCurrency($0) }
        let normalizedFilterCategory: String? = {
            let trimmed = filter.category?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (trimmed?.isEmpty == false) ? trimmed : nil
        }()

        func matchesFilters(_ row: SpendAuditRow) -> Bool {
            if let targetCurrency = normalizedFilterCurrency, row.currency != targetCurrency {
                return false
            }
            if let targetCategory = normalizedFilterCategory, row.category != targetCategory {
                return false
            }
            return filter.status.matches(row)
        }

        var filteredRowsByCurrency: [String: [SpendAuditRow]] = [:]
        var filteredAnomalies: [SpendAnomaly] = []

        for row in allRows where matchesFilters(row) {
            filteredRowsByCurrency[row.currency, default: []].append(row)
            if let anomalyKind = row.anomalyKind {
                filteredAnomalies.append(SpendAnomaly(
                    id: "row|\(row.id)",
                    kind: anomalyKind,
                    title: row.title,
                    detail: row.reasonText,
                    currency: row.currency,
                    amountCents: row.rawAmountCents,
                    provenanceLine: row.provenanceLine
                ))
            }
        }

        let unlinkedAllowedByStatus = (filter.status == .all || filter.status == .needsReview)
        let unlinkedAllowedByCategory = (normalizedFilterCategory == nil)

        var filteredUnlinkedCandidates: [SpendLocalCandidate] = []
        var unlinkedByCurrency: [String: [SpendLocalCandidate]] = [:]
        if unlinkedAllowedByStatus && unlinkedAllowedByCategory {
            for candidate in allUnlinkedCandidates {
                if let targetCurrency = normalizedFilterCurrency, candidate.currency != targetCurrency {
                    continue
                }
                filteredUnlinkedCandidates.append(candidate)
                unlinkedByCurrency[candidate.currency, default: []].append(candidate)
            }
            for brokenAnomaly in brokenLinkAnomalies {
                if let targetCurrency = normalizedFilterCurrency, brokenAnomaly.currency != targetCurrency {
                    continue
                }
                filteredAnomalies.append(brokenAnomaly)
            }
        }

        let filteredLinkedCandidates = allLinkedCandidates.filter { candidate in
            guard let sourceKey = candidate.activeLink?.sourceKey,
                  let linkedRow = rowBySourceKey[sourceKey] else {
                return false
            }
            return matchesFilters(linkedRow)
        }

        let filteredBudgetRollups = allBudgetRollups.filter { rollup in
            if let targetCurrency = normalizedFilterCurrency, rollup.currency != targetCurrency {
                return false
            }
            if let targetCategory = normalizedFilterCategory, rollup.category != targetCategory {
                return false
            }
            return true
        }

        // Aggregate strictly per currency and per calendar day (with undated rows separated).
        let summaryCurrencies = Set(filteredRowsByCurrency.keys)
            .union(unlinkedByCurrency.keys)
            .sorted(by: currencySortOrder)

        let currencySummaries: [SpendCurrencySummary] = summaryCurrencies.map { currency in
            let rawRows = filteredRowsByCurrency[currency] ?? []
            var effectiveTotal = 0
            var includedCount = 0
            var linkedCount = 0
            var excludedCount = 0
            var anomalyCount = 0

            var datedBuckets: [EventCalendarDay: [SpendAuditRow]] = [:]
            var undatedRows: [SpendAuditRow] = []

            for row in rawRows {
                switch row.classification {
                case .includedActual, .reimbursementDeltaIncluded, .reimbursementRefundIncluded:
                    effectiveTotal += row.effectiveAmountCents
                    includedCount += 1
                case .needsReviewAnomaly:
                    anomalyCount += 1
                case .reimbursableOriginalExcluded, .excludedNonActual:
                    excludedCount += 1
                }
                if row.linkedCandidateId != nil {
                    linkedCount += 1
                }
                if let day = row.date {
                    datedBuckets[day, default: []].append(row)
                } else {
                    undatedRows.append(row)
                }
            }

            let sortedDays = datedBuckets.keys.sorted(by: >)
            var dayGroups: [SpendDayGroup] = []
            dayGroups.reserveCapacity(sortedDays.count + (undatedRows.isEmpty ? 0 : 1))
            var orderedRows: [SpendAuditRow] = []
            orderedRows.reserveCapacity(rawRows.count)

            for day in sortedDays {
                let dayRows = datedBuckets[day] ?? []
                var dayTotal = 0
                var dayIncluded = 0
                for r in dayRows where r.isIncludedInActual {
                    dayTotal += r.effectiveAmountCents
                    dayIncluded += 1
                }
                dayGroups.append(SpendDayGroup(
                    day: day,
                    currency: currency,
                    effectiveActualCents: dayTotal,
                    includedRowCount: dayIncluded,
                    rows: dayRows
                ))
                orderedRows.append(contentsOf: dayRows)
            }

            if !undatedRows.isEmpty {
                var undatedTotal = 0
                var undatedIncluded = 0
                for r in undatedRows where r.isIncludedInActual {
                    undatedTotal += r.effectiveAmountCents
                    undatedIncluded += 1
                }
                dayGroups.append(SpendDayGroup(
                    day: nil,
                    currency: currency,
                    effectiveActualCents: undatedTotal,
                    includedRowCount: undatedIncluded,
                    rows: undatedRows
                ))
                orderedRows.append(contentsOf: undatedRows)
            }

            let unlinked = unlinkedByCurrency[currency] ?? []
            let unlinkedCents = unlinked.reduce(0) { $0 + $1.amountCents }

            return SpendCurrencySummary(
                currency: currency,
                effectiveActualCents: effectiveTotal,
                includedRowCount: includedCount,
                linkedRowCount: linkedCount,
                excludedRowCount: excludedCount,
                anomalyRowCount: anomalyCount,
                unlinkedCandidateCents: unlinkedCents,
                unlinkedCandidateCount: unlinked.count,
                dayGroups: dayGroups,
                rows: orderedRows
            )
        }

        let availableCurrencies = currencySet.sorted(by: currencySortOrder)
        let availableCategories = categorySet.sorted()

        return SpendReconciliationSnapshot(
            coverage: coverage,
            currencySummaries: currencySummaries,
            allRows: allRows,
            availableCurrencies: availableCurrencies,
            availableCategories: availableCategories,
            unlinkedCandidates: filteredUnlinkedCandidates,
            linkedCandidates: filteredLinkedCandidates,
            anomalies: filteredAnomalies,
            budgetRollups: filteredBudgetRollups,
            totalSourceExpenseCount: evaluatedExpenses.count
        )
    }

    private static func currencySortOrder(_ lhs: String, _ rhs: String) -> Bool {
        if lhs == "CNY" && rhs != "CNY" { return true }
        if rhs == "CNY" && lhs != "CNY" { return false }
        return lhs < rhs
    }

    // MARK: - Parsing Helpers

    private static func parseExpense(
        _ record: SpendSourceEntryRecord,
        timeZone: TimeZone
    ) -> ParsedExpenseCandidate {
        let entry = record.entry
        let values = entry.values
        let date = parseCalendarDay(values["date"], timeZone: timeZone)
        let currency = SpendMoney.normalizedCurrency(stringValue(values["currency"]))
        let category = stringValue(values["category"]) ?? "未分类"

        let rawAmountCents: Int?
        if let centsVal = values["amount_cents"], case .int(let exact) = centsVal {
            rawAmountCents = Int(exactly: exact)
        } else if let amountVal = values["amount"] {
            rawAmountCents = SpendMoney.parseValueToCents(amountVal)
        } else {
            rawAmountCents = nil
        }

        let tags = parseTags(values["tags"])
        let note = stringValue(values["note"])
        let originalExpenseId = stringValue(values["original_expense_id"])
        let evidenceRef = normalizedEvidenceRef(values["evidence_ref"]) ?? normalizedEvidenceRef(values["voucher"])
        let reconciliationStatus = stringValue(values["reconciliation_status"])?.lowercased()
        let reimbursementRole = stringValue(values["reimbursement_role"])?.lowercased()
        let recordStatus = stringValue(values["record_status"])?.lowercased()
        let payer = stringValue(values["payer"])?.lowercased()

        return ParsedExpenseCandidate(
            record: record,
            key: SpendSourceEntryKey(sourceId: entry.sourceId, entryId: entry.id),
            date: date,
            currency: currency,
            category: category,
            rawAmountCents: rawAmountCents,
            tags: tags,
            note: note,
            originalExpenseId: originalExpenseId,
            evidenceRef: evidenceRef,
            reconciliationStatus: reconciliationStatus,
            reimbursementRole: reimbursementRole,
            recordStatus: recordStatus,
            payer: payer
        )
    }

    private static func normalizedEvidenceRef(_ value: PackageValue?) -> String? {
        guard let raw = stringValue(value) else { return nil }
        let lowered = raw.lowercased()
        if lowered == "none" || lowered == "missing" || lowered == "null" {
            return nil
        }
        return raw
    }

    private static func parseBudgetRollup(_ record: SpendSourceEntryRecord) -> SpendBudgetRollup? {
        let entry = record.entry
        let values = entry.values
        let spentCents: Int
        if let spentVal = values["spent"], let parsed = SpendMoney.parseValueToCents(spentVal) {
            spentCents = parsed
        } else if let amountVal = values["amount"], let parsed = SpendMoney.parseValueToCents(amountVal) {
            spentCents = parsed
        } else {
            spentCents = 0
        }
        let limitCents = values["limit"].flatMap { SpendMoney.parseValueToCents($0) }
        let txCount: Int?
        if let rawCount = values["tx_count"] {
            switch rawCount {
            case .int(let n): txCount = Int(exactly: n)
            case .string(let s): txCount = Int(s.trimmingCharacters(in: .whitespacesAndNewlines))
            default: txCount = nil
            }
        } else {
            txCount = nil
        }

        return SpendBudgetRollup(
            sourceId: entry.sourceId,
            entryId: entry.id,
            spaceName: record.spaceName,
            title: entry.title,
            category: stringValue(values["category"]) ?? entry.title,
            currency: SpendMoney.normalizedCurrency(stringValue(values["currency"])),
            spentCents: spentCents,
            limitCents: limitCents,
            txCount: txCount,
            period: stringValue(values["period"]),
            observedAt: entry.provenance.observedAt
        )
    }

    // MARK: - Single-Pass Preliminary Classification + Finalization

    private static func preliminaryClassify(_ item: ParsedExpenseCandidate) -> PreliminaryOutcome {
        guard let rawCents = item.rawAmountCents else {
            return .resolved(
                rawCents: 0,
                effectiveCents: 0,
                classification: .needsReviewAnomaly,
                reason: "金额无效或缺失，未计入实际（需核对）",
                anomalyKind: .invalidAmount,
                exclusionKind: nil
            )
        }

        // Step A: Explicit non-actual exclusion statuses (void, other-payer, plan, unverified).
        if let nonActual = nonActualStatus(for: item) {
            switch nonActual {
            case .voided:
                return .resolved(
                    rawCents: rawCents,
                    effectiveCents: 0,
                    classification: .excludedNonActual,
                    reason: "作废（未计入实际）",
                    anomalyKind: nil,
                    exclusionKind: .voided
                )
            case .otherPayer:
                return .resolved(
                    rawCents: rawCents,
                    effectiveCents: 0,
                    classification: .excludedNonActual,
                    reason: "他付（未计入实际）",
                    anomalyKind: nil,
                    exclusionKind: .otherPayer
                )
            case .unoccurredPlan:
                return .resolved(
                    rawCents: rawCents,
                    effectiveCents: 0,
                    classification: .excludedNonActual,
                    reason: "未发生计划（未计入实际）",
                    anomalyKind: nil,
                    exclusionKind: .unoccurredPlan
                )
            case .unverified:
                return .resolved(
                    rawCents: rawCents,
                    effectiveCents: 0,
                    classification: .needsReviewAnomaly,
                    reason: "未核对（未计入实际，需核对）",
                    anomalyKind: .unverifiedStatus,
                    exclusionKind: nil
                )
            }
        }

        // Step B: Unknown reimbursement tag/role stays conservative and flags anomaly.
        if let unknownMarker = unknownReimbursementMarker(for: item) {
            return .resolved(
                rawCents: rawCents,
                effectiveCents: 0,
                classification: .needsReviewAnomaly,
                reason: "未知报销标签「\(unknownMarker)」，未计入实际（需核对）",
                anomalyKind: .unknownReimbursementTag,
                exclusionKind: nil
            )
        }

        // Step C: Missing raw reconciliation evidence / voucher.
        // Bare `status == "已核"` or `reconciliation_status == "verified"` NEVER satisfies this check without an explicit voucher/evidence_ref.
        if !hasVerifiedEvidence(for: item) {
            return .resolved(
                rawCents: rawCents,
                effectiveCents: 0,
                classification: .needsReviewAnomaly,
                reason: "缺原始对账凭证，标为未核实（未计入实际，需核对）",
                anomalyKind: .missingVoucher,
                exclusionKind: nil
            )
        }

        // Step D: Explicit verified reimbursement rules (Atlas / Kapi).
        if isExplicitReimbursableOriginal(item) {
            return .resolved(
                rawCents: rawCents,
                effectiveCents: 0,
                classification: .reimbursableOriginalExcluded,
                reason: "已明确报销原单（剔除）",
                anomalyKind: nil,
                exclusionKind: .reimbursableOriginal
            )
        }

        if isReimbursementDelta(item) {
            return .pendingDelta(rawCents: rawCents)
        }

        if isReimbursementOverage(item) {
            return .pendingOverage(rawCents: rawCents)
        }

        // Standalone or paired explicit reimbursement refund deducts from effective actuals,
        // preserving true rawAmountCents without overwriting it.
        if isExplicitReimbursementRefund(item) {
            let signedRefund = rawCents > 0 ? -rawCents : rawCents
            return .resolved(
                rawCents: rawCents,
                effectiveCents: signedRefund,
                classification: .reimbursementRefundIncluded,
                reason: "报销回款（负值计入）",
                anomalyKind: nil,
                exclusionKind: nil
            )
        }

        // Step E: Verified normal actual expense (including ordinary negative merchant refunds/credits).
        return .resolved(
            rawCents: rawCents,
            effectiveCents: rawCents,
            classification: .includedActual,
            reason: rawCents < 0 ? "退款冲减（计入实际）" : "计入实际",
            anomalyKind: nil,
            exclusionKind: nil
        )
    }

    private static func finalizeRow(
        _ evaluated: EvaluatedExpense,
        verifiedOriginalIds: Set<String>,
        verifiedOriginalDaysByCurrency: [String: Set<EventCalendarDay>],
        linkedCandidateId: UUID?,
        linkedCandidateSummary: String?
    ) -> SpendAuditRow {
        let item = evaluated.parsed
        let entry = item.record.entry

        func buildRow(
            rawCents: Int,
            effectiveCents: Int,
            classification: SpendRowClassification,
            reason: String,
            anomalyKind: SpendAnomalyKind? = nil,
            exclusionKind: SpendExclusionKind? = nil
        ) -> SpendAuditRow {
            SpendAuditRow(
                provenance: entry.provenance,
                spaceName: item.record.spaceName,
                title: entry.title,
                category: item.category,
                date: item.date,
                currency: item.currency,
                rawAmountCents: rawCents,
                effectiveAmountCents: effectiveCents,
                classification: classification,
                reasonText: reason,
                anomalyKind: anomalyKind,
                exclusionKind: exclusionKind,
                tags: item.tags,
                note: item.note,
                originalExpenseId: item.originalExpenseId,
                evidenceRef: item.evidenceRef,
                linkedCandidateId: linkedCandidateId,
                linkedCandidateSummary: linkedCandidateSummary
            )
        }

        switch evaluated.outcome {
        case .resolved(let rawCents, let effectiveCents, let classification, let baseReason, let anomalyKind, let exclusionKind):
            let finalReason: String
            if classification == .includedActual, linkedCandidateId != nil {
                finalReason = "计入实际 · 已关联候选（不重复加总）"
            } else {
                finalReason = baseReason
            }
            return buildRow(
                rawCents: rawCents,
                effectiveCents: effectiveCents,
                classification: classification,
                reason: finalReason,
                anomalyKind: anomalyKind,
                exclusionKind: exclusionKind
            )

        case .pendingDelta(let rawCents):
            let hasOriginal = matchesOriginalExpense(
                item,
                verifiedOriginalIds: verifiedOriginalIds,
                verifiedOriginalDaysByCurrency: verifiedOriginalDaysByCurrency
            )
            if hasOriginal {
                return buildRow(
                    rawCents: rawCents,
                    effectiveCents: rawCents,
                    classification: .reimbursementDeltaIncluded,
                    reason: "报销差额（计入）"
                )
            } else {
                return buildRow(
                    rawCents: rawCents,
                    effectiveCents: 0,
                    classification: .needsReviewAnomaly,
                    reason: "跨天报销差额缺少原单，未计入实际（需核对）",
                    anomalyKind: .crossDayMissingOriginal
                )
            }

        case .pendingOverage(let rawCents):
            let hasOriginal = matchesOriginalExpense(
                item,
                verifiedOriginalIds: verifiedOriginalIds,
                verifiedOriginalDaysByCurrency: verifiedOriginalDaysByCurrency
            )
            if hasOriginal {
                let signedOverage = rawCents > 0 ? -rawCents : rawCents
                return buildRow(
                    rawCents: rawCents,
                    effectiveCents: signedOverage,
                    classification: .reimbursementRefundIncluded,
                    reason: "报销溢额（负值计入）"
                )
            } else {
                return buildRow(
                    rawCents: rawCents,
                    effectiveCents: 0,
                    classification: .needsReviewAnomaly,
                    reason: "跨天报销溢额缺少原单，未计入实际（需核对）",
                    anomalyKind: .crossDayMissingOriginal
                )
            }
        }
    }

    private enum NonActualStatus {
        case voided
        case otherPayer
        case unoccurredPlan
        case unverified
    }

    private static func nonActualStatus(for item: ParsedExpenseCandidate) -> NonActualStatus? {
        let entryStatus = item.record.entry.status.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let entryPhase = item.record.entry.phase.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let loweredTags = Set(item.tags.map { $0.lowercased() })

        if item.recordStatus.map({ voidMarkers.contains($0) }) == true
            || voidMarkers.contains(entryStatus)
            || !loweredTags.isDisjoint(with: voidMarkers) {
            return .voided
        }

        if let payer = item.payer, !payer.isEmpty, !selfPayerMarkers.contains(payer) {
            return .otherPayer
        }
        if item.recordStatus.map({ otherPayerMarkers.contains($0) }) == true
            || otherPayerMarkers.contains(entryStatus)
            || !loweredTags.isDisjoint(with: otherPayerMarkers) {
            return .otherPayer
        }

        if item.recordStatus.map({ planMarkers.contains($0) }) == true
            || planMarkers.contains(entryStatus)
            || entryPhase == "plan"
            || !loweredTags.isDisjoint(with: planMarkers) {
            return .unoccurredPlan
        }

        if item.recordStatus.map({ unverifiedStatusMarkers.contains($0) }) == true
            || item.reconciliationStatus.map({ unverifiedStatusMarkers.contains($0) }) == true
            || unverifiedStatusMarkers.contains(entryStatus)
            || !loweredTags.isDisjoint(with: unverifiedStatusMarkers) {
            return .unverified
        }

        return nil
    }

    private static func unknownReimbursementMarker(for item: ParsedExpenseCandidate) -> String? {
        if let role = item.reimbursementRole, !role.isEmpty {
            let isKnown = knownOriginalRoles.contains(role)
                || knownDiffRoles.contains(role)
                || knownOverageRoles.contains(role)
                || knownRefundRoles.contains(role)
                || neutralRoles.contains(role)
            if !isKnown {
                return role
            }
        }
        for tag in item.tags {
            let lowered = tag.lowercased()
            guard lowered.contains("报销") || lowered.contains("reimb") else { continue }
            let isKnown = knownOriginalTags.contains(tag)
                || knownOriginalTags.contains(lowered)
                || knownDiffTags.contains(tag)
                || knownDiffTags.contains(lowered)
                || knownOverageTags.contains(tag)
                || knownOverageTags.contains(lowered)
                || knownRefundTags.contains(tag)
                || knownRefundTags.contains(lowered)
            if !isKnown {
                return tag
            }
        }
        return nil
    }

    /// Strict raw-evidence check: requires an explicit non-empty `evidence_ref` or `voucher`.
    /// Never treats bare `entry.status == "已核"` or `reconciliation_status == "verified"` as verified without raw evidence.
    private static func hasVerifiedEvidence(for item: ParsedExpenseCandidate) -> Bool {
        if let recon = item.reconciliationStatus {
            if missingVoucherMarkers.contains(recon) || unverifiedStatusMarkers.contains(recon) {
                return false
            }
        }
        return item.evidenceRef != nil
    }

    private static func isExplicitReimbursableOriginal(_ item: ParsedExpenseCandidate) -> Bool {
        if let role = item.reimbursementRole, knownOriginalRoles.contains(role) {
            return true
        }
        return item.tags.contains { tag in
            knownOriginalTags.contains(tag) || knownOriginalTags.contains(tag.lowercased())
        }
    }

    private static func isReimbursementDelta(_ item: ParsedExpenseCandidate) -> Bool {
        if let role = item.reimbursementRole, knownDiffRoles.contains(role) {
            return true
        }
        if item.tags.contains(where: { knownDiffTags.contains($0) || knownDiffTags.contains($0.lowercased()) }) {
            return true
        }
        let title = item.record.entry.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if title == "报销差额" { return true }
        if item.note == "报销差额" { return true }
        return false
    }

    private static func isReimbursementOverage(_ item: ParsedExpenseCandidate) -> Bool {
        if let role = item.reimbursementRole, knownOverageRoles.contains(role) {
            return true
        }
        if item.tags.contains(where: { knownOverageTags.contains($0) || knownOverageTags.contains($0.lowercased()) }) {
            return true
        }
        let title = item.record.entry.title
        let note = item.note ?? ""
        return title.contains("报销溢额") || note.contains("报销溢额")
    }

    private static func isExplicitReimbursementRefund(_ item: ParsedExpenseCandidate) -> Bool {
        if let role = item.reimbursementRole, knownRefundRoles.contains(role) {
            return true
        }
        if item.tags.contains(where: { knownRefundTags.contains($0) || knownRefundTags.contains($0.lowercased()) }) {
            return true
        }
        let title = item.record.entry.title
        let note = item.note ?? ""
        return title.contains("报销回款") || title.contains("报销退款") || title.contains("报销收入")
            || note.contains("报销回款") || note.contains("报销退款") || note.contains("报销收入")
    }

    private static func matchesOriginalExpense(
        _ item: ParsedExpenseCandidate,
        verifiedOriginalIds: Set<String>,
        verifiedOriginalDaysByCurrency: [String: Set<EventCalendarDay>]
    ) -> Bool {
        if let origId = item.originalExpenseId, !origId.isEmpty {
            return verifiedOriginalIds.contains(origId)
        }
        if let day = item.date,
           let days = verifiedOriginalDaysByCurrency[item.currency],
           days.contains(day) {
            return true
        }
        return false
    }

    // MARK: - Value Decoding Helpers

    private static func stringValue(_ value: PackageValue?) -> String? {
        guard let value else { return nil }
        switch value {
        case .string(let s):
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        default:
            return nil
        }
    }

    private static func parseCalendarDay(_ value: PackageValue?, timeZone: TimeZone) -> EventCalendarDay? {
        guard let raw = stringValue(value) else { return nil }
        // Fast path for pure local calendar dates (`YYYY-MM-DD`): keep as-is without inventing a time or TZ shift.
        if raw.count == 10 {
            return EventCalendarDay(isoString: raw)
        }
        // Full ISO-8601 timestamps with explicit UTC `Z` or numeric offset (e.g. `2026-12-20T16:30:00Z`)
        // resolve to their local calendar day in `timeZone`.
        if raw.contains("T") || raw.contains("t"), let instant = SpaceDateFormatter.parseISO8601(raw) {
            return EventCalendarDay(date: instant, timeZone: timeZone)
        }
        let prefix = raw.count >= 10 ? String(raw.prefix(10)) : raw
        return EventCalendarDay(isoString: prefix)
    }

    private static func parseTags(_ value: PackageValue?) -> [String] {
        guard let value else { return [] }
        switch value {
        case .array(let items):
            return items.compactMap { item in
                if case .string(let s) = item {
                    let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
                    return trimmed.isEmpty ? nil : trimmed
                }
                return nil
            }
        case .string(let s):
            return s
                .replacingOccurrences(of: "、", with: ",")
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        default:
            return []
        }
    }
}
