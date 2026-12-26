import Foundation
import Observation

@MainActor
@Observable
public final class TimelineViewModel {
    public var draftText: String = ""
    public private(set) var entries: [TimelineEntry] = []
    public private(set) var saveErrorMessage: String?
    public private(set) var currentRequestId: String = UUID().uuidString
    public private(set) var lastSavedEntry: TimelineEntry?

    private let store: any TimelineStore
    private var knownEntryIds: Set<UUID> = []

    public init(store: any TimelineStore) {
        self.store = store
    }

    public var canSubmit: Bool {
        !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var canRetry: Bool {
        saveErrorMessage != nil && canSubmit
    }

    public func loadEntries() {
        let loaded = (try? store.fetchEntries()) ?? []
        entries = loaded
        knownEntryIds = Set(loaded.map(\.id))
    }

    @discardableResult
    public func submitDraft() -> SaveReceipt? {
        guard canSubmit else { return nil }
        let payload = draftText
        let requestId = currentRequestId

        do {
            let receipt = try store.saveCapture(rawText: payload, requestId: requestId)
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

    @discardableResult
    public func retrySubmit() -> SaveReceipt? {
        return submitDraft()
    }
}
