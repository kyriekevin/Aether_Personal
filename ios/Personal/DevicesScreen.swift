import SwiftUI
import PersonalCore

struct DevicesScreen: View {
    @Bindable var viewModel: DevicesViewModel
    let matterViewModel: MatterViewModel?
    let timelineViewModel: TimelineViewModel?
    let noteParseViewModel: NoteParseViewModel?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(
        viewModel: DevicesViewModel,
        matterViewModel: MatterViewModel? = nil,
        timelineViewModel: TimelineViewModel? = nil,
        noteParseViewModel: NoteParseViewModel? = nil
    ) {
        self.viewModel = viewModel
        self.matterViewModel = matterViewModel
        self.timelineViewModel = timelineViewModel
        self.noteParseViewModel = noteParseViewModel
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                summaryCard

                if let storageError = viewModel.storageErrorMessage {
                    errorCard(storageError)
                }

                if viewModel.snapshot.hasDeviceSpaceImported {
                    searchAndFilterSection
                    devicesListSection
                } else {
                    emptyDeviceSpaceCard
                }

                if !viewModel.snapshot.detachedRepairs.isEmpty {
                    detachedRepairsSection
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("数码设备与维修")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            _ = matterViewModel?.loadMatters()
            _ = viewModel.reload()
        }
    }

    /// Single reload + lookup path used by the Release AC5 500-device benchmark and normal screen updates.
    @MainActor
    @discardableResult
    func performLookupAndRender(
        query: String = "",
        filter: DeviceListFilter = .all
    ) -> [DeviceAssetItem] {
        _ = viewModel.reload()
        viewModel.selectedFilter = filter
        viewModel.searchQuery = query
        return viewModel.visibleDevices
    }

    private var summaryCard: some View {
        let snap = viewModel.snapshot
        return VStack(alignment: .leading, spacing: 10) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 6) {
                Label("设备概览", systemImage: "laptopcomputer.and.iphone")
                    .font(.headline)
                    .foregroundStyle(.primary)
            } trailing: {
                Text("基准日 \(snap.evaluatedDay.isoString)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("devices.summary.evaluatedDay")
            }

            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    metricTile(title: "在用设备", value: "\(snap.activeDeviceCount) 台", icon: "checkmark.circle", identifier: "devices.summary.activeCount")
                    metricTile(title: "跟进维修", value: "\(snap.activeRepairCount) 项", icon: "wrench.and.screwdriver", identifier: "devices.summary.repairCount")
                    metricTile(title: "已停用", value: "\(snap.retiredDeviceCount) 台", icon: "archivebox", identifier: "devices.summary.retiredCount")
                }
            } else {
                HStack(spacing: 10) {
                    metricTile(title: "在用设备", value: "\(snap.activeDeviceCount) 台", icon: "checkmark.circle", identifier: "devices.summary.activeCount")
                    metricTile(title: "跟进维修", value: "\(snap.activeRepairCount) 项", icon: "wrench.and.screwdriver", identifier: "devices.summary.repairCount")
                    metricTile(title: "已停用", value: "\(snap.retiredDeviceCount) 台", icon: "archivebox", identifier: "devices.summary.retiredCount")
                }
            }

            Text("按设备唯一 ID 绑定本机维修事项，绝不改写原设备状态；已停用设备不计入在用总数，历史陪伴天数与记录完整保留。")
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
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("devices.summary.card")
    }

    private func metricTile(title: String, value: String, icon: String, identifier: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: icon)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.headline.monospacedDigit())
                .foregroundStyle(.primary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(.tertiarySystemGroupedBackground))
        )
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier)
    }

    private var searchAndFilterSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("搜索设备名、型号、序列号或唯一 ID", text: $viewModel.searchQuery)
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .frame(minHeight: 44)
                .accessibilityIdentifier("devices.searchField")

            WrappingRowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                ForEach(DeviceListFilter.allCases) { filter in
                    SelectablePillButton(
                        title: filter.title,
                        systemImage: nil,
                        isSelected: viewModel.selectedFilter == filter,
                        accessibilityIdentifier: "devices.filter.\(filter.rawValue)"
                    ) {
                        viewModel.selectedFilter = filter
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var devicesListSection: some View {
        let items = viewModel.visibleDevices
        if items.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("当前筛选下没有匹配的设备")
                    .font(.subheadline.weight(.medium))
                Text("可切换上方筛选条件或清空搜索关键词。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )
            .accessibilityIdentifier("devices.list.empty")
        } else {
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(items) { device in
                    deviceRowCard(device)
                }
            }
            .accessibilityIdentifier("devices.list")
        }
    }

    private func deviceRowCard(_ device: DeviceAssetItem) -> some View {
        NavigationLink {
            DeviceDetailScreen(
                viewModel: viewModel,
                identity: device.identity,
                matterViewModel: matterViewModel,
                timelineViewModel: timelineViewModel,
                noteParseViewModel: noteParseViewModel
            )
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 6) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(device.title)
                            .font(.headline)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("devices.row.title.\(device.source.sourceEntryId)")
                        Text(rowSubtitle(for: device))
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } trailing: {
                    repairOrStatusBadge(for: device)
                }

                AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                    Text(device.companionSummaryText)
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("devices.row.companion.\(device.source.sourceEntryId)")
                } trailing: {
                    Label("来源：\(device.sourceStatus)", systemImage: "tray")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("devices.row.\(device.source.sourceEntryId)")
    }

    @ViewBuilder
    private func repairOrStatusBadge(for device: DeviceAssetItem) -> some View {
        if device.hasActiveRepair {
            Label("维修中 \(device.activeRepairCount)", systemImage: "wrench.and.screwdriver.fill")
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color.indigo)
                )
        } else if device.isRetired {
            Label("已停用", systemImage: "archivebox.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color(.tertiarySystemGroupedBackground))
                )
        } else if !device.closedRepairs.isEmpty {
            Label("历史维修 \(device.closedRepairs.count)", systemImage: "checkmark.circle")
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(.indigo)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color.indigo.opacity(0.12))
                )
        } else {
            Label("无维修", systemImage: "checkmark.shield")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color(.tertiarySystemGroupedBackground))
                )
        }
    }

    private func rowSubtitle(for device: DeviceAssetItem) -> String {
        var parts = ["ID: \(device.source.sourceEntryId)"]
        if let detail = device.source.distinguishingDetail {
            parts.append(detail)
        } else if let model = device.source.modelText, model != device.title {
            parts.append(model)
        }
        return parts.joined(separator: " · ")
    }

    private var emptyDeviceSpaceCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("尚未导入数码设备空间", systemImage: "laptopcomputer.slash")
                .font(.headline)
            Text("在「空间」页导入包含设备分类的只读空间包后，即可按唯一设备 ID 跟进维修与计算陪伴天数。")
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
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("devices.emptyState")
    }

    private var detachedRepairsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                Label("独立保留的维修事项", systemImage: "doc.text.fill")
                    .font(.headline)
                    .foregroundStyle(.primary)
            } trailing: {
                Text("共 \(viewModel.snapshot.detachedRepairs.count) 项")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Text("原设备来源已撤销或已解除绑定；来源设备标题已清除，不再按同名设备自动重绑，仅保留你本人写下的事项文本与历史。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("devices.detached.notice")

            ForEach(Array(viewModel.snapshot.detachedRepairs.enumerated()), id: \.element.id) { index, record in
                if index > 0 {
                    Divider()
                }
                detachedRepairRow(record, index: index)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("devices.detached.section")
    }

    @ViewBuilder
    private func detachedRepairRow(_ record: DeviceRepairRecord, index: Int) -> some View {
        let content = VStack(alignment: .leading, spacing: 6) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                MatterStateBadge(
                    state: record.matter.state,
                    isDue: record.matter.isActionable(at: viewModel.now)
                )
            } trailing: {
                Label(record.binding.state.displayTitle, systemImage: "link.badge.minus")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }

            Text(record.matter.title)
                .font(.body.weight(.semibold))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("devices.detached.title.\(index)")

            Text(record.matter.statusSummary(at: viewModel.now))
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .padding(.vertical, 4)
        .contentShape(Rectangle())

        if let matterViewModel {
            NavigationLink {
                MatterDetailScreen(
                    viewModel: matterViewModel,
                    matterId: record.matter.id,
                    timelineViewModel: timelineViewModel,
                    noteParseViewModel: noteParseViewModel
                )
            } label: {
                content
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("devices.detached.row.\(index)")
        } else {
            content
                .accessibilityIdentifier("devices.detached.row.\(index)")
        }
    }

    private func errorCard(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.triangle.fill")
            .font(.subheadline)
            .foregroundStyle(.primary)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(.systemOrange).opacity(0.14))
            )
    }
}
