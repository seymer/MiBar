import AppKit
import SwiftUI

/// 温湿度计详情监控与参数修改组件
struct ThermometerDetailView: View {
    let mac: String
    @Bindable var store: ThermometerStore
    let onBack: () -> Void
    let onDeviceRemoved: () -> Void

    @State private var isKeyVisible = false
    @State private var isBackHovered = false
    @State private var isConfirmingRemove = false
    @State private var saveErrorMessage: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var cleanMAC: String {
        mac.normalizedMACAddress
    }

    private var device: ThermometerDevice? {
        store.devices.first(where: { $0.normalizedMAC == cleanMAC })
    }

    private var isDraftValid: Bool {
        store.draftMAC.normalizedMACAddress.count == 12
    }

    var body: some View {
        Group {
            if let device {
                detailFormView(device: device)
            } else {
                notFoundView
            }
        }
        .onAppear {
            syncDraftIfNeeded()
        }
        .onChange(of: cleanMAC) { _, _ in
            syncDraftIfNeeded()
        }
    }

    private func syncDraftIfNeeded() {
        if let device, store.editingDeviceID != device.normalizedMAC {
            store.beginEditing(device: device)
        }
    }

    // MARK: - Detail Form View

    private func detailFormView(device: ThermometerDevice) -> some View {
        let reading = store.reading(for: device)
        let isPrimary = store.primaryDevice?.normalizedMAC == device.normalizedMAC

        return VStack(alignment: .leading, spacing: 12) {
            // 顶栏 (固定在顶部)
            HStack(spacing: 8) {
                Button {
                    withAnimation(reduceMotion ? nil : .default) { onBack() }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .scaledFont(size: 12, weight: .semibold)
                        Text(String(localized: "列表"))
                            .scaledFont(size: 13, weight: .medium)
                    }
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 8)
                    .frame(height: 32)
                    .background {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(isBackHovered ? Color.primary.opacity(0.08) : Color.clear)
                    }
                }
                .buttonStyle(.plain)
                .onHover { isBackHovered = $0 }

                Spacer()

                Text(device.name)
                    .scaledFont(size: 14.5, weight: .semibold)
                    .foregroundStyle(.primary)

                Spacer()

                Color.clear.frame(width: 70, height: 32)
            }

            // 中间可滚动区域 (实时卡片 + 历史图表 + 参数表单)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 12) {
                    // 1. 实时数据监控卡片
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(String(localized: "当前温度"))
                                .scaledFont(size: 11)
                                .foregroundStyle(.secondary)
                            Text(reading?.temperatureString ?? "--.-°C")
                                .scaledFont(size: 20, weight: .semibold, design: .rounded)
                                .monospacedDigit()
                                .contentTransition(.numericText())
                                .foregroundStyle(.primary)
                        }

                        Divider().frame(height: 28)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(String(localized: "当前湿度"))
                                .scaledFont(size: 11)
                                .foregroundStyle(.secondary)
                            Text(reading?.humidityString ?? "--%")
                                .scaledFont(size: 20, weight: .semibold, design: .rounded)
                                .monospacedDigit()
                                .contentTransition(.numericText())
                                .foregroundStyle(.primary)
                        }

                        Spacer()

                        VStack(alignment: .trailing, spacing: 3) {
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(reading != nil ? Color.green : Color.orange)
                                    .frame(width: 6, height: 6)
                                if let reading {
                                    ThermometerRelativeTimeText(timestamp: reading.timestamp)
                                        .scaledFont(size: 10)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .help(String(localized: "最近一次收到温湿度计蓝牙广播的时间"))
                                } else {
                                    Text(store.waitingBroadcastText)
                                        .scaledFont(size: 10)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .help(store.waitingBroadcastHelp)
                                }
                            }

                            if let bat = reading?.battery {
                                Text(String(localized: "电量 \(bat)%"))
                                    .scaledFont(size: 10.5)
                                    .monospacedDigit()
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.04)))

                    if reading == nil {
                        ThermometerWaitingHintView(store: store)
                    }

                    // 2. 历史趋势图表 Section
                    ThermometerHistoryChartView(mac: cleanMAC, store: store)

                    // 3. 参数表单
                    VStack(alignment: .leading, spacing: 8) {
                        // 设备名称
                        VStack(alignment: .leading, spacing: 3) {
                            Text(String(localized: "设备名称"))
                                .scaledFont(size: 11.5, weight: .medium)
                                .foregroundStyle(.secondary)
                            TextField(String(localized: "设备名称"), text: $store.draftName)
                                .textFieldStyle(.plain)
                                .padding(.horizontal, 8)
                                .frame(height: 32)
                                .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.045)))
                        }

                        // 设为主显示设备
                        HStack {
                            Text(String(localized: "设为主显示设备"))
                                .scaledFont(size: 12)
                            Spacer()
                            if isPrimary {
                                Text(String(localized: "当前主设备"))
                                    .scaledFont(size: 11, weight: .semibold)
                                    .foregroundStyle(.blue)
                            } else {
                                Button(String(localized: "设为主设备")) {
                                    store.setPrimaryDevice(mac: cleanMAC)
                                }
                                .buttonStyle(MiBarSecondaryButtonStyle())
                                .controlSize(.small)
                            }
                        }
                        .padding(.vertical, 2)

                        // MAC 地址
                        VStack(alignment: .leading, spacing: 3) {
                            Text(String(localized: "MAC 地址"))
                                .scaledFont(size: 11.5, weight: .medium)
                                .foregroundStyle(.secondary)
                            TextField(String(localized: "MAC 地址"), text: $store.draftMAC)
                                .textFieldStyle(.plain)
                                .scaledFont(size: 12.5, design: .monospaced)
                                .padding(.horizontal, 8)
                                .frame(height: 32)
                                .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.045)))
                        }

                        // 32 位 BindKey
                        VStack(alignment: .leading, spacing: 3) {
                            Text(String(localized: "32 位 BindKey (加密解密密钥)"))
                                .scaledFont(size: 11.5, weight: .medium)
                                .foregroundStyle(.secondary)
                            HStack(spacing: 6) {
                                if isKeyVisible {
                                    TextField(String(localized: "32 位 BindKey"), text: $store.draftBindKey)
                                        .textFieldStyle(.plain)
                                        .scaledFont(size: 12, design: .monospaced)
                                } else {
                                    SecureField(String(localized: "32 位 BindKey"), text: $store.draftBindKey)
                                        .textFieldStyle(.plain)
                                        .scaledFont(size: 12)
                                }

                                Button {
                                    isKeyVisible.toggle()
                                } label: {
                                    Image(systemName: isKeyVisible ? "eye.slash.fill" : "eye.fill")
                                        .scaledFont(size: 12)
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 8)
                            .frame(height: 32)
                            .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.045)))
                        }
                    }
                }
            }
            .frame(maxHeight: .infinity)

            if let saveErrorMessage {
                HStack(spacing: 5) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .scaledFont(size: 10)
                    Text(saveErrorMessage)
                        .scaledFont(size: 11)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(.orange)
            }

            // 操作按钮 (固定在底栏)
            HStack(spacing: 8) {
                Button {
                    isConfirmingRemove = false
                    if store.saveDraftConfiguration() {
                        saveErrorMessage = nil
                        withAnimation(reduceMotion ? nil : .default) { onBack() }
                    } else {
                        saveErrorMessage = LocalConfigStore.StorageWarning.keychainSaveFailed.message
                    }
                } label: {
                    Text(String(localized: "保存修改"))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(MiBarPrimaryButtonStyle())
                .disabled(!isDraftValid)

                Button(role: .destructive) {
                    if isConfirmingRemove {
                        store.deleteDevice(mac: cleanMAC)
                        withAnimation(reduceMotion ? nil : .default) { onDeviceRemoved() }
                    } else {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                            isConfirmingRemove = true
                        }
                    }
                } label: {
                    Text(isConfirmingRemove ? String(localized: "确认移除?") : String(localized: "移除设备"))
                        .foregroundStyle(.red)
                        .padding(.horizontal, 6)
                }
                .buttonStyle(MiBarDestructiveButtonStyle())
            }
        }
    }

    // MARK: - Not Found View

    private var notFoundView: some View {
        VStack(spacing: 12) {
            Text(String(localized: "设备不存在或已移除"))
                .scaledFont(size: 13)
                .foregroundStyle(.secondary)

            Button(String(localized: "返回列表")) {
                onBack()
            }
            .buttonStyle(MiBarSecondaryButtonStyle())
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    }
}
