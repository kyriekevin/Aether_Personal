import SwiftUI
import PersonalCore

struct ExperimentScreen: View {
    @Bindable var viewModel: ExperimentViewModel
    let spacesViewModel: SpacesViewModel?
    let timelineViewModel: TimelineViewModel?
    let noteParseViewModel: NoteParseViewModel?
    let matterViewModel: MatterViewModel?
    let stageReviewViewModel: StageReviewViewModel?

    @State private var selectedPairedDay: ExperimentPairedDay?
    @State private var isRevokeDialogPresented = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(
        viewModel: ExperimentViewModel,
        spacesViewModel: SpacesViewModel? = nil,
        timelineViewModel: TimelineViewModel? = nil,
        noteParseViewModel: NoteParseViewModel? = nil,
        matterViewModel: MatterViewModel? = nil,
        stageReviewViewModel: StageReviewViewModel? = nil
    ) {
        self.viewModel = viewModel
        self.spacesViewModel = spacesViewModel
        self.timelineViewModel = timelineViewModel
        self.noteParseViewModel = noteParseViewModel
        self.matterViewModel = matterViewModel
        self.stageReviewViewModel = stageReviewViewModel
    }

    private var snapshot: ExperimentComparisonSnapshot {
        viewModel.snapshot
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let error = viewModel.errorMessage {
                    messageBanner(text: error, isError: true)
                }
                if let notice = viewModel.noticeMessage {
                    messageBanner(text: notice, isError: false)
                }

                if snapshot.isHealthAuthorized {
                    summaryCard
                    pairedDaysSection
                    excludedDaysSection
                    localControlSection
                    healthAuthorizationSection
                } else {
                    unauthorizedCard
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("晚咖啡与次日睡眠")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            _ = viewModel.reload()
        }
        .sheet(item: $selectedPairedDay, onDismiss: {
            _ = viewModel.reload()
        }) { pairedDay in
            ExperimentPairedDaySheet(
                pairedDay: pairedDay,
                spacesViewModel: spacesViewModel,
                timelineViewModel: timelineViewModel,
                noteParseViewModel: noteParseViewModel,
                matterViewModel: matterViewModel,
                stageReviewViewModel: stageReviewViewModel
            )
        }
        .confirmationDialog(
            "撤销健康来源授权？",
            isPresented: $isRevokeDialogPresented,
            titleVisibility: .visible
        ) {
            Button("撤销健康来源授权", role: .destructive) {
                _ = viewModel.revokeAllHealthAccess()
                _ = spacesViewModel?.loadSources()
            }
            .accessibilityIdentifier("experiment.revokeHealth.confirm")

            Button("取消", role: .cancel) {}
                .accessibilityIdentifier("experiment.revokeHealth.cancel")
        } message: {
            Text("将移除已导入的健康只读来源与搜索索引，并立即清空本页对比图、均值与摘要；本机原文与咖啡记录不受影响。")
        }
    }

    // MARK: - Unauthorized Empty State (AC3)

    private var unauthorizedCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("尚未授权健康只读来源", systemImage: "lock.shield")
                .font(.headline)
                .foregroundStyle(.primary)
                .accessibilityIdentifier("experiment.unauthorized.title")

            Text("已撤销健康来源授权，或尚未导入包含睡眠的只读健康空间。当前不保留任何对比图、分组均值、差值或配对摘要。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("experiment.unauthorized.body")

            Label("不写入 HealthKit · 不做医疗诊断 · 本机原文不受影响", systemImage: "checkmark.shield")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.indigo)
                .fixedSize(horizontal: false, vertical: true)
        }
        .experimentSectionCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("experiment.unauthorized.card")
    }

    // MARK: - Comparison Summary & Visual Chart Card

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 6) {
                Label("自动统计对比", systemImage: "chart.bar.xaxis")
                    .font(.headline)
                    .foregroundStyle(.primary)
            } trailing: {
                Label(
                    snapshot.hasSufficientSample ? "样本充足" : "样本不足",
                    systemImage: snapshot.hasSufficientSample ? "checkmark.circle.fill" : "hourglass"
                )
                .font(.caption.weight(.semibold))
                .foregroundStyle(snapshot.hasSufficientSample ? Color.indigo : Color(.systemOrange))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    Capsule(style: .continuous)
                        .fill(snapshot.hasSufficientSample ? Color.indigo.opacity(0.12) : Color(.systemOrange).opacity(0.14))
                )
                .accessibilityIdentifier("experiment.summary.sampleBadge")
            }

            // Side-by-side in standard text sizes; collapses to single column at AX large text.
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 10) {
                    groupMetricCard(snapshot.lateCoffeeGroup)
                    groupMetricCard(snapshot.explicitNoCoffeeGroup)
                }
            } else {
                HStack(alignment: .top, spacing: 10) {
                    groupMetricCard(snapshot.lateCoffeeGroup)
                    groupMetricCard(snapshot.explicitNoCoffeeGroup)
                }
            }

            if snapshot.hasSufficientSample, let diffText = snapshot.formattedDifferenceText {
                VStack(alignment: .leading, spacing: 6) {
                    AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                        Label("两组均值差（晚咖啡 − 无摄入）", systemImage: "arrow.left.arrow.right")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                    } trailing: {
                        Text(diffText)
                            .font(.title3.weight(.bold).monospacedDigit())
                            .foregroundStyle(.indigo)
                            .accessibilityIdentifier("experiment.summary.difference")
                    }

                    Label(snapshot.sampleStatusMessage, systemImage: "info.circle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("experiment.summary.disclaimer")
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.indigo.opacity(0.08))
                )
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("experiment.summary.comparisonBox")
            } else {
                Label(snapshot.sampleStatusMessage, systemImage: "exclamationmark.circle.fill")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color(.systemOrange).opacity(0.14))
                    )
                    .accessibilityIdentifier("experiment.summary.insufficient")
            }

            Text("按当地 14:00（含 14:00）划分晚咖啡，次日睡眠按醒来日配对；未记录咖啡的日期保持未知（\(snapshot.unknownDietDayCount) 天），不当作无摄入对照。")
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("experiment.summary.rulesNote")
        }
        .experimentSectionCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("experiment.summary.card")
    }

    private func groupMetricCard(_ summary: ExperimentGroupSummary) -> some View {
        let maxChartHours = max(
            10.0,
            (snapshot.lateCoffeeGroup.meanSleepHours ?? 0),
            (snapshot.explicitNoCoffeeGroup.meanSleepHours ?? 0)
        )
        let ratio: CGFloat = if let mean = summary.meanSleepHours, maxChartHours > 0 {
            CGFloat(min(max(mean / maxChartHours, 0.08), 1.0))
        } else {
            0
        }
        let prefix = summary.group == .lateCoffee ? "lateCoffee" : "explicitNoCoffee"

        return VStack(alignment: .leading, spacing: 6) {
            Label(summary.group.shortTitle, systemImage: summary.group.systemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)

            Text(summary.formattedMeanText)
                .font(.title3.weight(.bold).monospacedDigit())
                .foregroundStyle(summary.meanSleepHours != nil ? .primary : .secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("experiment.group.\(prefix).mean")

            Text("有效配对 \(summary.dayCount) 天")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("experiment.group.\(prefix).count")

            if summary.meanSleepHours != nil {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule(style: .continuous)
                            .fill(Color(.systemFill))
                        Capsule(style: .continuous)
                            .fill(summary.group == .lateCoffee ? Color.indigo : Color.indigo.opacity(0.55))
                            .frame(width: max(12, geo.size.width * ratio))
                    }
                }
                .frame(height: 8)
                .accessibilityHidden(true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(.tertiarySystemGroupedBackground))
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("experiment.group.\(prefix)")
    }

    // MARK: - Paired Days Section

    private var pairedDaysSection: some View {
        let pairedDays = snapshot.allPairedDays
        return VStack(alignment: .leading, spacing: 10) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                Label("已配对日期", systemImage: "calendar.badge.checkmark")
                    .font(.headline)
            } trailing: {
                Text("共 \(pairedDays.count) 天")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("experiment.paired.count")
            }

            Text("轻点任一日期，可核对当日咖啡与次日醒来日睡眠两侧来源，单位（杯、mg、小时）分开展示。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if pairedDays.isEmpty {
                Text("当前没有同时满足饮食分组与次日有效睡眠的配对日期。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("experiment.paired.empty")
            } else {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(pairedDays) { paired in
                        pairedDayRow(paired)
                    }
                }
            }
        }
        .experimentSectionCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("experiment.paired.section")
    }

    private func pairedDayRow(_ paired: ExperimentPairedDay) -> some View {
        Button {
            selectedPairedDay = paired
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                AdaptiveRow(horizontalAlignment: .firstTextBaseline, horizontalSpacing: 8, verticalSpacing: 4) {
                    Text(paired.day.isoString)
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                } trailing: {
                    Text("次日 \(paired.sleepRecord.formattedHoursText)")
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }

                Label(paired.group.shortTitle, systemImage: paired.group.systemImage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.indigo)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color.indigo.opacity(0.12))
                    )

                Text(paired.coffeeSummaryLine)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                    Text("醒来日 \(paired.wakeDay.isoString) · \(paired.sleepRecord.spaceName)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                } trailing: {
                    Label("核对两侧来源", systemImage: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.indigo)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(.tertiarySystemGroupedBackground))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("experiment.paired.row.\(paired.day.isoString)")
        .accessibilityLabel("\(paired.day.isoString)，\(paired.group.shortTitle)，次日睡眠 \(paired.sleepRecord.formattedHoursText)")
        .accessibilityHint("轻点查看当日咖啡与次日睡眠两侧出处")
    }

    // MARK: - Excluded Days Section

    private var excludedDaysSection: some View {
        let excluded = snapshot.excludedDays
        return VStack(alignment: .leading, spacing: 10) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                Label("被排除日期", systemImage: "line.3.horizontal.decrease.circle")
                    .font(.headline)
            } trailing: {
                Text("\(excluded.count) 项")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("experiment.excluded.count")
            }

            if excluded.isEmpty {
                Text("当前没有因取消、估算、缺时间、未知时区、缺次日睡眠或无法判重而被排除的日期。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("experiment.excluded.empty")
            } else {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(excluded) { item in
                        VStack(alignment: .leading, spacing: 6) {
                            AdaptiveRow(horizontalAlignment: .firstTextBaseline, horizontalSpacing: 8, verticalSpacing: 4) {
                                Text(item.dayLabel)
                                    .font(.subheadline.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(.primary)
                            } trailing: {
                                Label(item.reason.displayTitle, systemImage: item.reason.systemImage)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Color(.systemOrange))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(
                                        Capsule(style: .continuous)
                                            .fill(Color(.systemOrange).opacity(0.14))
                                    )
                            }

                            Text(item.detail)
                                .font(.footnote)
                                .foregroundStyle(.primary)
                                .fixedSize(horizontal: false, vertical: true)

                            if !item.sourceSummaries.isEmpty {
                                Text(item.sourceSummaries.joined(separator: " · "))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color(.tertiarySystemGroupedBackground))
                        )
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("experiment.excluded.row.\(item.dayLabel)")
                    }
                }
            }
        }
        .experimentSectionCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("experiment.excluded.section")
    }

    // MARK: - Local Explicit Control Day Card

    private var localControlSection: some View {
        let today = viewModel.today
        let markedToday = viewModel.isCaffeineFreeDay(today)
        return VStack(alignment: .leading, spacing: 8) {
            Label("明确无摄入记录（本机）", systemImage: "leaf.circle")
                .font(.headline)

            Text("只有明确记录为“无咖啡”的日期才会进入对照组；没有咖啡记录的日期始终保持未知。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                if markedToday {
                    _ = viewModel.removeCaffeineFreeDay(today)
                } else {
                    _ = viewModel.markCaffeineFreeDay(today, note: "全天未摄入咖啡因")
                }
            } label: {
                Label(
                    markedToday ? "取消今天（\(today.isoString)）的无咖啡标记" : "标记今天（\(today.isoString)）明确无咖啡",
                    systemImage: markedToday ? "xmark.circle" : "checkmark.circle"
                )
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .tint(.indigo)
            .accessibilityIdentifier("experiment.control.toggleToday")
        }
        .experimentSectionCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("experiment.control.section")
    }

    // MARK: - Health Source Authorization & Revocation Section (AC3)

    private var healthAuthorizationSection: some View {
        let sources = snapshot.healthAuthorization.authorizedSources
        return VStack(alignment: .leading, spacing: 10) {
            Label("健康只读来源授权", systemImage: "heart.text.square")
                .font(.headline)

            ForEach(sources) { source in
                VStack(alignment: .leading, spacing: 2) {
                    Text(source.spaceName)
                        .font(.subheadline.weight(.semibold))
                    Text("\(source.sourceInstance) · 共 \(source.entryCount) 条")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(.tertiarySystemGroupedBackground))
                )
            }

            Button(role: .destructive) {
                isRevokeDialogPresented = true
            } label: {
                Label("撤销健康来源授权", systemImage: "hand.raised.slash")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("experiment.revokeHealthButton")
        }
        .experimentSectionCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("experiment.auth.section")
    }

    private func messageBanner(text: String, isError: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(
                text,
                systemImage: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
            )
            .font(.footnote.weight(.medium))
            .foregroundStyle(.primary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier(isError ? "experiment.error" : "experiment.notice")

            Button("知道了") {
                viewModel.dismissMessages()
            }
            .font(.footnote.weight(.semibold))
            .frame(minWidth: 72, minHeight: 44, alignment: .leading)
            .accessibilityIdentifier(isError ? "experiment.error.dismiss" : "experiment.notice.dismiss")
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(isError ? Color(.systemOrange).opacity(0.14) : Color.indigo.opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    isError ? Color(.systemOrange).opacity(0.4) : Color.indigo.opacity(0.25),
                    lineWidth: 1
                )
        )
    }

    // MARK: - Single Action Entry Point for Release Perf Harness (AC5)

    @MainActor
    @discardableResult
    func performReloadComparison() -> ExperimentComparisonSnapshot {
        _ = viewModel.reload()
        return viewModel.snapshot
    }
}

extension View {
    func experimentSectionCard() -> some View {
        padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )
    }
}
