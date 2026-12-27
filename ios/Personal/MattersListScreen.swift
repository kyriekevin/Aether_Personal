import SwiftUI
import UIKit
import PersonalCore

struct MatterCardModifier: ViewModifier {
    let fill: Color
    let minHeight: CGFloat?

    func body(content: Content) -> some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(fill)
            )
    }
}

extension View {
    func matterCardStyle(
        fill: Color = Color(.secondarySystemGroupedBackground),
        minHeight: CGFloat? = nil
    ) -> some View {
        modifier(MatterCardModifier(fill: fill, minHeight: minHeight))
    }
}

struct MattersListScreen: View {
    @Bindable var viewModel: MatterViewModel
    let timelineViewModel: TimelineViewModel?
    let noteParseViewModel: NoteParseViewModel?
    @State private var isClosedExpanded = false
    @State private var isAllUpcomingExpanded = false
    @State private var isAllClosedExpanded = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private static let initialUpcomingLimit = 20
    private static let initialClosedLimit = 50

    init(
        viewModel: MatterViewModel,
        timelineViewModel: TimelineViewModel? = nil,
        noteParseViewModel: NoteParseViewModel? = nil
    ) {
        self.viewModel = viewModel
        self.timelineViewModel = timelineViewModel
        self.noteParseViewModel = noteParseViewModel
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                headerCard

                if let storageError = viewModel.storageErrorMessage {
                    storageErrorCard(storageError)
                }

                actionableSection
                upcomingSection
                closedSection
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("进行中的事项")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            _ = performOpenActionableList()
        }
    }

    /// Loads and partitions actionable/upcoming/closed matters at the injected clock's current time.
    /// Invoked both by `.onAppear` and by the PA-08 AC5 Release performance benchmark.
    @MainActor
    @discardableResult
    func performOpenActionableList() -> Bool {
        viewModel.loadMatters()
    }

    private var headerCard: some View {
        let tz = EventTimeZone(timeZone: viewModel.timeZone, at: viewModel.evaluationDate)
        let evalText = tz.format(viewModel.evaluationDate, pattern: MatterTimeHelper.dateTimeFormatPattern)
        return VStack(alignment: .leading, spacing: 8) {
            Label("本机跟进事项", systemImage: "checklist")
                .font(.headline)
            Text("当前判断时间：\(evalText) · \(tz.identifier)")
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("matters.clockBanner")
            Text("仅在本机按当前时间与时区判断，不发送消息、不写入系统提醒、不启用后台推送。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("matters.localScopeNote")
        }
        .matterCardStyle()
    }

    private func storageErrorCard(_ message: String) -> some View {
        AdaptiveRow(horizontalSpacing: 12, verticalSpacing: 10) {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        } trailing: {
            Button("重试") {
                _ = viewModel.loadMatters()
            }
            .buttonStyle(.borderedProminent)
            .tint(.indigo)
            .frame(minWidth: 72, minHeight: 44)
        }
        .matterCardStyle(fill: Color(.systemOrange).opacity(0.14))
    }

    private var actionableSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(
                title: "到时可处理",
                count: viewModel.actionableMatters.count,
                titleId: "matters.section.actionable.title",
                countId: "matters.section.actionable.count"
            )

            if viewModel.actionableMatters.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Label("现在没有到时需要处理的事项", systemImage: "checkmark.circle")
                        .font(.subheadline.weight(.medium))
                    Text("等待中或稍后处理的事项在约定时间前不会打扰你。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .matterCardStyle()
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("matters.actionable.empty")
            } else {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(viewModel.actionableMatters) { matter in
                        matterRowCard(matter, sectionPrefix: "actionable")
                    }
                }
            }
        }
    }

    private var upcomingSection: some View {
        let allUpcoming = viewModel.upcomingMatters
        let visibleUpcoming = isAllUpcomingExpanded
            ? allUpcoming
            : Array(allUpcoming.prefix(Self.initialUpcomingLimit))
        return VStack(alignment: .leading, spacing: 10) {
            sectionHeader(
                title: "等待与稍后",
                count: allUpcoming.count,
                titleId: "matters.section.upcoming.title",
                countId: "matters.section.upcoming.count"
            )

            if allUpcoming.isEmpty {
                Text("暂无等待回复或稍后处理的事项")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .matterCardStyle()
                    .accessibilityIdentifier("matters.upcoming.empty")
            } else {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(visibleUpcoming) { matter in
                        matterRowCard(matter, sectionPrefix: "upcoming")
                    }
                }
                if allUpcoming.count > Self.initialUpcomingLimit {
                    Button {
                        isAllUpcomingExpanded.toggle()
                    } label: {
                        Text(
                            isAllUpcomingExpanded
                                ? "收起其余等待与稍后"
                                : "显示其余 \(allUpcoming.count - Self.initialUpcomingLimit) 件等待与稍后"
                        )
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .tint(.indigo)
                    .accessibilityIdentifier("matters.upcoming.showAllButton")
                }
            }
        }
    }

    private var closedSection: some View {
        let allClosed = viewModel.closedOrPausedMatters
        let visibleClosed = isAllClosedExpanded
            ? allClosed
            : Array(allClosed.prefix(Self.initialClosedLimit))
        return VStack(alignment: .leading, spacing: 10) {
            Button {
                isClosedExpanded.toggle()
            } label: {
                AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 6) {
                    Label(
                        "已暂停 / 已完成 / 已放弃（\(allClosed.count)）",
                        systemImage: isClosedExpanded ? "chevron.down.circle" : "chevron.right.circle"
                    )
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                } trailing: {
                    Text(isClosedExpanded ? "收起" : "展开查看")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.indigo)
                }
                .matterCardStyle(minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("matters.section.closed.toggle")

            if isClosedExpanded {
                if allClosed.isEmpty {
                    Text("还没有已暂停、已完成或已放弃的事项")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .matterCardStyle()
                        .accessibilityIdentifier("matters.closed.empty")
                } else {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(visibleClosed) { matter in
                            matterRowCard(matter, sectionPrefix: "closed")
                        }
                    }
                    if allClosed.count > Self.initialClosedLimit {
                        Button {
                            isAllClosedExpanded.toggle()
                        } label: {
                            Text(
                                isAllClosedExpanded
                                    ? "收起其余已结束事项"
                                    : "显示其余 \(allClosed.count - Self.initialClosedLimit) 件已结束事项"
                            )
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.bordered)
                        .tint(.indigo)
                        .accessibilityIdentifier("matters.closed.showAllButton")
                    }
                }
            }
        }
    }

    private func sectionHeader(title: String, count: Int, titleId: String, countId: String) -> some View {
        AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
            Text(title)
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(titleId)
        } trailing: {
            Text("\(count) 件")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
                .accessibilityIdentifier(countId)
        }
        .padding(.top, 4)
    }

    private func matterRowCard(_ matter: Matter, sectionPrefix: String) -> some View {
        NavigationLink {
            MatterDetailScreen(
                viewModel: viewModel,
                matterId: matter.id,
                timelineViewModel: timelineViewModel,
                noteParseViewModel: noteParseViewModel,
                showSourceEntryLink: true
            )
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 6) {
                    Text(matter.title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                } trailing: {
                    MatterStateBadge(state: matter.state, isDue: matter.isActionable(at: viewModel.evaluationDate))
                }

                Text("下一步：\(matter.nextStep)")
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)

                if let waitingOn = matter.waitingOn, !waitingOn.isEmpty {
                    Label("等待对象：\(waitingOn)", systemImage: "person.crop.circle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text(matter.statusSummary(at: viewModel.evaluationDate))
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(matter.isActionable(at: viewModel.evaluationDate) ? .indigo : .secondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .matterCardStyle(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("matters.\(sectionPrefix).row")
        .accessibilityLabel("\(matter.title)，\(matter.state.displayTitle)，\(matter.statusSummary(at: viewModel.evaluationDate))")
        .accessibilityHint("轻点查看事项详情和完整过程")
    }
}

struct MatterStateBadge: View {
    let state: MatterState
    let isDue: Bool

    var body: some View {
        let labelText = (isDue && state.isActive) ? "已到时 · \(state.displayTitle)" : state.displayTitle
        let iconName = (isDue && state.isActive) ? "bell.badge.fill" : state.systemImage
        let highlighted = isDue && state.isActive
        return Label(labelText, systemImage: iconName)
            .font(.caption.weight(.semibold))
            .foregroundStyle(highlighted ? Color.white : Color.indigo)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(
                Capsule(style: .continuous)
                    .fill(highlighted ? Color.indigo : Color.indigo.opacity(0.12))
            )
    }
}
