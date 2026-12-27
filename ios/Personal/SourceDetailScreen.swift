import SwiftUI
import PersonalCore

struct SourceDetailScreen: View {
    @Bindable var viewModel: SpacesViewModel
    @State private var expandedEntryIds: Set<String> = []
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if let source = viewModel.activeSource {
                    headerCard(source)
                    if source.isStale {
                        staleBanner
                    }
                    Text("条目（\(viewModel.activeEntries.count)）")
                        .font(.headline)
                        .padding(.top, 4)
                        .accessibilityIdentifier("source.entries.count")
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(viewModel.activeEntries) { entry in
                            entryCard(entry)
                        }
                    }
                } else {
                    Text("来源已撤掉或不存在")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("source.empty")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("只读空间详情")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func headerCard(_ source: ImportedSpaceSource) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(source.spaceName)
                .font(.title3.weight(.semibold))
                .accessibilityIdentifier("source.name")
            Text("来源实例：\(source.sourceInstance)")
                .font(.footnote.monospaced())
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("source.instance")
            Text("采集时间：\(viewModel.formatObserved(source.observedAt)) · 共 \(source.entryCount) 条")
                .font(.subheadline.monospacedDigit())
                .accessibilityIdentifier("source.observedAt")
            ForEach(source.categories, id: \.categoryKey) { category in
                Text(category.scopeLine)
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("source.scope")
            }
            Text("范围标识：\(String(source.scopeId.prefix(12)))…")
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("source.scopeId")
            Text(SpacePresentation.detailSnapshotNote)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("source.disclaimer")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private var staleBanner: some View {
        Label(SpacePresentation.staleBanner, systemImage: "clock.badge.exclamationmark")
            .font(.footnote)
            .foregroundStyle(.primary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(.systemOrange).opacity(0.14))
            )
            .accessibilityIdentifier("source.stale")
    }

    private func entryCard(_ entry: StoredSpaceEntry) -> some View {
        let isExpanded = expandedEntryIds.contains(entry.id)
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                if isExpanded {
                    expandedEntryIds.remove(entry.id)
                } else {
                    expandedEntryIds.insert(entry.id)
                }
            } label: {
                AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 6) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.title)
                            .font(.body.weight(.medium))
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.leading)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 4 : 2)
                        Text("\(entry.categoryName) · \(entry.status)")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityIdentifier("source.entry.title")
                } trailing: {
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 32, minHeight: 44)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("source.entry.row")
            .accessibilityLabel("\(entry.title)，\(entry.categoryName)，\(entry.status)")
            .accessibilityHint(isExpanded ? "轻点收起条目详情" : "轻点展开条目详情")

            if isExpanded {
                VStack(alignment: .leading, spacing: 4) {
                    Text("填写项：\(entry.formattedValues.isEmpty ? "无" : entry.formattedValues)")
                        .accessibilityIdentifier("source.entry.values")
                    Text("来源：\(entry.provenance.sourceInstance) · \(entry.provenance.spaceId)/\(entry.provenance.categoryKey)/\(entry.provenance.entryId)")
                        .accessibilityIdentifier("source.entry.provenance")
                        .fixedSize(horizontal: false, vertical: true)
                    Text("指纹：\(entry.provenance.fingerprint)")
                        .font(.caption.monospaced())
                        .accessibilityIdentifier("source.entry.fingerprint")
                        .fixedSize(horizontal: false, vertical: true)
                    Text("采集时间：\(viewModel.formatObserved(entry.provenance.observedAt))")
                        .accessibilityIdentifier("source.entry.observedAt")
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }
}
