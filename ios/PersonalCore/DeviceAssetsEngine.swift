import Foundation

public enum DeviceAssetsEngine {
    public static let relevantCategoryKeys: Set<String> = ["device", "asset", "hardware"]

    public static func isDeviceSource(_ source: ImportedSpaceSource) -> Bool {
        source.categories.contains { relevantCategoryKeys.contains($0.categoryKey.lowercased()) }
    }

    /// Computes half-open local calendar day count `[startDay, endDay)`.
    /// Pure calendar day arithmetic — never fabricates hours, minutes, or timestamps.
    public static func companionDays(
        startDay: EventCalendarDay?,
        retiredDay: EventCalendarDay?,
        today: EventCalendarDay
    ) -> Int? {
        guard let startDay else { return nil }
        let endDay = retiredDay ?? today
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

        // Bind repairs strictly by unique `(sourceId, sourceEntryId)` identity — NEVER by title or model.
        var boundRepairsByIdentity: [DeviceSourceIdentity: [DeviceRepairRecord]] = [:]
        var detachedRepairs: [DeviceRepairRecord] = []

        for binding in bindings {
            guard let matter = mattersById[binding.matterId] else { continue }
            let record = DeviceRepairRecord(binding: binding, matter: matter)
            if let identity = binding.boundIdentity {
                boundRepairsByIdentity[identity, default: []].append(record)
            } else {
                detachedRepairs.append(record)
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

            let days = companionDays(startDay: startDay, retiredDay: retiredDay, today: today)
            let matched = (boundRepairsByIdentity[entry.identity] ?? []).sorted(by: repairOrdering)

            items.append(DeviceAssetItem(
                source: entry,
                startDay: startDay,
                retiredDay: retiredDay,
                hasManualDates: hasManualDates,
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
