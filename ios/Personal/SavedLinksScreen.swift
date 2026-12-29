import SwiftUI
import UIKit
import PersonalCore

struct SavedLinksScreen: View {
    @Bindable var viewModel: SavedLinksViewModel
    let placesViewModel: PlacesViewModel?
    let briefsViewModel: ResearchBriefsViewModel?

    init(
        viewModel: SavedLinksViewModel,
        placesViewModel: PlacesViewModel? = nil,
        briefsViewModel: ResearchBriefsViewModel? = nil
    ) {
        self.viewModel = viewModel
        self.placesViewModel = placesViewModel
        self.briefsViewModel = briefsViewModel
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                searchCard

                if let briefsViewModel {
                    briefsNavigationCard(briefsViewModel)
                }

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
            _ = briefsViewModel?.reload()
        }
    }

    private func briefsNavigationCard(_ briefsViewModel: ResearchBriefsViewModel) -> some View {
        NavigationLink {
            ResearchBriefsScreen(
                viewModel: briefsViewModel,
                savedLinksViewModel: viewModel,
                placesViewModel: placesViewModel
            )
        } label: {
            AdaptiveRow(horizontalSpacing: 12, verticalSpacing: 6) {
                Label("专题简报", systemImage: "text.book.closed")
                    .font(.headline)
                    .foregroundStyle(.primary)
            } trailing: {
                HStack(spacing: 6) {
                    Text("共 \(briefsViewModel.briefs.count) 份简报")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.indigo)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .placeSectionCard(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("savedLinks.openBriefs")
        .accessibilityLabel("专题简报")
        .accessibilityValue("共 \(briefsViewModel.briefs.count) 份简报")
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
            .placeSectionCard(minHeight: 44)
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
        .placeSectionCard()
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
        .placeSectionCard()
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
        .placeSectionCard()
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
            .placeSectionCard(minHeight: 44)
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
    let highlightedQuote: String?
    let highlightedUTF16Location: Int?
    let highlightedUTF16Length: Int?
    let citedSourceVersion: Int?
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    @State private var placeNameDraft: String = ""
    @State private var placeCityDraft: String = ""
    @State private var placeFeedbackNotice: String?
    @State private var showingDeleteConfirmation = false
    @State private var isEditingExcerpt = false
    @State private var excerptDraft: String = ""
    @State private var excerptFeedbackNotice: String?

    init(
        viewModel: SavedLinksViewModel,
        linkId: UUID,
        placesViewModel: PlacesViewModel? = nil,
        highlightedQuote: String? = nil,
        highlightedUTF16Location: Int? = nil,
        highlightedUTF16Length: Int? = nil,
        citedSourceVersion: Int? = nil
    ) {
        self.viewModel = viewModel
        self.linkId = linkId
        self.placesViewModel = placesViewModel
        self.highlightedQuote = highlightedQuote
        self.highlightedUTF16Location = highlightedUTF16Location
        self.highlightedUTF16Length = highlightedUTF16Length
        self.citedSourceVersion = citedSourceVersion
    }

    private var link: SavedLink? {
        viewModel.link(id: linkId)
    }

    var body: some View {
        ScrollView {
            if let link {
                VStack(alignment: .leading, spacing: 12) {
                    if let errorMessage = viewModel.errorMessage {
                        SharedLinkErrorCard(message: errorMessage, accessibilityIdentifier: "savedLink.error")
                    }
                    excerptCard(link)
                    briefSendableCard(link)
                    originalLinkCard(link)
                    if let placesViewModel {
                        placesTaggingCard(link: link, placesViewModel: placesViewModel)
                    }
                    metadataCard(link)
                    receiptCard(link)
                    deleteCard(link)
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
        .confirmationDialog(
            "删除这条收藏？",
            isPresented: $showingDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button("删除收藏", role: .destructive) {
                if viewModel.deleteLink(id: linkId) {
                    _ = placesViewModel?.loadPlaces()
                    dismiss()
                }
            }
            .accessibilityIdentifier("savedLink.confirmDeleteButton")
            Button("取消", role: .cancel) {}
        } message: {
            Text("删除收藏后，已关联的地点与到访记录仍会保留，用户摘录不会丢失；关联专题简报中引用此收藏的段落会立即隐去")
        }
        .sheet(isPresented: $isEditingExcerpt) {
            NavigationStack {
                VStack(alignment: .leading, spacing: 12) {
                    Text("编辑摘录后将升级摘录版本，引用此摘录的专题简报会提示重新生成。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if let errorMessage = viewModel.errorMessage {
                        SharedLinkErrorCard(
                            message: errorMessage,
                            accessibilityIdentifier: "savedLink.excerptEditor.error"
                        )
                    }

                    TextEditor(text: $excerptDraft)
                        .font(.body)
                        .frame(minHeight: 160)
                        .padding(8)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color(.secondarySystemGroupedBackground))
                        )
                        .accessibilityIdentifier("savedLink.excerptEditor.textEditor")

                    Spacer()
                }
                .padding(16)
                .background(Color(.systemGroupedBackground).ignoresSafeArea())
                .navigationTitle("编辑摘录")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") {
                            viewModel.clearError()
                            isEditingExcerpt = false
                        }
                        .accessibilityIdentifier("savedLink.excerptEditor.cancelButton")
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") {
                            if let updated = viewModel.updateExcerpt(linkId: linkId, newText: excerptDraft) {
                                excerptFeedbackNotice = "已保存第 \(updated.excerptVersion) 版摘录"
                                isEditingExcerpt = false
                            }
                        }
                        .accessibilityIdentifier("savedLink.excerptEditor.saveButton")
                    }
                }
            }
        }
    }

    private func briefSendableCard(_ link: SavedLink) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(
                "允许用于专题简报",
                isOn: Binding(
                    get: { link.isSendableByUser },
                    set: { newValue in
                        _ = viewModel.setSavedLinkBriefSendable(id: link.id, sendable: newValue)
                    }
                )
            )
            .font(.subheadline.weight(.semibold))
            .tint(.indigo)
            .frame(minHeight: 44)
            .accessibilityIdentifier("savedLink.briefSendableToggle")

            Text(
                link.isSendableByUser
                    ? "开启后可在「专题简报」中主动勾选此摘录；关闭后会保留原收藏，并立即隐去简报中引用此摘录的段落。"
                    : "已关闭用于专题简报；原收藏完整保留，引用此摘录的简报段落已隐去且不再允许选入新简报。"
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("savedLink.briefSendableNote")
        }
        .placeSectionCard()
    }

    private func deleteCard(_ link: SavedLink) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("管理收藏")
                .font(.headline)
                .foregroundStyle(.secondary)

            Button(role: .destructive) {
                showingDeleteConfirmation = true
            } label: {
                Label("删除收藏", systemImage: "trash")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .padding(.horizontal, 12)
            }
            .buttonStyle(.bordered)
            .tint(.red)
            .accessibilityIdentifier("savedLink.deleteButton")

            Text("删除收藏后，已关联的地点与到访记录仍会保留，用户摘录不会丢失。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .placeSectionCard()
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
        .placeSectionCard()
    }

    private func excerptCard(_ link: SavedLink) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                HStack(spacing: 8) {
                    Text("摘录")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                    if link.hasExcerpt {
                        Text("第 \(link.excerptVersion) 版")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.indigo)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(Color.indigo.opacity(0.12))
                            )
                            .accessibilityIdentifier("savedLink.excerptVersion")
                    }
                }
            } trailing: {
                Button {
                    viewModel.clearError()
                    excerptDraft = link.combinedExcerptText
                    isEditingExcerpt = true
                } label: {
                    Label("编辑摘录", systemImage: "pencil")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 10)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.bordered)
                .tint(.indigo)
                .frame(minWidth: 44, minHeight: 44)
                .accessibilityIdentifier("savedLink.editExcerptButton")
            }

            if let highlightedQuote, !highlightedQuote.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Label("专题简报引用片段", systemImage: "quote.opening")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.indigo)
                    Text("「\(highlightedQuote)」")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let citedSourceVersion, link.excerptVersion != citedSourceVersion {
                        Label(
                            "该引用来自第 \(citedSourceVersion) 版摘录，当前已更新为第 \(link.excerptVersion) 版",
                            systemImage: "exclamationmark.triangle"
                        )
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("savedLink.citationVersionMismatchNotice")
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.indigo.opacity(0.12))
                )
                .accessibilityIdentifier("savedLink.highlightedCitation")
            }

            if let excerptFeedbackNotice {
                Label(excerptFeedbackNotice, systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.indigo)
                    .accessibilityIdentifier("savedLink.excerptFeedback")
            }

            if link.excerpts.count > 1 {
                Text("共 \(link.excerpts.count) 条摘录")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("savedLink.excerptCount")
            }

            highlightedExcerptText(for: link)
                .font(.body)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("savedLink.excerpt")
        }
        .placeSectionCard()
    }

    private func highlightedExcerptText(for link: SavedLink) -> Text {
        guard link.hasExcerpt else {
            return Text(SharedLinkPresentation.missingExcerptText).foregroundColor(.secondary)
        }
        let fullText = link.combinedExcerptText
        guard let quote = highlightedQuote, !quote.isEmpty else {
            return Text(fullText).foregroundColor(.primary)
        }
        if let citedSourceVersion, link.excerptVersion != citedSourceVersion {
            return Text(fullText).foregroundColor(.primary)
        }
        let resolvedRange: Range<String.Index>?
        if let location = highlightedUTF16Location,
           let length = highlightedUTF16Length {
            let span = BriefCitationSpan(
                savedLinkId: link.id,
                sourceVersion: citedSourceVersion ?? link.excerptVersion,
                quotedSpan: quote,
                utf16Location: location,
                utf16Length: length
            )
            if span.validatedSubstring(in: fullText) != nil {
                resolvedRange = span.stringRange(in: fullText)
            } else {
                resolvedRange = nil
            }
        } else {
            resolvedRange = fullText.range(of: quote)
        }
        guard let range = resolvedRange else {
            return Text(fullText).foregroundColor(.primary)
        }
        var attributed = AttributedString(fullText)
        if let attrRange = Range(range, in: attributed) {
            attributed[attrRange].backgroundColor = Color.indigo.opacity(0.22)
            attributed[attrRange].foregroundColor = .primary
        }
        return Text(attributed)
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
        .placeSectionCard()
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
        .placeSectionCard()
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
        .placeSectionCard()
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
