import SwiftUI
import UIKit
import PersonalCore

/// Inline PA-07 parse flow mounted inside EntryDetailScreen's local results section.
/// Provides explicit single-note send confirmation, non-blocking processing state, candidate
/// review cards with highlighted raw-text evidence spans, disambiguation selection, and
/// fault/timeout recovery that never blocks raw text or manual entry.
struct NoteParseSectionView: View {
    @Bindable var parseViewModel: NoteParseViewModel
    let entry: TimelineEntry
    @Binding var isConsentPromptPresented: Bool
    let onEditCandidate: (NoteParseCandidate) -> Void
    let onContinueAfterConsent: () -> Void

    private var state: NoteParseEntryState {
        parseViewModel.state(for: entry.id)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            analyzeTriggerRow

            if isConsentPromptPresented {
                consentCard
            }

            if state.isProcessing {
                processingBanner
            } else if state.status != .idle {
                statusBanner
            }

            if let errorMessage = state.errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("detail.parse.error")
            }

            if state.status != .confirmed && !state.candidates.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(state.candidates) { candidate in
                        candidateReviewCard(candidate)
                    }

                    if !state.pendingCandidates.isEmpty {
                        if !state.canConfirmPending {
                            Label("请先明确选择歧义金额对应的项，再确认建议", systemImage: "hand.point.up.left")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("detail.parse.disambiguationHint")
                        }

                        Button {
                            if let receipt = parseViewModel.confirmPendingCandidates(entryId: entry.id) {
                                UIAccessibility.post(
                                    notification: .announcement,
                                    argument: "已确认 \(receipt.confirmedCount) 项分析建议，本地收据已存本机"
                                )
                            }
                        } label: {
                            Label("确认 \(state.pendingCandidates.count) 项分析建议", systemImage: "checkmark.seal.fill")
                                .font(.headline)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.indigo)
                        .disabled(!state.canConfirmPending)
                        .accessibilityIdentifier("detail.parse.confirmButton")
                    }
                }
            }

            if let receipt = state.latestReceipt {
                Text("本次分析记录已存本机")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("detail.parse.receiptSummary")
                    .accessibilityValue("协议 v\(receipt.protocolVersion)，通道 \(receipt.channelVersion)，仅保存状态摘要")
            }
        }
        .onAppear {
            parseViewModel.loadState(for: entry.id)
        }
    }

    private var analyzeTriggerRow: some View {
        let isConfirmedCurrent = parseViewModel.isConfirmedForCurrentBasis(entryId: entry.id)
        let title: String
        if isConfirmedCurrent {
            title = "当前结果已确认"
        } else if state.status == .idle {
            title = "分析原文"
        } else {
            title = "重新分析原文"
        }
        return Button {
            isConsentPromptPresented = true
        } label: {
            Label(title, systemImage: isConfirmedCurrent ? "checkmark.circle" : "text.magnifyingglass")
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
        }
        .buttonStyle(.bordered)
        .tint(.indigo)
        .disabled(state.isProcessing || isConfirmedCurrent)
        .accessibilityIdentifier("detail.parse.analyzeButton")
    }

    private var consentCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("发送这条原文进行分析？", systemImage: "lock.shield")
                .font(.headline)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("detail.parse.consent.title")

            Text("仅发送当前这一条原文，不会读取历史记录或其他空间；结果仅生成待确认建议，不自动记账或外发。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("detail.parse.consent.body")

            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 8) {
                Button {
                    isConsentPromptPresented = false
                    parseViewModel.refuseOutboundSend(for: entry.id)
                    UIAccessibility.post(notification: .announcement, argument: "已拒绝外发，未发送任何请求")
                } label: {
                    Text("拒绝外发")
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.bordered)
                .tint(.indigo)
                .accessibilityIdentifier("detail.parse.consent.refuse")
            } trailing: {
                Button {
                    isConsentPromptPresented = false
                    onContinueAfterConsent()
                } label: {
                    Text("继续分析")
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .tint(.indigo)
                .accessibilityIdentifier("detail.parse.consent.continue")
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.indigo.opacity(0.08))
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("detail.parse.consentCard")
    }

    private var processingBanner: some View {
        HStack(alignment: .top, spacing: 10) {
            ProgressView()
                .tint(.indigo)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(NoteParseStatus.processing.userMessage)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("原文与下方手动记录入口保持可用，可随时手动添加。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.indigo.opacity(0.08))
        )
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("detail.parse.processingBanner")
    }

    private var statusBanner: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: statusIconName(for: state.status))
                .foregroundStyle(.indigo)
                .accessibilityHidden(true)
            Text(state.status.userMessage)
                .font(.subheadline)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(.tertiarySystemGroupedBackground))
        )
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("detail.parse.statusBanner")
    }

    private func statusIconName(for status: NoteParseStatus) -> String {
        switch status {
        case .readyForReview, .confirmed:
            return "checkmark.circle.fill"
        case .refused:
            return "hand.raised.fill"
        case .timedOut:
            return "clock.badge.exclamationmark"
        case .unavailable, .noActionableCandidates:
            return "info.circle.fill"
        case .malformed, .staleRejected, .securityBlocked:
            return "exclamationmark.shield.fill"
        case .idle, .processing:
            return "text.magnifyingglass"
        }
    }

    private func candidateReviewCard(_ candidate: NoteParseCandidate) -> some View {
        let categoryId = candidate.category.rawValue
        return VStack(alignment: .leading, spacing: 8) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 6) {
                Text(candidate.category.displayTitle)
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("detail.parse.candidate.\(categoryId).category")
            } trailing: {
                Text(candidate.status.displayTitle)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(candidate.status == .pending ? Color.indigo : Color.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color.indigo.opacity(candidate.status == .pending ? 0.12 : 0.06))
                    )
                    .accessibilityIdentifier("detail.parse.candidate.\(categoryId).status")
            }

            Text(candidate.kind.valueText)
                .font(.title3.weight(.semibold).monospacedDigit())
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("detail.parse.candidate.\(categoryId).value")

            evidenceHighlightView(for: candidate)
                .accessibilityIdentifier("detail.parse.candidate.\(categoryId).evidence")

            Text(candidate.kind.noteText)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if !candidate.disambiguationOptions.isEmpty && candidate.status == .pending {
                disambiguationBlock(for: candidate)
            }

            if candidate.status == .pending {
                AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 8) {
                    Button {
                        onEditCandidate(candidate)
                    } label: {
                        Text(candidate.category.editActionTitle)
                            .font(.headline)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.bordered)
                    .tint(.indigo)
                    .accessibilityIdentifier("detail.parse.candidate.\(categoryId).edit")
                } trailing: {
                    Button {
                        if parseViewModel.rejectCandidate(entryId: entry.id, candidateId: candidate.id) {
                            UIAccessibility.post(notification: .announcement, argument: "已拒绝\(candidate.category.displayTitle)建议")
                        }
                    } label: {
                        Text("拒绝")
                            .font(.headline)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.bordered)
                    .tint(.indigo)
                    .accessibilityIdentifier("detail.parse.candidate.\(categoryId).reject")
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(.tertiarySystemGroupedBackground))
        )
    }

    private func evidenceHighlightView(for candidate: NoteParseCandidate) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("原文依据（第 \(candidate.sourceVersionNumber) 版）")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(highlightedAttributedEvidence(for: candidate.evidenceSpan, in: entry.rawText))
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.indigo.opacity(0.08))
        )
        .accessibilityElement(children: .combine)
    }

    private func highlightedAttributedEvidence(
        for span: NoteParseEvidenceSpan,
        in rawText: String
    ) -> AttributedString {
        var attributed = AttributedString(rawText)
        if let range = span.stringRange(in: rawText),
           let attrStart = AttributedString.Index(range.lowerBound, within: attributed),
           let attrEnd = AttributedString.Index(range.upperBound, within: attributed) {
            attributed[attrStart..<attrEnd].foregroundColor = .indigo
            attributed[attrStart..<attrEnd].backgroundColor = Color.indigo.opacity(0.18)
            attributed[attrStart..<attrEnd].font = .subheadline.weight(.semibold)
        }
        return attributed
    }

    private func disambiguationBlock(for candidate: NoteParseCandidate) -> some View {
        let categoryId = candidate.category.rawValue
        return VStack(alignment: .leading, spacing: 8) {
            if let prompt = candidate.disambiguationPrompt {
                Text(prompt)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("detail.parse.candidate.\(categoryId).disambiguationPrompt")
            }
            ForEach(Array(candidate.disambiguationOptions.enumerated()), id: \.element.id) { index, option in
                let isSelected = candidate.selectedDisambiguationOptionId == option.id
                Button {
                    if parseViewModel.selectDisambiguation(
                        entryId: entry.id,
                        candidateId: candidate.id,
                        optionId: option.id
                    ) {
                        UIAccessibility.post(notification: .announcement, argument: "已选择 \(option.label)")
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(.indigo)
                            .accessibilityHidden(true)
                        Text(option.label)
                            .font(.subheadline.weight(.medium).monospacedDigit())
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(isSelected ? Color.indigo.opacity(0.14) : Color(.secondarySystemGroupedBackground))
                    )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("detail.parse.disambiguation.option.\(index)")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }
}
