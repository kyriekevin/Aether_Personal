import SwiftUI
import UIKit
import PersonalCore

struct TodayScreen: View {
    @Bindable var viewModel: TodayViewModel
    let timelineViewModel: TimelineViewModel?
    let matterViewModel: MatterViewModel?
    let quickCoffeeViewModel: QuickCoffeeViewModel?
    let spendViewModel: SpendViewModel?
    let placesViewModel: PlacesViewModel?
    let savedLinksViewModel: SavedLinksViewModel?
    let stageReviewViewModel: StageReviewViewModel?
    let photoReviewViewModel: PhotoReviewViewModel?
    let noteParseViewModel: NoteParseViewModel?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var isManagementSheetPresented = false
    @State private var isAllDueSheetPresented = false
    @State private var isOnThisDayMuteSheetPresented = false
    @State private var snoozeTargetItem: TodayDueMatterItem?
    @State private var quickCaptureDraft: String = ""
    @State private var lastDirectCapturedEntry: TimelineEntry?
    @State private var directCaptureError: String?

    init(
        viewModel: TodayViewModel,
        timelineViewModel: TimelineViewModel? = nil,
        matterViewModel: MatterViewModel? = nil,
        quickCoffeeViewModel: QuickCoffeeViewModel? = nil,
        spendViewModel: SpendViewModel? = nil,
        placesViewModel: PlacesViewModel? = nil,
        savedLinksViewModel: SavedLinksViewModel? = nil,
        stageReviewViewModel: StageReviewViewModel? = nil,
        photoReviewViewModel: PhotoReviewViewModel? = nil,
        noteParseViewModel: NoteParseViewModel? = nil
    ) {
        self.viewModel = viewModel
        self.timelineViewModel = timelineViewModel
        self.matterViewModel = matterViewModel
        self.quickCoffeeViewModel = quickCoffeeViewModel
        self.spendViewModel = spendViewModel
        self.placesViewModel = placesViewModel
        self.savedLinksViewModel = savedLinksViewModel
        self.stageReviewViewModel = stageReviewViewModel
        self.photoReviewViewModel = photoReviewViewModel
        self.noteParseViewModel = noteParseViewModel
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                headerCard

                if let errorMessage = viewModel.errorMessage {
                    statusBanner(
                        message: errorMessage,
                        systemImage: "exclamationmark.triangle.fill",
                        fill: Color(.systemOrange).opacity(0.14),
                        identifier: "today.errorBanner"
                    )
                }

                if let notice = viewModel.noticeMessage {
                    statusBanner(
                        message: notice,
                        systemImage: "checkmark.circle.fill",
                        fill: Color.indigo.opacity(0.10),
                        identifier: "today.noticeBanner"
                    )
                }

                priorityMattersSection
                pinnedCardsSection

                if viewModel.snapshot.isOnThisDayVisible {
                    onThisDaySection
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if timelineViewModel != nil {
                quickCaptureBar
            }
        }
        .navigationTitle("今日")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    isManagementSheetPresented = true
                } label: {
                    Label("管理卡片", systemImage: "slider.horizontal.3")
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("today.manageCardsButton")
                .accessibilityLabel("管理卡片")
            }
        }
        .onAppear {
            _ = performOpenToday()
        }
        .sheet(isPresented: $isManagementSheetPresented) {
            TodayCardManagementSheet(viewModel: viewModel)
        }
        .sheet(isPresented: $isAllDueSheetPresented) {
            TodayAllDueMattersSheet(
                todayViewModel: viewModel,
                matterViewModel: matterViewModel,
                timelineViewModel: timelineViewModel,
                noteParseViewModel: noteParseViewModel,
                onComplete: { handleInlineComplete($0) },
                onSnooze: { item in
                    isAllDueSheetPresented = false
                    snoozeTargetItem = item
                },
                onDismissToday: { handleInlineDismiss($0) }
            )
        }
        .sheet(isPresented: $isOnThisDayMuteSheetPresented) {
            TodayOnThisDayMuteSheet(
                today: viewModel.today,
                timeZone: viewModel.timeZone
            ) { startDay, endDay, label in
                if viewModel.addOnThisDayMuteRange(startDay: startDay, endDay: endDay, label: label) != nil {
                    UIAccessibility.post(notification: .announcement, argument: "已屏蔽指定时间段的那年今日")
                    return nil
                }
                return viewModel.errorMessage ?? "未能保存屏蔽时间段，请重试"
            }
        }
        .sheet(item: $snoozeTargetItem) { item in
            MatterSnoozeSheet(
                now: viewModel.now,
                timeZone: viewModel.timeZone
            ) { targetDate in
                guard let matterViewModel else { return "无法更新事项状态" }
                if matterViewModel.snooze(matterId: item.id, until: targetDate) != nil {
                    _ = viewModel.reload()
                    UIAccessibility.post(notification: .announcement, argument: "已设置稍后处理")
                    return nil
                }
                return matterViewModel.errorMessage ?? "未能保存稍后处理，请重试"
            }
        }
    }

    /// Loads the deterministic Today projection at the injected clock's current time.
    /// Invoked both by `.onAppear` and by the PA-09 AC5 Release performance benchmark.
    @MainActor
    @discardableResult
    func performOpenToday() -> Bool {
        let ok = viewModel.reload()
        quickCoffeeViewModel?.refreshToday()
        return ok
    }

    // MARK: - Header

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                Text(viewModel.snapshot.today.dayTitle)
                    .font(.headline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.primary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                    .minimumScaleFactor(0.85)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("today.header.dateTitle")
            } trailing: {
                Label("仅本机 · 无推送", systemImage: "lock.shield")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.indigo)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color.indigo.opacity(0.12))
                    )
                    .accessibilityIdentifier("today.header.localBadge")
            }
            Text("只显示到期与今天将到期的事项，以及你固定的卡片；不生成日报，不自动改动排序。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("today.header.subtitle")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("today.dateHeader")
    }

    private func statusBanner(message: String, systemImage: String, fill: Color, identifier: String) -> some View {
        Label(message, systemImage: systemImage)
            .font(.footnote.weight(.medium))
            .foregroundStyle(.primary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(fill)
            )
            .accessibilityIdentifier(identifier)
    }

    // MARK: - Priority Top-3 Matters (AC1 & AC2)

    private var priorityMattersSection: some View {
        let topItems = viewModel.snapshot.topThreeMatters
        let totalDue = viewModel.snapshot.allDueMatters.count
        return VStack(alignment: .leading, spacing: 10) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                Text("优先三件事")
                    .font(.headline)
                    .accessibilityIdentifier("today.matters.sectionTitle")
            } trailing: {
                Text(totalDue == 0 ? "暂无到期" : "显示 \(topItems.count) / 共 \(totalDue) 项")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("today.matters.countBadge")
            }
            .padding(.top, 2)

            if topItems.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Label("今天没有到期事项", systemImage: "checkmark.circle")
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text("没有自动生成的日报或推送打扰；随时可以在下方记一条，或使用你的固定卡片。")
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
                .accessibilityIdentifier("today.matters.empty")
            } else {
                ForEach(topItems) { item in
                    TodayDueMatterRowCard(
                        item: item,
                        matterViewModel: matterViewModel,
                        timelineViewModel: timelineViewModel,
                        noteParseViewModel: noteParseViewModel,
                        idPrefix: "today.matter",
                        onComplete: { handleInlineComplete(item) },
                        onSnooze: { snoozeTargetItem = item },
                        onDismissToday: { handleInlineDismiss(item) }
                    )
                }

                if viewModel.snapshot.hasOverflowDueMatters {
                    Button {
                        isAllDueSheetPresented = true
                    } label: {
                        Label(
                            "查看全部到期（共 \(totalDue) 项）",
                            systemImage: "list.bullet.rectangle"
                        )
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .padding(.horizontal, 12)
                    }
                    .buttonStyle(.bordered)
                    .tint(.indigo)
                    .accessibilityIdentifier("today.matters.viewAllButton")
                }
            }
        }
    }

    // MARK: - Pinned Cards (AC2 & AC3)

    private var pinnedCardsSection: some View {
        let visibleCards = viewModel.snapshot.visiblePinnedCards
        let hiddenCount = viewModel.snapshot.hiddenPinnedCards.count
        return VStack(alignment: .leading, spacing: 10) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 6) {
                Text("我固定的卡片")
                    .font(.headline)
                    .accessibilityIdentifier("today.pinned.sectionTitle")
            } trailing: {
                Button {
                    isManagementSheetPresented = true
                } label: {
                    Label(
                        hiddenCount > 0 ? "排序与显示（已隐藏 \(hiddenCount)）" : "排序与隐藏",
                        systemImage: "arrow.up.arrow.down"
                    )
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.indigo)
                    .frame(minHeight: 44)
                    .padding(.horizontal, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("today.pinned.manageButton")
            }
            .padding(.top, 4)

            if visibleCards.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Label("已隐藏全部固定卡片", systemImage: "eye.slash")
                        .font(.headline)
                    Text("隐藏只影响今日页显示，所有原有记录、事项、咖啡与地点数据均完好保留。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        isManagementSheetPresented = true
                    } label: {
                        Text("恢复显示卡片")
                            .font(.subheadline.weight(.semibold))
                            .frame(minHeight: 44)
                            .padding(.horizontal, 12)
                    }
                    .buttonStyle(.bordered)
                    .tint(.indigo)
                    .accessibilityIdentifier("today.pinned.restoreAllPromptButton")
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Color(.secondarySystemGroupedBackground))
                )
                .accessibilityIdentifier("today.pinned.allHidden")
            } else {
                ForEach(visibleCards) { config in
                    pinnedCardView(for: config)
                }
            }
        }
    }

    @ViewBuilder
    private func pinnedCardView(for config: TodayPinnedCardConfig) -> some View {
        switch config.kind {
        case .quickCoffee:
            quickCoffeePinnedCard(config)
        case .mattersSummary:
            mattersSummaryPinnedCard(config)
        case .spendSummary:
            spendSummaryPinnedCard(config)
        case .placesSummary:
            placesSummaryPinnedCard(config)
        case .savedLinksSummary:
            savedLinksSummaryPinnedCard(config)
        case .weeklyReviewSummary:
            weeklyReviewSummaryPinnedCard(config)
        }
    }

    private func quickCoffeePinnedCard(_ config: TodayPinnedCardConfig) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            pinnedCardHeader(config)
            if let quickCoffeeViewModel {
                let today = quickCoffeeViewModel.today
                let snapshot: QuickCoffeeSnapshot = timelineViewModel?.quickCoffeeSnapshot(
                    on: today,
                    logs: quickCoffeeViewModel.logs
                ) ?? QuickCoffeeSummary.snapshot(
                    on: today,
                    logs: quickCoffeeViewModel.logs,
                    entries: [],
                    localResults: []
                )
                QuickCoffeeCardView(
                    viewModel: quickCoffeeViewModel,
                    snapshot: snapshot,
                    todayTotalCups: snapshot.totalCups,
                    idPrefix: "today.quickCoffee",
                    onTap: {
                        let receipt = quickCoffeeViewModel.recordTap()
                        if receipt != nil {
                            _ = stageReviewViewModel?.reload()
                            UIAccessibility.post(notification: .announcement, argument: "已记 1 杯咖啡")
                        }
                    },
                    onUndo: {
                        if quickCoffeeViewModel.undoLastTap() != nil {
                            _ = stageReviewViewModel?.reload()
                            UIAccessibility.post(notification: .announcement, argument: "已撤回这一杯")
                        }
                    }
                )
            } else {
                Text("今天 0 杯")
                    .font(.title3.weight(.semibold).monospacedDigit())
            }
            Text(config.kind.sourceDescription)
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
        .accessibilityIdentifier("today.card.\(config.kind.rawValue)")
    }

    private func mattersSummaryPinnedCard(_ config: TodayPinnedCardConfig) -> some View {
        let dueCount = viewModel.snapshot.allDueMatters.count
        let upcomingCount = matterViewModel?.upcomingMatters.count ?? 0
        let mainValue = (dueCount == 0 && upcomingCount == 0)
            ? "暂无待跟进事项"
            : "今日到期 \(dueCount) 项 · 等待与稍后 \(upcomingCount) 项"

        return structuredPinnedCard(
            config: config,
            mainValue: mainValue,
            sourceText: config.kind.sourceDescription
        ) {
            if let matterViewModel {
                NavigationLink {
                    MattersListScreen(
                        viewModel: matterViewModel,
                        timelineViewModel: timelineViewModel,
                        noteParseViewModel: noteParseViewModel
                    )
                } label: {
                    nextStepLabel("查看全部事项")
                }
                .buttonStyle(.bordered)
                .tint(.indigo)
                .accessibilityIdentifier("today.card.matters_summary.action")
            }
        }
    }

    private func spendSummaryPinnedCard(_ config: TodayPinnedCardConfig) -> some View {
        let snapshot = spendViewModel?.snapshot
        let mainValue: String = {
            guard let snapshot else { return "暂无支出记录" }
            if let primary = snapshot.currencySummaries.first {
                let unlinked = snapshot.unlinkedCandidates.count
                return unlinked > 0
                    ? "已核对 \(primary.formattedEffectiveActual) · 待关联 \(unlinked) 笔"
                    : "已核对 \(primary.formattedEffectiveActual)"
            }
            if !snapshot.unlinkedCandidates.isEmpty {
                return "待关联支出候选 \(snapshot.unlinkedCandidates.count) 笔"
            }
            return "暂无支出记录"
        }()

        let sourceNote: String = {
            if let count = snapshot?.totalSourceExpenseCount, count > 0 {
                return "\(config.kind.sourceDescription) · 已导入范围 \(count) 条"
            }
            return config.kind.sourceDescription
        }()

        return structuredPinnedCard(
            config: config,
            mainValue: mainValue,
            sourceText: sourceNote
        ) {
            if let spendViewModel {
                NavigationLink {
                    SpendScreen(viewModel: spendViewModel)
                } label: {
                    nextStepLabel("打开支付核对")
                }
                .buttonStyle(.bordered)
                .tint(.indigo)
                .accessibilityIdentifier("today.card.spend_summary.action")
            }
        }
    }

    private func placesSummaryPinnedCard(_ config: TodayPinnedCardConfig) -> some View {
        let places = placesViewModel?.places ?? []
        let wantCount = places.filter { $0.status == .wantToGo }.count
        let visitedCount = places.filter { $0.status == .visited }.count
        let mainValue = places.isEmpty
            ? "暂无收藏地点"
            : "想去 \(wantCount) 处 · 已去过 \(visitedCount) 处"

        return structuredPinnedCard(
            config: config,
            mainValue: mainValue,
            sourceText: config.kind.sourceDescription
        ) {
            if let placesViewModel {
                NavigationLink {
                    PlacesScreen(viewModel: placesViewModel)
                } label: {
                    nextStepLabel("查看地点清单")
                }
                .buttonStyle(.bordered)
                .tint(.indigo)
                .accessibilityIdentifier("today.card.places_summary.action")
            }
        }
    }

    private func savedLinksSummaryPinnedCard(_ config: TodayPinnedCardConfig) -> some View {
        let count = savedLinksViewModel?.links.count ?? 0
        let mainValue = count == 0 ? "暂无收藏摘录" : "共 \(count) 条收藏摘录"

        return structuredPinnedCard(
            config: config,
            mainValue: mainValue,
            sourceText: config.kind.sourceDescription
        ) {
            if let savedLinksViewModel {
                NavigationLink {
                    SavedLinksScreen(
                        viewModel: savedLinksViewModel,
                        placesViewModel: placesViewModel
                    )
                } label: {
                    nextStepLabel("查看收藏摘录")
                }
                .buttonStyle(.bordered)
                .tint(.indigo)
                .accessibilityIdentifier("today.card.saved_links_summary.action")
            }
        }
    }

    private func weeklyReviewSummaryPinnedCard(_ config: TodayPinnedCardConfig) -> some View {
        let summary = stageReviewViewModel?.summary
        let mainValue: String = {
            guard let summary else { return "本周暂无记录" }
            let daysMetric = summary.metric(for: .recordedDays)
            let coffeeMetric = summary.metric(for: .coffeeCups)
            if let days = daysMetric.countValue {
                if let cups = coffeeMetric.countValue {
                    return "已记录 \(days) 天 · 咖啡 \(cups) 杯"
                }
                return "已记录 \(days) 天"
            }
            return "本周暂无记录"
        }()

        return structuredPinnedCard(
            config: config,
            mainValue: mainValue,
            sourceText: config.kind.sourceDescription
        ) {
            if let photoReviewViewModel {
                NavigationLink {
                    ReviewScreen(
                        viewModel: photoReviewViewModel,
                        stageReviewViewModel: stageReviewViewModel,
                        timelineViewModel: timelineViewModel,
                        noteParseViewModel: noteParseViewModel,
                        matterViewModel: matterViewModel
                    )
                } label: {
                    nextStepLabel("查看本周回顾")
                }
                .buttonStyle(.bordered)
                .tint(.indigo)
                .accessibilityIdentifier("today.card.weekly_review_summary.action")
            }
        }
    }

    private func structuredPinnedCard<ActionContent: View>(
        config: TodayPinnedCardConfig,
        mainValue: String,
        sourceText: String,
        @ViewBuilder nextStep: () -> ActionContent
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            pinnedCardHeader(config)

            Text(mainValue)
                .font(.title3.weight(.semibold).monospacedDigit())
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("today.card.\(config.kind.rawValue).value")

            Text(sourceText)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("today.card.\(config.kind.rawValue).source")

            nextStep()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("today.card.\(config.kind.rawValue)")
    }

    private func pinnedCardHeader(_ config: TodayPinnedCardConfig) -> some View {
        AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
            Label(config.kind.displayTitle, systemImage: config.kind.systemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("today.card.\(config.kind.rawValue).title")
        } trailing: {
            Button {
                _ = viewModel.setPinnedCardHidden(config.kind, isHidden: true)
                UIAccessibility.post(notification: .announcement, argument: "已隐藏\(config.kind.displayTitle)")
            } label: {
                Label("隐藏", systemImage: "eye.slash")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("today.card.\(config.kind.rawValue).hideButton")
            .accessibilityLabel("隐藏\(config.kind.displayTitle)")
            .accessibilityHint("只隐藏今日页卡片，不删除原有数据")
        }
    }

    private func nextStepLabel(_ title: String) -> some View {
        Label(title, systemImage: "arrow.right.circle")
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(.horizontal, 4)
    }

    // MARK: - Low-Frequency 「那年今日」 Section (AC6)

    private var onThisDaySection: some View {
        let entries = viewModel.snapshot.onThisDayEntries
        return VStack(alignment: .leading, spacing: 10) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                Label("那年今日", systemImage: "clock.arrow.circlepath")
                    .font(.headline)
                    .accessibilityIdentifier("today.onThisDay.title")
            } trailing: {
                Text("低频回忆 · \(entries.count) 条")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Text("往年同月同日的本机记录，不占优先三件额度，也不改变你的固定卡片排序。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            ForEach(entries) { entry in
                if let timelineViewModel {
                    NavigationLink {
                        EntryDetailScreen(
                            viewModel: timelineViewModel,
                            entryId: entry.id,
                            noteParseViewModel: noteParseViewModel,
                            matterViewModel: matterViewModel,
                            stageReviewViewModel: stageReviewViewModel
                        )
                    } label: {
                        onThisDayRowContent(entry)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("today.onThisDay.entryRow")
                } else {
                    onThisDayRowContent(entry)
                        .accessibilityIdentifier("today.onThisDay.entryRow")
                }
            }

            onThisDayActionRow
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("today.onThisDay.card")
    }

    private func onThisDayRowContent(_ entry: TodayOnThisDayEntry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(entry.yearsAgo) 年前 · \(entry.occurredDay.isoString) · \(entry.timeText)")
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(.indigo)
            Text(entry.rawText)
                .font(.subheadline)
                .foregroundStyle(.primary)
                .multilineTextAlignment(.leading)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(.tertiarySystemGroupedBackground))
        )
    }

    @ViewBuilder
    private var onThisDayActionRow: some View {
        let muteButton = Button {
            isOnThisDayMuteSheetPresented = true
        } label: {
            Label("屏蔽指定时间段", systemImage: "calendar.badge.minus")
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .tint(.indigo)
        .accessibilityIdentifier("today.onThisDay.muteRangeButton")

        let disableButton = Button {
            _ = viewModel.setOnThisDayEnabled(false)
            UIAccessibility.post(notification: .announcement, argument: "已关闭那年今日")
        } label: {
            Label("关闭「那年今日」", systemImage: "eye.slash")
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .tint(.secondary)
        .accessibilityIdentifier("today.onThisDay.disableButton")

        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) {
                muteButton
                disableButton
            }
        } else {
            HStack(spacing: 8) {
                muteButton
                disableButton
            }
        }
    }

    // MARK: - Direct Quick Capture Bar (AC2 & AC3)

    private var quickCaptureBar: some View {
        let canSave = !quickCaptureDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(alignment: .leading, spacing: 6) {
            if let error = directCaptureError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier("today.composer.error")
            } else if let saved = lastDirectCapturedEntry {
                AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                    Label("已存本机：\(saved.summary)", systemImage: "checkmark.circle.fill")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.indigo)
                        .lineLimit(1)
                        .accessibilityIdentifier("today.composer.receipt")
                } trailing: {
                    if let timelineViewModel {
                        NavigationLink {
                            EntryDetailScreen(
                                viewModel: timelineViewModel,
                                entryId: saved.id,
                                noteParseViewModel: noteParseViewModel,
                                matterViewModel: matterViewModel,
                                stageReviewViewModel: stageReviewViewModel
                            )
                        } label: {
                            Text("查看")
                                .font(.footnote.weight(.semibold))
                                .frame(minWidth: 44, minHeight: 36)
                        }
                        .accessibilityIdentifier("today.composer.viewSavedLink")
                    }
                }
            }

            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    quickCaptureField
                    quickCaptureSaveButton(enabled: canSave)
                }
            } else {
                HStack(spacing: 8) {
                    quickCaptureField
                    quickCaptureSaveButton(enabled: canSave)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar)
        .overlay(alignment: .top) {
            Divider()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("today.composer.bar")
    }

    private var quickCaptureField: some View {
        TextField("直接记一条，离线也会存本机…", text: $quickCaptureDraft)
            .textFieldStyle(.roundedBorder)
            .frame(minHeight: 44)
            .accessibilityIdentifier("today.composer.input")
            .accessibilityLabel("今日快速记录输入框")
    }

    private func quickCaptureSaveButton(enabled: Bool) -> some View {
        Button {
            handleDirectCaptureSave()
        } label: {
            Text("保存")
                .font(.headline)
                .frame(minWidth: 68, minHeight: 44)
                .padding(.horizontal, 8)
        }
        .buttonStyle(.borderedProminent)
        .tint(.indigo)
        .disabled(!enabled)
        .accessibilityIdentifier("today.composer.saveButton")
        .accessibilityLabel("保存今日记录")
    }

    // MARK: - Inline Handlers

    private func handleInlineComplete(_ item: TodayDueMatterItem) {
        guard let matterViewModel else { return }
        if matterViewModel.complete(matterId: item.id, note: "在今日页完成") != nil {
            _ = viewModel.reload()
            _ = stageReviewViewModel?.reload()
            UIAccessibility.post(notification: .announcement, argument: "已完成「\(item.matter.title)」")
        }
    }

    private func handleInlineDismiss(_ item: TodayDueMatterItem) {
        if viewModel.dismissMatterForToday(matterId: item.id) {
            UIAccessibility.post(notification: .announcement, argument: "今天先不显示「\(item.matter.title)」")
        }
    }

    private func handleDirectCaptureSave() {
        guard let timelineViewModel else { return }
        if let receipt = timelineViewModel.submitDirectNote(quickCaptureDraft) {
            lastDirectCapturedEntry = receipt.entry
            directCaptureError = nil
            quickCaptureDraft = ""
            _ = stageReviewViewModel?.reload()
            UIAccessibility.post(notification: .announcement, argument: "已存本机")
        } else {
            directCaptureError = timelineViewModel.saveErrorMessage ?? "未能存到本机，原内容已保留"
        }
    }
}

/// Reusable priority due-matter card shown both in Today's Top-3 list and the All-Due sheet.
struct TodayDueMatterRowCard: View {
    let item: TodayDueMatterItem
    let matterViewModel: MatterViewModel?
    let timelineViewModel: TimelineViewModel?
    let noteParseViewModel: NoteParseViewModel?
    let idPrefix: String
    let onComplete: () -> Void
    let onSnooze: () -> Void
    let onDismissToday: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 6) {
                urgencyBadge
            } trailing: {
                Text(item.dueTimeText)
                    .font(.caption.weight(.medium).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("\(idPrefix).dueTime")
            }

            Text(item.matter.title)
                .font(.headline)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("\(idPrefix).title")

            Text("下一步：\(item.matter.nextStep)")
                .font(.subheadline)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)

            Text(item.reasonText)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("\(idPrefix).reasonText")

            if let matterViewModel {
                NavigationLink {
                    MatterDetailScreen(
                        viewModel: matterViewModel,
                        matterId: item.id,
                        timelineViewModel: timelineViewModel,
                        noteParseViewModel: noteParseViewModel,
                        showSourceEntryLink: true
                    )
                } label: {
                    Label("为什么出现 · 查看原承诺", systemImage: "questionmark.circle")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .padding(.horizontal, 4)
                }
                .buttonStyle(.bordered)
                .tint(.indigo)
                .accessibilityIdentifier("\(idPrefix).reasonButton")
                .accessibilityLabel("为什么出现，查看「\(item.matter.title)」的原承诺与详情")
            }

            inlineActionRow
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("\(idPrefix).card")
    }

    private var urgencyBadge: some View {
        let isOverdue = item.urgency == .overdue
        return Label(item.urgency.displayTitle, systemImage: item.urgency.systemImage)
            .font(.caption.weight(.semibold))
            .foregroundStyle(isOverdue ? Color.white : Color.indigo)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(
                Capsule(style: .continuous)
                    .fill(isOverdue ? Color.indigo : Color.indigo.opacity(0.12))
            )
            .accessibilityIdentifier("\(idPrefix).urgency")
    }

    @ViewBuilder
    private var inlineActionRow: some View {
        let completeButton = Button(action: onComplete) {
            Label("完成", systemImage: "checkmark.circle.fill")
                .font(.subheadline.weight(.semibold))
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.borderedProminent)
        .tint(.indigo)
        .accessibilityIdentifier("\(idPrefix).completeButton")
        .accessibilityLabel("完成「\(item.matter.title)」")

        let snoozeButton = Button(action: onSnooze) {
            Label("稍后", systemImage: "moon.zzz")
                .font(.subheadline.weight(.semibold))
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .tint(.indigo)
        .accessibilityIdentifier("\(idPrefix).snoozeButton")
        .accessibilityLabel("稍后处理「\(item.matter.title)」")

        let dismissButton = Button(action: onDismissToday) {
            Label("今天不看", systemImage: "eye.slash")
                .font(.subheadline.weight(.semibold))
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .tint(.secondary)
        .accessibilityIdentifier("\(idPrefix).dismissButton")
        .accessibilityLabel("今天先不看「\(item.matter.title)」，不改变原事项状态")

        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) {
                completeButton
                snoozeButton
                dismissButton
            }
        } else {
            HStack(spacing: 8) {
                completeButton
                snoozeButton
                dismissButton
            }
        }
    }
}
