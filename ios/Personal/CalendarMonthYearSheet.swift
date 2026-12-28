import SwiftUI
import PersonalCore

struct CalendarMonthYearSheet: View {
    let initialMonth: EventMonth
    let onConfirm: (EventMonth) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var selectedYear: Int
    @State private var selectedMonth: Int

    init(initialMonth: EventMonth, onConfirm: @escaping (EventMonth) -> Void) {
        self.initialMonth = initialMonth
        self.onConfirm = onConfirm
        _selectedYear = State(initialValue: initialMonth.year)
        _selectedMonth = State(initialValue: initialMonth.month)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    yearSelectorCard
                    monthGridCard
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("跳转年月")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: 12) {
                    Button {
                        dismiss()
                    } label: {
                        Text("取消")
                            .font(.headline)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .tint(.indigo)
                    .accessibilityIdentifier("calendar.jump.cancel")

                    Button {
                        onConfirm(EventMonth(year: selectedYear, month: selectedMonth))
                        dismiss()
                    } label: {
                        Text("跳转")
                            .font(.headline)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.indigo)
                    .accessibilityIdentifier("calendar.jump.confirm")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Color(.systemGroupedBackground))
            }
        }
        .presentationDetents([.large])
    }

    private var yearSelectorCard: some View {
        let minYear = EventMonth.supportedYearRange.lowerBound
        let maxYear = EventMonth.supportedYearRange.upperBound
        return VStack(alignment: .leading, spacing: 10) {
            Text("年份")
                .font(.caption)
                .foregroundStyle(.secondary)

            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 10) {
                    Text(verbatim: "\(selectedYear)年")
                        .font(.title3.weight(.semibold).monospacedDigit())
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .accessibilityIdentifier("calendar.jump.yearValue")

                    HStack(spacing: 12) {
                        yearStepButton(
                            systemImage: "minus",
                            identifier: "calendar.jump.yearPrev",
                            label: "减少一年",
                            disabled: selectedYear <= minYear,
                            expandHorizontally: true
                        ) {
                            selectedYear = max(minYear, selectedYear - 1)
                        }

                        yearStepButton(
                            systemImage: "plus",
                            identifier: "calendar.jump.yearNext",
                            label: "增加一年",
                            disabled: selectedYear >= maxYear,
                            expandHorizontally: true
                        ) {
                            selectedYear = min(maxYear, selectedYear + 1)
                        }
                    }
                }
            } else {
                HStack(spacing: 12) {
                    yearStepButton(
                        systemImage: "minus",
                        identifier: "calendar.jump.yearPrev",
                        label: "减少一年",
                        disabled: selectedYear <= minYear,
                        expandHorizontally: false
                    ) {
                        selectedYear = max(minYear, selectedYear - 1)
                    }

                    Text(verbatim: "\(selectedYear)年")
                        .font(.title3.weight(.semibold).monospacedDigit())
                        .frame(maxWidth: .infinity)
                        .accessibilityIdentifier("calendar.jump.yearValue")

                    yearStepButton(
                        systemImage: "plus",
                        identifier: "calendar.jump.yearNext",
                        label: "增加一年",
                        disabled: selectedYear >= maxYear,
                        expandHorizontally: false
                    ) {
                        selectedYear = min(maxYear, selectedYear + 1)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private func yearStepButton(
        systemImage: String,
        identifier: String,
        label: String,
        disabled: Bool,
        expandHorizontally: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.headline)
                .frame(minWidth: 44, maxWidth: expandHorizontally ? .infinity : nil, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .tint(.indigo)
        .disabled(disabled)
        .accessibilityIdentifier(identifier)
        .accessibilityLabel(label)
    }

    private var monthGridCard: some View {
        let columnCount = dynamicTypeSize.isAccessibilitySize ? 1 : 3
        let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: columnCount)
        return VStack(alignment: .leading, spacing: 10) {
            Text("月份")
                .font(.caption)
                .foregroundStyle(.secondary)
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(1...12, id: \.self) { month in
                    let isSelected = month == selectedMonth
                    Button {
                        selectedMonth = month
                    } label: {
                        HStack(spacing: 6) {
                            if isSelected {
                                Image(systemName: "checkmark")
                                    .font(.caption.weight(.bold))
                                    .accessibilityHidden(true)
                            }
                            Text("\(month)月")
                                .font(.subheadline.weight(isSelected ? .semibold : .regular).monospacedDigit())
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .foregroundStyle(isSelected ? Color.white : Color.primary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(isSelected ? Color.indigo : Color(.tertiarySystemGroupedBackground))
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("calendar.jump.month.\(month)")
                    .accessibilityLabel("\(month)月")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }
}
