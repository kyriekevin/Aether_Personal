import SwiftUI
import UIKit
import PersonalCore

/// Card layout & 「那年今日」 settings sheet opened from `TodayScreen`.
struct TodayCardManagementSheet: View {
    @Bindable var viewModel: TodayViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var isMuteSheetPresented = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    pinnedCardsSection
                    onThisDaySettingsSection
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("管理今日卡片")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityIdentifier("today.manage.doneButton")
                }
            }
            .sheet(isPresented: $isMuteSheetPresented) {
                TodayOnThisDayMuteSheet(
                    today: viewModel.today,
                    timeZone: viewModel.timeZone
                ) { startDay, endDay, label in
                    if viewModel.addOnThisDayMuteRange(startDay: startDay, endDay: endDay, label: label) != nil {
                        return nil
                    }
                    return viewModel.errorMessage ?? "未能保存屏蔽时间段，请重试"
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("today.manage.sheet")
    }

    private var pinnedCardsSection: some View {
        let cards = viewModel.snapshot.pinnedCards
        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text("固定卡片排序与显示")
                    .font(.headline)
                Text("顺序由你决定并保存在本机；新到期事项不会自动改排你的固定卡片，隐藏卡片也不会删除数据。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 4)

            ForEach(Array(cards.enumerated()), id: \.element.kind) { index, config in
                cardControlRow(config: config, index: index, total: cards.count)
            }
        }
    }

    private func cardControlRow(config: TodayPinnedCardConfig, index: Int, total: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 6) {
                Label("\(index + 1). \(config.kind.displayTitle)", systemImage: config.kind.systemImage)
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            } trailing: {
                Label(
                    config.isHidden ? "已隐藏" : "显示中",
                    systemImage: config.isHidden ? "eye.slash" : "eye"
                )
                .font(.caption.weight(.semibold))
                .foregroundStyle(config.isHidden ? Color.secondary : Color.indigo)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    Capsule(style: .continuous)
                        .fill(config.isHidden ? Color(.tertiarySystemFill) : Color.indigo.opacity(0.12))
                )
            }

            controlButtons(config: config, index: index, total: total)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("today.manage.row.\(config.kind.rawValue)")
    }

    @ViewBuilder
    private func controlButtons(config: TodayPinnedCardConfig, index: Int, total: Int) -> some View {
        let upButton = Button {
            _ = viewModel.movePinnedCard(config.kind, direction: .up)
        } label: {
            Label("上移", systemImage: "arrow.up")
                .font(.subheadline.weight(.semibold))
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : nil, minHeight: 44)
                .padding(.horizontal, 8)
                .fixedSize(horizontal: !dynamicTypeSize.isAccessibilitySize, vertical: false)
        }
        .buttonStyle(.bordered)
        .tint(.indigo)
        .disabled(index == 0)
        .accessibilityIdentifier("today.manage.moveUp.\(config.kind.rawValue)")
        .accessibilityLabel("上移\(config.kind.displayTitle)")

        let downButton = Button {
            _ = viewModel.movePinnedCard(config.kind, direction: .down)
        } label: {
            Label("下移", systemImage: "arrow.down")
                .font(.subheadline.weight(.semibold))
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : nil, minHeight: 44)
                .padding(.horizontal, 8)
                .fixedSize(horizontal: !dynamicTypeSize.isAccessibilitySize, vertical: false)
        }
        .buttonStyle(.bordered)
        .tint(.indigo)
        .disabled(index + 1 >= total)
        .accessibilityIdentifier("today.manage.moveDown.\(config.kind.rawValue)")
        .accessibilityLabel("下移\(config.kind.displayTitle)")

        let hideToggleButton = Button {
            _ = viewModel.setPinnedCardHidden(config.kind, isHidden: !config.isHidden)
        } label: {
            Label(
                config.isHidden ? "恢复显示" : "隐藏",
                systemImage: config.isHidden ? "eye" : "eye.slash"
            )
            .font(.subheadline.weight(.semibold))
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
            .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : nil, minHeight: 44)
            .padding(.horizontal, 8)
            .fixedSize(horizontal: !dynamicTypeSize.isAccessibilitySize, vertical: false)
        }
        .buttonStyle(.bordered)
        .tint(config.isHidden ? .indigo : .secondary)
        .accessibilityIdentifier("today.manage.toggleHide.\(config.kind.rawValue)")
        .accessibilityLabel(config.isHidden ? "恢复显示\(config.kind.displayTitle)" : "隐藏\(config.kind.displayTitle)")

        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) {
                upButton
                downButton
                hideToggleButton
            }
        } else {
            HStack(spacing: 8) {
                upButton
                downButton
                Spacer(minLength: 4)
                hideToggleButton
            }
        }
    }

    private var onThisDaySettingsSection: some View {
        let settings = viewModel.snapshot.onThisDaySettings
        return VStack(alignment: .leading, spacing: 12) {
            Text("「那年今日」低频回忆")
                .font(.headline)
                .padding(.top, 6)
                .padding(.horizontal, 4)

            VStack(alignment: .leading, spacing: 12) {
                Toggle(
                    isOn: Binding(
                        get: { settings.isEnabled },
                        set: { _ = viewModel.setOnThisDayEnabled($0) }
                    )
                ) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("显示「那年今日」")
                            .font(.headline)
                        Text("低频展示往年同月同日的未隐藏记录，不占优先三件额度，也不改动固定卡片排序。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(.indigo)
                .frame(minHeight: 44)
                .accessibilityIdentifier("today.manage.onThisDayToggle")

                Divider()

                Button {
                    isMuteSheetPresented = true
                } label: {
                    Label("新增屏蔽时间段", systemImage: "calendar.badge.minus")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .tint(.indigo)
                .accessibilityIdentifier("today.manage.addMuteButton")

                if settings.mutedRanges.isEmpty {
                    Text("当前未设置屏蔽时间段")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("today.manage.muteEmpty")
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("已屏蔽时间段（共 \(settings.mutedRanges.count) 项）")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)

                        ForEach(settings.mutedRanges) { range in
                            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 6) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(range.rangeDisplayText)
                                        .font(.subheadline.weight(.medium).monospacedDigit())
                                        .fixedSize(horizontal: false, vertical: true)
                                    if let label = range.label, !label.isEmpty {
                                        Text(label)
                                            .font(.footnote)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            } trailing: {
                                Button(role: .destructive) {
                                    _ = viewModel.removeOnThisDayMuteRange(id: range.id)
                                } label: {
                                    Text("移除")
                                        .font(.subheadline.weight(.semibold))
                                        .frame(minWidth: 64, minHeight: 44)
                                }
                                .buttonStyle(.bordered)
                                .accessibilityIdentifier("today.manage.removeMuteButton")
                            }
                            .accessibilityElement(children: .contain)
                            .accessibilityIdentifier("today.manage.muteRow")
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
    }
}

/// Sheet to configure an inclusive muted date range for the low-frequency 「那年今日」 card (AC6).
struct TodayOnThisDayMuteSheet: View {
    let today: EventCalendarDay
    let timeZone: TimeZone
    let onConfirm: (EventCalendarDay, EventCalendarDay, String?) -> String?

    @Environment(\.dismiss) private var dismiss
    @State private var startDate: Date
    @State private var endDate: Date
    @State private var labelText = ""
    @State private var selectedPreset: String? = "7d"
    @State private var validationError: String?

    init(
        today: EventCalendarDay,
        timeZone: TimeZone,
        onConfirm: @escaping (EventCalendarDay, EventCalendarDay, String?) -> String?
    ) {
        self.today = today
        self.timeZone = timeZone
        self.onConfirm = onConfirm
        let defaultStart = today.pickerDate(in: timeZone) ?? Date()
        let defaultEnd = today.addingDays(6).pickerDate(in: timeZone) ?? defaultStart
        _startDate = State(initialValue: defaultStart)
        _endDate = State(initialValue: defaultEnd)
    }

    private var selectedStartDay: EventCalendarDay {
        EventCalendarDay(date: startDate, timeZone: timeZone)
    }

    private var selectedEndDay: EventCalendarDay {
        EventCalendarDay(date: endDate, timeZone: timeZone)
    }

    var body: some View {
        MatterSheetScaffold(
            title: "屏蔽「那年今日」时间段",
            cancelIdentifier: "today.mute.cancelButton",
            confirmTitle: "保存屏蔽时间段",
            confirmIdentifier: "today.mute.confirmButton",
            validationError: validationError,
            errorIdentifier: "today.mute.error"
        ) {
            if let error = onConfirm(selectedStartDay, selectedEndDay, labelText) {
                validationError = error
            } else {
                dismiss()
            }
        } content: {
            Text("屏蔽期内（含起止日）不会显示「那年今日」，重启后持续生效。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            let sevenDayEnd = today.addingDays(6)
            MatterPresetOptionRow(
                title: "屏蔽今天起 7 天",
                formattedDate: "\(today.isoString) 至 \(sevenDayEnd.isoString)",
                isSelected: selectedPreset == "7d",
                identifier: "today.mute.preset.7d"
            ) {
                selectedPreset = "7d"
                startDate = today.pickerDate(in: timeZone) ?? startDate
                endDate = sevenDayEnd.pickerDate(in: timeZone) ?? endDate
            }

            let thirtyDayEnd = today.addingDays(29)
            MatterPresetOptionRow(
                title: "屏蔽今天起 30 天",
                formattedDate: "\(today.isoString) 至 \(thirtyDayEnd.isoString)",
                isSelected: selectedPreset == "30d",
                identifier: "today.mute.preset.30d"
            ) {
                selectedPreset = "30d"
                startDate = today.pickerDate(in: timeZone) ?? startDate
                endDate = thirtyDayEnd.pickerDate(in: timeZone) ?? endDate
            }

            let yearEnd = EventCalendarDay(year: today.year, month: 12, day: 31)
            MatterPresetOptionRow(
                title: "屏蔽至本年底",
                formattedDate: "\(today.isoString) 至 \(yearEnd.isoString)",
                isSelected: selectedPreset == "yearEnd",
                identifier: "today.mute.preset.yearEnd"
            ) {
                selectedPreset = "yearEnd"
                startDate = today.pickerDate(in: timeZone) ?? startDate
                endDate = yearEnd.pickerDate(in: timeZone) ?? endDate
            }

            DatePicker(
                "开始日期",
                selection: Binding(
                    get: { startDate },
                    set: {
                        selectedPreset = nil
                        startDate = $0
                    }
                ),
                displayedComponents: [.date]
            )
            .environment(\.timeZone, timeZone)
            .accessibilityIdentifier("today.mute.startPicker")

            DatePicker(
                "结束日期",
                selection: Binding(
                    get: { endDate },
                    set: {
                        selectedPreset = nil
                        endDate = $0
                    }
                ),
                displayedComponents: [.date]
            )
            .environment(\.timeZone, timeZone)
            .accessibilityIdentifier("today.mute.endPicker")

            VStack(alignment: .leading, spacing: 6) {
                Text("备注（可选）")
                    .font(.subheadline.weight(.semibold))
                TextField("例如 假期静默", text: $labelText)
                    .textFieldStyle(.roundedBorder)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("today.mute.labelField")
            }
        }
    }
}

/// Full list of all due matters surfaced from Today's "查看全部到期" overflow button (AC1).
struct TodayAllDueMattersSheet: View {
    @Bindable var todayViewModel: TodayViewModel
    let matterViewModel: MatterViewModel?
    let timelineViewModel: TimelineViewModel?
    let noteParseViewModel: NoteParseViewModel?
    let onComplete: (TodayDueMatterItem) -> Void
    let onSnooze: (TodayDueMatterItem) -> Void
    let onDismissToday: (TodayDueMatterItem) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("按已到期优先、再按今天将到期排序；平手按稳定标识，确保重启顺序一致。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4)

                    if todayViewModel.snapshot.allDueMatters.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Label("已没有到期事项", systemImage: "checkmark.circle")
                                .font(.headline)
                            Text("你可以关闭此页面回到今日。")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .fill(Color(.secondarySystemGroupedBackground))
                        )
                        .accessibilityIdentifier("today.allDue.empty")
                    } else {
                        ForEach(todayViewModel.snapshot.allDueMatters) { item in
                            TodayDueMatterRowCard(
                                item: item,
                                matterViewModel: matterViewModel,
                                timelineViewModel: timelineViewModel,
                                noteParseViewModel: noteParseViewModel,
                                idPrefix: "today.allDue.matter",
                                onComplete: { onComplete(item) },
                                onSnooze: { onSnooze(item) },
                                onDismissToday: { onDismissToday(item) }
                            )
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("全部到期事项（共 \(todayViewModel.snapshot.allDueMatters.count) 项）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { dismiss() }
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityIdentifier("today.allDue.closeButton")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("today.allDue.sheet")
    }
}
