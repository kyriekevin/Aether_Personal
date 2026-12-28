import Foundation
import Observation

@MainActor
@Observable
public final class ScreenshotViewModel {
    public enum SessionPhase: Equatable {
        case idle
        case recognizing
        case duplicateOpened(ScreenshotExtractionRecord)
        case reviewCandidates(ScreenshotRecognitionResult)
        case uncertain(ScreenshotRecognitionResult)
        case saved(ScreenshotExtractionCommitReceipt)
        case permissionDenied
        case pickerCancelled
        case imageLoadFailed

        public var recognitionResult: ScreenshotRecognitionResult? {
            switch self {
            case .reviewCandidates(let result), .uncertain(let result):
                return result
            default:
                return nil
            }
        }

        public var extractionRecord: ScreenshotExtractionRecord? {
            switch self {
            case .duplicateOpened(let record):
                return record
            case .saved(let receipt):
                return receipt.extraction
            default:
                return nil
            }
        }
    }

    public private(set) var phase: SessionPhase = .idle
    public private(set) var currentImageData: Data?
    public private(set) var currentSha256: String?
    public private(set) var recentExtractions: [ScreenshotExtractionRecord] = []
    public private(set) var errorMessage: String?
    public private(set) var statusBannerMessage: String?

    public var selectedCandidateId: String?
    public var manualAmountText: String = ""
    public var isManualInputExpanded: Bool = false
    public var editAmountText: String = ""
    public var isEditingSavedAmount: Bool = false

    private let timelineViewModel: TimelineViewModel
    private var store: (any ScreenshotStore)?
    private let storeFactory: (@Sendable () throws -> any ScreenshotStore)?
    private let recognizer: any ScreenshotRecognizer
    private var sessionGeneration: Int = 0
    private var activeOCRTask: Task<ScreenshotRecognitionResult, Error>?

    private init(
        timelineViewModel: TimelineViewModel,
        store: (any ScreenshotStore)?,
        storeFactory: (@Sendable () throws -> any ScreenshotStore)?,
        recognizer: any ScreenshotRecognizer
    ) {
        self.timelineViewModel = timelineViewModel
        self.store = store
        self.storeFactory = storeFactory
        self.recognizer = recognizer
    }

    public convenience init(
        timelineViewModel: TimelineViewModel,
        store: any ScreenshotStore,
        recognizer: any ScreenshotRecognizer = VisionReceiptRecognizer()
    ) {
        self.init(
            timelineViewModel: timelineViewModel,
            store: store,
            storeFactory: nil,
            recognizer: recognizer
        )
    }

    public convenience init(
        timelineViewModel: TimelineViewModel,
        storeFactory: @escaping @Sendable () throws -> any ScreenshotStore,
        recognizer: any ScreenshotRecognizer = VisionReceiptRecognizer()
    ) {
        self.init(
            timelineViewModel: timelineViewModel,
            store: nil,
            storeFactory: storeFactory,
            recognizer: recognizer
        )
    }

    public var selectedCandidate: ScreenshotAmountCandidate? {
        guard case .reviewCandidates(let result) = phase else { return nil }
        if let selectedCandidateId,
           let match = result.candidates.first(where: { $0.id == selectedCandidateId }) {
            return match
        }
        return result.recommendedCandidate ?? result.candidates.first
    }

    public var activeExtractionRecord: ScreenshotExtractionRecord? {
        phase.extractionRecord
    }

    public var highlightedCandidateId: String? {
        switch phase {
        case .reviewCandidates:
            return selectedCandidate?.id
        case .duplicateOpened(let record):
            return record.matchedSelectedCandidateId
        case .saved(let receipt):
            return receipt.extraction.matchedSelectedCandidateId
        default:
            return nil
        }
    }

    public var activeIgnoredInstructions: [String] {
        phase.recognitionResult?.ignoredInstructionSnippets
            ?? phase.extractionRecord?.ignoredInstructions
            ?? []
    }

    public var activeEvidenceCandidates: [ScreenshotAmountCandidate] {
        if case .reviewCandidates(let result) = phase {
            return result.candidates
        }
        return phase.extractionRecord?.candidates ?? []
    }

    @discardableResult
    public func loadExtractions() -> Bool {
        guard let activeStore = ensureStore() else { return false }
        do {
            recentExtractions = try activeStore.fetchAllScreenshotExtractions()
            refreshActiveExtractionIfNeeded()
            return true
        } catch {
            errorMessage = "无法读取本地截图记录，请重试"
            return false
        }
    }

    public func processSelectedImageData(_ imageData: Data) async {
        sessionGeneration += 1
        activeOCRTask?.cancel()
        activeOCRTask = nil
        let generation = sessionGeneration

        errorMessage = nil
        statusBannerMessage = nil
        isEditingSavedAmount = false
        manualAmountText = ""
        currentImageData = imageData

        let sha256 = VisionReceiptRecognizer.sha256Hex(of: imageData)
        currentSha256 = sha256

        // AC2: Detect exact same screenshot by SHA-256 before creating any new record.
        if let activeStore = ensureStore(),
           let existing = try? activeStore.fetchScreenshotExtraction(contentSha256: sha256) {
            presentExistingExtraction(
                existing,
                bannerMessage: duplicateBannerMessage(for: existing),
                store: activeStore,
                reloadList: true
            )
            return
        }

        phase = .recognizing
        let activeRecognizer = recognizer
        let ocrTask = Task.detached(priority: .userInitiated) {
            try await activeRecognizer.recognize(imageData: imageData)
        }
        activeOCRTask = ocrTask
        do {
            let result = try await ocrTask.value
            guard generation == sessionGeneration, !Task.isCancelled else { return }
            activeOCRTask = nil

            // Re-check store in case another action persisted the same image while OCR was running.
            if let activeStore = ensureStore(),
               let existing = try? activeStore.fetchScreenshotExtraction(contentSha256: result.contentSha256) {
                presentExistingExtraction(
                    existing,
                    bannerMessage: duplicateBannerMessage(for: existing),
                    store: activeStore,
                    reloadList: true
                )
                return
            }

            if result.status == .recognized, !result.candidates.isEmpty {
                selectedCandidateId = result.recommendedCandidate?.id ?? result.candidates.first?.id
                isManualInputExpanded = false
                phase = .reviewCandidates(result)
            } else {
                selectedCandidateId = nil
                isManualInputExpanded = true
                phase = .uncertain(result)
            }
        } catch {
            guard generation == sessionGeneration, !Task.isCancelled else { return }
            activeOCRTask = nil
            selectedCandidateId = nil
            isManualInputExpanded = true
            let fallback = ScreenshotRecognitionResult(
                contentSha256: sha256,
                status: .uncertain,
                sharpnessScore: nil,
                observations: [],
                candidates: [],
                recommendedCandidate: nil,
                ignoredInstructionSnippets: [],
                uncertainReason: "图片较模糊，未能确定金额，可手动输入"
            )
            phase = .uncertain(fallback)
        }
    }

    public func selectCandidate(_ candidate: ScreenshotAmountCandidate) {
        selectedCandidateId = candidate.id
        errorMessage = nil
    }

    @discardableResult
    public func confirmSelectedCandidate() -> ScreenshotExtractionCommitReceipt? {
        errorMessage = nil
        guard case .reviewCandidates(let result) = phase,
              let chosen = selectedCandidate,
              let imageData = currentImageData else {
            errorMessage = "请先选择一个识别金额"
            return nil
        }
        return persistExtraction(
            ScreenshotExtractionDraft(
                contentSha256: result.contentSha256,
                imageData: imageData,
                amountCents: chosen.amountCents,
                selectedLabel: chosen.label,
                observations: result.observations,
                candidates: result.candidates,
                ignoredInstructions: result.ignoredInstructionSnippets
            )
        )
    }

    @discardableResult
    public func confirmManualAmount() -> ScreenshotExtractionCommitReceipt? {
        errorMessage = nil
        guard let cents = LocalResultKind.parseCNYToCents(manualAmountText) else {
            errorMessage = "请输入大于 0 的人民币金额（最多两位小数）"
            return nil
        }
        guard let imageData = currentImageData, let sha256 = currentSha256 else {
            // Standalone manual entry when no screenshot was granted/picked: persist directly via
            // store with fresh request IDs and default clock occurrence, leaving TimelineViewModel's
            // unsent draftText, draftOccurrence, and currentRequestId completely untouched.
            guard let activeStore = ensureStore() else { return nil }
            let amountText = LocalResultKind.formatCNY(cents: cents)
            let baseRequestId = "screenshot-manual-\(UUID().uuidString)"
            do {
                let saveReceipt = try activeStore.saveCapture(
                    rawText: "手动记录待核对金额：\(amountText)",
                    requestId: baseRequestId
                )
                let addReceipt = try activeStore.addLocalResults(
                    entryId: saveReceipt.entry.id,
                    drafts: [LocalResultDraft(kind: .expenseCandidate(amountCents: cents))],
                    requestId: "add-\(baseRequestId)"
                )
                let items = addReceipt.results.map(LocalResultGuard.init)
                _ = try activeStore.confirmLocalResults(
                    entryId: saveReceipt.entry.id,
                    items: items,
                    requestId: "confirm-\(baseRequestId)"
                )
                _ = timelineViewModel.loadEntries()
                manualAmountText = ""
                statusBannerMessage = "已手动保存待核对金额 \(amountText)（未读取相册）"
                phase = .idle
                return nil
            } catch {
                errorMessage = "未能保存手动金额，请重试"
                return nil
            }
        }

        let recognition = phase.recognitionResult
        return persistExtraction(
            ScreenshotExtractionDraft(
                contentSha256: sha256,
                imageData: imageData,
                amountCents: cents,
                selectedLabel: "手动输入",
                observations: recognition?.observations ?? [],
                candidates: recognition?.candidates ?? [],
                ignoredInstructions: recognition?.ignoredInstructionSnippets ?? []
            )
        )
    }

    public func beginEditingSavedAmount() {
        guard let record = activeExtractionRecord else { return }
        guard record.localResultState == .confirmed else {
            errorMessage = "该支出候选已撤销，无法修改金额"
            isEditingSavedAmount = false
            return
        }
        editAmountText = LocalResultKind.yuanInputText(cents: record.amountCents)
        isEditingSavedAmount = true
        errorMessage = nil
    }

    public func cancelEditingSavedAmount() {
        isEditingSavedAmount = false
        errorMessage = nil
    }

    @discardableResult
    public func commitEditedAmount() -> ScreenshotExtractionCommitReceipt? {
        errorMessage = nil
        guard let record = activeExtractionRecord else {
            errorMessage = "未找到可修改的截图记录"
            return nil
        }
        guard record.localResultState == .confirmed else {
            isEditingSavedAmount = false
            errorMessage = "该支出候选已撤销，无法修改金额"
            return nil
        }
        guard let newCents = LocalResultKind.parseCNYToCents(editAmountText) else {
            errorMessage = "请输入大于 0 的人民币金额（最多两位小数）"
            return nil
        }
        guard let activeStore = ensureStore() else { return nil }
        do {
            let updated = try activeStore.updateScreenshotExtractionAmount(
                extractionId: record.id,
                amountCents: newCents
            )
            isEditingSavedAmount = false
            editAmountText = LocalResultKind.yuanInputText(cents: updated.extraction.amountCents)
            statusBannerMessage = "已将待核对金额修改为 \(updated.extraction.formattedAmount)"
            phase = .saved(updated)
            _ = timelineViewModel.loadEntries()
            _ = loadExtractions()
            return updated
        } catch TimelineStoreError.localResultNotEditable {
            isEditingSavedAmount = false
            errorMessage = "该支出候选已撤销，无法修改金额"
            if let refreshed = try? activeStore.fetchScreenshotExtraction(id: record.id) {
                presentExistingExtraction(
                    refreshed,
                    bannerMessage: "原待核对候选已撤销",
                    store: activeStore,
                    reloadList: true
                )
                errorMessage = "该支出候选已撤销，无法修改金额"
            }
            return nil
        } catch {
            errorMessage = "未能保存金额修改，请重试"
            return nil
        }
    }

    public func openExistingExtraction(_ record: ScreenshotExtractionRecord) {
        let activeStore = ensureStore()
        let latest = (try? activeStore?.fetchScreenshotExtraction(id: record.id)) ?? record
        let banner = latest.localResultState == .undone ? "原待核对候选已撤销" : "已打开已有截图记录"
        presentExistingExtraction(
            latest,
            bannerMessage: banner,
            store: activeStore,
            reloadList: false
        )
    }

    public func handlePermissionDenied() {
        clearSessionState(
            phase: .permissionDenied,
            statusBanner: "未读取相册，未保存记录，也未发送任何网络请求"
        )
    }

    public func handlePickerCancelled() {
        clearSessionState(
            phase: .pickerCancelled,
            statusBanner: "已取消选图，未保存任何记录"
        )
    }

    public func handleImageLoadFailed() {
        clearSessionState(
            phase: .imageLoadFailed,
            error: "未能读取所选图片，请重试或手动输入金额"
        )
    }

    public func resetSession() {
        clearSessionState(phase: .idle)
    }

    // MARK: - Private

    private func duplicateBannerMessage(for record: ScreenshotExtractionRecord) -> String {
        record.localResultState == .undone
            ? "这张截图已提取过，原待核对候选已撤销"
            : "这张截图已提取过，已打开原有记录"
    }

    private func clearSessionState(
        phase newPhase: SessionPhase,
        statusBanner: String? = nil,
        error: String? = nil
    ) {
        sessionGeneration += 1
        activeOCRTask?.cancel()
        activeOCRTask = nil
        errorMessage = error
        statusBannerMessage = statusBanner
        currentImageData = nil
        currentSha256 = nil
        selectedCandidateId = nil
        manualAmountText = ""
        isManualInputExpanded = false
        isEditingSavedAmount = false
        phase = newPhase
    }

    private func presentExistingExtraction(
        _ record: ScreenshotExtractionRecord,
        bannerMessage: String,
        store activeStore: (any ScreenshotStore)?,
        reloadList: Bool
    ) {
        errorMessage = nil
        isEditingSavedAmount = false
        currentSha256 = record.contentSha256
        if let activeStore,
           let protectedData = try? activeStore.loadProtectedScreenshotData(relativePath: record.protectedImagePath) {
            currentImageData = protectedData
        }
        selectedCandidateId = record.matchedSelectedCandidateId
        editAmountText = LocalResultKind.yuanInputText(cents: record.amountCents)
        statusBannerMessage = bannerMessage
        phase = .duplicateOpened(record)
        if reloadList {
            _ = loadExtractions()
        }
    }

    private func refreshActiveExtractionIfNeeded() {
        guard let active = activeExtractionRecord,
              let refreshed = recentExtractions.first(where: { $0.id == active.id }),
              refreshed != active else {
            return
        }
        selectedCandidateId = refreshed.matchedSelectedCandidateId
        editAmountText = LocalResultKind.yuanInputText(cents: refreshed.amountCents)
        if refreshed.localResultState == .undone {
            isEditingSavedAmount = false
            statusBannerMessage = "原待核对候选已撤销"
            phase = .duplicateOpened(refreshed)
        } else if case .duplicateOpened = phase {
            phase = .duplicateOpened(refreshed)
        }
    }

    private func persistExtraction(_ draft: ScreenshotExtractionDraft) -> ScreenshotExtractionCommitReceipt? {
        guard let activeStore = ensureStore() else { return nil }
        do {
            let receipt = try activeStore.saveScreenshotExtraction(draft)
            manualAmountText = ""
            isManualInputExpanded = false
            isEditingSavedAmount = false
            editAmountText = LocalResultKind.yuanInputText(cents: receipt.extraction.amountCents)
            if receipt.wasDuplicate {
                presentExistingExtraction(
                    receipt.extraction,
                    bannerMessage: duplicateBannerMessage(for: receipt.extraction),
                    store: activeStore,
                    reloadList: false
                )
            } else {
                selectedCandidateId = receipt.extraction.matchedSelectedCandidateId
                statusBannerMessage = "已生成 1 条待核对支出候选，不计入正式账本"
                phase = .saved(receipt)
            }
            _ = timelineViewModel.loadEntries()
            _ = loadExtractions()
            return receipt
        } catch {
            errorMessage = "未能保存到本机，请重试"
            return nil
        }
    }

    private func ensureStore() -> (any ScreenshotStore)? {
        if let store { return store }
        guard let storeFactory else {
            errorMessage = "无法打开本机档案，请重试"
            return nil
        }
        do {
            let opened = try storeFactory()
            store = opened
            return opened
        } catch {
            errorMessage = "无法打开本机档案，请重试"
            return nil
        }
    }
}
