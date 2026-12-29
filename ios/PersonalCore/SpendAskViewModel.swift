import Foundation
import Observation

public struct SpendAskPendingClarification: Sendable, Equatable {
    public let requestId: String
    public let question: String
    public let prompt: String
    public let options: [SpendAskClarificationOption]
    public let channelVersion: String

    public init(
        requestId: String,
        question: String,
        prompt: String,
        options: [SpendAskClarificationOption],
        channelVersion: String
    ) {
        self.requestId = requestId
        self.question = question
        self.prompt = prompt
        self.options = options
        self.channelVersion = channelVersion
    }
}

private final class SpendAskRaceGate: @unchecked Sendable {
    typealias RaceResult = Result<SpendAskIntentResponse, SpendAskIntentChannelError>

    private let lock = NSLock()
    private var continuation: CheckedContinuation<RaceResult, Never>?
    private var pendingResult: RaceResult?
    private var finished = false
    private var tasks: [Task<Void, Never>] = []

    func setTasks(_ newTasks: [Task<Void, Never>]) {
        let shouldCancel = lock.withLock {
            tasks = newTasks
            return finished
        }
        if shouldCancel {
            for task in newTasks { task.cancel() }
        }
    }

    func attachContinuation(_ cont: CheckedContinuation<RaceResult, Never>) {
        let immediate: RaceResult? = lock.withLock {
            if let pending = pendingResult {
                pendingResult = nil
                return pending
            }
            continuation = cont
            return nil
        }
        if let immediate {
            cont.resume(returning: immediate)
        }
    }

    func finish(with result: RaceResult) {
        let (cont, tasksToCancel): (CheckedContinuation<RaceResult, Never>?, [Task<Void, Never>]) = lock.withLock {
            guard !finished else { return (nil, []) }
            finished = true
            let captured = tasks
            tasks = []
            if let existing = continuation {
                continuation = nil
                return (existing, captured)
            } else {
                pendingResult = result
                return (nil, captured)
            }
        }
        for task in tasksToCancel { task.cancel() }
        cont?.resume(returning: result)
    }
}

@MainActor
@Observable
public final class SpendAskViewModel {
    private struct RetryableEvaluation {
        let requestId: String
        let question: String
        let window: SpendAskResolvedWindow
        let channelVersion: String
    }

    public var questionDraft: String = ""
    public private(set) var records: [SpendAskRecord] = []
    public private(set) var isProcessing: Bool = false
    public private(set) var pendingClarification: SpendAskPendingClarification?
    public private(set) var manualFallbackPrompt: String?
    public private(set) var errorMessage: String?
    public private(set) var statusNotice: String?
    public private(set) var expandedRecordIds: Set<UUID> = []
    public var selectedCitation: SpendAskCitation?

    public private(set) var outboundRequestCount: Int = 0
    public private(set) var lastOutboundRequest: SpendAskIntentRequest?

    private var store: (any SpendAskStore & PrivacyControlStore)?
    private let storeFactory: (@Sendable () throws -> any SpendAskStore & PrivacyControlStore)?
    private let channel: any SpendAskIntentChannel
    private let clock: any TimelineClock
    public let timeoutDuration: Duration

    private var activeTask: Task<Void, Never>?
    private var retryableEvaluation: RetryableEvaluation?
    private var generationCounter: UInt64 = 0

    public init(
        store: any SpendAskStore & PrivacyControlStore,
        channel: any SpendAskIntentChannel = UnavailableSpendAskIntentChannel(),
        clock: any TimelineClock = SystemTimelineClock(),
        timeoutDuration: Duration = .seconds(SpendAskProtocol.defaultTimeoutSeconds)
    ) {
        self.store = store
        self.storeFactory = nil
        self.channel = channel
        self.clock = clock
        self.timeoutDuration = timeoutDuration
    }

    public init(
        storeFactory: @escaping @Sendable () throws -> any SpendAskStore & PrivacyControlStore,
        channel: any SpendAskIntentChannel = UnavailableSpendAskIntentChannel(),
        clock: any TimelineClock = SystemTimelineClock(),
        timeoutDuration: Duration = .seconds(SpendAskProtocol.defaultTimeoutSeconds)
    ) {
        self.store = nil
        self.storeFactory = storeFactory
        self.channel = channel
        self.clock = clock
        self.timeoutDuration = timeoutDuration
    }

    public var channelVersion: String { channel.channelVersion }
    public var isChannelAvailable: Bool { channel.isAvailable }
    public var latestRecord: SpendAskRecord? { records.first }
    public var canSubmitQuestion: Bool {
        !isProcessing && !questionDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    public var canRetryEvaluation: Bool {
        retryableEvaluation != nil && !isProcessing
    }
    public var today: EventCalendarDay {
        EventCalendarDay(date: clock.now(), timeZone: clock.currentTimeZone())
    }
    public var timeZone: TimeZone { clock.currentTimeZone() }

    @discardableResult
    public func reload() -> Bool {
        guard let activeStore = ensureStore() else {
            errorMessage = "无法打开本机档案，请重试"
            return false
        }
        do {
            let loaded = try activeStore.fetchSpendAskRecords()
            records = loaded
            let validExpandableIds = Set(loaded.filter(\.canExpandCitations).map(\.id))
            expandedRecordIds = expandedRecordIds.intersection(validExpandableIds)
            if let currentCitation = selectedCitation {
                let stillExists = loaded.contains { rec in
                    rec.canExpandCitations && rec.allCitations.contains(where: { $0.id == currentCitation.id })
                }
                if !stillExists {
                    selectedCitation = nil
                }
            }
            return true
        } catch {
            errorMessage = "无法读取历史提问记录，请重试"
            return false
        }
    }

    /// Cancels in-flight work and wipes all in-memory ask state (called after confirmed privacy wipe).
    public func resetAfterPrivacyWipe() {
        generationCounter &+= 1
        activeTask?.cancel()
        activeTask = nil
        isProcessing = false
        pendingClarification = nil
        manualFallbackPrompt = nil
        retryableEvaluation = nil
        expandedRecordIds.removeAll()
        selectedCitation = nil
        errorMessage = nil
        statusNotice = nil
        _ = reload()
    }

    public func dismissMessages() {
        errorMessage = nil
        statusNotice = nil
    }

    public func dismissClarification() {
        pendingClarification = nil
    }

    public func isExpanded(_ recordId: UUID) -> Bool {
        guard let rec = records.first(where: { $0.id == recordId }), rec.canExpandCitations else {
            return false
        }
        return expandedRecordIds.contains(recordId)
    }

    /// Expands or collapses cited voucher rows for an authorized ask record.
    /// Explicitly refuses expansion for any invalidated/revoked record.
    @discardableResult
    public func toggleExpandCitations(for recordId: UUID) -> Bool {
        guard let rec = records.first(where: { $0.id == recordId }) else { return false }
        if rec.isInvalidated {
            expandedRecordIds.remove(recordId)
            statusNotice = rec.invalidationReason ?? "对应来源已撤权或失效，无法展开历史凭证"
            return false
        }
        guard rec.canExpandCitations else {
            expandedRecordIds.remove(recordId)
            return false
        }
        if expandedRecordIds.contains(recordId) {
            expandedRecordIds.remove(recordId)
            return false
        } else {
            expandedRecordIds.insert(recordId)
            return true
        }
    }

    /// Submits a natural-language spend question through the constrained intent boundary.
    /// Never creates a capture, timeline event, or spend entry.
    @discardableResult
    public func submitQuestion(_ overrideQuestion: String? = nil) async -> SpendAskRecord? {
        let rawQuestion = (overrideQuestion ?? questionDraft).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawQuestion.isEmpty else {
            errorMessage = "请输入消费问题，例如“本周花了多少”"
            return nil
        }

        // Local guard against SQL / code queries before even calling any channel.
        if SpendAskIntentValidator.containsForbiddenSQL(rawQuestion) {
            errorMessage = "仅支持限定时间范围的消费统计，不支持任意代码或 SQL 查询"
            pendingClarification = nil
            manualFallbackPrompt = nil
            return nil
        }

        // Local ambiguity guard: if the question is clearly temporally ambiguous, ask to clarify first
        // without guessing or making unnecessary channel calls when unavailable.
        if SpendAskIntentValidator.isAmbiguousTimeQuestion(rawQuestion) && !channel.isAvailable {
            pendingClarification = SpendAskPendingClarification(
                requestId: UUID().uuidString,
                question: rawQuestion,
                prompt: "“\(rawQuestion)”时间范围不明确，请先选择具体区间",
                options: SpendAskClarificationOption.defaultWindowOptions,
                channelVersion: "local-clarify-v1"
            )
            manualFallbackPrompt = nil
            errorMessage = nil
            statusNotice = nil
            return nil
        }

        guard let activeStore = ensureStore() else {
            errorMessage = "无法打开本机档案，请重试"
            return nil
        }

        activeTask?.cancel()
        generationCounter &+= 1
        let expectedGeneration = generationCounter
        let wipeEpochBefore = (try? activeStore.fetchPrivacyWipeEpoch()) ?? 0

        let requestId = UUID().uuidString
        let request = SpendAskIntentRequest(
            protocolVersion: SpendAskProtocol.currentVersion,
            requestId: requestId,
            question: rawQuestion,
            referenceLocalDay: today.isoString,
            timeZoneId: timeZone.identifier
        )

        isProcessing = true
        pendingClarification = nil
        manualFallbackPrompt = nil
        errorMessage = nil
        statusNotice = nil
        retryableEvaluation = nil

        // If default production channel is unavailable, make ZERO outbound calls and show manual fallback.
        if !channel.isAvailable {
            isProcessing = false
            manualFallbackPrompt = "当前没有已获准的模型解析通道，可直接点选下方时间范围按本机同一口径统计（零网络外发）"
            return nil
        }

        outboundRequestCount += 1
        lastOutboundRequest = request

        let raceResult = await raceIntentChannel(request: request)

        // Drop stale response if another request started or a privacy wipe occurred mid-flight.
        guard expectedGeneration == generationCounter else {
            return nil
        }
        let wipeEpochAfter = (try? activeStore.fetchPrivacyWipeEpoch()) ?? wipeEpochBefore
        guard wipeEpochAfter == wipeEpochBefore else {
            isProcessing = false
            _ = reload()
            return nil
        }

        isProcessing = false

        switch raceResult {
        case .success(let response):
            do {
                let validated = try SpendAskIntentValidator.validate(response, for: request)
                switch validated {
                case .resolved(_, let windowKind, let startISO, let endISO):
                    let customStart = startISO.flatMap { EventCalendarDay(strictISOString: $0) }
                    let customEnd = endISO.flatMap { EventCalendarDay(strictISOString: $0) }
                    guard let window = SpendAskResolvedWindow.resolve(
                        kind: windowKind,
                        customStartDay: customStart,
                        customEndDayInclusive: customEnd,
                        referenceDate: clock.now(),
                        timeZone: clock.currentTimeZone()
                    ) else {
                        errorMessage = "无法解析所选时间范围，请手动选择区间"
                        manualFallbackPrompt = "请直接点选下方时间范围按本机同一口径统计"
                        return nil
                    }
                    let saved = evaluateAndPersist(
                        requestId: requestId,
                        question: rawQuestion,
                        window: window,
                        channelVersion: response.channelVersion
                    )
                    if saved != nil && overrideQuestion == nil {
                        questionDraft = ""
                    }
                    return saved

                case .needsClarification(let prompt, let options):
                    pendingClarification = SpendAskPendingClarification(
                        requestId: requestId,
                        question: rawQuestion,
                        prompt: prompt,
                        options: options,
                        channelVersion: response.channelVersion
                    )
                    return nil

                case .unsupported(let reason):
                    errorMessage = reason
                    manualFallbackPrompt = "当前支持统计限定时间范围内的消费合计，可点选下方区间查看"
                    return nil
                }
            } catch let channelError as SpendAskIntentChannelError {
                handleChannelError(channelError)
                return nil
            } catch {
                errorMessage = "意图解析返回格式无效，请直接点选下方时间范围统计"
                manualFallbackPrompt = "请直接点选下方时间范围按本机同一口径统计"
                return nil
            }

        case .failure(let channelError):
            handleChannelError(channelError)
            return nil
        }
    }

    /// Resolves a pending clarification prompt after the user explicitly chooses a concrete window.
    @discardableResult
    public func selectClarificationOption(_ option: SpendAskClarificationOption) -> SpendAskRecord? {
        guard let pending = pendingClarification else { return nil }
        let customStart = option.customStartDayISO.flatMap { EventCalendarDay(strictISOString: $0) }
        let customEnd = option.customEndDayInclusiveISO.flatMap { EventCalendarDay(strictISOString: $0) }
        guard let window = SpendAskResolvedWindow.resolve(
            kind: option.windowKind,
            customStartDay: customStart,
            customEndDayInclusive: customEnd,
            referenceDate: clock.now(),
            timeZone: clock.currentTimeZone()
        ) else {
            errorMessage = "所选日期范围无效"
            return nil
        }
        let saved = evaluateAndPersist(
            requestId: pending.requestId,
            question: "\(pending.question)（已选：\(option.label)）",
            window: window,
            channelVersion: pending.channelVersion
        )
        if saved != nil {
            pendingClarification = nil
            questionDraft = ""
        }
        return saved
    }

    /// Direct manual period execution (used as offline/no-model fallback and deterministic benchmark entry).
    @discardableResult
    public func runManualWindow(
        kind: SpendAskWindowKind,
        customStartDay: EventCalendarDay? = nil,
        customEndDayInclusive: EventCalendarDay? = nil,
        questionOverride: String? = nil,
        requestId: String = UUID().uuidString,
        channelVersion: String = "manual-local-v1"
    ) -> SpendAskRecord? {
        guard let window = SpendAskResolvedWindow.resolve(
            kind: kind,
            customStartDay: customStartDay,
            customEndDayInclusive: customEndDayInclusive,
            referenceDate: clock.now(),
            timeZone: clock.currentTimeZone()
        ) else {
            errorMessage = "所选日期范围无效，结束日期不能早于开始日期"
            return nil
        }
        let trimmedDraft = (questionOverride ?? questionDraft).trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveQuestion = trimmedDraft.isEmpty ? "\(window.kind.shortTitle)花了多少" : trimmedDraft
        manualFallbackPrompt = nil
        pendingClarification = nil
        errorMessage = nil
        statusNotice = nil

        let saved = evaluateAndPersist(
            requestId: requestId,
            question: effectiveQuestion,
            window: window,
            channelVersion: channelVersion
        )
        if saved != nil && questionOverride == nil {
            questionDraft = ""
        }
        return saved
    }

    /// Retries persisting the last failed evaluation using the exact same `requestId` (idempotent).
    @discardableResult
    public func retryLastEvaluation() -> SpendAskRecord? {
        guard let pending = retryableEvaluation else { return nil }
        return evaluateAndPersist(
            requestId: pending.requestId,
            question: pending.question,
            window: pending.window,
            channelVersion: pending.channelVersion
        )
    }

    // MARK: - Private Helpers

    private func evaluateAndPersist(
        requestId: String,
        question: String,
        window: SpendAskResolvedWindow,
        channelVersion: String
    ) -> SpendAskRecord? {
        guard let activeStore = ensureStore() else {
            errorMessage = "无法打开本机档案，请重试"
            return nil
        }
        do {
            let sourceEntries = try activeStore.fetchSpendSourceEntries()
            let localEntries = try activeStore.fetchEntries()
            let localResults = try activeStore.fetchAllLocalResults()
            let links = try activeStore.fetchSpendCandidateLinks()

            let evaluated = SpendAskEngine.evaluate(
                question: question,
                requestId: requestId,
                window: window,
                channelVersion: channelVersion,
                sourceEntries: sourceEntries,
                localEntries: localEntries,
                localResults: localResults,
                links: links,
                referenceDate: clock.now(),
                timeZone: clock.currentTimeZone()
            )
            let saved = try activeStore.saveSpendAskRecord(evaluated)
            retryableEvaluation = nil
            errorMessage = nil
            _ = reload()
            return saved
        } catch TimelineStoreError.spendAskSourceRevoked {
            retryableEvaluation = nil
            errorMessage = "对应外部账源刚刚被撤权，无法生成统计结果"
            _ = reload()
            return nil
        } catch {
            retryableEvaluation = RetryableEvaluation(
                requestId: requestId,
                question: question,
                window: window,
                channelVersion: channelVersion
            )
            errorMessage = "保存提问结果失败，原始数据未受影响，请点重试"
            return nil
        }
    }

    private func handleChannelError(_ error: SpendAskIntentChannelError) {
        switch error {
        case .unavailable:
            manualFallbackPrompt = "当前没有已获准的模型解析通道，可直接点选下方时间范围按本机同一口径统计（零网络外发）"
        case .timedOut:
            errorMessage = "提问解析超时，未新增任何记录，请重试或直接选择下方时间范围"
            manualFallbackPrompt = "可直接点选下方时间范围按本机同一口径统计"
        case .malformedOutput(let detail):
            errorMessage = "提问解析返回格式无效（\(detail)），已忽略，请重试或直接选择时间范围"
            manualFallbackPrompt = "可直接点选下方时间范围按本机同一口径统计"
        case .unauthorizedQuery(let detail):
            errorMessage = detail
        case .cancelled:
            statusNotice = "已取消本次提问"
        }
    }

    private func raceIntentChannel(
        request: SpendAskIntentRequest
    ) async -> Result<SpendAskIntentResponse, SpendAskIntentChannelError> {
        let gate = SpendAskRaceGate()
        let channelRef = channel
        let timeout = timeoutDuration

        let worker = Task.detached(priority: .userInitiated) {
            do {
                let response = try await channelRef.parseIntent(request)
                gate.finish(with: .success(response))
            } catch let channelErr as SpendAskIntentChannelError {
                gate.finish(with: .failure(channelErr))
            } catch is CancellationError {
                gate.finish(with: .failure(.cancelled))
            } catch {
                gate.finish(with: .failure(.malformedOutput("未知错误")))
            }
        }

        let timer = Task.detached(priority: .utility) {
            do {
                try await Task.sleep(for: timeout)
                gate.finish(with: .failure(.timedOut))
            } catch {
                // Cancelled once worker finishes first.
            }
        }

        gate.setTasks([worker, timer])

        return await withCheckedContinuation { cont in
            gate.attachContinuation(cont)
        }
    }

    private func ensureStore() -> (any SpendAskStore & PrivacyControlStore)? {
        if let existing = store {
            return existing
        }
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
