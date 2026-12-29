import Foundation

public enum DeviceAssetsEngine {
    public static let relevantCategoryKeys: Set<String> = ["device"]

    public static func isDeviceSource(_ source: ImportedSpaceSource) -> Bool {
        source.categories.contains { relevantCategoryKeys.contains($0.categoryKey.lowercased()) }
    }

    /// Computes half-open local calendar day count `[startDay, endDay)`.
    /// Pure calendar day arithmetic — never fabricates hours, minutes, or timestamps.
    /// Future `retiredDay > today` is clamped to `today` so unelapsed future days are never counted.
    public static func companionDays(
        startDay: EventCalendarDay?,
        retiredDay: EventCalendarDay?,
        today: EventCalendarDay
    ) -> Int? {
        guard let startDay else { return nil }
        let endDay: EventCalendarDay
        if let retiredDay, retiredDay <= today {
            endDay = retiredDay
        } else {
            endDay = today
        }
        return max(0, startDay.days(until: endDay))
    }

    public static func buildSnapshot(
        sources: [ImportedSpaceSource],
        entries: [DeviceSourceEntryRecord],
        bindings: [DeviceRepairBinding],
        lifecycleDates: [DeviceLifecycleDates],
        matters: [Matter],
        now: Date,
        timeZone: TimeZone
    ) -> DeviceAssetsSnapshot {
        let today = EventCalendarDay(date: now, timeZone: timeZone)
        let deviceSources = sources.filter(isDeviceSource)

        var mattersById: [UUID: Matter] = [:]
        mattersById.reserveCapacity(matters.count)
        for matter in matters {
            mattersById[matter.id] = matter
        }

        var datesByIdentity: [DeviceSourceIdentity: DeviceLifecycleDates] = [:]
        datesByIdentity.reserveCapacity(lifecycleDates.count)
        for row in lifecycleDates {
            datesByIdentity[row.identity] = row
        }

        let entryIdentities = Set(entries.map(\.identity))

        // Bind repairs strictly by unique `(sourceId, sourceEntryId)` identity — NEVER by title or model.
        // Any `.bound` binding whose target device entry is absent from `entries` is defensively surfaced
        // in `detachedRepairs` with zero leaked derived title so a repair can never silently vanish.
        var boundRepairsByIdentity: [DeviceSourceIdentity: [DeviceRepairRecord]] = [:]
        var detachedRepairs: [DeviceRepairRecord] = []

        for binding in bindings {
            guard let matter = mattersById[binding.matterId] else { continue }
            if let identity = binding.boundIdentity {
                if entryIdentities.contains(identity) {
                    boundRepairsByIdentity[identity, default: []].append(
                        DeviceRepairRecord(binding: binding, matter: matter)
                    )
                } else {
                    let sanitized = DeviceRepairBinding(
                        matterId: binding.matterId,
                        sourceId: nil,
                        sourceEntryId: nil,
                        derivedDeviceTitle: nil,
                        state: .sourceRevoked,
                        revision: binding.revision,
                        createdAt: binding.createdAt,
                        updatedAt: binding.updatedAt
                    )
                    detachedRepairs.append(DeviceRepairRecord(binding: sanitized, matter: matter))
                }
            } else {
                detachedRepairs.append(DeviceRepairRecord(binding: binding, matter: matter))
            }
        }

        var items: [DeviceAssetItem] = []
        items.reserveCapacity(entries.count)

        for entry in entries {
            let manual = datesByIdentity[entry.identity]
            let startDay: EventCalendarDay?
            let retiredDay: EventCalendarDay?
            let hasManualDates: Bool
            if let manual {
                startDay = manual.startDay
                retiredDay = manual.retiredDay
                hasManualDates = true
            } else {
                startDay = entry.sourceStartDay
                if let srcStart = entry.sourceStartDay,
                   let srcRetired = entry.sourceRetiredDay,
                   srcRetired < srcStart {
                    retiredDay = nil
                } else {
                    retiredDay = entry.sourceRetiredDay
                }
                hasManualDates = false
            }

            let hasElapsedRetiredDay = retiredDay.map { $0 <= today } ?? false
            let isRetired = hasElapsedRetiredDay || entry.isSourceMarkedRetired
            let days = companionDays(startDay: startDay, retiredDay: retiredDay, today: today)
            let matched = (boundRepairsByIdentity[entry.identity] ?? []).sorted(by: repairOrdering)

            items.append(DeviceAssetItem(
                source: entry,
                startDay: startDay,
                retiredDay: retiredDay,
                hasManualDates: hasManualDates,
                isRetired: isRetired,
                companionDays: days,
                repairs: matched
            ))
        }

        detachedRepairs.sort(by: repairOrdering)

        return DeviceAssetsSnapshot(
            evaluatedDay: today,
            evaluatedAt: now,
            deviceSources: deviceSources,
            devices: items,
            detachedRepairs: detachedRepairs
        )
    }

    private static func repairOrdering(_ lhs: DeviceRepairRecord, _ rhs: DeviceRepairRecord) -> Bool {
        if lhs.isActive != rhs.isActive {
            return lhs.isActive
        }
        if lhs.matter.updatedAt != rhs.matter.updatedAt {
            return lhs.matter.updatedAt > rhs.matter.updatedAt
        }
        return lhs.matter.id.uuidString < rhs.matter.id.uuidString
    }
}
