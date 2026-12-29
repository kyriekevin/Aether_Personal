import SwiftUI
import PersonalCore

struct ResearchBriefsScreen: View {
    @Bindable var viewModel: ResearchBriefsViewModel
    @Bindable var savedLinksViewModel: SavedLinksViewModel
    let placesViewModel: PlacesViewModel?

    @State private var openedBriefId: UUID?

    init(
        viewModel: ResearchBriefsViewModel,
        savedLinksViewModel: SavedLinksViewModel,
        placesViewModel: PlacesViewModel? = nil
    ) {
        self.viewModel = viewModel
        self.savedLinksViewModel = savedLinksViewModel
        self.placesViewModel = placesViewModel
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                headerCard

                if let error = viewModel.errorMessage {
                    SharedLinkErrorCard(message: error, accessibilityIdentifier: "briefs.error")
                }

                if let notice = viewModel.lastLinkOnlyExclusionNotice {
                    infoBanner(
                        message: notice,
                        systemImage: "exclamationmark.triangle.fill",
                        tint: .orange,
                        identifier: "briefs.linkOnlyExclusionNotice"
                    )
                }

                if let status = viewModel.statusBannerMessage {
                    infoBanner(
                        message: status,
                        systemImage: "checkmark.circle.fill",
                        tint: .indigo,
                        identifier: "briefs.statusBanner"
                    )
                }

                excerptSelectionCard
                briefsListSection
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("专题简报")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            _ = savedLinksViewModel.loadLinks()
            _ = viewModel.reload()
        }
        .navigationDestination(item: $openedBriefId) { briefId in
            ResearchBriefDetailScreen(
                viewModel: viewModel,
                savedLinksViewModel: savedLinksViewModel,
                briefId: briefId,
                placesViewModel: placesViewModel
            )
        }
    }

    // MARK: - Header & Rollback Switch

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("有引用的专题简报", systemImage: "text.book.closed")
                .font(.headline)
                .foregroundStyle(.primary)

            Text("只使用你勾选的收藏摘录生成简报，每段结论都能点回原摘录核对；仅有链接未取得正文时不会编造内容，来源更新后可重新生成并对比版本。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 4) {
                Toggle(
                    "启用简报生成",
                    isOn: Binding(
                        get: { viewModel.isBriefGenerationEnabled },
                        set: { viewModel.setBriefGenerationEnabled($0) }
                    )
                )
                .font(.subheadline.weight(.semibold))
                .tint(.indigo)
                .frame(minHeight: 44)
                .accessibilityIdentifier("briefs.generationToggle")

                if !viewModel.isBriefGenerationEnabled {
                    Text("已停用简报生成，原有收藏与已有简报均完整保留。")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("briefs.generationDisabledNotice")
                }
            }
        }
        .placeSectionCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("briefs.headerCard")
    }

    // MARK: - Selection & Generate

    private var excerptSelectionCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                Label("选择收藏摘录", systemImage: "checklist")
                    .font(.headline)
                    .foregroundStyle(.primary)
            } trailing: {
                Text("已选 \(viewModel.selectedLinkIds.count) 条")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.indigo)
                    .accessibilityIdentifier("briefs.selectedCount")
            }

            TextField("专题名称（选填，如：手冲咖啡研究）", text: $viewModel.topicDraft)
                .font(.body)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(minHeight: 44)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(.tertiarySystemGroupedBackground))
                )
                .accessibilityIdentifier("briefs.topicField")
                .accessibilityLabel("专题名称")

            if savedLinksViewModel.links.isEmpty {
                Text("当前没有收藏链接。请先在收藏页保存带有摘录的链接后再整理专题。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("briefs.noLinksNotice")
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(savedLinksViewModel.links.enumerated()), id: \.element.id) { index, link in
                        selectableLinkRow(link: link, index: index)
                    }
                }
            }

            Button {
                Task {
                    if let created = await viewModel.generateBrief(from: savedLinksViewModel.links) {
                        openedBriefId = created.id
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    if viewModel.isGenerating {
                        ProgressView()
                            .tint(.white)
                    } else {
                        Image(systemName: "sparkles")
                    }
                    Text(viewModel.isGenerating ? "正在整理并校验引用…" : "生成专题简报")
                        .font(.subheadline.weight(.semibold))
                }
                .frame(maxWidth: .infinity, minHeight: 44)
                .padding(.horizontal, 12)
            }
            .buttonStyle(.borderedProminent)
            .tint(.indigo)
            .disabled(viewModel.isGenerating || !viewModel.isBriefGenerationEnabled)
            .accessibilityIdentifier("briefs.generateButton")
            .accessibilityLabel("生成专题简报")
        }
        .placeSectionCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("briefs.selectionCard")
    }

    private func selectableLinkRow(link: SavedLink, index: Int) -> some View {
        let isSelected = viewModel.selectedLinkIds.contains(link.id)
        return Button {
            viewModel.toggleLinkSelection(link.id)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                    HStack(alignment: .center, spacing: 8) {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(isSelected ? Color.indigo : Color.secondary)
                        Text(link.sourceDisplayText)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } trailing: {
                    if link.isSendableForBrief {
                        Text("第 \(link.excerptVersion) 版摘录")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.indigo)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(Color.indigo.opacity(0.12))
                            )
                    } else {
                        Label("仅有链接", systemImage: "exclamationmark.triangle")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(Color.orange.opacity(0.14))
                            )
                    }
                }

                if link.isSendableForBrief {
                    Text(link.combinedExcerptText)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(ResearchBriefProtocol.linkOnlyNonFabricationNotice)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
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
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("briefs.selectLink.\(index)")
        .accessibilityLabel("\(link.sourceDisplayText)，\(isSelected ? "已选中" : "未选中")")
        .accessibilityValue(link.isSendableForBrief ? link.combinedExcerptText : ResearchBriefProtocol.linkOnlyNonFabricationNotice)
    }

    // MARK: - Existing Briefs List

    private var briefsListSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                Text("已生成的专题简报")
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
            } trailing: {
                Text("\(viewModel.briefs.count) 份")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("briefs.listCount")
            }

            if viewModel.briefs.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Label("还没有专题简报", systemImage: "doc.text")
                        .font(.subheadline.weight(.semibold))
                    Text("勾选上面的收藏摘录并点击「生成专题简报」，系统会逐段核对原文区间引用后再保存。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .placeSectionCard()
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("briefs.emptyList")
            } else {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(viewModel.briefs) { brief in
                        briefRowCard(brief)
                    }
                }
            }
        }
    }

    private func briefRowCard(_ brief: ResearchBrief) -> some View {
        let freshness = viewModel.freshness(for: brief, links: savedLinksViewModel.links)
        return NavigationLink {
            ResearchBriefDetailScreen(
                viewModel: viewModel,
                savedLinksViewModel: savedLinksViewModel,
                briefId: brief.id,
                placesViewModel: placesViewModel
            )
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                    Text(brief.title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                } trailing: {
                    Text("第 \(brief.currentVersionNumber) 版")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.indigo)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color.indigo.opacity(0.12))
                        )
                }

                if let latest = brief.latestVersion {
                    Text("共 \(latest.paragraphs.count) 段（有效 \(latest.activeParagraphCount) 段 · 来源 \(latest.sources.count) 条）")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                freshnessBadgeView(freshness)
            }
            .placeSectionCard(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("briefs.row")
        .accessibilityLabel("\(brief.title)，第 \(brief.currentVersionNumber) 版，\(freshness.badgeTitle)")
    }

    private func freshnessBadgeView(_ freshness: BriefSourceFreshnessStatus) -> some View {
        let icon: String
        let tint: Color
        switch freshness {
        case .upToDate:
            icon = "checkmark.seal"
            tint = .indigo
        case .stale, .staleAndRevoked:
            icon = "arrow.triangle.2.circlepath"
            tint = .orange
        case .hasRevokedSources:
            icon = "eye.slash"
            tint = .secondary
        }
        return Label(freshness.badgeTitle, systemImage: icon)
            .font(.caption.weight(.medium))
            .foregroundStyle(tint)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("briefs.row.freshness")
    }

    private func infoBanner(
        message: String,
        systemImage: String,
        tint: Color,
        identifier: String
    ) -> some View {
        Label(message, systemImage: systemImage)
            .font(.subheadline)
            .foregroundStyle(.primary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(tint.opacity(0.12))
            )
            .accessibilityIdentifier(identifier)
    }
}

// MARK: - Brief Detail, Citation Jump, Refresh & Version Comparison

struct ResearchBriefDetailScreen: View {
    private struct CitationJumpTarget: Identifiable, Hashable {
        let linkId: UUID
        let quotedSpan: String
        var id: String { "\(linkId.uuidString)-\(quotedSpan)" }
    }

    @Bindable var viewModel: ResearchBriefsViewModel
    @Bindable var savedLinksViewModel: SavedLinksViewModel
    let briefId: UUID
    let placesViewModel: PlacesViewModel?

    @State private var selectedVersionNumber: Int?
    @State private var isCompareExpanded = false
    @State private var isDiagnosticsExpanded = false
    @State private var jumpTarget: CitationJumpTarget?

    init(
        viewModel: ResearchBriefsViewModel,
        savedLinksViewModel: SavedLinksViewModel,
        briefId: UUID,
        placesViewModel: PlacesViewModel? = nil
    ) {
        self.viewModel = viewModel
        self.savedLinksViewModel = savedLinksViewModel
        self.briefId = briefId
        self.placesViewModel = placesViewModel
    }

    private var brief: ResearchBrief? {
        viewModel.brief(id: briefId)
    }

    private var displayedVersion: ResearchBriefVersion? {
        guard let brief else { return nil }
        if let selectedVersionNumber, let v = brief.version(number: selectedVersionNumber) {
            return v
        }
        return brief.latestVersion
    }

    var body: some View {
        ScrollView {
            if let brief, let version = displayedVersion {
                let freshness = viewModel.freshness(for: brief, links: savedLinksViewModel.links)
                VStack(alignment: .leading, spacing: 12) {
                    if let error = viewModel.errorMessage {
                        SharedLinkErrorCard(message: error, accessibilityIdentifier: "briefDetail.error")
                    }

                    if let status = viewModel.statusBannerMessage {
                        Label(status, systemImage: "checkmark.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(Color.indigo.opacity(0.10))
                            )
                            .accessibilityIdentifier("briefDetail.statusBanner")
                    }

                    headerSummaryCard(brief: brief, version: version, freshness: freshness)

                    if freshness.isStale {
                        staleRefreshCard(brief: brief, freshness: freshness)
                    }

                    if freshness.hasRevoked {
                        revokedNoticeCard
                    }

                    if !version.excludedLinkOnlyItems.isEmpty {
                        linkOnlyExclusionCard(version.excludedLinkOnlyItems)
                    }

                    if brief.versions.count >= 2 {
                        versionSwitcherAndCompareCard(brief: brief)
                    }

                    paragraphsSection(version: version)

                    diagnosticsCard(version: version)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            } else {
                Text("未找到这份专题简报")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .padding(16)
                    .accessibilityIdentifier("briefDetail.notFound")
            }
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle(brief?.title ?? "简报详情")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            _ = savedLinksViewModel.loadLinks()
            _ = viewModel.reload()
            if selectedVersionNumber == nil {
                selectedVersionNumber = brief?.currentVersionNumber
            }
        }
        .navigationDestination(item: $jumpTarget) { target in
            SavedLinkDetailScreen(
                viewModel: savedLinksViewModel,
                linkId: target.linkId,
                placesViewModel: placesViewModel,
                highlightedQuote: target.quotedSpan
            )
        }
    }

    private func headerSummaryCard(
        brief: ResearchBrief,
        version: ResearchBriefVersion,
        freshness: BriefSourceFreshnessStatus
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                Text(brief.title)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("briefDetail.title")
            } trailing: {
                Text("第 \(version.versionNumber) 版 / 共 \(brief.versions.count) 版")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.indigo)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color.indigo.opacity(0.12))
                    )
                    .accessibilityIdentifier("briefDetail.versionBadge")
            }

            Text("每条引用都已按原摘录精确区间核对，点击下方引用即可跳回原收藏摘录。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Label(freshness.badgeTitle, systemImage: freshness.isStale ? "arrow.triangle.2.circlepath" : "checkmark.seal")
                .font(.caption.weight(.medium))
                .foregroundStyle(freshness.isStale ? .orange : .indigo)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("briefDetail.freshnessLabel")
        }
        .placeSectionCard()
    }

    private func staleRefreshCard(
        brief: ResearchBrief,
        freshness: BriefSourceFreshnessStatus
    ) -> some View {
        let changedNames: String
        switch freshness {
        case .stale(_, let titles), .staleAndRevoked(_, let titles, _):
            changedNames = titles.joined(separator: "、")
        default:
            changedNames = ""
        }
        return VStack(alignment: .leading, spacing: 10) {
            Label(ResearchBriefProtocol.staleSourceNotice, systemImage: "arrow.triangle.2.circlepath")
                .font(.headline)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("briefDetail.staleBanner")

            if !changedNames.isEmpty {
                Text("已变更的收藏来源：\(changedNames)。重新生成会保留第 \(brief.currentVersionNumber) 版供对比。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button {
                Task {
                    if let updated = await viewModel.refreshBrief(
                        id: brief.id,
                        from: savedLinksViewModel.links
                    ) {
                        selectedVersionNumber = updated.currentVersionNumber
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    if viewModel.isGenerating {
                        ProgressView()
                            .tint(.white)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                    Text(viewModel.isGenerating ? "正在重新生成新版…" : "重新生成新版")
                        .font(.subheadline.weight(.semibold))
                }
                .frame(maxWidth: .infinity, minHeight: 44)
                .padding(.horizontal, 12)
            }
            .buttonStyle(.borderedProminent)
            .tint(.indigo)
            .disabled(viewModel.isGenerating || !viewModel.isBriefGenerationEnabled)
            .accessibilityIdentifier("briefDetail.refreshButton")
        }
        .placeSectionCard()
    }

    private var revokedNoticeCard: some View {
        Label("部分关联收藏已删除，相关段落与引用已立即隐去且不再显示原摘录内容。", systemImage: "eye.slash")
            .font(.subheadline)
            .foregroundStyle(.primary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.secondary.opacity(0.14))
            )
            .accessibilityIdentifier("briefDetail.revokedBanner")
    }

    private func linkOnlyExclusionCard(_ excluded: [BriefLinkOnlyExclusion]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("已跳过 \(excluded.count) 条仅有链接的收藏", systemImage: "exclamationmark.triangle")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.orange)
            Text(ResearchBriefProtocol.linkOnlyNonFabricationNotice)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .placeSectionCard()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("briefDetail.linkOnlyNotice")
    }

    private func versionSwitcherAndCompareCard(brief: ResearchBrief) -> some View {
        let olderNumber = max(1, brief.currentVersionNumber - 1)
        let newerNumber = brief.currentVersionNumber
        let comparison = viewModel.compareVersions(
            for: brief,
            olderVersionNumber: olderNumber,
            newerVersionNumber: newerNumber
        )

        return VStack(alignment: .leading, spacing: 10) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 6) {
                Label("版本切换与对比", systemImage: "clock.arrow.circlepath")
                    .font(.headline)
                    .foregroundStyle(.primary)
            } trailing: {
                Button {
                    isCompareExpanded.toggle()
                } label: {
                    Text(isCompareExpanded ? "收起对比" : "对比第 \(olderNumber) 版与第 \(newerNumber) 版")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 10)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.bordered)
                .tint(.indigo)
                .frame(minWidth: 44, minHeight: 44)
                .accessibilityIdentifier("briefDetail.compareButton")
            }

            WrappingRowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                ForEach(brief.versions) { v in
                    let isSelected = (displayedVersion?.versionNumber == v.versionNumber)
                    Button {
                        selectedVersionNumber = v.versionNumber
                    } label: {
                        Text("第 \(v.versionNumber) 版")
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .foregroundStyle(isSelected ? .white : .indigo)
                            .padding(.horizontal, 12)
                            .frame(minWidth: 44, minHeight: 44)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(isSelected ? Color.indigo : Color.indigo.opacity(0.12))
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("briefDetail.versionTab.\(v.versionNumber)")
                }
            }

            if isCompareExpanded, let comparison {
                Divider()
                VStack(alignment: .leading, spacing: 10) {
                    Text("来源版本变化（第 \(comparison.olderVersionNumber) 版 → 第 \(comparison.newerVersionNumber) 版）")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .accessibilityIdentifier("briefDetail.compareHeader")

                    ForEach(comparison.sourceDiffs) { sDiff in
                        AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 2) {
                            Text(sDiff.sourceTitle)
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.primary)
                        } trailing: {
                            Text(sDiff.changeSummary)
                                .font(.footnote.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }

                    Divider()

                    Text("段落对比（共 \(comparison.changedParagraphCount) 处变化）")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)

                    ForEach(comparison.paragraphDiffs) { pDiff in
                        VStack(alignment: .leading, spacing: 6) {
                            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 2) {
                                Text("第 \(pDiff.index + 1) 段")
                                    .font(.caption.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(.secondary)
                            } trailing: {
                                Text(pDiff.kind.displayTitle)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(pDiff.kind == .unchanged ? Color.secondary : Color.indigo)
                            }

                            if let oldBody = pDiff.olderBody {
                                Text("第 \(comparison.olderVersionNumber) 版：\(oldBody)")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            if let newBody = pDiff.newerBody {
                                Text("第 \(comparison.newerVersionNumber) 版：\(newBody)")
                                    .font(.footnote)
                                    .foregroundStyle(.primary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color(.tertiarySystemGroupedBackground))
                        )
                        .accessibilityIdentifier("briefDetail.compareDiff.\(pDiff.index)")
                    }
                }
            }
        }
        .placeSectionCard()
    }

    private func paragraphsSection(version: ResearchBriefVersion) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                Text("简报正文与原文引用")
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
            } trailing: {
                Text("\(version.paragraphs.count) 段")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("briefDetail.paragraphCount")
            }

            ForEach(version.paragraphs) { paragraph in
                paragraphCard(paragraph)
            }
        }
    }

    private func paragraphCard(_ paragraph: ResearchBriefParagraph) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if paragraph.isHiddenRevoked {
                Label(ResearchBriefProtocol.hiddenRevokedParagraphNotice, systemImage: "eye.slash")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("briefDetail.paragraph.hidden")
            } else {
                Text(paragraph.bodyText)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("briefDetail.paragraph.body")

                VStack(alignment: .leading, spacing: 8) {
                    ForEach(paragraph.visibleCitations) { citation in
                        Button {
                            if let linkId = citation.savedLinkId {
                                jumpTarget = CitationJumpTarget(
                                    linkId: linkId,
                                    quotedSpan: citation.quotedSpan
                                )
                            }
                        } label: {
                            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("[\(citation.citationIndex + 1)] \(citation.sourceTitle)（第 \(citation.sourceVersion) 版）")
                                        .font(.caption.weight(.semibold).monospacedDigit())
                                        .foregroundStyle(.indigo)
                                    Text("「\(citation.quotedSpan)」")
                                        .font(.footnote)
                                        .foregroundStyle(.primary)
                                        .multilineTextAlignment(.leading)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            } trailing: {
                                Label("回查原文", systemImage: "arrow.up.right.square")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.indigo)
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(Color.indigo.opacity(0.08))
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("briefDetail.citationButton")
                        .accessibilityLabel("回查引用：\(citation.sourceTitle)，\(citation.quotedSpan)")
                    }
                }
            }
        }
        .placeSectionCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("briefDetail.paragraphCard.\(paragraph.paragraphIndex)")
    }

    private func diagnosticsCard(version: ResearchBriefVersion) -> some View {
        DisclosureGroup(
            "技术诊断与来源版本摘要",
            isExpanded: $isDiagnosticsExpanded
        ) {
            VStack(alignment: .leading, spacing: 6) {
                Text("版本：第 \(version.versionNumber) 版")
                    .font(.caption.monospacedDigit())
                Text("生成通道：\(version.channelVersion)")
                    .font(.caption)
                Text("请求编号：\(version.requestId)")
                    .font(.caption.monospacedDigit())
                if let payload = viewModel.lastSanitizedRequestJSON {
                    Text(payload)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("briefDetail.diagnosticsPayload")
                }
            }
            .padding(.top, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.subheadline.weight(.medium))
        .tint(.indigo)
        .placeSectionCard(minHeight: 44)
        .accessibilityIdentifier("briefDetail.diagnosticsDisclosure")
    }
}
