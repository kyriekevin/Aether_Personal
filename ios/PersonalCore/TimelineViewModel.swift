import Foundation
import Observation

@MainActor
@Observable
public final class TimelineViewModel {
    public var draftText: String = ""
    public private(set) var entries: [TimelineEntry] = []
    public private(set) var saveErrorMessage: String?
    public private(set) var storageErrorMessage: String?
    public private(set) var currentRequestId: String = UUID().uuidString
    public private(set) var lastSavedEntry: TimelineEntry?

    private var store: (any TimelineStore)?
    private let storeFactory: (@Sendable () throws -> any TimelineStore)?
    private var knownEntryIds: Set<UUID> = []
    private var isSubmitting = false

    public init(store: any TimelineStore) {
        self.store = store
        self.storeFactory = nil
    }

    public init(storeFactory: @escaping @Sendable () throws -> any TimelineStore) {
        self.store = nil
        self.storeFactory = storeFactory
    }

    public var canSubmit: Bool {
        !isSubmitting && !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var canRetry: Bool {
        saveErrorMessage != nil && canSubmit
    }

    @discardableResult
    public func loadEntries() -> Bool {
        let activeStore: any TimelineStore
        if let existing = store {
            activeStore = existing
        } else if let storeFactory {
            do {
                let opened = try storeFactory()
                self.store = opened
                activeStore = opened
            } catch {
                storageErrorMessage = "无法打开本机档案，请重试"
                return false
            }
        } else {
            storageErrorMessage = "无法打开本机档案，请重试"
            return false
        }

        do {
            let loaded = try activeStore.fetchEntries()
            entries = loaded
            knownEntryIds = Set(loaded.map(\.id))
            storageErrorMessage = nil
            return true
        } catch {
            storageErrorMessage = "无法读取本机档案，请重试"
            return false
        }
    }

    @discardableResult
    public func submitDraft() -> SaveReceipt? {
        guard canSubmit else { return nil }
        isSubmitting = true
        defer { isSubmitting = false }

        if store == nil {
            guard loadEntries(), store != nil else {
                saveErrorMessage = "未能存到本机，原内容已保留"
                return nil
            }
        }

        guard let activeStore = store else {
            saveErrorMessage = "未能存到本机，原内容已保留"
            return nil
        }

        let payload = draftText
        let requestId = currentRequestId

        do {
            let receipt = try activeStore.saveCapture(rawText: payload, requestId: requestId)
            if knownEntryIds.insert(receipt.entry.id).inserted {
                entries.insert(receipt.entry, at: 0)
            }
            lastSavedEntry = receipt.entry
            saveErrorMessage = nil
            draftText = ""
            currentRequestId = UUID().uuidString
            return receipt
        } catch {
            saveErrorMessage = "未能存到本机，原内容已保留"
            return nil
        }
    }
}
