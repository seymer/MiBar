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
                .padding(SettingsMetrics.pagePadding)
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
        SettingsPageContainer {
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
                .controlSize(.small)
            }

            SettingsCard(title: String(localized: "已添加设备 (\(thermometerStore.devices.count))"), icon: "thermometer.medium", accent: MiBarDesign.Palette.thermometer) {
                if thermometerStore.devices.isEmpty {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "thermometer.medium")
                            .scaledFont(size: 13, weight: .semibold)
                            .foregroundStyle(MiBarDesign.Palette.thermometer.opacity(0.8))
                        Text(String(localized: "尚未添加温湿度计。可通过米家扫码导入 BeaconKey，或从附近发现的 BLE 设备一键添加。"))
                            .scaledFont(size: 11.5)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 4)
                } else {
                    VStack(spacing: 10) {
                        ForEach(Array(thermometerStore.devices.enumerated()), id: \.element.id) { index, device in
                            if index > 0 {
                                SettingsDivider()
                            }
                            thermometerRow(device)
                        }
                    }
                }
            }

            nearbyBLEQuickShelf
        }
    }

    private func thermometerRow(_ device: ThermometerDevice) -> some View {
        let reading = thermometerStore.reading(for: device)
        let isPrimary = thermometerStore.primaryDevice?.normalizedMAC == device.normalizedMAC
        return Button {
            thermometerStore.beginEditing(device: device)
            route = .detail(device.normalizedMAC)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "thermometer.medium")
                    .scaledFont(size: 14, weight: .semibold)
                    .foregroundStyle(.cyan)
                    .frame(width: 20)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Text(device.name)
                            .scaledFont(size: 13, weight: .medium)
                            .lineLimit(1)
                        Text(device.modelType.shortName)
                            .scaledFont(size: 9.5, weight: .medium)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(Color.primary.opacity(0.06)))
                        if isPrimary {
                            Text(String(localized: "主显示"))
                                .scaledFont(size: 9.5, weight: .semibold)
                                .foregroundStyle(Color.blue)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(Color.blue.opacity(0.12)))
                        }
                    }
                    Text(device.formattedMAC)
                        .scaledFont(size: 10.5, design: .monospaced)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                if let reading {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(reading.temperatureString)
                            .scaledFont(size: 14, weight: .semibold, design: .rounded)
                            .monospacedDigit()
                        Text(reading.humidityString)
                            .scaledFont(size: 13, weight: .medium, design: .rounded)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        if let battery = reading.battery {
                            Text("\(battery)%")
                                .scaledFont(size: 10)
                                .monospacedDigit()
                                .foregroundStyle(.tertiary)
                        }
                    }
                } else {
                    Text(thermometerStore.waitingBroadcastText)
                        .scaledFont(size: 10.5)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Image(systemName: "chevron.right")
                    .scaledFont(size: 10, weight: .semibold)
                    .foregroundStyle(.tertiary)
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var nearbyBLEQuickShelf: some View {
        let unadded = thermometerStore.discoveredBLEDevices.filter { ble in
            !thermometerStore.devices.contains(where: { $0.normalizedMAC == ble.mac })
        }
        if !unadded.isEmpty {
            SettingsCard(title: String(localized: "附近发现的新设备 (\(unadded.count))"), icon: "dot.radiowaves.left.and.right", accent: MiBarDesign.Palette.thermometer) {
                VStack(spacing: 10) {
                    ForEach(Array(unadded.enumerated()), id: \.element.id) { index, bleDev in
                        if index > 0 {
                            SettingsDivider()
                        }
                        HStack(spacing: 10) {
                            Text(bleDev.modelType.shortName)
                                .scaledFont(size: 12.5, weight: .medium)
                            Text(bleDev.formattedMAC)
                                .scaledFont(size: 10.5, design: .monospaced)
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 8)
                            Button(String(localized: "一键添加")) {
                                thermometerStore.addFromDiscoveredBLE(bleDev)
                            }
                            .buttonStyle(MiBarSecondaryButtonStyle())
                            .controlSize(.small)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
    }
}
