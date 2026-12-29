import SwiftUI
import PersonalCore

struct PreferenceMemoryScreen: View {
    @Bindable var viewModel: PreferenceMemoryViewModel
    let timelineViewModel: TimelineViewModel?
    let noteParseViewModel: NoteParseViewModel?
    let matterViewModel: MatterViewModel?
    let stageReviewViewModel: StageReviewViewModel?

    @State private var isManualAddPresented = false
    @State private var editingPreference: PersonalPreference?
    @State private var pendingForgetPreference: PersonalPreference?
    @State private var pendingScopeOverrides: [UUID: PreferenceScope] = [:]
    @State private var openedSourceEntryId: UUID?
    @State private var pendingVisibleLimit: Int = 20
    @State private var approvedVisibleLimit: Int = 20

    init(
        viewModel: PreferenceMemoryViewModel,
        timelineViewModel: TimelineViewModel? = nil,
        noteParseViewModel: NoteParseViewModel? = nil,
        matterViewModel: MatterViewModel? = nil,
        stageReviewViewModel: StageReviewViewModel? = nil
    ) {
        self.viewModel = viewModel
        self.timelineViewModel = timelineViewModel
        self.noteParseViewModel = noteParseViewModel
        self.matterViewModel = matterViewModel
        self.stageReviewViewModel = stageReviewViewModel
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                headerCard

                if let error = viewModel.errorMessage {
                    errorBanner(message: error)
                }

                if let status = viewModel.statusBannerMessage {
                    statusBanner(message: status)
                }

                PreferenceScopeQuickSummaryCard(viewModel: viewModel)

                if !viewModel.pendingPreferences.isEmpty {
                    pendingSection
                }

                approvedSection
                PreferenceDiffAndRetrySection(viewModel: viewModel)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("个人偏好")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            _ = viewModel.reload()
        }
        .sheet(isPresented: $isManualAddPresented) {
            PreferenceManualAddSheet(
                today: viewModel.today,
                timeZone: viewModel.timeZone,
                onCancel: { isManualAddPresented = false },
                onSave: { valueText, scope, expiresOnDay in
                    if viewModel.proposeManualCandidate(
                        valueText: valueText,
                        scope: scope,
                        expiresOnDay: expiresOnDay
                    ) != nil {
                        isManualAddPresented = false
                    }
                }
            )
        }
        .sheet(item: $editingPreference) { pref in
            PreferenceEditorSheet(
                preference: pref,
                today: viewModel.today,
                timeZone: viewModel.timeZone,
                onCancel: { editingPreference = nil },
                onSave: { newValue, newScope, newExpiry in
                    if viewModel.updatePreference(
                        id: pref.id,
                        valueText: newValue,
                        scope: newScope,
                        expiresOnDay: newExpiry
                    ) != nil {
                        editingPreference = nil
                    }
                }
            )
        }
        .alert(
            "忘记这条偏好？",
            isPresented: Binding(
                get: { pendingForgetPreference != nil },
                set: { presented in
                    if !presented { pendingForgetPreference = nil }
                }
            ),
            presenting: pendingForgetPreference
        ) { pref in
            Button("取消", role: .cancel) {
                pendingForgetPreference = nil
            }
            Button("确认忘记", role: .destructive) {
                _ = viewModel.forgetPreference(id: pref.id)
                pendingForgetPreference = nil
            }
            .accessibilityIdentifier("memory.forgetConfirmButton")
        } message: { pref in
            Text("将立即停止使用「\(pref.valueText)」，清空相关缓存与索引，并不再从旧随手记自动恢复；你的原始笔记会继续完整保留。")
        }
        .navigationDestination(item: $openedSourceEntryId) { entryId in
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
    }

    // MARK: - Header & Banners

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("按范围生效的个人偏好", systemImage: "person.text.rectangle")
                .font(.headline)
                .foregroundStyle(.primary)

            Text("只有你明确确认后的偏好，才会在对应范围的建议里使用。修改会留下记录，忘记后立即清空缓存与索引，原文仍独立保留。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 4) {
                Toggle(
                    "在建议中按范围注入偏好",
                    isOn: Binding(
                        get: { viewModel.isPreferenceInjectionEnabled },
                        set: { viewModel.setPreferenceInjectionEnabled($0) }
                    )
                )
                .font(.subheadline.weight(.semibold))
                .tint(.indigo)
                .frame(minHeight: 44)
                .accessibilityIdentifier("memory.injectionToggle")

                if !viewModel.isPreferenceInjectionEnabled {
                    Text("已关闭偏好注入（回退模式）：所有请求均不携带个人偏好，已有偏好与原文均保留。")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("memory.injectionPausedNotice")
                }
            }

            AdaptiveRow(horizontalSpacing: 10, verticalSpacing: 8) {
                Button {
                    _ = viewModel.scanAllNotesForCandidates()
                } label: {
                    Label("从随手记查找候选", systemImage: "magnifyingglass")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .padding(.horizontal, 10)
                }
                .buttonStyle(.borderedProminent)
                .tint(.indigo)
                .accessibilityIdentifier("memory.scanNotesButton")
            } trailing: {
                Button {
                    isManualAddPresented = true
                } label: {
                    Label("手动添加偏好", systemImage: "plus.circle")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .padding(.horizontal, 10)
                }
                .buttonStyle(.bordered)
                .tint(.indigo)
                .accessibilityIdentifier("memory.addManualButton")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("memory.headerCard")
    }

    private func statusBanner(message: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(message, systemImage: "info.circle.fill")
                .font(.subheadline)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("memory.statusBanner")

            if let sourceId = viewModel.lastForgottenSourceEntryId, timelineViewModel != nil {
                Button {
                    openedSourceEntryId = sourceId
                } label: {
                    Label("查看原文（原文未被删除）", systemImage: "doc.text")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .padding(.horizontal, 12)
                }
                .buttonStyle(.bordered)
                .tint(.indigo)
                .accessibilityIdentifier("memory.viewForgottenSourceButton")
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.indigo.opacity(0.10))
        )
    }

    private func errorBanner(message: String) -> some View {
        Label(message, systemImage: "exclamationmark.triangle.fill")
            .font(.subheadline)
            .foregroundStyle(.primary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(.systemOrange).opacity(0.14))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color(.systemOrange).opacity(0.4), lineWidth: 1)
            )
            .accessibilityIdentifier("memory.errorBanner")
    }

    // MARK: - Pending Candidates Section

    private var pendingSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                Label("待确认候选", systemImage: "clock")
                    .font(.headline)
                    .foregroundStyle(.primary)
            } trailing: {
                Text("\(viewModel.pendingPreferences.count) 条")
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.indigo)
            }

            Text("以下候选尚未确认，不会进入任何建议请求。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(viewModel.pendingPreferences.prefix(pendingVisibleLimit)) { pref in
                    pendingCandidateCard(pref)
                }
                if viewModel.pendingPreferences.count > pendingVisibleLimit {
                    AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 6) {
                        Text("待确认共 \(viewModel.pendingPreferences.count) 条，当前展示前 \(pendingVisibleLimit) 条。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } trailing: {
                        Button("显示全部") {
                            pendingVisibleLimit = viewModel.pendingPreferences.count
                        }
                        .font(.caption.weight(.semibold))
                        .frame(minWidth: 72, minHeight: 44)
                        .buttonStyle(.bordered)
                        .tint(.indigo)
                        .accessibilityIdentifier("memory.pending.showAllButton")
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
        .accessibilityIdentifier("memory.pendingSection")
    }

    private func pendingCandidateCard(_ pref: PersonalPreference) -> some View {
        let chosenScope = pendingScopeOverrides[pref.id] ?? pref.scope

        return VStack(alignment: .leading, spacing: 10) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                Text(pref.valueText)
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("memory.pending.value")
            } trailing: {
                Label("待确认", systemImage: "clock")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.orange.opacity(0.14)))
            }

            sourceBlock(pref: pref, identifierPrefix: "memory.pending")

            VStack(alignment: .leading, spacing: 6) {
                Text("选择适用范围（仅该范围可用）")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                WrappingRowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                    ForEach(PreferenceScope.allCases) { scope in
                        SelectablePillButton(
                            title: scope.displayTitle,
                            systemImage: scope.systemImage,
                            isSelected: chosenScope == scope,
                            accessibilityIdentifier: "memory.pending.scope.\(scope.rawValue)"
                        ) {
                            pendingScopeOverrides[pref.id] = scope
                        }
                    }
                }
            }

            AdaptiveRow(horizontalSpacing: 10, verticalSpacing: 8) {
                Button {
                    _ = viewModel.approvePreference(
                        id: pref.id,
                        scope: chosenScope,
                        valueText: pref.valueText,
                        expiresOnDay: pref.expiresOnDay
                    )
                    pendingScopeOverrides[pref.id] = nil
                } label: {
                    Label("确认生效", systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .padding(.horizontal, 10)
                }
                .buttonStyle(.borderedProminent)
                .tint(.indigo)
                .accessibilityIdentifier("memory.approveButton")
            } trailing: {
                Button(role: .destructive) {
                    pendingForgetPreference = pref
                } label: {
                    Label("放弃并忘记", systemImage: "trash")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .padding(.horizontal, 10)
                }
                .buttonStyle(.bordered)
                .tint(.red)
                .accessibilityIdentifier("memory.discardButton")
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(.tertiarySystemGroupedBackground))
        )
    }

    // MARK: - Approved Preferences Section

    private var approvedSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                Label("已确认偏好", systemImage: "checkmark.circle.fill")
                    .font(.headline)
                    .foregroundStyle(.primary)
            } trailing: {
                Text("生效 \(viewModel.activeApprovedCount) 条")
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.indigo)
                    .accessibilityIdentifier("memory.approvedCount")
            }

            if viewModel.approvedPreferences.isEmpty {
                Text("暂无已确认偏好。你可以从随手记查找候选，或手动添加并明确确认范围。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color(.tertiarySystemGroupedBackground))
                    )
                    .accessibilityIdentifier("memory.emptyApprovedCard")
            } else {
                // Keep UI fast even when 1,000 preferences are stored: render compact slices lazily
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(viewModel.approvedPreferences.prefix(approvedVisibleLimit)) { pref in
                        approvedPreferenceCard(pref)
                    }
                    if viewModel.approvedPreferences.count > approvedVisibleLimit {
                        AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 6) {
                            Text("已确认共 \(viewModel.approvedPreferences.count) 条，当前展示前 \(approvedVisibleLimit) 条（全部条目均已纳入范围索引筛选）。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        } trailing: {
                            Button("展开更多") {
                                approvedVisibleLimit += 20
                            }
                            .font(.caption.weight(.semibold))
                            .frame(minWidth: 72, minHeight: 44)
                            .buttonStyle(.bordered)
                            .tint(.indigo)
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
        .accessibilityIdentifier("memory.approvedSection")
    }

    private func approvedPreferenceCard(_ pref: PersonalPreference) -> some View {
        let expired = pref.isExpired(on: viewModel.today)

        return VStack(alignment: .leading, spacing: 10) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                Text(pref.valueText)
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("memory.approved.value")
            } trailing: {
                Label(
                    pref.statusDisplayTitle(on: viewModel.today),
                    systemImage: expired ? "clock.badge.exclamationmark" : "checkmark.circle.fill"
                )
                .font(.caption.weight(.semibold))
                .foregroundStyle(expired ? Color.orange : Color.indigo)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    Capsule().fill((expired ? Color.orange : Color.indigo).opacity(0.14))
                )
                .accessibilityIdentifier("memory.approved.status")
            }

            VStack(alignment: .leading, spacing: 6) {
                Label("适用范围：仅限「\(pref.scope.displayTitle)」", systemImage: pref.scope.systemImage)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("memory.approved.scope")

                Label("有效期：\(pref.expiryDisplayText(on: viewModel.today))", systemImage: "clock")
                    .font(.subheadline)
                    .foregroundStyle(expired ? .orange : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("memory.approved.expiry")
            }

            sourceBlock(pref: pref, identifierPrefix: "memory.approved")

            if !pref.revisions.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("修改记录（共 \(pref.revisions.count) 条）")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    ForEach(pref.revisions.prefix(5)) { rev in
                        AdaptiveRow(horizontalSpacing: 6, verticalSpacing: 2) {
                            Text("第 \(rev.revisionNumber) 版")
                                .font(.caption2.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.indigo)
                        } trailing: {
                            Text("\(rev.kind.displayTitle)：\(rev.note)")
                                .font(.caption)
                                .foregroundStyle(.primary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(.secondarySystemGroupedBackground))
                )
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("memory.approved.revisions")
            }

            AdaptiveRow(horizontalSpacing: 10, verticalSpacing: 8) {
                Button {
                    editingPreference = pref
                } label: {
                    Label("修改", systemImage: "pencil")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .padding(.horizontal, 10)
                }
                .buttonStyle(.bordered)
                .tint(.indigo)
                .accessibilityIdentifier("memory.editButton")
            } trailing: {
                Button(role: .destructive) {
                    pendingForgetPreference = pref
                } label: {
                    Label("忘记", systemImage: "trash")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .padding(.horizontal, 10)
                }
                .buttonStyle(.bordered)
                .tint(.red)
                .accessibilityIdentifier("memory.forgetButton")
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(.tertiarySystemGroupedBackground))
        )
    }

    @ViewBuilder
    private func sourceBlock(pref: PersonalPreference, identifierPrefix: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("来源：\(pref.sourceOrigin.displayTitle)", systemImage: "doc.text")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("\(identifierPrefix).sourceOrigin")

            if let quote = pref.sourceQuote, !quote.isEmpty {
                Text("原文片段：「\(quote)」")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let entryId = pref.sourceEntryId, timelineViewModel != nil {
                Button {
                    openedSourceEntryId = entryId
                } label: {
                    Label("查看原文", systemImage: "arrow.up.right.square")
                        .font(.caption.weight(.semibold))
                        .frame(minHeight: 44)
                        .padding(.horizontal, 10)
                }
                .buttonStyle(.bordered)
                .tint(.indigo)
                .accessibilityIdentifier("\(identifierPrefix).sourceLink")
            }
        }
    }

    // MARK: - Sanitized Request Preview, Diff & Retry Section (Isolated for @Observable granuality)
}

private struct PreferenceScopeQuickSummaryCard: View {
    let viewModel: PreferenceMemoryViewModel

    var body: some View {
        if let preview = viewModel.latestRequestPreview {
            let count = preview.appliedPreferences.count
            let sampleValues = preview.appliedPreferences.prefix(2).map(\.valueText).joined(separator: "、")
            let suffix = count > 2 ? " 等" : ""

            VStack(alignment: .leading, spacing: 6) {
                AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                    Label("当前筛选范围：\(preview.scope.displayTitle)", systemImage: preview.scope.systemImage)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                } trailing: {
                    Text(
                        viewModel.isPreferenceInjectionEnabled
                            ? "生效携带 \(count) 条"
                            : "已暂停注入"
                    )
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(viewModel.isPreferenceInjectionEnabled ? .indigo : .orange)
                }

                Text(
                    count == 0
                        ? "本范围不携带偏好，已隔离其他偏好 \(preview.excludedPreferenceCount) 条。"
                        : "将携带：\(sampleValues)\(suffix)（已隔离其他偏好 \(preview.excludedPreferenceCount) 条）。"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("memory.scopeQuickSummaryCard")
        }
    }
}

private struct PreferenceDiffAndRetrySection: View {
    let viewModel: PreferenceMemoryViewModel
    @State private var isDiagnosticPayloadExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("脱敏请求对比与重试", systemImage: "arrow.left.arrow.right")
                .font(.headline)
                .foregroundStyle(.primary)

            Text("切换范围即可实时筛选该范围的最小偏好集合；未确认、非当前范围、已过期或已忘记的偏好不会进入请求。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            WrappingRowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                ForEach(PreferenceScope.allCases) { scope in
                    SelectablePillButton(
                        title: scope.displayTitle,
                        systemImage: scope.systemImage,
                        isSelected: viewModel.selectedScope == scope,
                        accessibilityIdentifier: "memory.scopeTab.\(scope.rawValue)"
                    ) {
                        _ = viewModel.refreshScopedPreviewOnly(scope: scope)
                    }
                }
            }

            if let preview = viewModel.latestRequestPreview {
                VStack(alignment: .leading, spacing: 8) {
                    let count = preview.appliedPreferences.count
                    let appliedDisplay: String = {
                        if count == 0 {
                            return "无（0 条）"
                        }
                        let vals = preview.appliedPreferences.prefix(5).map(\.valueText).joined(separator: "、")
                        let suffix = count > 5 ? " 等（共 \(count) 条）" : ""
                        return "\(vals)\(suffix)"
                    }()
                    let summaryLine: String = {
                        if !viewModel.isPreferenceInjectionEnabled {
                            return "当前「\(preview.scope.displayTitle)」偏好注入已暂停，携带 0 条偏好（已隔离 \(preview.excludedPreferenceCount) 条）"
                        }
                        if count == 0 {
                            return "当前「\(preview.scope.displayTitle)」请求携带 0 条偏好（已过滤 \(preview.excludedPreferenceCount) 条）"
                        }
                        let vals = preview.appliedPreferences.prefix(5).map(\.valueText).joined(separator: "、")
                        let suffix = count > 5 ? " 等" : ""
                        return "当前「\(preview.scope.displayTitle)」请求携带 \(count) 条偏好：\(vals)\(suffix)（已过滤 \(preview.excludedPreferenceCount) 条）"
                    }()
                    Text(summaryLine)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(count > 0 ? .indigo : .primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("memory.preview.appliedSummary")

                    VStack(alignment: .leading, spacing: 6) {
                        previewRow(label: "适用范围", value: preview.scope.displayTitle)
                        previewRow(label: "脱敏携带偏好", value: appliedDisplay)
                        previewRow(label: "已隔离其他偏好", value: "\(preview.excludedPreferenceCount) 条")
                        previewRow(label: "原文未外发", value: "是（仅包含已确认且未过期的最小条目）")
                        if !viewModel.isPreferenceInjectionEnabled {
                            previewRow(label: "偏好注入状态", value: "已暂停（回退开关已关闭）")
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color(.tertiarySystemGroupedBackground))
                    )
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("memory.preview.structuredSummary")

                    DisclosureGroup("查看脱敏请求详情（诊断）", isExpanded: $isDiagnosticPayloadExpanded) {
                        Text(viewModel.latestRequestPreviewDisplayJSON)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(Color(.tertiarySystemGroupedBackground))
                            )
                            .accessibilityIdentifier("memory.preview.payloadJSON")
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("memory.preview.diagnosticDisclosure")
                }
            }

            Button {
                Task {
                    _ = await viewModel.runScopedSuggestion()
                }
            } label: {
                Label(
                    viewModel.lastForgottenNoticeActive ? "忘记后重新提问" : "生成建议并对比脱敏请求",
                    systemImage: "arrow.clockwise"
                )
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 44)
                .padding(.horizontal, 12)
            }
            .buttonStyle(.borderedProminent)
            .tint(.indigo)
            .disabled(viewModel.isProcessingSuggestion)
            .accessibilityIdentifier("memory.runSuggestionButton")

            if !viewModel.isChannelAvailable {
                Text("当前未接入远端模型通道，以上均为本机组装的脱敏请求预览（零网络外发）。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("memory.offlineChannelNotice")
            }

            if let run = viewModel.latestRun {
                VStack(alignment: .leading, spacing: 8) {
                    AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                        Text("最近一次请求：\(run.stageLabel)")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                    } trailing: {
                        Text(run.channelStatus.displayTitle)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.indigo)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if let text = run.suggestionText {
                        Text(text)
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("memory.latestRun.suggestionText")
                    }

                    Text(
                        run.appliedPreferences.isEmpty
                            ? "本次实际携带偏好：无（0 条）"
                            : "本次实际携带偏好：\(run.appliedPreferences.map(\.valueText).joined(separator: "、"))"
                    )
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("memory.latestRun.appliedValues")
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.indigo.opacity(0.08))
                )
            }

            if let diff = viewModel.latestDiff {
                VStack(alignment: .leading, spacing: 8) {
                    Text("脱敏请求前后对比（\(diff.beforeStage) → \(diff.afterStage)）")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(diff.summaryText)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.indigo)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("memory.diff.summary")

                    if !diff.addedValues.isEmpty {
                        Label("新增携带：\(diff.addedValues.joined(separator: "、"))", systemImage: "plus.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.indigo)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("memory.diff.added")
                    }
                    if !diff.removedValues.isEmpty {
                        Label("已移除：\(diff.removedValues.joined(separator: "、"))", systemImage: "minus.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("memory.diff.removed")
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(.tertiarySystemGroupedBackground))
                )
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("memory.diffSection")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("memory.diffCard")
    }

    private func previewRow(label: String, value: String) -> some View {
        AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 2) {
            Text("\(label)：")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
        } trailing: {
            Text(value)
                .font(.caption)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Edit & Manual Add Sheets

private struct PreferenceFormFieldsView: View {
    let valuePlaceholder: String
    let scopeTitle: String
    let identifierPrefix: String
    let showClearButton: Bool
    let timeZone: TimeZone

    @Binding var valueText: String
    @Binding var selectedScope: PreferenceScope
    @Binding var hasExpiry: Bool
    @Binding var expiryDate: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                    Text("偏好内容")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                } trailing: {
                    if showClearButton && !valueText.isEmpty {
                        Button("清空") {
                            valueText = ""
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.indigo)
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityIdentifier("\(identifierPrefix).clearButton")
                    }
                }
                TextField(valuePlaceholder, text: $valueText)
                    .textFieldStyle(.roundedBorder)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("\(identifierPrefix).valueField")
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(scopeTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                WrappingRowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                    ForEach(PreferenceScope.allCases) { scope in
                        SelectablePillButton(
                            title: scope.displayTitle,
                            systemImage: scope.systemImage,
                            isSelected: selectedScope == scope,
                            accessibilityIdentifier: "\(identifierPrefix).scope.\(scope.rawValue)"
                        ) {
                            selectedScope = scope
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Toggle("设置有效期截止日期", isOn: $hasExpiry)
                    .tint(.indigo)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("\(identifierPrefix).expiryToggle")

                if hasExpiry {
                    DatePicker(
                        "有效期至（当天有效）",
                        selection: $expiryDate,
                        displayedComponents: .date
                    )
                    .datePickerStyle(.compact)
                    .environment(\.timeZone, timeZone)
                    .accessibilityIdentifier("\(identifierPrefix).expiryPicker")
                }
            }
        }
    }
}

private struct PreferenceEditorSheet: View {
    let preference: PersonalPreference
    let today: EventCalendarDay
    let timeZone: TimeZone
    let onCancel: () -> Void
    let onSave: (String, PreferenceScope, EventCalendarDay?) -> Void

    @State private var valueText: String
    @State private var selectedScope: PreferenceScope
    @State private var hasExpiry: Bool
    @State private var expiryDate: Date

    init(
        preference: PersonalPreference,
        today: EventCalendarDay,
        timeZone: TimeZone,
        onCancel: @escaping () -> Void,
        onSave: @escaping (String, PreferenceScope, EventCalendarDay?) -> Void
    ) {
        self.preference = preference
        self.today = today
        self.timeZone = timeZone
        self.onCancel = onCancel
        self.onSave = onSave
        _valueText = State(initialValue: preference.valueText)
        _selectedScope = State(initialValue: preference.scope)
        _hasExpiry = State(initialValue: preference.expiresOnDay != nil)
        let defaultDay = preference.expiresOnDay ?? today.addingDays(30)
        _expiryDate = State(initialValue: defaultDay.pickerDate(in: timeZone) ?? Date())
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                PreferenceFormFieldsView(
                    valuePlaceholder: "例如：喜欢走道",
                    scopeTitle: "适用范围（仅此范围会使用）",
                    identifierPrefix: "memory.editor",
                    showClearButton: true,
                    timeZone: timeZone,
                    valueText: $valueText,
                    selectedScope: $selectedScope,
                    hasExpiry: $hasExpiry,
                    expiryDate: $expiryDate
                )
                .padding(16)
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("修改偏好")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { onCancel() }
                        .accessibilityIdentifier("memory.editor.cancelButton")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let expDay: EventCalendarDay? = hasExpiry
                            ? EventCalendarDay(date: expiryDate, timeZone: timeZone)
                            : nil
                        onSave(valueText, selectedScope, expDay)
                    }
                    .disabled(valueText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("memory.editor.saveButton")
                }
            }
        }
    }
}

private struct PreferenceManualAddSheet: View {
    let today: EventCalendarDay
    let timeZone: TimeZone
    let onCancel: () -> Void
    let onSave: (String, PreferenceScope, EventCalendarDay?) -> Void

    @State private var valueText: String = ""
    @State private var selectedScope: PreferenceScope = .travel
    @State private var hasExpiry: Bool = false
    @State private var expiryDate: Date

    init(
        today: EventCalendarDay,
        timeZone: TimeZone,
        onCancel: @escaping () -> Void,
        onSave: @escaping (String, PreferenceScope, EventCalendarDay?) -> Void
    ) {
        self.today = today
        self.timeZone = timeZone
        self.onCancel = onCancel
        self.onSave = onSave
        let defaultDay = today.addingDays(30)
        _expiryDate = State(initialValue: defaultDay.pickerDate(in: timeZone) ?? Date())
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("新增后先进入“待确认候选”，需要你明确点击“确认生效”后才会用于建议。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    PreferenceFormFieldsView(
                        valuePlaceholder: "例如：喜欢窗边",
                        scopeTitle: "建议范围",
                        identifierPrefix: "memory.add",
                        showClearButton: false,
                        timeZone: timeZone,
                        valueText: $valueText,
                        selectedScope: $selectedScope,
                        hasExpiry: $hasExpiry,
                        expiryDate: $expiryDate
                    )
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("添加待确认偏好")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { onCancel() }
                        .accessibilityIdentifier("memory.add.cancelButton")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("加入待确认") {
                        let expDay: EventCalendarDay? = hasExpiry
                            ? EventCalendarDay(date: expiryDate, timeZone: timeZone)
                            : nil
                        onSave(valueText, selectedScope, expDay)
                    }
                    .disabled(valueText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("memory.add.saveButton")
                }
            }
        }
    }
}
