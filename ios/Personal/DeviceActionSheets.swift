import SwiftUI
import PersonalCore

struct DeviceStartRepairSheet: View {
    let deviceTitle: String
    let deviceEntryId: String
    let now: Date
    let timeZone: TimeZone
    let onSubmit: (_ repairNote: String, _ nextStep: String?, _ waitingOn: String?, _ triggerAt: Date?) -> String?

    @Environment(\.dismiss) private var dismiss
    @State private var repairNote: String = ""
    @State private var nextStep: String = ""
    @State private var startAsWaiting: Bool = false
    @State private var waitingOn: String = ""
    @State private var waitingDays: Int = 3
    @State private var validationError: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(deviceTitle)
                            .font(.headline)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("唯一标识：\(deviceEntryId) · 仅关联这台设备，不修改来源状态")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color(.secondarySystemGroupedBackground))
                    )

                    VStack(alignment: .leading, spacing: 8) {
                        Text("本人维修说明（必填）")
                            .font(.subheadline.weight(.semibold))
                        TextField("例如：键盘回车键失灵，送售后检测报价", text: $repairNote, axis: .vertical)
                            .lineLimit(2...5)
                            .textFieldStyle(.roundedBorder)
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("device.startRepair.noteField")
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("下一步（可选）")
                            .font(.subheadline.weight(.semibold))
                        TextField("例如：收到报价后确认维修并取回", text: $nextStep, axis: .vertical)
                            .lineLimit(1...3)
                            .textFieldStyle(.roundedBorder)
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("device.startRepair.nextStepField")
                    }

                    Toggle(isOn: $startAsWaiting) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("先设为「等回复」")
                                .font(.subheadline.weight(.medium))
                            Text("到约定时间前不催促，可在详情随时取回完成")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("device.startRepair.waitingToggle")

                    if startAsWaiting {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("等待对象（必填）")
                                .font(.subheadline.weight(.semibold))
                            TextField("例如：授权服务中心", text: $waitingOn)
                                .textFieldStyle(.roundedBorder)
                                .frame(minHeight: 44)
                                .accessibilityIdentifier("device.startRepair.waitingOnField")

                            Text("最迟约定时间")
                                .font(.subheadline.weight(.semibold))
                            WrappingRowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                                ForEach([1, 3, 7], id: \.self) { days in
                                    SelectablePillButton(
                                        title: "\(days) 天后",
                                        systemImage: nil,
                                        isSelected: waitingDays == days,
                                        accessibilityIdentifier: "device.startRepair.waitDays.\(days)"
                                    ) {
                                        waitingDays = days
                                    }
                                }
                            }
                        }
                        .padding(12)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(Color(.secondarySystemGroupedBackground))
                        )
                    }

                    Text("仅保存你写下的本机事项文本；如日后撤掉设备来源，不会暴露来源设备标题，也不影响本人记录。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if let validationError {
                        Label(validationError, systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(Color(.systemOrange).opacity(0.14))
                            )
                            .accessibilityIdentifier("device.startRepair.error")
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("发起维修跟进")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        dismiss()
                    }
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityIdentifier("device.startRepair.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("开始跟进") {
                        submit()
                    }
                    .fontWeight(.semibold)
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityIdentifier("device.startRepair.confirm")
                }
            }
        }
    }

    private func submit() {
        let trimmedNote = repairNote.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedNote.isEmpty else {
            validationError = "请先写下本机维修说明"
            return
        }
        let trimmedNext = nextStep.trimmingCharacters(in: .whitespacesAndNewlines)
        var resolvedWaitingOn: String?
        var resolvedTrigger: Date?
        if startAsWaiting {
            let trimmedWait = waitingOn.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedWait.isEmpty else {
                validationError = "选择等回复时请填写等待对象"
                return
            }
            resolvedWaitingOn = trimmedWait
            resolvedTrigger = MatterTimeHelper.waitingDeadline(from: now, days: waitingDays, in: timeZone)
        }
        if let err = onSubmit(
            trimmedNote,
            trimmedNext.isEmpty ? nil : trimmedNext,
            resolvedWaitingOn,
            resolvedTrigger
        ) {
            validationError = err
        } else {
            dismiss()
        }
    }
}

struct DeviceLifecycleDatesSheet: View {
    let deviceTitle: String
    let today: EventCalendarDay
    let initialStartDay: EventCalendarDay?
    let initialRetiredDay: EventCalendarDay?
    let onSave: (_ startDay: EventCalendarDay?, _ retiredDay: EventCalendarDay?) -> String?

    @Environment(\.dismiss) private var dismiss
    @State private var startText: String
    @State private var retiredText: String
    @State private var validationError: String?

    init(
        deviceTitle: String,
        today: EventCalendarDay,
        initialStartDay: EventCalendarDay?,
        initialRetiredDay: EventCalendarDay?,
        onSave: @escaping (_ startDay: EventCalendarDay?, _ retiredDay: EventCalendarDay?) -> String?
    ) {
        self.deviceTitle = deviceTitle
        self.today = today
        self.initialStartDay = initialStartDay
        self.initialRetiredDay = initialRetiredDay
        self.onSave = onSave
        _startText = State(initialValue: initialStartDay?.isoString ?? "")
        _retiredText = State(initialValue: initialRetiredDay?.isoString ?? "")
    }

    private var parsedStart: EventCalendarDay? {
        parseStrictDay(startText)
    }

    private var parsedRetired: EventCalendarDay? {
        parseStrictDay(retiredText)
    }

    private var previewCompanionText: String {
        let trimmedStart = startText.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedRetired = retiredText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedStart.isEmpty && parsedStart == nil {
            return "启用日期格式应为 YYYY-MM-DD"
        }
        if !trimmedRetired.isEmpty && parsedRetired == nil {
            return "停用日期格式应为 YYYY-MM-DD"
        }
        if let s = parsedStart, let r = parsedRetired, r < s {
            return "停用日期不能早于启用日期"
        }
        guard let days = DeviceAssetsEngine.companionDays(
            startDay: parsedStart,
            retiredDay: parsedRetired,
            today: today
        ) else {
            return "填写启用日期后自动按当地日计算陪伴天数"
        }
        if let r = parsedRetired {
            return "已停用（\(r.isoString)）· 预计历史陪伴 \(days) 天"
        }
        return "在用中 · 截至今日（\(today.isoString)）预计陪伴 \(days) 天"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(deviceTitle)
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("启用日期（YYYY-MM-DD，可留空）")
                            .font(.subheadline.weight(.semibold))
                        TextField("例如：2025-12-26", text: $startText)
                            .textFieldStyle(.roundedBorder)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .keyboardType(.numbersAndPunctuation)
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("device.dates.startField")
                        WrappingRowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                            SelectablePillButton(
                                title: "设为今天",
                                systemImage: "calendar",
                                isSelected: false,
                                accessibilityIdentifier: "device.dates.startToday"
                            ) {
                                startText = today.isoString
                                validationError = nil
                            }
                            SelectablePillButton(
                                title: "清空启用日",
                                systemImage: "xmark.circle",
                                isSelected: false,
                                accessibilityIdentifier: "device.dates.clearStart"
                            ) {
                                startText = ""
                                validationError = nil
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("停用日期（YYYY-MM-DD，留空表示仍在用）")
                            .font(.subheadline.weight(.semibold))
                        TextField("例如：2026-11-30", text: $retiredText)
                            .textFieldStyle(.roundedBorder)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .keyboardType(.numbersAndPunctuation)
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("device.dates.retiredField")
                        WrappingRowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                            SelectablePillButton(
                                title: "今日停用",
                                systemImage: "archivebox",
                                isSelected: false,
                                accessibilityIdentifier: "device.dates.retireToday"
                            ) {
                                retiredText = today.isoString
                                validationError = nil
                            }
                            SelectablePillButton(
                                title: "恢复在用",
                                systemImage: "arrow.uturn.backward",
                                isSelected: false,
                                accessibilityIdentifier: "device.dates.clearRetired"
                            ) {
                                retiredText = ""
                                validationError = nil
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Label("陪伴天数预览", systemImage: "calendar.badge.clock")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.indigo)
                        Text(previewCompanionText)
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("device.dates.preview")
                        Text("按当地日左闭右开 [启用日, 停用日或今日) 计算，不构造时刻；停用后不计入在用设备，历史天数与维修记录保留。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color(.secondarySystemGroupedBackground))
                    )

                    if let validationError {
                        Label(validationError, systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(Color(.systemOrange).opacity(0.14))
                            )
                            .accessibilityIdentifier("device.dates.error")
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("启用与停用日期")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        dismiss()
                    }
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityIdentifier("device.dates.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        save()
                    }
                    .fontWeight(.semibold)
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityIdentifier("device.dates.saveButton")
                }
            }
        }
    }

    private func parseStrictDay(_ raw: String) -> EventCalendarDay? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 10, let day = EventCalendarDay(isoString: trimmed) else {
            return nil
        }
        // Validate real calendar date (reject 2026-02-31 etc.)
        guard let gmt = day.gmtCalendarDate else { return nil }
        let roundTrip = EventCalendarDay(date: gmt, timeZone: .gmt)
        return roundTrip == day ? day : nil
    }

    private func save() {
        let trimmedStart = startText.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedRetired = retiredText.trimmingCharacters(in: .whitespacesAndNewlines)

        let startDay: EventCalendarDay?
        if trimmedStart.isEmpty {
            startDay = nil
        } else if let valid = parseStrictDay(trimmedStart) {
            startDay = valid
        } else {
            validationError = "启用日期请按 YYYY-MM-DD 格式填写有效日期"
            return
        }

        let retiredDay: EventCalendarDay?
        if trimmedRetired.isEmpty {
            retiredDay = nil
        } else if let valid = parseStrictDay(trimmedRetired) {
            retiredDay = valid
        } else {
            validationError = "停用日期请按 YYYY-MM-DD 格式填写有效日期"
            return
        }

        if let s = startDay, let r = retiredDay, r < s {
            validationError = "停用日期不能早于启用日期"
            return
        }

        if let err = onSave(startDay, retiredDay) {
            validationError = err
        } else {
            dismiss()
        }
    }
}
