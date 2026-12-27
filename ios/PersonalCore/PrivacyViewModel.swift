import Foundation
import Observation

@MainActor
@Observable
public final class PrivacyViewModel {
    public private(set) var inventory: PrivacyOwnershipInventory?
    public private(set) var lastExportReceipt: PersonalExportReceipt?
    public private(set) var exportErrorMessage: String?
    public private(set) var storageErrorMessage: String?
    public var selectedScope: PrivacyDeletionScope = .importedSourcesAndCaches
    public private(set) var activeDeletionPreview: PrivacyDeletionPreview?
    public private(set) var lastDeletionReceipt: PrivacyDeletionReceipt?
    public private(set) var deletionErrorMessage: String?
    public private(set) var statusBannerMessage: String?

    private var store: (any PrivacyControlStore)?
    private let storeFactory: (@Sendable () throws -> any PrivacyControlStore)?
    private let shareQueue: ShareHandoffQueue?
    private let clock: any TimelineClock
    private let onDidConfirmDeletion: (@MainActor (PrivacyDeletionScope) -> Void)?

    public init(
        store: any PrivacyControlStore,
        shareQueue: ShareHandoffQueue? = nil,
        clock: any TimelineClock = SystemTimelineClock(),
        onDidConfirmDeletion: (@MainActor (PrivacyDeletionScope) -> Void)? = nil
    ) {
        self.store = store
        self.storeFactory = nil
        self.shareQueue = shareQueue
        self.clock = clock
        self.onDidConfirmDeletion = onDidConfirmDeletion
    }

    public init(
        storeFactory: @escaping @Sendable () throws -> any PrivacyControlStore,
        shareQueue: ShareHandoffQueue? = nil,
        clock: any TimelineClock = SystemTimelineClock(),
        onDidConfirmDeletion: (@MainActor (PrivacyDeletionScope) -> Void)? = nil
    ) {
        self.store = nil
        self.storeFactory = storeFactory
        self.shareQueue = shareQueue
        self.clock = clock
        self.onDidConfirmDeletion = onDidConfirmDeletion
    }

    public var suggestedExportFilename: String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = clock.currentTimeZone()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "personal-archive-v\(PersonalArchiveExport.currentSchemaVersion)-\(formatter.string(from: clock.now())).json"
    }

    @discardableResult
    public func loadInventory() -> Bool {
        guard let activeStore = ensureStore() else {
            storageErrorMessage = "无法打开本机档案，请重试"
            return false
        }
        do {
            inventory = try activeStore.fetchPrivacyInventory(shareQueue: shareQueue)
            storageErrorMessage = nil
            return true
        } catch {
            storageErrorMessage = "无法读取数据归属统计，请重试"
            return false
        }
    }

    /// Prepares the validated personal archive JSON payload for `.fileExporter`.
    /// Refuses to produce a complete archive if any unregistered SQLite table exists (AC3).
    public func prepareExportPayload() -> PersonalArchiveExportPayload? {
        exportErrorMessage = nil
        statusBannerMessage = nil
        guard let activeStore = ensureStore() else {
            exportErrorMessage = "无法打开本机档案，原始数据未受影响"
            return nil
        }
        do {
            let encoded = try activeStore.encodePersonalArchiveExportJSON()
            return encoded
        } catch {
            exportErrorMessage = Self.displayMessage(for: error, fallback: "导出准备失败，原始数据未受影响")
            return nil
        }
    }

    /// Records the completion result of `.fileExporter`.
    public func recordFileExporterCompletion(
        result: Result<URL, Error>,
        payload: PersonalArchiveExportPayload?
    ) {
        switch result {
        case .success(let url):
            let receipt = PersonalExportReceipt(
                schemaVersion: payload?.archive.schemaVersion ?? PersonalArchiveExport.currentSchemaVersion,
                exportedAt: clock.now(),
                ownEntryCount: payload?.archive.entries.count ?? 0,
                totalOwnRecordCount: payload?.archive.totalOwnRecordCount ?? 0,
                excludedImportedSourceCount: payload?.excludedImportedSourceCount ?? 0,
                byteCount: payload?.data.count ?? 0,
                destinationFileName: url.lastPathComponent
            )
            lastExportReceipt = receipt
            exportErrorMessage = nil
            statusBannerMessage = Self.exportSuccessMessage(receipt)
        case .failure(let error):
            let nsError = error as NSError
            if nsError.domain == NSCocoaErrorDomain && nsError.code == NSUserCancelledError {
                exportErrorMessage = nil
                statusBannerMessage = "已取消导出，原始数据未受影响"
                return
            }
            exportErrorMessage = "导出文件保存失败，原始数据未受影响，请重试"
            statusBannerMessage = nil
        }
    }

    /// Directly exports the validated personal archive JSON atomically to `destinationURL`.
    /// Used by unit tests, Release performance benchmarks, and DEBUG simulator read-back checks.
    @discardableResult
    public func exportDirectly(to destinationURL: URL) -> PersonalExportReceipt? {
        exportErrorMessage = nil
        statusBannerMessage = nil
        guard let activeStore = ensureStore() else {
            exportErrorMessage = "无法打开本机档案，原始数据未受影响"
            return nil
        }
        do {
            let receipt = try activeStore.exportPersonalArchive(to: destinationURL)
            lastExportReceipt = receipt
            exportErrorMessage = nil
            statusBannerMessage = Self.exportSuccessMessage(receipt)
            _ = loadInventory()
            return receipt
        } catch {
            exportErrorMessage = Self.displayMessage(for: error, fallback: "导出写入失败，原始数据未受影响")
            statusBannerMessage = nil
            return nil
        }
    }

    public func selectScope(_ scope: PrivacyDeletionScope) {
        selectedScope = scope
        deletionErrorMessage = nil
    }

    /// Builds an exact read-only preview of all affected categories before deletion.
    @discardableResult
    public func beginDeletionPreview(scope: PrivacyDeletionScope? = nil) -> PrivacyDeletionPreview? {
        if let scope {
            selectedScope = scope
        }
        deletionErrorMessage = nil
        guard let activeStore = ensureStore() else {
            deletionErrorMessage = "无法打开本机档案，未执行任何清除"
            return nil
        }
        do {
            let preview = try activeStore.previewDeletion(scope: selectedScope, shareQueue: shareQueue)
            activeDeletionPreview = preview
            return preview
        } catch {
            deletionErrorMessage = "无法生成清除预览，未执行任何清除"
            return nil
        }
    }

    /// Cancels the active deletion preview with ZERO modifications to disk or state.
    public func cancelDeletionPreview() {
        activeDeletionPreview = nil
        deletionErrorMessage = nil
        statusBannerMessage = "已取消清除，本机数据未发生任何变化"
    }

    /// Atomically commits the previewed scoped deletion, checkpoints WAL, removes scoped attachments
    /// & pending handoff files, refreshes live inventory, and notifies all app ViewModels to reload.
    @discardableResult
    public func confirmActiveDeletion() -> PrivacyDeletionReceipt? {
        guard let preview = activeDeletionPreview else { return nil }
        guard let activeStore = ensureStore() else {
            deletionErrorMessage = "无法打开本机档案，未执行任何清除"
            return nil
        }
        do {
            let receipt = try activeStore.confirmDeletion(scope: preview.scope, shareQueue: shareQueue)
            activeDeletionPreview = nil
            lastDeletionReceipt = receipt
            deletionErrorMessage = nil
            statusBannerMessage = "已完成「\(receipt.scope.displayTitle)」，共清除 \(receipt.totalClearedCount) 项本机记录与文件"
            onDidConfirmDeletion?(receipt.scope)
            _ = loadInventory()
            return receipt
        } catch TimelineStoreError.privacyPartialDeletion(let message) {
            activeDeletionPreview = nil
            deletionErrorMessage = message
            statusBannerMessage = nil
            onDidConfirmDeletion?(preview.scope)
            _ = loadInventory()
            return nil
        } catch TimelineStoreError.unregisteredPrivacyData(let tables) {
            deletionErrorMessage = PrivacyDataRegistry.unregisteredTablesDeletionErrorMessage(tables)
            return nil
        } catch {
            deletionErrorMessage = Self.displayMessage(for: error, fallback: "清除失败，原始数据未受影响，请重试")
            return nil
        }
    }

    private func ensureStore() -> (any PrivacyControlStore)? {
        if let store { return store }
        guard let storeFactory else { return nil }
        if let opened = try? storeFactory() {
            store = opened
            return opened
        }
        return nil
    }

    private static func exportSuccessMessage(_ receipt: PersonalExportReceipt) -> String {
        "已导出个人档案（v\(receipt.schemaVersion)）：\(receipt.ownEntryCount) 条原文（共 \(receipt.totalOwnRecordCount) 项自有记录），已排除 \(receipt.excludedImportedSourceCount) 个外来来源"
    }

    private static func displayMessage(for error: Error, fallback: String) -> String {
        switch error {
        case TimelineStoreError.unregisteredPrivacyData(let tables):
            return PrivacyDataRegistry.unregisteredTablesErrorMessage(tables)
        case TimelineStoreError.privacyExportFailed(let msg):
            return msg
        case TimelineStoreError.privacyWipeFailed(let msg):
            return msg
        case TimelineStoreError.privacyPartialDeletion(let msg):
            return msg
        default:
            return fallback
        }
    }
}
