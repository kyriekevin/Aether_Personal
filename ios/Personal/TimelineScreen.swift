import SwiftUI
import UIKit
import PersonalCore

struct TimelineScreen: View {
    @Bindable var viewModel: TimelineViewModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @FocusState private var isComposerFocused: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 12) {
                    composerCard

                    if viewModel.entries.isEmpty {
                        emptyStateCard
                    } else {
                        ForEach(viewModel.entries) { entry in
                            NavigationLink(value: entry) {
                                EntryCardView(entry: entry)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("时光")
            .navigationDestination(for: TimelineEntry.self) { entry in
                EntryDetailScreen(entry: entry)
            }
        }
    }

    private var composerCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            ZStack(alignment: .topLeading) {
                if viewModel.draftText.isEmpty {
                    Text("记下此刻发生的事…")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 12)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }

                TextEditor(text: $viewModel.draftText)
                    .font(.body)
                    .frame(minHeight: dynamicTypeSize.isAccessibilitySize ? 110 : 88)
                    .scrollContentBackground(.hidden)
                    .padding(4)
                    .focused($isComposerFocused)
                    .accessibilityIdentifier("timeline.composer.input")
                    .accessibilityLabel("记录输入框")
            }
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(.tertiarySystemGroupedBackground))
            )

            composerActionRow

            if let errorMessage = viewModel.saveErrorMessage {
                errorBanner(message: errorMessage)
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    @ViewBuilder
    private var composerActionRow: some View {
        let localHint = Label("离线也会立刻存到本机", systemImage: "internaldrive")
            .font(.footnote)
            .foregroundStyle(.secondary)

        let saveButton = Button {
            handleSave()
        } label: {
            Text("保存")
                .font(.headline)
                .frame(minWidth: 84, minHeight: 44)
                .padding(.horizontal, 12)
        }
        .buttonStyle(.borderedProminent)
        .tint(.indigo)
        .disabled(!viewModel.canSubmit)
        .accessibilityIdentifier("timeline.composer.saveButton")
        .accessibilityLabel("保存")
        .accessibilityHint(viewModel.canSubmit ? "立即保存到本机" : "输入内容后可保存")

        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 10) {
                localHint
                saveButton
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            HStack(spacing: 12) {
                localHint
                Spacer(minLength: 8)
                saveButton
            }
        }
    }

    private func errorBanner(message: String) -> some View {
        let labelView = Label(message, systemImage: "exclamationmark.triangle.fill")
            .font(.subheadline)
            .foregroundStyle(.primary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("timeline.error.message")

        let retryButton = Button {
            handleRetry()
        } label: {
            Text("重试")
                .font(.subheadline.weight(.semibold))
                .frame(minWidth: 72, minHeight: 44)
                .padding(.horizontal, 10)
        }
        .buttonStyle(.borderedProminent)
        .tint(.indigo)
        .accessibilityIdentifier("timeline.error.retryButton")
        .accessibilityLabel("重试保存")

        return Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 10) {
                    labelView
                    retryButton
                }
            } else {
                HStack(spacing: 12) {
                    labelView
                    Spacer(minLength: 8)
                    retryButton
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(.systemOrange).opacity(0.14))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color(.systemOrange).opacity(0.4), lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("timeline.error.banner")
    }

    private var emptyStateCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("还没有记录", systemImage: "doc.text")
                .font(.headline)
                .foregroundStyle(.primary)
            Text("断网也能直接写下，保存后会立刻在本机留存回执。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("timeline.emptyState")
    }

    private func handleSave() {
        isComposerFocused = false
        if let receipt = viewModel.submitDraft() {
            UIAccessibility.post(
                notification: .announcement,
                argument: "\(receipt.entry.receiptStatus.displayTitle)"
            )
        } else if let err = viewModel.saveErrorMessage {
            UIAccessibility.post(
                notification: .announcement,
                argument: "\(err)，可点重试"
            )
        }
    }

    private func handleRetry() {
        isComposerFocused = false
        if let receipt = viewModel.retrySubmit() {
            UIAccessibility.post(
                notification: .announcement,
                argument: "\(receipt.entry.receiptStatus.displayTitle)"
            )
        } else if let err = viewModel.saveErrorMessage {
            UIAccessibility.post(
                notification: .announcement,
                argument: "\(err)，可点重试"
            )
        }
    }
}

struct EntryCardView: View {
    let entry: TimelineEntry
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let timeText = TimelineDateFormatter.formatOccurred(entry)
        VStack(alignment: .leading, spacing: 10) {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 6) {
                    Text(timeText)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    ReceiptStatusBadge(status: entry.receiptStatus)
                }
            } else {
                HStack(alignment: .center, spacing: 8) {
                    Text(timeText)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    ReceiptStatusBadge(status: entry.receiptStatus)
                }
            }

            Text(entry.summary)
                .font(.body)
                .foregroundStyle(.primary)
                .multilineTextAlignment(.leading)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 6 : 3)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("timeline.entry.card")
        .accessibilityLabel("\(timeText)，\(entry.summary)")
        .accessibilityValue(entry.receiptStatus.displayTitle)
        .accessibilityHint("轻点查看记录详情")
    }
}

struct ReceiptStatusBadge: View {
    let status: ReceiptStatus

    var body: some View {
        Label(status.displayTitle, systemImage: "checkmark.circle.fill")
            .font(.footnote.weight(.medium))
            .foregroundStyle(.indigo)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(
                Capsule(style: .continuous)
                    .fill(Color.indigo.opacity(0.12))
            )
            .accessibilityIdentifier("timeline.entry.status")
    }
}

enum TimelineDateFormatter {
    static func formatOccurred(_ entry: TimelineEntry) -> String {
        format(date: entry.occurredAt, timeZoneId: entry.originalTimeZoneId, utcOffsetSeconds: entry.originalUtcOffsetSeconds)
    }

    static func formatReceived(_ entry: TimelineEntry) -> String {
        format(date: entry.receivedAt, timeZoneId: entry.originalTimeZoneId, utcOffsetSeconds: entry.originalUtcOffsetSeconds)
    }

    static func formatTimeZone(_ entry: TimelineEntry) -> String {
        let sign = entry.originalUtcOffsetSeconds >= 0 ? "+" : "-"
        let absSeconds = abs(entry.originalUtcOffsetSeconds)
        let hours = absSeconds / 3600
        let minutes = (absSeconds % 3600) / 60
        let offset = String(format: "UTC%@%02d:%02d", sign, hours, minutes)
        return "\(entry.originalTimeZoneId) (\(offset))"
    }

    private static func format(date: Date, timeZoneId: String, utcOffsetSeconds: Int) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "zh_Hans_CN")
        formatter.timeZone = TimeZone(identifier: timeZoneId) ?? TimeZone(secondsFromGMT: utcOffsetSeconds) ?? .current
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }
}
