import XCTest
import PersonalCore

private final class AssetsMutableClock: TimelineClock, @unchecked Sendable {
    private let lock = NSLock()
    private var currentDate: Date
    private let timeZone: TimeZone

    init(date: Date, timeZone: TimeZone) {
        self.currentDate = date
        self.timeZone = timeZone
    }

    func now() -> Date {
        lock.withLock { currentDate }
    }

    func currentTimeZone() -> TimeZone { timeZone }

    func setNow(_ date: Date) {
        lock.withLock { currentDate = date }
    }
}

final class DeviceRepairTests: XCTestCase {
    private var tempDir: URL!
    private var shanghaiTZ: TimeZone!
    private var fixedDate: Date!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("personal-pa18-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        shanghaiTZ = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        fixedDate = try makeLocalDate(2026, 12, 26, 12, 34)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    private func makeLocalDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) throws -> Date {
        var comps = DateComponents()
        comps.calendar = Calendar(identifier: .gregorian)
        comps.timeZone = shanghaiTZ
        comps.year = year
        comps.month = month
        comps.day = day
        comps.hour = hour
        comps.minute = minute
        return try XCTUnwrap(comps.date)
    }

    private func makeStore(
        fileName: String = "personal-pa18.sqlite",
        clock: AssetsMutableClock,
        faultInjector: WriteFaultInjector = WriteFaultInjector()
    ) throws -> SQLiteTimelineStore {
        try SQLiteTimelineStore(
            storageURL: tempDir.appendingPathComponent(fileName),
            clock: clock,
            faultInjector: faultInjector
        )
    }

    struct SynthDeviceSpec {
        let id: String
        let title: String
        let status: String
        let model: String
        let serial: String
        let startDate: String?
        let retiredDate: String?
    }

    private func makeDevicePackage(
        sourceInstance: String = "spaces-mcp/0.8.0/tech-synth",
        spaceId: String = "tech",
        spaceName: String = "数码科技",
        observedAt: String = "2026-12-26T04:34:00Z",
        devices: [SynthDeviceSpec]
    ) throws -> SpacePackage {
        var entriesJSON: [PackageValue] = []
        var fpEntryValues: [PackageValue] = []
        var fieldSet: Set<String> = ["model", "serial"]

        for spec in devices.sorted(by: { $0.id < $1.id }) {
            var values: [String: PackageValue] = [
                "model": .string(spec.model),
                "serial": .string(spec.serial)
            ]
            if let start = spec.startDate {
                values["purchased_on"] = .string(start)
                fieldSet.insert("purchased_on")
            }
            if let retired = spec.retiredDate {
                values["retired_date"] = .string(retired)
                fieldSet.insert("retired_date")
            }
            let fp = spaceSHA256Hex("device|\(spec.id)|\(spec.title)|\(spec.status)|\(spec.serial)")
            entriesJSON.append(.object([
                "id": .string(spec.id),
                "space_id": .string(spaceId),
                "category_key": .string("device"),
                "title": .string(spec.title),
                "status": .string(spec.status),
                "phase": .string("doing"),
                "values": .object(values),
                "created": .string(observedAt),
                "updated": .string(observedAt),
                "fingerprint": .string(fp),
                "observed_at": .string(observedAt)
            ]))
            fpEntryValues.append(.object([
                "category_key": .string("device"),
                "created": .string(observedAt),
                "fingerprint": .string(fp),
                "id": .string(spec.id),
                "phase": .string("doing"),
                "space_id": .string(spaceId),
                "status": .string(spec.status),
                "title": .string(spec.title),
                "updated": .string(observedAt),
                "values": .object(values)
            ]))
        }

        let fpPayload = PackageValue.object([
            "entry_count": .int(Int64(devices.count)),
            "entries": .array(fpEntryValues),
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
                "categories": .array([
                    .object([
                        "space_id": .string(spaceId),
                        "category_key": .string("device"),
                        "category_name": .string("数码设备"),
                        "kind": .string("business"),
                        "fields": .array(fieldSet.sorted().map { .string($0) })
                    ])
                ])
            ]),
            "entry_count": .int(Int64(devices.count)),
            "content_fingerprint": .string(contentFP),
            "entries": .array(entriesJSON)
        ])

        return try SpacePackageValidator.parse(Data(root.canonicalJSONString().utf8))
    }

    // MARK: - AC1 (First Behavioral RED -> GREEN): Two identically-named devices keep repair strictly on selected ID

    @MainActor
    func testAC1_IdenticalModelDevicesShowRepairOnlyOnSelectedDevice() throws {
        let clock = AssetsMutableClock(date: fixedDate, timeZone: shanghaiTZ)
        let store = try makeStore(clock: clock)

        let pkg = try makeDevicePackage(devices: [
            SynthDeviceSpec(
                id: "dev-mbp-a",
                title: "MacBook Pro 14",
                status: "在用",
                model: "MacBook Pro 14 M4",
                serial: "SN-WORK-A01",
                startDate: "2025-12-26",
                retiredDate: nil
            ),
            SynthDeviceSpec(
                id: "dev-mbp-b",
                title: "MacBook Pro 14",
                status: "在用",
                model: "MacBook Pro 14 M4",
                serial: "SN-HOME-B02",
                startDate: "2026-06-01",
                retiredDate: nil
            )
        ])
        _ = try store.applyPackage(pkg)

        let vm = DevicesViewModel(store: store, clock: clock)
        let initial = vm.reload()
        XCTAssertEqual(initial.devices.count, 2)

        let idA = DeviceSourceIdentity(sourceId: pkg.sourceId, sourceEntryId: "dev-mbp-a")
        let idB = DeviceSourceIdentity(sourceId: pkg.sourceId, sourceEntryId: "dev-mbp-b")

        // Initiate repair strictly on dev-mbp-a
        let receipt = vm.startRepair(
            for: idA,
            repairNote: "键盘回车键偶发失灵，送官方售后检测",
            nextStep: "等售后给出报价后决定是否更换顶壳"
        )
        XCTAssertNotNil(receipt)

        let afterRepair = vm.reload()
        let deviceA = try XCTUnwrap(afterRepair.device(identity: idA))
        let deviceB = try XCTUnwrap(afterRepair.device(identity: idB))

        XCTAssertEqual(deviceA.repairs.count, 1, "Selected device dev-mbp-a must show its repair")
        XCTAssertEqual(deviceA.repairs.first?.matter.title, "键盘回车键偶发失灵，送官方售后检测")
        XCTAssertEqual(
            deviceB.repairs.count,
            0,
            "Second identically-named device dev-mbp-b must NEVER inherit dev-mbp-a's repair"
        )
        // Read-only imported device status must NEVER be mutated
        XCTAssertEqual(deviceA.sourceStatus, "在用")
        XCTAssertEqual(deviceB.sourceStatus, "在用")
    }

    // MARK: - AC2: Waiting-for-reply does not nag before due; completing pickup stops reminders, preserves history & leaves read-only status untouched

    @MainActor
    func testAC2_WaitingForReplyQuietBeforeDueAndPickupCompletionStopsRemindersWithoutMutatingReadOnlyDevice() throws {
        let clock = AssetsMutableClock(date: fixedDate, timeZone: shanghaiTZ)
        let store = try makeStore(clock: clock)

        let pkg = try makeDevicePackage(devices: [
            SynthDeviceSpec(
                id: "dev-mbp-a",
                title: "MacBook Pro 14",
                status: "在用",
                model: "MacBook Pro 14 M4",
                serial: "SN-WORK-A01",
                startDate: "2025-12-26",
                retiredDate: nil
            )
        ])
        _ = try store.applyPackage(pkg)

        let devicesVM = DevicesViewModel(store: store, clock: clock)
        let matterVM = MatterViewModel(store: store, clock: clock)
        let idA = DeviceSourceIdentity(sourceId: pkg.sourceId, sourceEntryId: "dev-mbp-a")

        let receipt = try XCTUnwrap(devicesVM.startRepair(
            for: idA,
            repairNote: "电池鼓包送检并等待报价",
            nextStep: "确认检测结果与取机时间"
        ))

        // Transition to waiting-for-reply due in 3 days (2026-12-29 12:34)
        let deadline = try makeLocalDate(2026, 12, 29, 12, 34)
        _ = matterVM.loadMatters()
        let waitingMatter = try XCTUnwrap(matterVM.setWaiting(
            matterId: receipt.matter.id,
            waitingOn: "授权服务中心",
            triggerAt: deadline,
            nextStep: "收到报价后决定维修并取回"
        ))
        XCTAssertEqual(waitingMatter.state, .waitingForReply)

        // Before deadline: must NOT appear actionable / due-now
        let beforeDeadline = try makeLocalDate(2026, 12, 28, 10, 0)
        XCTAssertTrue(try store.fetchActionableMatters(at: beforeDeadline).isEmpty, "Waiting repair must NOT nag before deadline")
        XCTAssertFalse(waitingMatter.isActionable(at: beforeDeadline))

        // At deadline: becomes actionable
        XCTAssertEqual(try store.fetchActionableMatters(at: deadline).map(\.id), [waitingMatter.id])

        // Complete pickup -> stops reminders forever, preserves history, leaves read-only device status untouched!
        let completed = try XCTUnwrap(matterVM.complete(
            matterId: waitingMatter.id,
            note: "已更换电池并取回验收正常"
        ))
        XCTAssertEqual(completed.state, .done)
        XCTAssertNil(completed.triggerAt)

        // Even far in the future, completed repair never re-triggers
        let farFuture = try makeLocalDate(2027, 1, 15, 9, 0)
        XCTAssertTrue(try store.fetchActionableMatters(at: farFuture).isEmpty, "Completed repair must stop all reminders")

        // Verify repair history preserved (promoted -> waiting_set -> completed)
        let history = try store.fetchMatterHistory(matterId: completed.id)
        XCTAssertEqual(history.map(\.kind), [.promoted, .waitingSet, .completed])
        XCTAssertEqual(history.last?.detail, "已更换电池并取回验收正常")

        // Verify read-only imported device status is STILL "在用" in both snapshot and raw space_entries
        let snap = devicesVM.reload()
        let deviceA = try XCTUnwrap(snap.device(identity: idA))
        XCTAssertEqual(deviceA.sourceStatus, "在用")
        XCTAssertEqual(deviceA.activeRepairCount, 0)
        XCTAssertEqual(deviceA.closedRepairs.count, 1)
        let rawEntries = try store.fetchEntries(sourceId: pkg.sourceId)
        XCTAssertEqual(rawEntries.first?.status, "在用")
    }

    // MARK: - AC3: Revoking Space clears derived title, preserves own note across cold restart, NEVER auto-rebinds by model name

    @MainActor
    func testAC3_RevokeClearsDerivedTitlePreservesOwnNoteSurvivesRestartAndNeverAutoRebindsByName() throws {
        let clock = AssetsMutableClock(date: fixedDate, timeZone: shanghaiTZ)
        let storeFile = "ac3-revoke.sqlite"
        let store = try makeStore(fileName: storeFile, clock: clock)

        let secretDeviceTitle = "MacBook Pro 14 (机密资产编号-9941)"
        let pkg1 = try makeDevicePackage(
            sourceInstance: "spaces-mcp/0.8.0/tech-origin-1",
            spaceId: "tech",
            devices: [
                SynthDeviceSpec(
                    id: "dev-mbp-a",
                    title: secretDeviceTitle,
                    status: "在用",
                    model: "MacBook Pro 14 M4",
                    serial: "SN-REV-01",
                    startDate: "2025-11-01",
                    retiredDate: nil
                )
            ]
        )
        _ = try store.applyPackage(pkg1)

        let idA = DeviceSourceIdentity(sourceId: pkg1.sourceId, sourceEntryId: "dev-mbp-a")
        let ownerNote = "自己写下的维修备注：更换键盘后测试手感正常"
        let receipt = try store.startDeviceRepair(
            sourceId: idA.sourceId,
            sourceEntryId: idA.sourceEntryId,
            repairNote: ownerNote,
            nextStep: "取回后核对发票"
        )
        XCTAssertEqual(receipt.binding.derivedDeviceTitle, secretDeviceTitle)

        // Revoke the device Space source
        try store.revokeSource(id: pkg1.sourceId)

        // Immediately verify binding has cleared sourceId, sourceEntryId, AND derivedDeviceTitle
        let bindingsAfterRevoke = try store.fetchDeviceRepairBindings()
        XCTAssertEqual(bindingsAfterRevoke.count, 1)
        let revokedBinding = try XCTUnwrap(bindingsAfterRevoke.first)
        XCTAssertEqual(revokedBinding.state, .sourceRevoked)
        XCTAssertNil(revokedBinding.sourceId)
        XCTAssertNil(revokedBinding.sourceEntryId)
        XCTAssertNil(revokedBinding.derivedDeviceTitle, "Revocation must clear derived source title immediately")

        // Cold restart: reopen SQLite store from disk
        let reopenedStore = try makeStore(fileName: storeFile, clock: clock)
        let reopenedVM = DevicesViewModel(store: reopenedStore, clock: clock)
        let snapAfterRestart = reopenedVM.reload()

        XCTAssertTrue(snapAfterRestart.devices.isEmpty)
        XCTAssertEqual(snapAfterRestart.detachedRepairs.count, 1)
        let preserved = try XCTUnwrap(snapAfterRestart.detachedRepairs.first)
        XCTAssertEqual(preserved.matter.title, ownerNote, "Owner's own written repair text must survive revocation & cold restart")
        XCTAssertNil(preserved.binding.derivedDeviceTitle)
        XCTAssertFalse(preserved.matter.title.contains(secretDeviceTitle))
        XCTAssertFalse(preserved.matter.nextStep.contains(secretDeviceTitle))

        // Re-import a DIFFERENT source containing a device with the EXACT SAME title & even same entry_id!
        let pkg2 = try makeDevicePackage(
            sourceInstance: "spaces-mcp/0.8.0/tech-origin-2",
            spaceId: "tech",
            devices: [
                SynthDeviceSpec(
                    id: "dev-mbp-a",
                    title: secretDeviceTitle,
                    status: "在用",
                    model: "MacBook Pro 14 M4",
                    serial: "SN-NEW-02",
                    startDate: "2026-10-01",
                    retiredDate: nil
                )
            ]
        )
        _ = try reopenedStore.applyPackage(pkg2)

        let snapAfterReimport = reopenedVM.reload()
        XCTAssertEqual(snapAfterReimport.devices.count, 1)
        let reimportedDevice = try XCTUnwrap(snapAfterReimport.devices.first)
        XCTAssertEqual(
            reimportedDevice.repairs.count,
            0,
            "Re-importing a same-name device after revocation must NEVER auto-rebind old repair"
        )
        XCTAssertEqual(snapAfterReimport.detachedRepairs.count, 1, "Old repair stays cleanly detached")
    }

    // MARK: - AC6: Manual start & retire dates, half-open local companion days, retired exclusion & cold restart

    @MainActor
    func testAC6_ManualStartAndRetireDatesCompanionDaysRetiredExclusionAndColdRestart() throws {
        let clock = AssetsMutableClock(date: fixedDate, timeZone: shanghaiTZ) // 2026-12-26
        let storeFile = "ac6-dates.sqlite"
        let store = try makeStore(fileName: storeFile, clock: clock)

        let pkg = try makeDevicePackage(devices: [
            SynthDeviceSpec(
                id: "dev-phone-1",
                title: "iPhone 15 Pro",
                status: "在用",
                model: "iPhone 15 Pro 256G",
                serial: "SN-IP-01",
                startDate: nil,
                retiredDate: nil
            ),
            SynthDeviceSpec(
                id: "dev-tablet-2",
                title: "iPad mini 6",
                status: "在用",
                model: "iPad mini 6 Wi-Fi",
                serial: "SN-PAD-02",
                startDate: "2025-12-26",
                retiredDate: nil
            )
        ])
        _ = try store.applyPackage(pkg)

        let vm = DevicesViewModel(store: store, clock: clock)
        let phoneId = DeviceSourceIdentity(sourceId: pkg.sourceId, sourceEntryId: "dev-phone-1")
        let tabletId = DeviceSourceIdentity(sourceId: pkg.sourceId, sourceEntryId: "dev-tablet-2")

        // Before manual dates: tablet uses imported purchased_on (2025-12-26 -> 2026-12-26 = 365 days), phone has nil
        let initial = vm.reload()
        XCTAssertEqual(initial.activeDeviceCount, 2)
        XCTAssertEqual(initial.retiredDeviceCount, 0)
        XCTAssertNil(initial.device(identity: phoneId)?.companionDays)
        XCTAssertEqual(initial.device(identity: tabletId)?.companionDays, 365)

        // Start a repair on phone before retiring so we prove repair history survives retirement
        let repairReceipt = try XCTUnwrap(vm.startRepair(
            for: phoneId,
            repairNote: "更换屏幕贴膜与充电口清灰",
            nextStep: "取回检查接口接触"
        ))
        let matterVM = MatterViewModel(store: store, clock: clock)
        _ = matterVM.loadMatters()
        _ = try XCTUnwrap(matterVM.complete(matterId: repairReceipt.matter.id, note: "清灰完成已取回"))

        // Reject inverted dates (retiredDay < startDay)
        XCTAssertThrowsError(
            try store.setDeviceLifecycleDates(
                sourceId: phoneId.sourceId,
                sourceEntryId: phoneId.sourceEntryId,
                startDay: EventCalendarDay(year: 2026, month: 5, day: 10),
                retiredDay: EventCalendarDay(year: 2026, month: 5, day: 9)
            )
        ) { error in
            XCTAssertEqual(error as? TimelineStoreError, .invalidDeviceAsset("停用日期不能早于启用日期"))
        }

        // Enter valid manual start & retire dates: [2024-01-01, 2026-11-30)
        let startDay = EventCalendarDay(year: 2024, month: 1, day: 1)
        let retiredDay = EventCalendarDay(year: 2026, month: 11, day: 30)
        let expectedDays = startDay.days(until: retiredDay) // 2024 leap (366) + 2025 (365) + 2026 Jan..Nov29 (333) = 1064
        XCTAssertEqual(expectedDays, 1064)

        let saved = vm.saveLifecycleDates(for: phoneId, startDay: startDay, retiredDay: retiredDay)
        XCTAssertNotNil(saved)

        let afterRetire = vm.reload()
        XCTAssertEqual(afterRetire.activeDeviceCount, 1, "Retired device must be excluded from active device count")
        XCTAssertEqual(afterRetire.retiredDeviceCount, 1)
        let retiredPhone = try XCTUnwrap(afterRetire.device(identity: phoneId))
        XCTAssertTrue(retiredPhone.isRetired)
        XCTAssertEqual(retiredPhone.companionDays, 1064)
        XCTAssertEqual(retiredPhone.repairs.count, 1, "Repair history must be preserved after retirement")
        XCTAssertEqual(retiredPhone.sourceStatus, "在用", "Read-only source status must not be mutated")

        // Advance clock by 30 days & cold restart -> historical companion days stays frozen at 1064!
        clock.setNow(try makeLocalDate(2027, 1, 25, 12, 34))
        let reopenedStore = try makeStore(fileName: storeFile, clock: clock)
        let reopenedVM = DevicesViewModel(store: reopenedStore, clock: clock)
        let afterRestart = reopenedVM.reload()

        XCTAssertEqual(afterRestart.activeDeviceCount, 1)
        XCTAssertEqual(afterRestart.retiredDeviceCount, 1)
        let phoneAfterRestart = try XCTUnwrap(afterRestart.device(identity: phoneId))
        XCTAssertEqual(phoneAfterRestart.companionDays, 1064, "Retired historical companion days must stay frozen across cold restart")
        XCTAssertEqual(phoneAfterRestart.repairs.count, 1)
        // Active tablet advances by 30 days (365 + 30 = 395)
        XCTAssertEqual(afterRestart.device(identity: tabletId)?.companionDays, 395)
    }

    // MARK: - Rollback (Unbind) & PA-21 Privacy Round-Trip

    @MainActor
    func testUnbindKeepsOwnMatterIntactAndPrivacyExportExcludesExternalDeviceTitle() throws {
        let clock = AssetsMutableClock(date: fixedDate, timeZone: shanghaiTZ)
        let store = try makeStore(clock: clock)

        let secretTitle = "Studio Display (外源绝密标题-8821)"
        let pkg = try makeDevicePackage(devices: [
            SynthDeviceSpec(
                id: "dev-disp-1",
                title: secretTitle,
                status: "在用",
                model: "Studio Display 27",
                serial: "SN-DISP-01",
                startDate: "2025-01-01",
                retiredDate: nil
            )
        ])
        _ = try store.applyPackage(pkg)

        let dispId = DeviceSourceIdentity(sourceId: pkg.sourceId, sourceEntryId: "dev-disp-1")
        let receipt = try store.startDeviceRepair(
            sourceId: dispId.sourceId,
            sourceEntryId: dispId.sourceEntryId,
            repairNote: "支架阻尼偏松送检",
            nextStep: "取回后检查支架角度"
        )
        _ = try store.setDeviceLifecycleDates(
            sourceId: dispId.sourceId,
            sourceEntryId: dispId.sourceEntryId,
            startDay: EventCalendarDay(year: 2025, month: 1, day: 15),
            retiredDay: nil
        )

        // PA-21 export while bound: MUST include binding metadata + lifecycle dates, NEVER external device title!
        let exportURL = tempDir.appendingPathComponent("pa18-privacy-export.json")
        _ = try store.exportPersonalArchive(to: exportURL)
        let rawExport = try String(contentsOf: exportURL, encoding: .utf8)
        XCTAssertFalse(rawExport.contains(secretTitle), "Export must NEVER leak derived external device title")
        let decoded = try JSONDecoder().decode(PersonalArchiveExport.self, from: Data(rawExport.utf8))
        XCTAssertEqual(decoded.deviceAssets.repairBindings.count, 1)
        XCTAssertEqual(decoded.deviceAssets.lifecycleDates.count, 1)
        XCTAssertEqual(decoded.deviceAssets.lifecycleDates.first?.startDay, "2025-01-15")

        // Rollback action: unbind detaches link while keeping owner's Matter completely intact
        let unbound = try store.unbindDeviceRepair(matterId: receipt.matter.id)
        XCTAssertEqual(unbound.state, .unbound)
        XCTAssertNil(unbound.sourceId)
        XCTAssertNil(unbound.sourceEntryId)
        XCTAssertNil(unbound.derivedDeviceTitle)

        let matterStillThere = try store.fetchMatter(id: receipt.matter.id)
        XCTAssertEqual(matterStillThere?.title, "支架阻尼偏松送检")

        // PA-21 selective deletion (.importedSourcesAndCaches) & full deletion (.allLocalData) with FK=ON
        _ = try store.confirmDeletion(scope: .importedSourcesAndCaches, shareQueue: nil)
        XCTAssertNotNil(try store.fetchMatter(id: receipt.matter.id), "Own matter survives imported-source wipe")
        XCTAssertTrue(
            try store.fetchDeviceLifecycleDates().isEmpty,
            "Device lifecycle dates referencing wiped external sources must be cleared on imported-source wipe"
        )

        _ = try store.confirmDeletion(scope: .allLocalData, shareQueue: nil)
        XCTAssertTrue(try store.fetchDeviceRepairBindings().isEmpty)
        XCTAssertTrue(try store.fetchDeviceLifecycleDates().isEmpty)
        XCTAssertTrue(try store.fetchMatters().isEmpty)
    }

    // MARK: - Review Fix 1: Atomic startDeviceRepair fault rollback, requestId replay idempotency, waitingOn validation

    func testStartUnbindAndDatesFaultRollbackAndCleanRetry() throws {
        let clock = AssetsMutableClock(date: fixedDate, timeZone: shanghaiTZ)
        let faultInjector = WriteFaultInjector()
        let store = try makeStore(fileName: "fault-rollback.sqlite", clock: clock, faultInjector: faultInjector)

        let pkg = try makeDevicePackage(devices: [
            SynthDeviceSpec(
                id: "dev-fault-1",
                title: "MacBook Pro 14",
                status: "在用",
                model: "MacBook Pro 14 M4",
                serial: "SN-FLT-01",
                startDate: "2025-12-26",
                retiredDate: nil
            )
        ])
        _ = try store.applyPackage(pkg)

        // 1. Fault during startDeviceRepair must roll back EVERY table (0 orphaned captures/results/matters/bindings)
        faultInjector.armNextFailure()
        XCTAssertThrowsError(
            try store.startDeviceRepair(
                sourceId: pkg.sourceId,
                sourceEntryId: "dev-fault-1",
                repairNote: "扬声器破音送检",
                nextStep: "确认检测报价",
                triggerAt: try makeLocalDate(2026, 12, 29, 12, 34),
                waitingOn: "授权服务中心",
                requestId: "req-atomic-1"
            )
        ) { error in
            guard case TimelineStoreError.diskWriteFailed = error else {
                XCTFail("Expected diskWriteFailed, got \(error)")
                return
            }
        }
        XCTAssertTrue(try store.fetchEntries().isEmpty, "Zero orphaned captures/events after startDeviceRepair fault")
        XCTAssertTrue(try store.fetchMatters().isEmpty, "Zero orphaned matters after startDeviceRepair fault")
        XCTAssertTrue(try store.fetchDeviceRepairBindings().isEmpty, "Zero orphaned bindings after startDeviceRepair fault")

        // Clean retry with the SAME requestId succeeds cleanly
        let receipt = try store.startDeviceRepair(
            sourceId: pkg.sourceId,
            sourceEntryId: "dev-fault-1",
            repairNote: "扬声器破音送检",
            nextStep: "确认检测报价",
            triggerAt: try makeLocalDate(2026, 12, 29, 12, 34),
            waitingOn: "授权服务中心",
            requestId: "req-atomic-1"
        )
        XCTAssertEqual(try store.fetchEntries().count, 1)
        XCTAssertEqual(try store.fetchMatters().count, 1)
        XCTAssertEqual(try store.fetchDeviceRepairBindings().count, 1)
        XCTAssertEqual(receipt.matter.state, .waitingForReply)
        XCTAssertEqual(receipt.binding.derivedDeviceTitle, "MacBook Pro 14")

        // 2. Fault during setDeviceLifecycleDates leaves zero rows, retry succeeds
        faultInjector.armNextFailure()
        XCTAssertThrowsError(
            try store.setDeviceLifecycleDates(
                sourceId: pkg.sourceId,
                sourceEntryId: "dev-fault-1",
                startDay: EventCalendarDay(year: 2025, month: 1, day: 10),
                retiredDay: nil
            )
        )
        XCTAssertTrue(try store.fetchDeviceLifecycleDates().isEmpty, "Zero lifecycle date rows after fault rollback")
        let savedDates = try store.setDeviceLifecycleDates(
            sourceId: pkg.sourceId,
            sourceEntryId: "dev-fault-1",
            startDay: EventCalendarDay(year: 2025, month: 1, day: 10),
            retiredDay: nil
        )
        XCTAssertEqual(savedDates.startDay, EventCalendarDay(year: 2025, month: 1, day: 10))

        // 3. Fault during unbindDeviceRepair keeps binding bound at revision 1, retry succeeds cleanly
        faultInjector.armNextFailure()
        XCTAssertThrowsError(try store.unbindDeviceRepair(matterId: receipt.matter.id))
        let stillBound = try XCTUnwrap(try store.fetchDeviceRepairBindings().first)
        XCTAssertEqual(stillBound.state, .bound)
        XCTAssertEqual(stillBound.revision, 1)

        let unbound = try store.unbindDeviceRepair(matterId: receipt.matter.id)
        XCTAssertEqual(unbound.state, .unbound)
        XCTAssertEqual(unbound.revision, 2)
        XCTAssertNil(unbound.derivedDeviceTitle)
    }

    func testStartDeviceRepairRequestIdReplayIdempotencyAndWaitingOnValidation() throws {
        let clock = AssetsMutableClock(date: fixedDate, timeZone: shanghaiTZ)
        let store = try makeStore(fileName: "replay-waiting.sqlite", clock: clock)

        let pkg = try makeDevicePackage(devices: [
            SynthDeviceSpec(
                id: "dev-rep-1",
                title: "iPad Pro 13",
                status: "在用",
                model: "iPad Pro 13 M4",
                serial: "SN-IPAD-01",
                startDate: "2025-05-01",
                retiredDate: nil
            )
        ])
        _ = try store.applyPackage(pkg)

        // Reject non-empty waitingOn when triggerAt == nil (zero orphaned rows)
        XCTAssertThrowsError(
            try store.startDeviceRepair(
                sourceId: pkg.sourceId,
                sourceEntryId: "dev-rep-1",
                repairNote: "屏幕边缘漏光检测",
                nextStep: "确认是否换机",
                triggerAt: nil,
                waitingOn: "授权服务中心",
                requestId: "req-invalid-wait"
            )
        ) { error in
            XCTAssertEqual(error as? TimelineStoreError, .invalidDeviceAsset("设置等回复时必须提供最迟约定时间"))
        }
        XCTAssertTrue(try store.fetchEntries().isEmpty)
        XCTAssertTrue(try store.fetchMatters().isEmpty)
        XCTAssertTrue(try store.fetchDeviceRepairBindings().isEmpty)

        // First call succeeds
        let first = try store.startDeviceRepair(
            sourceId: pkg.sourceId,
            sourceEntryId: "dev-rep-1",
            repairNote: "屏幕边缘漏光检测",
            nextStep: "确认是否换机",
            triggerAt: try makeLocalDate(2026, 12, 28, 18, 0),
            waitingOn: "授权服务中心",
            requestId: "req-idempotent-1"
        )
        // Replaying same requestId returns identical receipt and creates zero duplicates
        let replay = try store.startDeviceRepair(
            sourceId: pkg.sourceId,
            sourceEntryId: "dev-rep-1",
            repairNote: "屏幕边缘漏光检测",
            nextStep: "确认是否换机",
            triggerAt: try makeLocalDate(2026, 12, 28, 18, 0),
            waitingOn: "授权服务中心",
            requestId: "req-idempotent-1"
        )
        XCTAssertEqual(replay.binding.matterId, first.binding.matterId)
        XCTAssertEqual(replay.matter.id, first.matter.id)
        XCTAssertEqual(replay.entry.id, first.entry.id)
        XCTAssertEqual(replay.localResult.id, first.localResult.id)
        XCTAssertEqual(try store.fetchEntries().count, 1)
        XCTAssertEqual(try store.fetchMatters().count, 1)
        XCTAssertEqual(try store.fetchDeviceRepairBindings().count, 1)
    }

    // MARK: - Review Fix 2: applyPackage refresh removing bound device detaches repair & clears orphaned lifecycle dates

    @MainActor
    func testApplyPackageRefreshRemovingBoundDeviceDetachesRepairAndClearsDerivedTitle() throws {
        let clock = AssetsMutableClock(date: fixedDate, timeZone: shanghaiTZ)
        let store = try makeStore(fileName: "refresh-detach.sqlite", clock: clock)

        let secretTitle = "MacBook Pro 14 (旧包私密标题-4412)"
        let pkgV1 = try makeDevicePackage(
            sourceInstance: "spaces-mcp/0.8.0/tech-refresh",
            spaceId: "tech",
            observedAt: "2026-12-26T04:34:00Z",
            devices: [
                SynthDeviceSpec(
                    id: "dev-a",
                    title: secretTitle,
                    status: "在用",
                    model: "MacBook Pro 14 M4",
                    serial: "SN-RF-A",
                    startDate: "2025-10-01",
                    retiredDate: nil
                ),
                SynthDeviceSpec(
                    id: "dev-b",
                    title: "iPhone 16 Pro",
                    status: "在用",
                    model: "iPhone 16 Pro",
                    serial: "SN-RF-B",
                    startDate: "2026-01-01",
                    retiredDate: nil
                )
            ]
        )
        _ = try store.applyPackage(pkgV1)

        let ownerNote = "自己记录的维修内容：充电口接触不良"
        _ = try store.startDeviceRepair(
            sourceId: pkgV1.sourceId,
            sourceEntryId: "dev-a",
            repairNote: ownerNote,
            nextStep: "取回后复测充电",
            requestId: "req-refresh-1"
        )
        _ = try store.setDeviceLifecycleDates(
            sourceId: pkgV1.sourceId,
            sourceEntryId: "dev-a",
            startDay: EventCalendarDay(year: 2025, month: 10, day: 1),
            retiredDay: nil
        )
        _ = try store.setDeviceLifecycleDates(
            sourceId: pkgV1.sourceId,
            sourceEntryId: "dev-b",
            startDay: EventCalendarDay(year: 2026, month: 1, day: 1),
            retiredDay: nil
        )

        // Newer snapshot of the SAME source removes `dev-a` while keeping `dev-b`.
        let pkgV2 = try makeDevicePackage(
            sourceInstance: "spaces-mcp/0.8.0/tech-refresh",
            spaceId: "tech",
            observedAt: "2026-12-26T06:00:00Z",
            devices: [
                SynthDeviceSpec(
                    id: "dev-b",
                    title: "iPhone 16 Pro",
                    status: "在用",
                    model: "iPhone 16 Pro",
                    serial: "SN-RF-B",
                    startDate: "2026-01-01",
                    retiredDate: nil
                )
            ]
        )
        _ = try store.applyPackage(pkgV2)

        // Verify persisted binding detached cleanly with zero derived title
        let bindings = try store.fetchDeviceRepairBindings()
        XCTAssertEqual(bindings.count, 1)
        let detached = try XCTUnwrap(bindings.first)
        XCTAssertEqual(detached.state, .sourceRevoked)
        XCTAssertNil(detached.sourceId)
        XCTAssertNil(detached.sourceEntryId)
        XCTAssertNil(detached.derivedDeviceTitle)
        XCTAssertEqual(detached.revision, 2)

        // Orphaned lifecycle dates for removed `dev-a` deleted; surviving `dev-b` dates preserved
        let remainingDates = try store.fetchDeviceLifecycleDates()
        XCTAssertEqual(remainingDates.map(\.sourceEntryId), ["dev-b"])

        // Snapshot shows repair in `detachedRepairs`, accurate activeRepairCount, and zero leaked title
        let vm = DevicesViewModel(store: store, clock: clock)
        let snap = vm.reload()
        XCTAssertEqual(snap.devices.count, 1)
        XCTAssertEqual(snap.detachedRepairs.count, 1)
        XCTAssertEqual(snap.activeRepairCount, 1)
        XCTAssertEqual(snap.detachedRepairs.first?.matter.title, ownerNote)
        XCTAssertNil(snap.detachedRepairs.first?.binding.derivedDeviceTitle)

        // Defensive engine check: even if a stale `.bound` binding has no matching entry in `entries`,
        // `DeviceAssetsEngine.buildSnapshot` surfaces it in `detachedRepairs` with nil derived title.
        let matter = try XCTUnwrap(try store.fetchMatters().first)
        let syntheticStaleBinding = DeviceRepairBinding(
            matterId: matter.id,
            sourceId: "missing-src",
            sourceEntryId: "missing-entry",
            derivedDeviceTitle: "不应泄露的标题",
            state: .bound,
            revision: 1,
            createdAt: fixedDate,
            updatedAt: fixedDate
        )
        let defensiveSnap = DeviceAssetsEngine.buildSnapshot(
            sources: [],
            entries: [],
            bindings: [syntheticStaleBinding],
            lifecycleDates: [],
            matters: [matter],
            now: fixedDate,
            timeZone: shanghaiTZ
        )
        XCTAssertEqual(defensiveSnap.detachedRepairs.count, 1)
        XCTAssertEqual(defensiveSnap.activeRepairCount, 1)
        XCTAssertNil(defensiveSnap.detachedRepairs.first?.binding.derivedDeviceTitle)
        XCTAssertEqual(defensiveSnap.detachedRepairs.first?.binding.state, .sourceRevoked)
    }

    // MARK: - Review Fix 3: revokeSource lifecycle dates cleanup, existence check & .ownPersonalData wipe

    func testRevokeDeletesLifecycleDatesExistenceGuardAndOwnPersonalDataWipePreservesImportedSpaces() throws {
        let clock = AssetsMutableClock(date: fixedDate, timeZone: shanghaiTZ)
        let store = try makeStore(fileName: "lifecycle-privacy.sqlite", clock: clock)

        let pkg = try makeDevicePackage(devices: [
            SynthDeviceSpec(
                id: "dev-own-1",
                title: "Sony A7C II",
                status: "在用",
                model: "ILCE-7CM2",
                serial: "SN-SONY-01",
                startDate: "2025-03-01",
                retiredDate: nil
            )
        ])
        _ = try store.applyPackage(pkg)

        // Reject setting lifecycle dates on a nonexistent device entry
        XCTAssertThrowsError(
            try store.setDeviceLifecycleDates(
                sourceId: pkg.sourceId,
                sourceEntryId: "dev-does-not-exist",
                startDay: EventCalendarDay(year: 2025, month: 3, day: 1),
                retiredDay: nil
            )
        ) { error in
            XCTAssertEqual(error as? TimelineStoreError, .deviceNotFound)
        }

        _ = try store.startDeviceRepair(
            sourceId: pkg.sourceId,
            sourceEntryId: "dev-own-1",
            repairNote: "CMOS 清洁送检",
            requestId: "req-own-1"
        )
        _ = try store.setDeviceLifecycleDates(
            sourceId: pkg.sourceId,
            sourceEntryId: "dev-own-1",
            startDay: EventCalendarDay(year: 2025, month: 3, day: 1),
            retiredDay: nil
        )
        XCTAssertEqual(try store.fetchDeviceLifecycleDates().count, 1)

        // .ownPersonalData wipe clears device_repair_bindings & device_lifecycle_dates while keeping space_entries!
        _ = try store.confirmDeletion(scope: .ownPersonalData, shareQueue: nil)
        XCTAssertTrue(try store.fetchDeviceRepairBindings().isEmpty, ".ownPersonalData wipe must clear device_repair_bindings")
        XCTAssertTrue(try store.fetchDeviceLifecycleDates().isEmpty, ".ownPersonalData wipe must clear device_lifecycle_dates")
        XCTAssertTrue(try store.fetchMatters().isEmpty)
        XCTAssertEqual(try store.fetchDeviceSourceEntries().count, 1, ".ownPersonalData wipe must preserve imported space_entries")

        // Re-add lifecycle dates and revoke the source -> lifecycle dates must be deleted on revokeSource!
        _ = try store.setDeviceLifecycleDates(
            sourceId: pkg.sourceId,
            sourceEntryId: "dev-own-1",
            startDay: EventCalendarDay(year: 2025, month: 3, day: 1),
            retiredDay: nil
        )
        try store.revokeSource(id: pkg.sourceId)
        XCTAssertTrue(
            try store.fetchDeviceLifecycleDates().isEmpty,
            "revokeSource must delete device_lifecycle_dates referencing revoked source_id"
        )
        // Setting dates on a revoked source is rejected with deviceNotFound
        XCTAssertThrowsError(
            try store.setDeviceLifecycleDates(
                sourceId: pkg.sourceId,
                sourceEntryId: "dev-own-1",
                startDay: EventCalendarDay(year: 2025, month: 3, day: 1),
                retiredDay: nil
            )
        ) { error in
            XCTAssertEqual(error as? TimelineStoreError, .deviceNotFound)
        }
    }

    // MARK: - Review Fix 4: Strict calendar dates, future retiredDay, source "退役" status, and category scope

    @MainActor
    func testStrictDatesFutureRetiredDaySourceRetiredStatusAndStrictDeviceCategoryScope() throws {
        // Strict calendar date validation
        XCTAssertNil(EventCalendarDay(strictISOString: "2026-02-31"))
        XCTAssertNil(EventCalendarDay(strictISOString: "2025-02-29"))
        XCTAssertNotNil(EventCalendarDay(strictISOString: "2024-02-29"))
        XCTAssertEqual(DeviceAssetsEngine.relevantCategoryKeys, ["device"])

        let clock = AssetsMutableClock(date: fixedDate, timeZone: shanghaiTZ) // 2026-12-26
        let store = try makeStore(fileName: "strict-dates-status.sqlite", clock: clock)

        let pkg = try makeDevicePackage(devices: [
            SynthDeviceSpec(
                id: "dev-retired-status",
                title: "旧款 iPhone 12",
                status: "退役",
                model: "iPhone 12",
                serial: "SN-OLD-12",
                startDate: "2021-10-01",
                retiredDate: nil
            ),
            SynthDeviceSpec(
                id: "dev-future-retire",
                title: "测试设备（未来停用日）",
                status: "在用",
                model: "Test Pad",
                serial: "SN-FUT-01",
                startDate: "2026-12-20",
                retiredDate: "2027-01-10"
            ),
            SynthDeviceSpec(
                id: "dev-bad-date",
                title: "测试设备（非法导入日期）",
                status: "在用",
                model: "Test Watch",
                serial: "SN-BAD-01",
                startDate: "2026-02-31",
                retiredDate: nil
            )
        ])
        _ = try store.applyPackage(pkg)

        // Reject impossible manual date (2026-02-31) in store
        XCTAssertThrowsError(
            try store.setDeviceLifecycleDates(
                sourceId: pkg.sourceId,
                sourceEntryId: "dev-bad-date",
                startDay: EventCalendarDay(year: 2026, month: 2, day: 31),
                retiredDay: nil
            )
        ) { error in
            XCTAssertEqual(error as? TimelineStoreError, .invalidDeviceAsset("启用日期不是有效的公历日期"))
        }

        // Reject future manual retiredDay > today (2026-12-27 > 2026-12-26)
        XCTAssertThrowsError(
            try store.setDeviceLifecycleDates(
                sourceId: pkg.sourceId,
                sourceEntryId: "dev-future-retire",
                startDay: EventCalendarDay(year: 2026, month: 12, day: 20),
                retiredDay: EventCalendarDay(year: 2026, month: 12, day: 27)
            )
        ) { error in
            XCTAssertEqual(error as? TimelineStoreError, .invalidDeviceAsset("停用日期不能晚于今天（2026-12-26）"))
        }

        let vm = DevicesViewModel(store: store, clock: clock)
        let snap = vm.reload()

        // Source status == "退役" (without retired_date) MUST NOT count as active or be labeled "在用中"
        let retiredByStatus = try XCTUnwrap(snap.device(identity: DeviceSourceIdentity(sourceId: pkg.sourceId, sourceEntryId: "dev-retired-status")))
        XCTAssertTrue(retiredByStatus.isRetired)
        XCTAssertFalse(retiredByStatus.companionSummaryText.contains("在用"))
        XCTAssertEqual(snap.retiredDeviceCount, 1)
        XCTAssertEqual(snap.activeDeviceCount, 2)

        // Future imported retiredDay (2027-01-10 > today 2026-12-26) is clamped to today -> 6 days, not 21 days!
        let futureRetireDevice = try XCTUnwrap(snap.device(identity: DeviceSourceIdentity(sourceId: pkg.sourceId, sourceEntryId: "dev-future-retire")))
        XCTAssertFalse(futureRetireDevice.isRetired, "Future retiredDay must not mark device retired before that date")
        XCTAssertEqual(futureRetireDevice.companionDays, 6, "Future retiredDay must clamp to today [2026-12-20, 2026-12-26) = 6 days")

        // Impossible imported date "2026-02-31" is ignored cleanly
        let badDateDevice = try XCTUnwrap(snap.device(identity: DeviceSourceIdentity(sourceId: pkg.sourceId, sourceEntryId: "dev-bad-date")))
        XCTAssertNil(badDateDevice.startDay)
        XCTAssertNil(badDateDevice.companionDays)

        // Category scope: financial "asset" space must NOT be treated as a digital device space!
        let observedAt = "2026-12-26T04:34:00Z"
        let fp = spaceSHA256Hex("asset|fin-1")
        let entryObj = PackageValue.object([
            "category_key": .string("asset"),
            "created": .string(observedAt),
            "fingerprint": .string(fp),
            "id": .string("fin-1"),
            "phase": .string("doing"),
            "space_id": .string("finance-assets"),
            "status": .string("持有"),
            "title": .string("定期存款账户"),
            "updated": .string(observedAt),
            "values": .object(["currency": .string("CNY")])
        ])
        let fpPayload = PackageValue.object([
            "entry_count": .int(1),
            "entries": .array([entryObj]),
            "observed_at": .string(observedAt),
            "source_instance": .string("spaces-mcp/0.8.0/finance-asset"),
            "space_id": .string("finance-assets")
        ])
        let finRoot = PackageValue.object([
            "package_version": .int(1),
            "kind": .string(SpacePackage.expectedKind),
            "source_instance": .string("spaces-mcp/0.8.0/finance-asset"),
            "space": .object(["id": .string("finance-assets"), "name": .string("个人资产")]),
            "observed_at": .string(observedAt),
            "scope": .object([
                "complete": .bool(true),
                "categories": .array([
                    .object([
                        "space_id": .string("finance-assets"),
                        "category_key": .string("asset"),
                        "category_name": .string("金融资产"),
                        "kind": .string("business"),
                        "fields": .array([.string("currency")])
                    ])
                ])
            ]),
            "entry_count": .int(1),
            "content_fingerprint": .string(spaceSHA256Hex(fpPayload.canonicalJSONString())),
            "entries": .array([
                .object([
                    "id": .string("fin-1"),
                    "space_id": .string("finance-assets"),
                    "category_key": .string("asset"),
                    "title": .string("定期存款账户"),
                    "status": .string("持有"),
                    "phase": .string("doing"),
                    "values": .object(["currency": .string("CNY")]),
                    "created": .string(observedAt),
                    "updated": .string(observedAt),
                    "fingerprint": .string(fp),
                    "observed_at": .string(observedAt)
                ])
            ])
        ])
        let finPkg = try SpacePackageValidator.parse(Data(finRoot.canonicalJSONString().utf8))
        _ = try store.applyPackage(finPkg)
        XCTAssertEqual(try store.fetchDeviceSources().count, 1, "Financial 'asset' category must not be matched as a device source")
        XCTAssertEqual(try store.fetchDeviceSourceEntries().count, 3, "Financial 'asset' entries must not leak into device list")
    }

    // MARK: - Free-Exploration Counterexample: Leap-year & future-start companion days + different device family

    func testFreeExploration_LeapYearCompanionDaysAndFutureStartNeverNegative() throws {
        let leapStart = EventCalendarDay(year: 2024, month: 2, day: 28)
        let leapEnd = EventCalendarDay(year: 2024, month: 3, day: 1)
        XCTAssertEqual(
            DeviceAssetsEngine.companionDays(startDay: leapStart, retiredDay: leapEnd, today: leapEnd),
            2,
            "Leap year half-open [2024-02-28, 2024-03-01) must count 2 days (Feb 28 & Feb 29)"
        )

        let nonLeapStart = EventCalendarDay(year: 2025, month: 2, day: 28)
        let nonLeapEnd = EventCalendarDay(year: 2025, month: 3, day: 1)
        XCTAssertEqual(
            DeviceAssetsEngine.companionDays(startDay: nonLeapStart, retiredDay: nonLeapEnd, today: nonLeapEnd),
            1,
            "Non-leap year half-open [2025-02-28, 2025-03-01) must count 1 day (Feb 28)"
        )

        // Same-day retirement: half-open [d, d) = 0 days
        XCTAssertEqual(
            DeviceAssetsEngine.companionDays(startDay: leapStart, retiredDay: leapStart, today: leapEnd),
            0
        )

        // Future start day relative to today never produces a negative count
        let futureStart = EventCalendarDay(year: 2027, month: 1, day: 10)
        let today = EventCalendarDay(year: 2026, month: 12, day: 26)
        XCTAssertEqual(
            DeviceAssetsEngine.companionDays(startDay: futureStart, retiredDay: nil, today: today),
            0
        )
    }
}
