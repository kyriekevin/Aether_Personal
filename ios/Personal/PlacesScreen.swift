import SwiftUI
import PersonalCore

struct PlacesScreen: View {
    @Bindable var viewModel: PlacesViewModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                searchAndFilterCard
                visitStatsCard

                if let errorMessage = viewModel.errorMessage {
                    SharedLinkErrorCard(message: errorMessage, accessibilityIdentifier: "places.error")
                }

                if viewModel.places.isEmpty {
                    emptyCard
                } else if viewModel.filteredPlaces.isEmpty {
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
        .navigationTitle("地点清单")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { _ = viewModel.loadPlaces() }
    }

    /// Public UI-level city filter action shared by the city filter chips and the Release
    /// performance benchmark.
    @discardableResult
    func performFilterByCity(_ city: String?) -> Bool {
        viewModel.applyFilter(city: city)
    }

    private var searchAndFilterCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                Label("搜索与筛选", systemImage: "magnifyingglass")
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
                    .accessibilityIdentifier("places.searchClear")
                    .accessibilityLabel("清除搜索")
                }
            }

            TextField("按地点名、城市或摘录搜索", text: $viewModel.searchText)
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
                .accessibilityIdentifier("places.searchField")
                .accessibilityLabel("搜索地点")

            VStack(alignment: .leading, spacing: 6) {
                AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                    Text("按城市筛选")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                } trailing: {
                    if viewModel.hasActiveFilters {
                        Button {
                            _ = viewModel.resetFilters()
                        } label: {
                            Text("重置筛选")
                                .font(.subheadline.weight(.semibold))
                                .frame(minWidth: 44, minHeight: 44)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.indigo)
                        .accessibilityIdentifier("places.filter.reset")
                        .accessibilityLabel("重置筛选")
                    }
                }

                chipContainer {
                    filterChip(
                        title: "全部城市",
                        systemImage: "building.2",
                        isSelected: viewModel.selectedCity == nil,
                        identifier: "places.filter.city.all"
                    ) {
                        _ = performFilterByCity(nil)
                    }

                    ForEach(viewModel.availableCities, id: \.self) { city in
                        filterChip(
                            title: city,
                            systemImage: "mappin.and.ellipse",
                            isSelected: viewModel.selectedCity == city,
                            identifier: "places.filter.city.\(city)"
                        ) {
                            _ = performFilterByCity(city)
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("按状态筛选")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                chipContainer {
                    ForEach(PlaceFilterStatus.allCases) { status in
                        filterChip(
                            title: status.displayTitle,
                            systemImage: status.systemImage,
                            isSelected: viewModel.selectedStatus == status,
                            identifier: "places.filter.status.\(status.rawValue)"
                        ) {
                            viewModel.selectedStatus = status
                        }
                    }
                }
            }

            if !viewModel.availableYears.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("按到访年份筛选")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    chipContainer {
                        filterChip(
                            title: "全部年份",
                            systemImage: "calendar",
                            isSelected: viewModel.selectedYear == nil,
                            identifier: "places.filter.year.all"
                        ) {
                            viewModel.selectedYear = nil
                        }

                        ForEach(viewModel.availableYears, id: \.self) { year in
                            filterChip(
                                title: "\(year)年",
                                systemImage: "calendar.badge.checkmark",
                                isSelected: viewModel.selectedYear == year,
                                identifier: "places.filter.year.\(year)"
                            ) {
                                viewModel.selectedYear = year
                            }
                        }
                    }
                }
            }
        }
        .placeSectionCard()
    }

    @ViewBuilder
    private func chipContainer<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 10) {
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            WrappingRowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                content()
            }
        }
    }

    private func filterChip(
        title: String,
        systemImage: String,
        isSelected: Bool,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.subheadline.weight(isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(
                    maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : nil,
                    minHeight: 44,
                    alignment: .leading
                )
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(isSelected ? Color.indigo : Color(.tertiarySystemGroupedBackground))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(isSelected ? Color.indigo : Color(.separator), lineWidth: 1)
                )
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
        .accessibilityLabel(title)
        .accessibilityValue(isSelected ? "已选" : "未选")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var visitStatsCard: some View {
        let stats = viewModel.visitStats
        return VStack(alignment: .leading, spacing: 10) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                Label("按城市与年份到访统计", systemImage: "chart.bar.doc.horizontal")
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            } trailing: {
                Text("已到访 \(stats.totalVisitedCount) 处")
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.indigo)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color.indigo.opacity(0.12))
                    )
                    .accessibilityIdentifier("places.stats.total")
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text(cityStatsSummaryText(stats))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(stats.byCity.isEmpty ? Color.secondary : Color.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("places.stats.byCity")

                Text(yearStatsSummaryText(stats))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(stats.byYear.isEmpty ? Color.secondary : Color.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("places.stats.byYear")

                if !stats.byCityAndYear.isEmpty {
                    Text(cityAndYearStatsSummaryText(stats))
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("places.stats.byCityAndYear")
                }
            }

            Text("仅统计主动确认已到访的地点；取消计划与想去清单不计入到访统计。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .placeSectionCard()
    }

    private func cityStatsSummaryText(_ stats: PlaceVisitStats) -> String {
        guard !stats.byCity.isEmpty else {
            return "按城市：暂无已到访记录"
        }
        let items = stats.byCity.map { "\($0.city) \($0.count) 处" }.joined(separator: " · ")
        return "按城市：\(items)"
    }

    private func yearStatsSummaryText(_ stats: PlaceVisitStats) -> String {
        guard !stats.byYear.isEmpty else {
            return "按年份：暂无已到访记录"
        }
        let items = stats.byYear.map { "\($0.year)年 \($0.count) 处" }.joined(separator: " · ")
        return "按年份：\(items)"
    }

    private func cityAndYearStatsSummaryText(_ stats: PlaceVisitStats) -> String {
        let items = stats.byCityAndYear
            .map { "\($0.year)年 · \($0.city) \($0.count) 处" }
            .joined(separator: "；")
        return "按城市×年份：\(items)"
    }

    private var resultsHeader: some View {
        AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
            Text("筛选结果")
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
        } trailing: {
            Text("\(viewModel.filteredPlaces.count) 处")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("places.count")
        }
    }

    private var resultsList: some View {
        LazyVStack(alignment: .leading, spacing: 12) {
            ForEach(viewModel.filteredPlaces) { place in
                PlaceRowCard(place: place, viewModel: viewModel)
            }
        }
    }

    private var emptyCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("还没有地点记录", systemImage: "mappin.and.ellipse")
                .font(.headline)
            Text("打开任意一条收藏链接，在详情里手动填写地点名称和城市，就能把它加入想去清单；收藏过不等于去过。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .placeSectionCard()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("places.emptyState")
    }

    private var noResultsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("没有匹配的地点", systemImage: "magnifyingglass")
                .font(.headline)
            Text("可以切换城市、状态或年份筛选，或清除搜索关键词查看全部地点。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .placeSectionCard()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("places.noResults")
    }
}

private struct PlaceRowCard: View {
    let place: Place
    let viewModel: PlacesViewModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        NavigationLink {
            PlaceDetailScreen(viewModel: viewModel, placeId: place.id)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                    Text(place.name)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("places.row.name")
                } trailing: {
                    PlaceCityBadge(city: place.city)
                        .accessibilityIdentifier("places.row.city")
                }

                AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                    PlaceStatusBadge(status: place.status)
                        .accessibilityIdentifier("places.row.status")
                } trailing: {
                    if let firstVisitedDay = place.firstVisitedDayText {
                        Text("首次到访：\(firstVisitedDay)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("places.row.firstVisitedDay")
                    }
                }

                Text(place.sourceExcerptDisplayText)
                    .font(.subheadline)
                    .foregroundStyle(place.hasSourceExcerpt ? Color.primary : Color.secondary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("places.row.excerpt")

                if place.linkMarkedUnavailable {
                    Label("原链接不可用，已保留摘录", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .placeSectionCard(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("places.row")
        .accessibilityLabel("\(place.name)，\(place.city)，\(place.status.displayTitle)")
        .accessibilityValue(place.firstVisitedDayText.map { "首次到访 \($0)" } ?? place.sourceExcerptDisplayText)
        .accessibilityHint("轻点查看地点详情与来源摘录")
    }
}

struct PlaceCityBadge: View {
    let city: String
    var font: Font = .caption.weight(.semibold)

    var body: some View {
        Label(city, systemImage: "mappin.and.ellipse")
            .font(font)
            .foregroundStyle(.indigo)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(
                Capsule(style: .continuous)
                    .fill(Color.indigo.opacity(0.12))
            )
    }
}

struct PlaceStatusBadge: View {
    let status: PlaceVisitStatus

    private var foregroundColor: Color {
        switch status {
        case .wantToGo:
            return .indigo
        case .visited:
            return .green
        case .canceled:
            return .orange
        }
    }

    var body: some View {
        Label(status.displayTitle, systemImage: status.systemImage)
            .font(.caption.weight(.semibold))
            .foregroundStyle(foregroundColor)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(
                Capsule(style: .continuous)
                    .fill(foregroundColor.opacity(0.14))
            )
    }
}

extension View {
    func placeSectionCard(minHeight: CGFloat? = nil) -> some View {
        padding(16)
            .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )
    }
}
