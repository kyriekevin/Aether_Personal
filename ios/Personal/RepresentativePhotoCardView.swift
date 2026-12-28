import SwiftUI
import UIKit
import PersonalCore

struct RepresentativePhotoCardStyle {
    let imageIdentifier: String
    let imageAccessibilityLabel: String
    let placeholderIdentifier: String
    let sourceIdentifier: String
    let sourceSystemImage: String?
    let photoCountIdentifier: String?
    let reasonIdentifier: String
    let localNoteText: String?
    let localNoteIdentifier: String?
    let replaceButtonTitle: String
    let replaceButtonIdentifier: String
    let replaceAccessibilityLabel: String
    let hideButtonTitle: String
    let hideButtonIdentifier: String
    let hideAccessibilityLabel: String
    let hideAccessibilityHint: String
}

struct RepresentativePhotoCardContent: View {
    let recommendation: PhotoRecommendation
    let thumbnailData: Data?
    let photoCount: Int?
    let style: RepresentativePhotoCardStyle
    let onReplace: () -> Void
    let onHide: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let thumbnailData, let image = UIImage(data: thumbnailData) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity)
                    .frame(height: dynamicTypeSize.isAccessibilitySize ? 180 : 200)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityIdentifier(style.imageIdentifier)
                    .accessibilityLabel(style.imageAccessibilityLabel)
                    .accessibilityValue(recommendation.reason.displayText)
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "photo")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text("缩略图暂不可用")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, minHeight: 88, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(.tertiarySystemGroupedBackground))
                )
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier(style.placeholderIdentifier)
            }

            WrappingRowLayout(horizontalSpacing: 8, verticalSpacing: 6) {
                if let sourceSystemImage = style.sourceSystemImage {
                    Label(recommendation.source.displayTitle, systemImage: sourceSystemImage)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.indigo)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color.indigo.opacity(0.12))
                        )
                        .accessibilityIdentifier(style.sourceIdentifier)
                } else {
                    Text(recommendation.source.displayTitle)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.indigo)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color.indigo.opacity(0.12))
                        )
                        .accessibilityIdentifier(style.sourceIdentifier)
                }

                if let photoCount, let countIdentifier = style.photoCountIdentifier {
                    Text("共 \(photoCount) 张本机照片")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color(.tertiarySystemGroupedBackground))
                        )
                        .accessibilityIdentifier(countIdentifier)
                }
            }

            Text("推荐原因：\(recommendation.reason.displayText)")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(style.reasonIdentifier)

            if let localNoteText = style.localNoteText,
               let localNoteIdentifier = style.localNoteIdentifier {
                Text(localNoteText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(localNoteIdentifier)
            }

            WrappingRowLayout(horizontalSpacing: 12, verticalSpacing: 10) {
                Button(action: onReplace) {
                    Label(style.replaceButtonTitle, systemImage: "arrow.triangle.2.circlepath")
                        .font(.subheadline.weight(.semibold))
                        .frame(minWidth: 96, minHeight: 44)
                        .padding(.horizontal, 8)
                }
                .buttonStyle(.bordered)
                .tint(.indigo)
                .accessibilityIdentifier(style.replaceButtonIdentifier)
                .accessibilityLabel(style.replaceAccessibilityLabel)

                Button(action: onHide) {
                    Label(style.hideButtonTitle, systemImage: "eye.slash")
                        .font(.subheadline.weight(.semibold))
                        .frame(minWidth: 96, minHeight: 44)
                        .padding(.horizontal, 8)
                }
                .buttonStyle(.bordered)
                .tint(.indigo)
                .accessibilityIdentifier(style.hideButtonIdentifier)
                .accessibilityLabel(style.hideAccessibilityLabel)
                .accessibilityHint(style.hideAccessibilityHint)
            }
        }
    }
}
