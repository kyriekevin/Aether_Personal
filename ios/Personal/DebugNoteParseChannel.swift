#if DEBUG
import Foundation
import PersonalCore

/// DEBUG-only deterministic channel double for simulator UI tests and local demos.
/// Never compiled into Release builds and makes zero network calls.
enum DebugNoteParseMode: String, Sendable {
    case deterministic = "deterministic"
    case timeout = "timeout"
}

struct DebugNoteParseChannel: NoteParseChannel {
    let mode: DebugNoteParseMode
    var channelVersion: String { "debug-\(mode.rawValue)-v1" }
    var isAvailable: Bool { true }

    func parse(_ request: NoteParseRequest) async throws -> NoteParseChannelResponse {
        switch mode {
        case .timeout:
            try await Task.sleep(for: .seconds(30))
            throw NoteParseChannelError.timedOut
        case .deterministic:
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
                basis: request.basis,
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
            let amounts = NoteParseValidator.extractAmountSpans(from: raw)
            let options = NoteParseValidator.amountDisambiguationOptions(from: raw)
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
            basis: request.basis,
            candidates: candidates
        )
    }
}
#endif
