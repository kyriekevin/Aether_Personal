import Foundation
import Observation

@MainActor
@Observable
public final class ResearchBriefsViewModel {
    public private(set) var briefs: [ResearchBrief] = []
    public var selectedLinkIds: Set<UUID> = []
    public var topicDraft: String = ""
    public private(set) var isBriefGenerationEnabled: Bool = true
    public private(set) var isGenerating: Bool = false
    public private(set) var errorMessage: String?
    public private(set) var statusBannerMessage: String?
    public private(set) var lastLinkOnlyExclusionNotice: String?
    public private(set) var lastSanitizedRequestJSON: String?
    public private(set) var lastSanitizedRequestId: String?
    public private(set) var outboundRequestCount: Int = 0
    public private(set) var lastOutboundRequest: BriefSynthesisRequest?
    /// Optional in-memory staged validated brief used for deterministic local verification rendering.
    public private(set) var stagedValidatedBrief: ResearchBrief?

    private var store: (any ResearchBriefsStore & SavedLinksStore & PrivacyControlStore)?
    private let storeFactory: (@Sendable () throws -> any ResearchBriefsStore & SavedLinksStore & PrivacyControlStore)?
    private let channel: any BriefSynthesisChannel
    private let clock: any TimelineClock
    public let timeoutDuration: Duration

    private var activeRaceGate: AsyncRaceGate<BriefSynthesisResponse, BriefSynthesisChannelError>?
    private var generationCounter: UInt64 = 0

    public init(
        store: any ResearchBriefsStore & SavedLinksStore & PrivacyControlStore,
        channel: any BriefSynthesisChannel = UnavailableBriefSynthesisChannel(),
        clock: any TimelineClock = SystemTimelineClock(),
        timeoutDuration: Duration = .seconds(ResearchBriefProtocol.defaultTimeoutSeconds)
    ) {
        self.store = store
        self.storeFactory = nil
        self.channel = channel
        self.clock = clock
        self.timeoutDuration = timeoutDuration
    }

    public init(
        storeFactory: @escaping @Sendable () throws -> any ResearchBriefsStore & SavedLinksStore & PrivacyControlStore,
        channel: any BriefSynthesisChannel = UnavailableBriefSynthesisChannel(),
        clock: any TimelineClock = SystemTimelineClock(),
        timeoutDuration: Duration = .seconds(ResearchBriefProtocol.defaultTimeoutSeconds)
    ) {
        self.store = nil
        self.storeFactory = storeFactory
        self.channel = channel
        self.clock = clock
        self.timeoutDuration = timeoutDuration
    }

    public var channelVersion: String { channel.channelVersion }
    public var isChannelAvailable: Bool { channel.isAvailable }

    @discardableResult
    public func reload() -> Bool {
        guard let activeStore = ensureStore() else {
            errorMessage = "无法打开本机档案，请重试"
            return false
        }
        do {
            isBriefGenerationEnabled = try activeStore.fetchBriefGenerationEnabled()
            briefs = try activeStore.fetchResearchBriefs()
            let liveLinks = try activeStore.fetchSavedLinks()
            let eligibleIds = Set(liveLinks.filter(\.isSendableByUser).map(\.id))
            selectedLinkIds = selectedLinkIds.intersection(eligibleIds)
            return true
        } catch {
            errorMessage = "无法读取专题简报，请重试"
            return false
        }
    }

    public func brief(id: UUID) -> ResearchBrief? {
        if let found = briefs.first(where: { $0.id == id }) {
            return found
        }
        if stagedValidatedBrief?.id == id {
            return stagedValidatedBrief
        }
        return nil
    }

    public func toggleLinkSelection(_ linkId: UUID) {
        if selectedLinkIds.contains(linkId) {
            selectedLinkIds.remove(linkId)
        } else {
            selectedLinkIds.insert(linkId)
        }
    }

    public func freshness(for brief: ResearchBrief, links: [SavedLink]) -> BriefSourceFreshnessStatus {
        let map = Dictionary(links.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return BriefFreshnessEvaluator.evaluate(brief: brief, currentLinksById: map)
    }

    public func freshness(for version: ResearchBriefVersion, links: [SavedLink]) -> BriefSourceFreshnessStatus {
        let map = Dictionary(links.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return BriefFreshnessEvaluator.evaluate(version: version, currentLinksById: map)
    }

    public func compareVersions(
        for brief: ResearchBrief,
        olderVersionNumber: Int,
        newerVersionNumber: Int
    ) -> BriefVersionComparison? {
        guard let older = brief.version(number: olderVersionNumber),
              let newer = brief.version(number: newerVersionNumber) else {
            return nil
        }
        return BriefVersionComparator.compare(older: older, newer: newer)
    }

    /// Persistent rollback switch (`22-briefs.md`: "回退：停用生成，保留原收藏").
    public func setBriefGenerationEnabled(_ enabled: Bool) {
        guard let activeStore = ensureStore() else {
            errorMessage = "无法打开本机档案，请重试"
            return
        }
        cancelInFlightGeneration()
        do {
            try activeStore.setBriefGenerationEnabled(enabled)
            isBriefGenerationEnabled = enabled
            errorMessage = nil
            statusBannerMessage = enabled
                ? "已恢复专题简报生成功能"
                : "已停用简报生成，原有收藏与已有简报均完整保留"
        } catch {
            errorMessage = "切换简报生成开关失败，请重试"
        }
    }

    public func cancelInFlightGeneration() {
        generationCounter &+= 1
        activeRaceGate?.finish(with: .failure(.cancelled))
        activeRaceGate = nil
        isGenerating = false
    }

    /// Invoked whenever a saved link is edited, deleted, revoked, or imported so any in-flight
    /// generation is aborted, stale in-memory request payloads are scrubbed, and freshness/revocation
    /// states refresh immediately.
    public func handleSavedLinksMutated() {
        cancelInFlightGeneration()
        lastSanitizedRequestJSON = nil
        lastSanitizedRequestId = nil
        lastOutboundRequest = nil
        lastLinkOnlyExclusionNotice = nil
        _ = reload()
    }

    public func resetAfterPrivacyWipe() {
        cancelInFlightGeneration()
        briefs = []
        selectedLinkIds = []
        topicDraft = ""
        stagedValidatedBrief = nil
        errorMessage = nil
        statusBannerMessage = nil
        lastLinkOnlyExclusionNotice = nil
        lastSanitizedRequestJSON = nil
        lastSanitizedRequestId = nil
        lastOutboundRequest = nil
        _ = reload()
    }

    /// Generates a new research brief (v1) from the user-selected saved links.
    @discardableResult
    public func generateBrief(
        from allLinks: [SavedLink],
        selectedIds: Set<UUID>? = nil,
        topicTitle: String? = nil,
        requestId: String = UUID().uuidString
    ) async -> ResearchBrief? {
        let effectiveSelectedIds = selectedIds ?? selectedLinkIds
        let chosenLinks = allLinks.filter { effectiveSelectedIds.contains($0.id) }
        return await executeSynthesis(
            briefId: nil,
            selectedLinks: chosenLinks,
            topicTitle: topicTitle ?? topicDraft,
            requestId: requestId
        )
    }

    /// Refreshes an existing brief into version `v(n+1)` while preserving all previous versions for comparison.
    @discardableResult
    public func refreshBrief(
        id briefId: UUID,
        from allLinks: [SavedLink],
        requestId: String = UUID().uuidString
    ) async -> ResearchBrief? {
        guard let existing = brief(id: briefId),
              let latest = existing.latestVersion else {
            errorMessage = "未找到需要重新生成的专题简报"
            return nil
        }
        let survivingIds = Set(latest.activeSourceLinkIds)
        let chosenLinks = allLinks.filter { survivingIds.contains($0.id) && $0.isSendableByUser }
        guard !chosenLinks.isEmpty else {
            errorMessage = "关联收藏已删除或已停用简报权限，无法重新生成新版简报"
            return nil
        }
        return await executeSynthesis(
            briefId: briefId,
            selectedLinks: chosenLinks,
            topicTitle: existing.title,
            requestId: requestId
        )
    }

    @discardableResult
    public func deleteBrief(id: UUID) -> Bool {
        guard let activeStore = ensureStore() else {
            errorMessage = "无法打开本机档案，请重试"
            return false
        }
        do {
            try activeStore.deleteResearchBrief(id: id)
            errorMessage = nil
            statusBannerMessage = "已删除该专题简报，原收藏完整保留"
            return reload()
        } catch {
            errorMessage = "删除专题简报失败，请重试"
            return false
        }
    }

    /// Deterministic local validation + staging seam used by AC5 Release performance measurement
    /// (verifies N paragraphs against exact excerpt spans + injection guard and renders into visible UI).
    @discardableResult
    public func validateAndStageLocalBrief(
        response: BriefSynthesisResponse,
        request: BriefSynthesisRequest,
        selectedSources: [BriefSourceSnapshot],
        briefId: UUID = UUID(),
        versionNumber: Int = 1
    ) -> BriefValidationOutcome {
        let outcome = BriefCitationValidator.validate(
            response: response,
            request: request,
            selectedSources: selectedSources
        )
        if case .valid(let title, let validatedParagraphs) = outcome {
            let now = clock.now()
            let versionId = UUID()
            let sources = selectedSources.map { src in
                ResearchBriefVersionSource(
                    versionId: versionId,
                    savedLinkId: src.savedLinkId,
                    sourceTitle: src.sourceTitle,
                    excerptVersion: src.excerptVersion,
                    contentFingerprint: src.contentFingerprint,
                    isRevoked: false
                )
            }
            let paragraphs = validatedParagraphs.enumerated().map { idx, vp in
                let pId = UUID()
                let cits = vp.citations.enumerated().map { cIdx, vc in
                    ResearchBriefCitation(
                        paragraphId: pId,
                        citationIndex: cIdx,
                        savedLinkId: vc.savedLinkId,
                        sourceVersion: vc.sourceVersion,
                        sourceTitle: vc.sourceTitle,
                        quotedSpan: vc.quotedSpan,
                        utf16Location: vc.utf16Location,
                        utf16Length: vc.utf16Length,
                        isRevoked: false
                    )
                }
                return ResearchBriefParagraph(
                    id: pId,
                    versionId: versionId,
                    paragraphIndex: idx,
                    paragraphKey: vp.paragraphKey,
                    bodyText: vp.bodyText,
                    isHiddenRevoked: false,
                    citations: cits
                )
            }
            let version = ResearchBriefVersion(
                id: versionId,
                briefId: briefId,
                versionNumber: versionNumber,
                requestId: request.requestId,
                channelVersion: response.channelVersion,
                createdAt: now,
                sources: sources,
                paragraphs: paragraphs,
                excludedLinkOnlyItems: request.excludedLinkOnlyItems
            )
            stagedValidatedBrief = ResearchBrief(
                id: briefId,
                title: title,
                currentVersionNumber: versionNumber,
                createdAt: now,
                updatedAt: now,
                versions: [version]
            )
        }
        return outcome
    }

    // MARK: - Core Synthesis Pipeline

    private func executeSynthesis(
        briefId: UUID?,
        selectedLinks: [SavedLink],
        topicTitle: String,
        requestId: String
    ) async -> ResearchBrief? {
        guard let activeStore = ensureStore() else {
            errorMessage = "无法打开本机档案，请重试"
            return nil
        }

        // Check persistent rollback switch BEFORE any channel call.
        do {
            let enabled = try activeStore.fetchBriefGenerationEnabled()
            isBriefGenerationEnabled = enabled
            guard enabled else {
                errorMessage = "已停用简报生成，原有收藏与已有简报均完整保留"
                return nil
            }
        } catch {
            errorMessage = "无法读取简报生成开关状态，请重试"
            return nil
        }

        guard !selectedLinks.isEmpty else {
            errorMessage = "请先勾选至少一条包含摘录的收藏"
            return nil
        }

        let sourceEpoch: Int64
        let wipeEpoch: Int64
        do {
            sourceEpoch = try activeStore.fetchBriefSourceEpoch()
            wipeEpoch = try activeStore.fetchPrivacyWipeEpoch()
        } catch {
            errorMessage = "无法读取本机来源版本，请重试"
            return nil
        }

        let built = BriefRequestBuilder.buildRequest(
            selectedLinks: selectedLinks,
            briefId: briefId,
            topicTitle: topicTitle,
            requestId: requestId,
            briefSourceEpoch: sourceEpoch,
            privacyWipeEpoch: wipeEpoch
        )

        if !built.excludedLinkOnlyItems.isEmpty {
            lastLinkOnlyExclusionNotice = "已跳过 \(built.excludedLinkOnlyItems.count) 条仅有链接的收藏：\(ResearchBriefProtocol.linkOnlyNonFabricationNotice)"
        } else {
            lastLinkOnlyExclusionNotice = nil
        }

        // AC2 & per-link sendability: If 0 sendable excerpts remain, refuse locally with ZERO outbound calls.
        guard !built.sendableSources.isEmpty else {
            if !built.excludedLinkOnlyItems.isEmpty {
                errorMessage = "\(ResearchBriefProtocol.linkOnlyNonFabricationNotice)。请至少选择一条包含摘录正文的收藏。"
            } else {
                errorMessage = "所选收藏均已关闭「允许用于专题简报」，请开启后再生成。"
            }
            return nil
        }

        lastSanitizedRequestJSON = built.request.canonicalSanitizedJSON()
        lastSanitizedRequestId = built.request.requestId
        errorMessage = nil
        statusBannerMessage = nil

        cancelInFlightGeneration()
        generationCounter &+= 1
        let capturedGen = generationCounter
        isGenerating = true

        guard channel.isAvailable else {
            isGenerating = false
            errorMessage = "当前没有可用的模型生成通道，原收藏已完整保留"
            return nil
        }

        outboundRequestCount += 1
        lastOutboundRequest = built.request

        let raceResult = await raceChannelSynthesis(request: built.request)

        guard generationCounter == capturedGen else {
            isGenerating = false
            return nil
        }
        isGenerating = false

        // Verify neither saved links nor privacy wipe changed while synthesis was in flight.
        do {
            let liveSourceEpoch = try activeStore.fetchBriefSourceEpoch()
            let liveWipeEpoch = try activeStore.fetchPrivacyWipeEpoch()
            guard liveSourceEpoch == sourceEpoch, liveWipeEpoch == wipeEpoch else {
                lastSanitizedRequestJSON = nil
                lastSanitizedRequestId = nil
                lastOutboundRequest = nil
                lastLinkOnlyExclusionNotice = nil
                statusBannerMessage = "生成期间关联收藏已变更或已清除，旧结果已放弃"
                _ = reload()
                return nil
            }
        } catch {
            errorMessage = "核对来源状态失败，请重试"
            return nil
        }

        let response: BriefSynthesisResponse
        switch raceResult {
        case .success(let value):
            response = value
        case .failure(.unavailable):
            errorMessage = "当前没有可用的模型生成通道，原收藏已完整保留"
            return nil
        case .failure(.timedOut):
            errorMessage = "生成简报超时，原收藏与已有简报均未受影响，请重试"
            return nil
        case .failure(.cancelled):
            return nil
        case .failure(.securityBlocked):
            errorMessage = "检测到越权外发指令，已拦截，未执行任何操作"
            return nil
        case .failure(.malformedOutput):
            errorMessage = "简报返回格式无效，已忽略，原收藏未受影响"
            return nil
        }

        // Strict deterministic AC1/AC2 citation & injection validation.
        let validation = BriefCitationValidator.validate(
            response: response,
            request: built.request,
            selectedSources: built.sendableSources
        )
        let validatedTitle: String
        let validatedParagraphs: [ValidatedBriefParagraph]
        switch validation {
        case .valid(let title, let paragraphs):
            validatedTitle = title
            validatedParagraphs = paragraphs
        case .rejected(_, let message):
            errorMessage = message
            return nil
        }

        do {
            let saved = try activeStore.saveResearchBriefVersion(
                briefId: briefId,
                title: validatedTitle,
                requestId: requestId,
                channelVersion: response.channelVersion,
                sources: built.sendableSources,
                paragraphs: validatedParagraphs,
                excludedLinkOnlyItems: built.excludedLinkOnlyItems,
                expectedSourceEpoch: sourceEpoch,
                expectedPrivacyWipeEpoch: wipeEpoch
            )
            _ = reload()
            errorMessage = nil
            if briefId == nil {
                topicDraft = ""
                statusBannerMessage = "已生成「\(saved.brief.title)」（第 \(saved.savedVersion.versionNumber) 版），每段均可点回原摘录核对"
            } else {
                statusBannerMessage = "已生成第 \(saved.savedVersion.versionNumber) 版，保留历史版本可供对比"
            }
            return saved.brief
        } catch TimelineStoreError.staleBriefSourceEpoch, TimelineStoreError.stalePrivacyWipeEpoch {
            lastSanitizedRequestJSON = nil
            lastSanitizedRequestId = nil
            lastOutboundRequest = nil
            lastLinkOnlyExclusionNotice = nil
            statusBannerMessage = "生成期间关联收藏已变更或已清除，旧结果已放弃"
            _ = reload()
            return nil
        } catch TimelineStoreError.briefGenerationDisabled {
            errorMessage = "已停用简报生成，原有收藏与已有简报均完整保留"
            return nil
        } catch {
            errorMessage = "保存专题简报失败，原收藏未受影响，请重试"
            return nil
        }
    }

    private func raceChannelSynthesis(
        request: BriefSynthesisRequest
    ) async -> Result<BriefSynthesisResponse, BriefSynthesisChannelError> {
        let gate = AsyncRaceGate<BriefSynthesisResponse, BriefSynthesisChannelError>()
        activeRaceGate = gate
        let activeChannel = channel
        let timeout = timeoutDuration

        let result = await withCheckedContinuation { (continuation: CheckedContinuation<Result<BriefSynthesisResponse, BriefSynthesisChannelError>, Never>) in
            gate.attachContinuation(continuation)
            let channelTask = Task {
                do {
                    let response = try await activeChannel.synthesize(request)
                    gate.finish(with: .success(response))
                } catch let error as BriefSynthesisChannelError {
                    gate.finish(with: .failure(error))
                } catch is CancellationError {
                    gate.finish(with: .failure(.cancelled))
                } catch {
                    gate.finish(with: .failure(.malformedOutput(error.localizedDescription)))
                }
            }
            let timeoutTask = Task {
                do {
                    try await Task.sleep(for: timeout)
                    gate.finish(with: .failure(.timedOut))
                } catch {
                    // Cancelled when channelTask finishes first
                }
            }
            gate.setTasks([channelTask, timeoutTask])
        }

        if activeRaceGate === gate {
            activeRaceGate = nil
        }
        return result
    }

    private func ensureStore() -> (any ResearchBriefsStore & SavedLinksStore & PrivacyControlStore)? {
        if let store { return store }
        guard let storeFactory else { return nil }
        do {
            let opened = try storeFactory()
            store = opened
            return opened
        } catch {
            return nil
        }
    }
}
