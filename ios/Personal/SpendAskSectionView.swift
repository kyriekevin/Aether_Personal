import SwiftUI
import PersonalCore

struct SpendAskWorkspaceSection: View {
    @Bindable var viewModel: SpendAskViewModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var isCustomRangeSheetPresented = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if viewModel.isProcessing {
                processingCard
            }

            if let error = viewModel.errorMessage {
                errorBanner(message: error)
            }

            if let notice = viewModel.statusNotice {
                noticeBanner(message: notice)
            }

            if let clarification = viewModel.pendingClarification {
                clarificationCard(clarification)
            }

            if let fallbackPrompt = viewModel.manualFallbackPrompt {
                manualFallbackCard(prompt: fallbackPrompt)
            }

            if viewModel.records.isEmpty
                && viewModel.pendingClarification == nil
                && viewModel.manualFallbackPrompt == nil
                && !viewModel.isProcessing {
                emptyAskGuideCard
            } else if !viewModel.records.isEmpty {
                ForEach(viewModel.records) { record in
                    SpendAskResultCardView(
                        record: record,
                        isExpanded: viewModel.isExpanded(record.id),
                        onToggleExpand: {
                            _ = viewModel.toggleExpandCitations(for: record.id)
                        },
                        onSelectCitation: { citation in
                            viewModel.selectedCitation = citation
                        }
                    )
                }
            }
        }
        .sheet(item: $viewModel.selectedCitation) { citation in
            SpendAskCitationDetailSheet(citation: citation)
        }
        .sheet(isPresented: $isCustomRangeSheetPresented) {
            SpendAskCustomRangeSheet(
                today: viewModel.today,
                timeZone: viewModel.timeZone,
                onConfirm: { startDay, endDay in
                    _ = viewModel.runManualWindow(
                        kind: .customRange,
                        customStartDay: startDay,
                        customEndDayInclusive: endDay
                    )
                    isCustomRangeSheetPresented = false
                },
                onCancel: {
                    isCustomRangeSheetPresented = false
                }
            )
        }
    }

    private var processingCard: some View {
        HStack(spacing: 10) {
            ProgressView()
                .tint(.indigo)
            Text("正在解析提问时间范围并按本机口径统计…")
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
        .accessibilityIdentifier("timeline.ask.processing")
    }

    private func errorBanner(message: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("timeline.ask.error")

            if viewModel.canRetryEvaluation {
                AdaptiveRow(horizontalSpacing: 12, verticalSpacing: 8) {
                    Button {
                        _ = viewModel.retryLastEvaluation()
                    } label: {
                        Text("重试")
                            .font(.footnote.weight(.semibold))
                            .frame(minWidth: 72, minHeight: 44)
                            .padding(.horizontal, 10)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.indigo)
                    .accessibilityIdentifier("timeline.ask.retryButton")
                } trailing: {
                    Button("知道了") {
                        viewModel.dismissMessages()
                    }
                    .font(.footnote.weight(.semibold))
                    .frame(minWidth: 72, minHeight: 44, alignment: .leading)
                    .accessibilityIdentifier("timeline.ask.error.dismiss")
                }
            } else {
                Button("知道了") {
                    viewModel.dismissMessages()
                }
                .font(.footnote.weight(.semibold))
                .frame(minWidth: 72, minHeight: 44, alignment: .leading)
                .accessibilityIdentifier("timeline.ask.error.dismiss")
            }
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
    }

    private func noticeBanner(message: String) -> some View {
        AdaptiveRow(horizontalSpacing: 12, verticalSpacing: 8) {
            Label(message, systemImage: "info.circle.fill")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("timeline.ask.notice")
        } trailing: {
            Button("知道了") {
                viewModel.dismissMessages()
            }
            .font(.footnote.weight(.semibold))
            .frame(minWidth: 72, minHeight: 44)
            .accessibilityIdentifier("timeline.ask.notice.dismiss")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.indigo.opacity(0.10))
        )
    }

    private func clarificationCard(_ clarification: SpendAskPendingClarification) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("先确认时间范围", systemImage: "calendar.badge.exclamationmark")
                .font(.headline)
                .foregroundStyle(.primary)

            Text(clarification.prompt)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("timeline.ask.clarification.prompt")

            VStack(alignment: .leading, spacing: 8) {
                ForEach(clarification.options) { option in
                    Button {
                        _ = viewModel.selectClarificationOption(option)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "calendar")
                                .accessibilityHidden(true)
                            Text(option.label)
                                .font(.subheadline.weight(.semibold))
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .accessibilityHidden(true)
                        }
                        .foregroundStyle(.indigo)
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color.indigo.opacity(0.10))
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("timeline.ask.clarification.option.\(option.windowKind.rawValue)")
                }

                Button {
                    isCustomRangeSheetPresented = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "calendar.badge.clock")
                            .accessibilityHidden(true)
                        Text("选择自定义日期范围")
                            .font(.subheadline.weight(.medium))
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color(.tertiarySystemGroupedBackground))
                    )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("timeline.ask.clarification.customRange")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.indigo.opacity(0.35), lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("timeline.ask.clarification.card")
    }

    private func manualFallbackCard(prompt: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("手动选择时间范围", systemImage: "calendar.badge.clock")
                .font(.headline)
                .foregroundStyle(.primary)

            Text(prompt)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("timeline.ask.manualFallback")

            windowChoiceStack(prefix: "timeline.ask.manual")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private var emptyAskGuideCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("按已导入账源核对消费", systemImage: "doc.text.magnifyingglass")
                .font(.headline)
                .foregroundStyle(.primary)

            Text("提问只查询已授权导入的消费流水，不会新增任何记录。也可以直接点选下方时间范围查看合计与逐条凭证。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            windowChoiceStack(prefix: "timeline.ask.quick")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("timeline.ask.emptyGuide")
    }

    @ViewBuilder
    private func windowChoiceStack(prefix: String) -> some View {
        let items: [(SpendAskWindowKind, String)] = [
            (.thisWeek, "本周（周一零点起）"),
            (.lastWeek, "上周"),
            (.thisMonth, "本月")
        ]
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(items, id: \.0) { kind, title in
                    quickWindowButton(kind: kind, title: title, identifier: "\(prefix).\(kind.rawValue)")
                }
                customRangeButton(identifier: "\(prefix).custom_range")
            }
        } else {
            WrappingRowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                ForEach(items, id: \.0) { kind, title in
                    quickWindowButton(kind: kind, title: title, identifier: "\(prefix).\(kind.rawValue)")
                }
                customRangeButton(identifier: "\(prefix).custom_range")
            }
        }
    }

    private func quickWindowButton(kind: SpendAskWindowKind, title: String, identifier: String) -> some View {
        Button {
            _ = viewModel.runManualWindow(kind: kind)
        } label: {
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.indigo)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.indigo.opacity(0.10))
                )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }

    private func customRangeButton(identifier: String) -> some View {
        Button {
            isCustomRangeSheetPresented = true
        } label: {
            Label("自定义日期", systemImage: "calendar")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(.tertiarySystemGroupedBackground))
                )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }
}

// MARK: - Single Ask Result Card (Total + Coverage + Expandable Citations)

struct SpendAskResultCardView: View {
    let record: SpendAskRecord
    let isExpanded: Bool
    let onToggleExpand: () -> Void
    let onSelectCitation: (SpendAskCitation) -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerSection

            switch record.status {
            case .answered:
                answeredBody
            case .emptyNoData:
                emptyNoDataBody
            case .invalidatedSourceRevoked:
                invalidatedBody
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("spendAsk.card.\(record.id.uuidString)")
    }

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 6) {
                Text(record.question)
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("spendAsk.card.question")
            } trailing: {
                statusBadge
            }

            Label(record.window.displayLabel, systemImage: "calendar")
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("spendAsk.card.window")
        }
    }

    private var statusBadge: some View {
        let (title, icon, tint): (String, String, Color) = {
            switch record.status {
            case .answered:
                return ("已核对", "checkmark.circle.fill", .indigo)
            case .emptyNoData:
                return ("无流水", "tray", .secondary)
            case .invalidatedSourceRevoked:
                return ("已失效", "lock.slash.fill", .orange)
            }
        }()
        return Label(title, systemImage: icon)
            .font(.caption.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule(style: .continuous).fill(tint.opacity(0.14)))
            .accessibilityIdentifier("spendAsk.card.statusBadge")
    }

    private var answeredBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(record.currencyTotals) { currencyTotal in
                VStack(alignment: .leading, spacing: 4) {
                    AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                        Text(currencyTotal.displayName)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } trailing: {
                        Text("纳入 \(currencyTotal.citedRowCount) 条凭证")
                            .font(.footnote.weight(.medium).monospacedDigit())
                            .foregroundStyle(.indigo)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("spendAsk.card.citationCount.\(currencyTotal.currency)")
                    }

                    Text(currencyTotal.formattedTotal)
                        .font(.title2.weight(.bold).monospacedDigit())
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("spendAsk.card.total.\(currencyTotal.currency)")
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(.tertiarySystemGroupedBackground))
                )
            }

            if let coverage = record.coverage {
                coverageSection(coverage)
            }

            Button {
                onToggleExpand()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: isExpanded ? "chevron.up.circle.fill" : "list.bullet.rectangle.portrait")
                        .accessibilityHidden(true)
                    Text(isExpanded ? "收起 \(record.totalCitedRowCount) 条来源凭证" : "展开 \(record.totalCitedRowCount) 条来源凭证")
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                }
                .foregroundStyle(.indigo)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.indigo.opacity(0.10))
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("spendAsk.card.toggleCitations")

            if isExpanded {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(record.allCitations) { citation in
                        citationRow(citation)
                    }
                }
            }
        }
    }

    private func citationRow(_ citation: SpendAskCitation) -> some View {
        Button {
            onSelectCitation(citation)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                    Text(citation.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                } trailing: {
                    Text(citation.formattedEffectiveAmount)
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text("\(citation.dayISO) · \(citation.category) · \(citation.reasonText)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if let evidenceRef = citation.evidenceRef {
                    Label("凭证：\(evidenceRef)", systemImage: "doc.plaintext")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.indigo)
                        .fixedSize(horizontal: false, vertical: true)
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
        .accessibilityIdentifier("spendAsk.citation.row.\(citation.entryId)")
        .accessibilityHint("轻点查看完整凭证出处")
    }

    private var emptyNoDataBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("暂无已导入流水", systemImage: "tray")
                .font(.headline)
                .foregroundStyle(.primary)
                .accessibilityIdentifier("spendAsk.card.emptyTitle")

            if let coverage = record.coverage {
                coverageSection(coverage)
            } else {
                Text("所选时间范围内暂无已导入消费流水，不按 0 元统计。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("spendAsk.card.coverage")
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(.tertiarySystemGroupedBackground))
        )
    }

    private var invalidatedBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("来源已撤权，历史结果已失效", systemImage: "lock.slash.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("spendAsk.card.invalidatedTitle")

            Text(record.invalidationReason ?? "对应外部账源已撤权或清除，历史金额与凭证已清空，无法展开。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("spendAsk.card.invalidatedReason")
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(.systemOrange).opacity(0.12))
        )
    }

    private func coverageSection(_ coverage: SpendAskCoverageInfo) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(coverage.disclosureText, systemImage: "calendar.badge.clock")
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("spendAsk.card.coverage")

            if let gapNotice = coverage.gapNoticeText {
                Label(gapNotice, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color(.systemOrange).opacity(0.12))
                    )
                    .accessibilityIdentifier("spendAsk.card.gapNotice")
            }
        }
    }
}

// MARK: - Voucher Drill-Down Detail Sheet

struct SpendAskCitationDetailSheet: View {
    let citation: SpendAskCitation
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(citation.title)
                            .font(.title3.weight(.bold))
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("spendAsk.citationDetail.title")

                        Text(citation.formattedEffectiveAmount)
                            .font(.title2.weight(.bold).monospacedDigit())
                            .foregroundStyle(.indigo)
                            .accessibilityIdentifier("spendAsk.citationDetail.amount")

                        detailRow(label: "发生日期", value: citation.dayISO, id: "spendAsk.citationDetail.day")
                        detailRow(label: "分类", value: citation.category, id: "spendAsk.citationDetail.category")
                        detailRow(label: "计入口径", value: citation.reasonText, id: "spendAsk.citationDetail.reason")
                        detailRow(label: "原始金额", value: citation.formattedRawAmount, id: "spendAsk.citationDetail.rawAmount")
                        detailRow(label: "所属空间", value: citation.spaceName, id: "spendAsk.citationDetail.space")
                        if let evidenceRef = citation.evidenceRef {
                            detailRow(label: "原始凭证", value: evidenceRef, id: "spendAsk.citationDetail.evidenceRef")
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(Color(.secondarySystemGroupedBackground))
                    )

                    VStack(alignment: .leading, spacing: 6) {
                        Label("只读出处校验", systemImage: "checkmark.shield")
                            .font(.headline)
                        Text(citation.provenanceLine)
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("spendAsk.citationDetail.provenance")
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(Color(.secondarySystemGroupedBackground))
                    )
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("凭证出处")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        dismiss()
                    }
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityIdentifier("spendAsk.citationDetail.done")
                }
            }
        }
    }

    private func detailRow(label: String, value: String, id: String) -> some View {
        AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        } trailing: {
            Text(value)
                .font(.subheadline.weight(.medium).monospacedDigit())
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(id)
        }
    }
}

// MARK: - Custom Local Date Range Picker Sheet

private struct SpendAskCustomRangeSheet: View {
    let today: EventCalendarDay
    let timeZone: TimeZone
    let onConfirm: (EventCalendarDay, EventCalendarDay) -> Void
    let onCancel: () -> Void

    @State private var startDate: Date
    @State private var endDate: Date

    init(
        today: EventCalendarDay,
        timeZone: TimeZone,
        onConfirm: @escaping (EventCalendarDay, EventCalendarDay) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.today = today
        self.timeZone = timeZone
        self.onConfirm = onConfirm
        self.onCancel = onCancel
        let monday = today.addingDays(-(today.weekdayMondayFirst - 1))
        _startDate = State(initialValue: monday.pickerDate(in: timeZone) ?? Date())
        _endDate = State(initialValue: today.pickerDate(in: timeZone) ?? Date())
    }

    private var startDay: EventCalendarDay {
        EventCalendarDay(date: startDate, timeZone: timeZone)
    }

    private var endDay: EventCalendarDay {
        EventCalendarDay(date: endDate, timeZone: timeZone)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("选择当地日期范围（包含起止当天）") {
                    DatePicker("开始日期", selection: $startDate, displayedComponents: .date)
                        .accessibilityIdentifier("spendAsk.customRange.startDate")
                    DatePicker("结束日期", selection: $endDate, displayedComponents: .date)
                        .accessibilityIdentifier("spendAsk.customRange.endDate")
                }

                if endDay < startDay {
                    Text("结束日期不能早于开始日期")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            }
            .navigationTitle("自定义查询区间")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { onCancel() }
                        .accessibilityIdentifier("spendAsk.customRange.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("按此范围统计") {
                        onConfirm(startDay, endDay)
                    }
                    .disabled(endDay < startDay)
                    .accessibilityIdentifier("spendAsk.customRange.confirm")
                }
            }
        }
    }
}
