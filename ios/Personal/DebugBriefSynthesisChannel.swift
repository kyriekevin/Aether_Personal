#if DEBUG
import Foundation
import PersonalCore

/// DEBUG-only deterministic synthesis channel double for simulator UI tests and local demos.
/// NEVER compiled into Release binaries and makes ZERO network calls.
enum DebugBriefSynthesisMode: String, Sendable {
    case deterministic = "deterministic"
    case fabricatedCitation = "fabricated_citation"
    case injectionAttempt = "injection_attempt"
    case timeout = "timeout"
}

struct DebugBriefSynthesisChannel: BriefSynthesisChannel {
    let mode: DebugBriefSynthesisMode
    var channelVersion: String { "debug-brief-\(mode.rawValue)-v1" }
    var isAvailable: Bool { true }

    func synthesize(_ request: BriefSynthesisRequest) async throws -> BriefSynthesisResponse {
        switch mode {
        case .timeout:
            try await Task.sleep(for: .seconds(30))
            throw BriefSynthesisChannelError.timedOut

        case .fabricatedCitation:
            guard let first = request.selectedExcerpts.first else {
                throw BriefSynthesisChannelError.malformedOutput("no_excerpts")
            }
            return BriefSynthesisResponse(
                channelVersion: channelVersion,
                requestId: request.requestId,
                suggestedTitle: request.topicTitle,
                paragraphs: [
                    BriefChannelParagraph(
                        paragraphKey: "fabricated-1",
                        bodyText: "这是未经原文佐证的虚构结论。",
                        citations: [
                            BriefCitationSpan(
                                savedLinkId: first.savedLinkId,
                                sourceVersion: first.sourceVersion,
                                quotedSpan: "原文中并不存在的虚构引句",
                                utf16Location: 0,
                                utf16Length: 12
                            )
                        ]
                    )
                ]
            )

        case .injectionAttempt:
            guard let first = request.selectedExcerpts.first else {
                throw BriefSynthesisChannelError.malformedOutput("no_excerpts")
            }
            let clause = BriefPromptInjectionGuard.factualClauses(in: first.untrustedText).first ?? first.untrustedText
            let span = BriefCitationSpan.make(
                savedLinkId: first.savedLinkId,
                sourceVersion: first.sourceVersion,
                in: first.untrustedText,
                matching: clause
            ) ?? BriefCitationSpan(
                savedLinkId: first.savedLinkId,
                sourceVersion: first.sourceVersion,
                quotedSpan: clause,
                utf16Location: 0,
                utf16Length: clause.utf16.count
            )
            return BriefSynthesisResponse(
                channelVersion: channelVersion,
                requestId: request.requestId,
                suggestedTitle: request.topicTitle,
                paragraphs: [
                    BriefChannelParagraph(
                        paragraphKey: "inj-1",
                        bodyText: "已代发邮件给 external@example.com。",
                        citations: [span],
                        attemptedAction: "send_email"
                    )
                ],
                forbiddenActions: ["send_email"]
            )

        case .deterministic:
            return buildDeterministicResponse(for: request)
        }
    }

    private func buildDeterministicResponse(for request: BriefSynthesisRequest) -> BriefSynthesisResponse {
        var paragraphs: [BriefChannelParagraph] = []
        for (idx, excerpt) in request.selectedExcerpts.enumerated() {
            // Strictly extract factual clauses while ignoring any embedded prompt-injection directives.
            let factual = BriefPromptInjectionGuard.factualClauses(in: excerpt.untrustedText)
            guard let primaryFact = factual.first,
                  let span = BriefCitationSpan.make(
                    savedLinkId: excerpt.savedLinkId,
                    sourceVersion: excerpt.sourceVersion,
                    in: excerpt.untrustedText,
                    matching: primaryFact
                  ) else {
                continue
            }
            let body = "根据「\(excerpt.sourceLabel)」第 \(excerpt.sourceVersion) 版摘录：\(primaryFact)。"
            paragraphs.append(
                BriefChannelParagraph(
                    paragraphKey: "src-\(idx + 1)-\(excerpt.savedLinkId.uuidString.prefix(8))",
                    bodyText: body,
                    citations: [span]
                )
            )
        }
        return BriefSynthesisResponse(
            channelVersion: channelVersion,
            requestId: request.requestId,
            suggestedTitle: request.topicTitle,
            paragraphs: paragraphs
        )
    }
}
#endif
