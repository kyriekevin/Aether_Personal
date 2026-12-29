import Foundation

/// Unique identity of an imported read-only device entry.
/// Repairs and local lifecycle dates bind strictly to `(sourceId, sourceEntryId)`,
/// NEVER to device title or model name.
public struct DeviceSourceIdentity: Hashable, Sendable, Codable, CustomStringConvertible {
    public let sourceId: String
    public let sourceEntryId: String

    public init(sourceId: String, sourceEntryId: String) {
        self.sourceId = sourceId
        self.sourceEntryId = sourceEntryId
    }

    public var description: String {
        "\(sourceId)|\(sourceEntryId)"
    }
}

public enum DeviceRepairBindingState: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case bound
    case sourceRevoked = "source_revoked"
    case unbound

    public var displayTitle: String {
        switch self {
        case .bound:
            return "已关联设备"
        case .sourceRevoked:
            return "原设备来源已撤销"
        case .unbound:
            return "已解除设备关联"
        }
    }
}

/// Persisted link between an owner's local PA-08 `Matter` and an imported read-only device.
/// When the device source is revoked or explicitly unbound, `sourceId`, `sourceEntryId`, and
/// `derivedDeviceTitle` are all cleared to `nil` so no source title leaks and no same-name
/// re-imported device can ever auto-rebind.
public struct DeviceRepairBinding: Identifiable, Sendable, Equatable, Hashable {
    public var id: UUID { matterId }
    public let matterId: UUID
    public let sourceId: String?
    public let sourceEntryId: String?
    /// Derived display title cached strictly while `state == .bound`; ALWAYS cleared on revocation/unbind
    /// and NEVER exported into `PersonalArchiveExport`.
    public let derivedDeviceTitle: String?
    public let state: DeviceRepairBindingState
    public let revision: Int
    public let createdAt: Date
    public let updatedAt: Date

    public init(
        matterId: UUID,
        sourceId: String?,
        sourceEntryId: String?,
        derivedDeviceTitle: String?,
        state: DeviceRepairBindingState,
        revision: Int,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.matterId = matterId
        self.sourceId = sourceId
        self.sourceEntryId = sourceEntryId
        self.derivedDeviceTitle = derivedDeviceTitle
        self.state = state
        self.revision = revision
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var boundIdentity: DeviceSourceIdentity? {
        guard state == .bound,
              let sourceId, !sourceId.isEmpty,
              let sourceEntryId, !sourceEntryId.isEmpty else {
            return nil
        }
        return DeviceSourceIdentity(sourceId: sourceId, sourceEntryId: sourceEntryId)
    }
}

/// Owner-recorded pure local calendar start/retire dates for a specific device identity.
/// Stored strictly as `YYYY-MM-DD` local calendar days — never fabricated instants/timestamps.
public struct DeviceLifecycleDates: Identifiable, Sendable, Equatable, Hashable {
    public var id: String { identity.description }
    public let sourceId: String
    public let sourceEntryId: String
    public let startDay: EventCalendarDay?
    public let retiredDay: EventCalendarDay?
    public let updatedAt: Date

    public init(
        sourceId: String,
        sourceEntryId: String,
        startDay: EventCalendarDay?,
        retiredDay: EventCalendarDay?,
        updatedAt: Date
    ) {
        self.sourceId = sourceId
        self.sourceEntryId = sourceEntryId
        self.startDay = startDay
        self.retiredDay = retiredDay
        self.updatedAt = updatedAt
    }

    public var identity: DeviceSourceIdentity {
        DeviceSourceIdentity(sourceId: sourceId, sourceEntryId: sourceEntryId)
    }
}

/// Read-only imported device record from a Persona Space package (`device` category).
public struct DeviceSourceEntryRecord: Identifiable, Sendable, Equatable {
    public var id: String { identity.description }
    public let spaceName: String
    public let entry: StoredSpaceEntry

    public init(spaceName: String, entry: StoredSpaceEntry) {
        self.spaceName = spaceName
        self.entry = entry
    }

    public var sourceId: String { entry.sourceId }
    public var sourceEntryId: String { entry.id }
    public var identity: DeviceSourceIdentity {
        DeviceSourceIdentity(sourceId: entry.sourceId, sourceEntryId: entry.id)
    }
    public var title: String { entry.title }
    /// Read-only source lifecycle status (e.g. "在用", "闲置", "退役"). Never mutated by Personal.
    public var sourceStatus: String { entry.status }
    public var isSourceMarkedRetired: Bool {
        sourceStatus.trimmingCharacters(in: .whitespacesAndNewlines) == "退役"
    }
    public var observedAt: String { entry.provenance.observedAt }

    public var modelText: String? {
        Self.stringValue(for: ["model", "device_model", "spec"], in: entry.values)
    }

    public var distinguishingDetail: String? {
        Self.stringValue(for: ["serial", "serial_no", "asset_tag", "tag", "location", "color", "note"], in: entry.values)
    }

    /// Pure local start/acquired calendar day from the imported device record, if present in ISO `YYYY-MM-DD`.
    public var sourceStartDay: EventCalendarDay? {
        Self.dayValue(for: ["start_date", "acquired_date", "purchased_on", "purchase_date"], in: entry.values)
    }

    /// Pure local retired calendar day from the imported device record, if present in ISO `YYYY-MM-DD`.
    public var sourceRetiredDay: EventCalendarDay? {
        Self.dayValue(for: ["retired_date", "retired_on", "decommissioned_on", "end_date"], in: entry.values)
    }

    private static func stringValue(for keys: [String], in values: [String: PackageValue]) -> String? {
        for key in keys {
            if case .string(let raw) = values[key] {
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    return trimmed
                }
            }
        }
        return nil
    }

    private static func dayValue(for keys: [String], in values: [String: PackageValue]) -> EventCalendarDay? {
        for key in keys {
            if case .string(let raw) = values[key],
               let day = EventCalendarDay(strictISOString: raw) {
                return day
            }
        }
        return nil
    }
}

public struct DeviceRepairRecord: Identifiable, Sendable, Equatable {
    public var id: UUID { matter.id }
    public let binding: DeviceRepairBinding
    public let matter: Matter

    public init(binding: DeviceRepairBinding, matter: Matter) {
        self.binding = binding
        self.matter = matter
    }

    public var isActive: Bool {
        matter.state.isActive
    }

    public func isActionable(at referenceDate: Date) -> Bool {
        matter.isActionable(at: referenceDate)
    }
}

public struct DeviceAssetItem: Identifiable, Sendable, Equatable {
    public var id: String { source.identity.description }
    public let source: DeviceSourceEntryRecord
    public let startDay: EventCalendarDay?
    public let retiredDay: EventCalendarDay?
    public let hasManualDates: Bool
    /// True when the device has an elapsed `retiredDay <= evaluatedDay` OR its read-only source status is `"退役"`.
    public let isRetired: Bool
    /// Half-open local calendar day count `[startDay, effectiveEndDay)`.
    public let companionDays: Int?
    public let repairs: [DeviceRepairRecord]

    public init(
        source: DeviceSourceEntryRecord,
        startDay: EventCalendarDay?,
        retiredDay: EventCalendarDay?,
        hasManualDates: Bool,
        isRetired: Bool? = nil,
        companionDays: Int?,
        repairs: [DeviceRepairRecord]
    ) {
        self.source = source
        self.startDay = startDay
        self.retiredDay = retiredDay
        self.hasManualDates = hasManualDates
        self.isRetired = isRetired ?? (retiredDay != nil || source.isSourceMarkedRetired)
        self.companionDays = companionDays
        self.repairs = repairs
    }

    public var identity: DeviceSourceIdentity { source.identity }
    public var title: String { source.title }
    public var sourceStatus: String { source.sourceStatus }

    public var activeRepairs: [DeviceRepairRecord] {
        repairs.filter(\.isActive)
    }

    public var closedRepairs: [DeviceRepairRecord] {
        repairs.filter { !$0.isActive }
    }

    public var activeRepairCount: Int {
        activeRepairs.count
    }

    public var hasActiveRepair: Bool {
        !activeRepairs.isEmpty
    }

    public var companionSummaryText: String {
        guard let startDay else {
            if isRetired {
                return retiredDay == nil && source.isSourceMarkedRetired
                    ? "来源已退役 · 未填写启用日期"
                    : "已停用 · 未填写启用日期"
            }
            return "未填写启用日期"
        }
        let days = companionDays ?? 0
        if isRetired {
            if let retiredDay {
                return "已停用（\(retiredDay.isoString)）· 历史陪伴 \(days) 天"
            }
            return "来源已退役 · 历史陪伴 \(days) 天"
        }
        return "陪伴 \(days) 天 · 启用 \(startDay.isoString)"
    }
}

public enum DeviceListFilter: String, CaseIterable, Sendable, Identifiable {
    case all
    case active
    case repairing
    case retired

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all:
            return "全部"
        case .active:
            return "在用"
        case .repairing:
            return "跟进维修"
        case .retired:
            return "已停用"
        }
    }
}

public struct DeviceAssetsSnapshot: Sendable, Equatable {
    public let evaluatedDay: EventCalendarDay
    public let evaluatedAt: Date
    public let deviceSources: [ImportedSpaceSource]
    public let devices: [DeviceAssetItem]
    public let detachedRepairs: [DeviceRepairRecord]

    public init(
        evaluatedDay: EventCalendarDay,
        evaluatedAt: Date,
        deviceSources: [ImportedSpaceSource],
        devices: [DeviceAssetItem],
        detachedRepairs: [DeviceRepairRecord]
    ) {
        self.evaluatedDay = evaluatedDay
        self.evaluatedAt = evaluatedAt
        self.deviceSources = deviceSources
        self.devices = devices
        self.detachedRepairs = detachedRepairs
    }

    public static func empty(at now: Date, timeZone: TimeZone) -> DeviceAssetsSnapshot {
        DeviceAssetsSnapshot(
            evaluatedDay: EventCalendarDay(date: now, timeZone: timeZone),
            evaluatedAt: now,
            deviceSources: [],
            devices: [],
            detachedRepairs: []
        )
    }

    public var hasDeviceSpaceImported: Bool {
        !deviceSources.isEmpty
    }

    public var activeDevices: [DeviceAssetItem] {
        devices.filter { !$0.isRetired }
    }

    public var retiredDevices: [DeviceAssetItem] {
        devices.filter(\.isRetired)
    }

    public var activeDeviceCount: Int {
        activeDevices.count
    }

    public var retiredDeviceCount: Int {
        retiredDevices.count
    }

    public var activeRepairCount: Int {
        devices.reduce(0) { $0 + $1.activeRepairCount }
            + detachedRepairs.filter(\.isActive).count
    }

    public func device(identity: DeviceSourceIdentity) -> DeviceAssetItem? {
        devices.first { $0.identity == identity }
    }

    public func filteredDevices(filter: DeviceListFilter, query: String) -> [DeviceAssetItem] {
        let base: [DeviceAssetItem]
        switch filter {
        case .all:
            base = devices
        case .active:
            base = activeDevices
        case .repairing:
            base = devices.filter(\.hasActiveRepair)
        case .retired:
            base = retiredDevices
        }

        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return base }
        return base.filter { item in
            if item.title.lowercased().contains(trimmed) { return true }
            if item.source.sourceEntryId.lowercased().contains(trimmed) { return true }
            if let model = item.source.modelText?.lowercased(), model.contains(trimmed) { return true }
            if let detail = item.source.distinguishingDetail?.lowercased(), detail.contains(trimmed) { return true }
            if item.repairs.contains(where: { $0.matter.title.lowercased().contains(trimmed) }) { return true }
            return false
        }
    }
}

public struct DeviceRepairFollowUpReceipt: Sendable, Equatable {
    public let binding: DeviceRepairBinding
    public let matter: Matter
    public let entry: TimelineEntry
    public let localResult: LocalResult

    public init(
        binding: DeviceRepairBinding,
        matter: Matter,
        entry: TimelineEntry,
        localResult: LocalResult
    ) {
        self.binding = binding
        self.matter = matter
        self.entry = entry
        self.localResult = localResult
    }
}

public protocol DeviceAssetsStore: Sendable {
    func fetchDeviceSources() throws -> [ImportedSpaceSource]
    func fetchDeviceSourceEntries() throws -> [DeviceSourceEntryRecord]
    func fetchDeviceRepairBindings() throws -> [DeviceRepairBinding]
    func fetchDeviceLifecycleDates() throws -> [DeviceLifecycleDates]
    func startDeviceRepair(
        sourceId: String,
        sourceEntryId: String,
        repairNote: String,
        nextStep: String?,
        triggerAt: Date?,
        waitingOn: String?,
        requestId: String
    ) throws -> DeviceRepairFollowUpReceipt
    func unbindDeviceRepair(matterId: UUID) throws -> DeviceRepairBinding
    func setDeviceLifecycleDates(
        sourceId: String,
        sourceEntryId: String,
        startDay: EventCalendarDay?,
        retiredDay: EventCalendarDay?
    ) throws -> DeviceLifecycleDates
    func fetchMatters() throws -> [Matter]
    func fetchMatterHistory(matterId: UUID) throws -> [MatterHistoryEvent]
}
