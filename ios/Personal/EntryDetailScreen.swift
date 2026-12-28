import SwiftUI
import UIKit
import PersonalCore

struct EntryDetailScreen: View {
    @Bindable var viewModel: TimelineViewModel
    let entryId: UUID
    let noteParseViewModel: NoteParseViewModel?
    let matterViewModel: MatterViewModel?
    let stageReviewViewModel: StageReviewViewModel?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var isCorrectionSheetPresented = false
    @State private var localResultEditor: LocalResultEditorMode?
    @State private var isParseConsentPresented = false
    @State private var openedMatterId: UUID?
    @State private var entryVisibility: EntryReviewVisibility = .privateOnly
    @State private var entryCuration: EntryReviewCuration = .normal

    init(
        viewModel: TimelineViewModel,
        entryId: UUID,
        noteParseViewModel: NoteParseViewModel? = nil,
        matterViewModel: MatterViewModel? = nil,
        stageReviewViewModel: StageReviewViewModel? = nil
    ) {
        self.viewModel = viewModel
        self.entryId = entryId
        self.noteParseViewModel = noteParseViewModel
        self.matterViewModel = matterViewModel
        self.stageReviewViewModel = stageReviewViewModel
    }

    private var entry: TimelineEntry? {
        viewModel.entry(id: entryId)
    }

    var body: some View {
        ScrollView {
            if let entry {
                VStack(alignment: .leading, spacing: 12) {
                    rawTextCard(entry)
                    metadataCard(entry)
                    if let stageReviewViewModel {
                        reviewSettingsCard(stageReviewViewModel)
                    }
                    actionCard(entry)
                    localResultsCard(entry)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            } else {
                Text("未找到这条记录")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .padding(16)
            }
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("记录详情")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if let stageReviewViewModel {
                let meta = stageReviewViewModel.metadata(for: entryId)
                entryVisibility = meta.visibility
                entryCuration = meta.curation
            }
        }
        .onChange(of: openedMatterId) { _, newValue in
            if newValue == nil {
                _ = stageReviewViewModel?.reload()
            }
        }
        .sheet(isPresented: $isCorrectionSheetPresented) {
            if let entry {
                OccurrenceEditorSheet(
                    title: "修改发生日期",
                    initial: entry.occurrence,
                    today: viewModel.today,
                    referenceDate: viewModel.now,
                    timeZone: entry.resolvedTimeZone,
                    confirmTitle: "保存修正",
                    onConfirm: { occurrence in
                        let saved = viewModel.correctEntryDate(id: entryId, occurrence: occurrence)
                        if saved {
                            _ = stageReviewViewModel?.reload()
                            UIAccessibility.post(notification: .announcement, argument: "已保存日期修正")
                            return nil
                        }
                        return viewModel.correctionErrorMessage ?? "未能保存日期修正，请重试"
                    }
                )
            }
        }
        .sheet(item: $localResultEditor) { mode in
            localResultEditorSheet(mode)
        }
        .navigationDestination(item: $openedMatterId) { matterId in
            if let matterViewModel {
                MatterDetailScreen(
                    viewModel: matterViewModel,
                    matterId: matterId,
                    timelineViewModel: viewModel,
                    noteParseViewModel: noteParseViewModel,
                    showSourceEntryLink: false
                )
            }
        }
    }

    private func rawTextCard(_ entry: TimelineEntry) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 8) {
                Text("原文")
                    .font(.headline)
                    .foregroundStyle(.secondary)
            } trailing: {
                ReceiptStatusBadge(status: entry.receiptStatus)
                    .accessibilityIdentifier("detail.status")
            }

            Text(entry.rawText)
                .font(.body)
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("detail.rawText")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private func metadataCard(_ entry: TimelineEntry) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("记录信息")
                .font(.headline)
                .foregroundStyle(.secondary)

            metadataRow(
                title: "发生时间",
                value: entry.fullOccurredText,
                identifier: "detail.occurredAt",
                monospaced: true
            )
            if entry.hasVersionHistory {
                Divider()
                metadataRow(
                    title: "原始发生时间",
                    value: entry.originalOccurredText,
                    identifier: "detail.originalOccurredAt",
                    monospaced: true
                )
            }
            Divider()
            metadataRow(
                title: "原时区",
                value: entry.timeZoneText,
                identifier: "detail.timezone",
                monospaced: true
            )
            Divider()
            metadataRow(
                title: "接收时间",
                value: entry.receivedText,
                identifier: "detail.receivedAt",
                monospaced: true
            )
            Divider()
            metadataRow(
                title: "保存状态",
                value: entry.receiptStatus.displayTitle,
                identifier: "detail.receiptStatusText",
                monospaced: false
            )
            Divider()
            metadataRow(
                title: "版本",
                value: entry.versionText,
                identifier: "detail.version",
                monospaced: false
            )
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private func actionCard(_ entry: TimelineEntry) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("日期修正")
                .font(.headline)
                .foregroundStyle(.secondary)

            Text("修改只改变发生日期，不会改动原始文字；撤销可回到原始版本。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                viewModel.clearCorrectionError()
                isCorrectionSheetPresented = true
            } label: {
                Label("改日期", systemImage: "calendar.badge.clock")
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .tint(.indigo)
            .accessibilityIdentifier("detail.editDateButton")

            if entry.currentVersionNumber != 1 {
                Button {
                    if viewModel.undoCorrection(id: entryId) {
                        _ = stageReviewViewModel?.reload()
                        UIAccessibility.post(notification: .announcement, argument: "已撤销修正")
                    }
                } label: {
                    Label("撤销修正", systemImage: "arrow.uturn.backward")
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.bordered)
                .tint(.indigo)
                .accessibilityIdentifier("detail.undoButton")
            }

            if let errorMessage = viewModel.correctionErrorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("detail.correctionError")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private func localResultsCard(_ entry: TimelineEntry) -> some View {
        let results = viewModel.localResults(for: entry.id)
        let suggested = results.filter { $0.state == .suggested }
        let receipt = viewModel.latestLocalReceipt(for: entry.id)
        return VStack(alignment: .leading, spacing: 12) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 6) {
                Text("本地结果")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("detail.localResults.title")
            } trailing: {
                Text("仅存本机")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Text(LocalResultSummary.detailSummaryText(for: results))
                .font(.subheadline.weight(.medium).monospacedDigit())
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("detail.localResults.summary")

            Text("手动把原文拆成支出候选、咖啡和承诺，或经你同意后分析当前这一条原文。每项可单独修正、撤销；原文不变。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let noteParseViewModel {
                NoteParseSectionView(
                    parseViewModel: noteParseViewModel,
                    entry: entry,
                    isConsentPromptPresented: $isParseConsentPresented,
                    onEditCandidate: { candidate in
                        localResultEditor = .editParseCandidate(candidate)
                    },
                    onContinueAfterConsent: {
                        _ = performContinueParseAfterConsentAction()
                    }
                )
            }

            ForEach(results) { result in
                localResultCard(result)
            }

            Button {
                viewModel.clearLocalResultError()
                viewModel.resetPendingLocalResultsAdd(entryId: entryId)
                localResultEditor = .add
            } label: {
                Label("手动添加三项", systemImage: "plus.circle")
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .tint(.indigo)
            .accessibilityIdentifier("detail.localResults.addButton")

            if !suggested.isEmpty {
                Button {
                    performConfirmLocalResultsAction()
                } label: {
                    Label("确认 \(suggested.count) 项", systemImage: "checkmark.seal")
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .tint(.indigo)
                .accessibilityIdentifier("detail.localResults.confirmButton")
            }

            if let errorMessage = viewModel.localResultErrorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("detail.localResults.error")
            }

            if let matterError = matterViewModel?.errorMessage ?? matterViewModel?.storageErrorMessage {
                Label(matterError, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("detail.localResults.matterError")
            }

            if let receipt {
                localReceiptCard(receipt, entry: entry)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private func localResultCard(_ result: LocalResult) -> some View {
        let categoryId = result.category.rawValue
        return VStack(alignment: .leading, spacing: 8) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 6) {
                Text(result.categoryText)
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("detail.localResult.\(categoryId).category")
            } trailing: {
                Text(result.stateText)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(result.state == .confirmed ? Color.indigo : Color.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color.indigo.opacity(result.state == .confirmed ? 0.12 : 0.06))
                    )
                    .accessibilityIdentifier("detail.localResult.\(categoryId).state")
            }

            Text(result.valueText)
                .font(.title3.weight(.semibold).monospacedDigit())
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("detail.localResult.\(categoryId).value")

            Text(result.sourceText)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("detail.localResult.\(categoryId).source")

            Text(result.noteText)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("detail.localResult.\(categoryId).note")

            localResultActions(result)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(.tertiarySystemGroupedBackground))
        )
    }

    @ViewBuilder
    private func localResultActions(_ result: LocalResult) -> some View {
        let categoryId = result.category.rawValue
        switch result.state {
        case .suggested:
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 8) {
                Button {
                    viewModel.clearLocalResultError()
                    localResultEditor = .edit(result)
                } label: {
                    actionButtonLabel(result.category.editActionTitle)
                }
                .buttonStyle(.bordered)
                .tint(.indigo)
                .accessibilityIdentifier("detail.localResult.\(categoryId).edit")
            } trailing: {
                Button {
                    if viewModel.rejectLocalResult(entryId: entryId, LocalResultGuard(result)) {
                        UIAccessibility.post(notification: .announcement, argument: "已拒绝建议")
                    }
                } label: {
                    actionButtonLabel("拒绝")
                }
                .buttonStyle(.bordered)
                .tint(.indigo)
                .accessibilityIdentifier("detail.localResult.\(categoryId).reject")
            }
        case .confirmed:
            VStack(alignment: .leading, spacing: 8) {
                if result.category == .promise, let matterViewModel {
                    let existingMatter = matterViewModel.matter(forSourceLocalResultId: result.id)
                    Button {
                        matterViewModel.clearError()
                        if let existingMatter {
                            openedMatterId = existingMatter.id
                        } else if let receipt = matterViewModel.promotePromise(localResultId: result.id) {
                            openedMatterId = receipt.matter.id
                            UIAccessibility.post(notification: .announcement, argument: "已转为跟进事项")
                        } else if let error = matterViewModel.errorMessage ?? matterViewModel.storageErrorMessage {
                            UIAccessibility.post(notification: .announcement, argument: error)
                        }
                    } label: {
                        Label(
                            existingMatter != nil ? "查看事项" : "跟进这项承诺",
                            systemImage: existingMatter != nil ? "checklist" : "arrow.up.forward.circle"
                        )
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.indigo)
                    .accessibilityIdentifier("detail.localResult.promise.followUpButton")
                }

                Button {
                    if viewModel.undoLocalResult(entryId: entryId, LocalResultGuard(result)) {
                        _ = matterViewModel?.loadMatters()
                        _ = stageReviewViewModel?.reload()
                        UIAccessibility.post(notification: .announcement, argument: "已撤销确认")
                    }
                } label: {
                    actionButtonLabel("撤销确认")
                }
                .buttonStyle(.bordered)
                .tint(.indigo)
                .accessibilityIdentifier("detail.localResult.\(categoryId).undo")
            }
        case .undone:
            VStack(alignment: .leading, spacing: 8) {
                Text("已撤销确认，可继续查看来源与记录值。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if result.category == .promise,
                   let matterViewModel,
                   let linkedMatter = matterViewModel.matter(forSourceLocalResultId: result.id) {
                    Button {
                        openedMatterId = linkedMatter.id
                    } label: {
                        Label("查看关联事项（\(linkedMatter.state.displayTitle)）", systemImage: linkedMatter.state.systemImage)
                            .font(.subheadline.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.bordered)
                    .tint(.indigo)
                    .accessibilityIdentifier("detail.localResult.promise.viewPausedMatterButton")
                }
            }
        }
    }

    /// Per-item actions keep the same headline weight, 12 pt vertical padding and explicit 44 pt
    /// minimum height as the primary card actions so every touch target meets the 44 pt guideline.
    private func actionButtonLabel(_ title: String) -> some View {
        Text(title)
            .font(.headline)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: 44)
            .padding(.vertical, 12)
    }

    private func localReceiptCard(_ receipt: LocalConfirmationReceipt, entry: TimelineEntry) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.seal.fill")
                    .foregroundStyle(.indigo)
                    .accessibilityHidden(true)
                Text("本地确认收据")
                    .font(.headline)
                    .foregroundStyle(.indigo)
                    .accessibilityIdentifier("detail.localReceipt.title")
            }
            Text("已确认 \(receipt.confirmedCount) 项")
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(.primary)
                .accessibilityIdentifier("detail.localReceipt.confirmedCount")
            Text("确认时间：\(entry.originalTimeZone.format(receipt.confirmedAt, pattern: "yyyy-MM-dd HH:mm"))")
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("detail.localReceipt.time")
            Text(LocalResultSummary.receiptItemsText(for: receipt))
                .font(.subheadline)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("detail.localReceipt.items")
            Text("仅存本机，不会写入任何外部系统。支出仅待核对，不计入正式账本；承诺为本地意图。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("detail.localReceipt.note")
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.indigo.opacity(0.08))
        )
    }

    private func localResultEditorSheet(_ mode: LocalResultEditorMode) -> some View {
        LocalResultEditorSheet(mode: mode) { submission in
            switch submission {
            case .add(let drafts):
                if viewModel.addLocalResults(entryId: entryId, drafts: drafts) != nil {
                    UIAccessibility.post(notification: .announcement, argument: "已添加 \(drafts.count) 项建议")
                    return nil
                }
                return viewModel.localResultErrorMessage ?? "未能保存本地结果，请重试"
            case .edit(let kind):
                switch mode {
                case .edit(let result):
                    if viewModel.editLocalResult(entryId: entryId, LocalResultGuard(result), kind: kind) {
                        UIAccessibility.post(notification: .announcement, argument: "已保存修改")
                        return nil
                    }
                    return viewModel.localResultErrorMessage ?? "未能保存修改，请重试"
                case .editParseCandidate(let candidate):
                    if noteParseViewModel?.editCandidate(entryId: entryId, candidateId: candidate.id, kind: kind) == true {
                        UIAccessibility.post(notification: .announcement, argument: "已保存建议修改")
                        return nil
                    }
                    return noteParseViewModel?.state(for: entryId).errorMessage ?? "未能保存建议修改，请重试"
                case .add:
                    return "未能保存修改，请重试"
                }
            }
        }
    }

    /// Triggers single-note parse after explicit user consent and transitions synchronously into
    /// the visible processing state. Also the measured action for the PA-07 AC6 Release perf test.
    @MainActor
    @discardableResult
    func performContinueParseAfterConsentAction(requestId: String? = nil) -> Task<Void, Never>? {
        guard let noteParseViewModel else { return nil }
        let task = noteParseViewModel.startParseAfterConsent(entryId: entryId, requestId: requestId)
        UIAccessibility.post(notification: .announcement, argument: NoteParseStatus.processing.userMessage)
        return task
    }

    /// Confirms every suggested local result for this entry in one atomic commit and refreshes the
    /// mounted detail (receipt + item states). Also the measured action for the Release perf test.
    @MainActor
    @discardableResult
    func performConfirmLocalResultsAction() -> LocalConfirmationReceipt? {
        viewModel.clearLocalResultError()
        let receipt = viewModel.confirmSuggestedResults(entryId: entryId)
        if let receipt {
            _ = stageReviewViewModel?.reload()
            UIAccessibility.post(notification: .announcement, argument: "已确认 \(receipt.confirmedCount) 项，本地收据已存本机")
        } else if let errorMessage = viewModel.localResultErrorMessage {
            UIAccessibility.post(notification: .announcement, argument: errorMessage)
        }
        return receipt
    }

    private func reviewSettingsCard(_ stageReviewViewModel: StageReviewViewModel) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("回顾设置")
                .font(.headline)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("detail.reviewSettings.title")

            VStack(alignment: .leading, spacing: 6) {
                Text("可见性")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                WrappingRowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                    ForEach(EntryReviewVisibility.allCases) { option in
                        let isSelected = entryVisibility == option
                        Button {
                            if stageReviewViewModel.setEntryMetadata(
                                entryId: entryId,
                                visibility: option,
                                curation: entryCuration
                            ) {
                                entryVisibility = option
                                UIAccessibility.post(notification: .announcement, argument: "已设为\(option.displayTitle)")
                            }
                        } label: {
                            Label(option.displayTitle, systemImage: option.systemImage)
                                .font(.subheadline.weight(isSelected ? .semibold : .regular))
                                .foregroundStyle(isSelected ? Color.white : Color.primary)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 44)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(isSelected ? Color.indigo : Color(.tertiarySystemGroupedBackground))
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("detail.reviewSettings.visibility.\(option.rawValue)")
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("精选与隐藏")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                WrappingRowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                    ForEach(EntryReviewCuration.allCases) { option in
                        let isSelected = entryCuration == option
                        Button {
                            if stageReviewViewModel.setEntryMetadata(
                                entryId: entryId,
                                visibility: entryVisibility,
                                curation: option
                            ) {
                                entryCuration = option
                                UIAccessibility.post(notification: .announcement, argument: "已设为\(option.displayTitle)")
                            }
                        } label: {
                            Label(option.displayTitle, systemImage: option.systemImage)
                                .font(.subheadline.weight(isSelected ? .semibold : .regular))
                                .foregroundStyle(isSelected ? Color.white : Color.primary)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 44)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(isSelected ? Color.indigo : Color(.tertiarySystemGroupedBackground))
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("detail.reviewSettings.curation.\(option.rawValue)")
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
            }

            Text("默认仅自己看；切换到「可分享版本」时排除仅自己看和隐藏记录；隐藏记录不计入回顾统计，原文仍保留在本机。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private func metadataRow(title: String, value: String, identifier: String, monospaced: Bool) -> some View {
        AdaptiveRow(horizontalAlignment: .firstTextBaseline, horizontalSpacing: 12, verticalSpacing: 4) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } trailing: {
            Text(value)
                .font(monospaced ? .subheadline.monospacedDigit() : .subheadline)
                .foregroundStyle(.primary)
                .multilineTextAlignment(dynamicTypeSize.isAccessibilitySize ? .leading : .trailing)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(identifier)
        }
        .accessibilityElement(children: .combine)
    }
}
