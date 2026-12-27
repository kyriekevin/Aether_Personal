import Foundation

/// Category of a local result split out of one raw note. Each category has a fixed unit:
/// expense candidates are CNY integer cents pending review, coffee counts cups only and never
/// derives milligrams, and a promise is a local intent never written to an external system.
public enum LocalResultCategory: String, Sendable, Equatable, Hashable, CaseIterable {
    case expenseCandidate = "expense_candidate"
    case coffee
    case promise

    public var displayTitle: String {
        switch self {
        case .expenseCandidate:
            return "支出候选"
        case .coffee:
            return "咖啡"
        case .promise:
            return "承诺"
        }
    }

    public var unit: String {
        switch self {
        case .expenseCandidate:
            return "CNY 分"
        case .coffee:
            return "杯"
        case .promise:
            return "条"
        }
    }

    /// Per-category policy/descriptor text shared by detail cards, the editor sheet and store
    /// validation so each category has one place that defines its wording.
    public var noteText: String {
        switch self {
        case .expenseCandidate:
            return "支出仅待核对，不计入正式账本"
        case .coffee:
            return "只计杯数，不推算毫克"
        case .promise:
            return "承诺是本地意图，不写入外部系统"
        }
    }

    public var editActionTitle: String {
        switch self {
        case .expenseCandidate:
            return "改金额"
        case .coffee:
            return "改杯数"
        case .promise:
            return "改内容"
        }
    }

    public var editorValueTitle: String {
        switch self {
        case .expenseCandidate:
            return "支出候选金额"
        case .coffee:
            return "咖啡杯数"
        case .promise:
            return "承诺内容"
        }
    }

    public var editorInputAccessibilityLabel: String {
        switch self {
        case .expenseCandidate:
            return "支出候选金额（元）"
        case .coffee:
            return "咖啡杯数"
        case .promise:
            return "承诺内容"
        }
    }

    public var editorInputPlaceholder: String {
        switch self {
        case .expenseCandidate:
            return "金额（元）"
        case .coffee:
            return "杯数"
        case .promise:
            return "例如 今晚把照片发给朋友"
        }
    }

    public var editorHint: String {
        switch self {
        case .expenseCandidate:
            return "按人民币整数分保存，仅待核对，不计入正式账本。"
        case .coffee:
            return "只记杯数，不推算毫克。"
        case .promise:
            return "本地意图，不写入外部系统。"
        }
    }

    public var editorValidationMessage: String {
        switch self {
        case .expenseCandidate:
            return "请输入大于 0 的人民币金额（最多两位小数）"
        case .coffee:
            return "请输入有效的杯数"
        case .promise:
            return "请输入承诺内容"
        }
    }

    /// Store-level validation reason surfaced as a user-facing error message.
    public var storageValidationMessage: String {
        switch self {
        case .expenseCandidate:
            return "金额必须大于 0"
        case .coffee:
            return "杯数必须大于 0"
        case .promise:
            return "承诺内容不能为空"
        }
    }
}

/// Typed value of a local result. The enum keeps category, unit and value consistent so a coffee
/// result can never carry milligrams and an expense candidate can never carry a non-cent value.
public enum LocalResultKind: Sendable, Equatable, Hashable {
    case expenseCandidate(amountCents: Int)
    case coffee(cups: Int)
    case promise(text: String)

    public var category: LocalResultCategory {
        switch self {
        case .expenseCandidate:
            return .expenseCandidate
        case .coffee:
            return .coffee
        case .promise:
            return .promise
        }
    }

    public var valueText: String {
        switch self {
        case .expenseCandidate(let amountCents):
            return Self.formatCNY(cents: amountCents)
        case .coffee(let cups):
            return "\(cups) 杯"
        case .promise(let text):
            return text
        }
    }

    public var noteText: String { category.noteText }

    /// Integer-cent CNY formatting, e.g. `26800` -> `¥268.00`. Built with integer interpolation
    /// rather than `String(format: "%d")` so large amounts beyond 32-bit cents stay exact.
    public static func formatCNY(cents: Int) -> String {
        let safe = max(0, cents)
        return "¥\(safe / 100).\(twoDigitFraction(safe % 100))"
    }

    private static func twoDigitFraction(_ remainder: Int) -> String {
        remainder < 10 ? "0\(remainder)" : "\(remainder)"
    }

    /// Exact decimal yuan parsing into integer cents without binary floating point.
    /// Accepts at most two fractional digits and requires a positive amount.
    public static func parseCNYToCents(_ raw: String) -> Int? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let parts = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 1 || parts.count == 2 else { return nil }
        let yuanPart = String(parts[0])
        guard !yuanPart.isEmpty, yuanPart.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        var fractionCents = 0
        if parts.count == 2 {
            let fraction = String(parts[1])
            guard !fraction.isEmpty, fraction.count <= 2, fraction.allSatisfy({ $0.isASCII && $0.isNumber }) else {
                return nil
            }
            let padded = fraction + String(repeating: "0", count: 2 - fraction.count)
            guard let parsed = Int(padded) else { return nil }
            fractionCents = parsed
        }
        guard let yuan = Int(yuanPart) else { return nil }
        let (scaled, multiplyOverflow) = yuan.multipliedReportingOverflow(by: 100)
        guard !multiplyOverflow else { return nil }
        let (cents, addOverflow) = scaled.addingReportingOverflow(fractionCents)
        guard !addOverflow, cents > 0 else { return nil }
        return cents
    }

    /// Plain yuan text for editing an existing expense candidate: `26800` -> `268`, `26850` -> `268.5`.
    public static func yuanInputText(cents: Int) -> String {
        let safe = max(0, cents)
        let yuan = safe / 100
        let remainder = safe % 100
        if remainder == 0 { return "\(yuan)" }
        if remainder % 10 == 0 { return "\(yuan).\(remainder / 10)" }
        return "\(yuan).\(twoDigitFraction(remainder))"
    }
}

/// Typed storage mapping for one local result row. Keeps the per-category column layout in one
/// place shared by the SQLite store's writes and reads.
public struct LocalResultStorageColumns: Sendable, Equatable {
    public let category: LocalResultCategory
    public let valueCents: Int64?
    public let cups: Int64?
    public let promiseText: String?

    public init(category: LocalResultCategory, valueCents: Int64?, cups: Int64?, promiseText: String?) {
        self.category = category
        self.valueCents = valueCents
        self.cups = cups
        self.promiseText = promiseText
    }
}

public extension LocalResultKind {
    var storageColumns: LocalResultStorageColumns {
        switch self {
        case .expenseCandidate(let amountCents):
            return LocalResultStorageColumns(
                category: .expenseCandidate,
                valueCents: Int64(amountCents),
                cups: nil,
                promiseText: nil
            )
        case .coffee(let cups):
            return LocalResultStorageColumns(
                category: .coffee,
                valueCents: nil,
                cups: Int64(cups),
                promiseText: nil
            )
        case .promise(let text):
            return LocalResultStorageColumns(
                category: .promise,
                valueCents: nil,
                cups: nil,
                promiseText: text
            )
        }
    }

    /// Rebuilds a validated kind from stored columns, returning nil for corrupt/illegal combinations.
    static func fromStorageColumns(
        categoryRaw: String,
        valueCents: Int64?,
        cups: Int64?,
        promiseText: String?
    ) -> LocalResultKind? {
        guard let category = LocalResultCategory(rawValue: categoryRaw) else { return nil }
        switch category {
        case .expenseCandidate:
            guard let valueCents, valueCents > 0, cups == nil, promiseText == nil else { return nil }
            return .expenseCandidate(amountCents: Int(valueCents))
        case .coffee:
            guard valueCents == nil, let cups, cups > 0, promiseText == nil else { return nil }
            return .coffee(cups: Int(cups))
        case .promise:
            guard valueCents == nil, cups == nil, let promiseText,
                  !promiseText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return nil
            }
            return .promise(text: promiseText)
        }
    }
}

public struct LocalResultDraft: Sendable, Equatable, Hashable {
    public let kind: LocalResultKind

    public init(kind: LocalResultKind) {
        self.kind = kind
    }

    public var category: LocalResultCategory { kind.category }
}

public enum LocalResultState: String, Sendable, Equatable {
    case suggested
    case confirmed
    case undone

    public var displayTitle: String {
        switch self {
        case .suggested:
            return "待确认"
        case .confirmed:
            return "已确认"
        case .undone:
            return "已撤销确认"
        }
    }
}

/// One editable local result derived manually from a raw note. `id` is the stable sub-id kept
/// across edits, confirmation, undo and restarts; `sourceVersionNumber` binds it to the entry
/// version it was split from, while the raw text stays untouched in its capture.
public struct LocalResult: Identifiable, Sendable, Equatable, Hashable {
    public let id: UUID
    public let entryId: UUID
    public let sourceVersionNumber: Int
    public let kind: LocalResultKind
    public let state: LocalResultState
    public let revision: Int
    public let createdAt: Date
    public let updatedAt: Date

    public init(
        id: UUID,
        entryId: UUID,
        sourceVersionNumber: Int,
        kind: LocalResultKind,
        state: LocalResultState,
        revision: Int,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.entryId = entryId
        self.sourceVersionNumber = sourceVersionNumber
        self.kind = kind
        self.state = state
        self.revision = revision
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var category: LocalResultCategory { kind.category }

    public var unit: String { category.unit }

    public var categoryText: String { category.displayTitle }

    public var valueText: String { kind.valueText }

    public var stateText: String { state.displayTitle }

    public var noteText: String { kind.noteText }

    public var sourceText: String { "来源：原文第 \(sourceVersionNumber) 版" }
}

/// Optimistic-concurrency guard for one local result mutation. An edit, reject, confirm or undo
/// carrying an outdated revision is rejected instead of overwriting a newer change.
public struct LocalResultGuard: Sendable, Equatable, Hashable {
    public let id: UUID
    public let expectedRevision: Int

    public init(id: UUID, expectedRevision: Int) {
        self.id = id
        self.expectedRevision = expectedRevision
    }

    public init(_ result: LocalResult) {
        self.init(id: result.id, expectedRevision: result.revision)
    }
}

public struct LocalResultsAddReceipt: Sendable, Equatable {
    public let results: [LocalResult]
    public let wasDeduplicated: Bool

    public init(results: [LocalResult], wasDeduplicated: Bool) {
        self.results = results
        self.wasDeduplicated = wasDeduplicated
    }
}

/// Local confirmation receipt for one atomic confirmation commit. It only ever lives on this
/// device and never represents an external write or an official accounting entry.
public struct LocalConfirmationReceipt: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let entryId: UUID
    public let requestId: String
    public let confirmedAt: Date
    public let confirmedResults: [LocalResult]
    public let wasDeduplicated: Bool

    public init(
        id: UUID,
        entryId: UUID,
        requestId: String,
        confirmedAt: Date,
        confirmedResults: [LocalResult],
        wasDeduplicated: Bool
    ) {
        self.id = id
        self.entryId = entryId
        self.requestId = requestId
        self.confirmedAt = confirmedAt
        self.confirmedResults = confirmedResults
        self.wasDeduplicated = wasDeduplicated
    }

    public var confirmedCount: Int { confirmedResults.count }
}

/// Derived views over a list of local results. Counts and totals are always recomputed from the
/// current confirmation state, never accumulated, so repeating an undo cannot subtract twice.
public enum LocalResultSummary {
    public static func coffeeCupCount(in results: [LocalResult]) -> Int {
        results.reduce(0) { total, result in
            guard result.state == .confirmed, case .coffee(let cups) = result.kind else { return total }
            return total + cups
        }
    }

    public static func confirmedPromiseCount(in results: [LocalResult]) -> Int {
        results.filter { $0.state == .confirmed && $0.category == .promise }.count
    }

    public static func pendingReviewExpenseCents(in results: [LocalResult]) -> Int {
        results.reduce(0) { total, result in
            guard result.state == .confirmed, case .expenseCandidate(let cents) = result.kind else { return total }
            return total + cents
        }
    }

    public static func confirmedCount(in results: [LocalResult]) -> Int {
        results.filter { $0.state == .confirmed }.count
    }

    public static func suggestedCount(in results: [LocalResult]) -> Int {
        results.filter { $0.state == .suggested }.count
    }

    /// Detail status line. Pending suggestions and settled (confirmed/undone) results are shown
    /// together in mixed state so pre-confirmed, partial and confirmed states stay distinguishable.
    /// A settled category keeps showing its current confirmed count, so an undone coffee visibly
    /// returns to `0 杯` while a promise stays `1 条`.
    public static func detailSummaryText(for results: [LocalResult]) -> String {
        guard !results.isEmpty else { return "还没有本地结果" }
        let pending = suggestedCount(in: results)
        let hasSettled = results.contains { $0.state != .suggested }
        var parts: [String] = []
        if pending > 0 {
            parts.append("待确认 \(pending) 项建议")
        }
        if hasSettled {
            if results.contains(where: { $0.category == .expenseCandidate && $0.state != .suggested }) {
                let cents = pendingReviewExpenseCents(in: results)
                parts.append("支出候选待核对 \(LocalResultKind.formatCNY(cents: cents))")
            }
            if results.contains(where: { $0.category == .coffee && $0.state != .suggested }) {
                parts.append("咖啡 \(coffeeCupCount(in: results)) 杯")
            }
            if results.contains(where: { $0.category == .promise && $0.state != .suggested }) {
                parts.append("承诺 \(confirmedPromiseCount(in: results)) 条")
            }
        }
        return parts.joined(separator: " · ")
    }

    /// Compact timeline main-card line. Only confirmed positive facts appear, so a lunch note
    /// still produces exactly one main card carrying its coffee count and promise.
    public static func cardSummaryText(for results: [LocalResult]) -> String? {
        var parts: [String] = []
        if pendingReviewExpenseCents(in: results) > 0 {
            parts.append("支出候选待核对")
        }
        let cups = coffeeCupCount(in: results)
        if cups > 0 {
            parts.append("咖啡 \(cups) 杯")
        }
        let promises = confirmedPromiseCount(in: results)
        if promises > 0 {
            parts.append("承诺 \(promises) 条")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Receipt item line, marking items that were undone after the confirmation.
    public static func receiptItemsText(for receipt: LocalConfirmationReceipt) -> String {
        receipt.confirmedResults.map { result in
            let base = "\(result.categoryText) \(result.valueText)"
            return result.state == .confirmed ? base : "\(base)（\(result.stateText)）"
        }.joined(separator: " · ")
    }
}
