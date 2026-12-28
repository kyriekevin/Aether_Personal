import SwiftUI
import PersonalCore

struct CalendarMonthYearSheet: View {
    let initialMonth: EventMonth
    let onConfirm: (Int, Int) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedYear: Int
    @State private var selectedMonth: Int

    private static let minYear = 1900
    private static let maxYear = 2200

    init(initialMonth: EventMonth, onConfirm: @escaping (Int, Int) -> Void) {
        self.initialMonth = initialMonth
        self.onConfirm = onConfirm
        _selectedYear = State(initialValue: initialMonth.year)
        _selectedMonth = State(initialValue: initialMonth.month)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    yearSelectorCard
                    monthGridCard
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("跳转年月")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        dismiss()
                    } label: {
                        Text("取消")
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .tint(.indigo)
                    .accessibilityIdentifier("calendar.jump.cancel")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        onConfirm(selectedYear, selectedMonth)
                        dismiss()
                    } label: {
                        Text("跳转")
                            .font(.headline)
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .tint(.indigo)
                    .accessibilityIdentifier("calendar.jump.confirm")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var yearSelectorCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("年份")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Button {
                    selectedYear = max(Self.minYear, selectedYear - 1)
                } label: {
                    Image(systemName: "minus")
                        .font(.headline)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .tint(.indigo)
                .disabled(selectedYear <= Self.minYear)
                .accessibilityIdentifier("calendar.jump.yearPrev")
                .accessibilityLabel("减少一年")

                Text(verbatim: "\(selectedYear)年")
                    .font(.title3.weight(.semibold).monospacedDigit())
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("calendar.jump.yearValue")

                Button {
                    selectedYear = min(Self.maxYear, selectedYear + 1)
                } label: {
                    Image(systemName: "plus")
                        .font(.headline)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .tint(.indigo)
                .disabled(selectedYear >= Self.maxYear)
                .accessibilityIdentifier("calendar.jump.yearNext")
                .accessibilityLabel("增加一年")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private var monthGridCard: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 3)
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
                        HStack(spacing: 4) {
                            if isSelected {
                                Image(systemName: "checkmark")
                                    .font(.caption.weight(.bold))
                                    .accessibilityHidden(true)
                            }
                            Text("\(month)月")
                                .font(.subheadline.weight(isSelected ? .semibold : .regular).monospacedDigit())
                        }
                        .foregroundStyle(isSelected ? Color.white : Color.primary)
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
