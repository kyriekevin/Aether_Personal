import SwiftUI
import UIKit
import PersonalCore

struct TimelineScreen: View {
    @Bindable var viewModel: TimelineViewModel
    // Optional only so PA-01-only harnesses/tests can mount the timeline without the 空间 entry;
    // the app always passes a SpacesViewModel.
    let spacesViewModel: SpacesViewModel?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @FocusState private var isComposerFocused: Bool

    init(viewModel: TimelineViewModel, spacesViewModel: SpacesViewModel? = nil) {
        self.viewModel = viewModel
        self.spacesViewModel = spacesViewModel
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 12) {
                    composerCard

                    if let storageError = viewModel.storageErrorMessage {
                        storageErrorCard(message: storageError)
                    }

                    if !viewModel.entries.isEmpty {
                        ForEach(viewModel.entries) { entry in
                            NavigationLink(value: entry) {
                                EntryCardView(entry: entry)
                            }
                            .buttonStyle(.plain)
                        }
                    } else if viewModel.storageErrorMessage == nil {
                        emptyStateCard
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("时光")
            .toolbar {
                if let spacesViewModel {
                    ToolbarItem(placement: .topBarTrailing) {
                        NavigationLink {
                            SpacesScreen(viewModel: spacesViewModel)
                        } label: {
                            Label("空间", systemImage: "square.stack.3d.up")
                        }
                        .accessibilityIdentifier("timeline.openSpaces")
                    }
                }
            }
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

    private var composerActionRow: some View {
        AdaptiveRow(horizontalSpacing: 12, verticalSpacing: 10) {
            Label("离线也会立刻存到本机", systemImage: "internaldrive")
                .font(.footnote)
                .foregroundStyle(.secondary)
        } trailing: {
            Button {
                handleSubmit()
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
        }
    }

    private func errorBanner(message: String) -> some View {
        AdaptiveRow(horizontalSpacing: 12, verticalSpacing: 10) {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("timeline.error.message")
        } trailing: {
            Button {
                handleSubmit()
            } label: {
                Text("重试")
                    .font(.subheadline.weight(.semibold))
                    .frame(minWidth: 72, minHeight: 44)
                    .padding(.horizontal, 10)
            }
            .buttonStyle(.borderedProminent)
            .tint(.indigo)
            .disabled(!viewModel.canRetry)
            .accessibilityIdentifier("timeline.error.retryButton")
            .accessibilityLabel("重试保存")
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

    private func storageErrorCard(message: String) -> some View {
        AdaptiveRow(horizontalSpacing: 12, verticalSpacing: 10) {
            Label(message, systemImage: "externaldrive.badge.exclamationmark")
                .font(.subheadline)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("timeline.storageError.message")
        } trailing: {
            Button {
                handleReload()
            } label: {
                Text("重试加载")
                    .font(.subheadline.weight(.semibold))
                    .frame(minWidth: 84, minHeight: 44)
                    .padding(.horizontal, 10)
            }
            .buttonStyle(.borderedProminent)
            .tint(.indigo)
            .accessibilityIdentifier("timeline.storageError.retryButton")
            .accessibilityLabel("重试加载本机档案")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.systemOrange).opacity(0.14))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color(.systemOrange).opacity(0.4), lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("timeline.storageError.banner")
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

    @MainActor
    @discardableResult
    func performSubmitAction() -> SaveReceipt? {
        let receipt = viewModel.submitDraft()
        if let receipt {
            UIAccessibility.post(
                notification: .announcement,
                argument: receipt.entry.receiptStatus.displayTitle
            )
        } else if let err = viewModel.saveErrorMessage {
            UIAccessibility.post(
                notification: .announcement,
                argument: "\(err)，可点重试"
            )
        }
        return receipt
    }

    private func handleSubmit() {
        isComposerFocused = false
        _ = performSubmitAction()
    }

    private func handleReload() {
        let loaded = viewModel.loadEntries()
        if loaded {
            UIAccessibility.post(notification: .announcement, argument: "本机档案已重新加载")
        } else if let err = viewModel.storageErrorMessage {
            UIAccessibility.post(notification: .announcement, argument: err)
        }
    }
}

struct EntryCardView: View {
    let entry: TimelineEntry
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let timeText = TimelineDateFormatter.formatOccurred(entry)
        VStack(alignment: .leading, spacing: 10) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 6) {
                Text(timeText)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } trailing: {
                ReceiptStatusBadge(status: entry.receiptStatus)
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

@MainActor
enum TimelineDateFormatter {
    private static let gregorianCalendar = Calendar(identifier: .gregorian)
    private static let zhLocale = Locale(identifier: "zh_Hans_CN")
    private static var formatterCache: [String: DateFormatter] = [:]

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
        let key = "\(timeZoneId)|\(utcOffsetSeconds)"
        let formatter: DateFormatter
        if let cached = formatterCache[key] {
            formatter = cached
        } else {
            let created = DateFormatter()
            created.calendar = gregorianCalendar
            created.locale = zhLocale
            created.timeZone = TimeZone(identifier: timeZoneId) ?? TimeZone(secondsFromGMT: utcOffsetSeconds) ?? .current
            created.dateFormat = "yyyy-MM-dd HH:mm"
            formatterCache[key] = created
            formatter = created
        }
        return formatter.string(from: date)
    }
}
