import SwiftUI
import UniformTypeIdentifiers
import PersonalCore

struct PersonalArchiveDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }

    let data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    func makeFileWrapper() -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        makeFileWrapper()
    }
}

struct PrivacyScreen: View {
    @Bindable var viewModel: PrivacyViewModel
    let preferenceMemoryViewModel: PreferenceMemoryViewModel?
    let watchIntakeViewModel: WatchCoffeeIntakeViewModel?
    let timelineViewModel: TimelineViewModel?
    let noteParseViewModel: NoteParseViewModel?
    let matterViewModel: MatterViewModel?
    let stageReviewViewModel: StageReviewViewModel?
    #if DEBUG
    let debugExportDirectory: URL?
    #endif

    @State private var isFileExporterPresented = false
    @State private var pendingExportDocument: PersonalArchiveDocument?
    @State private var pendingExportPayload: PersonalArchiveExportPayload?
    @State private var pendingExportFilename: String = "personal-archive-v\(PersonalArchiveExport.currentSchemaVersion).json"

    #if DEBUG
    init(
        viewModel: PrivacyViewModel,
        preferenceMemoryViewModel: PreferenceMemoryViewModel? = nil,
        watchIntakeViewModel: WatchCoffeeIntakeViewModel? = nil,
        timelineViewModel: TimelineViewModel? = nil,
        noteParseViewModel: NoteParseViewModel? = nil,
        matterViewModel: MatterViewModel? = nil,
        stageReviewViewModel: StageReviewViewModel? = nil,
        debugExportDirectory: URL? = nil
    ) {
        self.viewModel = viewModel
        self.preferenceMemoryViewModel = preferenceMemoryViewModel
        self.watchIntakeViewModel = watchIntakeViewModel
        self.timelineViewModel = timelineViewModel
        self.noteParseViewModel = noteParseViewModel
        self.matterViewModel = matterViewModel
        self.stageReviewViewModel = stageReviewViewModel
        self.debugExportDirectory = debugExportDirectory
    }
    #else
    init(
        viewModel: PrivacyViewModel,
        preferenceMemoryViewModel: PreferenceMemoryViewModel? = nil,
        watchIntakeViewModel: WatchCoffeeIntakeViewModel? = nil,
        timelineViewModel: TimelineViewModel? = nil,
        noteParseViewModel: NoteParseViewModel? = nil,
        matterViewModel: MatterViewModel? = nil,
        stageReviewViewModel: StageReviewViewModel? = nil
    ) {
        self.viewModel = viewModel
        self.preferenceMemoryViewModel = preferenceMemoryViewModel
        self.watchIntakeViewModel = watchIntakeViewModel
        self.timelineViewModel = timelineViewModel
        self.noteParseViewModel = noteParseViewModel
        self.matterViewModel = matterViewModel
        self.stageReviewViewModel = stageReviewViewModel
    }
    #endif

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let storageError = viewModel.storageErrorMessage {
                    PrivacyErrorBanner(message: storageError, identifier: "privacy.storageError")
                }

                if let status = viewModel.statusBannerMessage {
                    statusBanner(message: status)
                }

                if let preferenceMemoryViewModel {
                    preferenceMemoryEntryCard(preferenceMemoryViewModel)
                }

                if let watchIntakeViewModel {
                    watchShortcutCard(watchIntakeViewModel)
                }

                inventoryCard
                exportCard
                deletionCard
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("我的")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            _ = viewModel.loadInventory()
            _ = preferenceMemoryViewModel?.reload()
            watchIntakeViewModel?.reloadSummary()
        }
        .fileExporter(
            isPresented: $isFileExporterPresented,
            document: pendingExportDocument,
            contentType: .json,
            defaultFilename: pendingExportFilename
        ) { result in
            viewModel.recordFileExporterCompletion(
                result: result,
                payload: pendingExportPayload
            )
            pendingExportDocument = nil
            pendingExportPayload = nil
        }
        .sheet(
            isPresented: Binding(
                get: { viewModel.activeDeletionPreview != nil },
                set: { presented in
                    if !presented, viewModel.activeDeletionPreview != nil {
                        viewModel.cancelDeletionPreview()
                    }
                }
            )
        ) {
            if let preview = viewModel.activeDeletionPreview {
                PrivacyDeletionPreviewSheet(
                    preview: preview,
                    errorMessage: viewModel.deletionErrorMessage,
                    onCancel: {
                        viewModel.cancelDeletionPreview()
                    },
                    onConfirm: {
                        _ = viewModel.confirmActiveDeletion()
                    }
                )
            }
        }
    }

    // MARK: - Cards

    private func preferenceMemoryEntryCard(_ memoryVM: PreferenceMemoryViewModel) -> some View {
        NavigationLink {
            PreferenceMemoryScreen(
                viewModel: memoryVM,
                timelineViewModel: timelineViewModel,
                noteParseViewModel: noteParseViewModel,
                matterViewModel: matterViewModel,
                stageReviewViewModel: stageReviewViewModel
            )
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                    Label("个人偏好", systemImage: "person.text.rectangle")
                        .font(.headline)
                        .foregroundStyle(.primary)
                } trailing: {
                    HStack(spacing: 4) {
                        Text("生效 \(memoryVM.activeApprovedCount) · 待确认 \(memoryVM.pendingPreferences.count)")
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.indigo)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                }

                Text("检查来源、范围、有效期与修改记录，支持随时修改或忘记并在重新提问中对比脱敏请求。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("privacy.openPreferenceMemory")
        .accessibilityLabel("个人偏好")
    }

    private func watchShortcutCard(_ watchVM: WatchCoffeeIntakeViewModel) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                Label("Apple Watch 捷径", systemImage: "applewatch")
                    .font(.headline)
                    .foregroundStyle(.primary)
            } trailing: {
                Label(
                    watchVM.isWatchConnected ? "已连手表" : "待连接",
                    systemImage: watchVM.isWatchConnected ? "checkmark.circle.fill" : "clock.arrow.circlepath"
                )
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.indigo)
            }

            Text(watchVM.summaryText)
                .font(.subheadline.weight(.medium).monospacedDigit())
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("privacy.watch.summary")

            Text(watchVM.connectionStatusText)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("privacy.watch.connection")

            if let lastStatus = watchVM.lastIntakeStatusMessage {
                Label(lastStatus, systemImage: "checkmark.circle")
                    .font(.footnote)
                    .foregroundStyle(.indigo)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("privacy.watch.lastStatus")
            }

            Text("手表点一次先存本地队列，恢复配对连接后按稳定操作号幂等入库；不走独立蜂窝网络与语音识别。")
                .font(.caption)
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
        .accessibilityIdentifier("privacy.watchCard")
    }

    private var inventoryCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("数据归属一览", systemImage: "tray.full")
                .font(.headline)
                .foregroundStyle(.primary)

            Text("本机自有数据归你所有，可随时完整导出；外来只读来源副本与派生缓存仅用于本机查阅，不会混入个人档案。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let inv = viewModel.inventory {
                if inv.hasUnregisteredTables {
                    PrivacyErrorBanner(
                        message: PrivacyDataRegistry.unregisteredTablesErrorMessage(inv.unregisteredSQLiteTables),
                        identifier: "privacy.unregisteredWarning"
                    )
                }

                summaryPillGrid(inventory: inv)

                ownershipSection(
                    ownership: .ownPersonal,
                    categories: inv.ownCategories
                )
                ownershipSection(
                    ownership: .importedSourceCopy,
                    categories: inv.importedCategories
                )
                ownershipSection(
                    ownership: .derivedLocalCacheAndPending,
                    categories: inv.derivedCategories
                )
            } else {
                Text("正在读取本机数据归属统计…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("privacy.inventoryCard")
    }

    private func summaryPillGrid(inventory: PrivacyOwnershipInventory) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            summaryStatBox(
                title: PrivacyDataOwnership.ownPersonal.displayTitle,
                count: inventory.ownPersonalTotalCount,
                subtitle: "会导出",
                systemImage: PrivacyDataOwnership.ownPersonal.systemImage,
                identifier: "privacy.inventory.ownTotal"
            )
            summaryStatBox(
                title: PrivacyDataOwnership.importedSourceCopy.displayTitle,
                count: inventory.importedSourceTotalCount,
                subtitle: "不导出",
                systemImage: PrivacyDataOwnership.importedSourceCopy.systemImage,
                identifier: "privacy.inventory.importedTotal"
            )
            summaryStatBox(
                title: PrivacyDataOwnership.derivedLocalCacheAndPending.displayTitle,
                count: inventory.derivedCacheAndPendingTotalCount,
                subtitle: "不导出",
                systemImage: PrivacyDataOwnership.derivedLocalCacheAndPending.systemImage,
                identifier: "privacy.inventory.derivedTotal"
            )
        }
    }

    private func summaryStatBox(
        title: String,
        count: Int,
        subtitle: String,
        systemImage: String,
        identifier: String
    ) -> some View {
        AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
            Label(title, systemImage: systemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        } trailing: {
            Text("\(count) 项（\(subtitle)）")
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(.indigo)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(.tertiarySystemGroupedBackground))
        )
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier)
        .accessibilityLabel("\(title)，\(count) 项，\(subtitle)")
        .accessibilityValue("\(count)")
    }

    private func ownershipSection(
        ownership: PrivacyDataOwnership,
        categories: [PrivacyDataCategoryCount]
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                Label(ownership.displayTitle, systemImage: ownership.systemImage)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.indigo)
            } trailing: {
                Text(ownership.exportRuleSummary)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 6) {
                ForEach(categories) { category in
                    VStack(alignment: .leading, spacing: 2) {
                        AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 2) {
                            Text(category.displayName)
                                .font(.subheadline)
                                .foregroundStyle(.primary)
                                .fixedSize(horizontal: false, vertical: true)
                        } trailing: {
                            Text("\(category.itemCount) \(category.unit)")
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.primary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Text(category.ownershipNote)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 4)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("privacy.category.\(category.id)")
                    .accessibilityLabel("\(category.displayName)，\(category.itemCount) \(category.unit)")
                    .accessibilityValue("\(category.itemCount)")
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(.tertiarySystemGroupedBackground))
            )
        }
    }

    private var exportCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("导出个人档案", systemImage: "square.and.arrow.up")
                .font(.headline)
                .foregroundStyle(.primary)

            Text("导出带版本号（v\(PersonalArchiveExport.currentSchemaVersion)）的 JSON 个人档案，包含你的原文、时间修正历史、本地结果、事项、快捷咖啡、支出关联元数据、收藏与地点；严格排除外来只读空间正文、派生缓存与凭据。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                triggerExportAction()
            } label: {
                Label("导出个人档案", systemImage: "arrow.down.doc")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .padding(.horizontal, 12)
            }
            .buttonStyle(.borderedProminent)
            .tint(.indigo)
            .accessibilityIdentifier("privacy.exportButton")
            .accessibilityLabel("导出个人档案")

            if let receipt = viewModel.lastExportReceipt {
                VStack(alignment: .leading, spacing: 4) {
                    Label("导出成功（v\(receipt.schemaVersion)）", systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.indigo)
                    Text("已导出 \(receipt.ownEntryCount) 条原文（共 \(receipt.totalOwnRecordCount) 项自有记录），已排除 \(receipt.excludedImportedSourceCount) 个外来来源，文件大小 \(receipt.byteCount) 字节。")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let fileName = receipt.destinationFileName {
                        Text("文件：\(fileName)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.indigo.opacity(0.10))
                )
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("privacy.exportReceipt")
            }

            if let exportError = viewModel.exportErrorMessage {
                PrivacyErrorBanner(message: exportError, identifier: "privacy.exportError")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("privacy.exportCard")
    }

    private var deletionCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("按范围清除本机数据", systemImage: "trash")
                .font(.headline)
                .foregroundStyle(.primary)

            Text("请先选择清除范围并预览精确数量；预览页点击取消不会做任何改动。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 8) {
                ForEach(PrivacyDeletionScope.allCases) { scope in
                    scopeOptionButton(scope)
                }
            }

            Button {
                _ = viewModel.beginDeletionPreview()
            } label: {
                Label("预览清除范围", systemImage: "eye")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .padding(.horizontal, 12)
            }
            .buttonStyle(.bordered)
            .tint(.indigo)
            .accessibilityIdentifier("privacy.previewDeleteButton")
            .accessibilityLabel("预览清除范围")

            if let receipt = viewModel.lastDeletionReceipt {
                VStack(alignment: .leading, spacing: 4) {
                    Label("已完成清除：\(receipt.scope.displayTitle)", systemImage: "checkmark.shield.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text("已清除 \(receipt.totalClearedCount) 项。\(receipt.externalBoundaryDisclosure)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(.tertiarySystemGroupedBackground))
                )
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("privacy.deletionReceipt")
            }

            if let deletionError = viewModel.deletionErrorMessage {
                PrivacyErrorBanner(message: deletionError, identifier: "privacy.deletionError")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("privacy.deletionCard")
    }

    private func scopeOptionButton(_ scope: PrivacyDeletionScope) -> some View {
        let isSelected = viewModel.selectedScope == scope
        return Button {
            viewModel.selectScope(scope)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? Color.indigo : Color.secondary)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Image(systemName: scope.systemImage)
                            .font(.subheadline)
                            .foregroundStyle(isSelected ? Color.indigo : Color.secondary)
                            .accessibilityHidden(true)
                        Text(scope.displayTitle)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text(scope.detailText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isSelected ? Color.indigo.opacity(0.10) : Color(.tertiarySystemGroupedBackground))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(isSelected ? Color.indigo : Color.clear, lineWidth: 1.5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("privacy.scope.\(scope.rawValue)")
        .accessibilityLabel(scope.displayTitle)
        .accessibilityValue(isSelected ? "已选" : "未选")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func statusBanner(message: String) -> some View {
        Label(message, systemImage: "info.circle.fill")
            .font(.subheadline)
            .foregroundStyle(.primary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.indigo.opacity(0.10))
            )
            .accessibilityIdentifier("privacy.statusBanner")
    }

    // MARK: - Actions

    private func triggerExportAction() {
        #if DEBUG
        if let debugDir = debugExportDirectory {
            let destination = debugDir.appendingPathComponent(viewModel.suggestedExportFilename)
            _ = viewModel.exportDirectly(to: destination)
            return
        }
        #endif
        guard let payload = viewModel.prepareExportPayload() else { return }
        pendingExportDocument = PersonalArchiveDocument(data: payload.data)
        pendingExportPayload = payload
        pendingExportFilename = viewModel.suggestedExportFilename
        isFileExporterPresented = true
    }

    /// Direct export entry point used by Release performance benchmarks on a mounted `PrivacyScreen`.
    @MainActor
    @discardableResult
    func performExportToURL(_ destinationURL: URL) -> PersonalExportReceipt? {
        viewModel.exportDirectly(to: destinationURL)
    }
}

private struct PrivacyErrorBanner: View {
    let message: String
    let identifier: String

    var body: some View {
        Label(message, systemImage: "exclamationmark.triangle.fill")
            .font(.subheadline)
            .foregroundStyle(.primary)
            .fixedSize(horizontal: false, vertical: true)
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
            .accessibilityIdentifier(identifier)
    }
}

private struct PrivacyDeletionPreviewSheet: View {
    let preview: PrivacyDeletionPreview
    let errorMessage: String?
    let onCancel: () -> Void
    let onConfirm: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        Label(preview.scope.displayTitle, systemImage: preview.scope.systemImage)
                            .font(.headline)
                            .foregroundStyle(.primary)
                            .accessibilityIdentifier("privacy.preview.scopeTitle")

                        Text("将受影响的本机数据共计 \(preview.totalAffectedCount) 项")
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.indigo)
                            .accessibilityIdentifier("privacy.preview.totalCount")
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(Color(.secondarySystemGroupedBackground))
                    )

                    if preview.hasUnregisteredTables {
                        PrivacyErrorBanner(
                            message: PrivacyDataRegistry.unregisteredTablesDeletionErrorMessage(preview.unregisteredTables),
                            identifier: "privacy.preview.unregisteredWarning"
                        )
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("受影响明细")
                            .font(.headline)
                            .foregroundStyle(.primary)

                        ForEach(preview.affectedItems) { item in
                            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 2) {
                                Text("\(item.displayName)（\(item.actionSummary)）")
                                    .font(.subheadline)
                                    .foregroundStyle(.primary)
                                    .fixedSize(horizontal: false, vertical: true)
                            } trailing: {
                                Text("\(item.count) \(item.unit)")
                                    .font(.subheadline.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(.primary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.vertical, 4)
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("privacy.preview.item.\(item.id)")
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(Color(.secondarySystemGroupedBackground))
                    )

                    VStack(alignment: .leading, spacing: 8) {
                        Label("保留范围", systemImage: "checkmark.shield")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.indigo)
                        Text(preview.preservedSummary)
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("privacy.preview.preservedSummary")
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(Color(.secondarySystemGroupedBackground))
                    )

                    VStack(alignment: .leading, spacing: 8) {
                        Label("外部副本边界说明", systemImage: "exclamationmark.shield.fill")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.primary)
                        Text(preview.externalBoundaryDisclosure)
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("privacy.preview.boundaryDisclosure")
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(Color(.systemOrange).opacity(0.14))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(Color(.systemOrange).opacity(0.4), lineWidth: 1)
                    )

                    if let errorMessage {
                        PrivacyErrorBanner(message: errorMessage, identifier: "privacy.preview.error")
                    }

                    actionButtons
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("清除范围预览")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    @ViewBuilder
    private var actionButtons: some View {
        let cancelBtn = Button(role: .cancel) {
            onCancel()
        } label: {
            Text("取消")
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .tint(.indigo)
        .accessibilityIdentifier("privacy.preview.cancelButton")

        let confirmBtn = Button(role: .destructive) {
            onConfirm()
        } label: {
            Text("确认清除")
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.borderedProminent)
        .tint(.red)
        .accessibilityIdentifier("privacy.preview.confirmButton")

        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: 10) {
                cancelBtn
                confirmBtn
            }
        } else {
            HStack(spacing: 12) {
                cancelBtn
                confirmBtn
            }
        }
    }
}
