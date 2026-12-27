import SwiftUI
import PersonalCore

struct SpendScreen: View {
    @Bindable var viewModel: SpendViewModel
    @State private var linkingCandidate: SpendLocalCandidate?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(viewModel: SpendViewModel) {
        self.viewModel = viewModel
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                coverageCard

                if let error = viewModel.errorMessage {
                    messageBanner(text: error, isError: true)
                }
                if let notice = viewModel.noticeMessage {
                    messageBanner(text: notice, isError: false)
                }

                filterSection
                currencySummariesSection
                candidatesSection
                anomaliesSection
                budgetRollupsSection
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("支付核对")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            _ = viewModel.reload()
        }
        .sheet(item: $linkingCandidate) { candidate in
            SpendCandidateLinkSheet(
                candidate: candidate,
                sourceRows: viewModel.linkableSourceRows(for: candidate),
                onSelect: { row in
                    _ = viewModel.linkCandidate(candidate.id, to: row)
                    linkingCandidate = nil
                },
                onCancel: {
                    linkingCandidate = nil
                }
            )
        }
    }

    // MARK: - Sections

    private var coverageCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("覆盖范围与只读口径", systemImage: "calendar.badge.clock")
                .font(.headline)
                .foregroundStyle(.primary)
            Text(viewModel.snapshot.coverage.disclosureText)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("spend.coverage.range")
            Text(viewModel.snapshot.coverage.incrementalBoundaryText)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("spend.coverage.boundary")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("spend.coverage.card")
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
            .accessibilityIdentifier(isError ? "spend.error" : "spend.notice")

            Button("知道了") {
                viewModel.dismissMessages()
            }
            .font(.footnote.weight(.semibold))
            .frame(minWidth: 72, minHeight: 44, alignment: .leading)
            .accessibilityIdentifier(isError ? "spend.error.dismiss" : "spend.notice.dismiss")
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

    private var filterSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("筛选状态")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)

            WrappingRowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                ForEach(SpendStatusFilter.allCases) { status in
                    let selected = viewModel.filter.status == status
                    filterChip(
                        title: status.title,
                        systemImage: status.systemImage,
                        isSelected: selected,
                        identifier: "spend.filter.status.\(status.rawValue)"
                    ) {
                        viewModel.setStatusFilter(status)
                    }
                }
            }

            if viewModel.snapshot.availableCurrencies.count > 1 {
                Text("按币种（绝不混币相加）")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                WrappingRowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                    filterChip(
                        title: "全部币种",
                        systemImage: "banknote",
                        isSelected: viewModel.filter.currency == nil,
                        identifier: "spend.filter.currency.all"
                    ) {
                        viewModel.setCurrencyFilter(nil)
                    }
                    ForEach(viewModel.snapshot.availableCurrencies, id: \.self) { code in
                        filterChip(
                            title: code,
                            systemImage: "dollarsign.circle",
                            isSelected: viewModel.filter.currency == code,
                            identifier: "spend.filter.currency.\(code)"
                        ) {
                            viewModel.setCurrencyFilter(code)
                        }
                    }
                }
            }

            if !viewModel.snapshot.availableCategories.isEmpty {
                Text("按原分类")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                WrappingRowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                    filterChip(
                        title: "全部分类",
                        systemImage: "tag",
                        isSelected: viewModel.filter.category == nil,
                        identifier: "spend.filter.category.all"
                    ) {
                        viewModel.setCategoryFilter(nil)
                    }
                    ForEach(viewModel.snapshot.availableCategories, id: \.self) { category in
                        filterChip(
                            title: category,
                            systemImage: "tag.fill",
                            isSelected: viewModel.filter.category == category,
                            identifier: "spend.filter.category.\(category)"
                        ) {
                            viewModel.setCategoryFilter(category)
                        }
                    }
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
        .accessibilityIdentifier("spend.filter.section")
    }

    private func filterChip(
        title: String,
        systemImage: String,
        isSelected: Bool,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: isSelected ? "checkmark.circle.fill" : systemImage)
                .font(.subheadline.weight(isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(minHeight: 44)
                .background(
                    Capsule(style: .continuous)
                        .fill(isSelected ? Color.indigo : Color(.tertiarySystemGroupedBackground))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(
                            isSelected ? Color.indigo : Color(.separator).opacity(0.4),
                            lineWidth: 1
                        )
                )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityValue(isSelected ? "已选" : "未选")
    }

    @ViewBuilder
    private var currencySummariesSection: some View {
        if viewModel.snapshot.currencySummaries.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Label("暂无匹配的消费记录", systemImage: "tray")
                    .font(.headline)
                Text("在空间页导入只读消费空间包，或切换上方筛选条件查看明细。")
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
            .accessibilityIdentifier("spend.emptyState")
        } else {
            ForEach(viewModel.snapshot.currencySummaries) { summary in
                currencySummaryCard(summary)
            }
        }
    }

    private func currencySummaryCard(_ summary: SpendCurrencySummary) -> some View {
        let isExpanded = viewModel.isCurrencyExpanded(summary.currency)
        return VStack(alignment: .leading, spacing: 12) {
            Button {
                viewModel.toggleCurrencyExpanded(summary.currency)
            } label: {
                VStack(alignment: .leading, spacing: 8) {
                    AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                        Text(summary.displayName)
                            .font(.headline)
                            .foregroundStyle(.primary)
                            .accessibilityIdentifier("spend.currency.name.\(summary.currency)")
                    } trailing: {
                        Label(
                            isExpanded ? "收起明细" : "展开 \(summary.rows.count) 笔明细",
                            systemImage: isExpanded ? "chevron.up" : "chevron.down"
                        )
                        .font(.footnote.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.indigo)
                    }

                    Text(summary.formattedEffectiveActual)
                        .font(.title2.weight(.bold).monospacedDigit())
                        .foregroundStyle(.primary)
                        .accessibilityIdentifier("spend.currency.total.\(summary.currency)")

                    Text("计入 \(summary.includedRowCount) 笔 · 已关联候选 \(summary.linkedRowCount) 笔 · 需核对 \(summary.anomalyRowCount) 笔 · 排除 \(summary.excludedRowCount) 笔")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("spend.currency.stats.\(summary.currency)")

                    if summary.unlinkedCandidateCount > 0 {
                        Text("待核对本机候选 \(summary.unlinkedCandidateCount) 笔（\(summary.formattedUnlinkedCandidates)，未计入上方实际合计）")
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(.indigo)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("spend.currency.unlinked.\(summary.currency)")
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("spend.currency.toggle.\(summary.currency)")
            .accessibilityValue(isExpanded ? "已展开" : "已收起")
            .accessibilityHint("轻点展开或收起该币种逐笔来源明细与纳入理由")

            if isExpanded {
                Divider()
                if summary.rows.isEmpty {
                    Text("该币种当前筛选条件下无来源明细")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(summary.rows) { row in
                            auditRowView(row)
                            if row.id != summary.rows.last?.id {
                                Divider()
                            }
                        }
                    }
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
        .accessibilityIdentifier("spend.currency.card.\(summary.currency)")
    }

    private func auditRowView(_ row: SpendAuditRow) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            AdaptiveRow(horizontalAlignment: .firstTextBaseline, horizontalSpacing: 8, verticalSpacing: 4) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("分类：\(row.category)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } trailing: {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(row.formattedRawAmount)
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(row.isIncludedInActual ? .primary : .secondary)
                    if !row.isIncludedInActual {
                        Text("不计入实际")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Label(row.reasonText, systemImage: iconName(for: row))
                .font(.footnote.weight(.medium))
                .foregroundStyle(row.isNeedsReview ? Color(.systemOrange) : (row.isIncludedInActual ? Color.indigo : Color.secondary))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("spend.audit.reason.\(row.entryId)")

            if let linkedSummary = row.linkedCandidateSummary {
                Label("已关联本机候选：\(linkedSummary)（不重复加总）", systemImage: "link.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.indigo)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("spend.audit.linkedBadge.\(row.entryId)")
            }

            Text(row.provenanceLine)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("spend.audit.provenance.\(row.entryId)")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 2)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("spend.audit.row.\(row.entryId)")
    }

    private func iconName(for row: SpendAuditRow) -> String {
        switch row.classification {
        case .includedActual:
            return row.linkedCandidateId != nil ? "link.circle.fill" : "checkmark.circle.fill"
        case .reimbursementDeltaIncluded, .reimbursementRefundIncluded:
            return "arrow.left.arrow.right.circle.fill"
        case .reimbursableOriginalExcluded:
            return "minus.circle.fill"
        case .needsReviewAnomaly:
            return "exclamationmark.triangle.fill"
        case .excludedNonActual:
            return "slash.circle.fill"
        }
    }

    private var candidatesSection: some View {
        let unlinked = viewModel.snapshot.unlinkedCandidates
        let linked = viewModel.snapshot.linkedCandidates

        return VStack(alignment: .leading, spacing: 10) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                Label("本机支出候选", systemImage: "doc.text.magnifyingglass")
                    .font(.headline)
            } trailing: {
                Text("待关联 \(unlinked.count) · 已关联 \(linked.count)")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("spend.candidates.counts")
            }

            Text("本机候选仅待核对，不计入正式账本；手动 1 对 1 关联来源支出后不重复加总，取消关联或撤回均不改动原账源。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if unlinked.isEmpty && linked.isEmpty {
                Text("暂无已确认的本机支出候选")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("spend.candidates.empty")
            }

            ForEach(unlinked) { candidate in
                VStack(alignment: .leading, spacing: 8) {
                    AdaptiveRow(horizontalAlignment: .firstTextBaseline, horizontalSpacing: 8, verticalSpacing: 4) {
                        Text(candidate.entrySummary)
                            .font(.subheadline.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                    } trailing: {
                        Text(candidate.formattedAmount)
                            .font(.subheadline.weight(.bold).monospacedDigit())
                    }

                    if candidate.isBrokenLink {
                        Label("原关联来源条目已不可用，请重新手动选择", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(Color(.systemOrange))
                    }

                    Button {
                        linkingCandidate = candidate
                    } label: {
                        Label("关联到来源支出", systemImage: "link.badge.plus")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.indigo)
                    .disabled(viewModel.linkableSourceRows(for: candidate).isEmpty)
                    .accessibilityIdentifier("spend.candidate.linkButton")
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(.tertiarySystemGroupedBackground))
                )
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("spend.candidate.unlinkedCard")
            }

            ForEach(linked) { candidate in
                VStack(alignment: .leading, spacing: 8) {
                    AdaptiveRow(horizontalAlignment: .firstTextBaseline, horizontalSpacing: 8, verticalSpacing: 4) {
                        Text(candidate.entrySummary)
                            .font(.subheadline.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                    } trailing: {
                        Text(candidate.formattedAmount)
                            .font(.subheadline.weight(.bold).monospacedDigit())
                    }

                    Label(
                        "已关联到「\(candidate.linkedSourceTitle ?? "来源支出")」（\(candidate.activeLink?.sourceEntryId ?? "")）· 不重复加总",
                        systemImage: "link.circle.fill"
                    )
                    .font(.footnote)
                    .foregroundStyle(.indigo)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("spend.candidate.linkedSummary")

                    Button(role: .destructive) {
                        _ = viewModel.detachCandidate(candidate.id)
                    } label: {
                        Label("取消关联", systemImage: "link.badge.minus")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("spend.candidate.detachButton")
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.indigo.opacity(0.08))
                )
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("spend.candidate.linkedCard")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("spend.candidates.section")
    }

    private var anomaliesSection: some View {
        let anomalies = viewModel.snapshot.anomalies
        return VStack(alignment: .leading, spacing: 10) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                Label("需核对异常", systemImage: "exclamationmark.triangle")
                    .font(.headline)
            } trailing: {
                Text("\(anomalies.count) 项")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(anomalies.isEmpty ? Color.secondary : Color(.systemOrange))
                    .accessibilityIdentifier("spend.anomalies.count")
            }

            if anomalies.isEmpty {
                Text("当前没有未知报销标签、跨天缺原单或缺凭证异常。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("spend.anomalies.empty")
            } else {
                ForEach(anomalies) { anomaly in
                    VStack(alignment: .leading, spacing: 4) {
                        AdaptiveRow(horizontalAlignment: .firstTextBaseline, horizontalSpacing: 8, verticalSpacing: 2) {
                            Label(anomaly.title, systemImage: "exclamationmark.triangle.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                        } trailing: {
                            if let cents = anomaly.amountCents, let code = anomaly.currency {
                                Text(SpendMoney.format(cents: cents, currency: code))
                                    .font(.subheadline.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Text(anomaly.detail)
                            .font(.footnote)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(anomaly.provenanceLine)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color(.systemOrange).opacity(0.12))
                    )
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("spend.anomaly.row")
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
        .accessibilityIdentifier("spend.anomalies.section")
    }

    private var budgetRollupsSection: some View {
        let rollups = viewModel.snapshot.budgetRollups
        return VStack(alignment: .leading, spacing: 10) {
            Label("预算参考汇总（仅比较，不叠加）", systemImage: "chart.bar.doc.horizontal")
                .font(.headline)

            Text("以下为来源自带的分类预算 rollup，仅作参考对照，绝不加总进上方有效实际支出。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if rollups.isEmpty {
                Text("当前已导入空间未包含分类预算汇总条目。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("spend.budget.empty")
            } else {
                ForEach(rollups) { rollup in
                    VStack(alignment: .leading, spacing: 4) {
                        AdaptiveRow(horizontalAlignment: .firstTextBaseline, horizontalSpacing: 8, verticalSpacing: 2) {
                            Text("\(rollup.title) · \(rollup.category)")
                                .font(.subheadline.weight(.semibold))
                        } trailing: {
                            Text("已用 \(rollup.formattedSpent)")
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                        }
                        HStack(spacing: 12) {
                            if let limitText = rollup.formattedLimit {
                                Text("预算上限 \(limitText)")
                            }
                            if let txCount = rollup.txCount {
                                Text("共 \(txCount) 笔")
                            }
                            if let period = rollup.period {
                                Text("周期 \(period)")
                            }
                        }
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color(.tertiarySystemGroupedBackground))
                    )
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("spend.budget.row.\(rollup.entryId)")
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
        .accessibilityIdentifier("spend.budget.section")
    }

    // MARK: - Single Action Path for Release Perf Harness

    @MainActor
    @discardableResult
    func performFilterAndSummarize(
        currency: String? = nil,
        category: String? = nil,
        status: SpendStatusFilter = .all
    ) -> SpendReconciliationSnapshot {
        _ = viewModel.reload(
            applying: SpendFilterCriteria(
                currency: currency,
                category: category,
                status: status
            )
        )
        return viewModel.snapshot
    }
}

// MARK: - Manual 1-to-1 Source Picker Sheet

private struct SpendCandidateLinkSheet: View {
    let candidate: SpendLocalCandidate
    let sourceRows: [SpendAuditRow]
    let onSelect: (SpendAuditRow) -> Void
    let onCancel: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("待关联候选：\(candidate.entrySummary)")
                            .font(.headline)
                        Text("金额 \(candidate.formattedAmount) · 请按来源 ID 与明细手动确认 1 对 1 关联（不会按金额自动合并）")
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(Color(.secondarySystemGroupedBackground))
                    )

                    ForEach(sourceRows) { row in
                        VStack(alignment: .leading, spacing: 8) {
                            AdaptiveRow(horizontalAlignment: .firstTextBaseline, horizontalSpacing: 8, verticalSpacing: 4) {
                                Text(row.title)
                                    .font(.subheadline.weight(.semibold))
                            } trailing: {
                                Text(row.formattedRawAmount)
                                    .font(.subheadline.weight(.bold).monospacedDigit())
                            }
                            Text(row.provenanceLine)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)

                            Button {
                                onSelect(row)
                            } label: {
                                Label("关联此来源条目", systemImage: "checkmark.circle.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity, minHeight: 44)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.indigo)
                            .accessibilityIdentifier("spend.linkPicker.row.\(row.entryId)")
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(Color(.secondarySystemGroupedBackground))
                        )
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("选择来源支出")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        onCancel()
                    }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("spend.linkPicker.cancel")
                }
            }
        }
    }
}
