import SwiftUI
import UIKit
import PersonalCore

private enum MatterActionSheetMode: String, Identifiable {
    case wait
    case snooze
    case complete
    case abandon
    case reopen

    var id: String { rawValue }
}

struct MatterDetailScreen: View {
    @Bindable var viewModel: MatterViewModel
    let matterId: UUID
    let timelineViewModel: TimelineViewModel?
    let noteParseViewModel: NoteParseViewModel?
    let showSourceEntryLink: Bool
    @State private var activeSheet: MatterActionSheetMode?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(
        viewModel: MatterViewModel,
        matterId: UUID,
        timelineViewModel: TimelineViewModel? = nil,
        noteParseViewModel: NoteParseViewModel? = nil,
        showSourceEntryLink: Bool = true
    ) {
        self.viewModel = viewModel
        self.matterId = matterId
        self.timelineViewModel = timelineViewModel
        self.noteParseViewModel = noteParseViewModel
        self.showSourceEntryLink = showSourceEntryLink
    }

    private var matter: Matter? {
        viewModel.matter(id: matterId)
    }

    private var history: [MatterHistoryEvent] {
        viewModel.history(for: matterId)
    }

    var body: some View {
        ScrollView {
            if let matter {
                VStack(alignment: .leading, spacing: 12) {
                    statusCard(matter)
                    sourceProvenanceCard(matter)
                    actionsCard(matter)
                    historyCard
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            } else {
                Text("未找到这项事项")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .padding(16)
            }
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("事项详情")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            _ = viewModel.loadMatters()
            _ = viewModel.loadHistory(for: matterId)
        }
        .sheet(item: $activeSheet) { mode in
            if let matter {
                actionSheet(for: mode, matter: matter)
            }
        }
    }

    private func statusCard(_ matter: Matter) -> some View {
        let isDue = matter.isActionable(at: viewModel.evaluationDate)
        return VStack(alignment: .leading, spacing: 12) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 6) {
                MatterStateBadge(state: matter.state, isDue: isDue)
                    .accessibilityIdentifier("matter.detail.state")
            } trailing: {
                Text(matter.timeZone.identifier)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("matter.detail.timezone")
            }

            Text(matter.title)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("matter.detail.title")

            Divider()

            detailRow(title: "下一步", value: matter.nextStep, identifier: "matter.detail.nextStep", monospaced: false)

            if let waitingOn = matter.waitingOn, !waitingOn.isEmpty {
                Divider()
                detailRow(title: "等待对象", value: waitingOn, identifier: "matter.detail.waitingOn", monospaced: false)
            }

            if let triggerText = matter.triggerAtText {
                Divider()
                detailRow(
                    title: matter.state == .waitingForReply ? "最迟约定时间" : "计划处理时间",
                    value: triggerText,
                    identifier: "matter.detail.triggerAt",
                    monospaced: true
                )
            }

            if let terminalReason = matter.terminalReason, !terminalReason.isEmpty {
                Divider()
                detailRow(
                    title: matter.state == .done ? "完成说明" : "放弃原因",
                    value: terminalReason,
                    identifier: "matter.detail.terminalReason",
                    monospaced: false
                )
            }

            if let pausedReason = matter.pausedReason, !pausedReason.isEmpty {
                Divider()
                detailRow(
                    title: "暂停说明",
                    value: pausedReason,
                    identifier: "matter.detail.pausedReason",
                    monospaced: false
                )
            }

            Divider()

            Text(matter.statusSummary(at: viewModel.evaluationDate))
                .font(.subheadline.weight(.medium).monospacedDigit())
                .foregroundStyle(isDue ? .indigo : .primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("matter.detail.statusSummary")

            Text("仅在本机记录与判断，不会发送消息、提醒或推送。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("matter.detail.localOnlyNote")
        }
        .matterCardStyle()
    }

    private func sourceProvenanceCard(_ matter: Matter) -> some View {
        let sourceEntry = timelineViewModel?.entry(id: matter.sourceEntryId)
        return VStack(alignment: .leading, spacing: 10) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                Label("来源原文", systemImage: "doc.text")
                    .font(.headline)
                    .foregroundStyle(.secondary)
            } trailing: {
                Text("第 \(matter.sourceVersionNumber) 版")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("matter.detail.sourceVersion")
            }

            if let sourceEntry {
                Text(sourceEntry.rawText)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 3)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("matter.detail.sourceExcerpt")

                Text("记录发生时间：\(sourceEntry.fullOccurredText)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if showSourceEntryLink, let timelineViewModel {
                    NavigationLink {
                        EntryDetailScreen(
                            viewModel: timelineViewModel,
                            entryId: matter.sourceEntryId,
                            noteParseViewModel: noteParseViewModel,
                            matterViewModel: viewModel
                        )
                    } label: {
                        Label("查看来源原文", systemImage: "doc.text.magnifyingglass")
                            .font(.subheadline.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .tint(.indigo)
                    .accessibilityIdentifier("matter.detail.sourceEntryLink")
                }
            } else {
                Text("关联本机记录第 \(matter.sourceVersionNumber) 版，原始文字保存在时光记录中。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .matterCardStyle()
    }

    private func actionsCard(_ matter: Matter) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(matter.state.isTerminal ? "终态操作" : (matter.state == .paused ? "暂停处理" : "调整跟进状态"))
                .font(.headline)
                .foregroundStyle(.secondary)

            if matter.state.isActive {
                Button {
                    viewModel.clearError()
                    activeSheet = .wait
                } label: {
                    actionLabel("设置等待回复", systemImage: "hourglass")
                }
                .buttonStyle(.bordered)
                .tint(.indigo)
                .accessibilityIdentifier("matter.action.waitButton")

                Button {
                    viewModel.clearError()
                    activeSheet = .snooze
                } label: {
                    actionLabel("稍后处理", systemImage: "moon.zzz")
                }
                .buttonStyle(.bordered)
                .tint(.indigo)
                .accessibilityIdentifier("matter.action.snoozeButton")

                Button {
                    viewModel.clearError()
                    activeSheet = .complete
                } label: {
                    actionLabel("标记完成", systemImage: "checkmark.circle.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(.indigo)
                .accessibilityIdentifier("matter.action.completeButton")

                Button(role: .destructive) {
                    viewModel.clearError()
                    activeSheet = .abandon
                } label: {
                    actionLabel("放弃不再跟进", systemImage: "xmark.circle")
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("matter.action.abandonButton")
            } else if matter.state.isTerminal {
                Text("已结束的事项不会因旧触发时间再次出现；如需继续跟进，请手动重新打开。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("matter.detail.terminalNotice")

                Button {
                    viewModel.clearError()
                    activeSheet = .reopen
                } label: {
                    actionLabel("重新打开事项", systemImage: "arrow.counterclockwise.circle")
                }
                .buttonStyle(.borderedProminent)
                .tint(.indigo)
                .accessibilityIdentifier("matter.action.reopenButton")
            } else if matter.state == .paused {
                Text("原承诺已撤回，事项已暂停，不再进入可处理列表；完整过程已保留。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("matter.detail.pausedNotice")

                Button(role: .destructive) {
                    viewModel.clearError()
                    activeSheet = .abandon
                } label: {
                    actionLabel("放弃不再跟进", systemImage: "xmark.circle")
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("matter.action.abandonButton")
            }

            if let errorMessage = viewModel.errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("matter.detail.error")
            }
        }
        .matterCardStyle()
    }

    private var historyCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                Text("完整过程")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("matter.history.title")
            } trailing: {
                Text("共 \(history.count) 条")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("matter.history.count")
            }

            if history.isEmpty {
                Text("暂无过程记录")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(history.enumerated()), id: \.element.id) { index, event in
                    if index > 0 {
                        Divider()
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Label(event.kind.displayTitle, systemImage: event.kind.systemImage)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)

                        Text(event.detail)
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)

                        Text("\(event.occurredAtText) · \(event.timeZone.identifier)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("matter.history.row")
                }
            }
        }
        .matterCardStyle()
    }

    private func actionLabel(_ title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .font(.headline)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: 44)
            .padding(.vertical, 6)
    }

    private func detailRow(title: String, value: String, identifier: String, monospaced: Bool) -> some View {
        AdaptiveRow(horizontalAlignment: .firstTextBaseline, horizontalSpacing: 12, verticalSpacing: 4) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } trailing: {
            Text(value)
                .font(monospaced ? .subheadline.monospacedDigit() : .subheadline)
                .foregroundStyle(.primary)
                .multilineTextAlignment(dynamicTypeSize.isAccessibilitySize ? .leading : .trailing)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(identifier)
        }
    }

    @ViewBuilder
    private func actionSheet(for mode: MatterActionSheetMode, matter: Matter) -> some View {
        switch mode {
        case .wait:
            MatterWaitSheet(
                now: viewModel.now,
                timeZone: viewModel.timeZone,
                initialWaitingOn: matter.waitingOn ?? "",
                initialNextStep: matter.nextStep
            ) { waitingOn, deadline, nextStep in
                if viewModel.setWaiting(matterId: matter.id, waitingOn: waitingOn, triggerAt: deadline, nextStep: nextStep) != nil {
                    UIAccessibility.post(notification: .announcement, argument: "已设置等待回复")
                    return nil
                }
                return viewModel.errorMessage ?? "未能保存等待条件，请重试"
            }
        case .snooze:
            MatterSnoozeSheet(
                now: viewModel.now,
                timeZone: viewModel.timeZone
            ) { targetDate in
                if viewModel.snooze(matterId: matter.id, until: targetDate) != nil {
                    UIAccessibility.post(notification: .announcement, argument: "已设置稍后处理")
                    return nil
                }
                return viewModel.errorMessage ?? "未能保存稍后处理，请重试"
            }
        case .complete:
            MatterCompleteSheet { note in
                if viewModel.complete(matterId: matter.id, note: note) != nil {
                    UIAccessibility.post(notification: .announcement, argument: "已标记完成")
                    return nil
                }
                return viewModel.errorMessage ?? "未能标记完成，请重试"
            }
        case .abandon:
            MatterAbandonSheet { reason in
                if viewModel.abandon(matterId: matter.id, reason: reason) != nil {
                    UIAccessibility.post(notification: .announcement, argument: "已放弃事项")
                    return nil
                }
                return viewModel.errorMessage ?? "未能放弃事项，请重试"
            }
        case .reopen:
            MatterReopenSheet(
                now: viewModel.now,
                timeZone: viewModel.timeZone,
                initialNextStep: matter.nextStep
            ) { nextStep, triggerAt in
                if viewModel.reopen(matterId: matter.id, nextStep: nextStep, triggerAt: triggerAt) != nil {
                    UIAccessibility.post(notification: .announcement, argument: "已重新打开事项")
                    return nil
                }
                return viewModel.errorMessage ?? "未能重新打开事项，请重试"
            }
        }
    }
}
