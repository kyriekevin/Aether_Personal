import Foundation
import Observation

public struct NoteParseEntryState: Sendable, Equatable {
    public var status: NoteParseStatus = .idle
    public var activeRequestId: String?
    public var latestReceipt: NoteParseReceipt?
    public var candidates: [NoteParseCandidate] = []
    public var basisAtParse: NoteParseBasis = NoteParseBasis()
    public var errorMessage: String?

    public init() {}

    public var pendingCandidates: [NoteParseCandidate] {
        candidates.filter { $0.status == .pending }
    }

    public var canConfirmPending: Bool {
        !pendingCandidates.isEmpty && !pendingCandidates.contains(where: \.requiresDisambiguationSelection)
    }

    public var isProcessing: Bool {
        status == .processing
    }

    /// True when the entry is not blocked in an in-flight parse or pending review, so the user can
    /// immediately continue with manual PA-05 local results.
    public var canContinueManually: Bool {
        status != .processing && pendingCandidates.isEmpty
    }
}

/// Lock-guarded first-wins gate used to race a channel call against a timeout without structured
/// `withTaskGroup` awaiting a non-cooperative channel past the deadline.
private final class ParseRaceGate: @unchecked Sendable {
    typealias RaceResult = Result<NoteParseChannelResponse, NoteParseChannelError>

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
public final class NoteParseViewModel {
    private struct PendingParseAttempt: Equatable {
        let requestId: String
        let basis: NoteParseBasis
    }

    public private(set) var statesByEntry: [UUID: NoteParseEntryState] = [:]
    public private(set) var outboundRequestCount: Int = 0
    public private(set) var lastOutboundRequest: NoteParseRequest?

    private let timelineViewModel: TimelineViewModel
    private var parseStore: (any NoteParseStore)?
    private let storeFactory: (@Sendable () throws -> any NoteParseStore)?
    private let channel: any NoteParseChannel
    private let clock: any TimelineClock
    public let timeoutDuration: Duration

    private var activeTasks: [UUID: Task<Void, Never>] = [:]
    private var pendingParseAttempts: [UUID: PendingParseAttempt] = [:]

    public init(
        timelineViewModel: TimelineViewModel,
        parseStore: any NoteParseStore,
        channel: any NoteParseChannel = UnavailableNoteParseChannel(),
        clock: any TimelineClock = SystemTimelineClock(),
        timeoutDuration: Duration = .seconds(NoteParseProtocol.defaultTimeoutSeconds)
    ) {
        self.timelineViewModel = timelineViewModel
        self.parseStore = parseStore
        self.storeFactory = nil
        self.channel = channel
        self.clock = clock
        self.timeoutDuration = timeoutDuration
    }

    public init(
        timelineViewModel: TimelineViewModel,
        storeFactory: @escaping @Sendable () throws -> any NoteParseStore,
        channel: any NoteParseChannel = UnavailableNoteParseChannel(),
        clock: any TimelineClock = SystemTimelineClock(),
        timeoutDuration: Duration = .seconds(NoteParseProtocol.defaultTimeoutSeconds)
    ) {
        self.timelineViewModel = timelineViewModel
        self.parseStore = nil
        self.storeFactory = storeFactory
        self.channel = channel
        self.clock = clock
        self.timeoutDuration = timeoutDuration
    }

    public var channelVersion: String { channel.channelVersion }

    public func state(for entryId: UUID) -> NoteParseEntryState {
        statesByEntry[entryId] ?? NoteParseEntryState()
    }

    /// True when this entry has already confirmed a parse batch and neither its entry version nor
    /// its local results have changed since confirmation.
    public func isConfirmedForCurrentBasis(entryId: UUID) -> Bool {
        guard let basis = currentBasis(for: entryId) else { return false }
        let current = state(for: entryId)
        return current.status == .confirmed && current.basisAtParse == basis
    }

    /// Clears any retained retry request ID for `entryId` so the next attempt allocates a fresh ID.
    public func resetPendingParseAttempt(for entryId: UUID) {
        pendingParseAttempts[entryId] = nil
    }

    public func loadState(for entryId: UUID) {
        guard let store = ensureStore() else { return }
        guard let latest = try? store.fetchLatestParseState(entryId: entryId) else { return }
        guard statesByEntry[entryId]?.status != .processing else { return }
        mutateState(for: entryId) { s in
            s.status = latest.receipt.status
            s.activeRequestId = latest.receipt.requestId
            s.latestReceipt = latest.receipt
            s.candidates = latest.candidates
            // Preserve the persisted basis from parse time (never rebase onto mutated local results).
            s.basisAtParse = latest.receipt.basis
        }
        if Self.isRetryableOrPendingStatus(latest.receipt.status), pendingParseAttempts[entryId] == nil {
            pendingParseAttempts[entryId] = PendingParseAttempt(
                requestId: latest.receipt.requestId,
                basis: latest.receipt.basis
            )
        }
    }

    /// Explicit user refusal: ZERO channel calls, confirmed data untouched.
    public func refuseOutboundSend(for entryId: UUID) {
        activeTasks[entryId]?.cancel()
        activeTasks[entryId] = nil
        mutateState(for: entryId) { s in
            s.status = .refused
            s.errorMessage = nil
        }
    }

    /// Cancels an active in-flight parse task cleanly (e.g., when navigating away or restarting).
    public func cancelActiveParse(for entryId: UUID) {
        activeTasks[entryId]?.cancel()
        activeTasks[entryId] = nil
    }

    /// Cancels all in-flight parse tasks and wipes in-memory parse state (called after confirmed privacy wipe).
    public func clearAllInMemoryState() {
        for task in activeTasks.values {
            task.cancel()
        }
        activeTasks.removeAll()
        statesByEntry.removeAll()
        pendingParseAttempts.removeAll()
    }

    /// Starts parsing after explicit single-note consent. Synchronously transitions into `.processing`
    /// BEFORE launching the async channel call so the UI renders the processing state within < 150 ms.
    @discardableResult
    public func startParseAfterConsent(
        entryId: UUID,
        requestId: String? = nil
    ) -> Task<Void, Never>? {
        guard let entry = timelineViewModel.entry(id: entryId) else { return nil }
        let wipeEpoch = currentWipeEpoch()
        let basis = NoteParseBasis.capture(
            entry: entry,
            localResults: timelineViewModel.localResults(for: entryId),
            privacyWipeEpoch: wipeEpoch
        )

        // AC4 UI guard: once confirmed on the unchanged (entryVersion, localResultSnapshot), do not
        // re-create a duplicate batch unless the user changes the entry or undoes/edits results.
        if requestId == nil && isConfirmedForCurrentBasis(entryId: entryId) {
            return nil
        }

        activeTasks[entryId]?.cancel()

        let resolvedRequestId: String
        if let requestId {
            resolvedRequestId = requestId
        } else if let pending = pendingParseAttempts[entryId], pending.basis == basis {
            resolvedRequestId = pending.requestId
        } else if let current = statesByEntry[entryId],
                  let existingId = current.activeRequestId,
                  current.basisAtParse == basis,
                  Self.isRetryableOrPendingStatus(current.status) {
            resolvedRequestId = existingId
        } else {
            resolvedRequestId = UUID().uuidString
        }

        if requestId == nil {
            pendingParseAttempts[entryId] = PendingParseAttempt(requestId: resolvedRequestId, basis: basis)
        }

        let request = NoteParseRequest(
            protocolVersion: NoteParseProtocol.currentVersion,
            requestId: resolvedRequestId,
            entryId: entryId,
            basis: basis,
            rawText: entry.rawText
        )

        mutateState(for: entryId) { s in
            s.status = .processing
            s.activeRequestId = resolvedRequestId
            s.basisAtParse = basis
            s.errorMessage = nil
        }

        let task = Task { [weak self] in
            guard let self else { return }
            await self.executeParse(request: request)
        }
        activeTasks[entryId] = task
        return task
    }

    /// Edits a pending parse candidate's value in place (before confirmation).
    @discardableResult
    public func editCandidate(entryId: UUID, candidateId: UUID, kind: LocalResultKind) -> Bool {
        mutateCandidate(entryId: entryId, fallbackMessage: "未能保存建议修改，请重试") { store in
            try store.updateParseCandidateValue(id: candidateId, kind: kind)
        }
    }

    /// Explicitly resolves an ambiguous reference candidate (e.g. "刚才那个" with two amounts).
    @discardableResult
    public func selectDisambiguation(entryId: UUID, candidateId: UUID, optionId: String) -> Bool {
        mutateCandidate(entryId: entryId, fallbackMessage: "未能保存选择，请重试") { store in
            try store.selectParseDisambiguation(candidateId: candidateId, optionId: optionId)
        }
    }

    /// Rejects a single unwanted parse candidate (e.g., guessed expense) without affecting others.
    @discardableResult
    public func rejectCandidate(entryId: UUID, candidateId: UUID) -> Bool {
        mutateCandidate(entryId: entryId, fallbackMessage: "未能拒绝该建议，请重试") { store in
            try store.rejectParseCandidate(id: candidateId)
        }
    }

    /// Commits all remaining pending parse candidates into PA-05 `local_results` + `local_result_receipts`
    /// atomically. Re-checks snapshot staleness and disambiguation completeness inside SQLite.
    @discardableResult
    public func confirmPendingCandidates(entryId: UUID) -> LocalConfirmationReceipt? {
        guard let store = ensureStore() else {
            setError("无法打开本机档案，请重试", for: entryId)
            return nil
        }
        let current = state(for: entryId)
        guard let requestId = current.activeRequestId else {
            setError("没有待确认的分析建议", for: entryId)
            return nil
        }
        let pending = current.pendingCandidates
        guard !pending.isEmpty else {
            setError("没有待确认的分析建议", for: entryId)
            return nil
        }
        if pending.contains(where: \.requiresDisambiguationSelection) {
            setError("请先明确选择歧义金额对应的项", for: entryId)
            return nil
        }

        do {
            let result = try store.confirmParseCandidates(
                entryId: entryId,
                requestId: requestId,
                expectedBasis: current.basisAtParse
            )
            _ = timelineViewModel.loadEntries()
            pendingParseAttempts[entryId] = nil
            mutateState(for: entryId) { next in
                next.status = result.parseReceipt.status
                next.latestReceipt = result.parseReceipt
                next.candidates = result.candidates
                next.basisAtParse = result.parseReceipt.basis
                next.errorMessage = nil
            }
            return result.confirmationReceipt
        } catch {
            if let storeError = error as? TimelineStoreError, storeError == .staleNoteParseSnapshot {
                pendingParseAttempts[entryId] = nil
                mutateState(for: entryId) { next in
                    next.status = .staleRejected
                    next.candidates = []
                    next.errorMessage = NoteParseStatus.staleRejected.userMessage
                }
            } else {
                setError(errorText(for: error, fallback: "未能确认分析建议，请重试"), for: entryId)
            }
            return nil
        }
    }

    // MARK: - Private execution

    private func executeParse(request: NoteParseRequest) async {
        // AC4: If this exact requestId already has persisted ready/confirmed candidates, deduplicate
        // without making a second outbound channel call or creating duplicate sub-items.
        if let store = ensureStore(),
           let existingReceipts = try? store.fetchParseReceipts(entryId: request.entryId),
           let existing = existingReceipts.first(where: { $0.requestId == request.requestId }),
           existing.status == .readyForReview || existing.status == .confirmed {
            let existingCandidates = (try? store.fetchParseCandidates(entryId: request.entryId, requestId: request.requestId)) ?? []
            if existing.status == .confirmed {
                pendingParseAttempts[request.entryId] = nil
            }
            applyStateIfCurrent(requestId: request.requestId, entryId: request.entryId) { s in
                s.status = existing.status
                s.latestReceipt = existing
                s.candidates = existingCandidates
                s.basisAtParse = existing.basis
                s.errorMessage = nil
            }
            return
        }

        // Default unavailable channel makes ZERO outbound network calls and never increments outbound count.
        if !channel.isAvailable {
            recordTerminalFailure(
                request: request,
                channelVersion: channel.channelVersion,
                status: .unavailable,
                reasonCode: "channel_unavailable"
            )
            return
        }

        outboundRequestCount += 1
        lastOutboundRequest = request

        let channelResult = await invokeChannelWithTimeout(request: request)
        if Task.isCancelled { return }

        guard isActiveRequest(request.requestId, for: request.entryId) else { return }

        switch channelResult {
        case .success(let response):
            guard let currentEntry = timelineViewModel.entry(id: request.entryId) else { return }
            let currentResults = timelineViewModel.localResults(for: request.entryId)
            let outcome = NoteParseValidator.validate(
                response: response,
                request: request,
                currentEntry: currentEntry,
                currentLocalResults: currentResults
            )
            handleValidationOutcome(outcome, request: request, response: response)

        case .failure(let error):
            switch error {
            case .unavailable:
                recordTerminalFailure(
                    request: request,
                    channelVersion: channel.channelVersion,
                    status: .unavailable,
                    reasonCode: "channel_unavailable"
                )
            case .timedOut:
                recordTerminalFailure(
                    request: request,
                    channelVersion: channel.channelVersion,
                    status: .timedOut,
                    reasonCode: "timeout_exceeded"
                )
            case .malformedOutput:
                recordTerminalFailure(
                    request: request,
                    channelVersion: channel.channelVersion,
                    status: .malformed,
                    reasonCode: "malformed_output"
                )
            case .unauthorizedExternalAction:
                recordTerminalFailure(
                    request: request,
                    channelVersion: channel.channelVersion,
                    status: .securityBlocked,
                    reasonCode: "unauthorized_external_action"
                )
            case .cancelled:
                break
            }
        }
    }

    /// Races the channel call against `timeoutDuration` using unstructured tasks and a lock-guarded
    /// continuation so even a non-cooperative channel that ignores Task cancellation cannot block
    /// past the deadline.
    private func invokeChannelWithTimeout(
        request: NoteParseRequest
    ) async -> Result<NoteParseChannelResponse, NoteParseChannelError> {
        let activeChannel = self.channel
        let timeout = self.timeoutDuration
        let gate = ParseRaceGate()

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                gate.attachContinuation(continuation)

                let channelTask = Task {
                    do {
                        let response = try await activeChannel.parse(request)
                        gate.finish(with: .success(response))
                    } catch let parseError as NoteParseChannelError {
                        gate.finish(with: .failure(parseError))
                    } catch is CancellationError {
                        gate.finish(with: .failure(.cancelled))
                    } catch {
                        gate.finish(with: .failure(.malformedOutput("channel_error")))
                    }
                }

                let timeoutTask = Task {
                    do {
                        try await Task.sleep(for: timeout)
                        gate.finish(with: .failure(.timedOut))
                    } catch {
                        // Cancelled when the channel won or the outer task cancelled.
                    }
                }

                gate.setTasks([channelTask, timeoutTask])
            }
        } onCancel: {
            gate.finish(with: .failure(.cancelled))
        }
    }

    private func handleValidationOutcome(
        _ outcome: NoteParseValidationOutcome,
        request: NoteParseRequest,
        response: NoteParseChannelResponse
    ) {
        switch outcome {
        case .valid(let candidates, let excludedReasons):
            let now = clock.now()
            let status: NoteParseStatus = candidates.isEmpty ? .noActionableCandidates : .readyForReview
            let summary = Self.sanitizedSummary(
                protocolVersion: response.protocolVersion,
                channelVersion: response.channelVersion,
                status: status,
                candidateCount: candidates.count,
                excludedReasons: excludedReasons,
                reasonCode: nil
            )
            let receipt = NoteParseReceipt(
                requestId: request.requestId,
                entryId: request.entryId,
                basis: request.basis,
                protocolVersion: response.protocolVersion,
                channelVersion: response.channelVersion,
                status: status,
                candidateCount: candidates.count,
                excludedCount: excludedReasons.count,
                sanitizedSummary: summary,
                createdAt: now,
                updatedAt: now
            )
            guard let store = ensureStore() else {
                setError("无法打开本机档案，请重试", for: request.entryId)
                return
            }
            do {
                let saved = try store.saveParseOutcome(
                    receipt: receipt,
                    candidates: candidates,
                    expectedBasis: request.basis
                )
                if saved.receipt.status == .noActionableCandidates {
                    pendingParseAttempts[request.entryId] = nil
                }
                applyStateIfCurrent(requestId: request.requestId, entryId: request.entryId) { s in
                    s.status = saved.receipt.status
                    s.latestReceipt = saved.receipt
                    s.candidates = saved.candidates
                    s.basisAtParse = saved.receipt.basis
                    s.errorMessage = nil
                }
            } catch TimelineStoreError.stalePrivacyWipeEpoch, TimelineStoreError.entryNotFound {
                // Confirmed wipe happened while this async response was in flight: drop completely,
                // never resurrect cleared state on disk or in memory.
                pendingParseAttempts[request.entryId] = nil
                statesByEntry[request.entryId] = nil
            } catch TimelineStoreError.staleNoteParseSnapshot {
                recordTerminalFailure(
                    request: request,
                    channelVersion: response.channelVersion,
                    status: .staleRejected,
                    reasonCode: "snapshot_changed_at_save"
                )
            } catch {
                setError("未能保存分析建议，原文已保留，可继续手动记录", for: request.entryId)
            }

        case .stale(let reason):
            recordTerminalFailure(
                request: request,
                channelVersion: response.channelVersion,
                status: .staleRejected,
                reasonCode: reason
            )

        case .malformed(let reason):
            recordTerminalFailure(
                request: request,
                channelVersion: response.channelVersion,
                status: .malformed,
                reasonCode: reason
            )

        case .securityBlocked(let reason):
            recordTerminalFailure(
                request: request,
                channelVersion: response.channelVersion,
                status: .securityBlocked,
                reasonCode: reason
            )
        }
    }

    private func recordTerminalFailure(
        request: NoteParseRequest,
        channelVersion: String,
        status: NoteParseStatus,
        reasonCode: String
    ) {
        let now = clock.now()
        let summary = Self.sanitizedSummary(
            protocolVersion: request.protocolVersion,
            channelVersion: channelVersion,
            status: status,
            candidateCount: 0,
            excludedReasons: [],
            reasonCode: reasonCode
        )
        let receipt = NoteParseReceipt(
            requestId: request.requestId,
            entryId: request.entryId,
            basis: request.basis,
            protocolVersion: request.protocolVersion,
            channelVersion: channelVersion,
            status: status,
            candidateCount: 0,
            excludedCount: 0,
            sanitizedSummary: summary,
            createdAt: now,
            updatedAt: now
        )
        var savedReceipt = receipt
        if let store = ensureStore() {
            do {
                let saved = try store.saveParseOutcome(
                    receipt: receipt,
                    candidates: [],
                    expectedBasis: nil
                )
                savedReceipt = saved.receipt
            } catch TimelineStoreError.stalePrivacyWipeEpoch, TimelineStoreError.entryNotFound {
                pendingParseAttempts[request.entryId] = nil
                statesByEntry[request.entryId] = nil
                return
            } catch {
                // Fall back to in-memory terminal status below.
            }
        }
        if !Self.isRetryableOrPendingStatus(status) {
            pendingParseAttempts[request.entryId] = nil
        }
        applyStateIfCurrent(requestId: request.requestId, entryId: request.entryId) { s in
            s.status = status
            s.latestReceipt = savedReceipt
            s.candidates = []
            s.errorMessage = nil
        }
    }

    private static func isRetryableOrPendingStatus(_ status: NoteParseStatus) -> Bool {
        switch status {
        case .timedOut, .unavailable, .malformed, .readyForReview:
            return true
        default:
            return false
        }
    }

    private static func sanitizedSummary(
        protocolVersion: Int,
        channelVersion: String,
        status: NoteParseStatus,
        candidateCount: Int,
        excludedReasons: [NoteParseExclusionReason],
        reasonCode: String?
    ) -> String {
        var parts = [
            "protocol=v\(protocolVersion)",
            "channel=\(channelVersion)",
            "status=\(status.rawValue)",
            "candidates=\(candidateCount)",
            "excluded=\(excludedReasons.count)"
        ]
        if !excludedReasons.isEmpty {
            let codes = excludedReasons.map(\.rawValue).joined(separator: ",")
            parts.append("reasons=\(codes)")
        } else if let reasonCode {
            parts.append("reason=\(reasonCode)")
        }
        return parts.joined(separator: " ")
    }

    private func currentBasis(for entryId: UUID) -> NoteParseBasis? {
        guard let entry = timelineViewModel.entry(id: entryId) else { return nil }
        return NoteParseBasis.capture(
            entry: entry,
            localResults: timelineViewModel.localResults(for: entryId),
            privacyWipeEpoch: currentWipeEpoch()
        )
    }

    private func currentWipeEpoch() -> Int64 {
        guard let privacyStore = ensureStore() as? any PrivacyControlStore else { return 0 }
        return (try? privacyStore.fetchPrivacyWipeEpoch()) ?? 0
    }

    private func mutateCandidate(
        entryId: UUID,
        fallbackMessage: String,
        operation: (any NoteParseStore) throws -> NoteParseCandidate
    ) -> Bool {
        guard let store = ensureStore() else {
            setError("无法打开本机档案，请重试", for: entryId)
            return false
        }
        do {
            let updated = try operation(store)
            mutateState(for: entryId) { s in
                if let idx = s.candidates.firstIndex(where: { $0.id == updated.id }) {
                    s.candidates[idx] = updated
                }
                s.errorMessage = nil
            }
            return true
        } catch {
            setError(errorText(for: error, fallback: fallbackMessage), for: entryId)
            return false
        }
    }

    private func isActiveRequest(_ requestId: String, for entryId: UUID) -> Bool {
        statesByEntry[entryId]?.activeRequestId == requestId
    }

    private func mutateState(for entryId: UUID, _ mutate: (inout NoteParseEntryState) -> Void) {
        var s = statesByEntry[entryId] ?? NoteParseEntryState()
        mutate(&s)
        statesByEntry[entryId] = s
    }

    private func applyStateIfCurrent(
        requestId: String,
        entryId: UUID,
        mutate: (inout NoteParseEntryState) -> Void
    ) {
        guard isActiveRequest(requestId, for: entryId) else { return }
        mutateState(for: entryId, mutate)
    }

    private func setError(_ message: String, for entryId: UUID) {
        mutateState(for: entryId) { $0.errorMessage = message }
    }

    private func errorText(for error: Error, fallback: String) -> String {
        switch error {
        case TimelineStoreError.staleNoteParseSnapshot, TimelineStoreError.staleLocalResultRevision:
            return NoteParseStatus.staleRejected.userMessage
        case TimelineStoreError.invalidNoteParse(let msg), TimelineStoreError.invalidLocalResult(let msg):
            return msg
        case TimelineStoreError.emptyLocalResultBatch:
            return "没有待确认的分析建议"
        default:
            return fallback
        }
    }

    private func ensureStore() -> (any NoteParseStore)? {
        if let parseStore { return parseStore }
        guard let storeFactory else { return nil }
        if let opened = try? storeFactory() {
            parseStore = opened
            return opened
        }
        return nil
    }
}
