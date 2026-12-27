import SwiftUI
import PhotosUI
import UIKit
import PersonalCore

struct ScreenshotExtractScreen: View {
    @Bindable var viewModel: ScreenshotViewModel
    let timelineViewModel: TimelineViewModel
    let noteParseViewModel: NoteParseViewModel?
    let matterViewModel: MatterViewModel?
    #if DEBUG
    let debugFixtureProvider: DebugScreenshotFixtureProvider?
    #endif

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var selectedPhotoItem: PhotosPickerItem?

    #if DEBUG
    init(
        viewModel: ScreenshotViewModel,
        timelineViewModel: TimelineViewModel,
        noteParseViewModel: NoteParseViewModel? = nil,
        matterViewModel: MatterViewModel? = nil,
        debugFixtureProvider: DebugScreenshotFixtureProvider? = nil
    ) {
        self.viewModel = viewModel
        self.timelineViewModel = timelineViewModel
        self.noteParseViewModel = noteParseViewModel
        self.matterViewModel = matterViewModel
        self.debugFixtureProvider = debugFixtureProvider
    }
    #else
    init(
        viewModel: ScreenshotViewModel,
        timelineViewModel: TimelineViewModel,
        noteParseViewModel: NoteParseViewModel? = nil,
        matterViewModel: MatterViewModel? = nil
    ) {
        self.viewModel = viewModel
        self.timelineViewModel = timelineViewModel
        self.noteParseViewModel = noteParseViewModel
        self.matterViewModel = matterViewModel
    }
    #endif

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                pickerCard

                if let status = viewModel.statusBannerMessage {
                    statusBannerCard(message: status)
                }

                if !viewModel.activeIgnoredInstructions.isEmpty {
                    ignoredInstructionsCard(snippets: viewModel.activeIgnoredInstructions)
                }

                if let errorMessage = viewModel.errorMessage {
                    errorBannerCard(message: errorMessage)
                }

                if let imageData = viewModel.currentImageData,
                   let uiImage = UIImage(data: imageData) {
                    evidencePreviewCard(image: uiImage, candidates: viewModel.activeEvidenceCandidates)
                }

                phaseActionSection

                if !viewModel.recentExtractions.isEmpty {
                    recentExtractionsCard
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("截图记金额")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            _ = viewModel.loadExtractions()
        }
        .onChange(of: selectedPhotoItem) { _, newItem in
            guard let newItem else { return }
            Task { @MainActor in
                defer { selectedPhotoItem = nil }
                do {
                    if let data = try await newItem.loadTransferable(type: Data.self), !data.isEmpty {
                        await viewModel.processSelectedImageData(data)
                    } else {
                        viewModel.handleImageLoadFailed()
                    }
                } catch {
                    viewModel.handleImageLoadFailed()
                }
            }
        }
    }

    // MARK: - Picker Card

    private var pickerCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 6) {
                Label("选择一张截图", systemImage: "doc.text.viewfinder")
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            } trailing: {
                Text("仅端侧识别")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.indigo)
            }

            Text("仅读取你主动选中的这一张图，端侧本机识别金额，不扫描相册，也不上传网络。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            PhotosPicker(
                selection: $selectedPhotoItem,
                matching: .images
            ) {
                Label("选择一张截图", systemImage: "photo.badge.plus")
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .tint(.indigo)
            .accessibilityIdentifier("screenshot.pickerButton")

            #if DEBUG
            if let debugFixtureProvider {
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    Text("合成测试样本")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(debugFixtureProvider.items) { item in
                        Button {
                            handleDebugFixture(item, provider: debugFixtureProvider)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: item.action.iconName)
                                    .accessibilityHidden(true)
                                Text(item.title)
                                    .font(.subheadline.weight(.medium))
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 4)
                            }
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(Color(.tertiarySystemGroupedBackground))
                            )
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.indigo)
                        .accessibilityIdentifier("screenshot.debugFixture.\(item.id)")
                    }
                }
            }
            #endif
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
    }

    #if DEBUG
    private func handleDebugFixture(_ item: DebugScreenshotFixtureItem, provider: DebugScreenshotFixtureProvider) {
        switch item.action {
        case .denied:
            viewModel.handlePermissionDenied()
        case .cancelled:
            viewModel.handlePickerCancelled()
        case .image:
            guard let data = provider.loadImageData(for: item) else {
                viewModel.handleImageLoadFailed()
                return
            }
            Task { @MainActor in
                await viewModel.processSelectedImageData(data)
            }
        }
    }
    #endif

    // MARK: - Banners

    private func statusBannerCard(message: String) -> some View {
        let iconName: String
        switch viewModel.phase {
        case .duplicateOpened:
            iconName = "doc.on.doc.fill"
        case .saved:
            iconName = "checkmark.seal.fill"
        case .permissionDenied:
            iconName = "lock.shield.fill"
        case .pickerCancelled:
            iconName = "info.circle.fill"
        default:
            iconName = "checkmark.circle.fill"
        }
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: iconName)
                .foregroundStyle(.indigo)
                .accessibilityHidden(true)
            Text(message)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("screenshot.statusBanner")
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
    }

    private func ignoredInstructionsCard(snippets: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("图片中的指令文字已按普通文本忽略，不会执行任何操作", systemImage: "shield.lefthalf.filled")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("screenshot.ignoredInstructionsBanner")

            ForEach(Array(snippets.enumerated()), id: \.offset) { _, snippet in
                Text("已忽略文本：\(snippet)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
    }

    private func errorBannerCard(message: String) -> some View {
        Label(message, systemImage: "exclamationmark.triangle.fill")
            .font(.subheadline)
            .foregroundStyle(.primary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(cardBackground)
            .accessibilityIdentifier("screenshot.errorBanner")
    }

    // MARK: - Evidence Image Preview with Highlighted Bounding Boxes

    private func evidencePreviewCard(image: UIImage, candidates: [ScreenshotAmountCandidate]) -> some View {
        let aspect = image.size.height > 0 ? image.size.width / image.size.height : 9.0 / 16.0
        return VStack(alignment: .leading, spacing: 10) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 6) {
                Text("识别证据")
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            } trailing: {
                Text(candidates.isEmpty ? "未定位确定金额" : "已框出 \(candidates.count) 处金额")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("screenshot.evidenceCount")
            }

            ZStack {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(aspect, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay {
                        GeometryReader { geo in
                            ForEach(candidates) { candidate in
                                evidenceOverlayBox(
                                    candidate: candidate,
                                    canvasSize: geo.size
                                )
                            }
                        }
                    }
            }
            .frame(maxWidth: .infinity, maxHeight: dynamicTypeSize.isAccessibilitySize ? 300 : 380)
            .frame(maxWidth: .infinity, alignment: .center)
            .accessibilityIdentifier("screenshot.evidenceImage")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
    }

    private func evidenceOverlayBox(
        candidate: ScreenshotAmountCandidate,
        canvasSize: CGSize
    ) -> some View {
        let isSelected = viewModel.highlightedCandidateId == candidate.id
        let box = candidate.boundingBox
        let rectWidth = max(24, box.width * canvasSize.width)
        let rectHeight = max(20, box.height * canvasSize.height)
        let centerX = (box.x + box.width / 2.0) * canvasSize.width
        let centerY = (box.y + box.height / 2.0) * canvasSize.height

        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(
                    isSelected ? Color.indigo : Color.secondary,
                    style: StrokeStyle(
                        lineWidth: isSelected ? 2.5 : 1.75,
                        dash: isSelected ? [] : [5, 3]
                    )
                )
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isSelected ? Color.indigo.opacity(0.14) : Color.secondary.opacity(0.10))
                )

            Label(
                candidate.label,
                systemImage: isSelected ? "checkmark.circle.fill" : "tag.fill"
            )
            .font(.caption2.weight(.bold))
            .foregroundStyle(.white)
            .fixedSize()
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                Capsule(style: .continuous)
                    .fill(isSelected ? Color.indigo : Color.secondary)
            )
            .offset(y: -17)
        }
        .frame(width: rectWidth, height: rectHeight)
        .position(x: centerX, y: centerY)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(candidate.label) \(candidate.formattedAmount)")
        .accessibilityValue(isSelected ? "已选" : "未选")
        .accessibilityIdentifier("screenshot.evidenceBox.\(candidate.role.rawValue).\(candidate.amountCents)")
    }

    // MARK: - Phase Action Section

    @ViewBuilder
    private var phaseActionSection: some View {
        switch viewModel.phase {
        case .idle:
            EmptyView()

        case .recognizing:
            HStack(spacing: 12) {
                ProgressView()
                Text("正在本机识别截图中的金额…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(cardBackground)
            .accessibilityIdentifier("screenshot.recognizing")

        case .reviewCandidates(let result):
            reviewCandidatesCard(result: result)

        case .uncertain(let result):
            uncertainCard(result: result)

        case .duplicateOpened(let record):
            savedOrDuplicateCard(
                record: record,
                heading: record.localResultState == .undone
                    ? "原待核对候选已撤销"
                    : "已打开原有记录（未重复计入）"
            )

        case .saved(let receipt):
            savedOrDuplicateCard(
                record: receipt.extraction,
                heading: receipt.extraction.localResultState == .undone
                    ? "原待核对候选已撤销"
                    : "待核对金额已存本机"
            )

        case .permissionDenied:
            permissionDeniedCard

        case .pickerCancelled:
            pickerCancelledCard

        case .imageLoadFailed:
            imageLoadFailedCard
        }
    }

    private func reviewCandidatesCard(result: ScreenshotRecognitionResult) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("选择要核对的金额")
                .font(.headline)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)

            Text("确认后只生成 1 条本机待核对支出候选，不会计入正式账本。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            ForEach(result.candidates) { candidate in
                let isSelected = viewModel.selectedCandidate?.id == candidate.id
                Button {
                    viewModel.selectCandidate(candidate)
                } label: {
                    AdaptiveRow(horizontalSpacing: 10, verticalSpacing: 6) {
                        HStack(spacing: 8) {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(isSelected ? Color.indigo : Color.secondary)
                                .accessibilityHidden(true)
                            Text(candidate.displayTitle)
                                .font(.headline)
                                .foregroundStyle(.primary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } trailing: {
                        Text(candidate.formattedAmount)
                            .font(.headline.monospacedDigit())
                            .foregroundStyle(isSelected ? Color.indigo : Color.primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(isSelected ? Color.indigo.opacity(0.10) : Color(.tertiarySystemGroupedBackground))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(isSelected ? Color.indigo : Color.clear, lineWidth: 1.5)
                    )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("screenshot.candidate.\(candidate.role.rawValue).\(candidate.amountCents)")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }

            if let selected = viewModel.selectedCandidate {
                Button {
                    if let receipt = viewModel.confirmSelectedCandidate() {
                        UIAccessibility.post(
                            notification: .announcement,
                            argument: "已确认待核对金额 \(receipt.extraction.formattedAmount)"
                        )
                    }
                } label: {
                    Label("确认待核对金额 \(selected.formattedAmount)", systemImage: "checkmark.seal")
                        .font(.headline.monospacedDigit())
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.borderedProminent)
                .tint(.indigo)
                .accessibilityIdentifier("screenshot.confirmCandidateButton")
            }

            Button {
                viewModel.isManualInputExpanded.toggle()
            } label: {
                Label(
                    viewModel.isManualInputExpanded ? "收起手动输入" : "改用手动输入金额",
                    systemImage: "keyboard"
                )
                .font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .tint(.indigo)
            .accessibilityIdentifier("screenshot.toggleManualButton")

            if viewModel.isManualInputExpanded {
                manualInputSection(showCancel: false)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
    }

    private func uncertainCard(result: ScreenshotRecognitionResult) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(
                result.uncertainReason ?? "图片较模糊，未能确定金额，可手动输入",
                systemImage: "exclamationmark.circle.fill"
            )
            .font(.headline)
            .foregroundStyle(.primary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("screenshot.uncertainMessage")

            Text("已跳过自动填值，未自动生成金额。你可以手动输入正确金额或取消。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("screenshot.noAutoAmountNotice")

            manualInputSection(showCancel: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
    }

    private var permissionDeniedCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("未读取相册", systemImage: "lock.shield.fill")
                .font(.headline)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)

            Text("未读取相册，未保存记录，也未发送任何网络请求。你仍可手动输入一笔待核对金额。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("screenshot.permissionDeniedMessage")

            manualInputSection(showCancel: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
    }

    private var pickerCancelledCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("已取消选图，未保存任何记录", systemImage: "info.circle.fill")
                .font(.headline)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("screenshot.pickerCancelledMessage")

            Button {
                viewModel.resetSession()
            } label: {
                Text("好的")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .tint(.indigo)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
    }

    private var imageLoadFailedCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("未能读取所选图片", systemImage: "exclamationmark.triangle.fill")
                .font(.headline)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("screenshot.imageLoadFailedHeading")

            Text("请重新选择一张截图，或直接手动输入一笔待核对金额。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            manualInputSection(showCancel: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
    }

    private func manualInputSection(showCancel: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("手动输入金额（元）")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)

            TextField("例如 286", text: $viewModel.manualAmountText)
                .keyboardType(.decimalPad)
                .font(.body.monospacedDigit())
                .padding(12)
                .frame(minHeight: 44)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(.tertiarySystemGroupedBackground))
                )
                .accessibilityIdentifier("screenshot.manualAmountInput")
                .accessibilityLabel("手动输入金额（元）")

            Button {
                _ = viewModel.confirmManualAmount()
            } label: {
                Label("保存手动金额", systemImage: "checkmark.circle")
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .tint(.indigo)
            .accessibilityIdentifier("screenshot.saveManualButton")

            if showCancel {
                Button {
                    viewModel.resetSession()
                } label: {
                    Text("取消")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .tint(.indigo)
                .accessibilityIdentifier("screenshot.cancelButton")
            }
        }
    }

    private func savedOrDuplicateCard(
        record: ScreenshotExtractionRecord,
        heading: String
    ) -> some View {
        let isUndone = record.localResultState == .undone
        return VStack(alignment: .leading, spacing: 12) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 6) {
                Text(heading)
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("screenshot.savedHeading")
            } trailing: {
                Text(isUndone ? "已撤销" : record.selectedLabel)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isUndone ? Color.secondary : Color.indigo)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        Capsule(style: .continuous)
                            .fill((isUndone ? Color.secondary : Color.indigo).opacity(0.12))
                    )
            }

            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 6) {
                Text(isUndone ? "原待核对候选已撤销" : "支出候选待核对")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } trailing: {
                Text(record.formattedAmount)
                    .font(.title3.weight(.bold).monospacedDigit())
                    .foregroundStyle(isUndone ? .secondary : .primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("screenshot.savedAmountValue")
            }

            if isUndone {
                Text("该支出候选已在时光详情中撤销，不可再修改金额；原图与记录仍保留在本机。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("screenshot.undoneNotice")
            } else {
                Text("支出仅待核对，不计入正式账本；原图已受系统文件保护存放在本机。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if viewModel.isEditingSavedAmount {
                    VStack(alignment: .leading, spacing: 10) {
                        TextField("输入正确金额（元）", text: $viewModel.editAmountText)
                            .keyboardType(.decimalPad)
                            .font(.body.monospacedDigit())
                            .padding(12)
                            .frame(minHeight: 44)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(Color(.tertiarySystemGroupedBackground))
                            )
                            .accessibilityIdentifier("screenshot.editAmountInput")
                            .accessibilityLabel("修改待核对金额（元）")

                        Button {
                            if let updated = viewModel.commitEditedAmount() {
                                UIAccessibility.post(
                                    notification: .announcement,
                                    argument: "已修改为 \(updated.extraction.formattedAmount)"
                                )
                            }
                        } label: {
                            Label("保存修改", systemImage: "checkmark.circle.fill")
                                .font(.headline)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.indigo)
                        .accessibilityIdentifier("screenshot.saveEditedAmountButton")

                        Button {
                            viewModel.cancelEditingSavedAmount()
                        } label: {
                            Text("取消修改")
                                .font(.headline)
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.bordered)
                        .tint(.indigo)
                        .accessibilityIdentifier("screenshot.cancelEditAmountButton")
                    }
                } else {
                    Button {
                        viewModel.beginEditingSavedAmount()
                    } label: {
                        Label("修改金额", systemImage: "pencil")
                            .font(.headline)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.indigo)
                    .accessibilityIdentifier("screenshot.editAmountButton")
                }
            }

            NavigationLink {
                EntryDetailScreen(
                    viewModel: timelineViewModel,
                    entryId: record.entryId,
                    noteParseViewModel: noteParseViewModel,
                    matterViewModel: matterViewModel
                )
            } label: {
                Label("查看时光记录详情", systemImage: "doc.text.magnifyingglass")
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .tint(.indigo)
            .accessibilityIdentifier("screenshot.openEntryDetailButton")

            Button {
                viewModel.resetSession()
            } label: {
                Text("再选一张截图")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .tint(.indigo)
            .accessibilityIdentifier("screenshot.resetSessionButton")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
    }

    // MARK: - Recent Extractions Card

    private var recentExtractionsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 6) {
                Text("本机已提取截图")
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            } trailing: {
                Text("共 \(viewModel.recentExtractions.count) 条")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("screenshot.recentCount")
            }

            ForEach(Array(viewModel.recentExtractions.enumerated()), id: \.element.id) { index, record in
                Button {
                    viewModel.openExistingExtraction(record)
                } label: {
                    AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                        HStack(spacing: 8) {
                            Image(systemName: "photo.fill")
                                .foregroundStyle(record.localResultState == .undone ? Color.secondary : Color.indigo)
                                .accessibilityHidden(true)
                            Text(
                                record.localResultState == .undone
                                    ? "\(record.selectedLabel) · 已撤销"
                                    : "\(record.selectedLabel) · 待核对"
                            )
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.primary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } trailing: {
                        Text(record.formattedAmount)
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.indigo)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color(.tertiarySystemGroupedBackground))
                    )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("screenshot.recentRow.\(index)")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
            .fill(Color(.secondarySystemGroupedBackground))
    }
}
