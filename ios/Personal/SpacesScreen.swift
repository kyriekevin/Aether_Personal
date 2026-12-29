import SwiftUI
import UIKit
import PersonalCore

struct SpacesScreen: View {
    @Bindable var viewModel: SpacesViewModel
    let matterViewModel: MatterViewModel?
    let spendViewModel: SpendViewModel?
    let experimentViewModel: ExperimentViewModel?
    let devicesViewModel: DevicesViewModel?
    let timelineViewModel: TimelineViewModel?
    let noteParseViewModel: NoteParseViewModel?
    let stageReviewViewModel: StageReviewViewModel?
    let pairedExchangeViewModel: PairedExchangeViewModel?
    @State private var isPickerPresented = false
    @State private var revokeCandidate: ImportedSpaceSource?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(
        viewModel: SpacesViewModel,
        matterViewModel: MatterViewModel? = nil,
        spendViewModel: SpendViewModel? = nil,
        experimentViewModel: ExperimentViewModel? = nil,
        devicesViewModel: DevicesViewModel? = nil,
        timelineViewModel: TimelineViewModel? = nil,
        noteParseViewModel: NoteParseViewModel? = nil,
        stageReviewViewModel: StageReviewViewModel? = nil,
        pairedExchangeViewModel: PairedExchangeViewModel? = nil
    ) {
        self.viewModel = viewModel
        self.matterViewModel = matterViewModel
        self.spendViewModel = spendViewModel
        self.experimentViewModel = experimentViewModel
        self.devicesViewModel = devicesViewModel
        self.timelineViewModel = timelineViewModel
        self.noteParseViewModel = noteParseViewModel
        self.stageReviewViewModel = stageReviewViewModel
        self.pairedExchangeViewModel = pairedExchangeViewModel
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let matterViewModel {
                    mattersEntryCard(matterViewModel)
                }
                if let spendViewModel {
                    spendEntryCard(spendViewModel)
                }
                if let experimentViewModel {
                    experimentEntryCard(experimentViewModel)
                }
                if let devicesViewModel {
                    devicesEntryCard(devicesViewModel)
                }
                if let pairedExchangeViewModel {
                    pairedExchangeEntryCard(pairedExchangeViewModel)
                }

                headerCard

                if let preview = viewModel.preview {
                    SpacePreviewCard(package: preview, viewModel: viewModel) {
                        _ = confirmPreviewImport()
                    }
                } else {
                    importRow
                    if let errorMessage = viewModel.importErrorMessage {
                        errorCard(errorMessage)
                    }
                    if let notice = viewModel.importNotice {
                        noticeCard(notice)
                    }
                    searchSection
                    sourcesSection
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("空间")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            _ = matterViewModel?.loadMatters()
            _ = spendViewModel?.reload()
            _ = experimentViewModel?.reload()
            _ = devicesViewModel?.reload()
            _ = pairedExchangeViewModel?.reload()
        }
        .navigationDestination(item: $viewModel.navigationTarget) { _ in
            SourceDetailScreen(viewModel: viewModel)
        }
        .fileImporter(
            isPresented: $isPickerPresented,
            allowedContentTypes: [.item],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else {
                    viewModel.handlePickerReadFailure()
                    return
                }
                let scoped = url.startAccessingSecurityScopedResource()
                defer {
                    if scoped {
                        url.stopAccessingSecurityScopedResource()
                    }
                }
                if let data = try? Data(contentsOf: url) {
                    viewModel.handlePickedData(data)
                } else {
                    viewModel.handlePickerReadFailure()
                }
            case .failure(let error):
                let nsError = error as NSError
                if nsError.code == NSUserCancelledError {
                    return
                }
                viewModel.handlePickerReadFailure()
            }
        }
        .confirmationDialog(
            "撤掉这个来源？",
            isPresented: Binding(
                get: { revokeCandidate != nil },
                set: { if !$0 { revokeCandidate = nil } }
            ),
            titleVisibility: .visible,
            presenting: revokeCandidate
        ) { source in
            Button("撤掉", role: .destructive) {
                viewModel.revokeSource(id: source.id)
                _ = spendViewModel?.reload()
                _ = experimentViewModel?.reload()
                _ = devicesViewModel?.reload()
                revokeCandidate = nil
            }
            .accessibilityIdentifier("spaces.revoke.confirm")
            Button("取消", role: .cancel) {
                revokeCandidate = nil
            }
            .accessibilityIdentifier("spaces.revoke.cancel")
        } message: { _ in
            Text("只移除来源条目与搜索缓存，本机原文不受影响。")
        }
    }

    private func mattersEntryCard(_ matterViewModel: MatterViewModel) -> some View {
        NavigationLink {
            MattersListScreen(
                viewModel: matterViewModel,
                timelineViewModel: timelineViewModel,
                noteParseViewModel: noteParseViewModel
            )
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 6) {
                    Label("进行中的事项", systemImage: "checklist")
                        .font(.headline)
                        .foregroundStyle(.primary)
                } trailing: {
                    let dueCount = matterViewModel.actionableCount
                    Label(
                        dueCount > 0 ? "到时 \(dueCount) 件" : "暂无到时",
                        systemImage: dueCount > 0 ? "bell.badge.fill" : "checkmark.circle"
                    )
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(dueCount > 0 ? Color.white : Color.indigo)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(
                        Capsule(style: .continuous)
                            .fill(dueCount > 0 ? Color.indigo : Color.indigo.opacity(0.12))
                    )
                    .accessibilityIdentifier("spaces.matters.badge")
                }

                Text("等待与稍后 \(matterViewModel.upcomingMatters.count) 件 · 仅在本机按时间展示")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("spaces.matters.summary")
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
        .accessibilityIdentifier("spaces.matters.openButton")
        .accessibilityLabel("进行中的事项，到时可处理 \(matterViewModel.actionableCount) 件，等待与稍后 \(matterViewModel.upcomingMatters.count) 件")
        .accessibilityHint("轻点查看本机到时可处理与等待中的事项")
    }

    private func spendEntryCard(_ spendViewModel: SpendViewModel) -> some View {
        let snapshot = spendViewModel.snapshot
        let anomalyCount = snapshot.anomalies.count
        let unlinkedCount = snapshot.unlinkedCandidates.count
        return NavigationLink {
            SpendScreen(viewModel: spendViewModel)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 6) {
                    Label("支付核对", systemImage: "yensign.circle")
                        .font(.headline)
                        .foregroundStyle(.primary)
                } trailing: {
                    Label(
                        anomalyCount > 0 ? "异常 \(anomalyCount) 项" : "只读对照",
                        systemImage: anomalyCount > 0 ? "exclamationmark.triangle.fill" : "checkmark.shield"
                    )
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(anomalyCount > 0 ? Color(.systemOrange) : Color.indigo)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(
                        Capsule(style: .continuous)
                            .fill(anomalyCount > 0 ? Color(.systemOrange).opacity(0.14) : Color.indigo.opacity(0.12))
                    )
                    .accessibilityIdentifier("spaces.spend.badge")
                }

                Text("待关联候选 \(unlinkedCount) 笔 · 币种 \(snapshot.currencySummaries.count) 类 · 手动 1 对 1 关联，不写原账源")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("spaces.spend.summary")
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
        .accessibilityIdentifier("spaces.spend.openButton")
        .accessibilityLabel("支付核对，待关联候选 \(unlinkedCount) 笔，异常 \(anomalyCount) 项")
        .accessibilityHint("轻点查看已导入消费流水与本机支出候选的只读核对")
    }

    private func experimentEntryCard(_ experimentViewModel: ExperimentViewModel) -> some View {
        let snap = experimentViewModel.snapshot
        let badgeText: String
        let badgeIcon: String
        let isHighlighted: Bool
        if !snap.isHealthAuthorized {
            badgeText = "未授权健康"
            badgeIcon = "lock.slash"
            isHighlighted = false
        } else if let diff = snap.formattedDifferenceText {
            badgeText = diff
            badgeIcon = "chart.bar.xaxis"
            isHighlighted = true
        } else {
            badgeText = "样本不足"
            badgeIcon = "hourglass"
            isHighlighted = false
        }
        let summaryText: String = snap.isHealthAuthorized
            ? "自动统计 · 晚咖啡 \(snap.lateCoffeeGroup.dayCount) 天 · 明确无摄入 \(snap.explicitNoCoffeeGroup.dayCount) 天 · 排除 \(snap.excludedDays.count) 项"
            : "导入已授权健康只读空间后自动统计次日睡眠，撤权即清空"

        return NavigationLink {
            ExperimentScreen(
                viewModel: experimentViewModel,
                spacesViewModel: viewModel,
                timelineViewModel: timelineViewModel,
                noteParseViewModel: noteParseViewModel,
                matterViewModel: matterViewModel,
                stageReviewViewModel: stageReviewViewModel
            )
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 6) {
                    Label("晚咖啡与次日睡眠", systemImage: "cup.and.saucer.fill")
                        .font(.headline)
                        .foregroundStyle(.primary)
                } trailing: {
                    Label(badgeText, systemImage: badgeIcon)
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(isHighlighted ? Color.indigo : Color.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(
                            Capsule(style: .continuous)
                                .fill(isHighlighted ? Color.indigo.opacity(0.12) : Color(.tertiarySystemGroupedBackground))
                        )
                        .accessibilityIdentifier("spaces.experiment.badge")
                }

                Text(summaryText)
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("spaces.experiment.summary")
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
        .accessibilityIdentifier("spaces.experiment.openButton")
        .accessibilityLabel("晚咖啡与次日睡眠，\(badgeText)，\(summaryText)")
        .accessibilityHint("轻点查看下午两点后咖啡摄入与明确无摄入两组的次日睡眠对比")
    }

    private func devicesEntryCard(_ devicesViewModel: DevicesViewModel) -> some View {
        let snap = devicesViewModel.snapshot
        let repairCount = snap.activeRepairCount
        let badgeText: String
        let badgeIcon: String
        let isHighlighted: Bool
        if repairCount > 0 {
            badgeText = "维修中 \(repairCount) 项"
            badgeIcon = "wrench.and.screwdriver.fill"
            isHighlighted = true
        } else if snap.hasDeviceSpaceImported {
            badgeText = "在用 \(snap.activeDeviceCount) 台"
            badgeIcon = "laptopcomputer"
            isHighlighted = false
        } else {
            badgeText = "未导入"
            badgeIcon = "laptopcomputer.slash"
            isHighlighted = false
        }
        let summaryText = snap.hasDeviceSpaceImported
            ? "在用 \(snap.activeDeviceCount) 台 · 跟进维修 \(repairCount) 项 · 已停用 \(snap.retiredDeviceCount) 台"
            : (snap.detachedRepairs.isEmpty
               ? "导入数码只读空间后为单台设备跟进维修进度与陪伴天数"
               : "原设备来源已撤销 · 保留本人独立维修事项 \(snap.detachedRepairs.count) 项")

        return NavigationLink {
            DevicesScreen(
                viewModel: devicesViewModel,
                matterViewModel: matterViewModel,
                timelineViewModel: timelineViewModel,
                noteParseViewModel: noteParseViewModel
            )
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 6) {
                    Label("数码设备与维修", systemImage: "laptopcomputer.and.iphone")
                        .font(.headline)
                        .foregroundStyle(.primary)
                } trailing: {
                    Label(badgeText, systemImage: badgeIcon)
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(isHighlighted ? Color.white : Color.indigo)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(
                            Capsule(style: .continuous)
                                .fill(isHighlighted ? Color.indigo : Color.indigo.opacity(0.12))
                        )
                        .accessibilityIdentifier("spaces.devices.badge")
                }

                Text(summaryText)
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("spaces.devices.summary")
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
        .accessibilityIdentifier("spaces.devices.openButton")
        .accessibilityLabel("数码设备与维修，\(badgeText)，\(summaryText)")
        .accessibilityHint("轻点查看已导入数码设备、维修跟进与陪伴天数")
    }

    private func pairedExchangeEntryCard(_ exchangeVM: PairedExchangeViewModel) -> some View {
        let badgeText: String
        let badgeIcon: String
        let isHighlighted: Bool
        if !exchangeVM.isFeatureEnabled {
            badgeText = "已关闭"
            badgeIcon = "slash.circle"
            isHighlighted = false
        } else if exchangeVM.pendingPreview != nil {
            badgeText = "待确认刷新"
            badgeIcon = "checkmark.shield.fill"
            isHighlighted = true
        } else if exchangeVM.activeDevice != nil {
            badgeText = "已配对"
            badgeIcon = "lock.shield.fill"
            isHighlighted = false
        } else {
            badgeText = "未配对"
            badgeIcon = "link.badge.plus"
            isHighlighted = false
        }

        let summaryText: String
        if !exchangeVM.isFeatureEnabled {
            summaryText = "配对刷新已关闭 · 可继续使用下方文件手动导入"
        } else if let preview = exchangeVM.pendingPreview {
            summaryText = "来自「\(preview.header.senderDisplayName)」· \(preview.header.categoryName) 第 \(preview.header.packageVersion) 版（\(preview.header.entryCount) 条）等待确认"
        } else if let active = exchangeVM.activeDevice {
            if let latest = exchangeVM.latestAppliedTransfer {
                summaryText = "\(active.displayName) · 最近刷新 \(latest.categoryName) 第 \(latest.packageVersion) 版（\(latest.entryCount) 条）"
            } else {
                summaryText = "已配对 \(active.displayName) · 核对码 \(active.verificationCode)"
            }
        } else {
            summaryText = "配对 Mac 后用加密单分类刷新替代手搬文件，可随时断开并清空缓存"
        }

        return NavigationLink {
            PairedExchangeScreen(
                viewModel: exchangeVM,
                spacesViewModel: viewModel
            )
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 6) {
                    Label("配对设备刷新", systemImage: "laptopcomputer.and.iphone")
                        .font(.headline)
                        .foregroundStyle(.primary)
                } trailing: {
                    Label(badgeText, systemImage: badgeIcon)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(isHighlighted ? Color.white : Color.indigo)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(
                            Capsule(style: .continuous)
                                .fill(isHighlighted ? Color.indigo : Color.indigo.opacity(0.12))
                        )
                        .accessibilityIdentifier("spaces.exchange.badge")
                }

                Text(summaryText)
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("spaces.exchange.summary")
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
        .accessibilityIdentifier("spaces.exchange.openButton")
        .accessibilityLabel("配对设备刷新，\(badgeText)，\(summaryText)")
        .accessibilityHint("轻点查看已配对 Mac、单分类字段预览与断开设置")
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("只读空间", systemImage: "square.stack.3d.up")
                .font(.headline)
            Text(SpacePresentation.headerDisclaimer)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("spaces.disclaimer")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private var importRow: some View {
        Button {
            viewModel.beginImport()
            isPickerPresented = true
        } label: {
            Label("从文件导入…", systemImage: "doc.badge.plus")
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 44)
                .padding(.vertical, 4)
        }
        .buttonStyle(.borderedProminent)
        .tint(.indigo)
        .accessibilityIdentifier("spaces.importButton")
        .accessibilityHint("打开系统文件选择器选择只读空间包")
    }

    private func errorCard(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("spaces.importError.message")
            Button("知道了") {
                viewModel.dismissError()
            }
            .font(.subheadline.weight(.semibold))
            .frame(minWidth: 72, minHeight: 44)
            .accessibilityIdentifier("spaces.importError.dismiss")
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(.systemOrange).opacity(0.14))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color(.systemOrange).opacity(0.4), lineWidth: 1)
        )
    }

    private func noticeCard(_ message: String) -> some View {
        Label(message, systemImage: "checkmark.circle.fill")
            .font(.footnote.weight(.medium))
            .foregroundStyle(.primary)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.indigo.opacity(0.10))
            )
            .accessibilityIdentifier("spaces.notice")
    }

    private var searchSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("搜索已导入条目与本机记录", text: $viewModel.searchQuery)
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .frame(minHeight: 44)
                .accessibilityIdentifier("spaces.searchField")
            if !viewModel.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if viewModel.searchHits.isEmpty {
                    Text("没有匹配结果")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("spaces.search.empty")
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(viewModel.searchHits) { hit in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(hit.kindLabel)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.indigo)
                                Text(hit.title)
                                    .font(.subheadline)
                                    .foregroundStyle(.primary)
                                    .lineLimit(2)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 4)
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("spaces.search.hit")
                            .accessibilityLabel("\(hit.kindLabel)：\(hit.title)")
                            .accessibilityValue(hit.kindLabel)
                        }
                    }
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color(.secondarySystemGroupedBackground))
                    )
                }
            }
        }
    }

    @ViewBuilder
    private var sourcesSection: some View {
        if viewModel.sources.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("尚未导入只读空间")
                    .font(.subheadline.weight(.medium))
                Text("在 Mac 生成合成导出后，用上方按钮从文件选择器导入。")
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
            .accessibilityIdentifier("spaces.emptyState")
        } else {
            ForEach(viewModel.sources) { source in
                sourceCard(source)
            }
        }
    }

    private func sourceCard(_ source: ImportedSpaceSource) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(source.spaceName)
                .font(.headline)
                .accessibilityIdentifier("spaces.source.name")
            Text(source.sourceInstance)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("spaces.source.instance")
            Text("采集时间 \(viewModel.formatObserved(source.observedAt)) · 完整快照 · 共 \(source.entryCount) 条")
                .font(.subheadline.monospacedDigit())
                .accessibilityIdentifier("spaces.source.observedAt")
            if source.isStale {
                Label(SpacePresentation.staleBanner, systemImage: "clock.badge.exclamationmark")
                    .font(.footnote)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("spaces.source.stale")
            }
            ForEach(source.categories, id: \.categoryKey) { category in
                Text(category.scopeLine)
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("spaces.source.category")
            }
            Text(SpacePresentation.snapshotNote)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("spaces.source.snapshotNote")

            VStack(alignment: .leading, spacing: 8) {
                Button {
                    viewModel.openSource(id: source.id)
                } label: {
                    Label("展开条目", systemImage: "list.bullet")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .padding(.horizontal, 12)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("spaces.source.openButton")

                Button {
                    viewModel.beginRefresh(sourceId: source.id)
                    isPickerPresented = true
                } label: {
                    Label("刷新…", systemImage: "arrow.clockwise")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .padding(.horizontal, 12)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("spaces.source.refreshButton")

                Button(role: .destructive) {
                    revokeCandidate = source
                } label: {
                    Label("撤掉来源", systemImage: "trash")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .padding(.horizontal, 12)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("spaces.source.revokeButton")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("spaces.source.card")
    }

    /// Single confirm path used by both the real 确认导入 button and the Release perf harness;
    /// announces import failures for VoiceOver.
    @MainActor
    @discardableResult
    func confirmPreviewImport() -> SpaceImportOutcome? {
        let outcome = viewModel.confirmImport()
        _ = spendViewModel?.reload()
        _ = experimentViewModel?.reload()
        _ = devicesViewModel?.reload()
        if outcome == nil, let error = viewModel.importErrorMessage {
            UIAccessibility.post(notification: .announcement, argument: error)
        }
        return outcome
    }
}

struct SpacePreviewCard: View {
    let package: SpacePackage
    @Bindable var viewModel: SpacesViewModel
    let onConfirm: () -> Void

    private var visibleEntries: [SpacePackageEntry] {
        Array(package.entries.prefix(50))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(viewModel.isRefreshingExistingSource ? "替换预览" : "导入预览")
                .font(.title3.weight(.semibold))
                .accessibilityIdentifier("spaces.preview.title")
            Text(SpacePresentation.previewSnapshotNote)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("spaces.preview.disclaimer")

            previewRow("来源实例", package.sourceInstance, identifier: "spaces.preview.sourceInstance", monospaced: true)
            previewRow("空间", package.spaceName, identifier: "spaces.preview.spaceName", monospaced: false)
            previewRow("采集时间", viewModel.formatObserved(package.observedAt), identifier: "spaces.preview.observedAt", monospaced: true)
            previewRow("完整范围", "共 \(package.entryCount) 条", identifier: "spaces.preview.entryCount", monospaced: false)

            ForEach(package.categories, id: \.categoryKey) { category in
                VStack(alignment: .leading, spacing: 4) {
                    Text("分类：\(category.displayName)")
                        .font(.subheadline.weight(.semibold))
                        .accessibilityIdentifier("spaces.preview.category")
                    Text("允许字段：\(category.fieldsText)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("spaces.preview.fields")
                }
            }

            Divider()

            Text("条目预览（\(package.entries.count)）")
                .font(.subheadline.weight(.semibold))
            VStack(alignment: .leading, spacing: 6) {
                ForEach(visibleEntries, id: \.id) { entry in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.title)
                            .font(.body)
                            .foregroundStyle(.primary)
                        if !entry.values.isEmpty {
                            Text(SpacePresentation.formattedValues(entry.values))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("spaces.preview.entry")
                }
                if package.entries.count > visibleEntries.count {
                    Text("其余 \(package.entries.count - visibleEntries.count) 条将在确认后导入")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("spaces.preview.moreEntries")
                }
            }

            HStack(spacing: 12) {
                Button("取消") {
                    viewModel.cancelPreview()
                }
                .buttonStyle(.bordered)
                .frame(minHeight: 44)
                .accessibilityIdentifier("spaces.preview.cancel")

                Button(viewModel.isRefreshingExistingSource ? "确认替换" : "确认导入") {
                    onConfirm()
                }
                .buttonStyle(.borderedProminent)
                .tint(.indigo)
                .frame(minHeight: 44)
                .accessibilityIdentifier("spaces.preview.confirm")
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("spaces.preview.card")
    }

    private func previewRow(_ title: String, _ value: String, identifier: String, monospaced: Bool) -> some View {
        AdaptiveRow(horizontalAlignment: .firstTextBaseline, horizontalSpacing: 12, verticalSpacing: 4) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        } trailing: {
            Text(value)
                .font(monospaced ? .subheadline.monospaced() : .subheadline)
                .foregroundStyle(.primary)
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(identifier)
        }
        .accessibilityElement(children: .combine)
    }
}
