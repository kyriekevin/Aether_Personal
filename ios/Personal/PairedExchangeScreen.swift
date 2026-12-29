import SwiftUI
import UIKit
import PersonalCore

struct PairedExchangeScreen: View {
    @Bindable var viewModel: PairedExchangeViewModel
    let spacesViewModel: SpacesViewModel?

    @State private var isPairingSheetPresented = false
    @State private var pairingNameInput = ""
    @State private var pairingDeviceIdInput = ""
    @State private var pairingSecretInput = ""
    @State private var disconnectCandidate: PairedExchangeDevice?

    private var canConfirmPairing: Bool {
        !pairingNameInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !pairingDeviceIdInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    init(
        viewModel: PairedExchangeViewModel,
        spacesViewModel: SpacesViewModel? = nil
    ) {
        self.viewModel = viewModel
        self.spacesViewModel = spacesViewModel
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                headerCard

                if let error = viewModel.errorMessage {
                    errorBanner(error)
                }

                if let disconnectNotice = viewModel.disconnectNotice {
                    disconnectNoticeBanner(disconnectNotice)
                }

                if let status = viewModel.statusMessage {
                    statusBanner(status)
                }

                if !viewModel.isFeatureEnabled {
                    disabledFallbackCard
                } else {
                    if let preview = viewModel.pendingPreview {
                        pendingPreviewCard(preview)
                    }

                    pairedDevicesCard
                    recentTransfersCard
                }

                rollbackSwitchCard
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("配对设备刷新")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            _ = viewModel.reload()
        }
        .sheet(isPresented: $isPairingSheetPresented) {
            pairMacSheet
        }
        .confirmationDialog(
            "断开这台 Mac？",
            isPresented: Binding(
                get: { disconnectCandidate != nil },
                set: { if !$0 { disconnectCandidate = nil } }
            ),
            titleVisibility: .visible,
            presenting: disconnectCandidate
        ) { device in
            Button("断开并清空本机缓存", role: .destructive) {
                _ = viewModel.disconnectDevice(peerDeviceId: device.peerDeviceId)
                _ = spacesViewModel?.loadSources()
                disconnectCandidate = nil
            }
            .accessibilityIdentifier("exchange.disconnect.confirm")

            Button("取消", role: .cancel) {
                disconnectCandidate = nil
            }
            .accessibilityIdentifier("exchange.disconnect.cancel")
        } message: { device in
            Text("将立即撤销「\(device.displayName)」的配对密钥并清空本机已收到的该来源缓存；若 Mac 当前离线，不会远程擦除 Mac 原有数据。")
        }
    }

    // MARK: - Top Header

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 6) {
                Label("已配对单分类刷新", systemImage: "laptopcomputer.and.iphone")
                    .font(.headline)
                    .foregroundStyle(.primary)
            } trailing: {
                let badge = viewModel.statusBadge
                Label(badge.text, systemImage: badge.systemImage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(badge.isProminent ? Color.white : Color.indigo)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(
                        Capsule(style: .continuous)
                            .fill(badge.isProminent ? Color.indigo : Color.indigo.opacity(0.12))
                    )
                    .accessibilityIdentifier("exchange.header.badge")
            }

            Text("仅限本机安全环回验证（双机局域网需两台签名设备授权后开放）；设备授权与每次分类填写项预览分开确认，绝不经过公网服务器。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("exchange.header.description")

            Text("接收设备：\(viewModel.localRecipientDisplayName)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("exchange.header.recipient")

            if viewModel.isFeatureEnabled && viewModel.activeDevice != nil {
                if let port = viewModel.listeningPort {
                    Button {
                        viewModel.stopLoopbackListener()
                    } label: {
                        Label("停止本机环回接收（127.0.0.1:\(port)）", systemImage: "stop.circle")
                            .font(.footnote.weight(.semibold).monospacedDigit())
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("exchange.loopback.stopButton")
                } else {
                    Button {
                        _ = viewModel.startLoopbackListener(port: 0)
                    } label: {
                        Label("启动本机环回接收验证", systemImage: "antenna.radiowaves.left.and.right")
                            .font(.footnote.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .tint(.indigo)
                    .accessibilityIdentifier("exchange.loopback.startButton")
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

    // MARK: - Banners (18 pt radius)

    private func errorBanner(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("exchange.error.message")

            Button("知道了") {
                viewModel.dismissError()
            }
            .font(.subheadline.weight(.semibold))
            .frame(minWidth: 72, minHeight: 44)
            .accessibilityIdentifier("exchange.error.dismiss")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.systemOrange).opacity(0.14))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color(.systemOrange).opacity(0.4), lineWidth: 1)
        )
    }

    private func disconnectNoticeBanner(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("已断开连接说明", systemImage: "wifi.slash")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("exchange.disconnectNotice.text")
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
        .accessibilityIdentifier("exchange.disconnectNotice.banner")
    }

    private func statusBanner(_ message: String) -> some View {
        Label(message, systemImage: "checkmark.circle.fill")
            .font(.footnote.weight(.medium))
            .foregroundStyle(.primary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color.indigo.opacity(0.10))
            )
            .accessibilityIdentifier("exchange.status.banner")
    }

    // MARK: - Step B: Category & Field Preview Approval Card

    private func pendingPreviewCard(_ preview: PendingPairedExchangePreview) -> some View {
        let header = preview.header
        let sampleEntries = Array(preview.package.entries.prefix(5))
        return VStack(alignment: .leading, spacing: 12) {
            Label("待确认的单分类刷新", systemImage: "checkmark.shield.fill")
                .font(.headline)
                .foregroundStyle(.indigo)
                .accessibilityIdentifier("exchange.preview.title")

            Text("请核对发送设备、仅选分类与允许填写项；确认后将一次性更新本机只读缓存，未选分类不会写入。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            previewInfoRow("发送设备", preview.trustedSenderDisplayName, id: "exchange.preview.sender")
            previewInfoRow("接收设备", viewModel.localRecipientDisplayName, id: "exchange.preview.recipient")
            previewInfoRow("仅选分类", "\(header.categoryName)（单分类）", id: "exchange.preview.category")
            previewInfoRow(
                "允许填写项",
                PairedExchangeFieldCopy.summaryLine(for: header.allowedFields),
                id: "exchange.preview.fields"
            )
            previewInfoRow(
                "版本与条目",
                "第 \(header.packageVersion) 版 · 共 \(header.entryCount) 条",
                id: "exchange.preview.versionAndCount",
                monospaced: true
            )
            previewInfoRow(
                "采集时间",
                viewModel.formatObserved(header.observedAt),
                id: "exchange.preview.observedAt",
                monospaced: true
            )

            if preview.isDuplicateAlreadyApplied {
                Label("这一批次此前已完成，确认后不会重复写入条目。", systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(.indigo)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("exchange.preview.duplicateHint")
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("条目预览（前 \(sampleEntries.count) / \(preview.package.entries.count) 条）")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)

                ForEach(sampleEntries, id: \.id) { entry in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.title)
                            .font(.body)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                        if !entry.values.isEmpty {
                            Text(PairedExchangeFieldCopy.formattedValues(entry.values))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("exchange.preview.entry")
                }

                if preview.package.entries.count > sampleEntries.count {
                    Text("其余 \(preview.package.entries.count - sampleEntries.count) 条将在确认后写入")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("exchange.preview.moreEntries")
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Button {
                    _ = confirmPendingRefresh()
                } label: {
                    Label("确认接收本次刷新", systemImage: "checkmark.circle.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .padding(.vertical, 2)
                }
                .buttonStyle(.borderedProminent)
                .tint(.indigo)
                .accessibilityIdentifier("exchange.preview.confirmButton")

                Button {
                    viewModel.cancelPendingPreview()
                } label: {
                    Text("取消本次刷新")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("exchange.preview.cancelButton")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.indigo.opacity(0.45), lineWidth: 1.5)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("exchange.preview.card")
    }

    private func previewInfoRow(
        _ title: String,
        _ value: String,
        id: String,
        monospaced: Bool = false
    ) -> some View {
        AdaptiveRow(horizontalAlignment: .firstTextBaseline, horizontalSpacing: 12, verticalSpacing: 4) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        } trailing: {
            Text(value)
                .font(monospaced ? .subheadline.monospacedDigit() : .subheadline)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(id)
    }

    // MARK: - Step A: Paired Devices Card

    private var pairedDevicesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 6) {
                Label("已配对的 Mac", systemImage: "laptopcomputer")
                    .font(.headline)
                    .foregroundStyle(.primary)
            } trailing: {
                Button {
                    isPairingSheetPresented = true
                } label: {
                    Label("配对新设备", systemImage: "plus.circle")
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                }
                .buttonStyle(.bordered)
                .tint(.indigo)
                .accessibilityIdentifier("exchange.pairNewButton")
            }

            if viewModel.devices.isEmpty {
                Text("尚未配对 Mac。配对时请核对两端显示的 6 位核对码，确保只发给你的这台手机。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("exchange.devices.empty")
            } else {
                ForEach(viewModel.devices) { device in
                    deviceRow(device)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("exchange.devices.card")
    }

    private func deviceRow(_ device: PairedExchangeDevice) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                Text(device.displayName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("exchange.device.name")
            } trailing: {
                let isActive = device.state == .active
                Label(
                    isActive ? "已配对" : "已断开",
                    systemImage: isActive ? "checkmark.circle.fill" : "xmark.circle"
                )
                .font(.caption.weight(.semibold))
                .foregroundStyle(isActive ? Color.indigo : Color.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    Capsule(style: .continuous)
                        .fill(isActive ? Color.indigo.opacity(0.12) : Color(.tertiarySystemGroupedBackground))
                )
                .accessibilityIdentifier("exchange.device.state")
            }

            Text("核对码 \(device.verificationCode)")
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("exchange.device.code")

            if device.state == .active {
                Button(role: .destructive) {
                    disconnectCandidate = device
                } label: {
                    Label("断开配对并清空缓存", systemImage: "wifi.slash")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("exchange.device.disconnectButton")
            } else if let notice = device.revocationNotice {
                Text(notice)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("exchange.device.revokedNotice")
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(.tertiarySystemGroupedBackground))
        )
    }

    // MARK: - Recent Transfers Card

    private var recentTransfersCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("最近刷新记录", systemImage: "clock.arrow.circlepath")
                .font(.headline)
                .foregroundStyle(.primary)

            if viewModel.transfers.isEmpty {
                Text("暂无已接收的配对刷新记录。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("exchange.transfers.empty")
            } else {
                ForEach(viewModel.transfers.prefix(5)) { transfer in
                    VStack(alignment: .leading, spacing: 4) {
                        AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
                            Text("\(transfer.categoryName) · 第 \(transfer.packageVersion) 版")
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.primary)
                        } trailing: {
                            Text("共 \(transfer.entryCount) 条")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.indigo)
                        }
                        Text("允许填写项：\(PairedExchangeFieldCopy.summaryLine(for: transfer.allowedFields))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("采集时间 \(viewModel.formatObserved(transfer.observedAt))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color(.tertiarySystemGroupedBackground))
                    )
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("exchange.transfer.row")
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("exchange.transfers.card")
    }

    // MARK: - Disabled Fallback & Rollback Switch

    private var disabledFallbackCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("配对设备刷新已关闭", systemImage: "doc.text")
                .font(.headline)
                .foregroundStyle(.primary)
            Text("当前已退回文件手动导入模式。你可以返回「空间」页面，使用「从文件导入…」导入合成只读空间包。")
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
        .accessibilityIdentifier("exchange.disabledFallback.card")
    }

    private var rollbackSwitchCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(
                isOn: Binding(
                    get: { viewModel.isFeatureEnabled },
                    set: { _ = viewModel.setFeatureEnabled($0) }
                )
            ) {
                Text("启用配对设备刷新")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
            }
            .tint(.indigo)
            .frame(minHeight: 44)
            .accessibilityIdentifier("exchange.featureToggle")

            Text("关闭后将拒绝新的配对传输并退回合成包手动导入；不影响你已保存的本机原文与结果。")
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

    // MARK: - Pairing Sheet

    private var pairMacSheet: some View {
        NavigationStack {
            Form {
                Section("第一步：确认授权设备") {
                    TextField("例如：我的 MacBook Pro", text: $pairingNameInput)
                        .accessibilityIdentifier("exchange.pairSheet.nameField")
                    TextField("输入 Mac 端显示的设备标识", text: $pairingDeviceIdInput)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .accessibilityIdentifier("exchange.pairSheet.idField")
                    TextField("可选：粘贴 64 位配对密钥（留空自动生成）", text: $pairingSecretInput)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .accessibilityIdentifier("exchange.pairSheet.secretField")
                }
                Section {
                    Text("确认后将为这台 Mac 生成或绑定独立本机密钥与 6 位核对码；后续每次刷新仍需单独预览分类与填写项。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("配对 Mac")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        pairingNameInput = ""
                        pairingDeviceIdInput = ""
                        pairingSecretInput = ""
                        isPairingSheetPresented = false
                    }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("exchange.pairSheet.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("确认配对") {
                        let trimmedSecret = pairingSecretInput.trimmingCharacters(in: .whitespacesAndNewlines)
                        let secret = trimmedSecret.isEmpty
                            ? PairedExchangeProtocol.generatePairingSecretHex()
                            : trimmedSecret
                        if viewModel.pairMac(
                            peerDeviceId: pairingDeviceIdInput,
                            displayName: pairingNameInput,
                            pairingSecretHex: secret
                        ) != nil {
                            pairingNameInput = ""
                            pairingDeviceIdInput = ""
                            pairingSecretInput = ""
                            isPairingSheetPresented = false
                        }
                    }
                    .disabled(!canConfirmPairing)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("exchange.pairSheet.confirm")
                }
            }
        }
    }

    /// Single confirm path used by both the real 确认接收本次刷新 button and Release perf harness.
    @MainActor
    @discardableResult
    func confirmPendingRefresh() -> PairedExchangeApplyOutcome? {
        let outcome = viewModel.confirmPendingPreview()
        _ = spacesViewModel?.loadSources()
        if outcome == nil, let error = viewModel.errorMessage {
            UIAccessibility.post(notification: .announcement, argument: error)
        }
        return outcome
    }
}
