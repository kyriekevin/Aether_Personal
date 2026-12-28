import SwiftUI
import UIKit
import PersonalCore

struct StageMetricSourcesSheet: View {
    @Bindable var stageReviewViewModel: StageReviewViewModel
    let metricKind: StageReviewMetricKind
    let timelineViewModel: TimelineViewModel?
    let noteParseViewModel: NoteParseViewModel?
    let matterViewModel: MatterViewModel?
    var onEntriesMutated: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var selectedEntryId: UUID?

    private var metric: StageReviewMetric {
        stageReviewViewModel.summary?.metric(for: metricKind)
            ?? StageReviewMetric(kind: metricKind, sourceRecords: [])
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    summaryCard
                    basisCard
                    sourcesSection
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle(metricKind.displayTitle)
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                Button {
                    dismiss()
                } label: {
                    Text("完成")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .tint(.indigo)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.bar)
                .accessibilityIdentifier("review.sources.close")
            }
            .navigationDestination(item: $selectedEntryId) { entryId in
                if let timelineViewModel {
                    EntryDetailScreen(
                        viewModel: timelineViewModel,
                        entryId: entryId,
                        noteParseViewModel: noteParseViewModel,
                        matterViewModel: matterViewModel,
                        stageReviewViewModel: stageReviewViewModel
                    )
                }
            }
            .onChange(of: selectedEntryId) { _, newValue in
                if newValue == nil {
                    _ = timelineViewModel?.loadEntries()
                    _ = matterViewModel?.loadMatters()
                    _ = stageReviewViewModel.reload()
                    onEntriesMutated?()
                }
            }
        }
    }

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: metricKind.systemImage)
                    .foregroundStyle(.indigo)
                    .accessibilityHidden(true)
                Text(metricKind.displayTitle)
                    .font(.headline)
                    .foregroundStyle(.secondary)
            }

            Text(metric.formattedValue)
                .font(.title2.weight(.bold).monospacedDigit())
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("review.sources.metricValue")

            if let secondary = metric.secondaryValueText {
                Text(secondary)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("review.sources.metricSecondary")
            }

            if let summary = stageReviewViewModel.summary {
                Text("\(summary.range.displayTitle(for: summary.preset)) · \(summary.mode.displayTitle)")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("review.sources.scopeSummary")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private var basisCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("计算口径", systemImage: "info.circle")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.indigo)
            Text(metric.basisDescription)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("review.sources.basis")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    @ViewBuilder
    private var sourcesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("来源记录（\(metric.sourceRecords.count) 条）")
                .font(.headline)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("review.sources.countHeader")

            if metric.sourceRecords.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("当前区间没有符合口径的来源记录")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text("缺值保持为空，不会自动记为零。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Color(.secondarySystemGroupedBackground))
                )
                .accessibilityIdentifier("review.sources.empty")
            } else {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(metric.sourceRecords.enumerated()), id: \.element.id) { index, record in
                        sourceRow(record, index: index)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func sourceRow(_ record: StageReviewSourceRecord, index: Int) -> some View {
        let canOpenDetail = record.entryId != nil && timelineViewModel != nil
        if canOpenDetail, let entryId = record.entryId {
            Button {
                _ = timelineViewModel?.loadEntries()
                selectedEntryId = entryId
            } label: {
                sourceRowContent(record, showChevron: true)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("review.sourceRow.\(index)")
        } else {
            sourceRowContent(record, showChevron: false)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("review.sourceRow.\(index)")
        }
    }

    private func sourceRowContent(_ record: StageReviewSourceRecord, showChevron: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                Text("\(record.occurredDay.isoString) · \(record.timeText)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            } trailing: {
                HStack(spacing: 4) {
                    Text(record.valueText)
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.indigo)
                    if showChevron {
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                }
            }

            Text(record.title)
                .font(.body)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

            WrappingRowLayout(horizontalSpacing: 8, verticalSpacing: 4) {
                Text(record.subtitle)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Label(record.visibility.displayTitle, systemImage: record.visibility.systemImage)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)

                if record.curation == .featured {
                    Label(record.curation.displayTitle, systemImage: record.curation.systemImage)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.indigo)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .contentShape(Rectangle())
    }
}

struct CustomStageRangeSheet: View {
    let initialStartDay: EventCalendarDay
    let initialEndDay: EventCalendarDay
    let timeZone: TimeZone
    let onApply: (EventCalendarDay, EventCalendarDay) -> String?

    @Environment(\.dismiss) private var dismiss
    @State private var startDate: Date
    @State private var endDate: Date
    @State private var errorMessage: String?

    init(
        initialStartDay: EventCalendarDay,
        initialEndDay: EventCalendarDay,
        timeZone: TimeZone,
        onApply: @escaping (EventCalendarDay, EventCalendarDay) -> String?
    ) {
        self.initialStartDay = initialStartDay
        self.initialEndDay = initialEndDay
        self.timeZone = timeZone
        self.onApply = onApply
        _startDate = State(initialValue: initialStartDay.pickerDate(in: timeZone) ?? Date())
        _endDate = State(initialValue: initialEndDay.pickerDate(in: timeZone) ?? Date())
    }

    private var startDay: EventCalendarDay {
        EventCalendarDay(date: startDate, timeZone: timeZone)
    }

    private var endDay: EventCalendarDay {
        EventCalendarDay(date: endDate, timeZone: timeZone)
    }

    private var validRange: StageReviewRange? {
        StageReviewRange.custom(startDay: startDay, endDay: endDay)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    dayCard(
                        title: "开始日期（包含当天）",
                        day: startDay,
                        dateBinding: $startDate,
                        valueIdentifier: "review.customRange.startDayValue",
                        prevIdentifier: "review.customRange.startPrevDay",
                        nextIdentifier: "review.customRange.startNextDay",
                        pickerIdentifier: "review.customRange.startPicker",
                        shift: { delta in
                            let target = startDay.addingDays(delta)
                            if let pickerDate = target.pickerDate(in: timeZone) {
                                startDate = pickerDate
                            }
                            errorMessage = nil
                        }
                    )

                    dayCard(
                        title: "结束日期（不含当天，左闭右开）",
                        day: endDay,
                        dateBinding: $endDate,
                        valueIdentifier: "review.customRange.endDayValue",
                        prevIdentifier: "review.customRange.endPrevDay",
                        nextIdentifier: "review.customRange.endNextDay",
                        pickerIdentifier: "review.customRange.endPicker",
                        shift: { delta in
                            let target = endDay.addingDays(delta)
                            if let pickerDate = target.pickerDate(in: timeZone) {
                                endDate = pickerDate
                            }
                            errorMessage = nil
                        }
                    )

                    previewCard
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("自定义阶段区间")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                actionBar
            }
        }
        .environment(\.timeZone, timeZone)
        .environment(\.locale, Locale(identifier: "zh_Hans_CN"))
        .environment(\.calendar, Calendar(identifier: .gregorian))
    }

    private func dayCard(
        title: String,
        day: EventCalendarDay,
        dateBinding: Binding<Date>,
        valueIdentifier: String,
        prevIdentifier: String,
        nextIdentifier: String,
        pickerIdentifier: String,
        shift: @escaping (Int) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.headline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Text(day.isoString)
                .font(.title3.weight(.semibold).monospacedDigit())
                .foregroundStyle(.primary)
                .accessibilityIdentifier(valueIdentifier)

            DatePicker(title, selection: dateBinding, displayedComponents: .date)
                .datePickerStyle(.compact)
                .labelsHidden()
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .accessibilityIdentifier(pickerIdentifier)

            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 8) {
                Button {
                    shift(-1)
                } label: {
                    Label("前一天", systemImage: "minus.circle")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .tint(.indigo)
                .accessibilityIdentifier(prevIdentifier)
            } trailing: {
                Button {
                    shift(1)
                } label: {
                    Label("后一天", systemImage: "plus.circle")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .tint(.indigo)
                .accessibilityIdentifier(nextIdentifier)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private var previewCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("区间预览")
                .font(.headline)
                .foregroundStyle(.secondary)
            if let validRange {
                Text(validRange.halfOpenNotation)
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.indigo)
                    .accessibilityIdentifier("review.customRange.previewNotation")
                Text("包含 \(validRange.startDay.isoString) 至 \(validRange.inclusiveEndDay.isoString)（共 \(validRange.dayCount) 天），不含 \(validRange.endDay.isoString)。")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("review.customRange.previewDetail")
            } else {
                Label(StageReviewRange.invalidRangeMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("review.customRange.invalidHint")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private var actionBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("review.customRange.error")
            }
            AdaptiveRow(horizontalSpacing: 12, verticalSpacing: 10) {
                Button {
                    dismiss()
                } label: {
                    Text("取消")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .tint(.indigo)
                .accessibilityIdentifier("review.customRange.cancel")
            } trailing: {
                Button {
                    if let message = onApply(startDay, endDay) {
                        errorMessage = message
                    } else {
                        dismiss()
                    }
                } label: {
                    Text("应用区间")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .tint(.indigo)
                .accessibilityIdentifier("review.customRange.apply")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }
}
