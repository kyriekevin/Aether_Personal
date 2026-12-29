import SwiftUI
import UIKit
import PersonalCore

struct TimelineScreen: View {
    /// At accessibility text sizes a day list up to this many rows renders eagerly so a freshly
    /// saved receipt below the tall header exists without lazy-scroll quirks; longer days stay lazy.
    private static let eagerRowLimit = 12
    private static let eagerAccessibilityRowLimit = 60

    @Bindable var viewModel: TimelineViewModel
    // Optional only so PA-01-only harnesses/tests can mount the timeline without the 空间 entry;
    // the app always passes a SpacesViewModel.
    let spacesViewModel: SpacesViewModel?
    // Optional only so pre-PA-12 harnesses/tests can mount the timeline without the 收藏 entry.
    let savedLinksViewModel: SavedLinksViewModel?
    // Optional only so pre-PA-22 harnesses/tests can mount the timeline without 专题简报.
    let researchBriefsViewModel: ResearchBriefsViewModel?
    // Optional only so pre-PA-29 harnesses/tests can mount the timeline without the 回顾 entry.
    let photoReviewViewModel: PhotoReviewViewModel?
    // Optional only so pre-PA-31 harnesses/tests can mount the timeline without stage review summaries.
    let stageReviewViewModel: StageReviewViewModel?
    // Optional only so pre-PA-06 harnesses/tests can mount the timeline without the coffee quick action.
    let quickCoffeeViewModel: QuickCoffeeViewModel?
    // Optional only so pre-PA-25 harnesses/tests can mount the timeline without Watch intake status.
    let watchIntakeViewModel: WatchCoffeeIntakeViewModel?
    // Optional only so pre-PA-07 harnesses/tests can mount the timeline without single-note parsing.
    let noteParseViewModel: NoteParseViewModel?
    // Optional only so pre-PA-08 harnesses/tests can mount the timeline without local follow-up matters.
    let matterViewModel: MatterViewModel?
    // Optional only so pre-PA-10 harnesses/tests can mount the timeline without spend reconciliation.
    let spendViewModel: SpendViewModel?
    // Optional only so pre-PA-15 harnesses/tests can mount the timeline without spend ask.
    let spendAskViewModel: SpendAskViewModel?
    // Optional only so pre-PA-17 harnesses/tests can mount the timeline without late-coffee vs sleep comparison.
    let experimentViewModel: ExperimentViewModel?
    // Optional only so pre-PA-18 harnesses/tests can mount the timeline without digital device repairs.
    let devicesViewModel: DevicesViewModel?
    // Optional only so pre-PA-13 harnesses/tests can mount the timeline without screenshot extraction.
    let screenshotViewModel: ScreenshotViewModel?
    // Optional only so pre-PA-14 harnesses/tests can mount the timeline without places list.
    let placesViewModel: PlacesViewModel?
    // Optional only so pre-PA-21 harnesses/tests can mount the timeline without the 我的 privacy screen.
    let privacyViewModel: PrivacyViewModel?
    // Optional only so pre-PA-20 harnesses/tests can mount the timeline without personal preferences.
    let preferenceMemoryViewModel: PreferenceMemoryViewModel?
    // Optional only so pre-PA-09 harnesses/tests can mount the timeline without the 今日 screen.
    let todayViewModel: TodayViewModel?
    // Optional only so pre-PA-24 harnesses/tests can mount the timeline without paired exchange.
    let pairedExchangeViewModel: PairedExchangeViewModel?
    #if DEBUG
    let screenshotFixtureProvider: DebugScreenshotFixtureProvider?
    let privacyDebugExportDirectory: URL?
    #endif
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @FocusState private var isComposerFocused: Bool
    @State private var isAskModeActive = false
    @State private var isOccurrenceSheetPresented = false
    @State private var isMonthYearJumpPresented = false
    @State private var isCalendarPhotoReplacePresented = false

    #if DEBUG
    init(
        viewModel: TimelineViewModel,
        spacesViewModel: SpacesViewModel? = nil,
        savedLinksViewModel: SavedLinksViewModel? = nil,
        researchBriefsViewModel: ResearchBriefsViewModel? = nil,
        photoReviewViewModel: PhotoReviewViewModel? = nil,
        stageReviewViewModel: StageReviewViewModel? = nil,
        quickCoffeeViewModel: QuickCoffeeViewModel? = nil,
        watchIntakeViewModel: WatchCoffeeIntakeViewModel? = nil,
        noteParseViewModel: NoteParseViewModel? = nil,
        matterViewModel: MatterViewModel? = nil,
        spendViewModel: SpendViewModel? = nil,
        spendAskViewModel: SpendAskViewModel? = nil,
        experimentViewModel: ExperimentViewModel? = nil,
        devicesViewModel: DevicesViewModel? = nil,
        screenshotViewModel: ScreenshotViewModel? = nil,
        placesViewModel: PlacesViewModel? = nil,
        privacyViewModel: PrivacyViewModel? = nil,
        preferenceMemoryViewModel: PreferenceMemoryViewModel? = nil,
        todayViewModel: TodayViewModel? = nil,
        pairedExchangeViewModel: PairedExchangeViewModel? = nil,
        screenshotFixtureProvider: DebugScreenshotFixtureProvider? = nil,
        privacyDebugExportDirectory: URL? = nil
    ) {
        self.viewModel = viewModel
        self.spacesViewModel = spacesViewModel
        self.savedLinksViewModel = savedLinksViewModel
        self.researchBriefsViewModel = researchBriefsViewModel
        self.photoReviewViewModel = photoReviewViewModel
        self.stageReviewViewModel = stageReviewViewModel
        self.quickCoffeeViewModel = quickCoffeeViewModel
        self.watchIntakeViewModel = watchIntakeViewModel
        self.noteParseViewModel = noteParseViewModel
        self.matterViewModel = matterViewModel
        self.spendViewModel = spendViewModel
        self.spendAskViewModel = spendAskViewModel
        self.experimentViewModel = experimentViewModel
        self.devicesViewModel = devicesViewModel
        self.screenshotViewModel = screenshotViewModel
        self.placesViewModel = placesViewModel
        self.privacyViewModel = privacyViewModel
        self.preferenceMemoryViewModel = preferenceMemoryViewModel
        self.todayViewModel = todayViewModel
        self.pairedExchangeViewModel = pairedExchangeViewModel
        self.screenshotFixtureProvider = screenshotFixtureProvider
        self.privacyDebugExportDirectory = privacyDebugExportDirectory
    }
    #else
    init(
        viewModel: TimelineViewModel,
        spacesViewModel: SpacesViewModel? = nil,
        savedLinksViewModel: SavedLinksViewModel? = nil,
        researchBriefsViewModel: ResearchBriefsViewModel? = nil,
        photoReviewViewModel: PhotoReviewViewModel? = nil,
        stageReviewViewModel: StageReviewViewModel? = nil,
        quickCoffeeViewModel: QuickCoffeeViewModel? = nil,
        watchIntakeViewModel: WatchCoffeeIntakeViewModel? = nil,
        noteParseViewModel: NoteParseViewModel? = nil,
        matterViewModel: MatterViewModel? = nil,
        spendViewModel: SpendViewModel? = nil,
        spendAskViewModel: SpendAskViewModel? = nil,
        experimentViewModel: ExperimentViewModel? = nil,
        devicesViewModel: DevicesViewModel? = nil,
        screenshotViewModel: ScreenshotViewModel? = nil,
        placesViewModel: PlacesViewModel? = nil,
        privacyViewModel: PrivacyViewModel? = nil,
        preferenceMemoryViewModel: PreferenceMemoryViewModel? = nil,
        todayViewModel: TodayViewModel? = nil,
        pairedExchangeViewModel: PairedExchangeViewModel? = nil
    ) {
        self.viewModel = viewModel
        self.spacesViewModel = spacesViewModel
        self.savedLinksViewModel = savedLinksViewModel
        self.researchBriefsViewModel = researchBriefsViewModel
        self.photoReviewViewModel = photoReviewViewModel
        self.stageReviewViewModel = stageReviewViewModel
        self.quickCoffeeViewModel = quickCoffeeViewModel
        self.watchIntakeViewModel = watchIntakeViewModel
        self.noteParseViewModel = noteParseViewModel
        self.matterViewModel = matterViewModel
        self.spendViewModel = spendViewModel
        self.spendAskViewModel = spendAskViewModel
        self.experimentViewModel = experimentViewModel
        self.devicesViewModel = devicesViewModel
        self.screenshotViewModel = screenshotViewModel
        self.placesViewModel = placesViewModel
        self.privacyViewModel = privacyViewModel
        self.preferenceMemoryViewModel = preferenceMemoryViewModel
        self.todayViewModel = todayViewModel
        self.pairedExchangeViewModel = pairedExchangeViewModel
    }
    #endif

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        composerCard

                        if isAskModeActive, let spendAskViewModel {
                            SpendAskWorkspaceSection(viewModel: spendAskViewModel)
                        }

                        if photoReviewViewModel != nil || screenshotViewModel != nil {
                            secondaryEntryRow
                        }

                        if let storageError = viewModel.storageErrorMessage {
                            storageErrorCard(message: storageError)
                        }

                        calendarCard

                        if let quickCoffeeViewModel {
                            QuickCoffeeCardView(
                                viewModel: quickCoffeeViewModel,
                                snapshot: viewModel.quickCoffeeSnapshot(
                                    on: viewModel.selectedDay,
                                    logs: quickCoffeeViewModel.logs
                                ),
                                todayTotalCups: viewModel.quickCoffeeSnapshot(
                                    on: quickCoffeeViewModel.today,
                                    logs: quickCoffeeViewModel.logs
                                ).totalCups,
                                onTap: { _ = performQuickCoffeeTapAction() },
                                onUndo: { _ = performQuickCoffeeUndoAction() }
                            )
                        }

                        if viewModel.hasAnyEntries || hasVisibleCalendarPhotoLayer {
                            if viewModel.hasAnyEntries {
                                filterRow
                            }
                            daySectionHeader
                            if viewModel.isCalendarExpanded {
                                calendarDayPhotoSection
                            }
                            dayEntriesSection
                            if viewModel.hasAnyEntries {
                                undatedSection
                            }
                        } else if viewModel.storageErrorMessage == nil {
                            emptyStateCard
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
                .onChange(of: viewModel.lastSavedEntry?.id) { _, newValue in
                    guard dynamicTypeSize.isAccessibilitySize, let newValue else { return }
                    proxy.scrollTo(newValue, anchor: .top)
                }
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("时光")
            .toolbar {
                if let todayViewModel {
                    ToolbarItem(placement: .topBarLeading) {
                        NavigationLink {
                            TodayScreen(
                                viewModel: todayViewModel,
                                timelineViewModel: viewModel,
                                matterViewModel: matterViewModel,
                                quickCoffeeViewModel: quickCoffeeViewModel,
                                spendViewModel: spendViewModel,
                                placesViewModel: placesViewModel,
                                savedLinksViewModel: savedLinksViewModel,
                                researchBriefsViewModel: researchBriefsViewModel,
                                stageReviewViewModel: stageReviewViewModel,
                                photoReviewViewModel: photoReviewViewModel,
                                noteParseViewModel: noteParseViewModel
                            )
                        } label: {
                            Label("今日", systemImage: "sun.max")
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityIdentifier("timeline.openToday")
                        .accessibilityLabel("今日")
                    }
                }
                if let privacyViewModel {
                    ToolbarItem(placement: .topBarLeading) {
                        NavigationLink {
                            #if DEBUG
                            PrivacyScreen(
                                viewModel: privacyViewModel,
                                preferenceMemoryViewModel: preferenceMemoryViewModel,
                                watchIntakeViewModel: watchIntakeViewModel,
                                timelineViewModel: viewModel,
                                noteParseViewModel: noteParseViewModel,
                                matterViewModel: matterViewModel,
                                stageReviewViewModel: stageReviewViewModel,
                                debugExportDirectory: privacyDebugExportDirectory
                            )
                            #else
                            PrivacyScreen(
                                viewModel: privacyViewModel,
                                preferenceMemoryViewModel: preferenceMemoryViewModel,
                                watchIntakeViewModel: watchIntakeViewModel,
                                timelineViewModel: viewModel,
                                noteParseViewModel: noteParseViewModel,
                                matterViewModel: matterViewModel,
                                stageReviewViewModel: stageReviewViewModel
                            )
                            #endif
                        } label: {
                            Label("我的", systemImage: "person.crop.circle")
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityIdentifier("timeline.openPrivacy")
                        .accessibilityLabel("我的")
                    }
                }
                if let spacesViewModel {
                    ToolbarItem(placement: .topBarTrailing) {
                        NavigationLink {
                            SpacesScreen(
                                viewModel: spacesViewModel,
                                matterViewModel: matterViewModel,
                                spendViewModel: spendViewModel,
                                experimentViewModel: experimentViewModel,
                                devicesViewModel: devicesViewModel,
                                timelineViewModel: viewModel,
                                noteParseViewModel: noteParseViewModel,
                                stageReviewViewModel: stageReviewViewModel,
                                pairedExchangeViewModel: pairedExchangeViewModel
                            )
                        } label: {
                            Label("空间", systemImage: "square.stack.3d.up")
                        }
                        .accessibilityIdentifier("timeline.openSpaces")
                    }
                }
                if let savedLinksViewModel {
                    ToolbarItem(placement: .topBarTrailing) {
                        NavigationLink {
                            SavedLinksScreen(
                                viewModel: savedLinksViewModel,
                                placesViewModel: placesViewModel,
                                briefsViewModel: researchBriefsViewModel
                            )
                        } label: {
                            Label("收藏", systemImage: "bookmark")
                        }
                        .accessibilityIdentifier("timeline.openSavedLinks")
                    }
                }
            }
            .navigationDestination(for: UUID.self) { entryId in
                EntryDetailScreen(
                    viewModel: viewModel,
                    entryId: entryId,
                    noteParseViewModel: noteParseViewModel,
                    matterViewModel: matterViewModel,
                    stageReviewViewModel: stageReviewViewModel
                )
            }
            .sheet(isPresented: $isOccurrenceSheetPresented) {
                OccurrenceEditorSheet(
                    title: "补记发生时间",
                    initial: viewModel.draftOccurrence ?? .instant(viewModel.now),
                    today: viewModel.today,
                    referenceDate: viewModel.now,
                    timeZone: viewModel.timeZone,
                    confirmTitle: "确定",
                    onConfirm: { occurrence in
                        viewModel.draftOccurrence = occurrence
                        return nil
                    }
                )
            }
            .sheet(isPresented: $isMonthYearJumpPresented) {
                CalendarMonthYearSheet(
                    initialMonth: viewModel.visibleMonth,
                    onConfirm: { month in
                        viewModel.jumpToMonth(month)
                    }
                )
            }
            .sheet(isPresented: $isCalendarPhotoReplacePresented) {
                if let photoReviewViewModel,
                   case .recommended(let recommendation, _, _) = photoReviewViewModel.calendarDayPhotoState(for: viewModel.selectedDay) {
                    ReviewReplaceSheet(
                        viewModel: photoReviewViewModel,
                        day: viewModel.selectedDay,
                        currentLocalIdentifier: recommendation.photoLocalIdentifier
                    )
                }
            }
            .task(id: calendarPhotoIndexTaskKey) {
                guard viewModel.isCalendarExpanded, let photoReviewViewModel else { return }
                _ = await photoReviewViewModel.loadCalendarPhotosIfNeeded()
            }
            .task(id: selectedDayPhotoTaskKey) {
                guard viewModel.isCalendarExpanded,
                      let photoReviewViewModel,
                      photoReviewViewModel.hasVisiblePhoto(for: viewModel.selectedDay),
                      selectedDayCalendarPhotoState.needsLoad else {
                    return
                }
                await photoReviewViewModel.loadCalendarDayPhotoIfNeeded(
                    for: viewModel.selectedDay,
                    dayEntries: viewModel.entries(for: viewModel.selectedDay)
                )
            }
            .onAppear {
                spendAskViewModel?.reload()
            }
        }
    }

    private struct CalendarPhotoIndexTaskKey: Equatable {
        let isCalendarExpanded: Bool
        let authorizationState: PhotoAuthorizationState?
    }

    private struct SelectedDayPhotoTaskKey: Equatable {
        let isCalendarExpanded: Bool
        let selectedDay: EventCalendarDay
        let authorizationState: PhotoAuthorizationState?
        let photoCount: Int
        let stateKey: String
    }

    private var hasVisibleCalendarPhotoLayer: Bool {
        guard viewModel.isCalendarExpanded, let photoReviewViewModel else { return false }
        return photoReviewViewModel.hasAnyVisiblePhotos
    }

    private var calendarPhotoIndexTaskKey: CalendarPhotoIndexTaskKey {
        CalendarPhotoIndexTaskKey(
            isCalendarExpanded: viewModel.isCalendarExpanded,
            authorizationState: photoReviewViewModel?.authorizationState
        )
    }

    private var selectedDayPhotoTaskKey: SelectedDayPhotoTaskKey {
        SelectedDayPhotoTaskKey(
            isCalendarExpanded: viewModel.isCalendarExpanded,
            selectedDay: viewModel.selectedDay,
            authorizationState: photoReviewViewModel?.authorizationState,
            photoCount: photoReviewViewModel?.visiblePhotoCount(for: viewModel.selectedDay) ?? 0,
            stateKey: selectedDayCalendarPhotoState.stateKey
        )
    }

    private func calendarPhotoCount(for day: EventCalendarDay) -> Int {
        guard let photoReviewViewModel else { return 0 }
        return photoReviewViewModel.visiblePhotoCount(for: day)
    }

    private var selectedDayCalendarPhotoState: PhotoCalendarDayState {
        guard viewModel.isCalendarExpanded, let photoReviewViewModel else { return .none }
        return photoReviewViewModel.calendarDayPhotoState(for: viewModel.selectedDay)
    }

    @ViewBuilder
    private var secondaryEntryRow: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 12) {
                if let photoReviewViewModel {
                    reviewEntryLink(viewModel: photoReviewViewModel)
                }
                if let screenshotViewModel {
                    screenshotEntryLink(viewModel: screenshotViewModel)
                }
            }
        } else {
            HStack(spacing: 12) {
                if let photoReviewViewModel {
                    reviewEntryLink(viewModel: photoReviewViewModel)
                }
                if let screenshotViewModel {
                    screenshotEntryLink(viewModel: screenshotViewModel)
                }
            }
        }
    }

    private func reviewEntryLink(viewModel photoReviewViewModel: PhotoReviewViewModel) -> some View {
        secondaryEntryCard(
            title: "回顾",
            systemImage: "photo.on.rectangle",
            identifier: "timeline.openReview"
        ) {
            ReviewScreen(
                viewModel: photoReviewViewModel,
                stageReviewViewModel: stageReviewViewModel,
                timelineViewModel: viewModel,
                noteParseViewModel: noteParseViewModel,
                matterViewModel: matterViewModel
            )
        }
    }

    private func screenshotEntryLink(viewModel screenshotViewModel: ScreenshotViewModel) -> some View {
        secondaryEntryCard(
            title: "截图记金额",
            systemImage: "doc.text.viewfinder",
            identifier: "timeline.openScreenshot"
        ) {
            #if DEBUG
            ScreenshotExtractScreen(
                viewModel: screenshotViewModel,
                timelineViewModel: viewModel,
                noteParseViewModel: noteParseViewModel,
                matterViewModel: matterViewModel,
                debugFixtureProvider: screenshotFixtureProvider
            )
            #else
            ScreenshotExtractScreen(
                viewModel: screenshotViewModel,
                timelineViewModel: viewModel,
                noteParseViewModel: noteParseViewModel,
                matterViewModel: matterViewModel
            )
            #endif
        }
    }

    private func secondaryEntryCard<Destination: View>(
        title: String,
        systemImage: String,
        identifier: String,
        @ViewBuilder destination: () -> Destination
    ) -> some View {
        NavigationLink {
            destination()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.subheadline.weight(.semibold))
                    .accessibilityHidden(true)
            }
            .foregroundStyle(.indigo)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
        .accessibilityLabel(title)
    }

    private var composerCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            if isAskModeActive, let spendAskViewModel {
                composerModeSwitch
                askComposerContent(spendAskViewModel)
            } else {
                ZStack(alignment: .topLeading) {
                    if viewModel.draftText.isEmpty {
                        Text("记下此刻发生的事…")
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 12)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }

                    TextEditor(text: $viewModel.draftText)
                        .font(.body)
                        .frame(minHeight: dynamicTypeSize.isAccessibilitySize ? 110 : 88)
                        .scrollContentBackground(.hidden)
                        .padding(4)
                        .focused($isComposerFocused)
                        .accessibilityIdentifier("timeline.composer.input")
                        .accessibilityLabel("记录输入框")
                }
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(.tertiarySystemGroupedBackground))
                )

                occurrencePickerButton

                composerActionRow

                if let errorMessage = viewModel.saveErrorMessage {
                    errorBanner(message: errorMessage)
                }
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    @ViewBuilder
    private var composerModeSwitch: some View {
        let captureButton = modeSwitchButton(
            title: "随手记",
            systemImage: "square.and.pencil",
            isSelected: !isAskModeActive,
            identifier: "timeline.composer.mode.capture"
        ) {
            isComposerFocused = false
            isAskModeActive = false
        }
        let askButton = modeSwitchButton(
            title: "提问",
            systemImage: "questionmark.bubble",
            isSelected: isAskModeActive,
            identifier: "timeline.composer.mode.ask"
        ) {
            isComposerFocused = false
            isAskModeActive = true
            spendAskViewModel?.reload()
        }

        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) {
                captureButton
                askButton
            }
        } else {
            HStack(spacing: 8) {
                captureButton
                askButton
            }
        }
    }

    private func modeSwitchButton(
        title: String,
        systemImage: String,
        isSelected: Bool,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(isSelected ? Color.white : Color.indigo)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isSelected ? Color.indigo : Color.indigo.opacity(0.10))
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func askComposerContent(_ askViewModel: SpendAskViewModel) -> some View {
        @Bindable var bindableAsk = askViewModel
        return VStack(alignment: .leading, spacing: 12) {
            ZStack(alignment: .topLeading) {
                if bindableAsk.questionDraft.isEmpty {
                    Text("问消费，例如：本周花了多少")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 12)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }

                TextEditor(text: $bindableAsk.questionDraft)
                    .font(.body)
                    .frame(minHeight: dynamicTypeSize.isAccessibilitySize ? 96 : 68)
                    .scrollContentBackground(.hidden)
                    .padding(4)
                    .focused($isComposerFocused)
                    .accessibilityIdentifier("timeline.ask.input")
                    .accessibilityLabel("消费提问输入框")
            }
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(.tertiarySystemGroupedBackground))
            )

            AdaptiveRow(horizontalSpacing: 12, verticalSpacing: 10) {
                Label("只按本机口径统计，不新增消费记录", systemImage: "checkmark.shield")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } trailing: {
                Button {
                    isComposerFocused = false
                    Task {
                        _ = await askViewModel.submitQuestion()
                    }
                } label: {
                    Text(askViewModel.isProcessing ? "查询中…" : "提问")
                        .font(.headline)
                        .frame(minWidth: 84, minHeight: 44)
                        .padding(.horizontal, 12)
                }
                .buttonStyle(.borderedProminent)
                .tint(.indigo)
                .disabled(!askViewModel.canSubmitQuestion)
                .accessibilityIdentifier("timeline.ask.submitButton")
                .accessibilityLabel("提问")
            }
        }
    }

    private var occurrencePickerButton: some View {
        let summary = viewModel.draftOccurrenceSummary
        return Button {
            isComposerFocused = false
            isOccurrenceSheetPresented = true
        } label: {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 6) {
                Label("发生时间", systemImage: "calendar.badge.clock")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } trailing: {
                Text(summary)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.indigo)
                    .multilineTextAlignment(dynamicTypeSize.isAccessibilitySize ? .leading : .trailing)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(.tertiarySystemGroupedBackground))
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("timeline.composer.occurrenceButton")
        .accessibilityLabel("发生时间")
        .accessibilityValue(summary)
    }

    private var composerActionRow: some View {
        AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 10) {
            Label(spendAskViewModel == nil ? "离线也会立刻存到本机" : "离线存本机", systemImage: "internaldrive")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                .fixedSize(horizontal: !dynamicTypeSize.isAccessibilitySize, vertical: true)
        } trailing: {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    if spendAskViewModel != nil {
                        askEntryButton
                    }
                    captureSaveButton
                }
            } else {
                HStack(spacing: 8) {
                    if spendAskViewModel != nil {
                        askEntryButton
                    }
                    captureSaveButton
                }
            }
        }
    }

    private var askEntryButton: some View {
        Button {
            isComposerFocused = false
            isAskModeActive = true
            spendAskViewModel?.reload()
        } label: {
            Label("提问", systemImage: "questionmark.bubble")
                .font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: true, vertical: true)
                .frame(minHeight: 44)
                .padding(.horizontal, 10)
        }
        .buttonStyle(.bordered)
        .tint(.indigo)
        .accessibilityIdentifier("timeline.composer.mode.ask")
        .accessibilityLabel("提问")
        .accessibilityHint("切换到消费提问模式，不新增消费记录")
    }

    private var captureSaveButton: some View {
        Button {
            handleSubmit()
        } label: {
            Text("保存")
                .font(.headline)
                .frame(minWidth: 72, minHeight: 44)
                .padding(.horizontal, 10)
        }
        .buttonStyle(.borderedProminent)
        .tint(.indigo)
        .disabled(!viewModel.canSubmit)
        .accessibilityIdentifier("timeline.composer.saveButton")
        .accessibilityLabel("保存")
        .accessibilityHint(viewModel.canSubmit ? "立即保存到本机" : "输入内容后可保存")
    }

    private var calendarToggleTitle: String {
        "\(viewModel.isCalendarExpanded ? "收起日历" : "日历") · \(viewModel.visibleMonth.title)"
    }

    private var calendarCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 8) {
                Button {
                    viewModel.toggleCalendar()
                } label: {
                    Label(calendarToggleTitle, systemImage: "calendar")
                    .font(.headline)
                    .foregroundStyle(.indigo)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("timeline.calendar.toggle")
                .accessibilityLabel(calendarToggleTitle)
                .accessibilityValue(
                    "\(viewModel.visibleMonth.title)，\(viewModel.isCalendarExpanded ? "已展开" : "已收起")"
                )
            } trailing: {
                HStack(spacing: 6) {
                    Button {
                        viewModel.shiftVisibleMonth(by: -1)
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.headline)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.indigo)
                    .accessibilityIdentifier("timeline.calendar.prevMonth")
                    .accessibilityLabel("上个月")

                    Button {
                        viewModel.shiftVisibleMonth(by: 1)
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.headline)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.indigo)
                    .accessibilityIdentifier("timeline.calendar.nextMonth")
                    .accessibilityLabel("下个月")

                    Button {
                        viewModel.goToToday()
                    } label: {
                        Text("今天")
                            .font(.subheadline.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.bordered)
                    .tint(.indigo)
                    .accessibilityIdentifier("timeline.calendar.today")
                }
            }

            if viewModel.isCalendarExpanded {
                monthYearJumpBar
                if viewModel.visibleMonth != viewModel.selectedDay.calendarMonth {
                    selectedDayOutsideMonthBar
                }
                monthGrid
            }

            dateStrip
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private var monthGrid: some View {
        let days = viewModel.visibleMonth.days
        let leading = max(0, (days.first?.weekdayMondayFirst ?? 1) - 1)
        let totalCells = leading + days.count
        let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)
        return VStack(spacing: 6) {
            HStack(spacing: 4) {
                ForEach(EventCalendarDay.weekdayNamesMondayFirst, id: \.self) { label in
                    Text(label)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            .accessibilityHidden(true)

            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(0..<totalCells, id: \.self) { index in
                    if index >= leading, index - leading < days.count {
                        calendarDayCell(days[index - leading])
                    } else {
                        Color.clear.frame(height: 44)
                    }
                }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private var monthYearJumpBar: some View {
        HStack(spacing: 6) {
            Button {
                viewModel.shiftVisibleYear(by: -1)
            } label: {
                Image(systemName: "chevron.left.2")
                    .font(.subheadline.weight(.semibold))
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
            .foregroundStyle(.indigo)
            .accessibilityIdentifier("timeline.calendar.prevYear")
            .accessibilityLabel("上一年")

            Button {
                isMonthYearJumpPresented = true
            } label: {
                HStack(spacing: 4) {
                    Text(viewModel.visibleMonth.title)
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .fixedSize(horizontal: false, vertical: true)
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .accessibilityHidden(true)
                }
                .foregroundStyle(.indigo)
                .frame(maxWidth: .infinity, minHeight: 44)
                .padding(.horizontal, 8)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(.tertiarySystemGroupedBackground))
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity, minHeight: 44)
            .accessibilityIdentifier("timeline.calendar.monthYearPicker")
            .accessibilityLabel("切换年月")
            .accessibilityValue(viewModel.visibleMonth.title)

            Button {
                viewModel.shiftVisibleYear(by: 1)
            } label: {
                Image(systemName: "chevron.right.2")
                    .font(.subheadline.weight(.semibold))
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
            .foregroundStyle(.indigo)
            .accessibilityIdentifier("timeline.calendar.nextYear")
            .accessibilityLabel("下一年")
        }
    }

    private var selectedDayOutsideMonthBar: some View {
        let selectedDayText = viewModel.selectedDay.year != viewModel.visibleMonth.year
            ? "\(viewModel.selectedDay.year)年\(viewModel.selectedDay.month)月\(viewModel.selectedDay.day)日"
            : "\(viewModel.selectedDay.month)月\(viewModel.selectedDay.day)日"
        let selectedLabel = "已选 \(viewModel.selectedDay.isoString)，点此回到该月"
        return Button {
            viewModel.returnToSelectedDayMonth()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "scope")
                    .font(.footnote)
                    .accessibilityHidden(true)
                Text("已选 \(selectedDayText) · 回到该月")
                    .font(.footnote.weight(.medium).monospacedDigit())
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(.indigo)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.indigo.opacity(0.10))
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("timeline.calendar.selectedDayIndicator")
        .accessibilityLabel(selectedLabel)
    }

    private func calendarDayCell(_ day: EventCalendarDay) -> some View {
        let count = viewModel.count(for: day)
        let photoCount = calendarPhotoCount(for: day)
        let hasPhotos = photoCount > 0
        let hasAnyMark = count > 0 || hasPhotos
        let selected = day == viewModel.selectedDay
        let dayLabel: String = {
            if hasPhotos {
                return count > 0
                    ? "\(day.isoString)，\(count) 条记录，\(photoCount) 张照片"
                    : "\(day.isoString)，\(photoCount) 张照片"
            }
            return "\(day.isoString)，\(count) 条记录"
        }()
        let dayValue: String = hasPhotos ? "\(count) 条记录，\(photoCount) 张照片" : "\(count)"
        return Button {
            viewModel.selectDay(
                day,
                departingDayHasPhotos: calendarPhotoCount(for: viewModel.selectedDay) > 0
            )
        } label: {
            VStack(spacing: 2) {
                Text("\(day.day)")
                    .font(.subheadline.weight(selected ? .bold : .regular).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                HStack(spacing: 2) {
                    if count > 0 {
                        Text("\(count)")
                            .font(.caption2.monospacedDigit())
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    if hasPhotos {
                        Image(systemName: "photo.fill")
                            .font(.caption2)
                            .accessibilityHidden(true)
                    }
                    if !hasAnyMark {
                        Text(" ")
                            .font(.caption2.monospacedDigit())
                            .lineLimit(1)
                    }
                }
                .foregroundStyle(selected ? Color.white.opacity(0.9) : Color.indigo)
            }
            .foregroundStyle(selected ? Color.white : Color.primary)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(selected ? Color.indigo : (hasAnyMark ? Color.indigo.opacity(0.10) : Color.clear))
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("calendar.day.\(day.isoString)")
        .accessibilityLabel(dayLabel)
        .accessibilityValue(dayValue)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var dateStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(-3...3, id: \.self) { offset in
                    dateStripChip(viewModel.selectedDay.addingDays(offset))
                }
            }
            .padding(.vertical, 1)
        }
        .accessibilityIdentifier("timeline.dateStrip")
    }

    private func dateStripChip(_ day: EventCalendarDay) -> some View {
        let count = viewModel.count(for: day)
        let selected = day == viewModel.selectedDay
        return Button {
            viewModel.selectDay(
                day,
                departingDayHasPhotos: calendarPhotoCount(for: viewModel.selectedDay) > 0
            )
        } label: {
            VStack(spacing: 2) {
                Text(day.weekdayShort)
                    .font(.caption2)
                    .lineLimit(1)
                Text("\(day.month)/\(day.day)")
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(count > 0 ? "\(count) 条" : "无记录")
                    .font(.caption2.monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .foregroundStyle(selected ? Color.white : Color.primary)
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
            .frame(minWidth: 64, minHeight: 44)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(selected ? Color.indigo : Color(.tertiarySystemGroupedBackground))
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("datestrip.day.\(day.isoString)")
        .accessibilityLabel("\(day.isoString)，\(count) 条记录")
        .accessibilityValue("\(count)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var filterRow: some View {
        WrappingRowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
            ForEach(TimelineFilter.allCases) { filter in
                let selected = viewModel.selectedFilter == filter
                Button {
                    viewModel.selectFilter(filter)
                } label: {
                    Text(filter.title)
                        .font(.subheadline.weight(selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Color.white : Color.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 14)
                        .background(
                            Capsule(style: .continuous)
                                .fill(selected ? Color.indigo : Color(.secondarySystemGroupedBackground))
                        )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("timeline.filter.\(filter.rawValue)")
                .accessibilityValue(filter.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var daySectionHeader: some View {
        let photoCount = viewModel.isCalendarExpanded ? calendarPhotoCount(for: viewModel.selectedDay) : 0
        let countText = photoCount > 0
            ? "\(viewModel.dayEntries.count) 条 · \(photoCount) 张照片"
            : "\(viewModel.dayEntries.count) 条"
        return AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
            Text(viewModel.selectedDay.dayTitle)
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("timeline.selectedDay.title")
        } trailing: {
            Text(countText)
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("timeline.selectedDay.count")
        }
    }

    @ViewBuilder
    private var calendarDayPhotoSection: some View {
        if let photoError = photoReviewViewModel?.errorMessage {
            InlineErrorCard(message: photoError, accessibilityIdentifier: "calendar.dayPhoto.error")
        }

        switch selectedDayCalendarPhotoState {
        case .none:
            EmptyView()
        case .loading(let photoCount):
            HStack(spacing: 10) {
                ProgressView()
                Text("正在读取当日代表照片（共 \(photoCount) 张）…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )
            .accessibilityIdentifier("calendar.dayPhoto.loading")
        case .recommended(let recommendation, let thumbnailData, let photoCount):
            RepresentativePhotoCardContent(
                recommendation: recommendation,
                thumbnailData: thumbnailData,
                photoCount: photoCount,
                style: RepresentativePhotoCardStyle(
                    imageIdentifier: "calendar.dayPhoto.image",
                    imageAccessibilityLabel: "当日代表照片",
                    placeholderIdentifier: "calendar.dayPhoto.placeholder",
                    sourceIdentifier: "calendar.dayPhoto.source",
                    sourceSystemImage: "photo.fill",
                    photoCountIdentifier: "calendar.dayPhoto.count",
                    reasonIdentifier: "calendar.dayPhoto.reason",
                    localNoteText: nil,
                    localNoteIdentifier: nil,
                    replaceButtonTitle: "替换照片",
                    replaceButtonIdentifier: "calendar.dayPhoto.replaceButton",
                    replaceAccessibilityLabel: "替换当日代表照片",
                    hideButtonTitle: "隐藏照片",
                    hideButtonIdentifier: "calendar.dayPhoto.hideButton",
                    hideAccessibilityLabel: "隐藏当日照片",
                    hideAccessibilityHint: "隐藏只影响推荐显示，不删除或修改原相册照片"
                ),
                onReplace: {
                    isCalendarPhotoReplacePresented = true
                },
                onHide: {
                    if let photoReviewViewModel, photoReviewViewModel.hideDay(viewModel.selectedDay) {
                        UIAccessibility.post(
                            notification: .announcement,
                            argument: "已隐藏这一天的照片推荐"
                        )
                    }
                }
            )
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("calendar.dayPhoto.card")
        }
    }

    @ViewBuilder
    private var dayEntriesSection: some View {
        let dayEntries = viewModel.dayEntries
        if dayEntries.isEmpty {
            let filteredOut = viewModel.count(for: viewModel.selectedDay) > 0 && viewModel.selectedFilter != .all
            if filteredOut {
                emptyDayCard
            } else if selectedDayCalendarPhotoState.isVisible {
                photoOnlyDayNoteCard
            } else {
                emptyDayCard
            }
        } else {
            entryList(dayEntries)
        }
    }

    private var photoOnlyDayNoteCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("这一天有照片，暂无文字记录", systemImage: "text.alignleft")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
            Text("上方为本机相册推荐的当日代表照片；你也可以继续写下当天的文字记录。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("timeline.photoOnlyDay")
    }

    /// Large lists stay lazy for memory and day-switch latency. Short day lists render eagerly at
    /// any text size so every row (including a freshly saved receipt below the composer/calendar/
    /// review entry/actions) exists for VoiceOver and automation without scrolling quirks; at
    /// accessibility text sizes the eager row limit is larger because rows are taller.
    @ViewBuilder
    private func entryList(_ list: [TimelineEntry]) -> some View {
        let rendersEagerly = list.count <= Self.eagerRowLimit
            || (dynamicTypeSize.isAccessibilitySize && list.count <= Self.eagerAccessibilityRowLimit)
        if rendersEagerly {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(list) { entryRow($0) }
            }
        } else {
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(list) { entryRow($0) }
            }
        }
    }

    private func entryRow(_ entry: TimelineEntry) -> some View {
        EntryRowView(
            entry: entry,
            isExpanded: viewModel.isExpanded(entry.id),
            localResults: viewModel.localResults(for: entry.id),
            onToggleExpand: { viewModel.toggleExpanded(entry.id) }
        )
    }

    private var emptyDayCard: some View {
        let filteredOut = viewModel.count(for: viewModel.selectedDay) > 0 && viewModel.selectedFilter != .all
        let returnTarget = viewModel.emptyDayReturnTarget
        let returnLabel: String = {
            guard let target = returnTarget else { return "回到今天" }
            if viewModel.isEmptyDayReturnToTodayFallback {
                return "回到今天"
            }
            if target.year != viewModel.selectedDay.year {
                return "返回 \(target.year)年\(target.month)月\(target.day)日"
            }
            return "返回 \(target.month)月\(target.day)日"
        }()
        let canReturn = !filteredOut && returnTarget != nil
        return VStack(alignment: .leading, spacing: 10) {
            Label(filteredOut ? "没有符合筛选的记录" : "这一天没有记录", systemImage: "calendar")
                .font(.headline)
                .foregroundStyle(.primary)
            Text(filteredOut ? "可以切换到「全部」查看当天的记录。" : "可以从日期带或日历选择其他日期，或点「今天」返回。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if filteredOut {
                Button {
                    viewModel.selectFilter(.all)
                } label: {
                    Text("查看全部")
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                        .padding(.horizontal, 12)
                }
                .buttonStyle(.bordered)
                .tint(.indigo)
                .accessibilityIdentifier("timeline.emptyDay.resetFilterButton")
                .accessibilityLabel("查看全部记录")
            } else if canReturn {
                Button {
                    viewModel.returnFromEmptyDay()
                } label: {
                    Label(returnLabel, systemImage: "arrow.uturn.backward")
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                        .padding(.horizontal, 12)
                }
                .buttonStyle(.bordered)
                .tint(.indigo)
                .accessibilityIdentifier("timeline.emptyDay.returnButton")
                .accessibilityLabel(returnLabel)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("timeline.emptyDay")
    }

    @ViewBuilder
    private var undatedSection: some View {
        let undated = viewModel.undatedEntries
        if !undated.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("无日期（\(undated.count)）")
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("timeline.undated.title")
                entryList(undated)
            }
        }
    }

    private func errorBanner(message: String) -> some View {
        AdaptiveRow(horizontalSpacing: 12, verticalSpacing: 10) {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("timeline.error.message")
        } trailing: {
            Button {
                handleSubmit()
            } label: {
                Text("重试")
                    .font(.subheadline.weight(.semibold))
                    .frame(minWidth: 72, minHeight: 44)
                    .padding(.horizontal, 10)
            }
            .buttonStyle(.borderedProminent)
            .tint(.indigo)
            .disabled(!viewModel.canRetry)
            .accessibilityIdentifier("timeline.error.retryButton")
            .accessibilityLabel("重试保存")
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
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("timeline.error.banner")
    }

    private func storageErrorCard(message: String) -> some View {
        AdaptiveRow(horizontalSpacing: 12, verticalSpacing: 10) {
            Label(message, systemImage: "externaldrive.badge.exclamationmark")
                .font(.subheadline)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("timeline.storageError.message")
        } trailing: {
            Button {
                handleReload()
            } label: {
                Text("重试加载")
                    .font(.subheadline.weight(.semibold))
                    .frame(minWidth: 84, minHeight: 44)
                    .padding(.horizontal, 10)
            }
            .buttonStyle(.borderedProminent)
            .tint(.indigo)
            .accessibilityIdentifier("timeline.storageError.retryButton")
            .accessibilityLabel("重试加载本机档案")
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
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("timeline.storageError.banner")
    }

    private var emptyStateCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("还没有记录", systemImage: "doc.text")
                .font(.headline)
                .foregroundStyle(.primary)
            Text("断网也能直接写下，保存后会立刻在本机留存回执。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("timeline.emptyState")
    }

    @MainActor
    @discardableResult
    func performSubmitAction() -> SaveReceipt? {
        let receipt = viewModel.submitDraft()
        if let receipt {
            UIAccessibility.post(
                notification: .announcement,
                argument: receipt.entry.receiptStatus.displayTitle
            )
        } else if let err = viewModel.saveErrorMessage {
            UIAccessibility.post(
                notification: .announcement,
                argument: "\(err)，可点重试"
            )
        }
        return receipt
    }

    private func handleSubmit() {
        isComposerFocused = false
        _ = performSubmitAction()
    }

    private func handleReload() {
        let loaded = viewModel.loadEntries()
        if loaded {
            UIAccessibility.post(notification: .announcement, argument: "本机档案已重新加载")
        } else if let err = viewModel.storageErrorMessage {
            UIAccessibility.post(notification: .announcement, argument: err)
        }
    }
}

struct EntryRowView: View {
    let entry: TimelineEntry
    let isExpanded: Bool
    let localResults: [LocalResult]
    let onToggleExpand: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let timeText = entry.rowTimeText
        VStack(alignment: .leading, spacing: 10) {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    cardLink(timeText: timeText)
                    expandButton
                }
            } else {
                HStack(alignment: .top, spacing: 8) {
                    cardLink(timeText: timeText)
                    expandButton
                }
            }

            if isExpanded {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Text(entry.fullOccurredText)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("timeline.entry.expandedOccurredAt")
                    Text(entry.rawText)
                        .font(.body)
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("timeline.entry.rawText")
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private func cardLink(timeText: String) -> some View {
        let localSummary = LocalResultSummary.cardSummaryText(for: localResults)
        return NavigationLink(value: entry.id) {
            VStack(alignment: .leading, spacing: 4) {
                AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                    Text(timeText)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } trailing: {
                    if entry.isCorrected {
                        Text("已修正")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.indigo)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule(style: .continuous).fill(Color.indigo.opacity(0.12)))
                    }
                }

                Text(entry.summary)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if let localSummary {
                    Text(localSummary)
                        .font(.footnote.weight(.medium).monospacedDigit())
                        .foregroundStyle(.indigo)
                        .multilineTextAlignment(.leading)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("timeline.entry.localSummary")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("timeline.entry.card")
        .accessibilityLabel(localSummary.map { "\(timeText)，\(entry.summary)，\($0)" } ?? "\(timeText)，\(entry.summary)")
        .accessibilityValue(entry.receiptStatus.displayTitle)
        .accessibilityHint("轻点查看记录详情")
    }

    private var expandButton: some View {
        Button(action: onToggleExpand) {
            Label(isExpanded ? "收起" : "原文", systemImage: isExpanded ? "chevron.up" : "chevron.down")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.indigo)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 8)
                .padding(.vertical, 13)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("timeline.entry.expand")
        .accessibilityLabel(isExpanded ? "收起原文" : "展开原文")
    }
}

struct ReceiptStatusBadge: View {
    let status: ReceiptStatus

    var body: some View {
        Label(status.displayTitle, systemImage: "checkmark.circle.fill")
            .font(.footnote.weight(.medium))
            .foregroundStyle(.indigo)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(
                Capsule(style: .continuous)
                    .fill(Color.indigo.opacity(0.12))
            )
            .accessibilityIdentifier("timeline.entry.status")
    }
}
