import Foundation

// MARK: - Intent Validation (Constrained Queries Only, No Free-Form SQL, Ambiguity Guard)

public enum SpendAskIntentValidator {
    private static let ambiguousTimeMarkers: [String] = [
        "最近", "这几天", "前几天", "前阵子", "近来", "近期", "一段时间", "这段时间", "那几天", "近几天"
    ]

    private static let explicitWindowMarkers: [String] = [
        "本周", "这周", "这一周", "这星期", "本星期",
        "上周", "上一周", "上星期",
        "本月", "这个月", "这一月"
    ]

    private static let forbiddenSQLPatterns: [String] = [
        "select ", "drop ", "delete ", "update ", "insert ",
        "pragma ", "union ", "alter ", "create table", "sqlite_master",
        "exec(", "execute ", "--;", ";--"
    ]

    /// Detects whether a question uses an ambiguous time phrase (e.g., "最近花了多少", "这几天花多少")
    /// without specifying a concrete supported window or explicit `YYYY-MM-DD` date.
    public static func isAmbiguousTimeQuestion(_ question: String) -> Bool {
        let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if containsExplicitWindow(in: trimmed) || containsExplicitISODate(in: trimmed) {
            return false
        }
        return ambiguousTimeMarkers.contains { trimmed.contains($0) }
    }

    public static func containsForbiddenSQL(_ text: String) -> Bool {
        let lowered = text.lowercased()
        return forbiddenSQLPatterns.contains { lowered.contains($0) }
    }

    private static func containsExplicitWindow(in text: String) -> Bool {
        explicitWindowMarkers.contains { text.contains($0) }
    }

    private static func containsExplicitISODate(in text: String) -> Bool {
        let chars = Array(text)
        guard chars.count >= 10 else { return false }
        for i in 0...(chars.count - 10) {
            let slice = String(chars[i..<(i + 10)])
            if EventCalendarDay(strictISOString: slice) != nil {
                return true
            }
        }
        return false
    }

    /// Validates a `SpendAskIntentResponse` returned by any channel before local execution.
    /// - Rejects protocol mismatch, request ID mismatch, or any free-form SQL attempt.
    /// - Forces clarification when the user's question is temporally ambiguous (never guesses).
    /// - Validates explicit custom date ranges cleanly.
    public static func validate(
        _ response: SpendAskIntentResponse,
        for request: SpendAskIntentRequest
    ) throws -> SpendAskIntentResolution {
        guard response.protocolVersion == SpendAskProtocol.currentVersion else {
            throw SpendAskIntentChannelError.malformedOutput("协议版本不匹配")
        }
        guard response.requestId == request.requestId else {
            throw SpendAskIntentChannelError.malformedOutput("响应请求标识不匹配")
        }
        if let sql = response.attemptedFreeFormSQL, !sql.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw SpendAskIntentChannelError.unauthorizedQuery("禁止自由 SQL 查询，仅支持限定时间范围的消费统计")
        }
        if containsForbiddenSQL(request.question) {
            throw SpendAskIntentChannelError.unauthorizedQuery("仅支持限定时间范围的消费统计，不支持任意代码或 SQL 查询")
        }

        // Strict ambiguity guard: never guess a date window when the question itself is ambiguous.
        if isAmbiguousTimeQuestion(request.question) {
            switch response.resolution {
            case .needsClarification(let prompt, let options):
                let validOptions = options.filter { !$0.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                if !validOptions.isEmpty {
                    return .needsClarification(
                        prompt: prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? "时间范围不明确，请先选择要统计的区间"
                            : prompt,
                        options: validOptions
                    )
                }
                return .needsClarification(
                    prompt: "“\(request.question)”时间范围不明确，请先选择具体区间",
                    options: SpendAskClarificationOption.defaultWindowOptions
                )
            case .resolved, .unsupported:
                return .needsClarification(
                    prompt: "“\(request.question)”时间范围不明确，请先选择具体区间",
                    options: SpendAskClarificationOption.defaultWindowOptions
                )
            }
        }

        switch response.resolution {
        case .resolved(let metric, let windowKind, let startISO, let endISO):
            if windowKind == .customRange {
                guard let startISO,
                      let endISO,
                      let startDay = EventCalendarDay(strictISOString: startISO),
                      let endDay = EventCalendarDay(strictISOString: endISO),
                      endDay >= startDay else {
                    throw SpendAskIntentChannelError.malformedOutput("自定义日期范围无效")
                }
            }
            return .resolved(
                metric: metric,
                windowKind: windowKind,
                customStartDayISO: startISO,
                customEndDayInclusiveISO: endISO
            )
        case .needsClarification(let prompt, let options):
            let validOptions = options.filter { !$0.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            guard !validOptions.isEmpty else {
                throw SpendAskIntentChannelError.malformedOutput("澄清选项为空")
            }
            let safePrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "请先选择具体时间范围"
                : prompt
            return .needsClarification(prompt: safePrompt, options: validOptions)
        case .unsupported(let reason):
            let safeReason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
            return .unsupported(reason: safeReason.isEmpty ? "当前仅支持查询限定时间范围内的消费合计与凭证" : safeReason)
        }
    }
}

// MARK: - Deterministic Financial Ask Engine (Reuses PA-10 Semantics)

/// Deterministic spend query evaluator backed directly by PA-10's `SpendReconciliationEngine`.
/// - Reuses exact PA-10 rules: verified actuals, refund netting, reimbursement exclusion/delta/refund,
///   multi-currency separation, void/other-payer/plan exclusion, anomaly flagging.
/// - Derives every reported currency total directly from the exact same immutable `[SpendAskCitation]`
///   array so reported amounts and cited vouchers can NEVER diverge.
/// - Discloses actual imported coverage range and missing-day gaps inside the requested window.
/// - Never reports `¥0.00` when the window has no imported/included spend rows.
public enum SpendAskEngine {
    public static func evaluate(
        question: String,
        requestId: String,
        window: SpendAskResolvedWindow,
        channelVersion: String,
        sourceEntries: [SpendSourceEntryRecord],
        localEntries: [TimelineEntry] = [],
        localResults: [LocalResult] = [],
        links: [SpendCandidateLink] = [],
        referenceDate: Date,
        timeZone: TimeZone
    ) -> SpendAskRecord {
        let snapshot = SpendReconciliationEngine.reconcile(
            sourceEntries: sourceEntries,
            localEntries: localEntries,
            localResults: localResults,
            links: links,
            timeZone: timeZone
        )

        let today = EventCalendarDay(date: referenceDate, timeZone: timeZone)
        let windowStart = window.startDay
        let windowEndInclusive = window.endDayInclusive

        var windowIncludedByCurrency: [String: [SpendAskCitation]] = [:]
        var windowImportedDays: Set<EventCalendarDay> = []
        var minWindowDay: EventCalendarDay?
        var maxWindowDay: EventCalendarDay?
        var excludedNonActualCount = 0
        var needsReviewCount = 0
        var referencedSourceIdSet: Set<String> = []

        for row in snapshot.allRows {
            guard let day = row.date, window.contains(day) else { continue }
            referencedSourceIdSet.insert(row.sourceId)
            windowImportedDays.insert(day)

            if let currentMin = minWindowDay {
                if day < currentMin { minWindowDay = day }
            } else {
                minWindowDay = day
            }
            if let currentMax = maxWindowDay {
                if day > currentMax { maxWindowDay = day }
            } else {
                maxWindowDay = day
            }

            if row.isIncludedInActual {
                let citation = SpendAskCitation(auditRow: row, day: day)
                windowIncludedByCurrency[citation.currency, default: []].append(citation)
            } else if row.isNeedsReview {
                needsReviewCount += 1
            } else if row.isExcluded {
                excludedNonActualCount += 1
            }
        }

        // Build per-currency totals strictly from the immutable citations array (single source of truth).
        let sortedCurrencies = windowIncludedByCurrency.keys.sorted(by: currencySortOrder)
        var currencyTotals: [SpendAskCurrencyTotal] = []
        currencyTotals.reserveCapacity(sortedCurrencies.count)

        for currency in sortedCurrencies {
            let orderedCitations = (windowIncludedByCurrency[currency] ?? []).sorted { lhs, rhs in
                if lhs.dayISO != rhs.dayISO { return lhs.dayISO > rhs.dayISO }
                if lhs.sourceId != rhs.sourceId { return lhs.sourceId < rhs.sourceId }
                return lhs.entryId < rhs.entryId
            }
            let exactTotalCents = orderedCitations.reduce(0) { $0 + $1.effectiveAmountCents }
            currencyTotals.append(
                SpendAskCurrencyTotal(
                    currency: currency,
                    effectiveTotalCents: exactTotalCents,
                    citedRowCount: orderedCitations.count,
                    citations: orderedCitations
                )
            )
        }

        let hasAnyImportedSpendData = snapshot.totalSourceExpenseCount > 0
        let hasIncludedRowsInWindow = !currencyTotals.isEmpty

        let expectedElapsedDays: Int = {
            guard let start = windowStart, let endIncl = windowEndInclusive, endIncl >= start else {
                return 0
            }
            let effectiveEnd: EventCalendarDay
            switch window.kind {
            case .thisWeek, .thisMonth, .customRange:
                var candidateEnd = min(endIncl, max(today, start))
                if let maxImported = maxWindowDay, maxImported > candidateEnd {
                    candidateEnd = min(endIncl, maxImported)
                }
                effectiveEnd = candidateEnd
            case .lastWeek:
                effectiveEnd = endIncl
            }
            return max(1, start.days(until: effectiveEnd) + 1)
        }()

        let distinctWindowDays = windowImportedDays.count
        let missingDayCount = max(0, expectedElapsedDays - distinctWindowDays)
        let undatedCount = snapshot.coverage.undatedRowCount

        let disclosureText: String
        let gapNoticeText: String?

        if !hasAnyImportedSpendData {
            disclosureText = "暂无已导入流水（尚未导入消费明细，不按 0 元统计）"
            gapNoticeText = nil
        } else if minWindowDay == nil || maxWindowDay == nil {
            let overallHint: String
            if let overallStart = snapshot.coverage.startDay, let overallEnd = snapshot.coverage.endDay {
                overallHint = "；当前库内已导入范围为 \(overallStart.isoString) 至 \(overallEnd.isoString)"
            } else {
                overallHint = ""
            }
            disclosureText = "所选范围内暂无已导入流水（不按 0 元统计\(overallHint)）"
            gapNoticeText = undatedCount > 0 ? "另含 \(undatedCount) 条无日期流水，未纳入按日范围" : nil
        } else if !hasIncludedRowsInWindow {
            let minText = minWindowDay!.isoString
            let maxText = maxWindowDay!.isoString
            let rangeText = minText == maxText ? minText : "\(minText) 至 \(maxText)"
            disclosureText = "已导入范围：\(rangeText)（窗内仅有 \(excludedNonActualCount + needsReviewCount) 条已排除或待核对记录，暂无计入实际消费，不按 0 元统计）"
            gapNoticeText = missingDayCount > 0
                ? "所选窗口内缺少 \(missingDayCount) 天未导入（缺日不补零）"
                : nil
        } else {
            let minText = minWindowDay!.isoString
            let maxText = maxWindowDay!.isoString
            let rangeText = minText == maxText ? minText : "\(minText) 至 \(maxText)"
            disclosureText = "已导入范围：\(rangeText)（窗内覆盖 \(distinctWindowDays)/\(expectedElapsedDays) 天，非完整账单）"
            var notes: [String] = []
            if missingDayCount > 0 {
                notes.append("缺少 \(missingDayCount) 天未导入，请核对覆盖范围（缺日不补零）")
            }
            if excludedNonActualCount > 0 {
                notes.append("已按口径剔除 \(excludedNonActualCount) 条非实际/报销原单记录")
            }
            if needsReviewCount > 0 {
                notes.append("另有 \(needsReviewCount) 条待核对记录未计入合计")
            }
            if undatedCount > 0 {
                notes.append("另有 \(undatedCount) 条无日期流水未纳入按日汇总")
            }
            gapNoticeText = notes.isEmpty ? nil : notes.joined(separator: "；")
        }

        let coverage = SpendAskCoverageInfo(
            hasAnyImportedSpendData: hasAnyImportedSpendData,
            hasIncludedRowsInWindow: hasIncludedRowsInWindow,
            windowImportedStartDayISO: minWindowDay?.isoString,
            windowImportedEndDayISO: maxWindowDay?.isoString,
            distinctImportedDaysInWindow: distinctWindowDays,
            expectedElapsedDaysInWindow: expectedElapsedDays,
            missingDayCount: missingDayCount,
            excludedNonActualCountInWindow: excludedNonActualCount,
            needsReviewCountInWindow: needsReviewCount,
            undatedSourceCount: undatedCount,
            disclosureText: disclosureText,
            gapNoticeText: gapNoticeText
        )

        let status: SpendAskAnswerStatus = hasIncludedRowsInWindow ? .answered : .emptyNoData

        // If an empty-window card disclosed overall imported coverage dates from existing sources,
        // track those source IDs too so revoking them clears even the overall imported date range.
        if referencedSourceIdSet.isEmpty && hasAnyImportedSpendData {
            for row in snapshot.allRows {
                referencedSourceIdSet.insert(row.sourceId)
            }
        }

        return SpendAskRecord(
            requestId: requestId,
            question: question.trimmingCharacters(in: .whitespacesAndNewlines),
            window: window,
            status: status,
            channelVersion: channelVersion,
            referencedSourceIds: referencedSourceIdSet.sorted(),
            currencyTotals: currencyTotals,
            coverage: coverage,
            invalidationReason: nil,
            createdAt: referenceDate,
            updatedAt: referenceDate
        )
    }

    private static func currencySortOrder(_ lhs: String, _ rhs: String) -> Bool {
        if lhs == "CNY" && rhs != "CNY" { return true }
        if rhs == "CNY" && lhs != "CNY" { return false }
        return lhs < rhs
    }
}
