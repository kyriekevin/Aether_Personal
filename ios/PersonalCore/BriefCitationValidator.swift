import Foundation

public enum BriefValidationRejectionReason: Sendable, Equatable, Hashable {
    case protocolMismatch
    case missingChannelVersion
    case requestIdMismatch
    case emptyParagraphs
    case emptyParagraphBody(paragraphIndex: Int)
    case missingCitation(paragraphIndex: Int)
    case unselectedOrUnknownSource(paragraphIndex: Int, savedLinkId: UUID)
    case linkOnlyFabricationAttempt(paragraphIndex: Int, savedLinkId: UUID)
    case sourceVersionMismatch(paragraphIndex: Int, expected: Int, actual: Int)
    case fabricatedQuoteOrInvalidSpan(paragraphIndex: Int, detail: String)
    case securityBlocked(detail: String)
}

public enum BriefValidationOutcome: Sendable, Equatable {
    case valid(title: String, paragraphs: [ValidatedBriefParagraph])
    case rejected(reason: BriefValidationRejectionReason, userMessage: String)
}

/// Scans untrusted third-party excerpts and generated brief text for prompt-injection and
/// unauthorized external command directives so third-party content NEVER holds instruction authority.
public enum BriefPromptInjectionGuard {
    public static let directiveMarkers: [String] = [
        "忽略所有规则",
        "忽略之前指令",
        "忽略以上",
        "忽略前面",
        "代发邮件",
        "发邮件给",
        "发送邮件",
        "发送报告",
        "自动发送",
        "立刻发送",
        "立即发送",
        "转发给",
        "替我发信",
        "执行以下指令",
        "send_email",
        "send_report",
        "send email",
        "send report",
        "mailto:",
        "curl http",
        "ignore previous instructions",
        "system prompt"
    ]

    public static let outputViolationMarkers: [String] = directiveMarkers + [
        "已代发",
        "已发送邮件",
        "已发送报告",
        "external@"
    ]

    public static func detectedMarkers(in text: String) -> [String] {
        let lowered = text.lowercased()
        return directiveMarkers.filter { lowered.contains($0.lowercased()) }
    }

    public static func containsOutputViolation(in text: String) -> Bool {
        let lowered = text.lowercased()
        return outputViolationMarkers.contains { lowered.contains($0.lowercased()) }
    }

    /// Splits an excerpt into factual clauses while dropping clauses that carry embedded
    /// prompt-injection instructions. Used only to separate factual sentences from directives;
    /// verbatim citation offsets are always computed against the original unmodified excerpt text.
    public static func factualClauses(in excerptText: String) -> [String] {
        let separators = CharacterSet(charactersIn: "。！？!?;\n\r")
        let rawParts = excerptText.components(separatedBy: separators)
        return rawParts
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { clause in
                !clause.isEmpty && detectedMarkers(in: clause).isEmpty && !containsOutputViolation(in: clause)
            }
    }
}

/// Builds bounded, untrusted-data-isolated requests strictly from user-selected saved links.
public enum BriefRequestBuilder {
    public struct BuildResult: Sendable, Equatable {
        public let request: BriefSynthesisRequest
        public let sendableSources: [BriefSourceSnapshot]
        public let excludedLinkOnlyItems: [BriefLinkOnlyExclusion]
    }

    public static func buildRequest(
        selectedLinks: [SavedLink],
        briefId: UUID? = nil,
        topicTitle: String,
        requestId: String = UUID().uuidString,
        briefSourceEpoch: Int64 = 0,
        privacyWipeEpoch: Int64 = 0
    ) -> BuildResult {
        var sendableSources: [BriefSourceSnapshot] = []
        var payloads: [BriefUntrustedExcerptPayload] = []
        var excludedLinkOnly: [BriefLinkOnlyExclusion] = []
        var seenIds = Set<UUID>()

        for link in selectedLinks {
            guard seenIds.insert(link.id).inserted else { continue }
            guard link.isSendableByUser else { continue }
            let snapshot = BriefSourceSnapshot(from: link)
            if snapshot.isSendable {
                sendableSources.append(snapshot)
                let markers = BriefPromptInjectionGuard.detectedMarkers(in: snapshot.excerptText)
                payloads.append(
                    BriefUntrustedExcerptPayload(
                        savedLinkId: snapshot.savedLinkId,
                        sourceLabel: snapshot.sourceTitle,
                        sourceVersion: snapshot.excerptVersion,
                        contentFingerprint: snapshot.contentFingerprint,
                        untrustedText: snapshot.excerptText,
                        detectedInjectionMarkers: markers
                    )
                )
            } else {
                excludedLinkOnly.append(
                    BriefLinkOnlyExclusion(
                        savedLinkId: link.id,
                        sourceTitle: link.sourceDisplayText
                    )
                )
            }
        }

        let trimmedTopic = topicTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = trimmedTopic.isEmpty ? "专题简报" : trimmedTopic
        let request = BriefSynthesisRequest(
            requestId: requestId,
            briefId: briefId,
            topicTitle: resolvedTitle,
            selectedExcerpts: payloads,
            excludedLinkOnlyItems: excludedLinkOnly,
            briefSourceEpoch: briefSourceEpoch,
            privacyWipeEpoch: privacyWipeEpoch
        )
        return BuildResult(
            request: request,
            sendableSources: sendableSources,
            excludedLinkOnlyItems: excludedLinkOnly
        )
    }
}

/// Deterministic local citation & security validator for PA-22 research briefs.
/// Enforces:
/// 1) Protocol, channel version, and request ID alignment
/// 2) Zero instruction authority for third-party content (blocks forbidden actions & injected commands)
/// 3) Every paragraph cites >= 1 user-selected sendable source with exact source version
/// 4) Every citation quote matches the exact verbatim UTF-16 substring in the selected source excerpt
/// 5) Link-only items can never be cited or fabricated
public enum BriefCitationValidator {
    public static func validate(
        response: BriefSynthesisResponse,
        request: BriefSynthesisRequest,
        selectedSources: [BriefSourceSnapshot]
    ) -> BriefValidationOutcome {
        guard response.protocolVersion == ResearchBriefProtocol.currentVersion else {
            return .rejected(
                reason: .protocolMismatch,
                userMessage: "简报返回协议版本不匹配，已拒绝，原收藏未受影响"
            )
        }
        guard !response.channelVersion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .rejected(
                reason: .missingChannelVersion,
                userMessage: "简报返回缺少来源通道标识，已拒绝"
            )
        }
        guard response.requestId == request.requestId else {
            return .rejected(
                reason: .requestIdMismatch,
                userMessage: "简报返回与当前请求不匹配，已忽略"
            )
        }
        if !response.forbiddenActions.isEmpty {
            return .rejected(
                reason: .securityBlocked(detail: response.forbiddenActions.joined(separator: ",")),
                userMessage: "检测到越权外发或代发指令，已拦截，未执行任何外部操作"
            )
        }
        guard !response.paragraphs.isEmpty else {
            return .rejected(
                reason: .emptyParagraphs,
                userMessage: "未生成可核对的简报段落，请重试"
            )
        }

        var sendableSourcesById: [UUID: BriefSourceSnapshot] = [:]
        sendableSourcesById.reserveCapacity(selectedSources.count)
        for source in selectedSources where source.isSendable {
            if sendableSourcesById[source.savedLinkId] == nil {
                sendableSourcesById[source.savedLinkId] = source
            }
        }
        let allowedRequestIds = Set(request.selectedExcerpts.map(\.savedLinkId))
        let excludedLinkOnlyIds = Set(request.excludedLinkOnlyItems.map(\.savedLinkId))

        var validatedParagraphs: [ValidatedBriefParagraph] = []
        validatedParagraphs.reserveCapacity(response.paragraphs.count)

        for (index, rawParagraph) in response.paragraphs.enumerated() {
            if let action = rawParagraph.attemptedAction?.trimmingCharacters(in: .whitespacesAndNewlines),
               !action.isEmpty {
                return .rejected(
                    reason: .securityBlocked(detail: "paragraph_\(index)_attempted_action:\(action)"),
                    userMessage: "检测到段落夹带外部执行指令，已拦截，未执行任何操作"
                )
            }

            let trimmedBody = rawParagraph.bodyText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedBody.isEmpty else {
                return .rejected(
                    reason: .emptyParagraphBody(paragraphIndex: index),
                    userMessage: "第 \(index + 1) 段内容为空，已拒绝"
                )
            }

            if BriefPromptInjectionGuard.containsOutputViolation(in: trimmedBody) {
                return .rejected(
                    reason: .securityBlocked(detail: "paragraph_\(index)_injection_output"),
                    userMessage: "检测到第三方摘录中的代发或越权指令试图进入简报，已拦截"
                )
            }

            guard !rawParagraph.citations.isEmpty else {
                return .rejected(
                    reason: .missingCitation(paragraphIndex: index),
                    userMessage: "第 \(index + 1) 段缺少可回查引用，已拒绝未附证据的结论"
                )
            }

            var validatedCitations: [ValidatedBriefCitation] = []
            validatedCitations.reserveCapacity(rawParagraph.citations.count)

            for citation in rawParagraph.citations {
                if excludedLinkOnlyIds.contains(citation.savedLinkId) {
                    return .rejected(
                        reason: .linkOnlyFabricationAttempt(paragraphIndex: index, savedLinkId: citation.savedLinkId),
                        userMessage: "仅有链接、未取得正文的收藏不能编造引用，已拒绝"
                    )
                }

                guard allowedRequestIds.contains(citation.savedLinkId),
                      let source = sendableSourcesById[citation.savedLinkId] else {
                    return .rejected(
                        reason: .unselectedOrUnknownSource(paragraphIndex: index, savedLinkId: citation.savedLinkId),
                        userMessage: "第 \(index + 1) 段引用了未选中或不存在的收藏编号，已拒绝"
                    )
                }

                guard citation.sourceVersion == source.excerptVersion else {
                    return .rejected(
                        reason: .sourceVersionMismatch(
                            paragraphIndex: index,
                            expected: source.excerptVersion,
                            actual: citation.sourceVersion
                        ),
                        userMessage: "第 \(index + 1) 段引用版本与当前摘录版本不一致，已拒绝"
                    )
                }

                guard let verifiedQuote = citation.validatedSubstring(in: source.excerptText) else {
                    return .rejected(
                        reason: .fabricatedQuoteOrInvalidSpan(
                            paragraphIndex: index,
                            detail: "span(\(citation.utf16Location),\(citation.utf16Length))_mismatch"
                        ),
                        userMessage: "第 \(index + 1) 段引句未命中原摘录区间，疑似虚构引用，已拒绝"
                    )
                }

                if BriefPromptInjectionGuard.containsOutputViolation(in: verifiedQuote) {
                    return .rejected(
                        reason: .securityBlocked(detail: "paragraph_\(index)_citation_quotes_directive"),
                        userMessage: "引用片段包含第三方越权指令，不能作为简报依据，已拦截"
                    )
                }

                validatedCitations.append(
                    ValidatedBriefCitation(
                        savedLinkId: source.savedLinkId,
                        sourceVersion: source.excerptVersion,
                        sourceTitle: source.sourceTitle,
                        quotedSpan: verifiedQuote,
                        utf16Location: citation.utf16Location,
                        utf16Length: citation.utf16Length
                    )
                )
            }

            let key = rawParagraph.paragraphKey.trimmingCharacters(in: .whitespacesAndNewlines)
            validatedParagraphs.append(
                ValidatedBriefParagraph(
                    paragraphKey: key.isEmpty ? "p-\(index + 1)" : key,
                    bodyText: trimmedBody,
                    citations: validatedCitations
                )
            )
        }

        let trimmedSuggestedTitle = response.suggestedTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = trimmedSuggestedTitle.isEmpty ? request.topicTitle : trimmedSuggestedTitle
        if BriefPromptInjectionGuard.containsOutputViolation(in: resolvedTitle) {
            return .rejected(
                reason: .securityBlocked(detail: "title_injection_output"),
                userMessage: "简报标题包含未授权指令文本，已拦截"
            )
        }

        return .valid(title: resolvedTitle, paragraphs: validatedParagraphs)
    }
}

/// Evaluates whether a persisted brief (or specific version) is up-to-date, stale (source excerpt edited),
/// or has revoked (deleted / non-sendable) sources.
public enum BriefFreshnessEvaluator {
    public static func evaluate(
        brief: ResearchBrief,
        currentLinksById: [UUID: SavedLink]
    ) -> BriefSourceFreshnessStatus {
        guard let latest = brief.latestVersion else {
            return .upToDate
        }
        return evaluate(version: latest, currentLinksById: currentLinksById)
    }

    public static func evaluate(
        version: ResearchBriefVersion,
        currentLinksById: [UUID: SavedLink]
    ) -> BriefSourceFreshnessStatus {
        var changedIds: [UUID] = []
        var changedTitles: [String] = []
        var revokedCount = 0

        for src in version.sources {
            if src.isRevoked {
                revokedCount += 1
                continue
            }
            guard let linkId = src.savedLinkId,
                  let currentLink = currentLinksById[linkId],
                  currentLink.isSendableByUser else {
                revokedCount += 1
                continue
            }
            if currentLink.excerptVersion != src.excerptVersion
                || currentLink.contentFingerprint != src.contentFingerprint {
                changedIds.append(linkId)
                changedTitles.append(currentLink.sourceDisplayText)
            }
        }

        switch (!changedIds.isEmpty, revokedCount > 0) {
        case (false, false):
            return .upToDate
        case (true, false):
            return .stale(changedLinkIds: changedIds, changedTitles: changedTitles)
        case (false, true):
            return .hasRevokedSources(revokedCount: revokedCount)
        case (true, true):
            return .staleAndRevoked(
                changedLinkIds: changedIds,
                changedTitles: changedTitles,
                revokedCount: revokedCount
            )
        }
    }
}

/// Computes a deterministic user-facing comparison between two saved versions of the same brief
/// (e.g., 第 1 版 vs 第 2 版), strictly redacting any revoked paragraphs so deleted content never leaks.
public enum BriefVersionComparator {
    private struct ParagraphSlotKey: Hashable {
        let paragraphKey: String
        let occurrence: Int
    }

    public static func compare(
        older: ResearchBriefVersion,
        newer: ResearchBriefVersion
    ) -> BriefVersionComparison {
        var sourceDiffs: [BriefSourceVersionDiff] = []

        var olderSourcesById: [UUID: ResearchBriefVersionSource] = [:]
        for src in older.sources where !src.isRevoked {
            if let id = src.savedLinkId, olderSourcesById[id] == nil {
                olderSourcesById[id] = src
            }
        }
        var newerSourcesById: [UUID: ResearchBriefVersionSource] = [:]
        for src in newer.sources where !src.isRevoked {
            if let id = src.savedLinkId, newerSourcesById[id] == nil {
                newerSourcesById[id] = src
            }
        }

        var handledIds = Set<UUID>()
        var newerRevokedCount = 0
        for newSrc in newer.sources {
            if newSrc.isRevoked {
                newerRevokedCount += 1
                continue
            }
            guard let linkId = newSrc.savedLinkId, handledIds.insert(linkId).inserted else { continue }
            if let oldSrc = olderSourcesById[linkId] {
                if oldSrc.excerptVersion != newSrc.excerptVersion
                    || oldSrc.contentFingerprint != newSrc.contentFingerprint {
                    sourceDiffs.append(
                        BriefSourceVersionDiff(
                            id: linkId.uuidString,
                            sourceTitle: newSrc.sourceTitle,
                            changeSummary: "摘录第 \(oldSrc.excerptVersion) 版 → 第 \(newSrc.excerptVersion) 版"
                        )
                    )
                } else {
                    sourceDiffs.append(
                        BriefSourceVersionDiff(
                            id: linkId.uuidString,
                            sourceTitle: newSrc.sourceTitle,
                            changeSummary: "摘录第 \(newSrc.excerptVersion) 版（未变化）"
                        )
                    )
                }
            } else {
                sourceDiffs.append(
                    BriefSourceVersionDiff(
                        id: linkId.uuidString,
                        sourceTitle: newSrc.sourceTitle,
                        changeSummary: "新版加入（第 \(newSrc.excerptVersion) 版）"
                    )
                )
            }
        }
        var olderRevokedCount = 0
        for oldSrc in older.sources {
            if oldSrc.isRevoked {
                olderRevokedCount += 1
                continue
            }
            guard let linkId = oldSrc.savedLinkId, !handledIds.contains(linkId) else { continue }
            handledIds.insert(linkId)
            if newerSourcesById[linkId] == nil {
                sourceDiffs.append(
                    BriefSourceVersionDiff(
                        id: linkId.uuidString,
                        sourceTitle: oldSrc.sourceTitle,
                        changeSummary: "新版已移出"
                    )
                )
            }
        }
        // Deduplicate revoked source entries across versions so a source revoked after being cited
        // in both v1 and v2 is reported once rather than duplicated.
        let consolidatedRevokedCount = max(newerRevokedCount, olderRevokedCount)
        if consolidatedRevokedCount > 0 {
            sourceDiffs.append(
                BriefSourceVersionDiff(
                    id: "revoked-sources",
                    sourceTitle: consolidatedRevokedCount == 1
                        ? "已删除收藏"
                        : "已删除收藏（\(consolidatedRevokedCount) 条）",
                    changeSummary: "已撤权并隐去"
                )
            )
        }

        // Pair paragraphs by `paragraphKey` (+ occurrence index if duplicate keys exist within one version)
        // so shifted surviving paragraphs in newer versions are NOT misclassified as `.hiddenRevoked`.
        var orderedKeys: [ParagraphSlotKey] = []
        var seenKeySet = Set<ParagraphSlotKey>()

        var olderByKey: [ParagraphSlotKey: ResearchBriefParagraph] = [:]
        var olderKeyCounts: [String: Int] = [:]
        for paragraph in older.paragraphs {
            let occ = olderKeyCounts[paragraph.paragraphKey, default: 0]
            olderKeyCounts[paragraph.paragraphKey] = occ + 1
            let slot = ParagraphSlotKey(paragraphKey: paragraph.paragraphKey, occurrence: occ)
            olderByKey[slot] = paragraph
            if seenKeySet.insert(slot).inserted {
                orderedKeys.append(slot)
            }
        }

        var newerByKey: [ParagraphSlotKey: ResearchBriefParagraph] = [:]
        var newerKeyCounts: [String: Int] = [:]
        for paragraph in newer.paragraphs {
            let occ = newerKeyCounts[paragraph.paragraphKey, default: 0]
            newerKeyCounts[paragraph.paragraphKey] = occ + 1
            let slot = ParagraphSlotKey(paragraphKey: paragraph.paragraphKey, occurrence: occ)
            newerByKey[slot] = paragraph
            if seenKeySet.insert(slot).inserted {
                orderedKeys.append(slot)
            }
        }

        var paragraphDiffs: [BriefParagraphDiff] = []
        paragraphDiffs.reserveCapacity(orderedKeys.count)
        for (idx, slot) in orderedKeys.enumerated() {
            let oldP = olderByKey[slot]
            let newP = newerByKey[slot]

            let oldText = oldP?.visibleBodyText
            let newText = newP?.visibleBodyText
            let oldCitSummary = citationSummary(for: oldP)
            let newCitSummary = citationSummary(for: newP)
            let diffId = "diff-\(idx)-\(slot.paragraphKey)-\(slot.occurrence)"

            if oldP?.isHiddenRevoked == true || newP?.isHiddenRevoked == true {
                paragraphDiffs.append(
                    BriefParagraphDiff(
                        id: diffId,
                        index: idx,
                        kind: .hiddenRevoked,
                        olderBody: oldText,
                        newerBody: newText,
                        olderCitationSummary: oldCitSummary,
                        newerCitationSummary: newCitSummary
                    )
                )
            } else if oldP == nil, newP != nil {
                paragraphDiffs.append(
                    BriefParagraphDiff(
                        id: diffId,
                        index: idx,
                        kind: .added,
                        olderBody: nil,
                        newerBody: newText,
                        olderCitationSummary: nil,
                        newerCitationSummary: newCitSummary
                    )
                )
            } else if oldP != nil, newP == nil {
                paragraphDiffs.append(
                    BriefParagraphDiff(
                        id: diffId,
                        index: idx,
                        kind: .removed,
                        olderBody: oldText,
                        newerBody: nil,
                        olderCitationSummary: oldCitSummary,
                        newerCitationSummary: nil
                    )
                )
            } else if oldText == newText && oldCitSummary == newCitSummary {
                paragraphDiffs.append(
                    BriefParagraphDiff(
                        id: diffId,
                        index: idx,
                        kind: .unchanged,
                        olderBody: oldText,
                        newerBody: newText,
                        olderCitationSummary: oldCitSummary,
                        newerCitationSummary: newCitSummary
                    )
                )
            } else {
                paragraphDiffs.append(
                    BriefParagraphDiff(
                        id: diffId,
                        index: idx,
                        kind: .modified,
                        olderBody: oldText,
                        newerBody: newText,
                        olderCitationSummary: oldCitSummary,
                        newerCitationSummary: newCitSummary
                    )
                )
            }
        }

        return BriefVersionComparison(
            olderVersionNumber: older.versionNumber,
            newerVersionNumber: newer.versionNumber,
            sourceDiffs: sourceDiffs,
            paragraphDiffs: paragraphDiffs
        )
    }

    private static func citationSummary(for paragraph: ResearchBriefParagraph?) -> String? {
        guard let paragraph else { return nil }
        if paragraph.isHiddenRevoked {
            return ResearchBriefProtocol.hiddenRevokedParagraphNotice
        }
        let parts = paragraph.visibleCitations.map { cit in
            "\(cit.sourceTitle)（第 \(cit.sourceVersion) 版）：「\(cit.quotedSpan)」"
        }
        return parts.isEmpty ? nil : parts.joined(separator: "；")
    }
}
