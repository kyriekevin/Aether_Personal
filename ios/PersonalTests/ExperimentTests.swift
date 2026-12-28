import XCTest
import Foundation
import PersonalCore

private struct ExperimentFixedClock: TimelineClock {
    let date: Date
    let timeZone: TimeZone

    func now() -> Date { date }
    func currentTimeZone() -> TimeZone { timeZone }
}

final class ExperimentTests: XCTestCase {
    private var tempDir: URL!
    private var tz: TimeZone!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("personal-pa17-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        tz = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    // MARK: - Helpers

    private func makeDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int, tz: TimeZone? = nil) throws -> Date {
        var comps = DateComponents()
        comps.calendar = Calendar(identifier: .gregorian)
        comps.timeZone = tz ?? self.tz
        comps.year = year
        comps.month = month
        comps.day = day
        comps.hour = hour
        comps.minute = minute
        return try XCTUnwrap(comps.date)
    }

    private func numericPackageValue(_ value: Double) -> PackageValue {
        if value.rounded() == value {
            return .int(Int64(value))
        }
        return .double(value)
    }

    private func makeHealthPackage(
        sourceInstance: String = "spaces-mcp/0.8.0/health-synth",
        spaceId: String = "health-synth",
        spaceName: String = "健康与饮食（合成）",
        observedAt: String = "2026-12-26T04:34:00Z",
        categories: [[String: PackageValue]],
        entries: [[String: PackageValue]]
    ) throws -> SpacePackage {
        let sortedForFP = entries.sorted {
            let lhs: String = if case .string(let s) = $0["id"] { s } else { "" }
            let rhs: String = if case .string(let s) = $1["id"] { s } else { "" }
            return lhs < rhs
        }
        let fpEntries: [PackageValue] = sortedForFP.map { dict in
            var copy = dict
            copy.removeValue(forKey: "observed_at")
            return .object(copy)
        }
        let fpPayload = PackageValue.object([
            "entry_count": .int(Int64(entries.count)),
            "entries": .array(fpEntries),
            "observed_at": .string(observedAt),
            "source_instance": .string(sourceInstance),
            "space_id": .string(spaceId)
        ])
        let contentFP = spaceSHA256Hex(fpPayload.canonicalJSONString())

        let root = PackageValue.object([
            "package_version": .int(1),
            "kind": .string(SpacePackage.expectedKind),
            "source_instance": .string(sourceInstance),
            "space": .object(["id": .string(spaceId), "name": .string(spaceName)]),
            "observed_at": .string(observedAt),
            "scope": .object([
                "complete": .bool(true),
                "categories": .array(categories.map { .object($0) })
            ]),
            "entry_count": .int(Int64(entries.count)),
            "content_fingerprint": .string(contentFP),
            "entries": .array(entries.map { .object($0) })
        ])
        return try SpacePackageValidator.parse(Data(root.canonicalJSONString().utf8))
    }

    private func defaultSleepCategory(spaceId: String = "health-synth") -> [String: PackageValue] {
        [
            "space_id": .string(spaceId),
            "category_key": .string("sleep"),
            "category_name": .string("睡眠"),
            "kind": .string("business"),
            "fields": .array([
                .string("wake_date"),
                .string("sleep_hours"),
                .string("sleep_minutes"),
                .string("bedtime"),
                .string("timezone"),
                .string("record_status"),
                .string("is_estimated")
            ])
        ]
    }

    private func defaultDietCategory(spaceId: String = "health-synth") -> [String: PackageValue] {
        [
            "space_id": .string(spaceId),
            "category_key": .string("meal_drink"),
            "category_name": .string("饮食"),
            "kind": .string("business"),
            "fields": .array([
                .string("record_date"),
                .string("record_time"),
                .string("timezone"),
                .string("caffeine_mg"),
                .string("cups"),
                .string("no_coffee"),
                .string("evidence_ref"),
                .string("local_result_id"),
                .string("quick_coffee_id"),
                .string("record_status"),
                .string("is_estimated")
            ])
        ]
    }

    private func makeSleepEntry(
        id: String,
        spaceId: String = "health-synth",
        wakeDate: String,
        sleepHours: Double? = nil,
        sleepMinutes: Int? = nil,
        bedtime: String? = nil,
        timezone: PackageValue? = .string("Asia/Shanghai"),
        status: String = "已确认",
        phase: String = "done",
        recordStatus: String? = nil,
        isEstimated: Bool? = nil,
        observedAt: String = "2026-12-26T04:34:00Z"
    ) -> [String: PackageValue] {
        var values: [String: PackageValue] = [
            "wake_date": .string(wakeDate)
        ]
        if let sleepHours {
            values["sleep_hours"] = numericPackageValue(sleepHours)
        }
        if let sleepMinutes {
            values["sleep_minutes"] = .int(Int64(sleepMinutes))
        }
        if let bedtime {
            values["bedtime"] = .string(bedtime)
        }
        if let timezone {
            values["timezone"] = timezone
        }
        if let recordStatus {
            values["record_status"] = .string(recordStatus)
        }
        if let isEstimated {
            values["is_estimated"] = .bool(isEstimated)
        }
        return [
            "id": .string(id),
            "space_id": .string(spaceId),
            "category_key": .string("sleep"),
            "title": .string("次日睡眠 \(wakeDate)"),
            "status": .string(status),
            "phase": .string(phase),
            "values": .object(values),
            "created": .string(observedAt),
            "updated": .string(observedAt),
            "fingerprint": .string(spaceSHA256Hex("sleep|\(id)|\(wakeDate)")),
            "observed_at": .string(observedAt)
        ]
    }

    private func makeDietEntry(
        id: String,
        spaceId: String = "health-synth",
        title: String,
        recordDate: String,
        recordTime: String? = nil,
        timezone: PackageValue? = .string("Asia/Shanghai"),
        caffeineMg: Int? = nil,
        cups: Int? = nil,
        noCoffee: Bool? = nil,
        evidenceRef: String? = nil,
        status: String = "已确认",
        phase: String = "doing",
        recordStatus: String? = nil,
        isEstimated: Bool? = nil,
        observedAt: String = "2026-12-26T04:34:00Z"
    ) -> [String: PackageValue] {
        var values: [String: PackageValue] = [
            "record_date": .string(recordDate)
        ]
        if let recordTime {
            values["record_time"] = .string(recordTime)
        }
        if let timezone {
            values["timezone"] = timezone
        }
        if let caffeineMg {
            values["caffeine_mg"] = .int(Int64(caffeineMg))
        }
        if let cups {
            values["cups"] = .int(Int64(cups))
        }
        if let noCoffee {
            values["no_coffee"] = .bool(noCoffee)
        }
        if let evidenceRef {
            values["evidence_ref"] = .string(evidenceRef)
        }
        if let recordStatus {
            values["record_status"] = .string(recordStatus)
        }
        if let isEstimated {
            values["is_estimated"] = .bool(isEstimated)
        }
        return [
            "id": .string(id),
            "space_id": .string(spaceId),
            "category_key": .string("meal_drink"),
            "title": .string(title),
            "status": .string(status),
            "phase": .string(phase),
            "values": .object(values),
            "created": .string(observedAt),
            "updated": .string(observedAt),
            "fingerprint": .string(spaceSHA256Hex("diet|\(id)|\(recordDate)")),
            "observed_at": .string(observedAt)
        ]
    }

    @MainActor
    private func evaluateStore(_ store: SQLiteTimelineStore, at date: Date? = nil) throws -> ExperimentComparisonSnapshot {
        let vm = ExperimentViewModel(
            store: store,
            clock: ExperimentFixedClock(date: try date ?? makeDate(2026, 12, 26, 12, 34), timeZone: tz)
        )
        XCTAssertTrue(vm.reload())
        return vm.snapshot
    }

    // MARK: - Slice 0: Missing next-day sleep must be excluded, NEVER treated as 0 hours

    @MainActor
    func testSlice0_MissingNextDaySleepIsExcludedNotZeroHours() throws {
        let storeURL = tempDir.appendingPathComponent("slice0-green.sqlite")
        let pkg = try makeHealthPackage(
            categories: [defaultSleepCategory()],
            entries: [
                makeSleepEntry(id: "slp-18", wakeDate: "2026-12-18", sleepHours: 6.0),
                makeSleepEntry(id: "slp-19", wakeDate: "2026-12-19", sleepHours: 7.0),
                makeSleepEntry(id: "slp-20", wakeDate: "2026-12-20", sleepHours: 8.0)
                // 2026-12-21 wake-up sleep intentionally missing
            ]
        )

        let daysAndHours: [(Int, Int)] = [(17, 15), (18, 16), (19, 14), (20, 15)]
        for (day, hour) in daysAndHours {
            let s = try SQLiteTimelineStore(
                storageURL: storeURL,
                clock: ExperimentFixedClock(date: try makeDate(2026, 12, day, hour, 0), timeZone: tz)
            )
            _ = try s.recordQuickCoffee(requestId: "green-coffee-\(day)", caffeineMg: 120)
        }

        let store = try SQLiteTimelineStore(
            storageURL: storeURL,
            clock: ExperimentFixedClock(date: try makeDate(2026, 12, 26, 12, 34), timeZone: tz)
        )
        _ = try store.applyPackage(pkg)

        let snapshot = try evaluateStore(store)
        XCTAssertEqual(snapshot.lateCoffeeGroup.dayCount, 3)
        XCTAssertEqual(try XCTUnwrap(snapshot.lateCoffeeGroup.meanSleepHours), 7.0, accuracy: 0.0001)
        XCTAssertTrue(
            snapshot.excludedDays.contains {
                $0.day == EventCalendarDay(year: 2026, month: 12, day: 20) && $0.reason == .missingNextDaySleep
            }
        )
    }

    // MARK: - AC1: 6, 7, 8 vs 7, 8, 9 -> means 7.0 h vs 8.0 h, diff -1.0 h, both sides' provenance intact

    @MainActor
    func testAC1_TwoThreeDayGroupsComputeExactMeansAndDifferenceWithBothProvenances() throws {
        let storeURL = tempDir.appendingPathComponent("ac1-six-days.sqlite")

        // Late coffee days: Dec 17 (15:00 local note coffee), Dec 18 (14:30 quick coffee), Dec 19 (16:15 imported diet)
        // Next-day wake-up sleep: Dec 18 = 6h, Dec 19 = 7h, Dec 20 = 8h -> mean = 7.0h
        // Explicit no-coffee days: Dec 20 (local caffeine-free), Dec 21 (imported no_coffee), Dec 22 (local caffeine-free)
        // Next-day wake-up sleep: Dec 21 = 7h, Dec 22 = 8h, Dec 23 = 9h -> mean = 8.0h
        // Difference: 7.0 - 8.0 = -1.0h
        let dec17Store = try SQLiteTimelineStore(
            storageURL: storeURL,
            clock: ExperimentFixedClock(date: try makeDate(2026, 12, 17, 15, 0), timeZone: tz)
        )
        let cap = try dec17Store.saveCapture(
            rawText: "下午三点喝了一杯冰美式",
            requestId: "ac1-note-17",
            occurrence: .instant(try makeDate(2026, 12, 17, 15, 0))
        )
        let added = try dec17Store.addLocalResults(
            entryId: cap.entry.id,
            drafts: [LocalResultDraft(kind: .coffee(cups: 1))],
            requestId: "ac1-res-17"
        )
        _ = try dec17Store.confirmLocalResults(
            entryId: cap.entry.id,
            items: [LocalResultGuard(try XCTUnwrap(added.results.first))],
            requestId: "ac1-cfm-17"
        )

        let dec18Store = try SQLiteTimelineStore(
            storageURL: storeURL,
            clock: ExperimentFixedClock(date: try makeDate(2026, 12, 18, 14, 30), timeZone: tz)
        )
        _ = try dec18Store.recordQuickCoffee(requestId: "ac1-quick-18", caffeineMg: 120)

        let store = try SQLiteTimelineStore(
            storageURL: storeURL,
            clock: ExperimentFixedClock(date: try makeDate(2026, 12, 26, 12, 34), timeZone: tz)
        )
        _ = try store.setExperimentCaffeineFreeDay(EventCalendarDay(year: 2026, month: 12, day: 20), note: "全天喝温水")
        _ = try store.setExperimentCaffeineFreeDay(EventCalendarDay(year: 2026, month: 12, day: 22), note: "无咖啡日")

        let pkg = try makeHealthPackage(
            categories: [defaultSleepCategory(), defaultDietCategory()],
            entries: [
                makeDietEntry(id: "diet-19", title: "冷萃咖啡", recordDate: "2026-12-19", recordTime: "16:15", caffeineMg: 150, phase: "done"),
                makeDietEntry(id: "diet-21-free", title: "全天无咖啡", recordDate: "2026-12-21", noCoffee: true, phase: "doing"),
                makeSleepEntry(id: "slp-18", wakeDate: "2026-12-18", sleepHours: 6.0, bedtime: "23:40"),
                makeSleepEntry(id: "slp-19", wakeDate: "2026-12-19", sleepHours: 7.0, bedtime: "23:10"),
                makeSleepEntry(id: "slp-20", wakeDate: "2026-12-20", sleepHours: 8.0, bedtime: "22:50"),
                makeSleepEntry(id: "slp-21", wakeDate: "2026-12-21", sleepHours: 7.0, bedtime: "23:00"),
                makeSleepEntry(id: "slp-22", wakeDate: "2026-12-22", sleepHours: 8.0, bedtime: "22:45"),
                makeSleepEntry(id: "slp-23", wakeDate: "2026-12-23", sleepHours: 9.0, bedtime: "22:30")
            ]
        )
        _ = try store.applyPackage(pkg)

        let snapshot = try evaluateStore(store)
        XCTAssertTrue(snapshot.isHealthAuthorized)
        XCTAssertTrue(snapshot.hasSufficientSample)
        XCTAssertEqual(snapshot.lateCoffeeGroup.dayCount, 3)
        XCTAssertEqual(snapshot.explicitNoCoffeeGroup.dayCount, 3)
        XCTAssertEqual(try XCTUnwrap(snapshot.lateCoffeeGroup.meanSleepHours), 7.0, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(snapshot.explicitNoCoffeeGroup.meanSleepHours), 8.0, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(snapshot.sleepDifferenceHours), -1.0, accuracy: 0.0001)
        XCTAssertEqual(snapshot.formattedDifferenceText, "-1.0 小时")
        XCTAssertTrue(snapshot.sampleStatusMessage.contains("不代表因果结论"))

        // Verify both sides' provenance on Dec 17 paired day
        let dec17Paired = try XCTUnwrap(snapshot.lateCoffeeGroup.pairedDays.first { $0.day == EventCalendarDay(year: 2026, month: 12, day: 17) })
        XCTAssertEqual(dec17Paired.wakeDay, EventCalendarDay(year: 2026, month: 12, day: 18))
        XCTAssertEqual(dec17Paired.linkedLocalEntryId, cap.entry.id)
        XCTAssertEqual(dec17Paired.sleepRecord.provenance.entryId, "slp-18")
        XCTAssertEqual(dec17Paired.sleepRecord.durationHours, 6.0, accuracy: 0.0001)
    }

    // MARK: - AC1 Boundary: 14:00 inclusive vs 13:59 early coffee

    @MainActor
    func testAC1_FourteenHundredInclusiveBoundaryAnd1359Excluded() throws {
        let storeURL = tempDir.appendingPathComponent("ac1-boundary.sqlite")
        let pkg = try makeHealthPackage(
            categories: [defaultSleepCategory(), defaultDietCategory()],
            entries: [
                makeDietEntry(id: "diet-1359", title: "午后美式 13:59", recordDate: "2026-12-10", recordTime: "13:59", caffeineMg: 100),
                makeDietEntry(id: "diet-1400", title: "下午美式 14:00", recordDate: "2026-12-11", recordTime: "14:00", caffeineMg: 100),
                makeSleepEntry(id: "slp-11", wakeDate: "2026-12-11", sleepHours: 7.5),
                makeSleepEntry(id: "slp-12", wakeDate: "2026-12-12", sleepHours: 6.5)
            ]
        )
        let store = try SQLiteTimelineStore(
            storageURL: storeURL,
            clock: ExperimentFixedClock(date: try makeDate(2026, 12, 26, 12, 34), timeZone: tz)
        )
        _ = try store.applyPackage(pkg)

        let snapshot = try evaluateStore(store)
        XCTAssertEqual(snapshot.lateCoffeeGroup.dayCount, 1)
        XCTAssertEqual(snapshot.lateCoffeeGroup.pairedDays.first?.day, EventCalendarDay(year: 2026, month: 12, day: 11))
        XCTAssertTrue(
            snapshot.excludedDays.contains {
                $0.day == EventCalendarDay(year: 2026, month: 12, day: 10) && $0.reason == .earlyCoffeeOnly
            },
            "13:59 must NOT be placed in lateCoffeeGroup; it must be listed as earlyCoffeeOnly"
        )
    }

    // MARK: - AC2: Exclusions (cancelled, estimated, missingTime, unknownTZ, missingSleep) & < 3 guard

    @MainActor
    func testAC2_ExclusionsListedWithExactReasonsAndInsufficientSampleSuppressesConclusion() throws {
        let storeURL = tempDir.appendingPathComponent("ac2-exclusions.sqlite")
        let store = try SQLiteTimelineStore(
            storageURL: storeURL,
            clock: ExperimentFixedClock(date: try makeDate(2026, 12, 26, 12, 34), timeZone: tz)
        )

        // Local date-only coffee note (missing specific time!)
        let capDateOnly = try store.saveCapture(
            rawText: "喝了一杯拿铁但忘了几点",
            requestId: "ac2-dateonly",
            occurrence: .dateOnly(EventCalendarDay(year: 2026, month: 12, day: 14))
        )
        let resDateOnly = try store.addLocalResults(
            entryId: capDateOnly.entry.id,
            drafts: [LocalResultDraft(kind: .coffee(cups: 1))],
            requestId: "ac2-dateonly-res"
        )
        _ = try store.confirmLocalResults(
            entryId: capDateOnly.entry.id,
            items: [LocalResultGuard(try XCTUnwrap(resDateOnly.results.first))],
            requestId: "ac2-dateonly-cfm"
        )

        // Only 2 valid late-coffee days + 2 valid no-coffee days (< 3 in each -> NO difference/conclusion!)
        _ = try store.setExperimentCaffeineFreeDay(EventCalendarDay(year: 2026, month: 12, day: 20))
        _ = try store.setExperimentCaffeineFreeDay(EventCalendarDay(year: 2026, month: 12, day: 21))

        let pkg = try makeHealthPackage(
            categories: [defaultSleepCategory(), defaultDietCategory()],
            entries: [
                // 2 valid late coffee days
                makeDietEntry(id: "d-ok-1", title: "冰美式", recordDate: "2026-12-10", recordTime: "15:00", caffeineMg: 120),
                makeDietEntry(id: "d-ok-2", title: "浓缩", recordDate: "2026-12-11", recordTime: "16:00", caffeineMg: 90),
                // Cancelled diet entry on Dec 12
                makeDietEntry(id: "d-cancel", title: "误记拿铁", recordDate: "2026-12-12", recordTime: "15:30", caffeineMg: 80, status: "已取消", phase: "cancelled"),
                // Estimated diet entry on Dec 13
                makeDietEntry(id: "d-est", title: "估算咖啡", recordDate: "2026-12-13", recordTime: "15:00", caffeineMg: 100, status: "估算", phase: "done", isEstimated: true),
                // Unknown timezone on Dec 15
                makeDietEntry(id: "d-tz", title: "航班咖啡", recordDate: "2026-12-15", recordTime: "15:00", timezone: .string("unknown"), caffeineMg: 100),
                // Late coffee on Dec 16 with missing next-day sleep (Dec 17 sleep absent)
                makeDietEntry(id: "d-nosleep", title: "晚间美式", recordDate: "2026-12-16", recordTime: "17:00", caffeineMg: 130),
                // Valid sleep for wake days 11, 12, 13, 14, 15, 16, 21, 22 (17 missing; 24 has no diet on 23 -> unknown!)
                makeSleepEntry(id: "s-11", wakeDate: "2026-12-11", sleepHours: 6.5),
                makeSleepEntry(id: "s-12", wakeDate: "2026-12-12", sleepHours: 7.5),
                makeSleepEntry(id: "s-13", wakeDate: "2026-12-13", sleepHours: 7.0),
                makeSleepEntry(id: "s-14", wakeDate: "2026-12-14", sleepHours: 7.0),
                makeSleepEntry(id: "s-15", wakeDate: "2026-12-15", sleepHours: 7.0),
                makeSleepEntry(id: "s-16", wakeDate: "2026-12-16", sleepHours: 7.0),
                makeSleepEntry(id: "s-21", wakeDate: "2026-12-21", sleepHours: 8.0),
                makeSleepEntry(id: "s-22", wakeDate: "2026-12-22", sleepHours: 8.5),
                // Dec 24 wake sleep -> Dec 23 has NO coffee and NO explicit no-coffee record!
                makeSleepEntry(id: "s-24", wakeDate: "2026-12-24", sleepHours: 9.0)
            ]
        )
        _ = try store.applyPackage(pkg)

        let snapshot = try evaluateStore(store)
        XCTAssertEqual(snapshot.lateCoffeeGroup.dayCount, 2)
        XCTAssertEqual(snapshot.explicitNoCoffeeGroup.dayCount, 2, "Day 2026-12-23 without explicit no-coffee record MUST stay unknown, NEVER treated as control group")
        XCTAssertEqual(snapshot.unknownDietDayCount, 1)
        XCTAssertFalse(snapshot.hasSufficientSample)
        XCTAssertNil(snapshot.sleepDifferenceHours, "Difference must be nil when either group has < 3 paired days")
        XCTAssertNil(snapshot.formattedDifferenceText)
        XCTAssertTrue(snapshot.sampleStatusMessage.contains("样本不足"))

        func hasExclusion(_ day: Int, _ reason: ExperimentExclusionReason) -> Bool {
            snapshot.excludedDays.contains {
                $0.day == EventCalendarDay(year: 2026, month: 12, day: day) && $0.reason == reason
            }
        }
        XCTAssertTrue(hasExclusion(12, .cancelled))
        XCTAssertTrue(hasExclusion(13, .estimated))
        XCTAssertTrue(hasExclusion(14, .missingTime))
        XCTAssertTrue(hasExclusion(15, .unknownTimeZone))
        XCTAssertTrue(hasExclusion(16, .missingNextDaySleep))
    }

    // MARK: - AC3: Deduplication via evidence link + un-deduplicatable conflict excluded + revoke health access = zero residual

    @MainActor
    func testAC3_DeduplicationAmbiguousConflictAndRevokeHealthAccessLeavesZeroResidualAcrossColdRestart() throws {
        let storeURL = tempDir.appendingPathComponent("ac3-dedup-revoke.sqlite")

        // Dec 17: Quick coffee at 15:00 + imported diet with matching evidence_ref -> counts ONCE (deduplicated!)
        let dec17Store = try SQLiteTimelineStore(
            storageURL: storeURL,
            clock: ExperimentFixedClock(date: try makeDate(2026, 12, 17, 15, 0), timeZone: tz)
        )
        let qc17 = try dec17Store.recordQuickCoffee(requestId: "qc-17", caffeineMg: nil).log

        // Dec 18: Quick coffee at 15:30 + imported diet WITHOUT evidence link -> ambiguous duplicate -> EXCLUDED!
        let dec18Store = try SQLiteTimelineStore(
            storageURL: storeURL,
            clock: ExperimentFixedClock(date: try makeDate(2026, 12, 18, 15, 30), timeZone: tz)
        )
        let qc18 = try dec18Store.recordQuickCoffee(requestId: "qc-18", caffeineMg: nil).log

        // Dec 19: Quick coffee at 14:15 + UNDONE quick coffee at 16:00 (undone must be ignored!)
        let dec19Store = try SQLiteTimelineStore(
            storageURL: storeURL,
            clock: ExperimentFixedClock(date: try makeDate(2026, 12, 19, 14, 15), timeZone: tz)
        )
        _ = try dec19Store.recordQuickCoffee(requestId: "qc-19-ok", caffeineMg: 110)
        let undoneLog = try dec19Store.recordQuickCoffee(requestId: "qc-19-undo", caffeineMg: 90).log
        _ = try dec19Store.undoQuickCoffee(id: undoneLog.id)

        let store = try SQLiteTimelineStore(
            storageURL: storeURL,
            clock: ExperimentFixedClock(date: try makeDate(2026, 12, 26, 12, 34), timeZone: tz)
        )
        _ = try store.setExperimentCaffeineFreeDay(EventCalendarDay(year: 2026, month: 12, day: 20))
        _ = try store.setExperimentCaffeineFreeDay(EventCalendarDay(year: 2026, month: 12, day: 21))
        _ = try store.setExperimentCaffeineFreeDay(EventCalendarDay(year: 2026, month: 12, day: 22))

        let pkg = try makeHealthPackage(
            categories: [defaultSleepCategory(), defaultDietCategory()],
            entries: [
                // Matches qc17 via explicit evidence_ref!
                makeDietEntry(
                    id: "diet-17-linked",
                    title: "冰美式（已回写）",
                    recordDate: "2026-12-17",
                    recordTime: "15:00",
                    caffeineMg: 120,
                    evidenceRef: "quick_coffee:\(qc17.id.uuidString)",
                    phase: "done"
                ),
                // Unlinked diet entry on Dec 18 (conflicts with qc18!)
                makeDietEntry(
                    id: "diet-18-unlinked",
                    title: "拿铁（未关联）",
                    recordDate: "2026-12-18",
                    recordTime: "15:30",
                    caffeineMg: 95,
                    phase: "doing"
                ),
                makeSleepEntry(id: "s-18", wakeDate: "2026-12-18", sleepHours: 6.0),
                makeSleepEntry(id: "s-19", wakeDate: "2026-12-19", sleepHours: 7.0),
                makeSleepEntry(id: "s-20", wakeDate: "2026-12-20", sleepHours: 8.0),
                makeSleepEntry(id: "s-21", wakeDate: "2026-12-21", sleepHours: 7.0),
                makeSleepEntry(id: "s-22", wakeDate: "2026-12-22", sleepHours: 8.0),
                makeSleepEntry(id: "s-23", wakeDate: "2026-12-23", sleepHours: 9.0)
            ]
        )
        _ = try store.applyPackage(pkg)

        let vm = ExperimentViewModel(
            store: store,
            clock: ExperimentFixedClock(date: try makeDate(2026, 12, 26, 12, 34), timeZone: tz)
        )
        XCTAssertTrue(vm.reload())

        // Dec 17 deduplicated into 1 single event with BOTH origins & separate units (1 杯 · 120 mg)
        let dec17 = try XCTUnwrap(vm.snapshot.lateCoffeeGroup.pairedDays.first { $0.day == EventCalendarDay(year: 2026, month: 12, day: 17) })
        XCTAssertEqual(dec17.coffeeEvents.count, 1, "Same-cup local + imported linked via evidence_ref must count ONCE")
        XCTAssertTrue(dec17.coffeeEvents[0].isDeduplicatedAcrossSources)
        XCTAssertEqual(dec17.coffeeEvents[0].origins.count, 2)
        XCTAssertEqual(dec17.coffeeEvents[0].cups, 1)
        XCTAssertEqual(dec17.coffeeEvents[0].caffeineMg, 120)

        // Dec 18 excluded due to ambiguous unlinked duplicate sources!
        XCTAssertTrue(
            vm.snapshot.excludedDays.contains {
                $0.day == EventCalendarDay(year: 2026, month: 12, day: 18) && $0.reason == .ambiguousDuplicateSource
            }
        )
        XCTAssertEqual(vm.snapshot.lateCoffeeGroup.dayCount, 2)

        // Now explicitly link qc18 -> diet-18-unlinked via persisted evidence link!
        XCTAssertTrue(vm.linkCoffeeEvidence(
            localKind: .quickCoffee,
            localId: qc18.id,
            sourceId: pkg.sourceId,
            sourceEntryId: "diet-18-unlinked"
        ))
        XCTAssertEqual(vm.snapshot.lateCoffeeGroup.dayCount, 3, "Once explicitly linked, Dec 18 joins lateCoffeeGroup cleanly without double counting")
        XCTAssertEqual(try XCTUnwrap(vm.snapshot.lateCoffeeGroup.meanSleepHours), 7.0, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(vm.snapshot.explicitNoCoffeeGroup.meanSleepHours), 8.0, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(vm.snapshot.sleepDifferenceHours), -1.0, accuracy: 0.0001)

        // AC3: Revoke health access -> IMMEDIATELY zero chart, zero means, zero diff, zero paired summary!
        XCTAssertTrue(vm.revokeAllHealthAccess())
        XCTAssertFalse(vm.snapshot.isHealthAuthorized)
        XCTAssertEqual(vm.snapshot.lateCoffeeGroup.dayCount, 0)
        XCTAssertEqual(vm.snapshot.explicitNoCoffeeGroup.dayCount, 0)
        XCTAssertNil(vm.snapshot.lateCoffeeGroup.meanSleepHours)
        XCTAssertNil(vm.snapshot.explicitNoCoffeeGroup.meanSleepHours)
        XCTAssertNil(vm.snapshot.sleepDifferenceHours)
        XCTAssertTrue(vm.snapshot.allPairedDays.isEmpty)
        XCTAssertTrue(vm.snapshot.excludedDays.isEmpty)

        // Cold restart verification: reopen fresh store + fresh ViewModel -> still ZERO residual!
        let coldStore = try SQLiteTimelineStore(
            storageURL: storeURL,
            clock: ExperimentFixedClock(date: try makeDate(2026, 12, 26, 12, 35), timeZone: tz)
        )
        let coldVM = ExperimentViewModel(
            store: coldStore,
            clock: ExperimentFixedClock(date: try makeDate(2026, 12, 26, 12, 35), timeZone: tz)
        )
        XCTAssertTrue(coldVM.reload())
        XCTAssertFalse(coldVM.snapshot.isHealthAuthorized)
        XCTAssertTrue(coldVM.snapshot.allPairedDays.isEmpty)
        XCTAssertNil(coldVM.snapshot.sleepDifferenceHours)
        // Evidence link was cleanly detached upon revokeSource (local coffee records remain untouched)
        let detachedLinks = try coldStore.fetchExperimentCoffeeEvidenceLinks()
        XCTAssertEqual(detachedLinks.count, 1)
        XCTAssertEqual(detachedLinks.first?.state, .detached)
        XCTAssertNil(detachedLinks.first?.sourceId)
    }

    // MARK: - Units Separation: cups (`杯`) vs mg (`mg`) vs sleep hours (`小时`)

    @MainActor
    func testUnitsSeparation_CupsMilligramsAndSleepMinutesToHoursNeverConflated() throws {
        let storeURL = tempDir.appendingPathComponent("units-separation.sqlite")

        let dec10Store = try SQLiteTimelineStore(
            storageURL: storeURL,
            clock: ExperimentFixedClock(date: try makeDate(2026, 12, 10, 15, 0), timeZone: tz)
        )
        // Local PA-05 coffee note: 2 cups, NO mg!
        let cap = try dec10Store.saveCapture(
            rawText: "下午喝了两杯美式",
            requestId: "unit-note",
            occurrence: .instant(try makeDate(2026, 12, 10, 15, 0))
        )
        let added = try dec10Store.addLocalResults(
            entryId: cap.entry.id,
            drafts: [LocalResultDraft(kind: .coffee(cups: 2))],
            requestId: "unit-res"
        )
        _ = try dec10Store.confirmLocalResults(
            entryId: cap.entry.id,
            items: [LocalResultGuard(try XCTUnwrap(added.results.first))],
            requestId: "unit-cfm"
        )

        let pkg = try makeHealthPackage(
            categories: [defaultSleepCategory(), defaultDietCategory()],
            entries: [
                // Imported diet with mg ONLY (180 mg, no cups!)
                makeDietEntry(id: "d-mg-only", title: "冷萃浓缩", recordDate: "2026-12-11", recordTime: "14:30", caffeineMg: 180),
                // Sleep recorded in minutes (450 min = 7.5 hours)
                makeSleepEntry(id: "s-min-11", wakeDate: "2026-12-11", sleepMinutes: 450),
                makeSleepEntry(id: "s-hr-12", wakeDate: "2026-12-12", sleepHours: 6.5)
            ]
        )
        _ = try dec10Store.applyPackage(pkg)

        let snapshot = try evaluateStore(dec10Store)
        let dec10 = try XCTUnwrap(snapshot.lateCoffeeGroup.pairedDays.first { $0.day == EventCalendarDay(year: 2026, month: 12, day: 10) })
        XCTAssertEqual(dec10.coffeeEvents[0].cups, 2)
        XCTAssertNil(dec10.coffeeEvents[0].caffeineMg, "Local cups must NEVER invent mg")
        XCTAssertEqual(dec10.coffeeEvents[0].formattedMeasurementText, "2 杯（未记录 mg）")
        XCTAssertEqual(dec10.sleepRecord.durationHours, 7.5, accuracy: 0.0001)
        XCTAssertEqual(dec10.sleepRecord.rawDurationMinutes, 450)
        XCTAssertEqual(dec10.sleepRecord.formattedAuditDurationText, "7.5 小时（原值 450 分钟）")

        let dec11 = try XCTUnwrap(snapshot.lateCoffeeGroup.pairedDays.first { $0.day == EventCalendarDay(year: 2026, month: 12, day: 11) })
        XCTAssertNil(dec11.coffeeEvents[0].cups, "Imported mg must NEVER invent cups")
        XCTAssertEqual(dec11.coffeeEvents[0].caffeineMg, 180)
        XCTAssertEqual(dec11.coffeeEvents[0].formattedMeasurementText, "180 mg（未记录杯数）")
    }

    // MARK: - Free-Exploration Counterexample: Cross-Year Boundary, doing/done, & PA-21 Privacy Round-Trip

    @MainActor
    func testFreeExploration_CrossYearBoundaryDoingAndDoneAndPrivacyRoundTrip() throws {
        let storeURL = tempDir.appendingPathComponent("free-explore-crossyear.sqlite")
        let dec31Store = try SQLiteTimelineStore(
            storageURL: storeURL,
            clock: ExperimentFixedClock(date: try makeDate(2026, 12, 31, 14, 0), timeZone: tz)
        )
        let qc31 = try dec31Store.recordQuickCoffee(requestId: "nye-coffee", caffeineMg: 140).log
        _ = try dec31Store.setExperimentCaffeineFreeDay(EventCalendarDay(year: 2027, month: 1, day: 1), note: "元旦无咖啡")

        let pkg = try makeHealthPackage(
            observedAt: "2027-01-03T04:00:00Z",
            categories: [defaultSleepCategory(), defaultDietCategory()],
            entries: [
                // phase = "doing" (饮食已确认) AND phase = "done" (已回写) BOTH accepted!
                makeDietEntry(id: "d-nye", title: "跨年美式", recordDate: "2026-12-31", recordTime: "14:00", caffeineMg: 140, phase: "doing", observedAt: "2027-01-03T04:00:00Z"),
                makeSleepEntry(id: "s-nyd", wakeDate: "2027-01-01", sleepHours: 6.5, phase: "doing", observedAt: "2027-01-03T04:00:00Z"),
                makeSleepEntry(id: "s-jan2", wakeDate: "2027-01-02", sleepHours: 8.5, phase: "done", observedAt: "2027-01-03T04:00:00Z")
            ]
        )
        _ = try dec31Store.applyPackage(pkg)
        _ = try dec31Store.linkExperimentCoffeeEvidence(
            localKind: .quickCoffee,
            localId: qc31.id,
            sourceId: pkg.sourceId,
            sourceEntryId: "d-nye"
        )

        let snapshot = try evaluateStore(dec31Store, at: try makeDate(2027, 1, 3, 12, 0))
        // 2026-12-31 late coffee paired cleanly across year boundary with 2027-01-01 wake-up sleep!
        let nyePaired = try XCTUnwrap(snapshot.lateCoffeeGroup.pairedDays.first)
        XCTAssertEqual(nyePaired.day, EventCalendarDay(year: 2026, month: 12, day: 31))
        XCTAssertEqual(nyePaired.wakeDay, EventCalendarDay(year: 2027, month: 1, day: 1))
        XCTAssertEqual(nyePaired.sleepRecord.durationHours, 6.5, accuracy: 0.0001)
        XCTAssertEqual(nyePaired.sleepRecord.phase, "doing")

        let nydFree = try XCTUnwrap(snapshot.explicitNoCoffeeGroup.pairedDays.first)
        XCTAssertEqual(nydFree.day, EventCalendarDay(year: 2027, month: 1, day: 1))
        XCTAssertEqual(nydFree.wakeDay, EventCalendarDay(year: 2027, month: 1, day: 2))
        XCTAssertEqual(nydFree.sleepRecord.durationHours, 8.5, accuracy: 0.0001)

        // PA-21 privacy completeness gate: zero unregistered tables, export includes own experiment prefs, excludes imported body!
        let inventory = try dec31Store.fetchPrivacyInventory(shareQueue: nil)
        XCTAssertFalse(inventory.hasUnregisteredTables)
        let exportPayload = try dec31Store.encodePersonalArchiveExportJSON()
        XCTAssertEqual(exportPayload.archive.experimentPreferences.caffeineFreeDays.count, 1)
        XCTAssertEqual(exportPayload.archive.experimentPreferences.caffeineFreeDays.first?.day, "2027-01-01")
        XCTAssertEqual(exportPayload.archive.experimentPreferences.coffeeEvidenceLinks.count, 1)
        let rawJSON = String(decoding: exportPayload.data, as: UTF8.self)
        XCTAssertFalse(rawJSON.contains("跨年美式"), "Imported external diet title must NEVER leak into personal export")

        // Selective deletion: importedSourcesAndCaches wipes imported health space, detaches coffee link, preserves own caffeine-free day!
        _ = try dec31Store.confirmDeletion(scope: .importedSourcesAndCaches, shareQueue: nil)
        XCTAssertEqual(try dec31Store.fetchExperimentHealthSources().count, 0)
        XCTAssertEqual(try dec31Store.fetchExperimentCaffeineFreeDays().count, 1)
        XCTAssertEqual(try dec31Store.fetchExperimentCoffeeEvidenceLinks().first?.state, .detached)

        // Full deletion: allLocalData clears everything including experiment tables!
        _ = try dec31Store.confirmDeletion(scope: .allLocalData, shareQueue: nil)
        XCTAssertEqual(try dec31Store.fetchExperimentCaffeineFreeDays().count, 0)
        XCTAssertEqual(try dec31Store.fetchExperimentCoffeeEvidenceLinks().count, 0)
    }

    // MARK: - Review Fixes (RED -> GREEN): Same-Cup Multi-Imported Dedup & Date/TZ Edge Cases

    @MainActor
    func testReviewFix_ImportedDoingAndDoneSameEvidenceRefDeduplicatesToOneCup() throws {
        let storeURL = tempDir.appendingPathComponent("review-fix-dedup.sqlite")

        // Day 2026-12-18: local quick coffee + TWO imported diet entries (doing + done) referencing that same cup
        let dec18Store = try SQLiteTimelineStore(
            storageURL: storeURL,
            clock: ExperimentFixedClock(date: try makeDate(2026, 12, 18, 15, 0), timeZone: tz)
        )
        let qc18 = try dec18Store.recordQuickCoffee(requestId: "rf-qc-18", caffeineMg: nil).log

        // Day 2026-12-19: local quick coffee + persisted link to doing entry + done entry sharing evidence_ref
        let dec19Store = try SQLiteTimelineStore(
            storageURL: storeURL,
            clock: ExperimentFixedClock(date: try makeDate(2026, 12, 19, 16, 0), timeZone: tz)
        )
        let qc19 = try dec19Store.recordQuickCoffee(requestId: "rf-qc-19", caffeineMg: nil).log

        let store = try SQLiteTimelineStore(
            storageURL: storeURL,
            clock: ExperimentFixedClock(date: try makeDate(2026, 12, 26, 12, 34), timeZone: tz)
        )

        let pkg = try makeHealthPackage(
            categories: [defaultSleepCategory(), defaultDietCategory()],
            entries: [
                // (a) Day 2026-12-17: NO local record; doing confirmation + done writeback share evidence_ref -> MUST be 1 cup!
                makeDietEntry(
                    id: "diet-17-doing",
                    title: "冰美式（饮食确认）",
                    recordDate: "2026-12-17",
                    recordTime: "15:00",
                    caffeineMg: 120,
                    cups: 1,
                    evidenceRef: "diet-cup-17",
                    phase: "doing"
                ),
                makeDietEntry(
                    id: "diet-17-done",
                    title: "冰美式（已回写）",
                    recordDate: "2026-12-17",
                    recordTime: "15:00",
                    caffeineMg: 120,
                    cups: 1,
                    evidenceRef: "diet-cup-17",
                    phase: "done"
                ),
                // (b1) Day 2026-12-18: local qc18 + TWO imported entries both referencing quick_coffee:<qc18.id> -> MUST be 1 cup!
                makeDietEntry(
                    id: "diet-18-doing",
                    title: "冷萃（饮食确认）",
                    recordDate: "2026-12-18",
                    recordTime: "15:00",
                    caffeineMg: 135,
                    evidenceRef: "quick_coffee:\(qc18.id.uuidString)",
                    phase: "doing"
                ),
                makeDietEntry(
                    id: "diet-18-done",
                    title: "冷萃（已回写）",
                    recordDate: "2026-12-18",
                    recordTime: "15:00",
                    caffeineMg: 135,
                    evidenceRef: "quick_coffee:\(qc18.id.uuidString)",
                    phase: "done"
                ),
                // (b2) Day 2026-12-19: local qc19 persisted-linked to doing entry, while done entry shares evidence_ref -> MUST be 1 cup!
                makeDietEntry(
                    id: "diet-19-doing",
                    title: "澳白（饮食确认）",
                    recordDate: "2026-12-19",
                    recordTime: "16:00",
                    caffeineMg: 110,
                    evidenceRef: "diet-cup-19",
                    phase: "doing"
                ),
                makeDietEntry(
                    id: "diet-19-done",
                    title: "澳白（已回写）",
                    recordDate: "2026-12-19",
                    recordTime: "16:00",
                    caffeineMg: 110,
                    evidenceRef: "diet-cup-19",
                    phase: "done"
                ),
                makeSleepEntry(id: "s-18", wakeDate: "2026-12-18", sleepHours: 6.0),
                makeSleepEntry(id: "s-19", wakeDate: "2026-12-19", sleepHours: 7.0),
                makeSleepEntry(id: "s-20", wakeDate: "2026-12-20", sleepHours: 8.0)
            ]
        )
        _ = try store.applyPackage(pkg)
        _ = try store.linkExperimentCoffeeEvidence(
            localKind: .quickCoffee,
            localId: qc19.id,
            sourceId: pkg.sourceId,
            sourceEntryId: "diet-19-doing"
        )

        let snapshot = try evaluateStore(store)
        XCTAssertEqual(snapshot.lateCoffeeGroup.dayCount, 3)

        // (a) Imported-only doing + done sharing evidence_ref -> 1 deduplicated cup preferring done
        let dec17 = try XCTUnwrap(snapshot.lateCoffeeGroup.pairedDays.first { $0.day == EventCalendarDay(year: 2026, month: 12, day: 17) })
        XCTAssertEqual(dec17.coffeeEvents.count, 1, "Two imported diet entries (doing + done) sharing evidence_ref must deduplicate to 1 cup")
        XCTAssertTrue(dec17.coffeeEvents[0].isDeduplicatedAcrossSources)
        XCTAssertEqual(dec17.coffeeEvents[0].title, "冰美式（已回写）", "Deduplicated imported cup must prefer done over doing")
        XCTAssertEqual(dec17.coffeeEvents[0].origins.count, 2, "Both doing and done provenance origins must be preserved")
        XCTAssertEqual(dec17.coffeeEvents[0].cups, 1)
        XCTAssertEqual(dec17.coffeeEvents[0].caffeineMg, 120)

        // (b1) Local + doing + done via evidence_ref -> 1 deduplicated cup with 3 origins preferring done
        let dec18 = try XCTUnwrap(snapshot.lateCoffeeGroup.pairedDays.first { $0.day == EventCalendarDay(year: 2026, month: 12, day: 18) })
        XCTAssertEqual(dec18.coffeeEvents.count, 1, "Local coffee + two imported diet entries (doing + done) referencing same cup must deduplicate to 1 cup")
        XCTAssertTrue(dec18.coffeeEvents[0].isDeduplicatedAcrossSources)
        XCTAssertEqual(dec18.coffeeEvents[0].title, "冷萃（已回写）")
        XCTAssertEqual(dec18.coffeeEvents[0].origins.count, 3)
        XCTAssertEqual(dec18.coffeeEvents[0].cups, 1)
        XCTAssertEqual(dec18.coffeeEvents[0].caffeineMg, 135)

        // (b2) Local + persisted-linked doing + shared-ref done -> 1 deduplicated cup with 3 origins preferring done
        let dec19 = try XCTUnwrap(snapshot.lateCoffeeGroup.pairedDays.first { $0.day == EventCalendarDay(year: 2026, month: 12, day: 19) })
        XCTAssertEqual(dec19.coffeeEvents.count, 1, "Local coffee linked to doing + done sharing evidence_ref must deduplicate to 1 cup")
        XCTAssertTrue(dec19.coffeeEvents[0].isDeduplicatedAcrossSources)
        XCTAssertEqual(dec19.coffeeEvents[0].title, "澳白（已回写）")
        XCTAssertEqual(dec19.coffeeEvents[0].origins.count, 3)
    }

    @MainActor
    func testReviewFix_DietOccurredAtWithExplicitTimeZoneAndSleepWakeTimeExtraction() throws {
        let storeURL = tempDir.appendingPathComponent("review-fix-tz-waketime.sqlite")
        let store = try SQLiteTimelineStore(
            storageURL: storeURL,
            clock: ExperimentFixedClock(date: try makeDate(2026, 12, 26, 12, 34), timeZone: tz)
        )

        // Diet entry omits record_date/date; occurred_at is 2026-12-18T00:30:00Z with timezone America/New_York (UTC-5)
        // -> local day MUST be 2026-12-17, local time 19:30 (prevents UTC midnight split!).
        let dietNoRecordDate: [String: PackageValue] = [
            "id": .string("diet-ny-iso"),
            "space_id": .string("health-synth"),
            "category_key": .string("meal_drink"),
            "title": .string("纽约晚间浓缩"),
            "status": .string("已确认"),
            "phase": .string("done"),
            "values": .object([
                "occurred_at": .string("2026-12-18T00:30:00Z"),
                "timezone": .string("America/New_York"),
                "caffeine_mg": .int(100)
            ]),
            "created": .string("2026-12-26T04:34:00Z"),
            "updated": .string("2026-12-26T04:34:00Z"),
            "fingerprint": .string(spaceSHA256Hex("diet|diet-ny-iso")),
            "observed_at": .string("2026-12-26T04:34:00Z")
        ]

        // Sleep entry omits wake_date/record_date/date; provides ONLY wake_time = 2026-12-18T12:15:00Z with America/New_York
        // -> wake day MUST resolve to 2026-12-18!
        let sleepWakeTimeOnly: [String: PackageValue] = [
            "id": .string("slp-waketime-18"),
            "space_id": .string("health-synth"),
            "category_key": .string("sleep"),
            "title": .string("纽约次日睡眠"),
            "status": .string("已确认"),
            "phase": .string("done"),
            "values": .object([
                "wake_time": .string("2026-12-18T12:15:00Z"),
                "sleep_hours": .double(6.5),
                "timezone": .string("America/New_York")
            ]),
            "created": .string("2026-12-26T04:34:00Z"),
            "updated": .string("2026-12-26T04:34:00Z"),
            "fingerprint": .string(spaceSHA256Hex("sleep|slp-waketime-18")),
            "observed_at": .string("2026-12-26T04:34:00Z")
        ]

        let sleepCat: [String: PackageValue] = [
            "space_id": .string("health-synth"),
            "category_key": .string("sleep"),
            "category_name": .string("睡眠"),
            "kind": .string("business"),
            "fields": .array([.string("wake_time"), .string("sleep_hours"), .string("timezone")])
        ]
        let dietCat: [String: PackageValue] = [
            "space_id": .string("health-synth"),
            "category_key": .string("meal_drink"),
            "category_name": .string("饮食"),
            "kind": .string("business"),
            "fields": .array([.string("occurred_at"), .string("timezone"), .string("caffeine_mg")])
        ]

        let pkg = try makeHealthPackage(
            categories: [sleepCat, dietCat],
            entries: [dietNoRecordDate, sleepWakeTimeOnly]
        )
        _ = try store.applyPackage(pkg)

        let snapshot = try evaluateStore(store)
        XCTAssertEqual(snapshot.lateCoffeeGroup.dayCount, 1, "Occurred_at in explicit America/New_York must map to local day 2026-12-17 and pair with wake_time sleep on 2026-12-18")
        let paired = try XCTUnwrap(snapshot.lateCoffeeGroup.pairedDays.first)
        XCTAssertEqual(paired.day, EventCalendarDay(year: 2026, month: 12, day: 17))
        XCTAssertEqual(paired.wakeDay, EventCalendarDay(year: 2026, month: 12, day: 18))
        XCTAssertEqual(paired.coffeeEvents.first?.localTimeText, "19:30")
        XCTAssertEqual(paired.coffeeEvents.first?.timeZoneId, "America/New_York")
        XCTAssertEqual(paired.sleepRecord.durationHours, 6.5, accuracy: 0.0001)
    }
}
