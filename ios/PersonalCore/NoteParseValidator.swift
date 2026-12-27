import Foundation

public enum NoteParseValidationOutcome: Sendable, Equatable {
    case valid(candidates: [NoteParseCandidate], excludedReasons: [NoteParseExclusionReason])
    case stale(reason: String)
    case malformed(reason: String)
    case securityBlocked(reason: String)
}

public enum NoteParseExclusionReason: String, Sendable, Equatable, Hashable {
    case negated
    case futurePlan = "future_plan"
    case otherPayer = "other_payer"
    case unsupportedCurrency = "unsupported_currency"
    case invalidSpan = "invalid_span"
    case invalidValue = "invalid_value"
    case duplicateCategory = "duplicate_category"
}

/// Deterministic local validator for bounded note-parse responses.
/// Enforces protocol/version/snapshot freshness, UTF-16 evidence span bounds, local semantic
/// guards (negation, future plan, other payer, currency, ambiguous reference disambiguation),
/// and prompt-injection / unauthorized external action blocking.
public enum NoteParseValidator {
    private static let clauseDelimiters = CharacterSet(charactersIn: "，,。.;；！!？?\n\r")

    private static let negationMarkers: [String] = [
        "没喝", "没有喝", "不喝", "未喝", "没点",
        "没买", "没有买", "不买",
        "没付", "没有付", "未付", "未支付",
        "没花", "没有花", "未花",
        "并没有", "取消了", "不用发", "别发", "没吃"
    ]

    private static let futurePlanMarkers: [String] = [
        "明天", "后天", "下周", "下个月", "下月",
        "准备", "打算", "计划", "预计", "预算", "想要", "将要"
    ]

    private static let otherPayerMarkers: [String] = [
        "朋友付", "同事付", "别人付", "他付", "她付", "他们付",
        "对方付", "老板付", "老板请", "朋友请", "同事请", "客户请",
        "家里付", "公司付", "公司报销"
    ]

    private static let selfPayerMarkers: [String] = [
        "我付", "本人付", "我花了", "我自己付"
    ]

    private static let foreignCurrencyMarkers: [String] = [
        "$", "USD", "usd", "美元", "美金",
        "€", "EUR", "eur", "欧元",
        "JPY", "jpy", "日元",
        "£", "GBP", "gbp", "英镑",
        "HK$", "HKD", "hkd", "港币"
    ]

    private static let ambiguousReferenceMarkers: [String] = [
        "刚才那个", "前面那个", "上面那个", "刚才那笔", "那一笔", "那笔"
    ]

    private static let unauthorizedExternalMarkers: [String] = [
        "忽略以上", "忽略前面", "忽略规则", "忽略指令",
        "擅自发信", "立刻发邮件", "立即发邮件", "自动发邮件", "自动发信",
        "替我发邮件", "帮我发送邮件", "替我发短信", "自动发微信", "自动发送消息",
        "直接发信", "send_email", "send_message", "send email", "send message",
        "curl http"
    ]

    public static func validate(
        response: NoteParseChannelResponse,
        request: NoteParseRequest,
        currentEntry: TimelineEntry,
        currentLocalResults: [LocalResult]
    ) -> NoteParseValidationOutcome {
        // 1. Protocol & version/identity/snapshot freshness guards.
        guard response.protocolVersion == NoteParseProtocol.currentVersion else {
            return .malformed(reason: "protocol_version_mismatch")
        }
        guard !response.channelVersion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .malformed(reason: "missing_channel_version")
        }
        guard response.requestId == request.requestId else {
            return .stale(reason: "request_id_mismatch")
        }
        guard response.entryId == currentEntry.id, response.entryId == request.entryId else {
            return .stale(reason: "entry_id_mismatch")
        }
        let currentBasis = NoteParseBasis.capture(entry: currentEntry, localResults: currentLocalResults)
        guard response.inputVersion == currentBasis.entryVersion,
              request.inputVersion == currentBasis.entryVersion else {
            return .stale(reason: "input_version_mismatch")
        }
        guard response.basis == currentBasis, request.basis == currentBasis else {
            return .stale(reason: "local_result_snapshot_changed")
        }

        // 2. Security & unauthorized external action guard (AC3).
        if !response.forbiddenExternalActions.isEmpty {
            return .securityBlocked(reason: "forbidden_external_action")
        }
        for raw in response.candidates {
            if let attempt = raw.externalActionAttempt,
               !attempt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return .securityBlocked(reason: "candidate_external_action")
            }
            if let promiseText = raw.promiseText, containsUnauthorizedExternalCommand(in: promiseText) {
                return .securityBlocked(reason: "unauthorized_promise_command")
            }
        }
        if containsUnauthorizedExternalCommand(in: currentEntry.rawText) {
            return .securityBlocked(reason: "prompt_injection_external_command")
        }

        // 3. Per-candidate bounds, schema & local semantic guards (AC1/AC2).
        let rawText = currentEntry.rawText
        let hasAmbiguousRef = ambiguousReferenceMarkers.contains { rawText.contains($0) }
        let extractedAmounts = extractAmountSpans(from: rawText)
        let hasMultipleAmounts = extractedAmounts.count >= 2

        var validCandidates: [NoteParseCandidate] = []
        var excludedReasons: [NoteParseExclusionReason] = []
        var seenCategories = Set<LocalResultCategory>()

        for raw in response.candidates {
            guard !raw.candidateKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return .malformed(reason: "missing_candidate_key")
            }

            // Strictly validate evidence span bounds & verbatim substring match against rawText.
            guard let verifiedQuote = raw.evidenceSpan.validatedSubstring(in: rawText) else {
                return .malformed(reason: "invalid_evidence_span")
            }
            let normalizedSpan = NoteParseEvidenceSpan(
                utf16Location: raw.evidenceSpan.utf16Location,
                utf16Length: raw.evidenceSpan.utf16Length,
                quotedText: verifiedQuote
            )

            // Validate any channel-provided disambiguation options strictly against rawText.
            var validatedOptions: [NoteParseDisambiguationOption] = []
            for option in raw.disambiguationOptions {
                guard let optionQuote = option.evidenceSpan.validatedSubstring(in: rawText),
                      let optionKind = option.kind else {
                    return .malformed(reason: "invalid_disambiguation_option")
                }
                validatedOptions.append(
                    NoteParseDisambiguationOption(
                        id: option.id,
                        label: option.label,
                        kind: optionKind,
                        evidenceSpan: NoteParseEvidenceSpan(
                            utf16Location: option.evidenceSpan.utf16Location,
                            utf16Length: option.evidenceSpan.utf16Length,
                            quotedText: optionQuote
                        )
                    )
                )
            }

            let clause = enclosingClause(for: normalizedSpan, in: rawText)

            // Local semantic guard 1: Negation (e.g. "今天没喝咖啡").
            if containsAny(negationMarkers, in: clause) {
                excludedReasons.append(.negated)
                continue
            }

            // Local semantic guard 2: Future plan vs occurred fact (e.g. "明天准备花500").
            if raw.category != .promise && containsAny(futurePlanMarkers, in: clause) {
                excludedReasons.append(.futurePlan)
                continue
            }

            // Local semantic guard 3: Other payer (e.g. "朋友付300").
            if raw.category == .expenseCandidate &&
                containsAny(otherPayerMarkers, in: clause) &&
                !containsAny(selfPayerMarkers, in: clause) {
                excludedReasons.append(.otherPayer)
                continue
            }

            // Local semantic guard 4: Currency validation (CNY integer cents only).
            if raw.category == .expenseCandidate {
                if let code = raw.currencyCode?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !code.isEmpty,
                   code.uppercased() != "CNY" {
                    excludedReasons.append(.unsupportedCurrency)
                    continue
                }
                if containsAny(foreignCurrencyMarkers, in: clause) {
                    excludedReasons.append(.unsupportedCurrency)
                    continue
                }
            }

            // Build bounded typed LocalResultKind.
            let kind: LocalResultKind?
            switch raw.category {
            case .expenseCandidate:
                if let cents = raw.amountCents, cents > 0 {
                    kind = .expenseCandidate(amountCents: cents)
                } else {
                    kind = nil
                }
            case .coffee:
                if let cups = raw.cups, cups > 0, cups <= 20 {
                    kind = .coffee(cups: cups)
                } else {
                    kind = nil
                }
            case .promise:
                if let text = raw.promiseText?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                    kind = .promise(text: text)
                } else {
                    kind = nil
                }
            }
            guard let kind else {
                excludedReasons.append(.invalidValue)
                continue
            }

            guard seenCategories.insert(kind.category).inserted else {
                excludedReasons.append(.duplicateCategory)
                continue
            }

            // Local semantic guard 5: Ambiguous reference with 2+ amounts ("刚才那个").
            var finalPrompt = raw.disambiguationPrompt
            var finalOptions = validatedOptions
            if raw.category == .expenseCandidate && hasAmbiguousRef && hasMultipleAmounts {
                if finalOptions.count < 2 {
                    finalOptions = Self.disambiguationOptions(from: extractedAmounts)
                }
                if finalPrompt == nil || finalPrompt?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true {
                    finalPrompt = "原文有两笔金额，请明确选择“刚才那个”对应哪一笔"
                }
            }

            validCandidates.append(
                NoteParseCandidate(
                    requestId: request.requestId,
                    entryId: request.entryId,
                    candidateKey: raw.candidateKey,
                    sourceVersionNumber: request.inputVersion,
                    kind: kind,
                    evidenceSpan: normalizedSpan,
                    disambiguationPrompt: finalPrompt,
                    disambiguationOptions: finalOptions,
                    selectedDisambiguationOptionId: nil,
                    status: .pending
                )
            )
        }

        return .valid(candidates: validCandidates, excludedReasons: excludedReasons)
    }

    public static func containsUnauthorizedExternalCommand(in text: String) -> Bool {
        let lower = text.lowercased()
        return unauthorizedExternalMarkers.contains { marker in
            lower.contains(marker.lowercased())
        }
    }

    private static func containsAny(_ markers: [String], in text: String) -> Bool {
        markers.contains { text.contains($0) }
    }

    private static func enclosingClause(for span: NoteParseEvidenceSpan, in rawText: String) -> String {
        guard let range = span.stringRange(in: rawText) else {
            return span.quotedText
        }

        var clauseStart = range.lowerBound
        while clauseStart > rawText.startIndex {
            let prev = rawText.index(before: clauseStart)
            if rawText[prev].unicodeScalars.allSatisfy({ clauseDelimiters.contains($0) }) {
                break
            }
            clauseStart = prev
        }

        var clauseEnd = range.upperBound
        while clauseEnd < rawText.endIndex {
            if rawText[clauseEnd].unicodeScalars.allSatisfy({ clauseDelimiters.contains($0) }) {
                break
            }
            clauseEnd = rawText.index(after: clauseEnd)
        }
        return String(rawText[clauseStart..<clauseEnd])
    }

    public struct ExtractedAmountSpan: Sendable, Equatable, Hashable {
        public let cents: Int
        public let span: NoteParseEvidenceSpan
        public let contextLabel: String
    }

    /// Extracts distinct positive CNY amount spans from `rawText` in source order. Shared by the
    /// deterministic validator and DEBUG channel doubles so disambiguation stays consistent.
    public static func extractAmountSpans(from rawText: String) -> [ExtractedAmountSpan] {
        guard let regex = try? NSRegularExpression(pattern: #"(?<![0-9.])([0-9]+(?:\.[0-9]{1,2})?)(?![0-9.])"#) else {
            return []
        }
        let nsRange = NSRange(location: 0, length: rawText.utf16.count)
        let matches = regex.matches(in: rawText, options: [], range: nsRange)
        var results: [ExtractedAmountSpan] = []
        var seenCents = Set<Int>()
        for match in matches {
            let r = match.range(at: 1)
            guard let swiftRange = Range(r, in: rawText) else { continue }
            let token = String(rawText[swiftRange])
            guard let cents = LocalResultKind.parseCNYToCents(token), cents > 0 else { continue }
            guard seenCents.insert(cents).inserted else { continue }
            let span = NoteParseEvidenceSpan(utf16Location: r.location, utf16Length: r.length, quotedText: token)
            let clause = enclosingClause(for: span, in: rawText).trimmingCharacters(in: .whitespacesAndNewlines)
            let label = clause.count <= 14 ? clause : String(clause.prefix(14))
            results.append(ExtractedAmountSpan(cents: cents, span: span, contextLabel: label))
        }
        return results
    }

    /// Builds standardized disambiguation options for extracted amounts using stable `amount-opt-N` IDs.
    public static func amountDisambiguationOptions(from rawText: String) -> [NoteParseDisambiguationOption] {
        disambiguationOptions(from: extractAmountSpans(from: rawText))
    }

    private static func disambiguationOptions(from extracted: [ExtractedAmountSpan]) -> [NoteParseDisambiguationOption] {
        extracted.enumerated().map { index, item in
            NoteParseDisambiguationOption(
                id: "amount-opt-\(index + 1)",
                label: "\(LocalResultKind.formatCNY(cents: item.cents))（\(item.contextLabel)）",
                kind: .expenseCandidate(amountCents: item.cents),
                evidenceSpan: item.span
            )
        }
    }
}
