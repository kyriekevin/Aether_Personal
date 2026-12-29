import Foundation
import Observation

@MainActor
@Observable
public final class PreferenceMemoryViewModel {
    public private(set) var preferences: [PersonalPreference] = []
    public private(set) var pendingPreferences: [PersonalPreference] = []
    public private(set) var approvedPreferences: [PersonalPreference] = []
    public private(set) var activeApprovedCount: Int = 0
    public private(set) var expiredApprovedCount: Int = 0
    public private(set) var isPreferenceInjectionEnabled: Bool = true
    public var selectedScope: PreferenceScope = .travel

    public private(set) var latestRequestPreview: PreferenceScopedSuggestionRequest?
    public private(set) var latestRequestPreviewDisplayJSON: String = ""
    public private(set) var latestRun: PreferenceSuggestionRun?
    public private(set) var previousRun: PreferenceSuggestionRun?
    public private(set) var latestDiff: PreferenceContextDiff?
    public private(set) var isProcessingSuggestion: Bool = false
    public private(set) var errorMessage: String?
    public private(set) var statusBannerMessage: String?
    public private(set) var lastForgottenSourceEntryId: UUID?
    public private(set) var lastForgottenNoticeActive: Bool = false

    public private(set) var outboundRequestCount: Int = 0
    public private(set) var lastOutboundRequest: PreferenceScopedSuggestionRequest?

    private var store: (any PreferenceMemoryStore & TimelineStore & PrivacyControlStore)?
    private let storeFactory: (@Sendable () throws -> any PreferenceMemoryStore & TimelineStore & PrivacyControlStore)?
    private let channel: any PreferenceSuggestionChannel
    private let clock: any TimelineClock
    public let timeoutDuration: Duration

    private var activeRaceGate: AsyncRaceGate<PreferenceScopedSuggestionResponse, PreferenceSuggestionChannelError>?
    private var generationCounter: UInt64 = 0

    public init(
        store: any PreferenceMemoryStore & TimelineStore & PrivacyControlStore,
        channel: any PreferenceSuggestionChannel = UnavailablePreferenceSuggestionChannel(),
        clock: any TimelineClock = SystemTimelineClock(),
        timeoutDuration: Duration = .seconds(PreferenceMemoryProtocol.defaultTimeoutSeconds)
    ) {
        self.store = store
        self.storeFactory = nil
        self.channel = channel
        self.clock = clock
        self.timeoutDuration = timeoutDuration
    }

    public init(
        storeFactory: @escaping @Sendable () throws -> any PreferenceMemoryStore & TimelineStore & PrivacyControlStore,
        channel: any PreferenceSuggestionChannel = UnavailablePreferenceSuggestionChannel(),
        clock: any TimelineClock = SystemTimelineClock(),
        timeoutDuration: Duration = .seconds(PreferenceMemoryProtocol.defaultTimeoutSeconds)
    ) {
        self.store = nil
        self.storeFactory = storeFactory
        self.channel = channel
        self.clock = clock
        self.timeoutDuration = timeoutDuration
    }

    public var today: EventCalendarDay {
        EventCalendarDay(date: clock.now(), timeZone: clock.currentTimeZone())
    }

    public var timeZone: TimeZone {
        clock.currentTimeZone()
    }

    public var channelVersion: String {
        channel.channelVersion
    }

    public var isChannelAvailable: Bool {
        channel.isAvailable
    }

    private func rebuildCachedPartitions() {
        let localToday = today
        var pending: [PersonalPreference] = []
        var approved: [PersonalPreference] = []
        var activeCount = 0
        var expiredCount = 0
        pending.reserveCapacity(16)
        approved.reserveCapacity(preferences.count)
        for pref in preferences {
            switch pref.status {
            case .pending:
                pending.append(pref)
            case .approved:
                approved.append(pref)
                if pref.isExpired(on: localToday) {
                    expiredCount += 1
                } else {
                    activeCount += 1
                }
            }
        }
        pendingPreferences = pending
        approvedPreferences = approved
        activeApprovedCount = activeCount
        expiredApprovedCount = expiredCount
    }

    private static func buildDisplayPreviewJSON(for request: PreferenceScopedSuggestionRequest) -> String {
        let maxInlineItems = 8
        guard request.appliedPreferences.count > maxInlineItems else {
            return request.canonicalSanitizedJSON()
        }
        let previewSlice = Array(request.appliedPreferences.prefix(maxInlineItems))
        let truncatedRequest = PreferenceScopedSuggestionRequest(
            protocolVersion: request.protocolVersion,
            requestId: request.requestId,
            scope: request.scope,
            prompt: request.prompt,
            localTodayISO: request.localTodayISO,
            memoryEpoch: request.memoryEpoch,
            privacyWipeEpoch: request.privacyWipeEpoch,
            appliedPreferences: previewSlice,
            excludedPreferenceCount: request.excludedPreferenceCount
        )
        let omitted = request.appliedPreferences.count - maxInlineItems
        return truncatedRequest.canonicalSanitizedJSON()
            + "\n// 其余 \(omitted) 条同范围生效偏好已省略预览，完整请求共携带 \(request.appliedPreferences.count) 条"
    }

    @discardableResult
    public func reload() -> Bool {
        guard let activeStore = ensureStore() else {
            errorMessage = "无法打开本机档案，请重试"
            return false
        }
        do {
            let localToday = today
            isPreferenceInjectionEnabled = try activeStore.fetchPreferenceInjectionEnabled()
            let prunedCount = try activeStore.pruneExpiredPreferencesAndCaches(on: localToday)
            if prunedCount > 0 {
                previousRun = nil
            }
            preferences = try activeStore.fetchAllPreferences()
            rebuildCachedPartitions()
            let persistedRuns = try activeStore.fetchSuggestionRuns(limit: 2, on: localToday)
            if let persistedLatest = persistedRuns.first {
                latestRun = persistedLatest
                if persistedRuns.count > 1 {
                    previousRun = persistedRuns[1]
                    latestDiff = PreferenceContextAssembler.diff(before: persistedRuns[1], after: persistedLatest)
                } else {
                    latestDiff = nil
                }
            } else {
                latestRun = nil
                latestDiff = nil
            }
            _ = refreshScopedPreviewOnly(scope: selectedScope)
            return true
        } catch {
            errorMessage = "无法读取个人偏好，请重试"
            return false
        }
    }

    public func setPreferenceInjectionEnabled(_ enabled: Bool) {
        guard let activeStore = ensureStore() else {
            errorMessage = "无法打开本机档案，请重试"
            return
        }
        cancelInFlightSuggestion()
        do {
            try activeStore.setPreferenceInjectionEnabled(enabled)
            isPreferenceInjectionEnabled = enabled
            lastForgottenSourceEntryId = nil
            lastForgottenNoticeActive = false
            if !enabled {
                previousRun = nil
                latestRun = nil
                latestDiff = nil
            }
            _ = reload()
            errorMessage = nil
            statusBannerMessage = enabled
                ? "已恢复按范围注入个人偏好"
                : "已暂停偏好注入（回退开关）：后续建议请求不再携带任何个人偏好，已有偏好与原文均保留"
        } catch {
            errorMessage = "切换偏好注入开关失败，请重试"
        }
    }

    /// Fast, indexed scope filter & minimal sanitized request preview refresh.
    /// Queries ONLY `preference_scope_index` + count so 1,000-preference filtering completes
    /// well under the 150 ms AC5 budget.
    @discardableResult
    public func refreshScopedPreviewOnly(
        scope: PreferenceScope,
        prompt: String? = nil
    ) -> PreferenceScopedSuggestionRequest? {
        selectedScope = scope
        guard let activeStore = ensureStore() else {
            errorMessage = "无法打开本机档案，请重试"
            return nil
        }
        do {
            let localToday = today
            let indexedItems: [PreferenceContextItem] = isPreferenceInjectionEnabled
                ? try activeStore.fetchActivePreferences(scope: scope, on: localToday)
                : []
            let totalCount = try activeStore.countAllPreferences()
            let memoryEpoch = try activeStore.fetchPreferenceMemoryEpoch()
            let wipeEpoch = try activeStore.fetchPrivacyWipeEpoch()

            let effectivePrompt = (prompt ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let request = PreferenceContextAssembler.buildScopedRequest(
                scope: scope,
                prompt: effectivePrompt.isEmpty ? scope.defaultPrompt : effectivePrompt,
                localToday: localToday,
                memoryEpoch: memoryEpoch,
                privacyWipeEpoch: wipeEpoch,
                indexedItems: indexedItems,
                totalStoredPreferences: totalCount,
                isInjectionEnabled: isPreferenceInjectionEnabled
            )
            latestRequestPreview = request
            latestRequestPreviewDisplayJSON = Self.buildDisplayPreviewJSON(for: request)
            return request
        } catch {
            errorMessage = "无法组装范围上下文，请重试"
            return nil
        }
    }

    /// Scans recent notes for explicit preference phrasing and surfaces non-suppressed candidates as `.pending`.
    /// NEVER auto-approves; NEVER resurrects forgotten preferences.
    @discardableResult
    public func scanAllNotesForCandidates() -> Int {
        guard let activeStore = ensureStore() else {
            errorMessage = "无法打开本机档案，请重试"
            return 0
        }
        do {
            lastForgottenSourceEntryId = nil
            lastForgottenNoticeActive = false
            let entries = try activeStore.fetchEntries()
            let beforePendingIds = Set(pendingPreferences.map(\.id))
            var newlyCreated = 0
            for entry in entries {
                let found = try activeStore.scanNoteForPreferenceCandidates(entryId: entry.id)
                for pref in found where pref.status == .pending && !beforePendingIds.contains(pref.id) {
                    newlyCreated += 1
                }
            }
            _ = reload()
            errorMessage = nil
            if newlyCreated > 0 {
                statusBannerMessage = "从随手记发现了 \(newlyCreated) 条待确认偏好，未确认前不会用于任何建议"
            } else {
                statusBannerMessage = "未发现新的待确认偏好（已忘记的偏好不会自动恢复）"
            }
            return newlyCreated
        } catch {
            errorMessage = "扫描随手记候选失败，请重试"
            return 0
        }
    }

    @discardableResult
    public func scanNoteForCandidates(entryId: UUID) -> [PersonalPreference] {
        guard let activeStore = ensureStore() else {
            errorMessage = "无法打开本机档案，请重试"
            return []
        }
        do {
            lastForgottenSourceEntryId = nil
            lastForgottenNoticeActive = false
            let found = try activeStore.scanNoteForPreferenceCandidates(entryId: entryId)
            _ = reload()
            errorMessage = nil
            return found
        } catch {
            errorMessage = "扫描该条原文候选失败，请重试"
            return []
        }
    }

    @discardableResult
    public func proposeManualCandidate(
        valueText: String,
        scope: PreferenceScope,
        expiresOnDay: EventCalendarDay? = nil,
        requestId: String = UUID().uuidString
    ) -> PersonalPreference? {
        guard let activeStore = ensureStore() else {
            errorMessage = "无法打开本机档案，请重试"
            return nil
        }
        do {
            lastForgottenSourceEntryId = nil
            lastForgottenNoticeActive = false
            let result = try activeStore.proposePreferenceCandidate(
                valueText: valueText,
                suggestedScope: scope,
                sourceOrigin: .manual,
                sourceEntryId: nil,
                sourceQuote: nil,
                expiresOnDay: expiresOnDay,
                requestId: requestId
            )
            _ = reload()
            errorMessage = nil
            if case .created(let pref) = result {
                statusBannerMessage = "已添加待确认偏好，确认后才会用于「\(pref.scope.displayTitle)」建议"
                return pref
            }
            if case .existing(let pref) = result {
                statusBannerMessage = "已添加待确认偏好，确认后才会用于「\(pref.scope.displayTitle)」建议"
                return pref
            }
            return nil
        } catch {
            errorMessage = errorText(for: error, fallback: "添加待确认偏好失败，请重试")
            return nil
        }
    }

    @discardableResult
    public func approvePreference(
        id: UUID,
        scope: PreferenceScope,
        valueText: String? = nil,
        expiresOnDay: EventCalendarDay? = nil
    ) -> PersonalPreference? {
        guard let activeStore = ensureStore() else {
            errorMessage = "无法打开本机档案，请重试"
            return nil
        }
        guard let existing = preferences.first(where: { $0.id == id })
            ?? (try? activeStore.fetchPreference(id: id)) else {
            errorMessage = "未找到该偏好"
            return nil
        }
        cancelInFlightSuggestion()
        do {
            let approved = try activeStore.approvePreference(
                id: id,
                expectedRevision: existing.revision,
                scope: scope,
                valueText: valueText,
                expiresOnDay: expiresOnDay
            )
            lastForgottenSourceEntryId = nil
            lastForgottenNoticeActive = false
            _ = reload()
            errorMessage = nil
            statusBannerMessage = "已确认「\(approved.valueText)」，仅用于「\(approved.scope.displayTitle)」建议"
            return approved
        } catch {
            errorMessage = errorText(for: error, fallback: "确认偏好失败，原有状态未受影响，请重试")
            return nil
        }
    }

    @discardableResult
    public func updatePreference(
        id: UUID,
        valueText: String,
        scope: PreferenceScope,
        expiresOnDay: EventCalendarDay?
    ) -> PersonalPreference? {
        guard let activeStore = ensureStore() else {
            errorMessage = "无法打开本机档案，请重试"
            return nil
        }
        guard let existing = preferences.first(where: { $0.id == id })
            ?? (try? activeStore.fetchPreference(id: id)) else {
            errorMessage = "未找到该偏好"
            return nil
        }
        let trimmedValue = valueText.trimmingCharacters(in: .whitespacesAndNewlines)
        let isNoOp = (existing.valueText == trimmedValue
            && existing.scope == scope
            && existing.expiresOnDay == expiresOnDay)
        if isNoOp {
            do {
                let unchanged = try activeStore.updatePreference(
                    id: id,
                    expectedRevision: existing.revision,
                    valueText: valueText,
                    scope: scope,
                    expiresOnDay: expiresOnDay
                )
                lastForgottenSourceEntryId = nil
                lastForgottenNoticeActive = false
                errorMessage = nil
                statusBannerMessage = "偏好设置未变更"
                return unchanged
            } catch {
                errorMessage = errorText(for: error, fallback: "保存偏好修改失败，原有内容未受影响，请重试")
                return nil
            }
        }
        // Snapshot current run in memory so the next suggestion shows the exact edit diff,
        // while immediately clearing displayed latestRun / latestDiff so pre-edit values never linger.
        if let currentRun = latestRun {
            previousRun = currentRun
        }
        cancelInFlightSuggestion()
        do {
            let updated = try activeStore.updatePreference(
                id: id,
                expectedRevision: existing.revision,
                valueText: valueText,
                scope: scope,
                expiresOnDay: expiresOnDay
            )
            lastForgottenSourceEntryId = nil
            lastForgottenNoticeActive = false
            latestRun = nil
            latestDiff = nil
            _ = reload()
            errorMessage = nil
            statusBannerMessage = "已更新为「\(updated.valueText)」（范围：\(updated.scope.displayTitle)），旧缓存已清空"
            return updated
        } catch {
            errorMessage = errorText(for: error, fallback: "保存偏好修改失败，原有内容未受影响，请重试")
            return nil
        }
    }

    /// Atomically forgets a preference:
    /// 1) Cancels any in-flight suggestion immediately and bumps generationCounter.
    /// 2) Purges scope index, context cache, preference row & revisions, and writes SHA-256 suppression tombstones.
    /// 3) Preserves original note (`captures`/`events`) intact and independently viewable.
    @discardableResult
    public func forgetPreference(id: UUID) -> ForgottenPreferenceReceipt? {
        guard let activeStore = ensureStore() else {
            errorMessage = "无法打开本机档案，请重试"
            return nil
        }
        guard let existing = preferences.first(where: { $0.id == id })
            ?? (try? activeStore.fetchPreference(id: id)) else {
            errorMessage = "未找到该偏好"
            return nil
        }
        // Capture transient in-session comparison anchor BEFORE purging disk cache.
        if let currentRun = latestRun {
            previousRun = currentRun
        }
        cancelInFlightSuggestion()
        do {
            let receipt = try activeStore.forgetPreference(id: id, expectedRevision: existing.revision)
            lastForgottenSourceEntryId = receipt.sourceEntryId
            lastForgottenNoticeActive = true
            latestRun = nil
            latestDiff = nil
            _ = reload()
            errorMessage = nil
            statusBannerMessage = "已忘记该偏好，缓存与索引已清空，原文仍保留在时光中，可点击重新提问验证"
            return receipt
        } catch {
            errorMessage = errorText(for: error, fallback: "忘记偏好失败，原状态未受影响，请重试")
            return nil
        }
    }

    /// Assembles the minimal sanitized scoped request and executes it against the configured channel.
    /// In Production/Release (`UnavailablePreferenceSuggestionChannel`), makes ZERO network calls
    /// and stores a clean offline sanitized preview run.
    /// If forget/edit/privacy-wipe happens while a channel call is in flight, the stale response is
    /// discarded both in-memory (`generationCounter`) and in SQLite (`stalePreferenceMemoryEpoch`).
    @discardableResult
    public func runScopedSuggestion(
        scope: PreferenceScope? = nil,
        prompt: String? = nil,
        stageLabel: String? = nil,
        requestId: String = UUID().uuidString
    ) async -> PreferenceSuggestionRun? {
        let targetScope = scope ?? selectedScope
        selectedScope = targetScope

        guard let activeStore = ensureStore() else {
            errorMessage = "无法打开本机档案，请重试"
            return nil
        }

        cancelInFlightSuggestion()
        let expectedGeneration = generationCounter

        let request: PreferenceScopedSuggestionRequest
        let localTodayBefore = today
        do {
            isPreferenceInjectionEnabled = try activeStore.fetchPreferenceInjectionEnabled()
            let indexedItems: [PreferenceContextItem] = isPreferenceInjectionEnabled
                ? try activeStore.fetchActivePreferences(scope: targetScope, on: localTodayBefore)
                : []
            let totalCount = try activeStore.countAllPreferences()
            let memoryEpochBefore = try activeStore.fetchPreferenceMemoryEpoch()
            let wipeEpochBefore = try activeStore.fetchPrivacyWipeEpoch()
            let rawPrompt = (prompt ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

            request = PreferenceContextAssembler.buildScopedRequest(
                requestId: requestId,
                scope: targetScope,
                prompt: rawPrompt.isEmpty ? targetScope.defaultPrompt : rawPrompt,
                localToday: localTodayBefore,
                memoryEpoch: memoryEpochBefore,
                privacyWipeEpoch: wipeEpochBefore,
                indexedItems: indexedItems,
                totalStoredPreferences: totalCount,
                isInjectionEnabled: isPreferenceInjectionEnabled
            )
            latestRequestPreview = request
            latestRequestPreviewDisplayJSON = Self.buildDisplayPreviewJSON(for: request)
        } catch {
            errorMessage = "组装脱敏请求失败，请重试"
            return nil
        }

        let effectiveStage = stageLabel ?? defaultStageLabel(for: request)
        let payloadJSON = request.canonicalSanitizedJSON()
        errorMessage = nil

        // Default production channel makes ZERO outbound calls and shows local sanitized preview.
        if !channel.isAvailable {
            let offlineText: String
            if !isPreferenceInjectionEnabled {
                offlineText = "偏好注入已暂停（回退开关），本次未携带任何个人偏好。当前无已获准模型通道，未发起任何网络外发。"
            } else if request.appliedPreferences.isEmpty {
                offlineText = "未携带任何个人偏好。当前无已获准模型通道，以下为本地组装的脱敏请求预览（零网络外发）。"
            } else {
                let vals = request.appliedPreferences.map(\.valueText).joined(separator: "、")
                offlineText = "本次仅携带「\(targetScope.displayTitle)」偏好（\(vals)）。当前无已获准模型通道，未发起任何网络外发。"
            }
            let run = PreferenceSuggestionRun(
                requestId: request.requestId,
                stageLabel: effectiveStage,
                scope: targetScope,
                prompt: request.prompt,
                appliedPreferences: request.appliedPreferences,
                sanitizedPayloadJSON: payloadJSON,
                suggestionText: offlineText,
                channelStatus: .previewOnlyOffline,
                channelVersion: channel.channelVersion,
                memoryEpoch: request.memoryEpoch,
                createdAt: clock.now()
            )
            return persistAndPublishRun(run, request: request, localToday: today, store: activeStore)
        }

        isProcessingSuggestion = true
        outboundRequestCount += 1
        lastOutboundRequest = request

        let raceResult = await raceSuggestionChannel(request: request)

        // Strict in-flight invalidation check: discard immediately if forgotten/edited/wiped/expired mid-flight.
        guard expectedGeneration == generationCounter else {
            return nil
        }
        let localTodayAfter = today
        let memoryEpochAfter = (try? activeStore.fetchPreferenceMemoryEpoch()) ?? request.memoryEpoch
        let wipeEpochAfter = (try? activeStore.fetchPrivacyWipeEpoch()) ?? request.privacyWipeEpoch
        let stillActive = (try? activeStore.areAppliedPreferencesStillActive(
            request.appliedPreferences,
            on: localTodayAfter
        )) ?? false
        guard memoryEpochAfter == request.memoryEpoch,
              wipeEpochAfter == request.privacyWipeEpoch,
              stillActive else {
            isProcessingSuggestion = false
            statusBannerMessage = "偏好已在途过期或变更，旧响应已作废，未恢复旧偏好"
            _ = reload()
            return nil
        }

        isProcessingSuggestion = false

        switch raceResult {
        case .success(let response):
            do {
                let validated = try PreferenceContextAssembler.validateResponse(
                    response,
                    for: request,
                    currentLocalToday: localTodayAfter
                )
                let run = PreferenceSuggestionRun(
                    requestId: request.requestId,
                    stageLabel: effectiveStage,
                    scope: targetScope,
                    prompt: request.prompt,
                    appliedPreferences: request.appliedPreferences,
                    sanitizedPayloadJSON: payloadJSON,
                    suggestionText: validated.suggestionText,
                    channelStatus: .completedDebugDouble,
                    channelVersion: validated.channelVersion,
                    memoryEpoch: request.memoryEpoch,
                    createdAt: clock.now()
                )
                return persistAndPublishRun(run, request: request, localToday: localTodayAfter, store: activeStore)
            } catch PreferenceSuggestionChannelError.malformedOutput("expired_preference_in_flight") {
                statusBannerMessage = "偏好已在途过期，旧响应已作废，未恢复旧偏好"
                _ = reload()
                return nil
            } catch {
                errorMessage = "模型返回格式无效或包含未授权偏好，已忽略"
                return nil
            }

        case .failure(let channelError):
            switch channelError {
            case .unavailable:
                errorMessage = "当前没有已获准的模型通道（零网络外发）"
            case .timedOut:
                errorMessage = "建议请求超时，可重试或直接查看下方脱敏请求预览"
            case .malformedOutput:
                errorMessage = "模型返回格式无效，已忽略"
            case .cancelled:
                break
            }
            return nil
        }
    }

    /// Cancels all in-flight tasks and wipes all in-memory state after a confirmed PA-21 privacy wipe.
    public func resetAfterPrivacyWipe() {
        cancelInFlightSuggestion()
        preferences = []
        pendingPreferences = []
        approvedPreferences = []
        activeApprovedCount = 0
        expiredApprovedCount = 0
        latestRequestPreview = nil
        latestRequestPreviewDisplayJSON = ""
        latestRun = nil
        previousRun = nil
        latestDiff = nil
        errorMessage = nil
        statusBannerMessage = nil
        lastForgottenSourceEntryId = nil
        lastForgottenNoticeActive = false
        _ = reload()
    }

    // MARK: - Private Helpers

    private func cancelInFlightSuggestion() {
        generationCounter &+= 1
        activeRaceGate?.finish(with: .failure(.cancelled))
        activeRaceGate = nil
        isProcessingSuggestion = false
    }

    private func persistAndPublishRun(
        _ run: PreferenceSuggestionRun,
        request: PreferenceScopedSuggestionRequest,
        localToday: EventCalendarDay,
        store: any PreferenceMemoryStore
    ) -> PreferenceSuggestionRun? {
        do {
            let saved = try store.saveSuggestionRun(
                run,
                expectedMemoryEpoch: request.memoryEpoch,
                expectedPrivacyWipeEpoch: request.privacyWipeEpoch,
                localToday: localToday
            )
            let baseline = latestRun ?? previousRun
            if let baseline {
                previousRun = baseline
                latestDiff = PreferenceContextAssembler.diff(before: baseline, after: saved)
            } else {
                latestDiff = nil
            }
            latestRun = saved
            lastForgottenNoticeActive = false
            return saved
        } catch TimelineStoreError.stalePreferenceMemoryEpoch, TimelineStoreError.stalePrivacyWipeEpoch {
            statusBannerMessage = "偏好状态已变更或已过期，旧响应已作废"
            _ = reload()
            return nil
        } catch {
            errorMessage = "保存脱敏请求对比记录失败，请重试"
            return nil
        }
    }

    private func defaultStageLabel(for request: PreferenceScopedSuggestionRequest) -> String {
        if lastForgottenNoticeActive {
            return "忘记后重试 · \(request.scope.displayTitle)"
        }
        if request.appliedPreferences.isEmpty {
            return "无授权偏好 · \(request.scope.displayTitle)"
        }
        return "已授权 · \(request.scope.displayTitle)"
    }

    private func raceSuggestionChannel(
        request: PreferenceScopedSuggestionRequest
    ) async -> Result<PreferenceScopedSuggestionResponse, PreferenceSuggestionChannelError> {
        let gate = AsyncRaceGate<PreferenceScopedSuggestionResponse, PreferenceSuggestionChannelError>()
        activeRaceGate = gate
        defer {
            if activeRaceGate === gate {
                activeRaceGate = nil
            }
        }
        let channelRef = channel
        let timeout = timeoutDuration

        return await withTaskCancellationHandler {
            await withCheckedContinuation { cont in
                gate.attachContinuation(cont)

                let worker = Task.detached(priority: .userInitiated) {
                    do {
                        let response = try await channelRef.suggest(request)
                        gate.finish(with: .success(response))
                    } catch let err as PreferenceSuggestionChannelError {
                        gate.finish(with: .failure(err))
                    } catch is CancellationError {
                        gate.finish(with: .failure(.cancelled))
                    } catch {
                        gate.finish(with: .failure(.malformedOutput("channel_error")))
                    }
                }

                let timer = Task.detached(priority: .utility) {
                    do {
                        try await Task.sleep(for: timeout)
                        gate.finish(with: .failure(.timedOut))
                    } catch {
                        // Cancelled when worker won or outer task cancelled.
                    }
                }

                gate.setTasks([worker, timer])
            }
        } onCancel: {
            gate.finish(with: .failure(.cancelled))
        }
    }

    private func errorText(for error: Error, fallback: String) -> String {
        switch error {
        case TimelineStoreError.invalidPreference(let msg):
            return msg
        case TimelineStoreError.stalePreferenceRevision:
            return "该偏好刚刚被更新，已刷新最新状态，请重试"
        case TimelineStoreError.preferenceNotFound:
            return "该偏好已被移除或忘记"
        default:
            return fallback
        }
    }

    private func ensureStore() -> (any PreferenceMemoryStore & TimelineStore & PrivacyControlStore)? {
        if let existing = store { return existing }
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
