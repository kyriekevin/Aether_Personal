import Foundation

// MARK: - Experiment Groups & Exclusion Reasons

public enum ExperimentGroupKind: String, Sendable, Equatable, Hashable, CaseIterable, Identifiable {
    case lateCoffee = "late_coffee"
    case explicitNoCoffee = "explicit_no_coffee"

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .lateCoffee:
            return "晚咖啡组（≥ 14:00）"
        case .explicitNoCoffee:
            return "明确无摄入组"
        }
    }

    public var shortTitle: String {
        switch self {
        case .lateCoffee:
            return "晚咖啡组"
        case .explicitNoCoffee:
            return "明确无摄入组"
        }
    }

    public var systemImage: String {
        switch self {
        case .lateCoffee:
            return "cup.and.saucer.fill"
        case .explicitNoCoffee:
            return "leaf.circle.fill"
        }
    }
}

public enum ExperimentExclusionReason: String, Sendable, Equatable, Hashable, CaseIterable, Identifiable {
    case cancelled
    case estimated
    case missingTime = "missing_time"
    case unknownTimeZone = "unknown_timezone"
    case missingNextDaySleep = "missing_next_day_sleep"
    case ambiguousDuplicateSource = "ambiguous_duplicate_source"
    case earlyCoffeeOnly = "early_coffee_only"

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .cancelled:
            return "取消"
        case .estimated:
            return "估算"
        case .missingTime:
            return "缺少具体时间"
        case .unknownTimeZone:
            return "未知时区"
        case .missingNextDaySleep:
            return "缺少次日睡眠"
        case .ambiguousDuplicateSource:
            return "无法判重"
        case .earlyCoffeeOnly:
            return "仅 14:00 前摄入"
        }
    }

    public var systemImage: String {
        switch self {
        case .cancelled:
            return "xmark.circle.fill"
        case .estimated:
            return "questionmark.circle.fill"
        case .missingTime:
            return "clock.badge.questionmark"
        case .unknownTimeZone:
            return "globe.badge.chevron.backward"
        case .missingNextDaySleep:
            return "bed.double.circle"
        case .ambiguousDuplicateSource:
            return "doc.on.doc.fill"
        case .earlyCoffeeOnly:
            return "sunrise.fill"
        }
    }
}

// MARK: - Persisted Local Models

/// Explicit local user declaration that a given calendar day had zero coffee / caffeine intake.
/// Days without this declaration (and without an authorized imported no-coffee record) stay unknown
/// and are NEVER treated as the control group.
public struct ExperimentCaffeineFreeDay: Identifiable, Sendable, Equatable, Hashable {
    public var id: String { day.isoString }
    public let day: EventCalendarDay
    public let note: String
    public let createdAt: Date
    public let updatedAt: Date

    public init(
        day: EventCalendarDay,
        note: String = "",
        createdAt: Date,
        updatedAt: Date
    ) {
        self.day = day
        self.note = note
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public enum ExperimentLocalCoffeeKind: String, Sendable, Equatable, Hashable {
    case localResult = "local_result"
    case quickCoffee = "quick_coffee"
}

public enum ExperimentEvidenceLinkState: String, Sendable, Equatable, Hashable {
    case linked
    case detached
}

/// Explicit 1-to-1 metadata link between one local coffee record (PA-05 local result or PA-06 quick coffee)
/// and one authorized imported diet record representing the same cup so it is never double-counted.
public struct ExperimentCoffeeEvidenceLink: Identifiable, Sendable, Equatable, Hashable {
    public let id: UUID
    public let localKind: ExperimentLocalCoffeeKind
    public let localId: UUID
    public let sourceId: String?
    public let sourceEntryId: String?
    public let state: ExperimentEvidenceLinkState
    public let revision: Int
    public let updatedAt: Date

    public init(
        id: UUID,
        localKind: ExperimentLocalCoffeeKind,
        localId: UUID,
        sourceId: String?,
        sourceEntryId: String?,
        state: ExperimentEvidenceLinkState,
        revision: Int,
        updatedAt: Date
    ) {
        self.id = id
        self.localKind = localKind
        self.localId = localId
        self.sourceId = sourceId
        self.sourceEntryId = sourceEntryId
        self.state = state
        self.revision = revision
        self.updatedAt = updatedAt
    }
}

/// Read-only projection of an imported Space entry relevant to health / diet / sleep comparisons.
public struct ExperimentSourceEntryRecord: Sendable, Equatable {
    public let spaceName: String
    public let declaredCategoryFields: Set<String>
    public let entry: StoredSpaceEntry

    public init(
        spaceName: String,
        declaredCategoryFields: Set<String> = [],
        entry: StoredSpaceEntry
    ) {
        self.spaceName = spaceName
        self.declaredCategoryFields = declaredCategoryFields
        self.entry = entry
    }
}

// MARK: - Comparison Output & Provenance Models

public enum ExperimentCoffeeSourceOrigin: Sendable, Equatable, Identifiable {
    case localNoteResult(entryId: UUID, localResultId: UUID, entrySummary: String, rawText: String)
    case localQuickCoffee(logId: UUID, requestId: String)
    case importedDietEntry(spaceName: String, entry: StoredSpaceEntry)

    public var id: String {
        switch self {
        case .localNoteResult(_, let localResultId, _, _):
            return "local-result|\(localResultId.uuidString)"
        case .localQuickCoffee(let logId, _):
            return "quick-coffee|\(logId.uuidString)"
        case .importedDietEntry(_, let entry):
            return "imported|\(entry.sourceId)|\(entry.id)"
        }
    }

    public var kindBadge: String {
        switch self {
        case .localNoteResult:
            return "本机记录"
        case .localQuickCoffee:
            return "本机一键咖啡"
        case .importedDietEntry(let spaceName, _):
            return "已授权空间·\(spaceName)"
        }
    }
}

public struct ExperimentCoffeeEvent: Identifiable, Sendable, Equatable {
    public let id: String
    public let day: EventCalendarDay
    public let localHour: Int
    public let localMinute: Int
    public let timeZoneId: String
    public let title: String
    public let cups: Int?
    public let caffeineMg: Int?
    public let origins: [ExperimentCoffeeSourceOrigin]
    public let isDeduplicatedAcrossSources: Bool
    public let evidenceLinkNote: String?

    public init(
        id: String,
        day: EventCalendarDay,
        localHour: Int,
        localMinute: Int,
        timeZoneId: String,
        title: String,
        cups: Int?,
        caffeineMg: Int?,
        origins: [ExperimentCoffeeSourceOrigin],
        isDeduplicatedAcrossSources: Bool = false,
        evidenceLinkNote: String? = nil
    ) {
        self.id = id
        self.day = day
        self.localHour = localHour
        self.localMinute = localMinute
        self.timeZoneId = timeZoneId
        self.title = title
        self.cups = cups
        self.caffeineMg = caffeineMg
        self.origins = origins
        self.isDeduplicatedAcrossSources = isDeduplicatedAcrossSources
        self.evidenceLinkNote = evidenceLinkNote
    }

    /// Local 14:00 inclusive boundary: 14:00 and later counts as late coffee; 13:59 does not.
    public var isLateCoffee: Bool {
        localHour >= 14
    }

    public var localTimeText: String {
        String(format: "%02d:%02d", localHour, localMinute)
    }

    /// Strictly separates cups (`杯`) and milligrams (`mg`) — never converts or conflates them.
    public var formattedMeasurementText: String {
        switch (cups, caffeineMg) {
        case (.some(let c), .some(let mg)):
            return "\(c) 杯 · \(mg) mg"
        case (.some(let c), .none):
            return "\(c) 杯（未记录 mg）"
        case (.none, .some(let mg)):
            return "\(mg) mg（未记录杯数）"
        case (.none, .none):
            return "已记录咖啡（杯数与 mg 未填）"
        }
    }
}

public enum ExperimentNoCoffeeOrigin: Sendable, Equatable, Identifiable {
    case localDeclaration(ExperimentCaffeineFreeDay)
    case importedDietEntry(spaceName: String, entry: StoredSpaceEntry)

    public var id: String {
        switch self {
        case .localDeclaration(let record):
            return "local-free|\(record.day.isoString)"
        case .importedDietEntry(_, let entry):
            return "imported-free|\(entry.sourceId)|\(entry.id)"
        }
    }

    public var displayTitle: String {
        switch self {
        case .localDeclaration(let record):
            return record.note.isEmpty ? "本机明确无咖啡日" : "本机明确无咖啡日（\(record.note)）"
        case .importedDietEntry(let spaceName, let entry):
            return "\(spaceName) · \(entry.title)"
        }
    }
}

public struct ExperimentSleepRecord: Identifiable, Sendable, Equatable, Hashable {
    public let id: String
    public let wakeDay: EventCalendarDay
    public let durationHours: Double
    public let rawDurationMinutes: Int?
    public let bedtimeText: String?
    public let timeZoneId: String
    public let title: String
    public let status: String
    public let phase: String
    public let spaceName: String
    public let provenance: SpaceProvenance

    public init(
        id: String,
        wakeDay: EventCalendarDay,
        durationHours: Double,
        rawDurationMinutes: Int? = nil,
        bedtimeText: String? = nil,
        timeZoneId: String,
        title: String,
        status: String,
        phase: String,
        spaceName: String,
        provenance: SpaceProvenance
    ) {
        self.id = id
        self.wakeDay = wakeDay
        self.durationHours = durationHours
        self.rawDurationMinutes = rawDurationMinutes
        self.bedtimeText = bedtimeText
        self.timeZoneId = timeZoneId
        self.title = title
        self.status = status
        self.phase = phase
        self.spaceName = spaceName
        self.provenance = provenance
    }

    public var formattedHoursText: String {
        ExperimentFormatting.formatHours(durationHours)
    }

    public var formattedAuditDurationText: String {
        if let rawDurationMinutes {
            return "\(formattedHoursText)（原值 \(rawDurationMinutes) 分钟）"
        }
        return formattedHoursText
    }
}

public struct ExperimentPairedDay: Identifiable, Sendable, Equatable {
    public var id: String { day.isoString }
    public let day: EventCalendarDay
    public let wakeDay: EventCalendarDay
    public let group: ExperimentGroupKind
    public let coffeeEvents: [ExperimentCoffeeEvent]
    public let noCoffeeOrigins: [ExperimentNoCoffeeOrigin]
    public let sleepRecord: ExperimentSleepRecord

    public init(
        day: EventCalendarDay,
        wakeDay: EventCalendarDay,
        group: ExperimentGroupKind,
        coffeeEvents: [ExperimentCoffeeEvent],
        noCoffeeOrigins: [ExperimentNoCoffeeOrigin],
        sleepRecord: ExperimentSleepRecord
    ) {
        self.day = day
        self.wakeDay = wakeDay
        self.group = group
        self.coffeeEvents = coffeeEvents
        self.noCoffeeOrigins = noCoffeeOrigins
        self.sleepRecord = sleepRecord
    }

    public var linkedLocalEntryId: UUID? {
        for event in coffeeEvents {
            for origin in event.origins {
                if case .localNoteResult(let entryId, _, _, _) = origin {
                    return entryId
                }
            }
        }
        return nil
    }

    public var coffeeSummaryLine: String {
        switch group {
        case .lateCoffee:
            let parts = coffeeEvents.map { "\($0.localTimeText) \($0.title)（\($0.formattedMeasurementText)）" }
            return parts.joined(separator: "；")
        case .explicitNoCoffee:
            return noCoffeeOrigins.map(\.displayTitle).joined(separator: "；")
        }
    }
}

public struct ExperimentExcludedDay: Identifiable, Sendable, Equatable, Hashable {
    public let id: String
    public let day: EventCalendarDay?
    public let reason: ExperimentExclusionReason
    public let detail: String
    public let sourceSummaries: [String]

    public init(
        id: String,
        day: EventCalendarDay?,
        reason: ExperimentExclusionReason,
        detail: String,
        sourceSummaries: [String] = []
    ) {
        self.id = id
        self.day = day
        self.reason = reason
        self.detail = detail
        self.sourceSummaries = sourceSummaries
    }

    public var dayLabel: String {
        day?.isoString ?? "无日期"
    }
}

public struct ExperimentGroupSummary: Sendable, Equatable {
    public let group: ExperimentGroupKind
    public let pairedDays: [ExperimentPairedDay]
    public let meanSleepHours: Double?
    public let minSleepHours: Double?
    public let maxSleepHours: Double?

    public init(
        group: ExperimentGroupKind,
        pairedDays: [ExperimentPairedDay],
        meanSleepHours: Double?,
        minSleepHours: Double?,
        maxSleepHours: Double?
    ) {
        self.group = group
        self.pairedDays = pairedDays
        self.meanSleepHours = meanSleepHours
        self.minSleepHours = minSleepHours
        self.maxSleepHours = maxSleepHours
    }

    public var dayCount: Int { pairedDays.count }

    public var hasMinimumSample: Bool {
        dayCount >= ExperimentComparisonEngine.minimumDaysPerGroup
    }

    public var formattedMeanText: String {
        if let meanSleepHours {
            return ExperimentFormatting.formatHours(meanSleepHours)
        }
        return "样本不足（\(dayCount)/\(ExperimentComparisonEngine.minimumDaysPerGroup) 天）"
    }
}

public enum ExperimentHealthAuthorizationState: Sendable, Equatable {
    case authorized(sources: [ImportedSpaceSource])
    case notAuthorized

    public var isAuthorized: Bool {
        if case .authorized(let sources) = self {
            return !sources.isEmpty
        }
        return false
    }

    public var authorizedSources: [ImportedSpaceSource] {
        if case .authorized(let sources) = self {
            return sources
        }
        return []
    }
}

public struct ExperimentComparisonSnapshot: Sendable, Equatable {
    public let healthAuthorization: ExperimentHealthAuthorizationState
    public let lateCoffeeGroup: ExperimentGroupSummary
    public let explicitNoCoffeeGroup: ExperimentGroupSummary
    public let sleepDifferenceHours: Double?
    public let excludedDays: [ExperimentExcludedDay]
    public let unknownDietDayCount: Int
    public let caffeineFreeDays: [ExperimentCaffeineFreeDay]
    public let evidenceLinks: [ExperimentCoffeeEvidenceLink]

    public init(
        healthAuthorization: ExperimentHealthAuthorizationState,
        lateCoffeeGroup: ExperimentGroupSummary,
        explicitNoCoffeeGroup: ExperimentGroupSummary,
        sleepDifferenceHours: Double?,
        excludedDays: [ExperimentExcludedDay],
        unknownDietDayCount: Int,
        caffeineFreeDays: [ExperimentCaffeineFreeDay],
        evidenceLinks: [ExperimentCoffeeEvidenceLink]
    ) {
        self.healthAuthorization = healthAuthorization
        self.lateCoffeeGroup = lateCoffeeGroup
        self.explicitNoCoffeeGroup = explicitNoCoffeeGroup
        self.sleepDifferenceHours = sleepDifferenceHours
        self.excludedDays = excludedDays
        self.unknownDietDayCount = unknownDietDayCount
        self.caffeineFreeDays = caffeineFreeDays
        self.evidenceLinks = evidenceLinks
    }

    public var isHealthAuthorized: Bool {
        healthAuthorization.isAuthorized
    }

    public var allPairedDays: [ExperimentPairedDay] {
        (lateCoffeeGroup.pairedDays + explicitNoCoffeeGroup.pairedDays)
            .sorted { $0.day > $1.day }
    }

    public var hasSufficientSample: Bool {
        isHealthAuthorized
            && lateCoffeeGroup.hasMinimumSample
            && explicitNoCoffeeGroup.hasMinimumSample
    }

    public var formattedDifferenceText: String? {
        guard hasSufficientSample, let diff = sleepDifferenceHours else { return nil }
        return ExperimentFormatting.formatSignedHours(diff)
    }

    public var sampleStatusMessage: String {
        guard isHealthAuthorized else {
            return "尚未授权健康只读来源，或已撤销健康授权；当前不展示对比图与摘要。"
        }
        guard hasSufficientSample else {
            return "每组至少需要 3 天有效配对数据才展示差异，当前样本不足，不下结论"
        }
        return "仅为历史记录对比，不代表因果结论或医疗诊断"
    }

    public static func unauthorized(
        caffeineFreeDays: [ExperimentCaffeineFreeDay] = [],
        evidenceLinks: [ExperimentCoffeeEvidenceLink] = []
    ) -> ExperimentComparisonSnapshot {
        ExperimentComparisonSnapshot(
            healthAuthorization: .notAuthorized,
            lateCoffeeGroup: ExperimentGroupSummary(
                group: .lateCoffee,
                pairedDays: [],
                meanSleepHours: nil,
                minSleepHours: nil,
                maxSleepHours: nil
            ),
            explicitNoCoffeeGroup: ExperimentGroupSummary(
                group: .explicitNoCoffee,
                pairedDays: [],
                meanSleepHours: nil,
                minSleepHours: nil,
                maxSleepHours: nil
            ),
            sleepDifferenceHours: nil,
            excludedDays: [],
            unknownDietDayCount: 0,
            caffeineFreeDays: caffeineFreeDays,
            evidenceLinks: evidenceLinks
        )
    }
}

public enum ExperimentFormatting {
    public static func formatHours(_ hours: Double) -> String {
        let rounded = (hours * 10.0).rounded() / 10.0
        let normalized = abs(rounded) < 0.0001 ? 0.0 : rounded
        return String(format: "%.1f 小时", normalized)
    }

    public static func formatSignedHours(_ hours: Double) -> String {
        let rounded = (hours * 10.0).rounded() / 10.0
        if abs(rounded) < 0.0001 {
            return "0.0 小时"
        }
        if rounded > 0 {
            return String(format: "+%.1f 小时", rounded)
        }
        return String(format: "%.1f 小时", rounded)
    }
}

// MARK: - Store Protocol

public protocol ExperimentStore: TimelineStore, SpaceStore, QuickCoffeeStore {
    func fetchExperimentHealthSources() throws -> [ImportedSpaceSource]
    func fetchExperimentSourceEntries() throws -> [ExperimentSourceEntryRecord]
    func fetchExperimentCaffeineFreeDays() throws -> [ExperimentCaffeineFreeDay]
    func setExperimentCaffeineFreeDay(_ day: EventCalendarDay, note: String) throws -> ExperimentCaffeineFreeDay
    func removeExperimentCaffeineFreeDay(_ day: EventCalendarDay) throws
    func fetchExperimentCoffeeEvidenceLinks() throws -> [ExperimentCoffeeEvidenceLink]
    func linkExperimentCoffeeEvidence(
        localKind: ExperimentLocalCoffeeKind,
        localId: UUID,
        sourceId: String,
        sourceEntryId: String
    ) throws -> ExperimentCoffeeEvidenceLink
    func detachExperimentCoffeeEvidence(id: UUID) throws -> ExperimentCoffeeEvidenceLink
}
