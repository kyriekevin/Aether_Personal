import SwiftUI
import PersonalCore

struct OccurrenceEditorSheet: View {
    let title: String
    let timeZone: TimeZone
    let today: EventCalendarDay
    let confirmTitle: String
    /// Returns nil when the choice was saved, or a user-facing error message to show inside the sheet.
    let onConfirm: (EventOccurrence) -> String?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var precision: EventDatePrecision
    @State private var selectedDate: Date
    @State private var errorMessage: String?

    init(
        title: String,
        initial: EventOccurrence,
        today: EventCalendarDay,
        referenceDate: Date,
        timeZone: TimeZone,
        confirmTitle: String,
        onConfirm: @escaping (EventOccurrence) -> String?
    ) {
        self.title = title
        self.today = today
        self.timeZone = timeZone
        self.confirmTitle = confirmTitle
        self.onConfirm = onConfirm
        let fallback = today.pickerDate(in: timeZone) ?? referenceDate
        switch initial {
        case .instant(let date):
            _precision = State(initialValue: .instant)
            _selectedDate = State(initialValue: date)
        case .dateOnly(let day):
            _precision = State(initialValue: .dateOnly)
            _selectedDate = State(initialValue: day.pickerDate(in: timeZone) ?? fallback)
        case .undated:
            _precision = State(initialValue: .undated)
            _selectedDate = State(initialValue: fallback)
        }
    }

    private var selectedDay: EventCalendarDay {
        EventCalendarDay(date: selectedDate, timeZone: timeZone)
    }

    private var currentOccurrence: EventOccurrence {
        EventOccurrence(precision: precision, date: selectedDate, timeZone: timeZone)
    }

    private var previewText: String {
        currentOccurrence.displayText(
            style: .summary,
            timeZone: EventTimeZone(timeZone: timeZone, at: selectedDate)
        )
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    precisionSection
                    if precision != .undated {
                        dateSection
                    }
                    if precision == .instant {
                        timeSection
                    }
                    previewCard
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                actionBar
            }
        }
        .environment(\.timeZone, timeZone)
        .environment(\.locale, Locale(identifier: "zh_Hans_CN"))
        .environment(\.calendar, Calendar(identifier: .gregorian))
        .onChange(of: precision) { _, _ in
            errorMessage = nil
        }
    }

    private var actionBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("occurrence.error")
            }
            AdaptiveRow(horizontalSpacing: 12, verticalSpacing: 10) {
                Button {
                    dismiss()
                } label: {
                    Text("取消")
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("occurrence.cancel")
            } trailing: {
                Button {
                    if let message = onConfirm(currentOccurrence) {
                        errorMessage = message
                    } else {
                        dismiss()
                    }
                } label: {
                    Text(confirmTitle)
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .tint(.indigo)
                .accessibilityIdentifier("occurrence.confirm")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private var precisionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("日期方式")
                .font(.headline)
                .foregroundStyle(.secondary)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    precisionButtons
                }
                .fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 8) {
                    precisionButtons
                }
            }
        }
    }

    @ViewBuilder
    private var precisionButtons: some View {
        ForEach([EventDatePrecision.instant, .dateOnly, .undated], id: \.self) { option in
            let selected = precision == option
            Button {
                precision = option
                errorMessage = nil
            } label: {
                Text(option.displayTitle)
                    .font(.subheadline.weight(selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.white : Color.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 12)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(selected ? Color.indigo : Color(.secondarySystemGroupedBackground))
                    )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("occurrence.precision.\(option.rawValue)")
            .accessibilityValue(option.displayTitle)
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
    }

    private var dateSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("发生日期")
                .font(.headline)
                .foregroundStyle(.secondary)

            DatePicker(
                "发生日期",
                selection: $selectedDate,
                displayedComponents: .date
            )
            .datePickerStyle(.compact)
            .labelsHidden()
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("occurrence.datePicker")

            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 8) {
                Button {
                    setDay(today)
                } label: {
                    quickButtonLabel("今天")
                }
                .buttonStyle(.bordered)
                .tint(.indigo)
                .accessibilityIdentifier("occurrence.today")
            } trailing: {
                Button {
                    setDay(today.addingDays(-1))
                } label: {
                    quickButtonLabel("昨天")
                }
                .buttonStyle(.bordered)
                .tint(.indigo)
                .accessibilityIdentifier("occurrence.yesterday")
            }

            Text("当前日期：\(selectedDay.isoString)")
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("occurrence.selectedDay")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private var timeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("发生时间")
                .font(.headline)
                .foregroundStyle(.secondary)
            DatePicker(
                "发生时间",
                selection: $selectedDate,
                displayedComponents: .hourAndMinute
            )
            .datePickerStyle(.wheel)
            .labelsHidden()
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .frame(maxWidth: .infinity)
            .clipped()
            .accessibilityIdentifier("occurrence.timePicker")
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
            Text("将记录为")
                .font(.headline)
                .foregroundStyle(.secondary)
            Text(previewText)
                .font(.headline.monospacedDigit())
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("occurrence.preview")
            Text("原时区：\(timeZone.identifier)")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("occurrence.timezone")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private func quickButtonLabel(_ text: String) -> some View {
        Text(text)
            .font(.subheadline.weight(.semibold))
            .fixedSize(horizontal: false, vertical: true)
            .frame(minWidth: 72)
            .padding(.horizontal, 10)
            .padding(.vertical, 12)
    }

    private func setDay(_ day: EventCalendarDay) {
        if let newDate = day.date(in: timeZone, preservingTimeOf: selectedDate) {
            selectedDate = newDate
            errorMessage = nil
        }
    }
}
