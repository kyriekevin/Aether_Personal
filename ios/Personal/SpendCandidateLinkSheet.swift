import SwiftUI
import PersonalCore

/// Manual 1-to-1 source expense picker sheet.
/// Only displays eligible same-currency verified actual rows — never auto-selects by amount.
struct SpendCandidateLinkSheet: View {
    let candidate: SpendLocalCandidate
    let sourceRows: [SpendAuditRow]
    let onSelect: (SpendAuditRow) -> Void
    let onCancel: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("待关联候选：\(candidate.entrySummary)")
                            .font(.headline)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("金额 \(candidate.formattedAmount) · 仅展示同币种且已核实计入实际的来源条目，请手动确认 1 对 1 关联（不会按金额自动合并）")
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

                    if sourceRows.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Label("暂无可关联的来源实际支出", systemImage: "tray")
                                .font(.headline)
                            Text("当前没有未关联且已核实的同币种实际支出条目（作废、他付、未发生计划、报销条目与待核对异常均不可关联）。")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(Color(.secondarySystemGroupedBackground))
                        )
                        .accessibilityIdentifier("spend.linkPicker.empty")
                    } else {
                        ForEach(sourceRows) { row in
                            sourceRowCard(row)
                        }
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

    private func sourceRowCard(_ row: SpendAuditRow) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            AdaptiveRow(horizontalAlignment: .firstTextBaseline, horizontalSpacing: 8, verticalSpacing: 4) {
                Text(row.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            } trailing: {
                Text(row.formattedRawAmount)
                    .font(.subheadline.weight(.bold).monospacedDigit())
                    .foregroundStyle(.primary)
            }

            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    rowMetadataBadges(row)
                }
            } else {
                WrappingRowLayout(horizontalSpacing: 8, verticalSpacing: 6) {
                    rowMetadataBadges(row)
                }
            }

            Text(row.provenanceLine)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("spend.linkPicker.provenance.\(row.entryId)")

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

    @ViewBuilder
    private func rowMetadataBadges(_ row: SpendAuditRow) -> some View {
        Label("计入实际", systemImage: row.classification.systemImage(isLinked: row.linkedCandidateId != nil))
            .font(.caption.weight(.semibold))
            .foregroundStyle(.indigo)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(
                Capsule(style: .continuous)
                    .fill(Color.indigo.opacity(0.12))
            )

        Label(row.date?.isoString ?? "无日期", systemImage: "calendar")
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)

        Label(row.category, systemImage: "tag")
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}
