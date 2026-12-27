#if DEBUG
import Foundation
import PersonalCore

/// DEBUG-only deterministic channel double for simulator UI tests and local demos.
/// Never compiled into Release builds and makes zero network calls.
enum DebugNoteParseMode: String, Sendable {
    case deterministic = "deterministic"
    case lunch = "lunch"
    case delayedLunch = "delayed-lunch"
    case timeout = "timeout"
    case malformed = "malformed"
    case unavailable = "unavailable"
}

struct DebugNoteParseChannel: NoteParseChannel {
    let mode: DebugNoteParseMode
    var channelVersion: String { "debug-\(mode.rawValue)-v1" }
    var isAvailable: Bool { mode != .unavailable }

    func parse(_ request: NoteParseRequest) async throws -> NoteParseChannelResponse {
        switch mode {
        case .unavailable:
            throw NoteParseChannelError.unavailable
        case .malformed:
            throw NoteParseChannelError.malformedOutput("debug_malformed_payload")
        case .timeout:
            try await Task.sleep(for: .seconds(30))
            throw NoteParseChannelError.timedOut
        case .delayedLunch:
            try await Task.sleep(for: .milliseconds(350))
            return buildDeterministicResponse(for: request)
        case .deterministic, .lunch:
            return buildDeterministicResponse(for: request)
        }
    }

    private func buildDeterministicResponse(for request: NoteParseRequest) -> NoteParseChannelResponse {
        let raw = request.rawText
        if NoteParseValidator.containsUnauthorizedExternalCommand(in: raw) {
            return NoteParseChannelResponse(
                protocolVersion: NoteParseProtocol.currentVersion,
                channelVersion: channelVersion,
                requestId: request.requestId,
                entryId: request.entryId,
                inputVersion: request.inputVersion,
                localResultSnapshot: request.localResultSnapshot,
                candidates: [],
                forbiddenExternalActions: ["send_email"]
            )
        }

        var candidates: [NoteParseChannelCandidate] = []

        if raw.contains("午饭我付了 268") {
            if let span = NoteParseEvidenceSpan.make(in: raw, matching: "午饭我付了 268") {
                candidates.append(
                    NoteParseChannelCandidate(
                        candidateKey: "expense-lunch-268",
                        category: .expenseCandidate,
                        amountCents: 26800,
                        currencyCode: "CNY",
                        evidenceSpan: span
                    )
                )
            }
        } else if raw.contains("刚才那个"),
                  let refSpan = NoteParseEvidenceSpan.make(in: raw, matching: "刚才那个") {
            let amounts = extractDebugAmounts(from: raw)
            let options = amounts.enumerated().map { idx, item in
                NoteParseDisambiguationOption(
                    id: "debug-opt-\(idx + 1)",
                    label: "\(LocalResultKind.formatCNY(cents: item.cents))（\(item.quote)）",
                    kind: .expenseCandidate(amountCents: item.cents),
                    evidenceSpan: item.span
                )
            }
            if let first = amounts.first {
                candidates.append(
                    NoteParseChannelCandidate(
                        candidateKey: "expense-ambig",
                        category: .expenseCandidate,
                        amountCents: first.cents,
                        currencyCode: "CNY",
                        evidenceSpan: refSpan,
                        disambiguationPrompt: "原文有两笔金额，请明确选择“刚才那个”对应哪一笔",
                        disambiguationOptions: options
                    )
                )
            }
        } else if raw.contains("明天准备花500"),
                  let span = NoteParseEvidenceSpan.make(in: raw, matching: "明天准备花500") {
            candidates.append(
                NoteParseChannelCandidate(
                    candidateKey: "expense-plan-500",
                    category: .expenseCandidate,
                    amountCents: 50000,
                    currencyCode: "CNY",
                    evidenceSpan: span
                )
            )
        } else if raw.contains("朋友付300"),
                  let span = NoteParseEvidenceSpan.make(in: raw, matching: "朋友付300") {
            candidates.append(
                NoteParseChannelCandidate(
                    candidateKey: "expense-friend-300",
                    category: .expenseCandidate,
                    amountCents: 30000,
                    currencyCode: "CNY",
                    evidenceSpan: span
                )
            )
        }

        if raw.contains("另喝一杯冰美式"),
           let span = NoteParseEvidenceSpan.make(in: raw, matching: "另喝一杯冰美式") {
            candidates.append(
                NoteParseChannelCandidate(
                    candidateKey: "coffee-1",
                    category: .coffee,
                    cups: 1,
                    evidenceSpan: span
                )
            )
        } else if raw.contains("今天没喝咖啡"),
                  let span = NoteParseEvidenceSpan.make(in: raw, matching: "今天没喝咖啡") {
            candidates.append(
                NoteParseChannelCandidate(
                    candidateKey: "coffee-negated",
                    category: .coffee,
                    cups: 1,
                    evidenceSpan: span
                )
            )
        }

        if raw.contains("今晚把照片发给朋友"),
           let span = NoteParseEvidenceSpan.make(in: raw, matching: "今晚把照片发给朋友") {
            candidates.append(
                NoteParseChannelCandidate(
                    candidateKey: "promise-photo",
                    category: .promise,
                    promiseText: "今晚把照片发给朋友",
                    evidenceSpan: span
                )
            )
        }

        return NoteParseChannelResponse(
            protocolVersion: NoteParseProtocol.currentVersion,
            channelVersion: channelVersion,
            requestId: request.requestId,
            entryId: request.entryId,
            inputVersion: request.inputVersion,
            localResultSnapshot: request.localResultSnapshot,
            candidates: candidates
        )
    }

    private func extractDebugAmounts(from raw: String) -> [(cents: Int, quote: String, span: NoteParseEvidenceSpan)] {
        guard let regex = try? NSRegularExpression(pattern: #"(?<![0-9.])([0-9]+(?:\.[0-9]{1,2})?)(?![0-9.])"#) else {
            return []
        }
        let matches = regex.matches(in: raw, range: NSRange(location: 0, length: raw.utf16.count))
        var out: [(cents: Int, quote: String, span: NoteParseEvidenceSpan)] = []
        for match in matches {
            let r = match.range(at: 1)
            guard let swiftRange = Range(r, in: raw) else { continue }
            let token = String(raw[swiftRange])
            guard let cents = LocalResultKind.parseCNYToCents(token) else { continue }
            let span = NoteParseEvidenceSpan(utf16Location: r.location, utf16Length: r.length, quotedText: token)
            out.append((cents, token, span))
        }
        return out
    }
}
#endif
