import Foundation

// MARK: - Exact Integer-Cent Money Utilities

public enum SpendMoney {
    public static let defaultCurrency = "CNY"
    public static let atlasIncrementalBoundaryDay = EventCalendarDay(year: 2026, month: 12, day: 13)

    /// Exact decimal string parsing into signed integer minor units (cents) without binary floating point.
    /// Accepts optional leading +/- sign, optional ASCII thousands commas, and at most 2 fractional digits.
    public static func parseDecimalStringToCents(_ raw: String) -> Int? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        var isNegative = false
        if text.hasPrefix("-") {
            isNegative = true
            text.removeFirst()
        } else if text.hasPrefix("+") {
            text.removeFirst()
        }
        text = text.replacingOccurrences(of: ",", with: "")
        guard !text.isEmpty else { return nil }

        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 1 || parts.count == 2 else { return nil }

        let majorPart = String(parts[0])
        guard !majorPart.isEmpty, majorPart.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }

        var minorCents = 0
        if parts.count == 2 {
            let fraction = String(parts[1])
            guard !fraction.isEmpty, fraction.count <= 2, fraction.allSatisfy({ $0.isASCII && $0.isNumber }) else {
                return nil
            }
            let padded = fraction + String(repeating: "0", count: 2 - fraction.count)
            guard let parsed = Int(padded) else { return nil }
            minorCents = parsed
        }

        guard let major = Int(majorPart) else { return nil }
        let (scaled, mulOverflow) = major.multipliedReportingOverflow(by: 100)
        guard !mulOverflow else { return nil }
        let (magnitude, addOverflow) = scaled.addingReportingOverflow(minorCents)
        guard !addOverflow else { return nil }

        if isNegative {
            return magnitude == 0 ? 0 : -magnitude
        }
        return magnitude
    }

    /// Parses a JSON `PackageValue` representing major currency units into exact integer cents.
    public static func parseValueToCents(_ value: PackageValue) -> Int? {
        switch value {
        case .int(let int64Value):
            guard let major = Int(exactly: int64Value) else { return nil }
            let (scaled, overflow) = major.multipliedReportingOverflow(by: 100)
            return overflow ? nil : scaled
        case .double(let doubleValue):
            guard doubleValue.isFinite else { return nil }
            let text = String(doubleValue)
            if text.contains("e") || text.contains("E") {
                return nil
            }
            return parseDecimalStringToCents(text)
        case .string(let stringValue):
            return parseDecimalStringToCents(stringValue)
        default:
            return nil
        }
    }

    /// Formats signed integer cents with an explicit currency symbol or code.
    public static func format(cents: Int, currency: String) -> String {
        let code = normalizedCurrency(currency)
        let isNegative = cents < 0
        let magnitude = cents.magnitude
        let major = magnitude / 100
        let minor = magnitude % 100
        let minorText = minor < 10 ? "0\(minor)" : "\(minor)"
        let sign = isNegative ? "-" : ""

        switch code {
        case "CNY":
            return "\(sign)¥\(major).\(minorText)"
        case "USD":
            return "\(sign)$\(major).\(minorText)"
        case "EUR":
            return "\(sign)€\(major).\(minorText)"
        case "HKD":
            return "\(sign)HK$\(major).\(minorText)"
        case "GBP":
            return "\(sign)£\(major).\(minorText)"
        default:
            return "\(sign)\(code) \(major).\(minorText)"
        }
    }

    public static func normalizedCurrency(_ raw: String?) -> String {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return defaultCurrency
        }
        let upper = trimmed.uppercased()
        if upper == "RMB" || upper == "¥" || upper == "￥" || upper == "人民币" {
            return "CNY"
        }
        return upper
    }

    public static func currencyDisplayName(_ code: String) -> String {
        switch normalizedCurrency(code) {
        case "CNY": return "人民币 (CNY)"
        case "USD": return "美元 (USD)"
        case "JPY": return "日元 (JPY)"
        case "HKD": return "港币 (HKD)"
        case "EUR": return "欧元 (EUR)"
        case "GBP": return "英镑 (GBP)"
        default: return normalizedCurrency(code)
        }
    }
}

// MARK: - Typed Source Entry Key

public struct SpendSourceEntryKey: Hashable, Sendable, Equatable {
    public let sourceId: String
    public let entryId: String

    public init(sourceId: String, entryId: String) {
        self.sourceId = sourceId
        self.entryId = entryId
    }
}

// MARK: - Candidate Link Persistence Models

public enum SpendCandidateLinkState: String, Sendable, Equatable, Hashable {
    case linked
    case detached
}

public struct SpendCandidateLink: Identifiable, Sendable, Equatable, Hashable {
    public var id: UUID { localResultId }
    public let localResultId: UUID
    public let sourceId: String?
    public let sourceEntryId: String?
    public let state: SpendCandidateLinkState
    public let revision: Int
    public let updatedAt: Date

    public init(
        localResultId: UUID,
        sourceId: String?,
        sourceEntryId: String?,
        state: SpendCandidateLinkState,
        revision: Int,
        updatedAt: Date
    ) {
        self.localResultId = localResultId
        self.sourceId = sourceId
        self.sourceEntryId = sourceEntryId
        self.state = state
        self.revision = revision
        self.updatedAt = updatedAt
    }

    public var isLinked: Bool {
        state == .linked && sourceId != nil && sourceEntryId != nil
    }

    public var sourceKey: SpendSourceEntryKey? {
        guard isLinked, let sourceId, let sourceEntryId else { return nil }
        return SpendSourceEntryKey(sourceId: sourceId, entryId: sourceEntryId)
    }
}

// MARK: - Local Expense Candidate Context

public struct SpendLocalCandidate: Identifiable, Sendable, Equatable, Hashable {
    public var id: UUID { localResult.id }
    public let localResult: LocalResult
    public let entrySummary: String
    public let entryDay: EventCalendarDay?
    public let amountCents: Int
    public let currency: String
    public let activeLink: SpendCandidateLink?
    public let linkedSourceTitle: String?
    public let isBrokenLink: Bool

    public init(
        localResult: LocalResult,
        entrySummary: String,
        entryDay: EventCalendarDay?,
        amountCents: Int,
        currency: String = SpendMoney.defaultCurrency,
        activeLink: SpendCandidateLink? = nil,
        linkedSourceTitle: String? = nil,
        isBrokenLink: Bool = false
    ) {
        self.localResult = localResult
        self.entrySummary = entrySummary
        self.entryDay = entryDay
        self.amountCents = amountCents
        self.currency = currency
        self.activeLink = activeLink
        self.linkedSourceTitle = linkedSourceTitle
        self.isBrokenLink = isBrokenLink
    }

    public var formattedAmount: String {
        SpendMoney.format(cents: amountCents, currency: currency)
    }
}

// MARK: - Audit Classification & Reasons

public enum SpendRowClassification: String, Sendable, Equatable, Hashable, CaseIterable {
    case includedActual = "included_actual"
    case reimbursableOriginalExcluded = "reimbursable_original_excluded"
    case reimbursementDeltaIncluded = "reimbursement_delta_included"
    case reimbursementRefundIncluded = "reimbursement_refund_included"
    case needsReviewAnomaly = "needs_review_anomaly"
    case excludedNonActual = "excluded_non_actual"

    public var isIncludedInActual: Bool {
        switch self {
        case .includedActual, .reimbursementDeltaIncluded, .reimbursementRefundIncluded:
            return true
        case .reimbursableOriginalExcluded, .needsReviewAnomaly, .excludedNonActual:
            return false
        }
    }

    public var systemImage: String {
        systemImage(isLinked: false)
    }

    public func systemImage(isLinked: Bool) -> String {
        switch self {
        case .includedActual:
            return isLinked ? "link.circle.fill" : "checkmark.circle.fill"
        case .reimbursementDeltaIncluded, .reimbursementRefundIncluded:
            return "arrow.left.arrow.right.circle.fill"
        case .reimbursableOriginalExcluded:
            return "minus.circle.fill"
        case .needsReviewAnomaly:
            return "exclamationmark.triangle.fill"
        case .excludedNonActual:
            return "slash.circle.fill"
        }
    }
}

public enum SpendAnomalyKind: String, Sendable, Equatable, Hashable {
    case unknownReimbursementTag = "unknown_reimbursement_tag"
    case crossDayMissingOriginal = "cross_day_missing_original"
    case missingVoucher = "missing_voucher"
    case unverifiedStatus = "unverified_status"
    case invalidAmount = "invalid_amount"
    case brokenCandidateLink = "broken_candidate_link"
}

public enum SpendExclusionKind: String, Sendable, Equatable, Hashable {
    case voided = "voided"
    case otherPayer = "other_payer"
    case unoccurredPlan = "unoccurred_plan"
    case reimbursableOriginal = "reimbursable_original"
}

public struct SpendAuditRow: Identifiable, Sendable, Equatable, Hashable {
    public var id: String { "\(provenance.sourceId)|\(provenance.entryId)" }
    public let provenance: SpaceProvenance
    public let spaceName: String
    public let title: String
    public let category: String
    public let date: EventCalendarDay?
    public let currency: String
    public let rawAmountCents: Int
    public let effectiveAmountCents: Int
    public let classification: SpendRowClassification
    public let reasonText: String
    public let anomalyKind: SpendAnomalyKind?
    public let exclusionKind: SpendExclusionKind?
    public let tags: [String]
    public let note: String?
    public let originalExpenseId: String?
    public let evidenceRef: String?
    public let linkedCandidateId: UUID?
    public let linkedCandidateSummary: String?

    public init(
        provenance: SpaceProvenance,
        spaceName: String,
        title: String,
        category: String,
        date: EventCalendarDay?,
        currency: String,
        rawAmountCents: Int,
        effectiveAmountCents: Int,
        classification: SpendRowClassification,
        reasonText: String,
        anomalyKind: SpendAnomalyKind? = nil,
        exclusionKind: SpendExclusionKind? = nil,
        tags: [String] = [],
        note: String? = nil,
        originalExpenseId: String? = nil,
        evidenceRef: String? = nil,
        linkedCandidateId: UUID? = nil,
        linkedCandidateSummary: String? = nil
    ) {
        self.provenance = provenance
        self.spaceName = spaceName
        self.title = title
        self.category = category
        self.date = date
        self.currency = currency
        self.rawAmountCents = rawAmountCents
        self.effectiveAmountCents = effectiveAmountCents
        self.classification = classification
        self.reasonText = reasonText
        self.anomalyKind = anomalyKind
        self.exclusionKind = exclusionKind
        self.tags = tags
        self.note = note
        self.originalExpenseId = originalExpenseId
        self.evidenceRef = evidenceRef
        self.linkedCandidateId = linkedCandidateId
        self.linkedCandidateSummary = linkedCandidateSummary
    }

    public var sourceId: String { provenance.sourceId }
    public var entryId: String { provenance.entryId }
    public var sourceInstance: String { provenance.sourceInstance }
    public var spaceId: String { provenance.spaceId }
    public var observedAt: String { provenance.observedAt }
    public var sourceKey: SpendSourceEntryKey {
        SpendSourceEntryKey(sourceId: provenance.sourceId, entryId: provenance.entryId)
    }

    public var isIncludedInActual: Bool { classification.isIncludedInActual }
    public var isNeedsReview: Bool { classification == .needsReviewAnomaly }
    public var isExcluded: Bool {
        classification == .reimbursableOriginalExcluded || classification == .excludedNonActual
    }
    public var isLinkableActual: Bool { classification == .includedActual }
    public var isReimbursementAdjustment: Bool {
        classification == .reimbursementDeltaIncluded || classification == .reimbursementRefundIncluded
    }

    public var formattedRawAmount: String {
        SpendMoney.format(cents: rawAmountCents, currency: currency)
    }

    public var provenanceLine: String {
        let dayText = date?.isoString ?? "无日期"
        let fpPrefix = String(provenance.fingerprint.prefix(8))
        return "\(provenance.sourceInstance) · \(provenance.spaceId)/\(provenance.categoryKey)/\(provenance.entryId) · \(dayText) · 指纹 \(fpPrefix) · 采集 \(provenance.observedAt)"
    }
}

// MARK: - Budget Rollup (Comparison Only)

public struct SpendBudgetRollup: Identifiable, Sendable, Equatable, Hashable {
    public var id: String { "\(sourceId)|\(entryId)" }
    public let sourceId: String
    public let entryId: String
    public let spaceName: String
    public let title: String
    public let category: String
    public let currency: String
    public let spentCents: Int
    public let limitCents: Int?
    public let txCount: Int?
    public let period: String?
    public let observedAt: String

    public init(
        sourceId: String,
        entryId: String,
        spaceName: String,
        title: String,
        category: String,
        currency: String,
        spentCents: Int,
        limitCents: Int?,
        txCount: Int?,
        period: String?,
        observedAt: String
    ) {
        self.sourceId = sourceId
        self.entryId = entryId
        self.spaceName = spaceName
        self.title = title
        self.category = category
        self.currency = currency
        self.spentCents = spentCents
        self.limitCents = limitCents
        self.txCount = txCount
        self.period = period
        self.observedAt = observedAt
    }

    public var formattedSpent: String {
        SpendMoney.format(cents: spentCents, currency: currency)
    }

    public var formattedLimit: String? {
        limitCents.map { SpendMoney.format(cents: $0, currency: currency) }
    }
}

// MARK: - Coverage Window, Day Group & Currency Summary

public struct SpendCoverageWindow: Sendable, Equatable, Hashable {
    public let startDay: EventCalendarDay?
    public let endDay: EventCalendarDay?
    public let distinctDayCount: Int
    public let undatedRowCount: Int
    public let hasEntriesBeforeBoundary: Bool

    public init(
        startDay: EventCalendarDay?,
        endDay: EventCalendarDay?,
        distinctDayCount: Int,
        undatedRowCount: Int,
        hasEntriesBeforeBoundary: Bool
    ) {
        self.startDay = startDay
        self.endDay = endDay
        self.distinctDayCount = distinctDayCount
        self.undatedRowCount = undatedRowCount
        self.hasEntriesBeforeBoundary = hasEntriesBeforeBoundary
    }

    /// Partial-coverage disclosure. Never claims a full month since imported snapshots cannot prove full-ledger coverage.
    public var disclosureText: String {
        guard let startDay, let endDay, distinctDayCount > 0 else {
            if undatedRowCount > 0 {
                return "共 \(undatedRowCount) 条无日期流水（缺时间单列，非完整月）"
            }
            return "尚未导入带日期的消费流水（仅展示本机候选）"
        }
        let undatedSuffix = undatedRowCount > 0 ? "，另含 \(undatedRowCount) 条无日期流水" : ""
        if startDay == endDay {
            return "已导入范围：\(startDay.isoString)（共 1 天\(undatedSuffix)，非完整月）"
        }
        return "已导入范围：\(startDay.isoString) 至 \(endDay.isoString)（共 \(distinctDayCount) 天\(undatedSuffix)，非完整月）"
    }

    public var incrementalBoundaryText: String {
        let base = "增量边界参考：\(SpendMoney.atlasIncrementalBoundaryDay.isoString) · 仅已导入范围，非完整月 · 只读对照，不写入原账源"
        if hasEntriesBeforeBoundary {
            return "\(base)（含边界前历史条目）"
        }
        return base
    }
}

public struct SpendDayGroup: Identifiable, Sendable, Equatable, Hashable {
    public var id: String { day?.isoString ?? "undated" }
    public let day: EventCalendarDay?
    public let currency: String
    public let effectiveActualCents: Int
    public let includedRowCount: Int
    public let rows: [SpendAuditRow]

    public init(
        day: EventCalendarDay?,
        currency: String,
        effectiveActualCents: Int,
        includedRowCount: Int,
        rows: [SpendAuditRow]
    ) {
        self.day = day
        self.currency = currency
        self.effectiveActualCents = effectiveActualCents
        self.includedRowCount = includedRowCount
        self.rows = rows
    }

    public var isUndated: Bool { day == nil }

    public var displayTitle: String {
        if let day {
            return "\(day.isoString)（周\(day.weekdayShort)）"
        }
        return "无日期"
    }

    public var formattedEffectiveActual: String {
        SpendMoney.format(cents: effectiveActualCents, currency: currency)
    }
}

public struct SpendCurrencySummary: Identifiable, Sendable, Equatable, Hashable {
    public var id: String { currency }
    public let currency: String
    public let effectiveActualCents: Int
    public let includedRowCount: Int
    public let linkedRowCount: Int
    public let excludedRowCount: Int
    public let anomalyRowCount: Int
    public let unlinkedCandidateCents: Int
    public let unlinkedCandidateCount: Int
    public let dayGroups: [SpendDayGroup]
    public let rows: [SpendAuditRow]

    public init(
        currency: String,
        effectiveActualCents: Int,
        includedRowCount: Int,
        linkedRowCount: Int,
        excludedRowCount: Int,
        anomalyRowCount: Int,
        unlinkedCandidateCents: Int,
        unlinkedCandidateCount: Int,
        dayGroups: [SpendDayGroup] = [],
        rows: [SpendAuditRow]
    ) {
        self.currency = currency
        self.effectiveActualCents = effectiveActualCents
        self.includedRowCount = includedRowCount
        self.linkedRowCount = linkedRowCount
        self.excludedRowCount = excludedRowCount
        self.anomalyRowCount = anomalyRowCount
        self.unlinkedCandidateCents = unlinkedCandidateCents
        self.unlinkedCandidateCount = unlinkedCandidateCount
        self.dayGroups = dayGroups
        self.rows = rows
    }

    public var displayName: String {
        SpendMoney.currencyDisplayName(currency)
    }

    public var formattedEffectiveActual: String {
        SpendMoney.format(cents: effectiveActualCents, currency: currency)
    }

    public var formattedUnlinkedCandidates: String {
        SpendMoney.format(cents: unlinkedCandidateCents, currency: currency)
    }
}

public struct SpendAnomaly: Identifiable, Sendable, Equatable, Hashable {
    public let id: String
    public let kind: SpendAnomalyKind
    public let title: String
    public let detail: String
    public let currency: String?
    public let amountCents: Int?
    public let provenanceLine: String

    public init(
        id: String,
        kind: SpendAnomalyKind,
        title: String,
        detail: String,
        currency: String?,
        amountCents: Int?,
        provenanceLine: String
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.detail = detail
        self.currency = currency
        self.amountCents = amountCents
        self.provenanceLine = provenanceLine
    }
}

// MARK: - Filters & Snapshot

public enum SpendStatusFilter: String, CaseIterable, Sendable, Equatable, Hashable, Identifiable {
    case all
    case includedActual = "included_actual"
    case needsReview = "needs_review"
    case excluded
    case reimbursementAdjustments = "reimbursement_adjustments"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all:
            return "全部"
        case .includedActual:
            return "计入实际"
        case .needsReview:
            return "需核对"
        case .excluded:
            return "已排除"
        case .reimbursementAdjustments:
            return "仅差额与回款"
        }
    }

    public var systemImage: String {
        switch self {
        case .all:
            return "line.3.horizontal.decrease.circle"
        case .includedActual:
            return "checkmark.circle"
        case .needsReview:
            return "exclamationmark.triangle"
        case .excluded:
            return "slash.circle"
        case .reimbursementAdjustments:
            return "arrow.left.arrow.right.circle"
        }
    }

    public func matches(_ row: SpendAuditRow) -> Bool {
        switch self {
        case .all:
            return true
        case .includedActual:
            return row.isIncludedInActual
        case .needsReview:
            return row.isNeedsReview
        case .excluded:
            return row.isExcluded
        case .reimbursementAdjustments:
            return row.isReimbursementAdjustment
        }
    }
}

public struct SpendFilterCriteria: Sendable, Equatable, Hashable {
    public var currency: String?
    public var category: String?
    public var status: SpendStatusFilter

    public init(
        currency: String? = nil,
        category: String? = nil,
        status: SpendStatusFilter = .all
    ) {
        self.currency = currency
        self.category = category
        self.status = status
    }
}

public struct SpendReconciliationSnapshot: Sendable, Equatable {
    public let coverage: SpendCoverageWindow
    public let currencySummaries: [SpendCurrencySummary]
    public let allRows: [SpendAuditRow]
    public let availableCurrencies: [String]
    public let availableCategories: [String]
    public let unlinkedCandidates: [SpendLocalCandidate]
    public let linkedCandidates: [SpendLocalCandidate]
    public let anomalies: [SpendAnomaly]
    public let budgetRollups: [SpendBudgetRollup]
    public let totalSourceExpenseCount: Int

    public init(
        coverage: SpendCoverageWindow,
        currencySummaries: [SpendCurrencySummary],
        allRows: [SpendAuditRow],
        availableCurrencies: [String],
        availableCategories: [String],
        unlinkedCandidates: [SpendLocalCandidate],
        linkedCandidates: [SpendLocalCandidate],
        anomalies: [SpendAnomaly],
        budgetRollups: [SpendBudgetRollup],
        totalSourceExpenseCount: Int
    ) {
        self.coverage = coverage
        self.currencySummaries = currencySummaries
        self.allRows = allRows
        self.availableCurrencies = availableCurrencies
        self.availableCategories = availableCategories
        self.unlinkedCandidates = unlinkedCandidates
        self.linkedCandidates = linkedCandidates
        self.anomalies = anomalies
        self.budgetRollups = budgetRollups
        self.totalSourceExpenseCount = totalSourceExpenseCount
    }

    public func summary(forCurrency currency: String) -> SpendCurrencySummary? {
        let code = SpendMoney.normalizedCurrency(currency)
        return currencySummaries.first { $0.currency == code }
    }

    /// Most recent `observedAt` ISO timestamp across imported source rows or budget rollups, if any.
    public var latestObservedAt: String? {
        var candidates: [String] = []
        candidates.reserveCapacity(allRows.count + budgetRollups.count)
        for row in allRows where !row.observedAt.isEmpty {
            candidates.append(row.observedAt)
        }
        for rollup in budgetRollups where !rollup.observedAt.isEmpty {
            candidates.append(rollup.observedAt)
        }
        guard !candidates.isEmpty else { return nil }
        return candidates.max { lhs, rhs in
            switch (SpaceDateFormatter.parseISO8601(lhs), SpaceDateFormatter.parseISO8601(rhs)) {
            case (let l?, let r?):
                return l < r
            default:
                return lhs < rhs
            }
        }
    }
}

// MARK: - Store Protocol

public struct SpendSourceEntryRecord: Sendable, Equatable {
    public let spaceName: String
    public let entry: StoredSpaceEntry

    public init(spaceName: String, entry: StoredSpaceEntry) {
        self.spaceName = spaceName
        self.entry = entry
    }
}

public protocol SpendStore: PersonalStore {
    func fetchSpendSourceEntries() throws -> [SpendSourceEntryRecord]
    func fetchSpendCandidateLinks() throws -> [SpendCandidateLink]
    func linkExpenseCandidate(
        localResultId: UUID,
        sourceId: String,
        sourceEntryId: String
    ) throws -> SpendCandidateLink
    func detachExpenseCandidate(localResultId: UUID) throws -> SpendCandidateLink
}
