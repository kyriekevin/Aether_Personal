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
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    Text("原文")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                    ReceiptStatusBadge(status: entry.receiptStatus)
                        .accessibilityIdentifier("detail.status")
                }
            } else {
                HStack(spacing: 8) {
                    Text("原文")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    ReceiptStatusBadge(status: entry.receiptStatus)
                        .accessibilityIdentifier("detail.status")
                }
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

    @ViewBuilder
    private func metadataRow(title: String, value: String, identifier: String, monospaced: Bool) -> some View {
        let valueView = Text(value)
            .font(monospaced ? .subheadline.monospacedDigit() : .subheadline)
            .foregroundStyle(.primary)
            .multilineTextAlignment(dynamicTypeSize.isAccessibilitySize ? .leading : .trailing)
            .accessibilityIdentifier(identifier)

        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                valueView
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                valueView
            }
            .accessibilityElement(children: .combine)
        }
    }
}
