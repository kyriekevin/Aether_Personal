import Foundation
import Observation

public struct NoteParseEntryState: Sendable, Equatable {
    public var status: NoteParseStatus = .idle
    public var activeRequestId: String?
    public var latestReceipt: NoteParseReceipt?
    public var candidates: [NoteParseCandidate] = []
    public var snapshotAtParse: [LocalResultRevisionSnapshot] = []
    public var entryVersionAtParse: Int = 1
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
}

@MainActor
@Observable
public final class NoteParseViewModel {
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

    public func loadState(for entryId: UUID) {
        guard let store = ensureStore() else { return }
        guard let latest = try? store.fetchLatestParseState(entryId: entryId) else { return }
        var s = statesByEntry[entryId] ?? NoteParseEntryState()
        if s.status != .processing {
            s.status = latest.receipt.status
            s.activeRequestId = latest.receipt.requestId
            s.latestReceipt = latest.receipt
            s.candidates = latest.candidates
            s.entryVersionAtParse = latest.receipt.inputVersion
            s.snapshotAtParse = LocalResultRevisionSnapshot.capture(from: timelineViewModel.localResults(for: entryId))
            statesByEntry[entryId] = s
        }
    }

    /// Explicit user refusal: ZERO channel calls, confirmed data untouched.
    public func refuseOutboundSend(for entryId: UUID) {
        activeTasks[entryId]?.cancel()
        activeTasks[entryId] = nil
        var s = statesByEntry[entryId] ?? NoteParseEntryState()
        s.status = .refused
        s.errorMessage = nil
        statesByEntry[entryId] = s
    }

    /// Cancels an active in-flight parse task cleanly (e.g., when navigating away or restarting).
    public func cancelActiveParse(for entryId: UUID) {
        activeTasks[entryId]?.cancel()
        activeTasks[entryId] = nil
    }

    /// Starts parsing after explicit single-note consent. Synchronously transitions into `.processing`
    /// BEFORE launching the async channel call so the UI renders the processing state within < 150 ms.
    @discardableResult
    public func startParseAfterConsent(
        entryId: UUID,
        requestId: String? = nil
    ) -> Task<Void, Never>? {
        guard let entry = timelineViewModel.entry(id: entryId) else { return nil }
        activeTasks[entryId]?.cancel()

        let resolvedRequestId = requestId ?? UUID().uuidString
        let snapshot = LocalResultRevisionSnapshot.capture(from: timelineViewModel.localResults(for: entryId))
        let request = NoteParseRequest(
            protocolVersion: NoteParseProtocol.currentVersion,
            requestId: resolvedRequestId,
            entryId: entryId,
            inputVersion: entry.currentVersionNumber,
            rawText: entry.rawText,
            localResultSnapshot: snapshot
        )

        var s = statesByEntry[entryId] ?? NoteParseEntryState()
        s.status = .processing
        s.activeRequestId = resolvedRequestId
        s.entryVersionAtParse = entry.currentVersionNumber
        s.snapshotAtParse = snapshot
        s.errorMessage = nil
        statesByEntry[entryId] = s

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
        guard let store = ensureStore() else {
            setError("无法打开本机档案，请重试", for: entryId)
            return false
        }
        do {
            let updated = try store.updateParseCandidateValue(id: candidateId, kind: kind)
            updateCandidateInState(entryId: entryId, updated: updated)
            clearError(for: entryId)
            return true
        } catch {
            setError(errorText(for: error, fallback: "未能保存建议修改，请重试"), for: entryId)
            return false
        }
    }

    /// Explicitly resolves an ambiguous reference candidate (e.g. "刚才那个" with two amounts).
    @discardableResult
    public func selectDisambiguation(entryId: UUID, candidateId: UUID, optionId: String) -> Bool {
        guard let store = ensureStore() else {
            setError("无法打开本机档案，请重试", for: entryId)
            return false
        }
        do {
            let updated = try store.selectParseDisambiguation(candidateId: candidateId, optionId: optionId)
            updateCandidateInState(entryId: entryId, updated: updated)
            clearError(for: entryId)
            return true
        } catch {
            setError(errorText(for: error, fallback: "未能保存选择，请重试"), for: entryId)
            return false
        }
    }

    /// Rejects a single unwanted parse candidate (e.g., guessed expense) without affecting others.
    @discardableResult
    public func rejectCandidate(entryId: UUID, candidateId: UUID) -> Bool {
        guard let store = ensureStore() else {
            setError("无法打开本机档案，请重试", for: entryId)
            return false
        }
        do {
            let updated = try store.rejectParseCandidate(id: candidateId)
            updateCandidateInState(entryId: entryId, updated: updated)
            clearError(for: entryId)
            return true
        } catch {
            setError(errorText(for: error, fallback: "未能拒绝该建议，请重试"), for: entryId)
            return false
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
                expectedEntryVersion: current.entryVersionAtParse,
                expectedSnapshot: current.snapshotAtParse
            )
            _ = timelineViewModel.loadEntries()
            var next = statesByEntry[entryId] ?? NoteParseEntryState()
            next.status = result.parseReceipt.status
            next.latestReceipt = result.parseReceipt
            next.candidates = result.candidates
            next.snapshotAtParse = LocalResultRevisionSnapshot.capture(from: timelineViewModel.localResults(for: entryId))
            next.errorMessage = nil
            statesByEntry[entryId] = next
            return result.confirmationReceipt
        } catch {
            if let storeError = error as? TimelineStoreError, storeError == .staleNoteParseSnapshot {
                var next = statesByEntry[entryId] ?? NoteParseEntryState()
                next.status = .staleRejected
                next.candidates = []
                next.errorMessage = NoteParseStatus.staleRejected.userMessage
                statesByEntry[entryId] = next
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
            applyStateIfCurrent(requestId: request.requestId, entryId: request.entryId) { s in
                s.status = existing.status
                s.latestReceipt = existing
                s.candidates = existingCandidates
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

    private func invokeChannelWithTimeout(
        request: NoteParseRequest
    ) async -> Result<NoteParseChannelResponse, NoteParseChannelError> {
        let activeChannel = self.channel
        let timeout = self.timeoutDuration
        return await withTaskGroup(of: Result<NoteParseChannelResponse, NoteParseChannelError>.self) { group in
            group.addTask {
                do {
                    let response = try await activeChannel.parse(request)
                    return .success(response)
                } catch let parseError as NoteParseChannelError {
                    return .failure(parseError)
                } catch is CancellationError {
                    return .failure(.cancelled)
                } catch {
                    return .failure(.malformedOutput("channel_error"))
                }
            }
            group.addTask {
                do {
                    try await Task.sleep(for: timeout)
                    return .failure(.timedOut)
                } catch {
                    return .failure(.cancelled)
                }
            }
            let first = await group.next() ?? .failure(.cancelled)
            group.cancelAll()
            return first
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
                inputVersion: request.inputVersion,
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
                    expectedEntryVersion: request.inputVersion,
                    expectedSnapshot: request.localResultSnapshot
                )
                applyStateIfCurrent(requestId: request.requestId, entryId: request.entryId) { s in
                    s.status = saved.receipt.status
                    s.latestReceipt = saved.receipt
                    s.candidates = saved.candidates
                    s.errorMessage = nil
                }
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
            inputVersion: request.inputVersion,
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
        if let store = ensureStore(),
           let saved = try? store.saveParseOutcome(
            receipt: receipt,
            candidates: [],
            expectedEntryVersion: nil,
            expectedSnapshot: nil
           ) {
            savedReceipt = saved.receipt
        }
        applyStateIfCurrent(requestId: request.requestId, entryId: request.entryId) { s in
            s.status = status
            s.latestReceipt = savedReceipt
            s.candidates = []
            s.errorMessage = nil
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

    private func isActiveRequest(_ requestId: String, for entryId: UUID) -> Bool {
        statesByEntry[entryId]?.activeRequestId == requestId
    }

    private func applyStateIfCurrent(
        requestId: String,
        entryId: UUID,
        mutate: (inout NoteParseEntryState) -> Void
    ) {
        guard isActiveRequest(requestId, for: entryId) else { return }
        var s = statesByEntry[entryId] ?? NoteParseEntryState()
        mutate(&s)
        statesByEntry[entryId] = s
    }

    private func updateCandidateInState(entryId: UUID, updated: NoteParseCandidate) {
        var s = statesByEntry[entryId] ?? NoteParseEntryState()
        if let idx = s.candidates.firstIndex(where: { $0.id == updated.id }) {
            s.candidates[idx] = updated
        }
        statesByEntry[entryId] = s
    }

    private func setError(_ message: String, for entryId: UUID) {
        var s = statesByEntry[entryId] ?? NoteParseEntryState()
        s.errorMessage = message
        statesByEntry[entryId] = s
    }

    private func clearError(for entryId: UUID) {
        var s = statesByEntry[entryId] ?? NoteParseEntryState()
        s.errorMessage = nil
        statesByEntry[entryId] = s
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
