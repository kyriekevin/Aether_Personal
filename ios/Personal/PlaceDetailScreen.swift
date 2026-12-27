import SwiftUI
import PersonalCore

struct PlaceDetailScreen: View {
    @Bindable var viewModel: PlacesViewModel
    let placeId: UUID
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var draftName: String = ""
    @State private var draftCity: String = ""
    @State private var selectedVisitDate: Date = Date()
    @State private var hasLoadedDraft = false
    @State private var feedbackNotice: String?

    private var place: Place? {
        viewModel.place(id: placeId)
    }

    var body: some View {
        ScrollView {
            if let place {
                VStack(alignment: .leading, spacing: 12) {
                    summaryCard(place)

                    if let feedbackNotice {
                        noticeBanner(feedbackNotice)
                    }

                    if let errorMessage = viewModel.errorMessage {
                        SharedLinkErrorCard(message: errorMessage, accessibilityIdentifier: "place.detail.error")
                    }

                    visitActionsCard(place)
                    editDetailsCard(place)
                    sourceProvenanceCard(place)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .onAppear {
                    syncDrafts(from: place, force: !hasLoadedDraft)
                }
                .onChange(of: place) { _, updated in
                    syncDrafts(from: updated, force: true)
                }
            } else {
                Text("未找到这个地点")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .padding(16)
                    .accessibilityIdentifier("place.detail.notFound")
            }
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("地点详情")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func syncDrafts(from place: Place, force: Bool) {
        guard force else { return }
        draftName = place.name
        draftCity = place.city
        let targetDay = place.firstVisitedDay ?? viewModel.today
        selectedVisitDate = targetDay.pickerDate(in: viewModel.timeZone) ?? Date()
        hasLoadedDraft = true
    }

    private func summaryCard(_ place: Place) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 6) {
                Text(place.name)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("place.detail.name")
            } trailing: {
                Label(place.city, systemImage: "mappin.and.ellipse")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.indigo)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color.indigo.opacity(0.12))
                    )
                    .accessibilityIdentifier("place.detail.city")
            }

            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 6) {
                PlaceStatusBadge(status: place.status)
                    .accessibilityIdentifier("place.detail.status")
            } trailing: {
                if let firstVisitedDay = place.firstVisitedDayText {
                    Text("首次到访：\(firstVisitedDay)")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.primary)
                        .accessibilityIdentifier("place.detail.firstVisitedDay")
                } else {
                    Text("尚未确认到访")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("place.detail.firstVisitedDay")
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private func visitActionsCard(_ place: Place) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("到访状态与计划")
                .font(.headline)
                .foregroundStyle(.secondary)

            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 6) {
                    Text("首次到访日期")
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    DatePicker(
                        "首次到访日期",
                        selection: $selectedVisitDate,
                        displayedComponents: [.date]
                    )
                    .labelsHidden()
                    .environment(\.timeZone, viewModel.timeZone)
                    .frame(minHeight: 44, alignment: .leading)
                    .accessibilityIdentifier("place.detail.visitDatePicker")
                }
            } else {
                DatePicker(
                    "首次到访日期",
                    selection: $selectedVisitDate,
                    displayedComponents: [.date]
                )
                .environment(\.timeZone, viewModel.timeZone)
                .frame(minHeight: 44)
                .accessibilityIdentifier("place.detail.visitDatePicker")
            }

            if place.status != .visited {
                Button {
                    let chosenDay = EventCalendarDay(date: selectedVisitDate, timeZone: viewModel.timeZone)
                    if let updated = viewModel.confirmVisited(id: place.id, visitedDay: chosenDay) {
                        feedbackNotice = "已确认到访（首次到访：\(updated.firstVisitedDayText ?? chosenDay.isoString)）"
                    }
                } label: {
                    Label("确认已到访", systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .padding(.horizontal, 12)
                }
                .buttonStyle(.borderedProminent)
                .tint(.indigo)
                .accessibilityIdentifier("place.detail.confirmVisitedButton")
            } else {
                Button {
                    let chosenDay = EventCalendarDay(date: selectedVisitDate, timeZone: viewModel.timeZone)
                    if let updated = viewModel.confirmVisited(id: place.id, visitedDay: chosenDay) {
                        feedbackNotice = "已更新首次到访日期为 \(updated.firstVisitedDayText ?? chosenDay.isoString)"
                    }
                } label: {
                    Label("更新首次到访日期", systemImage: "calendar.badge.checkmark")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .padding(.horizontal, 12)
                }
                .buttonStyle(.bordered)
                .tint(.indigo)
                .accessibilityIdentifier("place.detail.updateVisitDateButton")

                Button {
                    if viewModel.undoVisit(id: place.id) != nil {
                        feedbackNotice = "已撤销到访，到访统计已回退"
                    }
                } label: {
                    Label("撤销到访", systemImage: "arrow.uturn.backward.circle")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .padding(.horizontal, 12)
                }
                .buttonStyle(.bordered)
                .tint(.indigo)
                .accessibilityIdentifier("place.detail.undoVisitButton")
            }

            if place.status != .canceled {
                Button {
                    if viewModel.cancelPlan(id: place.id) != nil {
                        feedbackNotice = "已取消计划，不计入到访，原收藏链接不受影响"
                    }
                } label: {
                    Label("取消计划", systemImage: "xmark.circle")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .padding(.horizontal, 12)
                }
                .buttonStyle(.bordered)
                .tint(.secondary)
                .accessibilityIdentifier("place.detail.cancelPlanButton")
            } else {
                Button {
                    if viewModel.restoreToWantToGo(id: place.id) != nil {
                        feedbackNotice = "已重新加入想去清单"
                    }
                } label: {
                    Label("重新加入想去", systemImage: "bookmark.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .padding(.horizontal, 12)
                }
                .buttonStyle(.bordered)
                .tint(.indigo)
                .accessibilityIdentifier("place.detail.restoreWantToGoButton")
            }

            Text("只有主动点「确认已到访」才会记录到访日期并计入统计；取消计划和删除收藏相互独立。")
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

    private func editDetailsCard(_ place: Place) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("修改地点与城市")
                .font(.headline)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 6) {
                Text("地点名称")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("填写地点名称", text: $draftName)
                    .font(.body)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .frame(minHeight: 44)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color(.tertiarySystemGroupedBackground))
                    )
                    .accessibilityIdentifier("place.detail.nameField")
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("所在城市")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("填写所在城市", text: $draftCity)
                    .font(.body)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .frame(minHeight: 44)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color(.tertiarySystemGroupedBackground))
                    )
                    .accessibilityIdentifier("place.detail.cityField")
            }

            Button {
                if viewModel.updatePlaceDetails(id: place.id, name: draftName, city: draftCity) != nil {
                    feedbackNotice = "已保存地点与城市修改"
                }
            } label: {
                Label("保存修改", systemImage: "checkmark")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .padding(.horizontal, 12)
            }
            .buttonStyle(.bordered)
            .tint(.indigo)
            .accessibilityIdentifier("place.detail.saveDetailsButton")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private func sourceProvenanceCard(_ place: Place) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("离线摘录与原始来源")
                .font(.headline)
                .foregroundStyle(.secondary)

            if place.linkMarkedUnavailable {
                Label(
                    "原链接已标记失效或从收藏移除，下方仍保留你保存的摘录与原链接；本应用不自动联网抓取，也不自动定位。",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.footnote)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.orange.opacity(0.14))
                )
                .accessibilityIdentifier("place.detail.linkUnavailableNotice")
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("用户摘录")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(place.sourceExcerptDisplayText)
                    .font(.body)
                    .foregroundStyle(place.hasSourceExcerpt ? Color.primary : Color.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("place.detail.excerpt")
            }

            Divider()

            VStack(alignment: .leading, spacing: 4) {
                Text("来源")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(place.sourceTitleDisplayText)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("place.detail.sourceTitle")
            }

            if place.hasSourceUrl {
                Divider()
                VStack(alignment: .leading, spacing: 4) {
                    Text("原始链接")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(place.sourceUrl)
                        .font(.footnote)
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("place.detail.sourceUrl")
                }

                Button {
                    if let destination = URL(string: place.sourceUrl) {
                        openURL(destination)
                    }
                } label: {
                    Label("打开原始链接", systemImage: "safari")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .padding(.horizontal, 12)
                }
                .buttonStyle(.borderedProminent)
                .tint(.indigo)
                .accessibilityIdentifier("place.detail.openLinkButton")
                .accessibilityHint(place.sourceUrl)

                Button {
                    let nextState = !place.linkMarkedUnavailable
                    if viewModel.setLinkUnavailable(id: place.id, unavailable: nextState) != nil {
                        feedbackNotice = nextState
                            ? "已标记原链接不可访问，本机仍保留摘录与原链接"
                            : "已取消原链接不可访问标记"
                    }
                } label: {
                    Label(
                        place.linkMarkedUnavailable ? "取消原链接失效标记" : "标记原链接失效",
                        systemImage: place.linkMarkedUnavailable ? "link" : "link.badge.plus"
                    )
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .padding(.horizontal, 12)
                }
                .buttonStyle(.bordered)
                .tint(.secondary)
                .accessibilityIdentifier("place.detail.toggleLinkUnavailableButton")
            }

            Text("地点与摘录仅存在本机，不自动联网拉取网页，也不请求或读取位置权限。")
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

    private func noticeBanner(_ text: String) -> some View {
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
            .accessibilityIdentifier("place.detail.feedbackNotice")
    }
}
