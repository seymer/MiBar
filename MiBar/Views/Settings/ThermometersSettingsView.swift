import SwiftUI

private enum ThermometersRoute: Equatable {
    case list
    case detail(String)
    case scanImport
}

/// 温湿度计设置页：设备列表、附近 BLE 发现、详情与米家扫码导入。
struct ThermometersSettingsView: View {
    let manager: LampManager
    let thermometerStore: ThermometerStore

    @State private var router = SettingsRouter.shared
    @State private var route: ThermometersRoute = .list

    var body: some View {
        Group {
            switch route {
            case .list:
                listView
            case .detail(let mac):
                ThermometerDetailView(
                    mac: mac,
                    store: thermometerStore,
                    onBack: { route = .list },
                    onDeviceRemoved: { route = .list }
                )
                .padding(20)
            case .scanImport:
                CloudImportView(
                    manager: manager,
                    thermometerStore: thermometerStore,
                    onBack: { route = .list },
                    onManualEntry: {
                        router.selectedTab = .lamps
                    },
                    onEditLamp: { _ in
                        route = .list
                    }
                )
            }
        }
        .onAppear { consumeRouterIntent() }
        .onChange(of: router.focusThermometerMAC) { _, _ in consumeRouterIntent() }
        .onChange(of: router.selectedTab) { _, newValue in
            if newValue == .thermometers {
                consumeRouterIntent()
            }
        }
    }

    private func consumeRouterIntent() {
        if let mac = router.focusThermometerMAC {
            router.focusThermometerMAC = nil
            route = .detail(mac)
        }
    }

    private var listView: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 16) {
                SettingsPageHeader(
                    title: String(localized: "温湿度计"),
                    subtitle: String(localized: "蓝牙米家温湿度计读数、历史与密钥管理")
                ) {
                    Button {
                        manager.cloudImport.cancelCloudQRLogin(silent: true)
                        manager.cloudImport.startCloudQRLogin()
                        route = .scanImport
                    } label: {
                        Label(String(localized: "扫码导入"), systemImage: "qrcode.viewfinder")
                    }
                    .buttonStyle(MiBarSecondaryButtonStyle())
                }

                SettingsCard(title: String(localized: "已添加设备 (\(thermometerStore.devices.count))"), icon: "thermometer.medium") {
                    if thermometerStore.devices.isEmpty {
                        Text(String(localized: "尚未添加温湿度计。可通过米家扫码导入 BeaconKey，或从附近发现的 BLE 设备一键添加。"))
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        VStack(spacing: 8) {
                            ForEach(thermometerStore.devices) { device in
                                thermometerRow(device)
                            }
                        }
                    }
                }

                nearbyBLEQuickShelf
            }
            .frame(maxWidth: 700, alignment: .leading)
            .padding(20)
        }
    }

    private func thermometerRow(_ device: ThermometerDevice) -> some View {
        let reading = thermometerStore.reading(for: device)
        let isPrimary = thermometerStore.primaryDevice?.normalizedMAC == device.normalizedMAC
        return Button {
            thermometerStore.beginEditing(device: device)
            route = .detail(device.normalizedMAC)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "thermometer.medium")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.cyan)
                    .frame(width: 18)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(device.name)
                            .font(.system(size: 12, weight: .medium))
                            .lineLimit(1)
                        Text(device.modelType.shortName)
                            .font(.system(size: 8.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.primary.opacity(0.06)))
                        if isPrimary {
                            Text(String(localized: "主显示"))
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(Color.blue)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Color.blue.opacity(0.12)))
                        }
                    }
                    Text(device.formattedMAC)
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                if let reading {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(reading.temperatureString)
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                        Text(reading.humidityString)
                            .font(.system(size: 12, weight: .medium, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        if let battery = reading.battery {
                            Text("\(battery)%")
                                .font(.system(size: 9))
                                .monospacedDigit()
                                .foregroundStyle(.tertiary)
                        }
                    }
                } else {
                    Text(thermometerStore.waitingBroadcastText)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Image(systemName: "chevron.right")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.primary.opacity(isPrimary ? 0.055 : 0.025))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(
                        isPrimary ? Color.blue.opacity(0.25) : Color.primary.opacity(0.06),
                        lineWidth: 0.8
                    )
            }
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var nearbyBLEQuickShelf: some View {
        let unadded = thermometerStore.discoveredBLEDevices.filter { ble in
            !thermometerStore.devices.contains(where: { $0.normalizedMAC == ble.mac })
        }
        if !unadded.isEmpty {
            SettingsCard(title: String(localized: "附近发现的新设备 (\(unadded.count))"), icon: "dot.radiowaves.left.and.right") {
                VStack(spacing: 6) {
                    ForEach(unadded) { bleDev in
                        HStack(spacing: 8) {
                            Text(bleDev.modelType.shortName)
                                .font(.system(size: 11.5, weight: .medium))
                            Text(bleDev.formattedMAC)
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button(String(localized: "一键添加")) {
                                thermometerStore.addFromDiscoveredBLE(bleDev)
                            }
                            .buttonStyle(MiBarSecondaryButtonStyle())
                            .controlSize(.small)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 7).fill(Color.cyan.opacity(0.04)))
                    }
                }
            }
        }
    }
}
