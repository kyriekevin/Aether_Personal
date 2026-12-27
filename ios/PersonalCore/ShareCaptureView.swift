import SwiftUI
import UIKit

/// Share extension screen: shows exactly the URL and excerpt the user shared, marks that the
/// page body is unavailable, and shows a local receipt only after the protected handoff write
/// succeeded. Lives in PersonalCore so the perf harness can mount the real view.
public struct ShareCaptureView: View {
    let model: ShareCaptureModel

    public init(model: ShareCaptureModel) {
        self.model = model
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                header
                if hasInput {
                    inputCard
                }
                statusSection
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
    }

    private var hasInput: Bool {
        !model.input.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("存入 Personal 收藏", systemImage: "bookmark.fill")
                .font(.headline)
                .foregroundStyle(.primary)
            Text("只保存你分享的链接和选中的文字，不访问网络。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var inputCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("原始链接")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(model.input.url)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("share.url")
            }

            Divider()

            VStack(alignment: .leading, spacing: 4) {
                Text("摘录")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(model.excerptDisplayText)
                    .font(.body)
                    .foregroundStyle(model.trimmedExcerpt.isEmpty ? Color.secondary : Color.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("share.excerpt")
            }

            Divider()

            VStack(alignment: .leading, spacing: 4) {
                Text("来源")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(model.sourceDisplayText)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("share.source")
            }

            Divider()

            Label(model.bodyNoticeText, systemImage: "doc.text.magnifyingglass")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("share.bodyNotice")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    @ViewBuilder
    private var statusSection: some View {
        switch model.phase {
        case .ready:
            actionSection
        case .failed(let message):
            errorCard(message)
            if hasInput {
                actionSection
            } else {
                closeButton
            }
        case .duplicatePrompt(let match):
            duplicatePromptCard(match)
        case .saved(let receipt):
            receiptCard(receipt)
        }
    }

    private var actionSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                model.save()
            } label: {
                Text("存入")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .tint(.indigo)
            .disabled(!model.canSave)
            .accessibilityIdentifier("share.saveButton")
            .accessibilityLabel("存入")

            Button {
                model.cancel()
            } label: {
                Text("取消")
                    .font(.subheadline)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("share.cancelButton")
            .accessibilityLabel("取消")
        }
    }

    private var closeButton: some View {
        Button {
            model.cancel()
        } label: {
            Text("关闭")
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.borderedProminent)
        .tint(.indigo)
        .accessibilityIdentifier("share.cancelButton")
        .accessibilityLabel("关闭")
    }

    private func errorCard(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.triangle.fill")
            .font(.subheadline)
            .foregroundStyle(.primary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(.systemOrange).opacity(0.14))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color(.systemOrange).opacity(0.4), lineWidth: 1)
            )
            .accessibilityIdentifier("share.error")
    }

    private func duplicatePromptCard(_ match: ShareKnownLink) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("这个链接已在收藏中", systemImage: "exclamationmark.circle.fill")
                .font(.headline)
                .foregroundStyle(.primary)
            Text("原链接：\(match.url)")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("可以把这次的摘录追加到已有收藏，或作为一条独立收藏保存。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                model.chooseAppend()
            } label: {
                Text("追加到已有收藏")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .tint(.indigo)
            .accessibilityIdentifier("share.appendButton")
            .accessibilityLabel("追加到已有收藏")

            Button {
                model.chooseSaveIndependently()
            } label: {
                Text("独立保存")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("share.saveIndependentButton")
            .accessibilityLabel("独立保存")

            Button {
                model.cancel()
            } label: {
                Text("取消")
                    .font(.subheadline)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("share.cancelButton")
            .accessibilityLabel("取消")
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
        .accessibilityIdentifier("share.duplicatePrompt")
    }

    private func receiptCard(_ receipt: ShareHandoffReceipt) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(receipt.displayTitle, systemImage: "checkmark.circle.fill")
                .font(.headline)
                .foregroundStyle(.indigo)
            Text(receipt.detailText)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("链接：\(receipt.url)")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !receipt.excerpt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("摘录：\(receipt.excerpt)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button {
                model.finish()
            } label: {
                Text("完成")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .tint(.indigo)
            .accessibilityIdentifier("share.doneButton")
            .accessibilityLabel("完成")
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
        .accessibilityIdentifier("share.receipt")
        .accessibilityLabel("已存本机")
    }

    /// Real save action used by the mounted Release perf harness.
    @MainActor
    public func performSaveAction() {
        model.save()
    }
}
