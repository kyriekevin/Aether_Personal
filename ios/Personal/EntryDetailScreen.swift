import SwiftUI
import PersonalCore

struct EntryDetailScreen: View {
    let entry: TimelineEntry
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                rawTextCard
                metadataCard
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("记录详情")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var rawTextCard: some View {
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

    private var metadataCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("记录信息")
                .font(.headline)
                .foregroundStyle(.secondary)

            metadataRow(
                title: "发生时间",
                value: TimelineDateFormatter.formatOccurred(entry),
                identifier: "detail.occurredAt",
                monospaced: true
            )
            Divider()
            metadataRow(
                title: "原时区",
                value: TimelineDateFormatter.formatTimeZone(entry),
                identifier: "detail.timezone",
                monospaced: true
            )
            Divider()
            metadataRow(
                title: "接收时间",
                value: TimelineDateFormatter.formatReceived(entry),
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
        } trailing: {
            Text(value)
                .font(monospaced ? .subheadline.monospacedDigit() : .subheadline)
                .foregroundStyle(.primary)
                .multilineTextAlignment(dynamicTypeSize.isAccessibilitySize ? .leading : .trailing)
                .accessibilityIdentifier(identifier)
        }
        .accessibilityElement(children: .combine)
    }
}
