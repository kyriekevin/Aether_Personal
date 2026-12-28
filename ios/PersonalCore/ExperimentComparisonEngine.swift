import Foundation

/// Pure comparison engine for PA-17: 晚咖啡（当地 ≥ 14:00）与明确无摄入组 -> 次日（醒来日 d+1）睡眠对比。
///
/// Key invariants:
/// - Health authorization required: zero authorized health sources -> zero chart, means, diff, or summary.
/// - Local 14:00 inclusive boundary (`14:00` is late coffee; `13:59` is early coffee).
/// - Missing next-day sleep is NEVER treated as 0 hours; excluded explicitly.
/// - Days with no coffee record are unknown, NEVER treated as explicit no-coffee control group.
/// - Local coffee (PA-05 confirmed local results + PA-06 confirmed quick coffee) and authorized
///   imported diet records (including `doing` confirmation + `done` writeback) deduplicate via
///   explicit evidence references/links; un-deduplicatable conflicts are excluded.
/// - Status filtering: `doing` and `done` eligible; `cancelled` (`取消`) and `estimated` (`估算`) excluded.
/// - Units (`杯`, `mg`, `小时`) are strictly preserved and never converted/mixed.
/// - Sample size guard: `>= 3` valid paired days in EACH group before showing mean difference.
public enum ExperimentComparisonEngine {
    public static let minimumDaysPerGroup = 3
    public static let lateCoffeeHourBoundary = 14

    public static let sleepCategoryKeys: Set<String> = [
        "sleep", "sleep_log", "body_metric", "health_sleep"
    ]
    public static let dietCategoryKeys: Set<String> = [
        "meal_drink", "diet", "caffeine", "coffee", "drink"
    ]
    public static let relevantCategoryKeys: Set<String> = sleepCategoryKeys.union(dietCategoryKeys)

    private static let coffeeKeywords: [String] = [
        "咖啡", "美式", "拿铁", "浓缩", "冷萃", "澳白", "摩卡", "卡布奇诺", "手冲",
        "espresso", "latte", "americano", "coffee", "caffeine", "cappuccino", "mocha", "cold brew", "flat white"
    ]
    private static let noCoffeeKeywords: [String] = [
        "无咖啡", "无咖啡因", "不喝咖啡", "coffee-free", "coffee_free", "caffeine-free", "caffeine_free", "no_coffee", "no coffee"
    ]

    public static func isSleepCategoryKey(_ key: String) -> Bool {
        sleepCategoryKeys.contains(key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    public static func isDietCategoryKey(_ key: String) -> Bool {
        dietCategoryKeys.contains(key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    public static func isHealthSource(_ source: ImportedSpaceSource) -> Bool {
        source.categories.contains { isSleepCategoryKey($0.categoryKey) }
    }

    // MARK: - Internal Pipeline Types

    private struct SourceEntryKey: Hashable {
        let sourceId: String
        let entryId: String
    }

    private struct DayExclusionNote {
        let reason: ExperimentExclusionReason
        let detail: String
        let summary: String
    }

    private struct SleepIndex {
        var validByWakeDay: [EventCalendarDay: ExperimentSleepRecord] = [:]
        var invalidByWakeDay: [EventCalendarDay: DayExclusionNote] = [:]
    }

    private struct LocalCoffeeCandidate {
        let localKind: ExperimentLocalCoffeeKind
        let localId: UUID
        let requestId: String
        let day: EventCalendarDay
        let localHour: Int
        let localMinute: Int
        let timeZoneId: String
        let title: String
        let cups: Int
        let caffeineMg: Int?
        let origin: ExperimentCoffeeSourceOrigin

        var localTimeText: String {
            String(format: "%02d:%02d", localHour, localMinute)
        }
    }

    private struct LocalCoffeeCollection {
        var byDay: [EventCalendarDay: [LocalCoffeeCandidate]] = [:]
        var dayExclusions: [EventCalendarDay: [DayExclusionNote]] = [:]
        var undatedExclusions: [ExperimentExcludedDay] = []
    }

    private struct ImportedCoffeeCandidate {
        let record: ExperimentSourceEntryRecord
        let day: EventCalendarDay
        let localHour: Int
        let localMinute: Int
        let timeZoneId: String
        let cups: Int?
        let caffeineMg: Int?
        let explicitEvidenceRefs: Set<String>

        var localTimeText: String {
            String(format: "%02d:%02d", localHour, localMinute)
        }
    }

    private struct ImportedDietCollection {
        var coffeeByDay: [EventCalendarDay: [ImportedCoffeeCandidate]] = [:]
        var noCoffeeOriginsByDay: [EventCalendarDay: [ExperimentNoCoffeeOrigin]] = [:]
        var dayExclusions: [EventCalendarDay: [DayExclusionNote]] = [:]
        var undatedExclusions: [ExperimentExcludedDay] = []
    }

    private enum DayCoffeeReconciliation {
        case resolved([ExperimentCoffeeEvent])
        case ambiguous(ExperimentExcludedDay)
    }

    private enum DayPairingOutcome {
        case paired(ExperimentPairedDay)
        case excluded(ExperimentExcludedDay)
        case none
    }

    // MARK: - Public Entry Point

    public static func evaluate(
        authorizedHealthSources: [ImportedSpaceSource],
        sourceEntries: [ExperimentSourceEntryRecord],
        localEntries: [TimelineEntry],
        localResults: [LocalResult],
        quickCoffeeLogs: [QuickCoffeeLog],
        caffeineFreeDays: [ExperimentCaffeineFreeDay],
        evidenceLinks: [ExperimentCoffeeEvidenceLink],
        defaultTimeZone: TimeZone
    ) -> ExperimentComparisonSnapshot {
        // AC3: Revoking health access leaves zero residual chart, means, diff, or summary.
        guard !authorizedHealthSources.isEmpty else {
            return .unauthorized(caffeineFreeDays: caffeineFreeDays, evidenceLinks: evidenceLinks)
        }

        let authorizedHealthSourceIds = Set(authorizedHealthSources.map(\.id))
        let sleepIndex = indexSleepRecords(
            from: sourceEntries,
            authorizedHealthSourceIds: authorizedHealthSourceIds,
            defaultTimeZone: defaultTimeZone
        )
        let localCollection = collectLocalCoffeeCandidates(
            localEntries: localEntries,
            localResults: localResults,
            quickCoffeeLogs: quickCoffeeLogs
        )
        let importedCollection = collectImportedDietCandidates(
            from: sourceEntries,
            caffeineFreeDays: caffeineFreeDays,
            defaultTimeZone: defaultTimeZone
        )
        let persistedLinkBySourceKey = buildPersistedLinkIndex(from: evidenceLinks)

        var mergedDayExclusions = localCollection.dayExclusions
        for (day, notes) in importedCollection.dayExclusions {
            mergedDayExclusions[day, default: []].append(contentsOf: notes)
        }

        var candidateDays = Set<EventCalendarDay>()
        candidateDays.formUnion(localCollection.byDay.keys)
        candidateDays.formUnion(importedCollection.coffeeByDay.keys)
        candidateDays.formUnion(importedCollection.noCoffeeOriginsByDay.keys)
        candidateDays.formUnion(mergedDayExclusions.keys)

        var lateDays: [ExperimentPairedDay] = []
        var noCoffeeDays: [ExperimentPairedDay] = []
        var excludedDays: [ExperimentExcludedDay] = localCollection.undatedExclusions + importedCollection.undatedExclusions

        for day in candidateDays.sorted(by: >) {
            let reconciliation = reconcileDayCoffee(
                day: day,
                locals: localCollection.byDay[day] ?? [],
                importeds: importedCollection.coffeeByDay[day] ?? [],
                persistedLinkBySourceKey: persistedLinkBySourceKey
            )
            let mergedEvents: [ExperimentCoffeeEvent]
            switch reconciliation {
            case .ambiguous(let exclusion):
                excludedDays.append(exclusion)
                continue
            case .resolved(let events):
                mergedEvents = events
            }

            let outcome = pairDay(
                day: day,
                coffeeEvents: mergedEvents,
                freeOrigins: importedCollection.noCoffeeOriginsByDay[day] ?? [],
                exclusions: mergedDayExclusions[day] ?? [],
                sleepIndex: sleepIndex
            )
            switch outcome {
            case .paired(let paired):
                switch paired.group {
                case .lateCoffee:
                    lateDays.append(paired)
                case .explicitNoCoffee:
                    noCoffeeDays.append(paired)
                }
            case .excluded(let exclusion):
                excludedDays.append(exclusion)
            case .none:
                break
            }
        }

        // Count days that have sleep on d+1 but NO diet/coffee/no-coffee record on d (kept unknown!)
        let unknownDietDayCount = sleepIndex.validByWakeDay.keys.reduce(into: 0) { count, wakeDay in
            if !candidateDays.contains(wakeDay.addingDays(-1)) {
                count += 1
            }
        }

        lateDays.sort { $0.day > $1.day }
        noCoffeeDays.sort { $0.day > $1.day }
        excludedDays.sort(by: compareExcludedDays)

        let lateGroup = buildGroupSummary(group: .lateCoffee, days: lateDays)
        let noCoffeeGroup = buildGroupSummary(group: .explicitNoCoffee, days: noCoffeeDays)

        let diffHours: Double?
        if let lateMean = lateGroup.meanSleepHours,
           let noCoffeeMean = noCoffeeGroup.meanSleepHours,
           lateGroup.hasMinimumSample,
           noCoffeeGroup.hasMinimumSample {
            diffHours = lateMean - noCoffeeMean
        } else {
            diffHours = nil
        }

        return ExperimentComparisonSnapshot(
            healthAuthorization: .authorized(sources: authorizedHealthSources),
            lateCoffeeGroup: lateGroup,
            explicitNoCoffeeGroup: noCoffeeGroup,
            sleepDifferenceHours: diffHours,
            excludedDays: excludedDays,
            unknownDietDayCount: unknownDietDayCount,
            caffeineFreeDays: caffeineFreeDays,
            evidenceLinks: evidenceLinks
        )
    }

    // MARK: - Stage 1: Index Sleep Records by Wake-Up Day (d + 1)

    private static func indexSleepRecords(
        from sourceEntries: [ExperimentSourceEntryRecord],
        authorizedHealthSourceIds: Set<String>,
        defaultTimeZone: TimeZone
    ) -> SleepIndex {
        var index = SleepIndex()

        for record in sourceEntries {
            guard isSleepCategoryKey(record.entry.categoryKey),
                  authorizedHealthSourceIds.contains(record.entry.sourceId),
                  isSleepRelevantRecord(record) else {
                continue
            }
            let entry = record.entry
            guard let wakeDay = extractSleepWakeDay(from: entry.values, defaultTimeZone: defaultTimeZone) else {
                continue
            }

            if isCancelled(entry) {
                if index.invalidByWakeDay[wakeDay] == nil {
                    index.invalidByWakeDay[wakeDay] = DayExclusionNote(
                        reason: .cancelled,
                        detail: "次日（\(wakeDay.isoString)）睡眠记录已取消",
                        summary: "\(record.spaceName) · \(entry.title)"
                    )
                }
                continue
            }
            if isEstimated(entry) {
                if index.invalidByWakeDay[wakeDay] == nil {
                    index.invalidByWakeDay[wakeDay] = DayExclusionNote(
                        reason: .estimated,
                        detail: "次日（\(wakeDay.isoString)）睡眠记录为估算值",
                        summary: "\(record.spaceName) · \(entry.title)"
                    )
                }
                continue
            }
            guard isEligiblePhase(entry.phase) else {
                continue
            }

            let tzResolution = resolveTimeZone(
                values: entry.values,
                declaredFields: record.declaredCategoryFields,
                isoTimestampHint: stringValue(entry.values["wake_time"]) ?? stringValue(entry.values["wake_date"]),
                defaultTimeZone: defaultTimeZone
            )
            guard case .resolved(let tz) = tzResolution else {
                index.invalidByWakeDay[wakeDay] = DayExclusionNote(
                    reason: .unknownTimeZone,
                    detail: "次日（\(wakeDay.isoString)）睡眠记录时区未知",
                    summary: "\(record.spaceName) · \(entry.title)"
                )
                continue
            }

            guard let parsedDuration = parseSleepDuration(from: entry.values) else {
                // Missing or zero/negative duration is NEVER treated as 0 hours!
                continue
            }

            index.validByWakeDay[wakeDay] = ExperimentSleepRecord(
                id: "\(entry.sourceId)|\(entry.id)",
                wakeDay: wakeDay,
                durationHours: parsedDuration.hours,
                rawDurationMinutes: parsedDuration.rawMinutes,
                bedtimeText: stringValue(entry.values["bedtime"]),
                timeZoneId: tz.identifier,
                title: entry.title,
                status: entry.status,
                phase: entry.phase,
                spaceName: record.spaceName,
                provenance: entry.provenance
            )
        }

        return index
    }

    // MARK: - Stage 2: Collect Local Coffee Candidates (PA-05 + PA-06)

    private static func collectLocalCoffeeCandidates(
        localEntries: [TimelineEntry],
        localResults: [LocalResult],
        quickCoffeeLogs: [QuickCoffeeLog]
    ) -> LocalCoffeeCollection {
        var collection = LocalCoffeeCollection()

        var entryById: [UUID: TimelineEntry] = [:]
        entryById.reserveCapacity(localEntries.count)
        for entry in localEntries {
            entryById[entry.id] = entry
        }

        var cal = Calendar(identifier: .gregorian)

        for result in localResults {
            guard result.state == .confirmed,
                  case .coffee(let cups) = result.kind,
                  let entry = entryById[result.entryId] else {
                continue
            }
            if isUnknownTimeZoneIdentifier(entry.originalTimeZone.identifier) {
                if let day = entry.eventDay {
                    collection.dayExclusions[day, default: []].append(DayExclusionNote(
                        reason: .unknownTimeZone,
                        detail: "本机咖啡记录「\(entry.summary)」时区未知",
                        summary: "本机记录 · \(entry.summary)"
                    ))
                } else {
                    collection.undatedExclusions.append(ExperimentExcludedDay(
                        id: "undated-tz-\(result.id.uuidString)",
                        day: nil,
                        reason: .unknownTimeZone,
                        detail: "本机咖啡记录「\(entry.summary)」时区未知",
                        sourceSummaries: ["本机记录 · \(entry.summary)"]
                    ))
                }
                continue
            }
            switch entry.occurrence {
            case .instant(let instant):
                let resolvedTZ = entry.resolvedTimeZone
                cal.timeZone = resolvedTZ
                let comps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: instant)
                let day = EventCalendarDay(
                    year: comps.year ?? 1970,
                    month: comps.month ?? 1,
                    day: comps.day ?? 1
                )
                collection.byDay[day, default: []].append(LocalCoffeeCandidate(
                    localKind: .localResult,
                    localId: result.id,
                    requestId: entry.requestId,
                    day: day,
                    localHour: comps.hour ?? 0,
                    localMinute: comps.minute ?? 0,
                    timeZoneId: resolvedTZ.identifier,
                    title: entry.summary,
                    cups: cups,
                    caffeineMg: nil, // PA-05 never estimates mg from cups
                    origin: .localNoteResult(
                        entryId: entry.id,
                        localResultId: result.id,
                        entrySummary: entry.summary,
                        rawText: entry.rawText
                    )
                ))
            case .dateOnly(let day):
                collection.dayExclusions[day, default: []].append(DayExclusionNote(
                    reason: .missingTime,
                    detail: "本机咖啡记录「\(entry.summary)」仅含日期，缺少具体时间",
                    summary: "本机记录 · \(entry.summary)"
                ))
            case .undated:
                collection.undatedExclusions.append(ExperimentExcludedDay(
                    id: "undated-time-\(result.id.uuidString)",
                    day: nil,
                    reason: .missingTime,
                    detail: "本机咖啡记录「\(entry.summary)」缺少日期与具体时间",
                    sourceSummaries: ["本机记录 · \(entry.summary)"]
                ))
            }
        }

        for log in quickCoffeeLogs where log.state == .confirmed {
            if isUnknownTimeZoneIdentifier(log.originalTimeZone.identifier) {
                collection.dayExclusions[log.occurredDay, default: []].append(DayExclusionNote(
                    reason: .unknownTimeZone,
                    detail: "本机一键咖啡记录时区未知",
                    summary: "本机一键咖啡 · \(log.occurredDay.isoString)"
                ))
                continue
            }
            let resolvedTZ = log.originalTimeZone.resolved
            cal.timeZone = resolvedTZ
            let comps = cal.dateComponents([.hour, .minute], from: log.occurredAt)
            collection.byDay[log.occurredDay, default: []].append(LocalCoffeeCandidate(
                localKind: .quickCoffee,
                localId: log.id,
                requestId: log.requestId,
                day: log.occurredDay,
                localHour: comps.hour ?? 0,
                localMinute: comps.minute ?? 0,
                timeZoneId: resolvedTZ.identifier,
                title: "一点记咖啡",
                cups: 1,
                caffeineMg: log.caffeineMg,
                origin: .localQuickCoffee(logId: log.id, requestId: log.requestId)
            ))
        }

        return collection
    }

    // MARK: - Stage 3: Collect Imported Diet Candidates & Explicit No-Coffee Days

    private static func collectImportedDietCandidates(
        from sourceEntries: [ExperimentSourceEntryRecord],
        caffeineFreeDays: [ExperimentCaffeineFreeDay],
        defaultTimeZone: TimeZone
    ) -> ImportedDietCollection {
        var collection = ImportedDietCollection()

        for freeDay in caffeineFreeDays {
            collection.noCoffeeOriginsByDay[freeDay.day, default: []].append(.localDeclaration(freeDay))
        }

        for record in sourceEntries where isDietCategoryKey(record.entry.categoryKey) {
            let entry = record.entry
            let isExplicitFree = isExplicitNoCoffeeEntry(entry)
            let isCoffee = !isExplicitFree && isCoffeeIntakeEntry(entry)
            guard isExplicitFree || isCoffee else { continue }

            guard let day = extractDietDay(from: entry.values, defaultTimeZone: defaultTimeZone) else {
                collection.undatedExclusions.append(ExperimentExcludedDay(
                    id: "diet-undated-\(entry.sourceId)-\(entry.id)",
                    day: nil,
                    reason: .missingTime,
                    detail: "外来饮食记录「\(entry.title)」缺少日期与具体时间",
                    sourceSummaries: ["\(record.spaceName) · \(entry.title)"]
                ))
                continue
            }

            if isCancelled(entry) {
                collection.dayExclusions[day, default: []].append(DayExclusionNote(
                    reason: .cancelled,
                    detail: "饮食记录「\(entry.title)」已取消",
                    summary: "\(record.spaceName) · \(entry.title)"
                ))
                continue
            }
            if isEstimated(entry) {
                collection.dayExclusions[day, default: []].append(DayExclusionNote(
                    reason: .estimated,
                    detail: "饮食记录「\(entry.title)」为估算值",
                    summary: "\(record.spaceName) · \(entry.title)"
                ))
                continue
            }
            guard isEligiblePhase(entry.phase) else {
                continue
            }

            let timeTextHint = stringValue(entry.values["occurred_at"]) ?? stringValue(entry.values["record_time"])
            let tzResolution = resolveTimeZone(
                values: entry.values,
                declaredFields: record.declaredCategoryFields,
                isoTimestampHint: timeTextHint,
                defaultTimeZone: defaultTimeZone
            )
            guard case .resolved(let tz) = tzResolution else {
                collection.dayExclusions[day, default: []].append(DayExclusionNote(
                    reason: .unknownTimeZone,
                    detail: "饮食记录「\(entry.title)」时区未知",
                    summary: "\(record.spaceName) · \(entry.title)"
                ))
                continue
            }

            if isExplicitFree {
                collection.noCoffeeOriginsByDay[day, default: []].append(.importedDietEntry(spaceName: record.spaceName, entry: entry))
                continue
            }

            guard let parsedTime = parseLocalTime(from: entry.values, timeZone: tz) else {
                collection.dayExclusions[day, default: []].append(DayExclusionNote(
                    reason: .missingTime,
                    detail: "饮食记录「\(entry.title)」缺少具体时间",
                    summary: "\(record.spaceName) · \(entry.title)"
                ))
                continue
            }

            let cups = parsePositiveInt(from: entry.values["cups"])
            let caffeineMg = parsePositiveInt(from: entry.values["caffeine_mg"])
            let refs = extractEvidenceRefs(from: entry.values)

            collection.coffeeByDay[day, default: []].append(ImportedCoffeeCandidate(
                record: record,
                day: day,
                localHour: parsedTime.hour,
                localMinute: parsedTime.minute,
                timeZoneId: tz.identifier,
                cups: cups,
                caffeineMg: caffeineMg,
                explicitEvidenceRefs: refs
            ))
        }

        return collection
    }

    // MARK: - Stage 4: Build Persisted Link Index & Deduplicate Same-Cup Sources

    private static func buildPersistedLinkIndex(
        from evidenceLinks: [ExperimentCoffeeEvidenceLink]
    ) -> [SourceEntryKey: ExperimentCoffeeEvidenceLink] {
        var index: [SourceEntryKey: ExperimentCoffeeEvidenceLink] = [:]
        for link in evidenceLinks where link.state == .linked {
            if let sourceId = link.sourceId, let sourceEntryId = link.sourceEntryId {
                index[SourceEntryKey(sourceId: sourceId, entryId: sourceEntryId)] = link
            }
        }
        return index
    }

    private static func reconcileDayCoffee(
        day: EventCalendarDay,
        locals: [LocalCoffeeCandidate],
        importeds: [ImportedCoffeeCandidate],
        persistedLinkBySourceKey: [SourceEntryKey: ExperimentCoffeeEvidenceLink]
    ) -> DayCoffeeReconciliation {
        // 1. Resolve each imported candidate's direct local match (persisted link > explicit evidence_ref)
        var directLocalMatchByImported = Array<Int?>(repeating: nil, count: importeds.count)
        let localKeySets = locals.map { candidateKeys(for: $0.localKind, localId: $0.localId, requestId: $0.requestId) }

        for (impIdx, imp) in importeds.enumerated() {
            let sourceKey = SourceEntryKey(sourceId: imp.record.entry.sourceId, entryId: imp.record.entry.id)
            if let persisted = persistedLinkBySourceKey[sourceKey] {
                directLocalMatchByImported[impIdx] = locals.indices.first { idx in
                    locals[idx].localKind == persisted.localKind && locals[idx].localId == persisted.localId
                }
            } else if !imp.explicitEvidenceRefs.isEmpty {
                let matchingLocals = locals.indices.filter { idx in
                    !localKeySets[idx].isDisjoint(with: imp.explicitEvidenceRefs)
                }
                if matchingLocals.count > 1 {
                    return .ambiguous(ambiguousConflictExclusion(
                        day: day,
                        locals: locals,
                        importeds: importeds,
                        detail: "同日外来饮食记录匹配到多条本机咖啡记录，无法判重，已先剔除"
                    ))
                }
                directLocalMatchByImported[impIdx] = matchingLocals.first
            }
        }

        // 2. Cluster imported records sharing the same cup (same matched local, shared evidence_ref,
        //    or direct entry-id reference such as doing confirmation -> done writeback).
        var parent = Array(0..<importeds.count)
        func find(_ x: Int) -> Int {
            var root = x
            while parent[root] != root {
                root = parent[root]
            }
            var cur = x
            while parent[cur] != root {
                let next = parent[cur]
                parent[cur] = root
                cur = next
            }
            return root
        }
        func unite(_ a: Int, _ b: Int) {
            let ra = find(a)
            let rb = find(b)
            if ra != rb {
                parent[rb] = ra
            }
        }

        if importeds.count > 1 {
            var firstByLocal: [Int: Int] = [:]
            var firstByRef: [String: Int] = [:]
            var indexByEntryId: [String: Int] = [:]

            for (idx, imp) in importeds.enumerated() {
                indexByEntryId[imp.record.entry.id.lowercased()] = idx
            }

            for (idx, imp) in importeds.enumerated() {
                if let localIdx = directLocalMatchByImported[idx] {
                    if let prev = firstByLocal[localIdx] {
                        unite(prev, idx)
                    } else {
                        firstByLocal[localIdx] = idx
                    }
                }
                for ref in imp.explicitEvidenceRefs {
                    if let prev = firstByRef[ref] {
                        unite(prev, idx)
                    } else {
                        firstByRef[ref] = idx
                    }
                    if let targetIdx = indexByEntryId[ref], targetIdx != idx {
                        unite(targetIdx, idx)
                    }
                }
            }
        }

        var clusterIndicesByRoot: [Int: [Int]] = [:]
        var clusterRootOrder: [Int] = []
        for idx in importeds.indices {
            let root = find(idx)
            if clusterIndicesByRoot[root] == nil {
                clusterRootOrder.append(root)
            }
            clusterIndicesByRoot[root, default: []].append(idx)
        }

        // 3. Turn clusters linked to a local cup into single deduplicated events; gather unlinked clusters
        var matchedLocalIndices = Set<Int>()
        var mergedEvents: [ExperimentCoffeeEvent] = []
        var unlinkedImportedClusters: [[ImportedCoffeeCandidate]] = []

        for root in clusterRootOrder {
            guard let memberIndices = clusterIndicesByRoot[root] else { continue }
            let matchedLocalsForCluster = Set(memberIndices.compactMap { directLocalMatchByImported[$0] })
            if matchedLocalsForCluster.count > 1 {
                return .ambiguous(ambiguousConflictExclusion(
                    day: day,
                    locals: locals,
                    importeds: importeds,
                    detail: "同日关联证据指向多条不同本机咖啡记录，无法判重，已先剔除"
                ))
            }

            let sortedCluster = memberIndices
                .map { importeds[$0] }
                .sorted(by: compareImportedCandidatesForPrimary)

            if let lIdx = matchedLocalsForCluster.first {
                matchedLocalIndices.insert(lIdx)
                let local = locals[lIdx]
                let primaryImp = sortedCluster[0]
                let importedOrigins: [ExperimentCoffeeSourceOrigin] = sortedCluster.map {
                    .importedDietEntry(spaceName: $0.record.spaceName, entry: $0.record.entry)
                }
                let linkNote = sortedCluster.count > 1
                    ? "已依证据关联去重（本机与 \(sortedCluster.count) 条外来饮食同杯仅计 1 次）"
                    : "已依证据关联去重（本机与外来饮食同杯仅计 1 次）"
                mergedEvents.append(ExperimentCoffeeEvent(
                    id: "dedup|\(local.localId.uuidString)|\(primaryImp.record.entry.id)",
                    day: day,
                    localHour: local.localHour,
                    localMinute: local.localMinute,
                    timeZoneId: local.timeZoneId,
                    title: primaryImp.record.entry.title.isEmpty ? local.title : primaryImp.record.entry.title,
                    cups: local.cups,
                    caffeineMg: local.caffeineMg ?? primaryImp.caffeineMg ?? sortedCluster.compactMap(\.caffeineMg).first,
                    origins: [local.origin] + importedOrigins,
                    isDeduplicatedAcrossSources: true,
                    evidenceLinkNote: linkNote
                ))
            } else {
                unlinkedImportedClusters.append(sortedCluster)
            }
        }

        let unmatchedLocals = locals.enumerated()
            .filter { !matchedLocalIndices.contains($0.offset) }
            .map(\.element)

        // Ambiguous duplicate sources on the same day -> exclude rather than double-count!
        if !unmatchedLocals.isEmpty && !unlinkedImportedClusters.isEmpty {
            let unlinkedImporteds = unlinkedImportedClusters.flatMap { $0 }
            return .ambiguous(ambiguousConflictExclusion(
                day: day,
                locals: unmatchedLocals,
                importeds: unlinkedImporteds,
                detail: "同日同时存在未关联的本机咖啡与外来饮食记录，无法判重，已先剔除"
            ))
        }

        // Emit remaining unmatched clean local events
        for local in unmatchedLocals {
            mergedEvents.append(ExperimentCoffeeEvent(
                id: "local|\(local.localId.uuidString)",
                day: day,
                localHour: local.localHour,
                localMinute: local.localMinute,
                timeZoneId: local.timeZoneId,
                title: local.title,
                cups: local.cups,
                caffeineMg: local.caffeineMg,
                origins: [local.origin]
            ))
        }

        // Emit remaining imported clusters (deduplicating multi-record clusters such as doing + done)
        for cluster in unlinkedImportedClusters {
            let primaryImp = cluster[0]
            if cluster.count > 1 {
                let origins: [ExperimentCoffeeSourceOrigin] = cluster.map {
                    .importedDietEntry(spaceName: $0.record.spaceName, entry: $0.record.entry)
                }
                mergedEvents.append(ExperimentCoffeeEvent(
                    id: "dedup-imported|\(primaryImp.record.entry.sourceId)|\(primaryImp.record.entry.id)",
                    day: day,
                    localHour: primaryImp.localHour,
                    localMinute: primaryImp.localMinute,
                    timeZoneId: primaryImp.timeZoneId,
                    title: primaryImp.record.entry.title,
                    cups: primaryImp.cups ?? cluster.compactMap(\.cups).first,
                    caffeineMg: primaryImp.caffeineMg ?? cluster.compactMap(\.caffeineMg).first,
                    origins: origins,
                    isDeduplicatedAcrossSources: true,
                    evidenceLinkNote: "已依证据关联去重（饮食确认与已回写同杯仅计 1 次）"
                ))
            } else {
                mergedEvents.append(ExperimentCoffeeEvent(
                    id: "imported|\(primaryImp.record.entry.sourceId)|\(primaryImp.record.entry.id)",
                    day: day,
                    localHour: primaryImp.localHour,
                    localMinute: primaryImp.localMinute,
                    timeZoneId: primaryImp.timeZoneId,
                    title: primaryImp.record.entry.title,
                    cups: primaryImp.cups,
                    caffeineMg: primaryImp.caffeineMg,
                    origins: [.importedDietEntry(spaceName: primaryImp.record.spaceName, entry: primaryImp.record.entry)]
                ))
            }
        }

        return .resolved(mergedEvents)
    }

    // MARK: - Stage 5: Pair Candidate Day with Next-Day Wake-Up Sleep (d + 1)

    private static func pairDay(
        day: EventCalendarDay,
        coffeeEvents: [ExperimentCoffeeEvent],
        freeOrigins: [ExperimentNoCoffeeOrigin],
        exclusions: [DayExclusionNote],
        sleepIndex: SleepIndex
    ) -> DayPairingOutcome {
        if let tzExcl = exclusions.first(where: { $0.reason == .unknownTimeZone }) {
            return .excluded(ExperimentExcludedDay(
                id: "excl-\(day.isoString)-tz",
                day: day,
                reason: .unknownTimeZone,
                detail: tzExcl.detail,
                sourceSummaries: exclusions.map(\.summary)
            ))
        }
        if let timeExcl = exclusions.first(where: { $0.reason == .missingTime }) {
            return .excluded(ExperimentExcludedDay(
                id: "excl-\(day.isoString)-time",
                day: day,
                reason: .missingTime,
                detail: timeExcl.detail,
                sourceSummaries: exclusions.map(\.summary)
            ))
        }
        if !coffeeEvents.isEmpty && !freeOrigins.isEmpty {
            return .excluded(ExperimentExcludedDay(
                id: "excl-\(day.isoString)-conflict",
                day: day,
                reason: .ambiguousDuplicateSource,
                detail: "同日同时存在咖啡摄入与明确无摄入记录，无法判重",
                sourceSummaries: coffeeEvents.map(\.title) + freeOrigins.map(\.displayTitle)
            ))
        }

        if coffeeEvents.isEmpty && freeOrigins.isEmpty {
            if let firstExcl = exclusions.first {
                return .excluded(ExperimentExcludedDay(
                    id: "excl-\(day.isoString)-\(firstExcl.reason.rawValue)",
                    day: day,
                    reason: firstExcl.reason,
                    detail: firstExcl.detail,
                    sourceSummaries: exclusions.map(\.summary)
                ))
            }
            return .none
        }

        let candidateGroup: ExperimentGroupKind
        if !coffeeEvents.isEmpty {
            if coffeeEvents.contains(where: \.isLateCoffee) {
                candidateGroup = .lateCoffee
            } else {
                return .excluded(ExperimentExcludedDay(
                    id: "excl-\(day.isoString)-early",
                    day: day,
                    reason: .earlyCoffeeOnly,
                    detail: "仅 14:00 前摄入，未归入两组",
                    sourceSummaries: coffeeEvents.map { "\($0.localTimeText) \($0.title)" }
                ))
            }
        } else {
            candidateGroup = .explicitNoCoffee
        }

        let wakeDay = day.addingDays(1)
        if let sleep = sleepIndex.validByWakeDay[wakeDay] {
            let sortedEvents = coffeeEvents.sorted { ($0.localHour, $0.localMinute, $0.id) < ($1.localHour, $1.localMinute, $1.id) }
            return .paired(ExperimentPairedDay(
                day: day,
                wakeDay: wakeDay,
                group: candidateGroup,
                coffeeEvents: sortedEvents,
                noCoffeeOrigins: freeOrigins,
                sleepRecord: sleep
            ))
        } else if let sleepExcl = sleepIndex.invalidByWakeDay[wakeDay] {
            return .excluded(ExperimentExcludedDay(
                id: "excl-\(day.isoString)-sleep-\(sleepExcl.reason.rawValue)",
                day: day,
                reason: sleepExcl.reason,
                detail: sleepExcl.detail,
                sourceSummaries: [sleepExcl.summary]
            ))
        } else {
            return .excluded(ExperimentExcludedDay(
                id: "excl-\(day.isoString)-nosleep",
                day: day,
                reason: .missingNextDaySleep,
                detail: "缺少次日（\(wakeDay.isoString)）有效睡眠记录，不按 0 小时计算",
                sourceSummaries: candidateGroup == .lateCoffee
                    ? coffeeEvents.map { "\($0.localTimeText) \($0.title)" }
                    : freeOrigins.map(\.displayTitle)
            ))
        }
    }

    // MARK: - Helpers

    private static func phasePreferenceRank(_ phase: String) -> Int {
        switch phase.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "done": return 0
        case "doing": return 1
        default: return 2
        }
    }

    private static func compareImportedCandidatesForPrimary(
        _ lhs: ImportedCoffeeCandidate,
        _ rhs: ImportedCoffeeCandidate
    ) -> Bool {
        let lhsRank = phasePreferenceRank(lhs.record.entry.phase)
        let rhsRank = phasePreferenceRank(rhs.record.entry.phase)
        if lhsRank != rhsRank {
            return lhsRank < rhsRank
        }
        return lhs.record.entry.id < rhs.record.entry.id
    }

    private static func ambiguousConflictExclusion(
        day: EventCalendarDay,
        locals: [LocalCoffeeCandidate],
        importeds: [ImportedCoffeeCandidate],
        detail: String
    ) -> ExperimentExcludedDay {
        let summaries = locals.map { "本机：\($0.title) \($0.localTimeText)" }
            + importeds.map { "外来：\($0.record.entry.title) \($0.localTimeText)" }
        return ExperimentExcludedDay(
            id: "excl-\(day.isoString)-ambiguous",
            day: day,
            reason: .ambiguousDuplicateSource,
            detail: detail,
            sourceSummaries: summaries
        )
    }

    private static func compareExcludedDays(_ lhs: ExperimentExcludedDay, _ rhs: ExperimentExcludedDay) -> Bool {
        switch (lhs.day, rhs.day) {
        case (.some(let lDay), .some(let rDay)):
            if lDay != rDay { return lDay > rDay }
            return lhs.id < rhs.id
        case (.some, .none):
            return true
        case (.none, .some):
            return false
        case (.none, .none):
            return lhs.id < rhs.id
        }
    }

    private static func buildGroupSummary(
        group: ExperimentGroupKind,
        days: [ExperimentPairedDay]
    ) -> ExperimentGroupSummary {
        let hours = days.map(\.sleepRecord.durationHours)
        let mean: Double?
        if days.count >= minimumDaysPerGroup {
            mean = hours.reduce(0, +) / Double(days.count)
        } else {
            mean = nil
        }
        return ExperimentGroupSummary(
            group: group,
            pairedDays: days,
            meanSleepHours: mean
        )
    }

    private static func candidateKeys(
        for kind: ExperimentLocalCoffeeKind,
        localId: UUID,
        requestId: String
    ) -> Set<String> {
        let idLower = localId.uuidString.lowercased()
        let reqLower = requestId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var keys: Set<String> = [idLower]
        switch kind {
        case .localResult:
            keys.insert("local_result:\(idLower)")
        case .quickCoffee:
            keys.insert("quick_coffee:\(idLower)")
        }
        if !reqLower.isEmpty {
            keys.insert(reqLower)
            keys.insert("request:\(reqLower)")
        }
        return keys
    }

    private static func extractEvidenceRefs(from values: [String: PackageValue]) -> Set<String> {
        var refs = Set<String>()
        for key in ["evidence_ref", "local_result_id", "quick_coffee_id", "local_request_id", "source_ref"] {
            if let text = stringValue(values[key]) {
                let lowered = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if !lowered.isEmpty {
                    refs.insert(lowered)
                }
            }
        }
        return refs
    }

    private static func isSleepRelevantRecord(_ record: ExperimentSourceEntryRecord) -> Bool {
        let cat = record.entry.categoryKey.lowercased()
        if cat == "sleep" || cat == "sleep_log" || cat == "health_sleep" {
            return true
        }
        // body_metric can hold weight/heart rate too; only treat as sleep if sleep fields or title exist.
        let values = record.entry.values
        let sleepKeys = ["sleep_hours", "duration_hours", "sleep_minutes", "duration_minutes", "bedtime", "wake_date", "wake_time"]
        if sleepKeys.contains(where: { values[$0] != nil }) {
            return true
        }
        let loweredTitle = record.entry.title.lowercased()
        return loweredTitle.contains("睡眠") || loweredTitle.contains("sleep")
    }

    private static func isExplicitNoCoffeeEntry(_ entry: StoredSpaceEntry) -> Bool {
        let values = entry.values
        for flagKey in ["no_coffee", "caffeine_free", "coffee_free", "explicit_no_coffee"] {
            if case .bool(true) = values[flagKey] {
                return true
            }
        }
        if let kind = stringValue(values["intake_kind"])?.lowercased(),
           noCoffeeKeywords.contains(where: { kind.contains($0) }) {
            return true
        }
        let titleLower = entry.title.lowercased()
        if noCoffeeKeywords.contains(where: { titleLower.contains($0) }) {
            let mg = parseDouble(from: values["caffeine_mg"]) ?? 0
            let cups = parseDouble(from: values["cups"]) ?? 0
            if mg <= 0 && cups <= 0 {
                return true
            }
        }
        return false
    }

    private static func isCoffeeIntakeEntry(_ entry: StoredSpaceEntry) -> Bool {
        let values = entry.values
        if let mg = parseDouble(from: values["caffeine_mg"]), mg > 0 {
            return true
        }
        if let cups = parseDouble(from: values["cups"]), cups > 0 {
            return true
        }
        if let kind = stringValue(values["intake_kind"])?.lowercased(),
           kind.contains("coffee") || kind.contains("caffeine") || kind.contains("咖啡") {
            return true
        }
        let titleLower = entry.title.lowercased()
        return coffeeKeywords.contains(where: { titleLower.contains($0) })
    }

    private static func isCancelled(_ entry: StoredSpaceEntry) -> Bool {
        let markers = [
            entry.phase,
            entry.status,
            stringValue(entry.values["record_status"]) ?? ""
        ].map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        return markers.contains { token in
            token == "cancelled" || token == "canceled" || token == "void"
                || token.contains("取消") || token.contains("作废")
        }
    }

    private static func isEstimated(_ entry: StoredSpaceEntry) -> Bool {
        if case .bool(true) = entry.values["is_estimated"] {
            return true
        }
        let markers = [
            entry.phase,
            entry.status,
            stringValue(entry.values["record_status"]) ?? "",
            stringValue(entry.values["confidence"]) ?? ""
        ].map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        return markers.contains { token in
            token == "estimated" || token == "estimate"
                || token.contains("估算") || token.contains("推测")
        }
    }

    private static func isEligiblePhase(_ phase: String) -> Bool {
        let lowered = phase.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lowered == "doing" || lowered == "done"
    }

    private enum TimeZoneResolution {
        case resolved(TimeZone)
        case unknown
    }

    private static func isUnknownTimeZoneIdentifier(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return trimmed.isEmpty || trimmed == "unknown" || trimmed == "未知" || trimmed == "none" || trimmed == "null"
    }

    private static func explicitTimeZone(from values: [String: PackageValue]) -> TimeZone? {
        for key in ["timezone", "tz", "time_zone"] {
            if case .string(let raw) = values[key], let parsed = parseTimeZone(raw) {
                return parsed
            }
        }
        return nil
    }

    private static func resolveTimeZone(
        values: [String: PackageValue],
        declaredFields: Set<String>,
        isoTimestampHint: String?,
        defaultTimeZone: TimeZone
    ) -> TimeZoneResolution {
        let tzKeys = ["timezone", "tz", "time_zone"]
        for key in tzKeys {
            if let value = values[key] {
                switch value {
                case .null:
                    return .unknown
                case .string(let raw):
                    if let parsed = parseTimeZone(raw) {
                        return .resolved(parsed)
                    }
                    return .unknown
                default:
                    return .unknown
                }
            }
        }
        if let iso = isoTimestampHint, let offsetTZ = parseISOTimeZoneOffset(from: iso) {
            return .resolved(offsetTZ)
        }
        // If the imported Space schema explicitly declares a timezone column, omitting it means unknown TZ.
        if tzKeys.contains(where: { declaredFields.contains($0) }) {
            return .unknown
        }
        return .resolved(defaultTimeZone)
    }

    private static func parseTimeZone(_ raw: String) -> TimeZone? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isUnknownTimeZoneIdentifier(trimmed) else { return nil }
        if let iana = TimeZone(identifier: trimmed) {
            return iana
        }
        // Support UTC/GMT offset strings like "+08:00", "-05:00", "UTC+8", "UTC+08:00", "Z"
        let normalized = trimmed.uppercased().replacingOccurrences(of: "UTC", with: "")
            .replacingOccurrences(of: "GMT", with: "")
        if normalized == "Z" {
            return TimeZone(secondsFromGMT: 0)
        }
        if normalized.hasPrefix("+") || normalized.hasPrefix("-") {
            let sign = normalized.hasPrefix("-") ? -1 : 1
            let body = String(normalized.dropFirst())
            let parts = body.split(separator: ":")
            if parts.count == 1, let hours = Int(parts[0]), hours <= 14 {
                return TimeZone(secondsFromGMT: sign * hours * 3600)
            }
            if parts.count == 2, let hours = Int(parts[0]), let mins = Int(parts[1]), hours <= 14, mins < 60 {
                return TimeZone(secondsFromGMT: sign * (hours * 3600 + mins * 60))
            }
        }
        return nil
    }

    private static func parseISOTimeZoneOffset(from iso: String) -> TimeZone? {
        let trimmed = iso.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.contains("T") else { return nil }
        if trimmed.hasSuffix("Z") || trimmed.hasSuffix("z") {
            return TimeZone(secondsFromGMT: 0)
        }
        guard let tIndex = trimmed.firstIndex(of: "T") else { return nil }
        let timePart = trimmed[trimmed.index(after: tIndex)...]
        if let plusIdx = timePart.lastIndex(of: "+") {
            return parseTimeZone(String(timePart[plusIdx...]))
        }
        if let minusIdx = timePart.lastIndex(of: "-") {
            return parseTimeZone(String(timePart[minusIdx...]))
        }
        return nil
    }

    private static func extractSleepWakeDay(
        from values: [String: PackageValue],
        defaultTimeZone: TimeZone
    ) -> EventCalendarDay? {
        for key in ["wake_date", "record_date", "date"] {
            if let raw = stringValue(values[key]),
               let day = EventCalendarDay(isoString: String(raw.prefix(10))) {
                return day
            }
        }
        if let raw = stringValue(values["wake_time"]) {
            if let date = SpaceDateFormatter.parseISO8601(raw) {
                let tz = explicitTimeZone(from: values) ?? parseISOTimeZoneOffset(from: raw) ?? defaultTimeZone
                return EventCalendarDay(date: date, timeZone: tz)
            }
            if raw.count >= 10, let day = EventCalendarDay(isoString: String(raw.prefix(10))) {
                return day
            }
        }
        return nil
    }

    private static func extractDietDay(
        from values: [String: PackageValue],
        defaultTimeZone: TimeZone
    ) -> EventCalendarDay? {
        for key in ["record_date", "date"] {
            if let raw = stringValue(values[key]),
               let day = EventCalendarDay(isoString: String(raw.prefix(10))) {
                return day
            }
        }
        if let raw = stringValue(values["occurred_at"]) ?? stringValue(values["record_time"]) {
            if let date = SpaceDateFormatter.parseISO8601(raw) {
                let tz = explicitTimeZone(from: values) ?? parseISOTimeZoneOffset(from: raw) ?? defaultTimeZone
                return EventCalendarDay(date: date, timeZone: tz)
            }
            if raw.count >= 10, let day = EventCalendarDay(isoString: String(raw.prefix(10))) {
                return day
            }
        }
        return nil
    }

    private static func parseLocalTime(
        from values: [String: PackageValue],
        timeZone: TimeZone
    ) -> (hour: Int, minute: Int)? {
        for key in ["record_time", "occurred_at", "time"] {
            guard let raw = stringValue(values[key])?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty else {
                continue
            }
            if raw.contains("T"), let date = SpaceDateFormatter.parseISO8601(raw) {
                var cal = Calendar(identifier: .gregorian)
                cal.timeZone = timeZone
                let comps = cal.dateComponents([.hour, .minute], from: date)
                if let h = comps.hour, let m = comps.minute {
                    return (h, m)
                }
            }
            let parts = raw.split(separator: ":")
            if parts.count >= 2,
               let hour = Int(parts[0]),
               let minute = Int(parts[1].prefix(2)),
               (0...23).contains(hour),
               (0...59).contains(minute) {
                return (hour, minute)
            }
        }
        return nil
    }

    private static func parseSleepDuration(from values: [String: PackageValue]) -> (hours: Double, rawMinutes: Int?)? {
        for key in ["sleep_hours", "duration_hours", "hours"] {
            if let val = parseDouble(from: values[key]), val > 0, val <= 24.0 {
                return (val, nil)
            }
        }
        for key in ["sleep_minutes", "duration_minutes", "minutes"] {
            if let mins = parseDouble(from: values[key]), mins > 0, mins <= 1440.0 {
                return (mins / 60.0, Int(mins.rounded()))
            }
        }
        return nil
    }

    private static func stringValue(_ value: PackageValue?) -> String? {
        guard case .string(let s) = value else { return nil }
        return s
    }

    private static func parseDouble(from value: PackageValue?) -> Double? {
        switch value {
        case .int(let v):
            return Double(v)
        case .double(let v):
            return v.isFinite ? v : nil
        case .string(let s):
            return Double(s.trimmingCharacters(in: .whitespacesAndNewlines))
        default:
            return nil
        }
    }

    private static func parsePositiveInt(from value: PackageValue?) -> Int? {
        guard let d = parseDouble(from: value), d > 0 else { return nil }
        return Int(d.rounded())
    }
}
