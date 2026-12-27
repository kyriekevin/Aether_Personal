import SwiftUI
import UIKit
import PersonalCore

private enum MatterActionSheetMode: String, Identifiable {
    case wait
    case snooze
    case complete
    case abandon
    case reopen

    var id: String { rawValue }
}

struct MatterDetailScreen: View {
    @Bindable var viewModel: MatterViewModel
    let matterId: UUID
    @State private var activeSheet: MatterActionSheetMode?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var matter: Matter? {
        viewModel.matter(id: matterId)
    }

    private var history: [MatterHistoryEvent] {
        viewModel.history(for: matterId)
    }

    var body: some View {
        ScrollView {
            if let matter {
                VStack(alignment: .leading, spacing: 12) {
                    statusCard(matter)
                    actionsCard(matter)
                    historyCard
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            } else {
                Text("未找到这项事项")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .padding(16)
            }
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("事项详情")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            _ = viewModel.refreshActionableMatters()
            _ = viewModel.loadHistory(for: matterId)
        }
        .sheet(item: $activeSheet) { mode in
            if let matter {
                actionSheet(for: mode, matter: matter)
            }
        }
    }

    private func statusCard(_ matter: Matter) -> some View {
        let isDue = matter.isActionable(at: viewModel.evaluationDate)
        return VStack(alignment: .leading, spacing: 12) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 6) {
                MatterStateBadge(state: matter.state, isDue: isDue)
                    .accessibilityIdentifier("matter.detail.state")
            } trailing: {
                Text(matter.timeZone.identifier)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("matter.detail.timezone")
            }

            Text(matter.title)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("matter.detail.title")

            Divider()

            detailRow(title: "下一步", value: matter.nextStep, identifier: "matter.detail.nextStep", monospaced: false)

            if let waitingOn = matter.waitingOn, !waitingOn.isEmpty {
                Divider()
                detailRow(title: "等待对象", value: waitingOn, identifier: "matter.detail.waitingOn", monospaced: false)
            }

            if let triggerText = matter.triggerAtText {
                Divider()
                detailRow(
                    title: matter.state == .waitingForReply ? "最迟约定时间" : "计划处理时间",
                    value: triggerText,
                    identifier: "matter.detail.triggerAt",
                    monospaced: true
                )
            }

            if let terminalReason = matter.terminalReason, !terminalReason.isEmpty {
                Divider()
                detailRow(
                    title: matter.state == .done ? "完成说明" : "放弃原因",
                    value: terminalReason,
                    identifier: "matter.detail.terminalReason",
                    monospaced: false
                )
            }

            if let pausedReason = matter.pausedReason, !pausedReason.isEmpty {
                Divider()
                detailRow(
                    title: "暂停说明",
                    value: pausedReason,
                    identifier: "matter.detail.pausedReason",
                    monospaced: false
                )
            }

            Divider()

            Text(matter.statusSummary(at: viewModel.evaluationDate))
                .font(.subheadline.weight(.medium).monospacedDigit())
                .foregroundStyle(isDue ? .indigo : .primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("matter.detail.statusSummary")

            Text("仅在本机记录与判断，不会发送消息、提醒或推送。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("matter.detail.localOnlyNote")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private func actionsCard(_ matter: Matter) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(matter.state.isTerminal ? "终态操作" : (matter.state == .paused ? "暂停处理" : "调整跟进状态"))
                .font(.headline)
                .foregroundStyle(.secondary)

            if matter.state.isActive {
                Button {
                    viewModel.clearError()
                    activeSheet = .wait
                } label: {
                    actionLabel("设置等待回复", systemImage: "hourglass")
                }
                .buttonStyle(.bordered)
                .tint(.indigo)
                .accessibilityIdentifier("matter.action.waitButton")

                Button {
                    viewModel.clearError()
                    activeSheet = .snooze
                } label: {
                    actionLabel("稍后处理", systemImage: "moon.zzz")
                }
                .buttonStyle(.bordered)
                .tint(.indigo)
                .accessibilityIdentifier("matter.action.snoozeButton")

                Button {
                    viewModel.clearError()
                    activeSheet = .complete
                } label: {
                    actionLabel("标记完成", systemImage: "checkmark.circle.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(.indigo)
                .accessibilityIdentifier("matter.action.completeButton")

                Button(role: .destructive) {
                    viewModel.clearError()
                    activeSheet = .abandon
                } label: {
                    actionLabel("放弃不再跟进", systemImage: "xmark.circle")
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("matter.action.abandonButton")
            } else if matter.state.isTerminal {
                Text("已结束的事项不会因旧触发时间再次出现；如需继续跟进，请手动重新打开。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("matter.detail.terminalNotice")

                Button {
                    viewModel.clearError()
                    activeSheet = .reopen
                } label: {
                    actionLabel("重新打开事项", systemImage: "arrow.counterclockwise.circle")
                }
                .buttonStyle(.borderedProminent)
                .tint(.indigo)
                .accessibilityIdentifier("matter.action.reopenButton")
            } else if matter.state == .paused {
                Text("原承诺已撤回，事项已暂停，不再进入可处理列表；完整过程已保留。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("matter.detail.pausedNotice")

                Button(role: .destructive) {
                    viewModel.clearError()
                    activeSheet = .abandon
                } label: {
                    actionLabel("放弃不再跟进", systemImage: "xmark.circle")
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("matter.action.abandonButton")
            }

            if let errorMessage = viewModel.errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("matter.detail.error")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private var historyCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                Text("完整过程")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("matter.history.title")
            } trailing: {
                Text("共 \(history.count) 条")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("matter.history.count")
            }

            if history.isEmpty {
                Text("暂无过程记录")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(history.enumerated()), id: \.element.id) { index, event in
                    if index > 0 {
                        Divider()
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Label(event.kind.displayTitle, systemImage: event.kind.systemImage)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)

                        Text(event.detail)
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)

                        Text("\(event.occurredAtText) · \(event.timeZone.identifier)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("matter.history.row")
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

    private func actionLabel(_ title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .font(.headline)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: 44)
            .padding(.vertical, 6)
    }

    private func detailRow(title: String, value: String, identifier: String, monospaced: Bool) -> some View {
        AdaptiveRow(horizontalAlignment: .firstTextBaseline, horizontalSpacing: 12, verticalSpacing: 4) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } trailing: {
            Text(value)
                .font(monospaced ? .subheadline.monospacedDigit() : .subheadline)
                .foregroundStyle(.primary)
                .multilineTextAlignment(dynamicTypeSize.isAccessibilitySize ? .leading : .trailing)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(identifier)
        }
    }

    @ViewBuilder
    private func actionSheet(for mode: MatterActionSheetMode, matter: Matter) -> some View {
        switch mode {
        case .wait:
            MatterWaitSheet(
                now: viewModel.now,
                timeZone: viewModel.timeZone,
                initialWaitingOn: matter.waitingOn ?? "",
                initialNextStep: matter.nextStep
            ) { waitingOn, deadline, nextStep in
                if viewModel.setWaiting(matterId: matter.id, waitingOn: waitingOn, triggerAt: deadline, nextStep: nextStep) != nil {
                    UIAccessibility.post(notification: .announcement, argument: "已设置等待回复")
                    return nil
                }
                return viewModel.errorMessage ?? "未能保存等待条件，请重试"
            }
        case .snooze:
            MatterSnoozeSheet(
                now: viewModel.now,
                timeZone: viewModel.timeZone
            ) { targetDate in
                if viewModel.snooze(matterId: matter.id, until: targetDate) != nil {
                    UIAccessibility.post(notification: .announcement, argument: "已设置稍后处理")
                    return nil
                }
                return viewModel.errorMessage ?? "未能保存稍后处理，请重试"
            }
        case .complete:
            MatterCompleteSheet { note in
                if viewModel.complete(matterId: matter.id, note: note) != nil {
                    UIAccessibility.post(notification: .announcement, argument: "已标记完成")
                    return nil
                }
                return viewModel.errorMessage ?? "未能标记完成，请重试"
            }
        case .abandon:
            MatterAbandonSheet { reason in
                if viewModel.abandon(matterId: matter.id, reason: reason) != nil {
                    UIAccessibility.post(notification: .announcement, argument: "已放弃事项")
                    return nil
                }
                return viewModel.errorMessage ?? "未能放弃事项，请重试"
            }
        case .reopen:
            MatterReopenSheet(
                now: viewModel.now,
                timeZone: viewModel.timeZone,
                initialNextStep: matter.nextStep
            ) { nextStep, triggerAt in
                if viewModel.reopen(matterId: matter.id, nextStep: nextStep, triggerAt: triggerAt) != nil {
                    UIAccessibility.post(notification: .announcement, argument: "已重新打开事项")
                    return nil
                }
                return viewModel.errorMessage ?? "未能重新打开事项，请重试"
            }
        }
    }
}

// MARK: - Action Sheets

private struct MatterWaitSheet: View {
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
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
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
                            let formatted = EventTimeZone(timeZone: timeZone, at: target).format(target, pattern: "yyyy-MM-dd HH:mm")
                            Button {
                                selectedDaysPreset = days
                                deadline = target
                            } label: {
                                AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                                    Text("\(days) 天后")
                                        .font(.headline)
                                } trailing: {
                                    Text(formatted)
                                        .font(.subheadline.monospacedDigit())
                                }
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .padding(.horizontal, 12)
                            }
                            .buttonStyle(.bordered)
                            .tint(selectedDaysPreset == days ? .indigo : .secondary)
                            .accessibilityIdentifier("matter.wait.preset.\(days)d")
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

                    if let validationError {
                        Label(validationError, systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline)
                            .accessibilityIdentifier("matter.wait.error")
                    }

                    Button {
                        if let error = onConfirm(waitingOn, deadline, nextStep) {
                            validationError = error
                        } else {
                            dismiss()
                        }
                    } label: {
                        Text("保存等待条件")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.indigo)
                    .accessibilityIdentifier("matter.wait.confirmButton")
                }
                .padding(16)
            }
            .navigationTitle("设置等待回复")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .accessibilityIdentifier("matter.wait.cancelButton")
                }
            }
        }
    }
}

private struct MatterSnoozeSheet: View {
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
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("选一个更合适的时间，到时再出现在可处理列表。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    let twoHours = MatterTimeHelper.snoozeHours(from: now, hours: 2)
                    let tomorrow = MatterTimeHelper.tomorrowMorning(from: now, in: timeZone)

                    presetButton(
                        title: "2 小时后",
                        date: twoHours,
                        presetId: "2h",
                        identifier: "matter.snooze.preset.2h"
                    )
                    presetButton(
                        title: "明早 09:00",
                        date: tomorrow,
                        presetId: "tomorrow",
                        identifier: "matter.snooze.preset.tomorrow"
                    )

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

                    if let validationError {
                        Label(validationError, systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline)
                            .accessibilityIdentifier("matter.snooze.error")
                    }

                    Button {
                        if let error = onConfirm(targetDate) {
                            validationError = error
                        } else {
                            dismiss()
                        }
                    } label: {
                        Text("保存稍后时间")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.indigo)
                    .accessibilityIdentifier("matter.snooze.confirmButton")
                }
                .padding(16)
            }
            .navigationTitle("稍后处理")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .accessibilityIdentifier("matter.snooze.cancelButton")
                }
            }
        }
    }

    private func presetButton(title: String, date: Date, presetId: String, identifier: String) -> some View {
        let formatted = EventTimeZone(timeZone: timeZone, at: date).format(date, pattern: "yyyy-MM-dd HH:mm")
        return Button {
            selectedPreset = presetId
            targetDate = date
        } label: {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                Text(title)
                    .font(.headline)
            } trailing: {
                Text(formatted)
                    .font(.subheadline.monospacedDigit())
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .padding(.horizontal, 12)
        }
        .buttonStyle(.bordered)
        .tint(selectedPreset == presetId ? .indigo : .secondary)
        .accessibilityIdentifier(identifier)
    }
}

private struct MatterCompleteSheet: View {
    let onConfirm: (String?) -> String?

    @Environment(\.dismiss) private var dismiss
    @State private var note = ""
    @State private var validationError: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("完成后会立即从可处理列表中消失，完整过程仍可随时查看。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("完成说明（可选）")
                            .font(.subheadline.weight(.semibold))
                        TextField("例如 已把照片发给朋友", text: $note)
                            .textFieldStyle(.roundedBorder)
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("matter.complete.noteField")
                    }

                    if let validationError {
                        Label(validationError, systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline)
                    }

                    Button {
                        if let error = onConfirm(note) {
                            validationError = error
                        } else {
                            dismiss()
                        }
                    } label: {
                        Text("确认完成")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.indigo)
                    .accessibilityIdentifier("matter.complete.confirmButton")
                }
                .padding(16)
            }
            .navigationTitle("标记完成")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .accessibilityIdentifier("matter.complete.cancelButton")
                }
            }
        }
    }
}

private struct MatterAbandonSheet: View {
    let onConfirm: (String) -> String?

    @Environment(\.dismiss) private var dismiss
    @State private var reason = ""
    @State private var validationError: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("放弃后会取消旧的待触发时间，不再自动出现；只有手动重新打开才会恢复。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("放弃原因")
                            .font(.subheadline.weight(.semibold))
                        TextField("例如 对方说不再需要照片", text: $reason)
                            .textFieldStyle(.roundedBorder)
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("matter.abandon.reasonField")
                    }

                    if let validationError {
                        Label(validationError, systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline)
                            .accessibilityIdentifier("matter.abandon.error")
                    }

                    Button(role: .destructive) {
                        if let error = onConfirm(reason) {
                            validationError = error
                        } else {
                            dismiss()
                        }
                    } label: {
                        Text("确认放弃")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("matter.abandon.confirmButton")
                }
                .padding(16)
            }
            .navigationTitle("放弃不再跟进")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .accessibilityIdentifier("matter.abandon.cancelButton")
                }
            }
        }
    }
}

private struct MatterReopenSheet: View {
    let now: Date
    let timeZone: TimeZone
    let onConfirm: (String?, Date?) -> String?

    @Environment(\.dismiss) private var dismiss
    @State private var nextStep: String
    @State private var triggerNow = true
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
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("重新打开后会回到待处理状态，并保留之前的完整过程。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("新的下一步")
                            .font(.subheadline.weight(.semibold))
                        TextField("下一步做什么", text: $nextStep)
                            .textFieldStyle(.roundedBorder)
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("matter.reopen.nextStepField")
                    }

                    Toggle("立即出现在可处理列表", isOn: $triggerNow)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("matter.reopen.triggerNowToggle")

                    if let validationError {
                        Label(validationError, systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline)
                            .accessibilityIdentifier("matter.reopen.error")
                    }

                    Button {
                        let target = triggerNow
                            ? now
                            : MatterTimeHelper.defaultTonightTrigger(from: now, in: timeZone)
                        if let error = onConfirm(nextStep, target) {
                            validationError = error
                        } else {
                            dismiss()
                        }
                    } label: {
                        Text("确认重新打开")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.indigo)
                    .accessibilityIdentifier("matter.reopen.confirmButton")
                }
                .padding(16)
            }
            .navigationTitle("重新打开事项")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .accessibilityIdentifier("matter.reopen.cancelButton")
                }
            }
        }
    }
}
