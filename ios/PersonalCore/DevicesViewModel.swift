import Foundation
import Observation

@MainActor
@Observable
public final class DevicesViewModel {
    private static let storageUnavailableMessage = "无法打开本机档案，请重试"

    public private(set) var snapshot: DeviceAssetsSnapshot
    public var selectedFilter: DeviceListFilter = .all
    public var searchQuery: String = ""
    public private(set) var errorMessage: String?
    public private(set) var storageErrorMessage: String?

    private var store: (any DeviceAssetsStore)?
    private let storeFactory: (@Sendable () throws -> any DeviceAssetsStore)?
    private let clock: any TimelineClock

    private init(
        store: (any DeviceAssetsStore)?,
        storeFactory: (@Sendable () throws -> any DeviceAssetsStore)?,
        clock: any TimelineClock
    ) {
        self.store = store
        self.storeFactory = storeFactory
        self.clock = clock
        self.snapshot = DeviceAssetsSnapshot.empty(at: clock.now(), timeZone: clock.currentTimeZone())
    }

    public convenience init(
        store: any DeviceAssetsStore,
        clock: any TimelineClock = SystemTimelineClock()
    ) {
        self.init(store: store, storeFactory: nil, clock: clock)
    }

    public convenience init(
        storeFactory: @escaping @Sendable () throws -> any DeviceAssetsStore,
        clock: any TimelineClock = SystemTimelineClock()
    ) {
        self.init(store: nil, storeFactory: storeFactory, clock: clock)
    }

    public var now: Date { clock.now() }
    public var timeZone: TimeZone { clock.currentTimeZone() }
    public var today: EventCalendarDay { EventCalendarDay(date: clock.now(), timeZone: clock.currentTimeZone()) }

    public var visibleDevices: [DeviceAssetItem] {
        snapshot.filteredDevices(filter: selectedFilter, query: searchQuery)
    }

    public func device(identity: DeviceSourceIdentity) -> DeviceAssetItem? {
        snapshot.device(identity: identity)
    }

    public func clearError() {
        errorMessage = nil
    }

    public func resetAfterPrivacyWipe() {
        errorMessage = nil
        storageErrorMessage = nil
        selectedFilter = .all
        searchQuery = ""
        snapshot = DeviceAssetsSnapshot.empty(at: clock.now(), timeZone: clock.currentTimeZone())
        _ = reload()
    }

    @discardableResult
    public func reload() -> DeviceAssetsSnapshot {
        guard let activeStore = ensureStore() else {
            return snapshot
        }
        do {
            let sources = try activeStore.fetchDeviceSources()
            let entries = try activeStore.fetchDeviceSourceEntries()
            let bindings = try activeStore.fetchDeviceRepairBindings()
            let lifecycleDates = try activeStore.fetchDeviceLifecycleDates()
            let matters = try activeStore.fetchMatters()
            let built = DeviceAssetsEngine.buildSnapshot(
                sources: sources,
                entries: entries,
                bindings: bindings,
                lifecycleDates: lifecycleDates,
                matters: matters,
                now: clock.now(),
                timeZone: clock.currentTimeZone()
            )
            snapshot = built
            storageErrorMessage = nil
            return built
        } catch {
            storageErrorMessage = "无法读取数码设备与维修记录，请重试"
            return snapshot
        }
    }

    @discardableResult
    public func startRepair(
        for identity: DeviceSourceIdentity,
        repairNote: String,
        nextStep: String? = nil,
        triggerAt: Date? = nil,
        waitingOn: String? = nil
    ) -> DeviceRepairFollowUpReceipt? {
        guard let activeStore = ensureStore() else {
            errorMessage = Self.storageUnavailableMessage
            return nil
        }
        do {
            let receipt = try activeStore.startDeviceRepair(
                sourceId: identity.sourceId,
                sourceEntryId: identity.sourceEntryId,
                repairNote: repairNote,
                nextStep: nextStep,
                triggerAt: triggerAt,
                waitingOn: waitingOn,
                requestId: UUID().uuidString
            )
            _ = reload()
            errorMessage = nil
            return receipt
        } catch {
            errorMessage = Self.userMessage(for: error, fallback: "未能发起维修跟进，请重试")
            return nil
        }
    }

    @discardableResult
    public func unbindRepair(matterId: UUID) -> DeviceRepairBinding? {
        guard let activeStore = ensureStore() else {
            errorMessage = Self.storageUnavailableMessage
            return nil
        }
        do {
            let updated = try activeStore.unbindDeviceRepair(matterId: matterId)
            _ = reload()
            errorMessage = nil
            return updated
        } catch {
            errorMessage = Self.userMessage(for: error, fallback: "未能解除设备绑定，请重试")
            return nil
        }
    }

    @discardableResult
    public func saveLifecycleDates(
        for identity: DeviceSourceIdentity,
        startDay: EventCalendarDay?,
        retiredDay: EventCalendarDay?
    ) -> DeviceLifecycleDates? {
        guard let activeStore = ensureStore() else {
            errorMessage = Self.storageUnavailableMessage
            return nil
        }
        do {
            let saved = try activeStore.setDeviceLifecycleDates(
                sourceId: identity.sourceId,
                sourceEntryId: identity.sourceEntryId,
                startDay: startDay,
                retiredDay: retiredDay
            )
            _ = reload()
            errorMessage = nil
            return saved
        } catch {
            errorMessage = Self.userMessage(for: error, fallback: "未能保存启用与停用日期，请重试")
            return nil
        }
    }

    private func ensureStore() -> (any DeviceAssetsStore)? {
        if let existing = store {
            return existing
        }
        guard let storeFactory else {
            storageErrorMessage = Self.storageUnavailableMessage
            return nil
        }
        do {
            let opened = try storeFactory()
            store = opened
            return opened
        } catch {
            storageErrorMessage = Self.storageUnavailableMessage
            return nil
        }
    }

    private static func userMessage(for error: Error, fallback: String) -> String {
        switch error {
        case TimelineStoreError.deviceNotFound:
            return "未找到对应的已导入设备"
        case TimelineStoreError.deviceBindingNotFound:
            return "未找到对应的维修绑定记录"
        case TimelineStoreError.invalidDeviceAsset(let reason):
            return reason
        case TimelineStoreError.invalidMatter(let reason):
            return reason
        default:
            return fallback
        }
    }
}
