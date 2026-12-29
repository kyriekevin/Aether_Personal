import Foundation

public enum PreferenceMemoryProtocol {
    public static let currentVersion: Int = 1
    public static let defaultTimeoutSeconds: TimeInterval = 15.0
}

public enum PreferenceScope: String, Codable, Sendable, CaseIterable, Identifiable, Hashable {
    case travel
    case dining
    case work
    case spend
    case general

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .travel:
            return "旅行"
        case .dining:
            return "餐饮"
        case .work:
            return "工作"
        case .spend:
            return "消费"
        case .general:
            return "日常"
        }
    }

    public var systemImage: String {
        switch self {
        case .travel:
            return "airplane"
        case .dining:
            return "fork.knife"
        case .work:
            return "briefcase"
        case .spend:
            return "creditcard"
        case .general:
            return "sparkles"
        }
    }

    public var defaultPrompt: String {
        switch self {
        case .travel:
            return "帮我安排下周航班选座与出行建议"
        case .dining:
            return "帮我推荐今晚聚餐餐厅与座位"
        case .work:
            return "帮我安排明天会议节奏建议"
        case .spend:
            return "帮我整理本月消费提醒建议"
        case .general:
            return "帮我安排今天日程建议"
        }
    }
}

public enum PreferenceStatus: String, Codable, Sendable, Hashable {
    case pending
    case approved

    public var displayTitle: String {
        switch self {
        case .pending:
            return "待确认"
        case .approved:
            return "生效中"
        }
    }
}

public enum PreferenceSourceOrigin: String, Codable, Sendable, Hashable {
    case noteCandidate = "note_candidate"
    case manual

    public var displayTitle: String {
        switch self {
        case .noteCandidate:
            return "来自随手记"
        case .manual:
            return "手动添加"
        }
    }
}

public enum PreferenceRevisionKind: String, Codable, Sendable, Hashable {
    case proposed
    case approved
    case edited
    case scopeChanged = "scope_changed"
    case expiryChanged = "expiry_changed"

    public var displayTitle: String {
        switch self {
        case .proposed:
            return "发现候选"
        case .approved:
            return "确认生效"
        case .edited:
            return "修改内容"
        case .scopeChanged:
            return "修改范围"
        case .expiryChanged:
            return "修改有效期"
        }
    }
}

public struct PreferenceRevision: Identifiable, Sendable, Equatable, Hashable, Codable {
    public let id: UUID
    public let preferenceId: UUID
    public let revisionNumber: Int
    public let kind: PreferenceRevisionKind
    public let previousValue: String?
    public let newValue: String?
    public let previousScope: PreferenceScope?
    public let newScope: PreferenceScope?
    public let previousExpiresOnDayISO: String?
    public let newExpiresOnDayISO: String?
    public let note: String
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        preferenceId: UUID,
        revisionNumber: Int,
        kind: PreferenceRevisionKind,
        previousValue: String? = nil,
        newValue: String? = nil,
        previousScope: PreferenceScope? = nil,
        newScope: PreferenceScope? = nil,
        previousExpiresOnDayISO: String? = nil,
        newExpiresOnDayISO: String? = nil,
        note: String,
        createdAt: Date
    ) {
        self.id = id
        self.preferenceId = preferenceId
        self.revisionNumber = revisionNumber
        self.kind = kind
        self.previousValue = previousValue
        self.newValue = newValue
        self.previousScope = previousScope
        self.newScope = newScope
        self.previousExpiresOnDayISO = previousExpiresOnDayISO
        self.newExpiresOnDayISO = newExpiresOnDayISO
        self.note = note
        self.createdAt = createdAt
    }
}

public struct PersonalPreference: Identifiable, Sendable, Equatable, Hashable {
    public let id: UUID
    public let requestId: String
    public let valueText: String
    public let normalizedFingerprint: String
    public let scope: PreferenceScope
    public let status: PreferenceStatus
    public let sourceOrigin: PreferenceSourceOrigin
    public let sourceEntryId: UUID?
    public let sourceQuote: String?
    public let expiresOnDay: EventCalendarDay?
    public let revision: Int
    public let createdAt: Date
    public let updatedAt: Date
    public let revisions: [PreferenceRevision]

    public init(
        id: UUID = UUID(),
        requestId: String,
        valueText: String,
        normalizedFingerprint: String,
        scope: PreferenceScope,
        status: PreferenceStatus,
        sourceOrigin: PreferenceSourceOrigin,
        sourceEntryId: UUID? = nil,
        sourceQuote: String? = nil,
        expiresOnDay: EventCalendarDay? = nil,
        revision: Int = 1,
        createdAt: Date,
        updatedAt: Date,
        revisions: [PreferenceRevision] = []
    ) {
        self.id = id
        self.requestId = requestId
        self.valueText = valueText
        self.normalizedFingerprint = normalizedFingerprint
        self.scope = scope
        self.status = status
        self.sourceOrigin = sourceOrigin
        self.sourceEntryId = sourceEntryId
        self.sourceQuote = sourceQuote
        self.expiresOnDay = expiresOnDay
        self.revision = revision
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.revisions = revisions
    }

    /// Pure local calendar day expiration: valid through `expiresOnDay` inclusive,
    /// expired starting the next local day (`expiresOnDay < localToday`).
    public func isExpired(on localToday: EventCalendarDay) -> Bool {
        guard let expiresOnDay else { return false }
        return expiresOnDay < localToday
    }

    public func isEligibleForContext(scope requestedScope: PreferenceScope, on localToday: EventCalendarDay) -> Bool {
        status == .approved && scope == requestedScope && !isExpired(on: localToday)
    }

    public func statusDisplayTitle(on localToday: EventCalendarDay) -> String {
        switch status {
        case .pending:
            return "待确认"
        case .approved:
            return isExpired(on: localToday) ? "已过期" : "生效中"
        }
    }

    public func expiryDisplayText(on localToday: EventCalendarDay) -> String {
        guard let expiresOnDay else {
            return "长期有效"
        }
        if isExpired(on: localToday) {
            return "已于 \(expiresOnDay.isoString) 到期"
        }
        return "有效期至 \(expiresOnDay.isoString)"
    }
}

public enum PreferenceProposalResult: Sendable, Equatable {
    case created(PersonalPreference)
    case existing(PersonalPreference)
    case suppressed
}

public struct ForgottenPreferenceReceipt: Sendable, Equatable {
    public let preferenceId: UUID
    public let sourceEntryId: UUID?
    public let purgedCacheCount: Int
    public let newMemoryEpoch: Int64
    public let forgottenAt: Date

    public init(
        preferenceId: UUID,
        sourceEntryId: UUID?,
        purgedCacheCount: Int,
        newMemoryEpoch: Int64,
        forgottenAt: Date
    ) {
        self.preferenceId = preferenceId
        self.sourceEntryId = sourceEntryId
        self.purgedCacheCount = purgedCacheCount
        self.newMemoryEpoch = newMemoryEpoch
        self.forgottenAt = forgottenAt
    }
}

/// Strictly minimal sanitized preference item attached to a scoped request.
/// Never carries raw note body, other scopes, credentials, or external Persona content.
public struct PreferenceContextItem: Identifiable, Codable, Sendable, Equatable, Hashable {
    public let preferenceId: UUID
    public let scope: PreferenceScope
    public let valueText: String
    public let expiresOnDayISO: String?
    public let revision: Int

    public var id: UUID { preferenceId }

    public init(
        preferenceId: UUID,
        scope: PreferenceScope,
        valueText: String,
        expiresOnDayISO: String?,
        revision: Int
    ) {
        self.preferenceId = preferenceId
        self.scope = scope
        self.valueText = valueText
        self.expiresOnDayISO = expiresOnDayISO
        self.revision = revision
    }
}

/// Minimal sanitized outbound request built exclusively for one requested scope.
public struct PreferenceScopedSuggestionRequest: Codable, Sendable, Equatable, Hashable {
    public let protocolVersion: Int
    public let requestId: String
    public let scope: PreferenceScope
    public let prompt: String
    public let localTodayISO: String
    public let memoryEpoch: Int64
    public let privacyWipeEpoch: Int64
    public let appliedPreferences: [PreferenceContextItem]
    public let excludedPreferenceCount: Int

    public init(
        protocolVersion: Int = PreferenceMemoryProtocol.currentVersion,
        requestId: String,
        scope: PreferenceScope,
        prompt: String,
        localTodayISO: String,
        memoryEpoch: Int64,
        privacyWipeEpoch: Int64,
        appliedPreferences: [PreferenceContextItem],
        excludedPreferenceCount: Int
    ) {
        self.protocolVersion = protocolVersion
        self.requestId = requestId
        self.scope = scope
        self.prompt = prompt
        self.localTodayISO = localTodayISO
        self.memoryEpoch = memoryEpoch
        self.privacyWipeEpoch = privacyWipeEpoch
        self.appliedPreferences = appliedPreferences
        self.excludedPreferenceCount = excludedPreferenceCount
    }

    public func canonicalSanitizedJSON() -> String {
        struct WirePayload: Codable {
            let protocolVersion: Int
            let scope: String
            let prompt: String
            let localToday: String
            let appliedPreferences: [WirePreference]
            let excludedCount: Int
        }
        struct WirePreference: Codable {
            let value: String
            let scope: String
            let expiresOn: String?
            let revision: Int
        }

        let wire = WirePayload(
            protocolVersion: protocolVersion,
            scope: scope.rawValue,
            prompt: prompt,
            localToday: localTodayISO,
            appliedPreferences: appliedPreferences.map {
                WirePreference(
                    value: $0.valueText,
                    scope: $0.scope.rawValue,
                    expiresOn: $0.expiresOnDayISO,
                    revision: $0.revision
                )
            },
            excludedCount: excludedPreferenceCount
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        guard let data = try? encoder.encode(wire),
              let text = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return text
    }
}

public struct PreferenceScopedSuggestionResponse: Sendable, Equatable {
    public let protocolVersion: Int
    public let channelVersion: String
    public let requestId: String
    public let scope: PreferenceScope
    public let memoryEpoch: Int64
    public let privacyWipeEpoch: Int64
    public let suggestionText: String
    public let referencedPreferenceIds: [UUID]

    public init(
        protocolVersion: Int = PreferenceMemoryProtocol.currentVersion,
        channelVersion: String,
        requestId: String,
        scope: PreferenceScope,
        memoryEpoch: Int64,
        privacyWipeEpoch: Int64,
        suggestionText: String,
        referencedPreferenceIds: [UUID]
    ) {
        self.protocolVersion = protocolVersion
        self.channelVersion = channelVersion
        self.requestId = requestId
        self.scope = scope
        self.memoryEpoch = memoryEpoch
        self.privacyWipeEpoch = privacyWipeEpoch
        self.suggestionText = suggestionText
        self.referencedPreferenceIds = referencedPreferenceIds
    }
}

public enum PreferenceSuggestionChannelStatus: String, Codable, Sendable, Hashable {
    case previewOnlyOffline = "preview_only_offline"
    case completedDebugDouble = "completed_debug_double"
    case staleDiscarded = "stale_discarded"
    case timedOut = "timed_out"
    case malformed

    public var displayTitle: String {
        switch self {
        case .previewOnlyOffline:
            return "本地脱敏预览（无外发）"
        case .completedDebugDouble:
            return "已生成建议（本机模拟通道）"
        case .staleDiscarded:
            return "在途旧结果已作废"
        case .timedOut:
            return "建议请求已超时"
        case .malformed:
            return "返回格式无效已忽略"
        }
    }
}

public struct PreferenceSuggestionRun: Identifiable, Sendable, Equatable, Hashable {
    public let id: UUID
    public let requestId: String
    public let stageLabel: String
    public let scope: PreferenceScope
    public let prompt: String
    public let appliedPreferences: [PreferenceContextItem]
    public let sanitizedPayloadJSON: String
    public let suggestionText: String?
    public let channelStatus: PreferenceSuggestionChannelStatus
    public let channelVersion: String
    public let memoryEpoch: Int64
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        requestId: String,
        stageLabel: String,
        scope: PreferenceScope,
        prompt: String,
        appliedPreferences: [PreferenceContextItem],
        sanitizedPayloadJSON: String,
        suggestionText: String?,
        channelStatus: PreferenceSuggestionChannelStatus,
        channelVersion: String,
        memoryEpoch: Int64,
        createdAt: Date
    ) {
        self.id = id
        self.requestId = requestId
        self.stageLabel = stageLabel
        self.scope = scope
        self.prompt = prompt
        self.appliedPreferences = appliedPreferences
        self.sanitizedPayloadJSON = sanitizedPayloadJSON
        self.suggestionText = suggestionText
        self.channelStatus = channelStatus
        self.channelVersion = channelVersion
        self.memoryEpoch = memoryEpoch
        self.createdAt = createdAt
    }
}

public struct PreferenceContextDiff: Sendable, Equatable {
    public let beforeStage: String
    public let afterStage: String
    public let beforeScope: PreferenceScope
    public let afterScope: PreferenceScope
    public let addedValues: [String]
    public let removedValues: [String]
    public let unchangedValues: [String]
    public let beforePayloadJSON: String
    public let afterPayloadJSON: String

    public init(
        beforeStage: String,
        afterStage: String,
        beforeScope: PreferenceScope,
        afterScope: PreferenceScope,
        addedValues: [String],
        removedValues: [String],
        unchangedValues: [String],
        beforePayloadJSON: String,
        afterPayloadJSON: String
    ) {
        self.beforeStage = beforeStage
        self.afterStage = afterStage
        self.beforeScope = beforeScope
        self.afterScope = afterScope
        self.addedValues = addedValues
        self.removedValues = removedValues
        self.unchangedValues = unchangedValues
        self.beforePayloadJSON = beforePayloadJSON
        self.afterPayloadJSON = afterPayloadJSON
    }

    public var summaryText: String {
        var parts: [String] = []
        if !addedValues.isEmpty {
            parts.append("新增：\(addedValues.joined(separator: "、"))")
        }
        if !removedValues.isEmpty {
            parts.append("移除：\(removedValues.joined(separator: "、"))")
        }
        if parts.isEmpty {
            if unchangedValues.isEmpty {
                return "两次请求均未携带个人偏好"
            }
            return "携带偏好无变化（\(unchangedValues.joined(separator: "、"))）"
        }
        return parts.joined(separator: "；")
    }
}

public enum PreferenceSuggestionChannelError: Error, Sendable, Equatable {
    case unavailable
    case timedOut
    case malformedOutput(String)
    case cancelled
}

/// Explicit model channel boundary for preference-scoped suggestions.
/// Production ships ONLY `UnavailablePreferenceSuggestionChannel` (zero outbound network calls)
/// until an authorized model endpoint and owner configuration are approved.
public protocol PreferenceSuggestionChannel: Sendable {
    var channelVersion: String { get }
    var isAvailable: Bool { get }
    func suggest(_ request: PreferenceScopedSuggestionRequest) async throws -> PreferenceScopedSuggestionResponse
}

public struct UnavailablePreferenceSuggestionChannel: PreferenceSuggestionChannel {
    public let channelVersion: String = "unavailable-memory-v1"
    public let isAvailable: Bool = false

    public init() {}

    public func suggest(_ request: PreferenceScopedSuggestionRequest) async throws -> PreferenceScopedSuggestionResponse {
        throw PreferenceSuggestionChannelError.unavailable
    }
}

public struct PreferenceDetectedCandidate: Sendable, Equatable, Hashable {
    public let valueText: String
    public let suggestedScope: PreferenceScope
    public let sourceQuote: String

    public init(valueText: String, suggestedScope: PreferenceScope, sourceQuote: String) {
        self.valueText = valueText
        self.suggestedScope = suggestedScope
        self.sourceQuote = sourceQuote
    }
}

public protocol PreferenceMemoryStore: Sendable {
    func proposePreferenceCandidate(
        valueText: String,
        suggestedScope: PreferenceScope,
        sourceOrigin: PreferenceSourceOrigin,
        sourceEntryId: UUID?,
        sourceQuote: String?,
        expiresOnDay: EventCalendarDay?,
        requestId: String
    ) throws -> PreferenceProposalResult

    func scanNoteForPreferenceCandidates(entryId: UUID) throws -> [PersonalPreference]

    func approvePreference(
        id: UUID,
        expectedRevision: Int,
        scope: PreferenceScope,
        valueText: String?,
        expiresOnDay: EventCalendarDay?
    ) throws -> PersonalPreference

    func updatePreference(
        id: UUID,
        expectedRevision: Int,
        valueText: String,
        scope: PreferenceScope,
        expiresOnDay: EventCalendarDay?
    ) throws -> PersonalPreference

    func forgetPreference(id: UUID, expectedRevision: Int) throws -> ForgottenPreferenceReceipt

    func fetchAllPreferences() throws -> [PersonalPreference]
    func fetchPreference(id: UUID) throws -> PersonalPreference?
    func fetchActivePreferences(scope: PreferenceScope, on localToday: EventCalendarDay) throws -> [PreferenceContextItem]
    func countAllPreferences() throws -> Int
    func fetchPreferenceMemoryEpoch() throws -> Int64
    func fetchPreferenceInjectionEnabled() throws -> Bool
    func setPreferenceInjectionEnabled(_ enabled: Bool) throws
    @discardableResult
    func pruneExpiredPreferencesAndCaches(on localToday: EventCalendarDay) throws -> Int
    func areAppliedPreferencesStillActive(_ items: [PreferenceContextItem], on localToday: EventCalendarDay) throws -> Bool

    func saveSuggestionRun(
        _ run: PreferenceSuggestionRun,
        expectedMemoryEpoch: Int64,
        expectedPrivacyWipeEpoch: Int64,
        localToday: EventCalendarDay?
    ) throws -> PreferenceSuggestionRun

    func fetchSuggestionRuns(limit: Int, on localToday: EventCalendarDay?) throws -> [PreferenceSuggestionRun]
    func fetchSuppressionCount() throws -> Int
}

public extension PreferenceMemoryStore {
    func saveSuggestionRun(
        _ run: PreferenceSuggestionRun,
        expectedMemoryEpoch: Int64,
        expectedPrivacyWipeEpoch: Int64
    ) throws -> PreferenceSuggestionRun {
        try saveSuggestionRun(
            run,
            expectedMemoryEpoch: expectedMemoryEpoch,
            expectedPrivacyWipeEpoch: expectedPrivacyWipeEpoch,
            localToday: nil
        )
    }

    func fetchSuggestionRuns(limit: Int = 20) throws -> [PreferenceSuggestionRun] {
        try fetchSuggestionRuns(limit: limit, on: nil)
    }
}
