import SwiftUI
import UIKit
import PersonalCore

/// Compact quick coffee card for the timeline. At standard text size the tap button, today
/// count, dose summary, receipt, undo button and error line all fit in the first viewport below
/// the calendar, so one tap gives immediate visible feedback without scrolling.
struct QuickCoffeeCardView: View {
    let viewModel: QuickCoffeeViewModel
    let snapshot: QuickCoffeeSnapshot
    let todayTotalCups: Int
    let idPrefix: String
    let showsCardChrome: Bool
    let onTap: () -> Void
    let onUndo: () -> Void

    @State private var isDetailExpanded = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(
        viewModel: QuickCoffeeViewModel,
        snapshot: QuickCoffeeSnapshot,
        todayTotalCups: Int,
        idPrefix: String = "timeline.quickCoffee",
        showsCardChrome: Bool = true,
        onTap: @escaping () -> Void,
        onUndo: @escaping () -> Void
    ) {
        self.viewModel = viewModel
        self.snapshot = snapshot
        self.todayTotalCups = todayTotalCups
        self.idPrefix = idPrefix
        self.showsCardChrome = showsCardChrome
        self.onTap = onTap
        self.onUndo = onUndo
    }

    private var isViewingToday: Bool {
        snapshot.day == viewModel.today
    }

    static func confirmedReceiptText(todayTotalCups: Int) -> String {
        "已记 1 杯咖啡，今天共 \(todayTotalCups) 杯"
    }

    var body: some View {
        let content = VStack(alignment: .leading, spacing: 6) {
            headerRow
            actionRow

            if let errorMessage = viewModel.errorMessage {
                statusLine(
                    errorMessage,
                    systemImage: "exclamationmark.triangle.fill",
                    identifier: "\(idPrefix).error"
                )
            } else if let storageError = viewModel.storageErrorMessage {
                statusLine(
                    storageError,
                    systemImage: "externaldrive.badge.exclamationmark",
                    identifier: "\(idPrefix).storageError"
                )
            }

            if isViewingToday, let latest = viewModel.latestTodayLog {
                let confirmed = latest.state == .confirmed
                let receiptText = confirmed
                    ? Self.confirmedReceiptText(todayTotalCups: todayTotalCups)
                    : "已撤回这一杯，今天共 \(todayTotalCups) 杯"
                Label(
                    receiptText,
                    systemImage: confirmed ? "checkmark.circle.fill" : "arrow.uturn.backward.circle.fill"
                )
                .font(.footnote.weight(.medium).monospacedDigit())
                .foregroundStyle(.indigo)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("\(idPrefix).receipt")
            }

            if isDetailExpanded {
                detailSection
            }
        }

        Group {
            if showsCardChrome {
                content
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(Color(.secondarySystemGroupedBackground))
                    )
            } else {
                content
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("\(idPrefix).card")
    }

    private var headerRow: some View {
        AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
            headerSummary
        } trailing: {
            detailToggle
        }
    }

    private var headerSummary: some View {
        VStack(alignment: .leading, spacing: 2) {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 2) {
                    coffeeTitle
                    todayCountText
                }
            } else {
                HStack(spacing: 6) {
                    coffeeTitle
                    todayCountText
                }
            }
            Text(snapshot.doseSummaryText)
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("\(idPrefix).doseSummary")
        }
    }

    private var coffeeTitle: some View {
        Label("咖啡", systemImage: "cup.and.saucer.fill")
            .font(.subheadline.weight(.semibold))
            .fixedSize(horizontal: false, vertical: true)
    }

    private var todayCountText: some View {
        let countLabel = isViewingToday
            ? "今天 \(snapshot.totalCups) 杯"
            : "\(snapshot.day.month)月\(snapshot.day.day)日 \(snapshot.totalCups) 杯"
        return Text(countLabel)
            .font(.headline.weight(.semibold).monospacedDigit())
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("\(idPrefix).todayCount")
    }

    private var detailToggle: some View {
        Button {
            isDetailExpanded.toggle()
        } label: {
            Label(
                isDetailExpanded ? "收起明细" : "展开明细",
                systemImage: isDetailExpanded ? "chevron.up" : "chevron.down"
            )
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.indigo)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 8)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("\(idPrefix).detailToggle")
        .accessibilityLabel(isDetailExpanded ? "收起明细" : "展开明细")
        .accessibilityValue(isDetailExpanded ? "已展开" : "已收起")
    }

    @ViewBuilder
    private var actionRow: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 6) {
                tapButton
                if isViewingToday && viewModel.canUndoLatestTap {
                    undoButton
                }
            }
        } else {
            HStack(spacing: 8) {
                tapButton
                if isViewingToday && viewModel.canUndoLatestTap {
                    undoButton
                }
            }
        }
    }

    private var tapButton: some View {
        Button(action: onTap) {
            Label("记一杯咖啡", systemImage: "plus.circle.fill")
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 44)
                .padding(.horizontal, 8)
        }
        .buttonStyle(.borderedProminent)
        .tint(.indigo)
        .accessibilityIdentifier("\(idPrefix).tapButton")
        .accessibilityLabel("记一杯咖啡")
    }

    private var undoButton: some View {
        Button(action: onUndo) {
            Text("撤回这一杯")
                .font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .frame(minWidth: 72, minHeight: 44)
                .padding(.horizontal, 8)
        }
        .buttonStyle(.bordered)
        .tint(.indigo)
        .accessibilityIdentifier("\(idPrefix).undo")
        .accessibilityLabel("撤回这一杯")
    }

    private func statusLine(_ message: String, systemImage: String, identifier: String) -> some View {
        Label(message, systemImage: systemImage)
            .font(.footnote)
            .foregroundStyle(.primary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier(identifier)
    }

    @ViewBuilder
    private var detailSection: some View {
        Divider()
        if snapshot.detailItems.isEmpty {
            Text(isViewingToday ? "今天还没有已确认的咖啡" : "该日还没有已确认的咖啡")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("\(idPrefix).detailEmpty")
        } else {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(snapshot.detailItems) { item in
                    Text(item.summaryText)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("\(idPrefix).detailItem")
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("\(idPrefix).detail")
        }
        Text("只计已确认杯数；未填写的剂量显示未知，不会估算。仅存本机。")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("\(idPrefix).detailNote")
    }
}

extension TimelineScreen {
    /// The exact action wired to the one-tap coffee button; also the measured tap for AC5.
    @MainActor
    @discardableResult
    func performQuickCoffeeTapAction() -> QuickCoffeeRecordReceipt? {
        guard let quickCoffeeViewModel else { return nil }
        let receipt = quickCoffeeViewModel.recordTap()
        if receipt != nil {
            let day = quickCoffeeViewModel.today
            if viewModel.selectedDay != day {
                viewModel.selectDay(day)
            }
            let snapshot = viewModel.quickCoffeeSnapshot(on: day, logs: quickCoffeeViewModel.logs)
            announceQuickCoffee(QuickCoffeeCardView.confirmedReceiptText(todayTotalCups: snapshot.totalCups))
        } else if let errorMessage = quickCoffeeViewModel.errorMessage {
            announceQuickCoffee(errorMessage)
        }
        return receipt
    }

    /// The exact action wired to the immediate undo button on the latest tap receipt.
    @MainActor
    @discardableResult
    func performQuickCoffeeUndoAction() -> QuickCoffeeLog? {
        guard let quickCoffeeViewModel else { return nil }
        let log = quickCoffeeViewModel.undoLastTap()
        if let log, log.state == .undone {
            announceQuickCoffee("已撤回这一杯")
        } else if let errorMessage = quickCoffeeViewModel.errorMessage {
            announceQuickCoffee(errorMessage)
        }
        return log
    }

    /// Shared accessibility announcement used by quick coffee tap and undo actions.
    @MainActor
    func announceQuickCoffee(_ message: String) {
        UIAccessibility.post(notification: .announcement, argument: message)
    }
}
