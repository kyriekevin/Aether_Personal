import SwiftUI

/// Watch one-tap coffee capture screen shared between `PersonalWatch` (watchOS) and the Release
/// confirmation latency benchmark (`WatchCoffeePerfTests`).
public struct WatchCoffeeQuickView: View {
    @Bindable var viewModel: WatchCoffeeViewModel

    public init(viewModel: WatchCoffeeViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                headerRow
                statusPill
                primaryTapButton

                if viewModel.pendingCount > 0 && viewModel.isConnected && !viewModel.isDeliveryPaused {
                    retryButton
                }

                countsRow
                pauseRollbackSection

                if let errorMessage = viewModel.errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("watch.coffee.error")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("watch.coffee.screen")
    }

    /// Pure SwiftUI confirmation summary (header + status pill + counts) exposed for native
    /// watchOS `ImageRenderer` verification without `ScrollView` / `Toggle` flattening restrictions.
    public var confirmationStatusSnapshotView: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerRow
            statusPill
            countsRow
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var headerRow: some View {
        HStack(spacing: 6) {
            Image(systemName: "cup.and.saucer.fill")
                .foregroundStyle(.indigo)
                .accessibilityHidden(true)
            Text("咖啡捷径")
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Text(viewModel.isConnected ? "已连" : "离线")
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                    Capsule()
                        .fill(viewModel.isConnected ? Color.indigo.opacity(0.18) : Color.secondary.opacity(0.22))
                )
                .accessibilityIdentifier("watch.coffee.connectionBadge")
        }
    }

    private var statusPill: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(viewModel.statusTitle, systemImage: viewModel.statusSystemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(statusForeground)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("watch.coffee.statusTitle")

            Text(viewModel.statusDetailText)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("watch.coffee.statusDetail")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(statusBackground)
        )
    }

    private var statusForeground: Color {
        if viewModel.isDeliveryPaused || viewModel.activePairedDeviceEpochId == nil {
            return .orange
        }
        if viewModel.pendingCount > 0 {
            return .indigo
        }
        return .primary
    }

    private var statusBackground: Color {
        if viewModel.isDeliveryPaused || viewModel.activePairedDeviceEpochId == nil {
            return Color.orange.opacity(0.16)
        }
        if viewModel.pendingCount > 0 {
            return Color.indigo.opacity(0.16)
        }
        return Color.secondary.opacity(0.14)
    }

    private var primaryTapButton: some View {
        Button {
            _ = viewModel.tapRecordCoffee()
        } label: {
            Label("记一杯咖啡", systemImage: "plus.circle.fill")
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.borderedProminent)
        .tint(.indigo)
        .accessibilityIdentifier("watch.coffee.tapButton")
        .accessibilityLabel("记一杯咖啡")
    }

    private var retryButton: some View {
        Button {
            _ = viewModel.flushPendingDeliveries(force: true)
        } label: {
            Label("重试发送到手机", systemImage: "arrow.clockwise")
                .font(.footnote.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .tint(.indigo)
        .accessibilityIdentifier("watch.coffee.retryButton")
    }

    private var pendingCountLabel: some View {
        Text("待送达 \(viewModel.pendingCount)")
            .font(.caption.weight(.semibold).monospacedDigit())
            .foregroundStyle(viewModel.pendingCount > 0 ? Color.indigo : Color.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("watch.coffee.pendingCount")
    }

    private var deliveredCountLabel: some View {
        Text("已到手机 \(viewModel.deliveredCount)")
            .font(.caption.weight(.semibold).monospacedDigit())
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("watch.coffee.deliveredCount")
    }

    private var countsRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                pendingCountLabel
                Spacer(minLength: 4)
                deliveredCountLabel
            }
            VStack(alignment: .leading, spacing: 4) {
                pendingCountLabel
                deliveredCountLabel
            }
        }
        .padding(.horizontal, 4)
    }

    private var pauseRollbackSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(
                isOn: Binding(
                    get: { viewModel.isDeliveryPaused },
                    set: { newValue in
                        _ = viewModel.setDeliveryPaused(newValue)
                    }
                )
            ) {
                Text("停止传递")
                    .font(.caption.weight(.semibold))
            }
            .tint(.orange)
            .accessibilityIdentifier("watch.coffee.pauseToggle")

            Text("暂停后停止发往手机，保留手表未送达记录。")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.secondary.opacity(0.12))
        )
    }
}
