import SwiftUI
import UIKit
import PersonalCore

struct SavedLinksScreen: View {
    @Bindable var viewModel: SavedLinksViewModel
    let placesViewModel: PlacesViewModel?

    init(
        viewModel: SavedLinksViewModel,
        placesViewModel: PlacesViewModel? = nil
    ) {
        self.viewModel = viewModel
        self.placesViewModel = placesViewModel
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                searchCard

                if let placesViewModel {
                    placesNavigationCard(placesViewModel)
                }

                if let notice = viewModel.importNotice {
                    noticeCard(notice)
                }
                if let errorMessage = viewModel.errorMessage {
                    SharedLinkErrorCard(message: errorMessage, accessibilityIdentifier: "savedLinks.error")
                }

                if viewModel.links.isEmpty {
                    emptyCard
                } else if viewModel.results.isEmpty {
                    noResultsCard
                } else {
                    resultsHeader
                    resultsList
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("收藏")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            _ = viewModel.loadLinks()
            _ = placesViewModel?.loadPlaces()
        }
    }

    private func placesNavigationCard(_ placesViewModel: PlacesViewModel) -> some View {
        NavigationLink {
            PlacesScreen(viewModel: placesViewModel)
        } label: {
            AdaptiveRow(horizontalSpacing: 12, verticalSpacing: 6) {
                Label("地点清单", systemImage: "mappin.and.ellipse")
                    .font(.headline)
                    .foregroundStyle(.primary)
            } trailing: {
                HStack(spacing: 6) {
                    Text("已到访 \(placesViewModel.visitStats.totalVisitedCount) / 共 \(placesViewModel.places.count) 处")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.indigo)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("savedLinks.openPlaces")
        .accessibilityLabel("地点清单")
        .accessibilityValue("已到访 \(placesViewModel.visitStats.totalVisitedCount) 处，共 \(placesViewModel.places.count) 处")
    }

    private var searchCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                Label("搜索收藏", systemImage: "magnifyingglass")
                    .font(.headline)
                    .foregroundStyle(.secondary)
            } trailing: {
                if !viewModel.searchText.isEmpty {
                    Button {
                        viewModel.searchText = ""
                    } label: {
                        Text("清除")
                            .font(.subheadline.weight(.semibold))
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.indigo)
                    .accessibilityIdentifier("savedLinks.searchClear")
                    .accessibilityLabel("清除搜索")
                }
            }

            TextField("按摘录、来源或链接搜索", text: $viewModel.searchText)
                .font(.body)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(minHeight: 44)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(.tertiarySystemGroupedBackground))
                )
                .accessibilityIdentifier("savedLinks.searchField")
                .accessibilityLabel("搜索收藏")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private func noticeCard(_ text: String) -> some View {
        Label(text, systemImage: "checkmark.circle.fill")
            .font(.subheadline)
            .foregroundStyle(.primary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.indigo.opacity(0.10))
            )
            .accessibilityIdentifier("savedLinks.notice")
    }

    private var resultsHeader: some View {
        AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
            Text("已保存的链接")
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
        } trailing: {
            Text("\(viewModel.results.count) 条")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("savedLinks.count")
        }
    }

    private var resultsList: some View {
        LazyVStack(alignment: .leading, spacing: 12) {
            ForEach(viewModel.results) { link in
                SavedLinkRow(link: link, viewModel: viewModel, placesViewModel: placesViewModel)
            }
        }
    }

    private var emptyCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("还没有收藏的链接", systemImage: "bookmark")
                .font(.headline)
            Text("在浏览器或任意应用里点分享，选择 Personal，把链接和选中的摘录存到本机；离线也能按摘录搜到。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("savedLinks.emptyState")
    }

    private var noResultsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("没有匹配的收藏", systemImage: "magnifyingglass")
                .font(.headline)
            Text("可以换一个摘录、来源或链接关键词，或清除搜索查看全部收藏。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("savedLinks.noResults")
    }
}

private struct SavedLinkRow: View {
    let link: SavedLink
    let viewModel: SavedLinksViewModel
    let placesViewModel: PlacesViewModel?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        NavigationLink {
            SavedLinkDetailScreen(
                viewModel: viewModel,
                linkId: link.id,
                placesViewModel: placesViewModel
            )
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 2) {
                    Text(link.sourceDisplayText)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                } trailing: {
                    Text(SavedLinkDateFormatting.receivedText(link.receivedAt))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text(link.excerptSummaryText)
                    .font(.body)
                    .foregroundStyle(link.hasExcerpt ? Color.primary : Color.secondary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("savedLinks.row.excerpt")

                Text(link.url)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("savedLinks.row.url")

                Label(link.bodyNoticeText, systemImage: "doc.text.magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("savedLinks.row")
        .accessibilityLabel("\(link.sourceDisplayText)，\(link.excerptSummaryText)")
        .accessibilityValue(link.url)
        .accessibilityHint("轻点查看收藏详情")
    }
}

struct SavedLinkDetailScreen: View {
    @Bindable var viewModel: SavedLinksViewModel
    let linkId: UUID
    let placesViewModel: PlacesViewModel?
    @Environment(\.openURL) private var openURL
    @State private var placeNameDraft: String = ""
    @State private var placeCityDraft: String = ""
    @State private var placeFeedbackNotice: String?

    init(
        viewModel: SavedLinksViewModel,
        linkId: UUID,
        placesViewModel: PlacesViewModel? = nil
    ) {
        self.viewModel = viewModel
        self.linkId = linkId
        self.placesViewModel = placesViewModel
    }

    private var link: SavedLink? {
        viewModel.link(id: linkId)
    }

    var body: some View {
        ScrollView {
            if let link {
                VStack(alignment: .leading, spacing: 12) {
                    excerptCard(link)
                    originalLinkCard(link)
                    if let placesViewModel {
                        placesTaggingCard(link: link, placesViewModel: placesViewModel)
                    }
                    metadataCard(link)
                    receiptCard(link)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            } else {
                Text("未找到这条收藏")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .padding(16)
                    .accessibilityIdentifier("savedLink.notFound")
            }
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("收藏详情")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { _ = placesViewModel?.loadPlaces() }
    }

    private func placesTaggingCard(link: SavedLink, placesViewModel: PlacesViewModel) -> some View {
        let linkedPlaces = placesViewModel.places(forSavedLinkId: link.id)
        return VStack(alignment: .leading, spacing: 12) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                Label("地点与想去清单", systemImage: "mappin.and.ellipse")
                    .font(.headline)
                    .foregroundStyle(.secondary)
            } trailing: {
                NavigationLink {
                    PlacesScreen(viewModel: placesViewModel)
                } label: {
                    Text("查看全部地点")
                        .font(.subheadline.weight(.semibold))
                        .frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.indigo)
                .accessibilityIdentifier("savedLink.places.openAll")
            }

            if let placeFeedbackNotice {
                Label(placeFeedbackNotice, systemImage: "checkmark.circle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.indigo.opacity(0.10))
                    )
                    .accessibilityIdentifier("savedLink.place.feedback")
            }

            if let errorMessage = placesViewModel.errorMessage {
                SharedLinkErrorCard(message: errorMessage, accessibilityIdentifier: "savedLink.place.error")
            }

            VStack(alignment: .leading, spacing: 8) {
                TextField("地点名称（如：蓝瓶咖啡）", text: $placeNameDraft)
                    .font(.body)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .frame(minHeight: 44)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color(.tertiarySystemGroupedBackground))
                    )
                    .accessibilityIdentifier("savedLink.place.nameField")
                    .accessibilityLabel("地点名称")

                TextField("城市（如：上海）", text: $placeCityDraft)
                    .font(.body)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .frame(minHeight: 44)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color(.tertiarySystemGroupedBackground))
                    )
                    .accessibilityIdentifier("savedLink.place.cityField")
                    .accessibilityLabel("所在城市")

                Button {
                    if let created = placesViewModel.createPlace(
                        name: placeNameDraft,
                        city: placeCityDraft,
                        from: link
                    ) {
                        placeFeedbackNotice = "已加入想去清单：\(created.name)（\(created.city)）"
                        placeNameDraft = ""
                        placeCityDraft = ""
                    }
                } label: {
                    Label("加入想去清单", systemImage: "plus.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .padding(.horizontal, 12)
                }
                .buttonStyle(.borderedProminent)
                .tint(.indigo)
                .accessibilityIdentifier("savedLink.place.addButton")
            }

            if !linkedPlaces.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    Text("已标记的地点（\(linkedPlaces.count)）")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.secondary)

                    ForEach(linkedPlaces) { place in
                        NavigationLink {
                            PlaceDetailScreen(viewModel: placesViewModel, placeId: place.id)
                        } label: {
                            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(place.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    Text(place.city)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            } trailing: {
                                PlaceStatusBadge(status: place.status)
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
                        .accessibilityIdentifier("savedLink.place.row")
                        .accessibilityLabel("\(place.name)，\(place.city)，\(place.status.displayTitle)")
                    }
                }
            }

            Text("手工填写地点与城市，同名不同城各自独立；取消计划不影响此收藏。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private func excerptCard(_ link: SavedLink) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                Text("摘录")
                    .font(.headline)
                    .foregroundStyle(.secondary)
            } trailing: {
                if link.excerpts.count > 1 {
                    Text("共 \(link.excerpts.count) 条摘录")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("savedLink.excerptCount")
                }
            }

            Text(link.excerpts.isEmpty ? SharedLinkPresentation.missingExcerptText : link.excerpts.map(\.text).joined(separator: "\n\n"))
                .font(.body)
                .foregroundStyle(link.hasExcerpt ? Color.primary : Color.secondary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("savedLink.excerpt")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private func originalLinkCard(_ link: SavedLink) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("原始链接")
                .font(.headline)
                .foregroundStyle(.secondary)

            Text(link.url)
                .font(.body)
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("savedLink.url")

            Button {
                if let destination = URL(string: link.url) {
                    openURL(destination)
                }
            } label: {
                Label("在浏览器打开原始链接", systemImage: "safari")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .padding(.horizontal, 12)
            }
            .buttonStyle(.borderedProminent)
            .tint(.indigo)
            .accessibilityIdentifier("savedLink.openOriginal")
            .accessibilityLabel("在浏览器打开原始链接")
            .accessibilityHint(link.url)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private func metadataCard(_ link: SavedLink) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("链接信息")
                .font(.headline)
                .foregroundStyle(.secondary)

            detailRow(title: "来源", value: link.sourceDisplayText, identifier: "savedLink.source")
            Divider()
            detailRow(
                title: "保存时间",
                value: SavedLinkDateFormatting.receivedText(link.receivedAt),
                identifier: "savedLink.receivedAt",
                monospaced: true
            )
            Divider()
            detailRow(title: "正文状态", value: link.bodyNoticeText, identifier: "savedLink.bodyNotice")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private func receiptCard(_ link: SavedLink) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 6) {
                Text("本机收据")
                    .font(.headline)
                    .foregroundStyle(.secondary)
            } trailing: {
                Label("已存本机", systemImage: "checkmark.circle.fill")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.indigo)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color.indigo.opacity(0.12))
                    )
                    .accessibilityIdentifier("savedLink.receipt")
            }

            Text("仅在本机保存原链接与摘录，不访问网络；正文未取得时仍可点原始链接在浏览器打开。")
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
    }

    private func detailRow(
        title: String,
        value: String,
        identifier: String,
        monospaced: Bool = false
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(monospaced ? .subheadline.monospacedDigit() : .subheadline)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier(identifier)
        }
    }
}

enum SavedLinkDateFormatting {
    static func receivedText(_ date: Date) -> String {
        let timeZone = EventTimeZone(timeZone: .current, at: date)
        return timeZone.format(date, pattern: "yyyy-MM-dd HH:mm")
    }
}
