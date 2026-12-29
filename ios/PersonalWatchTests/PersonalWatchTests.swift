import XCTest
@testable import PersonalWatch

private struct WatchOSFixedClock: TimelineClock {
    let date: Date
    let timeZone: TimeZone
    func now() -> Date { date }
    func currentTimeZone() -> TimeZone { timeZone }
}

final class PersonalWatchTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("personal-watchos-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    @MainActor
    func testWatchOSNativeOutboxPersistRestoreAndAckClear() throws {
        let tz = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        var comps = DateComponents()
        comps.calendar = Calendar(identifier: .gregorian)
        comps.timeZone = tz
        comps.year = 2026
        comps.month = 12
        comps.day = 26
        comps.hour = 23
        comps.minute = 55
        let tapDate = try XCTUnwrap(comps.date)
        let clock = WatchOSFixedClock(date: tapDate, timeZone: tz)
        let url = tempDir.appendingPathComponent("watchos-outbox.json")
        let epochId = "watchos-sim-epoch"

        let opId: UUID
        do {
            let store = try WatchCoffeeOutboxStore(storageURL: url, clock: clock)
            let vm = WatchCoffeeViewModel(
                store: store,
                transport: nil,
                initialPairingEpochId: epochId,
                initiallyConnected: false
            )
            let op = try XCTUnwrap(vm.tapRecordCoffee())
            opId = op.operationId
            XCTAssertEqual(vm.pendingCount, 1)
            XCTAssertEqual(vm.statusTitle, "已存手表 · 待送达")
        }

        // Cold relaunch on watchOS simulator restores pending tap and clears on ack.
        let reopenedStore = try WatchCoffeeOutboxStore(storageURL: url, clock: clock)
        let reopenedVM = WatchCoffeeViewModel(
            store: reopenedStore,
            transport: nil,
            initialPairingEpochId: epochId,
            initiallyConnected: false
        )
        XCTAssertEqual(reopenedVM.pendingCount, 1)
        XCTAssertEqual(reopenedVM.pendingOperations.first?.operationId, opId)
        XCTAssertEqual(reopenedVM.pendingOperations.first?.localEventDay, EventCalendarDay(year: 2026, month: 12, day: 26))

        let ack = WatchCoffeeAck(
            operationId: opId,
            pairedDeviceEpochId: epochId,
            status: .confirmed,
            phoneLogId: UUID(),
            wasDeduplicated: false,
            confirmedAtMs: Int64((tapDate.timeIntervalSince1970 * 1000.0).rounded()) + 60_000
        )
        _ = reopenedVM.receiveAck(ack)
        XCTAssertEqual(reopenedVM.pendingCount, 0)
        XCTAssertEqual(reopenedVM.deliveredCount, 1)
        XCTAssertEqual(reopenedVM.statusTitle, "已到手机")
    }
}
