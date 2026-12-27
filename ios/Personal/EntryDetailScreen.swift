import SwiftUI
import UIKit
import PersonalCore

struct EntryDetailScreen: View {
    @Bindable var viewModel: TimelineViewModel
    let entryId: UUID
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var isCorrectionSheetPresented = false

    private var entry: TimelineEntry? {
        viewModel.entry(id: entryId)
    }

    var body: some View {
        ScrollView {
            if let entry {
                VStack(alignment: .leading, spacing: 12) {
                    rawTextCard(entry)
                    metadataCard(entry)
                    actionCard(entry)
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
                            UIAccessibility.post(notification: .announcement, argument: "已保存日期修正")
                            return nil
                        }
                        return viewModel.correctionErrorMessage ?? "未能保存日期修正，请重试"
                    }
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
