import SwiftUI
import UIKit
import PersonalCore

struct ReviewScreen: View {
    @Bindable var viewModel: PhotoReviewViewModel
    let stageReviewViewModel: StageReviewViewModel?
    let timelineViewModel: TimelineViewModel?
    let noteParseViewModel: NoteParseViewModel?
    let matterViewModel: MatterViewModel?

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var selectedMetricForSources: StageReviewMetricKind?
    @State private var isCustomRangeSheetPresented = false
    @State private var selectedFeaturedEntryId: UUID?

    init(
        viewModel: PhotoReviewViewModel,
        stageReviewViewModel: StageReviewViewModel? = nil,
        timelineViewModel: TimelineViewModel? = nil,
        noteParseViewModel: NoteParseViewModel? = nil,
        matterViewModel: MatterViewModel? = nil
    ) {
        self.viewModel = viewModel
        self.stageReviewViewModel = stageReviewViewModel
        self.timelineViewModel = timelineViewModel
        self.noteParseViewModel = noteParseViewModel
        self.matterViewModel = matterViewModel
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if stageReviewViewModel == nil || viewModel.canRequestAuthorization {
                    authorizationCard
                }

                if let stageReviewViewModel {
                    stageControlsCard(stageReviewViewModel)

                    if let stageError = stageReviewViewModel.errorMessage {
                        InlineErrorCard(message: stageError, accessibilityIdentifier: "review.stage.error")
                    }

                    if let summary = stageReviewViewModel.summary {
                        metricsSection(summary)
                        if !summary.featuredEntries.isEmpty {
                            featuredSection(summary)
                        }
                    }

                    aiNarrativeCard(stageReviewViewModel)

                    if !viewModel.canRequestAuthorization {
                        authorizationCard
                    }
                }

                if let errorMessage = viewModel.errorMessage {
                    InlineErrorCard(message: errorMessage, accessibilityIdentifier: "review.error")
                }

                dailyPhotoCardsSection
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("回顾")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            _ = stageReviewViewModel?.reload()
        }
        .task {
            _ = stageReviewViewModel?.reload()
            _ = await viewModel.loadReview()
        }
        .onChange(of: scenePhase) { _, newPhase in
            guard newPhase == .active else { return }
            _ = stageReviewViewModel?.reload()
            // Full reload only while the review page is on screen; app-level foreground checks stay lightweight.
            Task { _ = await viewModel.loadReview() }
        }
        .sheet(item: $selectedMetricForSources) { metricKind in
            if let stageReviewViewModel {
                StageMetricSourcesSheet(
                    stageReviewViewModel: stageReviewViewModel,
                    metricKind: metricKind,
                    timelineViewModel: timelineViewModel,
                    noteParseViewModel: noteParseViewModel,
                    matterViewModel: matterViewModel
                )
            }
        }
        .sheet(isPresented: $isCustomRangeSheetPresented) {
            if let stageReviewViewModel {
                CustomStageRangeSheet(
                    initialStartDay: stageReviewViewModel.activeRange.startDay,
                    initialEndDay: stageReviewViewModel.activeRange.endDay,
                    timeZone: timelineViewModel?.timeZone ?? TimeZone.current
                ) { startDay, endDay in
                    if stageReviewViewModel.applyCustomRange(startDay: startDay, endDay: endDay) {
                        UIAccessibility.post(notification: .announcement, argument: "已应用自定义阶段区间")
                        return nil
                    }
                    return stageReviewViewModel.errorMessage ?? "结束日期必须晚于开始日期（左闭右开区间）"
                }
            }
        }
        .navigationDestination(item: $selectedFeaturedEntryId) { entryId in
            if let timelineViewModel {
                EntryDetailScreen(
                    viewModel: timelineViewModel,
                    entryId: entryId,
                    noteParseViewModel: noteParseViewModel,
                    matterViewModel: matterViewModel,
                    stageReviewViewModel: stageReviewViewModel
                )
            }
        }
        .onChange(of: selectedFeaturedEntryId) { _, newValue in
            if newValue == nil {
                _ = timelineViewModel?.loadEntries()
                _ = stageReviewViewModel?.reload()
            }
        }
    }

    // MARK: - PA-31 Stage Controls, Deterministic Metrics, Highlights & Optional AI Notice

    private func stageControlsCard(_ stageVM: StageReviewViewModel) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("阶段回顾")
                .font(.headline)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("review.stage.header")

            WrappingRowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                ForEach(StageReviewPreset.allCases) { presetOption in
                    let isSelected = stageVM.preset == presetOption
                    Button {
                        if presetOption == .custom {
                            isCustomRangeSheetPresented = true
                        } else {
                            stageVM.selectPreset(presetOption)
                        }
                    } label: {
                        Text(presetOption.displayTitle)
                            .font(.subheadline.weight(isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? Color.white : Color.primary)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 44)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(isSelected ? Color.indigo : Color(.tertiarySystemGroupedBackground))
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("review.stage.preset.\(presetOption.rawValue)")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(stageVM.activeRange.displayTitle(for: stageVM.preset))
                    .font(.title3.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("review.stage.rangeTitle")

                Text("区间 \(stageVM.activeRange.halfOpenNotation) · 按发生地当地日归属")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("review.stage.halfOpenRange")
            }

            if stageVM.preset == .custom {
                Button {
                    isCustomRangeSheetPresented = true
                } label: {
                    Label("调整自定义起止日期", systemImage: "calendar.badge.clock")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .tint(.indigo)
                .accessibilityIdentifier("review.stage.editCustomRangeButton")
            } else {
                AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 8) {
                    Button {
                        stageVM.shiftPeriod(by: -1)
                    } label: {
                        Label(stageVM.preset == .weekly ? "上一周" : "上个月", systemImage: "chevron.left")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .tint(.indigo)
                    .accessibilityIdentifier("review.stage.prevPeriod")
                } trailing: {
                    Button {
                        stageVM.shiftPeriod(by: 1)
                    } label: {
                        Label(stageVM.preset == .weekly ? "下一周" : "下个月", systemImage: "chevron.right")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .tint(.indigo)
                    .accessibilityIdentifier("review.stage.nextPeriod")
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text("回顾版本")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)

                WrappingRowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                    ForEach(StageReviewMode.allCases) { modeOption in
                        let isSelected = stageVM.mode == modeOption
                        Button {
                            stageVM.selectMode(modeOption)
                        } label: {
                            Label(modeOption.displayTitle, systemImage: modeOption.systemImage)
                                .font(.subheadline.weight(isSelected ? .semibold : .regular))
                                .foregroundStyle(isSelected ? Color.white : Color.primary)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 44)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(isSelected ? Color.indigo : Color(.tertiarySystemGroupedBackground))
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("review.stage.mode.\(modeOption.rawValue)")
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }

                Text(stageVM.mode.detailText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("review.stage.modeDetail")

                if let summary = stageVM.summary,
                   summary.excludedHiddenCount > 0 || summary.excludedPrivateCount > 0 {
                    Text(exclusionNote(for: summary))
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.indigo)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("review.stage.exclusionNotice")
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
        .accessibilityIdentifier("review.stage.controlsCard")
    }

    private func exclusionNote(for summary: StageReviewSummary) -> String {
        var parts: [String] = []
        if summary.excludedHiddenCount > 0 {
            parts.append("已排除 \(summary.excludedHiddenCount) 条隐藏记录")
        }
        if summary.excludedPrivateCount > 0 {
            parts.append("可分享版本已排除 \(summary.excludedPrivateCount) 条仅自己看记录")
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func metricsSection(_ summary: StageReviewSummary) -> some View {
        let columns: [GridItem] = dynamicTypeSize.isAccessibilitySize
            ? [GridItem(.flexible())]
            : [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

        VStack(alignment: .leading, spacing: 10) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                Text("确定性统计")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("review.stage.metricsTitle")
            } trailing: {
                Text("点任一项回查来源")
                    .font(.footnote)
                    .foregroundStyle(.indigo)
            }

            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(summary.metrics) { metric in
                    metricCard(metric)
                }
            }
        }
    }

    private func metricCard(_ metric: StageReviewMetric) -> some View {
        Button {
            selectedMetricForSources = metric.kind
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: metric.kind.systemImage)
                        .foregroundStyle(.indigo)
                        .accessibilityHidden(true)
                    Text(metric.kind.displayTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }

                Text(metric.formattedValue)
                    .font(.title3.weight(.bold).monospacedDigit())
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("review.metric.\(metric.kind.rawValue).value")

                if let secondary = metric.secondaryValueText {
                    Text(secondary)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("review.metric.\(metric.kind.rawValue).secondary")
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 88, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("review.metric.\(metric.kind.rawValue)")
        .accessibilityLabel("\(metric.kind.displayTitle)，\(metric.formattedValue)")
        .accessibilityValue(metric.secondaryValueText ?? "")
        .accessibilityHint("点按查看计算口径与来源记录")
    }

    private func featuredSection(_ summary: StageReviewSummary) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("精选记录（\(summary.featuredEntries.count) 条）", systemImage: "star.fill")
                .font(.headline)
                .foregroundStyle(.indigo)
                .accessibilityIdentifier("review.stage.featuredTitle")

            ForEach(summary.featuredEntries) { item in
                Button {
                    _ = timelineViewModel?.loadEntries()
                    selectedFeaturedEntryId = item.entryId
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                            Text("\(item.occurredDay.isoString) · \(item.timeText)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        } trailing: {
                            Label(item.visibility.displayTitle, systemImage: item.visibility.systemImage)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.indigo)
                        }
                        Text(item.rawText)
                            .font(.body)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(Color(.secondarySystemGroupedBackground))
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("review.featured.\(item.entryId.uuidString)")
            }
        }
    }

    private func aiNarrativeCard(_ stageVM: StageReviewViewModel) -> some View {
        let status = stageVM.narrativeStatus
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "sparkles")
                    .foregroundStyle(.indigo)
                    .accessibilityHidden(true)
                Text("AI 叙述（可选）")
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier("review.ai.title")
            }

            Text(status.displayTitle)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.indigo)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("review.ai.status")

            Text(status.detailText)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("review.ai.detail")

            Text(status.policyNotice)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("review.ai.policy")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("review.ai.card")
    }

    // MARK: - Daily Representative Photos Filtered to Stage & Visibility

    private var filteredDayCards: [PhotoReviewDayCard] {
        guard let stageReviewViewModel else {
            return viewModel.dayCards
        }
        let range = stageReviewViewModel.activeRange
        let summary = stageReviewViewModel.summary
        let mode = stageReviewViewModel.mode

        return viewModel.dayCards.compactMap { card in
            guard range.contains(card.day) else { return nil }
            let allowedEntryIds = summary?.includedEntryIdsByDay[card.day] ?? []
            let visibleEntries = card.entries.filter { allowedEntryIds.contains($0.id) }
            if mode == .shareable {
                // Shareable mode strictly excludes days with no shareable entries so private/hidden
                // days or private text never leak into the shareable view.
                guard !visibleEntries.isEmpty else { return nil }
                return PhotoReviewDayCard(day: card.day, entries: visibleEntries, photoState: card.photoState)
            }
            // Personal mode keeps photo days even without text (PA-29) and filters out hidden text entries.
            let hasPhoto: Bool
            if case .textOnly(.noPhotos) = card.photoState {
                hasPhoto = false
            } else {
                hasPhoto = true
            }
            if visibleEntries.isEmpty && !hasPhoto && !card.entries.isEmpty {
                return nil
            }
            return PhotoReviewDayCard(day: card.day, entries: visibleEntries, photoState: card.photoState)
        }
    }

    @ViewBuilder
    private var dailyPhotoCardsSection: some View {
        let cards = filteredDayCards
        if viewModel.dayCards.isEmpty {
            loadingCard
        } else if cards.isEmpty, stageReviewViewModel != nil {
            VStack(alignment: .leading, spacing: 6) {
                Text("该阶段暂无可展示的每日照片或文字卡")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text("切换阶段或回顾版本即可查看其他日期的每日代表照片与记录。")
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
            .accessibilityIdentifier("review.dayCards.emptyInStage")
        } else if cards.count <= 14 {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(cards) { card in
                    ReviewDayCardView(viewModel: viewModel, card: card)
                }
            }
        } else {
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(cards) { card in
                    ReviewDayCardView(viewModel: viewModel, card: card)
                }
            }
        }
    }

    private var authorizationCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: viewModel.authorizationState.iconName)
                    .foregroundStyle(.indigo)
                    .accessibilityHidden(true)
                Text(viewModel.authorizationState.displayTitle)
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("review.authorization.title")
            }

            Text(viewModel.authorizationState.detailText)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("review.authorization.detail")

            Text(viewModel.localOnlyNoticeText)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("review.authorization.localNotice")

            if viewModel.canRequestAuthorization {
                Button {
                    Task { await viewModel.requestPhotoAuthorization() }
                } label: {
                    Text("授权读取相册")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .tint(.indigo)
                .accessibilityIdentifier("review.authorizeButton")
                .accessibilityLabel("授权读取相册")
            } else if viewModel.canRecheckAuthorization {
                Button {
                    Task { _ = await viewModel.loadReview() }
                } label: {
                    Text("重新检查授权")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .tint(.indigo)
                .accessibilityIdentifier("review.recheckButton")
                .accessibilityLabel("重新检查授权")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private var loadingCard: some View {
        HStack(spacing: 10) {
            ProgressView()
            Text(viewModel.authorizationState.isAuthorized ? "正在读取本机相册…" : "正在准备回顾…")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .accessibilityIdentifier("review.loading")
    }

}

private struct ReviewDayCardView: View {
    @Bindable var viewModel: PhotoReviewViewModel
    let card: PhotoReviewDayCard
    @State private var isReplaceSheetPresented = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(card.day.dayTitle)
                .font(.headline)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("review.dayTitle")

            switch card.photoState {
            case .recommended(let recommendation, let thumbnailData):
                photoSection(recommendation, thumbnailData: thumbnailData)
                dayEntriesSection
            case .loading:
                loadingSection
                dayEntriesSection
            case .textOnly(let reason):
                textCardSection(reason)
                dayEntriesSection
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("review.dayCard.\(card.day.isoString)")
        .task(id: card.photoState.stateKey) {
            guard card.photoState.needsGenerationTask else { return }
            await viewModel.generateRecommendationIfNeeded(for: card.day)
        }
        .sheet(isPresented: $isReplaceSheetPresented) {
            if case .recommended(let recommendation, _) = card.photoState {
                ReviewReplaceSheet(
                    viewModel: viewModel,
                    day: card.day,
                    currentLocalIdentifier: recommendation.photoLocalIdentifier
                )
            }
        }
    }

    private func photoSection(_ recommendation: PhotoRecommendation, thumbnailData: Data?) -> some View {
        RepresentativePhotoCardContent(
            recommendation: recommendation,
            thumbnailData: thumbnailData,
            photoCount: nil,
            style: RepresentativePhotoCardStyle(
                imageIdentifier: "review.photo.image",
                imageAccessibilityLabel: "每日代表照片",
                placeholderIdentifier: "review.photo.placeholder",
                sourceIdentifier: "review.photo.source",
                sourceSystemImage: nil,
                photoCountIdentifier: nil,
                reasonIdentifier: "review.photo.reason",
                localNoteText: "只在本机保存选中的照片记录和推荐原因，不上传照片。",
                localNoteIdentifier: "review.photo.localNote",
                replaceButtonTitle: "替换",
                replaceButtonIdentifier: "review.replaceButton.\(card.day.isoString)",
                replaceAccessibilityLabel: "替换这天的代表照片",
                hideButtonTitle: "隐藏",
                hideButtonIdentifier: "review.hideButton.\(card.day.isoString)",
                hideAccessibilityLabel: "隐藏这天的照片推荐",
                hideAccessibilityHint: "隐藏只影响推荐显示，不删除或修改原相册照片"
            ),
            onReplace: {
                isReplaceSheetPresented = true
            },
            onHide: {
                if viewModel.hideDay(card.day) {
                    UIAccessibility.post(notification: .announcement, argument: "已隐藏这天的照片推荐")
                }
            }
        )
    }

    private var loadingSection: some View {
        HStack(spacing: 10) {
            ProgressView()
            Text("正在从本机相册挑选代表照片…")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("review.photo.loading")
    }

    private func textCardSection(_ reason: ReviewPhotoTextCardReason) -> some View {
        let presentation = reason.presentation
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: presentation.iconName)
                    .foregroundStyle(.indigo)
                    .accessibilityHidden(true)
                Text(presentation.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("review.textCard.title")
            }
            Text(presentation.detail)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("review.textCard.detail")
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(.tertiarySystemGroupedBackground))
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("review.textCard")
    }

    @ViewBuilder
    private var dayEntriesSection: some View {
        if card.entries.isEmpty {
            Text("这一天没有文字记录。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("review.day.noEntries")
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("当天文字")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(card.entries) { entry in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.timeText)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Text(entry.rawText)
                            .font(.body)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("review.day.entryText")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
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
}

struct ReviewReplaceSheet: View {
    @Bindable var viewModel: PhotoReviewViewModel
    let day: EventCalendarDay
    let currentLocalIdentifier: String
    @Environment(\.dismiss) private var dismiss
    @State private var candidates: [ReviewReplacementCandidate]?
    @State private var isReplacing = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("替换 \(day.dayTitle) 的代表照片")
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("review.replace.title")

                    Text("只列出当天在本机相册里的照片；替换只记录你的选择，不改动原照片。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if let errorMessage {
                        InlineErrorCard(message: errorMessage, accessibilityIdentifier: "review.replace.error")
                    }

                    if let candidates {
                        if candidates.isEmpty {
                            Text("这一天没有其他可替换的照片")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .accessibilityIdentifier("review.replace.empty")
                        } else {
                            LazyVStack(alignment: .leading, spacing: 12) {
                                ForEach(Array(candidates.enumerated()), id: \.element.id) { index, candidate in
                                    candidateRow(index: index, candidate: candidate)
                                }
                            }
                        }
                    } else {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("正在读取当天照片…")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityIdentifier("review.replace.loading")
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("替换代表照片")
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
                    .accessibilityIdentifier("review.replace.cancel")
                }
            }
        }
        .task {
            candidates = await viewModel.replacementCandidates(for: day)
        }
    }

    private func candidateRow(index: Int, candidate: ReviewReplacementCandidate) -> some View {
        let isCurrent = candidate.localIdentifier == currentLocalIdentifier
        return Button {
            isReplacing = true
            Task {
                let replaced = await viewModel.replacePhoto(for: day, withLocalIdentifier: candidate.localIdentifier)
                isReplacing = false
                if replaced {
                    dismiss()
                } else {
                    errorMessage = viewModel.errorMessage ?? "未能保存照片替换，请重试"
                }
            }
        } label: {
            HStack(spacing: 12) {
                if let data = candidate.thumbnailData, let image = UIImage(data: data) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 72, height: 54)
                        .clipped()
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .accessibilityHidden(true)
                } else {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color(.tertiarySystemGroupedBackground))
                        .frame(width: 72, height: 54)
                        .overlay(
                            Image(systemName: "photo")
                                .foregroundStyle(.secondary)
                        )
                        .accessibilityHidden(true)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(candidate.timeText ?? "时间未知")
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.primary)
                    if let dimensionText = candidate.dimensionText {
                        Text(dimensionText)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Text(isCurrent ? "当前推荐" : "替换为这张")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.indigo)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isReplacing)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("review.replaceCandidate.\(index)")
        .accessibilityLabel("\(candidate.timeText ?? "时间未知")，\(isCurrent ? "当前推荐" : "替换为这张")")
        .accessibilityValue(candidate.dimensionText ?? "")
    }
}
