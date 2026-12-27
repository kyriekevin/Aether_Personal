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
        switch phase {
        case .duplicateOpened(let record):
            return record
        case .saved(let receipt):
            return receipt.extraction
        default:
            return nil
        }
    }

    public var activeIgnoredInstructions: [String] {
        switch phase {
        case .reviewCandidates(let result), .uncertain(let result):
            return result.ignoredInstructionSnippets
        case .duplicateOpened(let record):
            return record.ignoredInstructions
        case .saved(let receipt):
            return receipt.extraction.ignoredInstructions
        default:
            return []
        }
    }

    public var activeEvidenceCandidates: [ScreenshotAmountCandidate] {
        switch phase {
        case .reviewCandidates(let result):
            return result.candidates
        case .duplicateOpened(let record):
            return record.candidates
        case .saved(let receipt):
            return receipt.extraction.candidates
        default:
            return []
        }
    }

    @discardableResult
    public func loadExtractions() -> Bool {
        guard let activeStore = ensureStore() else { return false }
        do {
            recentExtractions = try activeStore.fetchAllScreenshotExtractions()
            return true
        } catch {
            errorMessage = "无法读取本地截图记录，请重试"
            return false
        }
    }

    public func processSelectedImageData(_ imageData: Data) async {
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
            if let protectedData = try? activeStore.loadProtectedScreenshotData(relativePath: existing.protectedImagePath) {
                currentImageData = protectedData
            }
            selectedCandidateId = existing.candidates.first(where: \.isRecommendedActual)?.id
            editAmountText = LocalResultKind.yuanInputText(cents: existing.amountCents)
            statusBannerMessage = "这张截图已提取过，已打开原有记录"
            phase = .duplicateOpened(existing)
            _ = loadExtractions()
            return
        }

        phase = .recognizing
        let activeRecognizer = recognizer
        do {
            let result = try await Task.detached(priority: .userInitiated) {
                try await activeRecognizer.recognize(imageData: imageData)
            }.value

            // Re-check store in case another action persisted the same image while OCR was running.
            if let activeStore = ensureStore(),
               let existing = try? activeStore.fetchScreenshotExtraction(contentSha256: result.contentSha256) {
                editAmountText = LocalResultKind.yuanInputText(cents: existing.amountCents)
                statusBannerMessage = "这张截图已提取过，已打开原有记录"
                phase = .duplicateOpened(existing)
                _ = loadExtractions()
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
            contentSha256: result.contentSha256,
            imageData: imageData,
            amountCents: chosen.amountCents,
            selectedLabel: chosen.label,
            observations: result.observations,
            candidates: result.candidates,
            ignoredInstructions: result.ignoredInstructionSnippets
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
            // Standalone manual entry when no screenshot was granted/picked: create a regular
            // timeline note + PA-05 expense candidate without touching any photo library.
            let amountText = LocalResultKind.formatCNY(cents: cents)
            timelineViewModel.draftText = "手动记录待核对金额：\(amountText)"
            guard let saveReceipt = timelineViewModel.submitDraft(),
                  timelineViewModel.addLocalResults(
                    entryId: saveReceipt.entry.id,
                    drafts: [LocalResultDraft(kind: .expenseCandidate(amountCents: cents))]
                  ) != nil,
                  timelineViewModel.confirmSuggestedResults(entryId: saveReceipt.entry.id) != nil else {
                errorMessage = "未能保存手动金额，请重试"
                return nil
            }
            manualAmountText = ""
            statusBannerMessage = "已手动保存待核对金额 \(amountText)（未读取相册）"
            phase = .idle
            return nil
        }

        let observations: [ScreenshotTextObservation]
        let candidates: [ScreenshotAmountCandidate]
        let ignored: [String]
        switch phase {
        case .reviewCandidates(let result), .uncertain(let result):
            observations = result.observations
            candidates = result.candidates
            ignored = result.ignoredInstructionSnippets
        default:
            observations = []
            candidates = []
            ignored = []
        }

        return persistExtraction(
            contentSha256: sha256,
            imageData: imageData,
            amountCents: cents,
            selectedLabel: "手动输入",
            observations: observations,
            candidates: candidates,
            ignoredInstructions: ignored
        )
    }

    public func beginEditingSavedAmount() {
        guard let record = activeExtractionRecord else { return }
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
        } catch {
            errorMessage = "未能保存金额修改，请重试"
            return nil
        }
    }

    public func openExistingExtraction(_ record: ScreenshotExtractionRecord) {
        errorMessage = nil
        isEditingSavedAmount = false
        currentSha256 = record.contentSha256
        if let activeStore = ensureStore() {
            currentImageData = try? activeStore.loadProtectedScreenshotData(relativePath: record.protectedImagePath)
        }
        editAmountText = LocalResultKind.yuanInputText(cents: record.amountCents)
        statusBannerMessage = "已打开已有截图记录"
        phase = .duplicateOpened(record)
    }

    public func handlePermissionDenied() {
        errorMessage = nil
        currentImageData = nil
        currentSha256 = nil
        selectedCandidateId = nil
        manualAmountText = ""
        isManualInputExpanded = false
        isEditingSavedAmount = false
        statusBannerMessage = "未读取相册，未保存记录，也未发送任何网络请求"
        phase = .permissionDenied
    }

    public func handlePickerCancelled() {
        errorMessage = nil
        currentImageData = nil
        currentSha256 = nil
        selectedCandidateId = nil
        manualAmountText = ""
        isManualInputExpanded = false
        isEditingSavedAmount = false
        statusBannerMessage = "已取消选图，未保存任何记录"
        phase = .pickerCancelled
    }

    public func resetSession() {
        errorMessage = nil
        statusBannerMessage = nil
        currentImageData = nil
        currentSha256 = nil
        selectedCandidateId = nil
        manualAmountText = ""
        isManualInputExpanded = false
        isEditingSavedAmount = false
        phase = .idle
    }

    // MARK: - Private

    private func persistExtraction(
        contentSha256: String,
        imageData: Data,
        amountCents: Int,
        selectedLabel: String,
        observations: [ScreenshotTextObservation],
        candidates: [ScreenshotAmountCandidate],
        ignoredInstructions: [String]
    ) -> ScreenshotExtractionCommitReceipt? {
        guard let activeStore = ensureStore() else { return nil }
        do {
            let receipt = try activeStore.saveScreenshotExtraction(
                contentSha256: contentSha256,
                imageData: imageData,
                amountCents: amountCents,
                selectedLabel: selectedLabel,
                observations: observations,
                candidates: candidates,
                ignoredInstructions: ignoredInstructions,
                noteSummary: nil
            )
            manualAmountText = ""
            isManualInputExpanded = false
            isEditingSavedAmount = false
            editAmountText = LocalResultKind.yuanInputText(cents: receipt.extraction.amountCents)
            if receipt.wasDuplicate {
                statusBannerMessage = "这张截图已提取过，已打开原有记录"
                phase = .duplicateOpened(receipt.extraction)
            } else {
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
