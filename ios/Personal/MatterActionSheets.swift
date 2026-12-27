import SwiftUI
import PersonalCore

struct MatterSheetScaffold<Content: View>: View {
    let title: String
    let cancelIdentifier: String
    let confirmTitle: String
    let confirmIdentifier: String
    let confirmRole: ButtonRole?
    let validationError: String?
    let errorIdentifier: String?
    let onConfirm: () -> Void
    @ViewBuilder let content: () -> Content

    @Environment(\.dismiss) private var dismiss

    init(
        title: String,
        cancelIdentifier: String,
        confirmTitle: String,
        confirmIdentifier: String,
        confirmRole: ButtonRole? = nil,
        validationError: String?,
        errorIdentifier: String? = nil,
        onConfirm: @escaping () -> Void,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.cancelIdentifier = cancelIdentifier
        self.confirmTitle = confirmTitle
        self.confirmIdentifier = confirmIdentifier
        self.confirmRole = confirmRole
        self.validationError = validationError
        self.errorIdentifier = errorIdentifier
        self.onConfirm = onConfirm
        self.content = content
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    content()

                    if let validationError {
                        let label = Label(validationError, systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                        if let errorIdentifier {
                            label.accessibilityIdentifier(errorIdentifier)
                        } else {
                            label
                        }
                    }

                    confirmButton
                }
                .padding(16)
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .accessibilityIdentifier(cancelIdentifier)
                }
            }
        }
    }

    @ViewBuilder
    private var confirmButton: some View {
        if let confirmRole {
            Button(role: confirmRole, action: onConfirm) {
                Text(confirmTitle)
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier(confirmIdentifier)
        } else {
            Button(action: onConfirm) {
                Text(confirmTitle)
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .tint(.indigo)
            .accessibilityIdentifier(confirmIdentifier)
        }
    }
}

struct MatterPresetOptionRow: View {
    let title: String
    let formattedDate: String
    let isSelected: Bool
    let identifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                Label(
                    title,
                    systemImage: isSelected ? "checkmark.circle.fill" : "circle"
                )
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            } trailing: {
                AdaptiveRow(horizontalSpacing: 6, verticalSpacing: 2) {
                    Text(formattedDate)
                        .font(.subheadline.monospacedDigit())
                        .fixedSize(horizontal: false, vertical: true)
                } trailing: {
                    Text(isSelected ? "已选" : "未选")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(
                            Capsule(style: .continuous)
                                .fill(isSelected ? Color.indigo.opacity(0.16) : Color(.tertiarySystemFill))
                        )
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
        .buttonStyle(.bordered)
        .tint(isSelected ? .indigo : .secondary)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title)，\(formattedDate)")
        .accessibilityValue(isSelected ? "已选" : "未选")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }
}

struct MatterWaitSheet: View {
    let now: Date
    let timeZone: TimeZone
    let onConfirm: (String, Date, String?) -> String?

    @Environment(\.dismiss) private var dismiss
    @State private var waitingOn: String
    @State private var nextStep: String
    @State private var deadline: Date
    @State private var selectedDaysPreset: Int? = 3
    @State private var validationError: String?

    init(
        now: Date,
        timeZone: TimeZone,
        initialWaitingOn: String,
        initialNextStep: String,
        onConfirm: @escaping (String, Date, String?) -> String?
    ) {
        self.now = now
        self.timeZone = timeZone
        self.onConfirm = onConfirm
        _waitingOn = State(initialValue: initialWaitingOn)
        _nextStep = State(initialValue: initialNextStep)
        _deadline = State(initialValue: MatterTimeHelper.waitingDeadline(from: now, days: 3, in: timeZone))
    }

    var body: some View {
        MatterSheetScaffold(
            title: "设置等待回复",
            cancelIdentifier: "matter.wait.cancelButton",
            confirmTitle: "保存等待条件",
            confirmIdentifier: "matter.wait.confirmButton",
            validationError: validationError,
            errorIdentifier: "matter.wait.error"
        ) {
            if let error = onConfirm(waitingOn, deadline, nextStep) {
                validationError = error
            } else {
                dismiss()
            }
        } content: {
            VStack(alignment: .leading, spacing: 6) {
                Text("等待对象")
                    .font(.subheadline.weight(.semibold))
                TextField("例如 朋友", text: $waitingOn)
                    .textFieldStyle(.roundedBorder)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("matter.wait.personField")
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("最迟约定时间（到期前不会催促）")
                    .font(.subheadline.weight(.semibold))

                ForEach([3, 4, 5], id: \.self) { days in
                    let target = MatterTimeHelper.waitingDeadline(from: now, days: days, in: timeZone)
                    let formatted = EventTimeZone(timeZone: timeZone, at: target)
                        .format(target, pattern: MatterTimeHelper.dateTimeFormatPattern)
                    MatterPresetOptionRow(
                        title: "\(days) 天后",
                        formattedDate: formatted,
                        isSelected: selectedDaysPreset == days,
                        identifier: "matter.wait.preset.\(days)d"
                    ) {
                        selectedDaysPreset = days
                        deadline = target
                    }
                }

                DatePicker(
                    "自定义最迟时间",
                    selection: Binding(
                        get: { deadline },
                        set: {
                            selectedDaysPreset = nil
                            deadline = $0
                        }
                    ),
                    in: now.addingTimeInterval(60)...,
                    displayedComponents: [.date, .hourAndMinute]
                )
                .environment(\.timeZone, timeZone)
                .accessibilityIdentifier("matter.wait.datePicker")
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("下一步（可选调整）")
                    .font(.subheadline.weight(.semibold))
                TextField("下一步做什么", text: $nextStep)
                    .textFieldStyle(.roundedBorder)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("matter.wait.nextStepField")
            }
        }
    }
}

struct MatterSnoozeSheet: View {
    let now: Date
    let timeZone: TimeZone
    let onConfirm: (Date) -> String?

    @Environment(\.dismiss) private var dismiss
    @State private var targetDate: Date
    @State private var selectedPreset: String? = "2h"
    @State private var validationError: String?

    init(now: Date, timeZone: TimeZone, onConfirm: @escaping (Date) -> String?) {
        self.now = now
        self.timeZone = timeZone
        self.onConfirm = onConfirm
        _targetDate = State(initialValue: MatterTimeHelper.snoozeHours(from: now, hours: 2))
    }

    var body: some View {
        let twoHours = MatterTimeHelper.snoozeHours(from: now, hours: 2)
        let tomorrow = MatterTimeHelper.tomorrowMorning(from: now, in: timeZone)
        let twoHoursFormatted = EventTimeZone(timeZone: timeZone, at: twoHours)
            .format(twoHours, pattern: MatterTimeHelper.dateTimeFormatPattern)
        let tomorrowFormatted = EventTimeZone(timeZone: timeZone, at: tomorrow)
            .format(tomorrow, pattern: MatterTimeHelper.dateTimeFormatPattern)

        MatterSheetScaffold(
            title: "稍后处理",
            cancelIdentifier: "matter.snooze.cancelButton",
            confirmTitle: "保存稍后时间",
            confirmIdentifier: "matter.snooze.confirmButton",
            validationError: validationError,
            errorIdentifier: "matter.snooze.error"
        ) {
            if let error = onConfirm(targetDate) {
                validationError = error
            } else {
                dismiss()
            }
        } content: {
            Text("选一个更合适的时间，到时再出现在可处理列表。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            MatterPresetOptionRow(
                title: "2 小时后",
                formattedDate: twoHoursFormatted,
                isSelected: selectedPreset == "2h",
                identifier: "matter.snooze.preset.2h"
            ) {
                selectedPreset = "2h"
                targetDate = twoHours
            }

            MatterPresetOptionRow(
                title: "明早 09:00",
                formattedDate: tomorrowFormatted,
                isSelected: selectedPreset == "tomorrow",
                identifier: "matter.snooze.preset.tomorrow"
            ) {
                selectedPreset = "tomorrow"
                targetDate = tomorrow
            }

            DatePicker(
                "自定义时间",
                selection: Binding(
                    get: { targetDate },
                    set: {
                        selectedPreset = nil
                        targetDate = $0
                    }
                ),
                in: now.addingTimeInterval(60)...,
                displayedComponents: [.date, .hourAndMinute]
            )
            .environment(\.timeZone, timeZone)
            .accessibilityIdentifier("matter.snooze.datePicker")
        }
    }
}

struct MatterCompleteSheet: View {
    let onConfirm: (String?) -> String?

    @Environment(\.dismiss) private var dismiss
    @State private var note = ""
    @State private var validationError: String?

    var body: some View {
        MatterSheetScaffold(
            title: "标记完成",
            cancelIdentifier: "matter.complete.cancelButton",
            confirmTitle: "确认完成",
            confirmIdentifier: "matter.complete.confirmButton",
            validationError: validationError
        ) {
            if let error = onConfirm(note) {
                validationError = error
            } else {
                dismiss()
            }
        } content: {
            Text("完成后会立即从可处理列表中消失，完整过程仍可随时查看。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 6) {
                Text("完成说明（可选）")
                    .font(.subheadline.weight(.semibold))
                TextField("例如 已把照片发给朋友", text: $note)
                    .textFieldStyle(.roundedBorder)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("matter.complete.noteField")
            }
        }
    }
}

struct MatterAbandonSheet: View {
    let onConfirm: (String) -> String?

    @Environment(\.dismiss) private var dismiss
    @State private var reason = ""
    @State private var validationError: String?

    var body: some View {
        MatterSheetScaffold(
            title: "放弃不再跟进",
            cancelIdentifier: "matter.abandon.cancelButton",
            confirmTitle: "确认放弃",
            confirmIdentifier: "matter.abandon.confirmButton",
            confirmRole: .destructive,
            validationError: validationError,
            errorIdentifier: "matter.abandon.error"
        ) {
            if let error = onConfirm(reason) {
                validationError = error
            } else {
                dismiss()
            }
        } content: {
            Text("放弃后会取消旧的待触发时间，不再自动出现；只有手动重新打开才会恢复。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 6) {
                Text("放弃原因")
                    .font(.subheadline.weight(.semibold))
                TextField("例如 对方说不再需要照片", text: $reason)
                    .textFieldStyle(.roundedBorder)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("matter.abandon.reasonField")
            }
        }
    }
}

struct MatterReopenSheet: View {
    let now: Date
    let timeZone: TimeZone
    let onConfirm: (String?, Date?) -> String?

    @Environment(\.dismiss) private var dismiss
    @State private var nextStep: String
    @State private var triggerNow = true
    @State private var deferredTriggerDate: Date
    @State private var validationError: String?

    init(
        now: Date,
        timeZone: TimeZone,
        initialNextStep: String,
        onConfirm: @escaping (String?, Date?) -> String?
    ) {
        self.now = now
        self.timeZone = timeZone
        self.onConfirm = onConfirm
        _nextStep = State(initialValue: initialNextStep)
        _deferredTriggerDate = State(initialValue: MatterTimeHelper.nextDeferredTrigger(from: now, in: timeZone))
    }

    private var resolvedTriggerDate: Date {
        triggerNow ? now : deferredTriggerDate
    }

    private var resolvedTriggerText: String {
        EventTimeZone(timeZone: timeZone, at: resolvedTriggerDate)
            .format(resolvedTriggerDate, pattern: MatterTimeHelper.dateTimeFormatPattern)
    }

    var body: some View {
        MatterSheetScaffold(
            title: "重新打开事项",
            cancelIdentifier: "matter.reopen.cancelButton",
            confirmTitle: "确认重新打开",
            confirmIdentifier: "matter.reopen.confirmButton",
            validationError: validationError,
            errorIdentifier: "matter.reopen.error"
        ) {
            if let error = onConfirm(nextStep, resolvedTriggerDate) {
                validationError = error
            } else {
                dismiss()
            }
        } content: {
            Text("重新打开后会回到待处理状态，并保留之前的完整过程。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 6) {
                Text("新的下一步")
                    .font(.subheadline.weight(.semibold))
                TextField("下一步做什么", text: $nextStep)
                    .textFieldStyle(.roundedBorder)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("matter.reopen.nextStepField")
            }

            VStack(alignment: .leading, spacing: 8) {
                Toggle("立即出现在可处理列表", isOn: $triggerNow)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("matter.reopen.triggerNowToggle")

                Text(
                    triggerNow
                        ? "计划立即出现（\(resolvedTriggerText)）"
                        : "计划延后至 \(resolvedTriggerText) 到时后出现"
                )
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("matter.reopen.resolvedTrigger")

                if !triggerNow {
                    DatePicker(
                        "计划处理时间",
                        selection: $deferredTriggerDate,
                        in: now.addingTimeInterval(60)...,
                        displayedComponents: [.date, .hourAndMinute]
                    )
                    .environment(\.timeZone, timeZone)
                    .accessibilityIdentifier("matter.reopen.datePicker")
                }
            }
        }
    }
}
