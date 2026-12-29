import SwiftUI
import UIKit
import PersonalCore

private enum DeviceDetailSheetMode: Identifiable {
    case startRepair
    case editDates
    case waitRepair(Matter)
    case completeRepair(Matter)

    var id: String {
        switch self {
        case .startRepair:
            return "startRepair"
        case .editDates:
            return "editDates"
        case .waitRepair(let m):
            return "wait-\(m.id.uuidString)"
        case .completeRepair(let m):
            return "complete-\(m.id.uuidString)"
        }
    }
}

struct DeviceDetailScreen: View {
    @Bindable var viewModel: DevicesViewModel
    let identity: DeviceSourceIdentity
    let matterViewModel: MatterViewModel?
    let timelineViewModel: TimelineViewModel?
    let noteParseViewModel: NoteParseViewModel?

    @State private var activeSheet: DeviceDetailSheetMode?
    @State private var unbindCandidate: DeviceRepairRecord?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var device: DeviceAssetItem? {
        viewModel.device(identity: identity)
    }

    var body: some View {
        ScrollView {
            if let device {
                VStack(alignment: .leading, spacing: 12) {
                    provenanceCard(device)
                    companionDaysCard(device)
                    repairsCard(device)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Label("该设备来源已不可用", systemImage: "exclamationmark.triangle")
                        .font(.headline)
                    Text("原只读空间已被撤掉或更新；如你此前写过维修事项，本机事项与记录已保留在「独立保留的维修事项」及「进行中的事项」中。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Color(.secondarySystemGroupedBackground))
                )
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .accessibilityIdentifier("device.detail.unavailable")
            }
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("设备详情")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            _ = matterViewModel?.loadMatters()
            _ = viewModel.reload()
        }
        .sheet(item: $activeSheet) { mode in
            if let device {
                sheetContent(for: mode, device: device)
            }
        }
        .confirmationDialog(
            "解除与该设备的关联？",
            isPresented: Binding(
                get: { unbindCandidate != nil },
                set: { if !$0 { unbindCandidate = nil } }
            ),
            titleVisibility: .visible,
            presenting: unbindCandidate
        ) { record in
            Button("解除关联（保留本机事项）", role: .destructive) {
                _ = viewModel.unbindRepair(matterId: record.matter.id)
                _ = matterViewModel?.loadMatters()
                unbindCandidate = nil
            }
            .accessibilityIdentifier("device.repair.unbind.confirm")
            Button("取消", role: .cancel) {
                unbindCandidate = nil
            }
            .accessibilityIdentifier("device.repair.unbind.cancel")
        } message: { _ in
            Text("解除绑定只会断开与这台设备的关联，你写下的本机维修事项与完整过程都会保留。")
        }
    }

    private func provenanceCard(_ device: DeviceAssetItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 6) {
                Text(device.title)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("device.detail.title")
            } trailing: {
                Label("来源：\(device.sourceStatus)", systemImage: "laptopcomputer")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.indigo)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color.indigo.opacity(0.12))
                    )
                    .accessibilityIdentifier("device.detail.sourceStatus")
            }

            Divider()

            detailRow(title: "设备唯一标识", value: device.source.sourceEntryId, identifier: "device.detail.entryId", monospaced: true)

            if let model = device.source.modelText {
                Divider()
                detailRow(title: "型号", value: model, identifier: "device.detail.model", monospaced: false)
            }

            if let detail = device.source.distinguishingDetail {
                Divider()
                detailRow(title: "区分信息", value: detail, identifier: "device.detail.distinguishing", monospaced: true)
            }

            Divider()
            detailRow(title: "来源空间", value: device.source.spaceName, identifier: "device.detail.spaceName", monospaced: false)

            Divider()
            detailRow(
                title: "采集时间",
                value: SpaceDateFormatter.format(device.source.observedAt, timeZone: viewModel.timeZone),
                identifier: "device.detail.observedAt",
                monospaced: true
            )

            Text("外部设备条目只读；跟进维修不会改写原设备的「\(device.sourceStatus)」状态。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("device.detail.readonlyNotice")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("device.detail.infoCard")
    }

    private func companionDaysCard(_ device: DeviceAssetItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 6) {
                Label("陪伴天数", systemImage: "calendar.badge.clock")
                    .font(.headline)
                    .foregroundStyle(.primary)
            } trailing: {
                Label(
                    device.isRetired ? "已停用" : "在用中",
                    systemImage: device.isRetired ? "archivebox.fill" : "checkmark.circle.fill"
                )
                .font(.caption.weight(.semibold))
                .foregroundStyle(device.isRetired ? Color.secondary : Color.indigo)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    Capsule(style: .continuous)
                        .fill(device.isRetired ? Color(.tertiarySystemGroupedBackground) : Color.indigo.opacity(0.12))
                )
                .accessibilityIdentifier("device.detail.lifecycleBadge")
            }

            Text(companionHeadline(for: device))
                .font(.title2.weight(.bold).monospacedDigit())
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("device.detail.companionDays")

            Divider()

            detailRow(
                title: "启用日期",
                value: device.startDay?.isoString ?? "未填写",
                identifier: "device.detail.startDay",
                monospaced: true
            )

            Divider()

            detailRow(
                title: "停用日期",
                value: retiredDayDisplayText(for: device),
                identifier: "device.detail.retiredDay",
                monospaced: device.retiredDay != nil
            )

            Text("按当地日期整天计算（不含停用当天）；停用后不再计入在用设备，历史天数与维修记录仍完整保留。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                viewModel.clearError()
                activeSheet = .editDates
            } label: {
                Label("编辑启用与停用日期", systemImage: "calendar")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .tint(.indigo)
            .accessibilityIdentifier("device.detail.editDatesButton")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("device.detail.companionCard")
    }

    private func repairsCard(_ device: DeviceAssetItem) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 6) {
                Label("维修跟进与历史", systemImage: "wrench.and.screwdriver")
                    .font(.headline)
                    .foregroundStyle(.primary)
            } trailing: {
                Text("共 \(device.repairs.count) 条")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("device.detail.repairCount")
            }

            Button {
                viewModel.clearError()
                activeSheet = .startRepair
            } label: {
                Label("发起维修跟进", systemImage: "plus.circle.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .tint(.indigo)
            .accessibilityIdentifier("device.detail.startRepairButton")

            if let err = viewModel.errorMessage {
                Label(err, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("device.detail.error")
            }

            if device.repairs.isEmpty {
                Text("这台设备目前没有维修跟进记录。发起维修仅关联所选这一台设备，不会挂到同名设备。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("device.detail.repairsEmpty")
            } else {
                ForEach(Array(device.repairs.enumerated()), id: \.element.id) { index, record in
                    if index > 0 {
                        Divider()
                    }
                    repairRow(record, index: index)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("device.detail.repairsCard")
    }

    private func repairRow(_ record: DeviceRepairRecord, index: Int) -> some View {
        let matter = record.matter
        let isDue = matter.isActionable(at: viewModel.now)
        return VStack(alignment: .leading, spacing: 8) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 6) {
                MatterStateBadge(state: matter.state, isDue: isDue)
                    .accessibilityIdentifier("device.repair.state.\(index)")
            } trailing: {
                if let trigger = matter.triggerAtText {
                    Text(trigger)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            Text(matter.title)
                .font(.body.weight(.semibold))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("device.repair.title.\(index)")

            Text(matter.statusSummary(at: viewModel.now))
                .font(.footnote.monospacedDigit())
                .foregroundStyle(isDue ? .indigo : .secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("device.repair.summary.\(index)")

            if matter.state.isActive {
                WrappingRowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                    Button {
                        activeSheet = .waitRepair(matter)
                    } label: {
                        Label("等回复", systemImage: "hourglass")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 12)
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .tint(.indigo)
                    .accessibilityIdentifier("device.repair.waitButton.\(index)")

                    Button {
                        activeSheet = .completeRepair(matter)
                    } label: {
                        Label("取回完成", systemImage: "checkmark.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 12)
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.indigo)
                    .accessibilityIdentifier("device.repair.completeButton.\(index)")
                }
            }

            WrappingRowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                if let matterViewModel {
                    NavigationLink {
                        MatterDetailScreen(
                            viewModel: matterViewModel,
                            matterId: matter.id,
                            timelineViewModel: timelineViewModel,
                            noteParseViewModel: noteParseViewModel
                        )
                    } label: {
                        Label("查看完整过程", systemImage: "list.bullet.rectangle")
                            .font(.subheadline.weight(.medium))
                            .padding(.horizontal, 12)
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .tint(.indigo)
                    .accessibilityIdentifier("device.repair.openMatter.\(index)")
                }

                Button(role: .destructive) {
                    unbindCandidate = record
                } label: {
                    Label("解除绑定", systemImage: "minus.circle")
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.bordered)
                .tint(.red)
                .accessibilityIdentifier("device.repair.unbindButton.\(index)")
            }
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("device.repair.row.\(index)")
    }

    private func retiredDayDisplayText(for device: DeviceAssetItem) -> String {
        if let retiredDay = device.retiredDay {
            return retiredDay.isoString
        }
        if device.source.isSourceMarkedRetired {
            return "来源已退役（可补填停用日期）"
        }
        return "在用中（未停用）"
    }

    private func companionHeadline(for device: DeviceAssetItem) -> String {
        guard let days = device.companionDays else {
            return "未填写启用日期"
        }
        if device.isRetired {
            return "历史陪伴 \(days) 天"
        }
        return "已陪伴 \(days) 天"
    }

    private func detailRow(title: String, value: String, identifier: String, monospaced: Bool) -> some View {
        AdaptiveRow(horizontalAlignment: .firstTextBaseline, horizontalSpacing: 12, verticalSpacing: 4) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } trailing: {
            Text(value)
                .font(monospaced ? .subheadline.monospaced() : .subheadline)
                .foregroundStyle(.primary)
                .multilineTextAlignment(dynamicTypeSize.isAccessibilitySize ? .leading : .trailing)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(identifier)
        }
    }

    @ViewBuilder
    private func sheetContent(for mode: DeviceDetailSheetMode, device: DeviceAssetItem) -> some View {
        switch mode {
        case .startRepair:
            DeviceStartRepairSheet(
                deviceTitle: device.title,
                deviceEntryId: device.source.sourceEntryId,
                now: viewModel.now,
                timeZone: viewModel.timeZone
            ) { repairNote, nextStep, waitingOn, triggerAt in
                let receipt = viewModel.startRepair(
                    for: device.identity,
                    repairNote: repairNote,
                    nextStep: nextStep,
                    triggerAt: triggerAt,
                    waitingOn: waitingOn
                )
                if receipt != nil {
                    _ = matterViewModel?.loadMatters()
                    _ = timelineViewModel?.loadEntries()
                    UIAccessibility.post(notification: .announcement, argument: "已发起维修跟进")
                    return nil
                }
                return viewModel.errorMessage ?? "未能发起维修跟进，请重试"
            }

        case .editDates:
            DeviceLifecycleDatesSheet(
                deviceTitle: device.title,
                today: viewModel.today,
                initialStartDay: device.startDay,
                initialRetiredDay: device.retiredDay
            ) { startDay, retiredDay in
                if viewModel.saveLifecycleDates(for: device.identity, startDay: startDay, retiredDay: retiredDay) != nil {
                    UIAccessibility.post(notification: .announcement, argument: "已保存设备日期")
                    return nil
                }
                return viewModel.errorMessage ?? "未能保存启用与停用日期，请重试"
            }

        case .waitRepair(let matter):
            MatterWaitSheet(
                now: viewModel.now,
                timeZone: viewModel.timeZone,
                initialWaitingOn: matter.waitingOn ?? "",
                initialNextStep: matter.nextStep
            ) { waitingOn, deadline, nextStep in
                guard let matterViewModel else {
                    return "事项服务暂不可用"
                }
                _ = matterViewModel.loadMatters()
                if matterViewModel.setWaiting(
                    matterId: matter.id,
                    waitingOn: waitingOn,
                    triggerAt: deadline,
                    nextStep: nextStep
                ) != nil {
                    _ = viewModel.reload()
                    UIAccessibility.post(notification: .announcement, argument: "已设为等回复")
                    return nil
                }
                return matterViewModel.errorMessage ?? "未能设置等回复，请重试"
            }

        case .completeRepair(let matter):
            MatterCompleteSheet { note in
                guard let matterViewModel else {
                    return "事项服务暂不可用"
                }
                _ = matterViewModel.loadMatters()
                if matterViewModel.complete(matterId: matter.id, note: note) != nil {
                    _ = viewModel.reload()
                    UIAccessibility.post(notification: .announcement, argument: "已标记取回完成")
                    return nil
                }
                return matterViewModel.errorMessage ?? "未能标记取回完成，请重试"
            }
        }
    }
}
