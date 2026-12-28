import SwiftUI
import PersonalCore

struct ExperimentPairedDaySheet: View {
    let pairedDay: ExperimentPairedDay
    let spacesViewModel: SpacesViewModel?
    let timelineViewModel: TimelineViewModel?
    let noteParseViewModel: NoteParseViewModel?
    let matterViewModel: MatterViewModel?
    let stageReviewViewModel: StageReviewViewModel?

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    headerCard
                    coffeeOrControlSideCard
                    sleepSideCard
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("配对来源核对")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                Button {
                    dismiss()
                } label: {
                    Label("完成核对", systemImage: "checkmark.circle")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .tint(.indigo)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.bar)
                .accessibilityIdentifier("experiment.detail.close")
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") {
                        dismiss()
                    }
                    .accessibilityIdentifier("experiment.detail.toolbarClose")
                }
            }
        }
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                Text("\(pairedDay.day.isoString) → 次日 \(pairedDay.wakeDay.isoString)")
                    .font(.headline.monospacedDigit())
                    .accessibilityIdentifier("experiment.detail.dateRange")
            } trailing: {
                Label(pairedDay.group.shortTitle, systemImage: pairedDay.group.systemImage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.indigo)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color.indigo.opacity(0.12))
                    )
            }
            Text("以下分别展示当日饮食/咖啡来源与次日醒来日睡眠来源，单位严格区分（杯 / mg / 小时）。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .experimentSectionCard()
    }

    private var coffeeOrControlSideCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(
                pairedDay.group == .lateCoffee ? "当日咖啡来源（\(pairedDay.day.isoString)）" : "当日明确无摄入来源（\(pairedDay.day.isoString)）",
                systemImage: pairedDay.group.systemImage
            )
            .font(.headline)

            if pairedDay.group == .lateCoffee {
                ForEach(pairedDay.coffeeEvents) { event in
                    VStack(alignment: .leading, spacing: 8) {
                        AdaptiveRow(horizontalAlignment: .firstTextBaseline, horizontalSpacing: 8, verticalSpacing: 4) {
                            Text("\(event.localTimeText) · \(event.title)")
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                        } trailing: {
                            Text(event.formattedMeasurementText)
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.indigo)
                        }

                        Text("原时区：\(event.timeZoneId)")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)

                        if let note = event.evidenceLinkNote {
                            Label(note, systemImage: "link.circle.fill")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(.indigo)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("experiment.detail.dedupBadge")
                        }

                        ForEach(event.origins) { origin in
                            originRow(origin)
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color(.tertiarySystemGroupedBackground))
                    )
                }
            } else {
                ForEach(pairedDay.noCoffeeOrigins) { origin in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(origin.displayTitle)
                            .font(.subheadline.weight(.semibold))
                        switch origin {
                        case .localDeclaration(let record):
                            Text("来源：本机明确无咖啡日登记（\(record.day.isoString)）")
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        case .importedDietEntry(let spaceName, let entry):
                            importedDietProvenanceBlock(spaceName: spaceName, entry: entry)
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
        .experimentSectionCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("experiment.detail.coffeeSide")
    }

    @ViewBuilder
    private func originRow(_ origin: ExperimentCoffeeSourceOrigin) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(origin.kindBadge)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.indigo)
            switch origin {
            case .localNoteResult(let entryId, _, _, let rawText):
                Text("本机原文：\(rawText)")
                    .font(.footnote)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                if let timelineViewModel {
                    NavigationLink {
                        EntryDetailScreen(
                            viewModel: timelineViewModel,
                            entryId: entryId,
                            noteParseViewModel: noteParseViewModel,
                            matterViewModel: matterViewModel,
                            stageReviewViewModel: stageReviewViewModel
                        )
                    } label: {
                        Label("打开本机记录详情", systemImage: "doc.text")
                            .font(.footnote.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("experiment.detail.openLocalEntry")
                }
            case .localQuickCoffee(let logId, let requestId):
                Text("本机一键记咖啡 · ID \(String(logId.uuidString.prefix(8))) · 请求 \(requestId)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            case .importedDietEntry(let spaceName, let entry):
                importedDietProvenanceBlock(spaceName: spaceName, entry: entry)
            }
        }
        .padding(.top, 4)
    }

    private var sleepSideCard: some View {
        let sleep = pairedDay.sleepRecord
        return VStack(alignment: .leading, spacing: 10) {
            Label("次日睡眠来源（醒来日 \(sleep.wakeDay.isoString)）", systemImage: "bed.double.fill")
                .font(.headline)

            VStack(alignment: .leading, spacing: 8) {
                AdaptiveRow(horizontalAlignment: .firstTextBaseline, horizontalSpacing: 8, verticalSpacing: 4) {
                    Text(sleep.title)
                        .font(.subheadline.weight(.semibold))
                } trailing: {
                    Text(sleep.formattedAuditDurationText)
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .foregroundStyle(.indigo)
                        .accessibilityIdentifier("experiment.detail.sleepDuration")
                }

                if let bedtime = sleep.bedtimeText, !bedtime.isEmpty {
                    Text("入睡时间：\(bedtime)")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                Text("状态：\(Self.localizedStatusText(status: sleep.status, phase: sleep.phase)) · 时区：\(sleep.timeZoneId)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                Text(provenanceLine(spaceName: sleep.spaceName, provenance: sleep.provenance))
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("experiment.detail.sleepProvenance")

                if let spacesViewModel,
                   let audit = spacesViewModel.sourceAuditDetails(sourceId: sleep.provenance.sourceId) {
                    NavigationLink {
                        ExperimentReadOnlySpaceAuditView(
                            navigationTitle: "只读健康空间详情",
                            source: audit.source,
                            entries: audit.entries,
                            highlightedEntryId: sleep.provenance.entryId,
                            formatObserved: { spacesViewModel.formatObserved($0) }
                        )
                    } label: {
                        Label("查看只读健康空间详情", systemImage: "square.stack.3d.up")
                            .font(.footnote.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("experiment.detail.openSleepSpace")
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(.tertiarySystemGroupedBackground))
            )
        }
        .experimentSectionCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("experiment.detail.sleepSide")
    }

    @ViewBuilder
    private func importedDietProvenanceBlock(spaceName: String, entry: StoredSpaceEntry) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(entry.title) · \(Self.localizedStatusText(status: entry.status, phase: entry.phase))")
                .font(.footnote)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Text(provenanceLine(spaceName: spaceName, provenance: entry.provenance))
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let spacesViewModel,
               let audit = spacesViewModel.sourceAuditDetails(sourceId: entry.provenance.sourceId) {
                NavigationLink {
                    ExperimentReadOnlySpaceAuditView(
                        navigationTitle: "只读饮食空间详情",
                        source: audit.source,
                        entries: audit.entries,
                        highlightedEntryId: entry.provenance.entryId,
                        formatObserved: { spacesViewModel.formatObserved($0) }
                    )
                } label: {
                    Label("查看只读饮食空间详情", systemImage: "square.stack.3d.up")
                        .font(.footnote.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("experiment.detail.openDietSpace")
            }
        }
    }

    private func provenanceLine(spaceName: String, provenance: SpaceProvenance) -> String {
        "出处：\(spaceName) / \(provenance.sourceInstance) / \(provenance.spaceId) / \(provenance.categoryKey) / \(provenance.entryId) · 指纹 \(String(provenance.fingerprint.prefix(12))) · 采集 \(provenance.observedAt)"
    }

    static func localizedStatusText(status: String, phase: String) -> String {
        let trimmedStatus = status.trimmingCharacters(in: .whitespacesAndNewlines)
        let localizedPhase: String? = switch phase.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "doing": "进行中"
        case "done": "已完成"
        case "cancelled", "canceled": "已取消"
        default: nil
        }
        if !trimmedStatus.isEmpty {
            if let localizedPhase, !trimmedStatus.contains(localizedPhase) {
                return "\(trimmedStatus)（\(localizedPhase)）"
            }
            return trimmedStatus
        }
        return localizedPhase ?? "状态未知"
    }
}

private struct ExperimentReadOnlySpaceAuditView: View {
    let navigationTitle: String
    let source: ImportedSpaceSource
    let entries: [StoredSpaceEntry]
    let highlightedEntryId: String
    let formatObserved: (String) -> String

    private var orderedEntries: [StoredSpaceEntry] {
        let highlighted = entries.filter { $0.id == highlightedEntryId }
        let others = entries.filter { $0.id != highlightedEntryId }
        return highlighted + others
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(source.spaceName)
                        .font(.title3.weight(.semibold))
                    Text("来源实例：\(source.sourceInstance)")
                        .font(.footnote.monospaced())
                        .foregroundStyle(.secondary)
                    Text("采集时间：\(formatObserved(source.observedAt)) · 共 \(source.entryCount) 条")
                        .font(.subheadline.monospacedDigit())
                    Text(SpacePresentation.detailSnapshotNote)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .experimentSectionCard()

                ForEach(orderedEntries) { entry in
                    VStack(alignment: .leading, spacing: 6) {
                        AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                            Text(entry.title)
                                .font(.subheadline.weight(.semibold))
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("experiment.audit.entryTitle.\(entry.id)")
                        } trailing: {
                            if entry.id == highlightedEntryId {
                                Label("当前配对", systemImage: "checkmark.seal.fill")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.indigo)
                                    .accessibilityIdentifier("experiment.audit.currentPairedBadge")
                            }
                        }
                        Text("\(entry.categoryName) · \(ExperimentPairedDaySheet.localizedStatusText(status: entry.status, phase: entry.phase)) · ID \(entry.id)")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if !entry.values.isEmpty {
                            Text(entry.formattedValues)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(entry.id == highlightedEntryId ? Color.indigo.opacity(0.08) : Color(.secondarySystemGroupedBackground))
                    )
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("experiment.audit.entry.\(entry.id)")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle(navigationTitle)
        .navigationBarTitleDisplayMode(.inline)
    }
}
