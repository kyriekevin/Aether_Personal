import SwiftUI
import UIKit
import PersonalCore

struct ReviewScreen: View {
    @Bindable var viewModel: PhotoReviewViewModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                authorizationCard

                if let errorMessage = viewModel.errorMessage {
                    errorCard(errorMessage)
                }

                if viewModel.dayCards.isEmpty {
                    loadingCard
                } else {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(viewModel.dayCards) { card in
                            ReviewDayCardView(viewModel: viewModel, card: card)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("回顾")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            _ = await viewModel.loadReview()
        }
    }

    private var authorizationCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: authorizationIconName)
                    .foregroundStyle(.indigo)
                    .accessibilityHidden(true)
                Text(viewModel.authorizationState.displayTitle)
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("review.authorization.title")
            }

            Text(viewModel.authorizationState.detailText)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("review.authorization.detail")

            Text(viewModel.localOnlyNoticeText)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("review.authorization.localNotice")

            if viewModel.canRequestAuthorization {
                Button {
                    Task { await viewModel.requestPhotoAuthorization() }
                } label: {
                    Text("授权读取相册")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .tint(.indigo)
                .accessibilityIdentifier("review.authorizeButton")
                .accessibilityLabel("授权读取相册")
            } else if viewModel.canRecheckAuthorization {
                Button {
                    Task { await viewModel.refreshForForeground() }
                } label: {
                    Text("重新检查授权")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .tint(.indigo)
                .accessibilityIdentifier("review.recheckButton")
                .accessibilityLabel("重新检查授权")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private var authorizationIconName: String {
        switch viewModel.authorizationState {
        case .authorized, .limited:
            return "photo.on.rectangle.angled"
        case .notDetermined:
            return "photo.on.rectangle"
        case .denied, .restricted:
            return "photo.badge.exclamationmark"
        }
    }

    private var loadingCard: some View {
        HStack(spacing: 10) {
            ProgressView()
            Text(viewModel.authorizationState.isAuthorized ? "正在读取本机相册…" : "正在准备回顾…")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .accessibilityIdentifier("review.loading")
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
            .accessibilityIdentifier("review.error")
    }
}

private struct ReviewDayCardView: View {
    @Bindable var viewModel: PhotoReviewViewModel
    let card: PhotoReviewDayCard
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var isReplaceSheetPresented = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(card.day.dayTitle)
                .font(.headline)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("review.dayTitle")

            switch card.photoState {
            case .recommended(let recommendation, let thumbnailData):
                photoSection(recommendation, thumbnailData: thumbnailData)
                dayEntriesSection
            case .loading:
                loadingSection
                dayEntriesSection
            case .textOnly(let reason):
                textCardSection(reason)
                dayEntriesSection
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("review.dayCard.\(card.day.isoString)")
        .task(id: generationTrigger) {
            await viewModel.generateRecommendationIfNeeded(for: card.day)
        }
        .sheet(isPresented: $isReplaceSheetPresented) {
            if case .recommended(let recommendation, _) = card.photoState {
                ReviewReplaceSheet(
                    viewModel: viewModel,
                    day: card.day,
                    currentLocalIdentifier: recommendation.photoLocalIdentifier
                )
            }
        }
    }

    /// Re-runs the automatic generation task when a day moves from text/unauthorized to loading,
    /// or when a stored recommendation still needs its local thumbnail loaded.
    private var generationTrigger: String {
        switch card.photoState {
        case .loading:
            return "loading"
        case .recommended(let recommendation, let data):
            return data == nil ? "recommended-nil-\(recommendation.photoLocalIdentifier)" : "recommended-\(recommendation.photoLocalIdentifier)"
        case .textOnly(let reason):
            switch reason {
            case .unauthorized(let state):
                return "text-unauthorized-\(state.rawValue)"
            case .hidden:
                return "text-hidden"
            case .noPhotos:
                return "text-nophotos"
            }
        }
    }

    private func photoSection(_ recommendation: PhotoRecommendation, thumbnailData: Data?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let thumbnailData, let image = UIImage(data: thumbnailData) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity)
                    .frame(height: dynamicTypeSize.isAccessibilitySize ? 180 : 200)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityIdentifier("review.photo.image")
                    .accessibilityLabel("每日代表照片")
                    .accessibilityValue(recommendation.reason)
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "photo")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text("缩略图暂不可用")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(12)
                .frame(maxWidth: .infinity, minHeight: 88, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(.tertiarySystemGroupedBackground))
                )
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("review.photo.placeholder")
            }

            Text(recommendation.source.displayTitle)
                .font(.caption.weight(.medium))
                .foregroundStyle(.indigo)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color.indigo.opacity(0.12))
                )
                .accessibilityIdentifier("review.photo.source")

            Text("推荐原因：\(recommendation.reason)")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("review.photo.reason")

            Text("仅保存本地照片标识与推荐原因，不上传照片。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("review.photo.localNote")

            WrappingRowLayout(horizontalSpacing: 12, verticalSpacing: 10) {
                Button {
                    isReplaceSheetPresented = true
                } label: {
                    Label("替换", systemImage: "arrow.triangle.2.circlepath")
                        .font(.subheadline.weight(.semibold))
                        .frame(minWidth: 96, minHeight: 44)
                        .padding(.horizontal, 8)
                }
                .buttonStyle(.bordered)
                .tint(.indigo)
                .accessibilityIdentifier("review.replaceButton.\(card.day.isoString)")
                .accessibilityLabel("替换这天的代表照片")

                Button {
                    if viewModel.hideDay(card.day) {
                        UIAccessibility.post(notification: .announcement, argument: "已隐藏这天的照片推荐")
                    }
                } label: {
                    Label("隐藏", systemImage: "eye.slash")
                        .font(.subheadline.weight(.semibold))
                        .frame(minWidth: 96, minHeight: 44)
                        .padding(.horizontal, 8)
                }
                .buttonStyle(.bordered)
                .tint(.indigo)
                .accessibilityIdentifier("review.hideButton.\(card.day.isoString)")
                .accessibilityLabel("隐藏这天的照片推荐")
                .accessibilityHint("隐藏只影响推荐显示，不删除或修改原相册照片")
            }
        }
    }

    private var loadingSection: some View {
        HStack(spacing: 10) {
            ProgressView()
            Text("正在从本机相册挑选代表照片…")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("review.photo.loading")
    }

    private func textCardSection(_ reason: ReviewPhotoTextCardReason) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: textCardIconName(reason))
                    .foregroundStyle(.indigo)
                    .accessibilityHidden(true)
                Text(textCardTitle(reason))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("review.textCard.title")
            }
            Text(textCardDetail(reason))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("review.textCard.detail")
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(.tertiarySystemGroupedBackground))
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("review.textCard")
    }

    private func textCardTitle(_ reason: ReviewPhotoTextCardReason) -> String {
        switch reason {
        case .unauthorized:
            return "未开启相册读取，仅显示文字卡"
        case .hidden:
            return "已隐藏这一天的照片推荐"
        case .noPhotos:
            return "这一天没有可推荐的照片"
        }
    }

    private func textCardDetail(_ reason: ReviewPhotoTextCardReason) -> String {
        switch reason {
        case .unauthorized:
            return "授权后才会读取本机相册；现在仍可查看当天文字。"
        case .hidden:
            return "原相册照片未删除，也不会修改。"
        case .noPhotos:
            return "不猜测缺失的照片信息；仍可查看当天文字记录。"
        }
    }

    private func textCardIconName(_ reason: ReviewPhotoTextCardReason) -> String {
        switch reason {
        case .unauthorized:
            return "text.alignleft"
        case .hidden:
            return "eye.slash"
        case .noPhotos:
            return "photo.on.rectangle"
        }
    }

    @ViewBuilder
    private var dayEntriesSection: some View {
        if card.entries.isEmpty {
            Text("这一天没有文字记录。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("review.day.noEntries")
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("当天文字")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(card.entries) { entry in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.timeText)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Text(entry.rawText)
                            .font(.body)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("review.day.entryText")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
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

private struct ReviewReplaceSheet: View {
    @Bindable var viewModel: PhotoReviewViewModel
    let day: EventCalendarDay
    let currentLocalIdentifier: String
    @Environment(\.dismiss) private var dismiss
    @State private var candidates: [ReviewReplacementCandidate]?
    @State private var isReplacing = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("替换 \(day.dayTitle) 的代表照片")
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("review.replace.title")

                    Text("只列出当天在本机相册里的照片；替换只记录你的选择，不改动原照片。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if let errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(Color(.systemOrange).opacity(0.14))
                            )
                            .accessibilityIdentifier("review.replace.error")
                    }

                    if let candidates {
                        if candidates.isEmpty {
                            Text("这一天没有其他可替换的照片")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .accessibilityIdentifier("review.replace.empty")
                        } else {
                            LazyVStack(alignment: .leading, spacing: 12) {
                                ForEach(Array(candidates.enumerated()), id: \.element.id) { index, candidate in
                                    candidateRow(index: index, candidate: candidate)
                                }
                            }
                        }
                    } else {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("正在读取当天照片…")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityIdentifier("review.replace.loading")
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("替换代表照片")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        dismiss()
                    } label: {
                        Text("取消")
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .tint(.indigo)
                    .accessibilityIdentifier("review.replace.cancel")
                }
            }
        }
        .task {
            candidates = await viewModel.replacementCandidates(for: day)
        }
    }

    private func candidateRow(index: Int, candidate: ReviewReplacementCandidate) -> some View {
        let isCurrent = candidate.localIdentifier == currentLocalIdentifier
        return Button {
            isReplacing = true
            Task {
                let replaced = await viewModel.replacePhoto(for: day, withLocalIdentifier: candidate.localIdentifier)
                isReplacing = false
                if replaced {
                    dismiss()
                } else {
                    errorMessage = viewModel.errorMessage ?? "未能保存照片替换，请重试"
                }
            }
        } label: {
            HStack(spacing: 12) {
                if let data = candidate.thumbnailData, let image = UIImage(data: data) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 72, height: 54)
                        .clipped()
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .accessibilityHidden(true)
                } else {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color(.tertiarySystemGroupedBackground))
                        .frame(width: 72, height: 54)
                        .overlay(
                            Image(systemName: "photo")
                                .foregroundStyle(.secondary)
                        )
                        .accessibilityHidden(true)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(candidate.timeText ?? "时间未知")
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.primary)
                    if let dimensionText = candidate.dimensionText {
                        Text(dimensionText)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Text(isCurrent ? "当前推荐" : "替换为这张")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.indigo)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isReplacing)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("review.replaceCandidate.\(index)")
        .accessibilityLabel("\(candidate.timeText ?? "时间未知")，\(isCurrent ? "当前推荐" : "替换为这张")")
        .accessibilityValue(candidate.dimensionText ?? "")
    }
}
