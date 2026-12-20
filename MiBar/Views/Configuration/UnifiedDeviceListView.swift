import AppKit
import CoreBluetooth
import SwiftUI

/// 统一设备列表视图组件
/// 汇集展示挂灯与各温湿度计的实时连接状态、大字指标与快捷添加入口。
struct UnifiedDeviceListView: View {
    @Bindable var store: LightStore
    @Bindable var thermometerStore: ThermometerStore
    let onNavigate: (ConfigurationPage) -> Void
    let onFinish: () -> Void

    @State private var isBackHovered = false
    @State private var isAddHovered = false
    @State private var isManualAddHovered = false
    @State private var hoveredRowID: String? = nil

    private var menuBarPreferences: MenuBarPreferencesStore { .shared }

    private var totalDeviceCount: Int {
        (store.isLightConfigured ? 1 : 0) + thermometerStore.devices.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // MARK: - Header Bar
            headerBar

            // MARK: - Device Cards List
            VStack(spacing: 8) {
                if store.isLightConfigured {
                    lightDeviceRow
                    if let notice = store.profileResolutionNotice {
                        lightProfileNoticeRow(notice)
                    }
                    lightDiscoveryRow
                    lightCapabilitiesRow
                }

                ForEach(thermometerStore.devices) { device in
                    thermometerDeviceRow(device: device)
                }
            }

            // MARK: - Nearby Radar Quick Shelf
            nearbyBLEQuickShelf

            Divider()
                .opacity(0.2)
                .padding(.vertical, 2)

            // MARK: - Menu Bar Display Row
            menuBarRow

            Divider()
                .opacity(0.2)
                .padding(.vertical, 2)

            // MARK: - Global Hot Key Row
            hotKeyRow

            Divider()
                .opacity(0.2)
                .padding(.vertical, 2)

            // MARK: - Tools Row (Usage Statistics / Diagnostics)
            toolsRow
        }
    }

    // MARK: - Header Bar

    private var headerBar: some View {
        HStack(spacing: 6) {
            Button {
                onFinish()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11, weight: .semibold))
                    Text(String(localized: "完成"))
                        .font(.system(size: 12, weight: .medium))
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 6)
                .frame(height: 32)
                .background {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isBackHovered ? Color.primary.opacity(0.08) : Color.clear)
                }
            }
            .buttonStyle(.plain)
            .onHover { isBackHovered = $0 }

            Text(String(localized: "已连接设备 (\(totalDeviceCount))"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .padding(.leading, 2)

            Spacer(minLength: 4)

            HStack(spacing: 6) {
                Button {
                    withAnimation {
                        store.startCloudQRLogin()
                        onNavigate(.scanImport)
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "qrcode.viewfinder")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(String(localized: "扫码添加"))
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 7)
                    .frame(height: 30)
                    .background {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(isAddHovered ? Color.accentColor.opacity(0.12) : Color.accentColor.opacity(0.06))
                    }
                }
                .buttonStyle(.plain)
                .onHover { isAddHovered = $0 }
                .help(String(localized: "使用米家扫码自动获取设备 Token"))

                Button {
                    withAnimation {
                        store.cancelCloudQRLogin(silent: true)
                        onNavigate(.lightDetail)
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "keyboard")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(String(localized: "手动添加"))
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 7)
                    .frame(height: 30)
                    .background {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(isManualAddHovered ? Color.accentColor.opacity(0.12) : Color.accentColor.opacity(0.06))
                    }
                }
                .buttonStyle(.plain)
                .onHover { isManualAddHovered = $0 }
                .help(String(localized: "手动输入台灯 IPv4 地址与 Token（本地直连）"))
            }
        }
    }

    // MARK: - Light Device Row

    private var lightDeviceRow: some View {
        let isHovered = hoveredRowID == "light"
        return Button {
            withAnimation {
                onNavigate(.lightDetail)
            }
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                // 第一行：图标 + 设备名 + 标签 ---------> 在线状态点 + 箭头
                HStack(spacing: 5) {
                    Image(systemName: "lightbulb.2.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.yellow)
                        .frame(width: 16)

                    Text(store.displayName)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Text("Wi-Fi")
                        .font(.system(size: 8.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.primary.opacity(0.06)))

                    Spacer(minLength: 4)

                    Circle()
                        .fill(store.isConnected ? Color.green : Color.orange)
                        .frame(width: 6, height: 6)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(isHovered ? .secondary : .tertiary)
                }

                // 第二行：IP 地址 ---------------------> 开关状态与亮度
                HStack(alignment: .firstTextBaseline) {
                    Text("IP: \(store.host.isEmpty ? String(localized: "未配置") : store.host)")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    Spacer(minLength: 8)

                    Text(store.isConnected ? (store.state.isOn ? String(localized: "已开灯 · 亮度 \(store.state.brightness)%") : String(localized: "已关灯 (待机)")) : String(localized: "未连接"))
                        .font(.system(size: 10))
                        .monospacedDigit()
                        .foregroundStyle(store.isConnected ? Color.secondary : Color.orange)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.primary.opacity(isHovered ? 0.075 : 0.04))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(Color.primary.opacity(isHovered ? 0.16 : 0.08), lineWidth: 0.8)
            }
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                hoveredRowID = hovering ? "light" : (hoveredRowID == "light" ? nil : hoveredRowID)
            }
        }
    }

    // MARK: - Light Profile Resolution Notice

    private func lightProfileNoticeRow(_ notice: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 10))
                .foregroundStyle(.orange)
            Text(notice)
                .font(.system(size: 9.5))
                .foregroundStyle(.orange)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button(String(localized: "重试")) {
                Task { await store.retryProfileResolution() }
            }
            .buttonStyle(.plain)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(Color.accentColor)
            .disabled(store.isWorking)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.orange.opacity(0.08))
        }
    }

    // MARK: - Light IP Discovery Row

    private var lightDiscoveryRow: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(String(localized: "IP 自动发现"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.primary)
                Text(
                    store.isDeviceOffline
                        ? String(localized: "台灯当前离线，可在局域网内自动查找并更新 IP")
                        : String(localized: "台灯 IP 变化时在局域网内自动查找并更新")
                )
                .font(.system(size: 9.5))
                .foregroundStyle(store.isDeviceOffline ? Color.orange : Color.secondary)
                .lineLimit(2)
            }

            Spacer(minLength: 6)

            Button {
                Task { await store.discoverAndUpdateHost() }
            } label: {
                HStack(spacing: 4) {
                    if store.isDiscovering {
                        ProgressView()
                            .controlSize(.mini)
                            .scaleEffect(0.7)
                    }
                    Text(store.isDiscovering ? String(localized: "查找中…") : String(localized: "查找设备"))
                        .font(.system(size: 10.5, weight: .medium))
                        .lineLimit(1)
                }
            }
            .buttonStyle(MiBarSecondaryButtonStyle())
            .disabled(store.isDiscovering || store.isWorking)
        }
        .padding(.horizontal, 2)
    }

    // MARK: - Light Model-Specific Settings Row

    @ViewBuilder
    private var lightCapabilitiesRow: some View {
        if store.supportsModelSpecificSettings {
            let isHovered = hoveredRowID == "lightCapabilities"
            Button {
                withAnimation {
                    onNavigate(.lightCapabilities)
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 16)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(String(localized: "型号专属设置"))
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.primary)
                        Text(capabilitySummary)
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }

                    Spacer(minLength: 6)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(isHovered ? .secondary : .tertiary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 7)
                .background {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(isHovered ? 0.075 : 0.04))
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.primary.opacity(isHovered ? 0.16 : 0.08), lineWidth: 0.8)
                }
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.14)) {
                    hoveredRowID = hovering ? "lightCapabilities" : (hoveredRowID == "lightCapabilities" ? nil : hoveredRowID)
                }
            }
        }
    }

    private var capabilitySummary: String {
        let profile = store.profile
        if profile.focusMode != nil {
            return String(localized: "渐变时间、上电默认状态、专注模式、设备端动作")
        }
        if profile.vendor != nil {
            return String(localized: "自定义模式、双击行为、设备端番茄钟、断电记忆")
        }
        if !profile.actions.isEmpty {
            return String(localized: "设备端动作")
        }
        return String(localized: "当前型号暂无专属能力")
    }

    // MARK: - Thermometer Device Row

    private func thermometerDeviceRow(device: ThermometerDevice) -> some View {
        let reading = thermometerStore.reading(for: device)
        let isPrimary = thermometerStore.primaryDevice?.normalizedMAC == device.normalizedMAC
        let rowID = "therm-\(device.normalizedMAC)"
        let isHovered = hoveredRowID == rowID

        return Button {
            withAnimation {
                store.targetDetailDeviceMAC = nil
                thermometerStore.beginEditing(device: device)
                onNavigate(.thermometerDetail(mac: device.normalizedMAC))
            }
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                // 第一行：图标 + 设备名 + 型号徽标 + 主显示徽标 ---------> 状态点 + 箭头
                HStack(spacing: 5) {
                    Image(systemName: "thermometer.medium")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.cyan)
                        .frame(width: 16)

                    Text(device.name)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary)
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

                    Spacer(minLength: 4)

                    Circle()
                        .fill(reading != nil ? Color.green : Color.orange)
                        .frame(width: 6, height: 6)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(isHovered ? .secondary : .tertiary)
                }

                // 第二行：MAC 地址 ------------------------------------> 实时温湿度读数与电量
                HStack(alignment: .firstTextBaseline) {
                    Text(device.formattedMAC)
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    Spacer(minLength: 8)

                    if let reading {
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            Text(reading.temperatureString)
                                .font(.system(size: 13, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(.primary)

                            Text(reading.humidityString)
                                .font(.system(size: 12, weight: .medium, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)

                            if let bat = reading.battery {
                                Text("\(bat)%")
                                    .font(.system(size: 9))
                                    .monospacedDigit()
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .lineLimit(1)
                    } else {
                        Text(thermometerStore.waitingBroadcastText)
                            .font(.system(size: 9.5))
                            .foregroundStyle(thermometerStore.bluetoothState == .poweredOn ? Color.secondary : Color.orange)
                            .lineLimit(1)
                            .help(thermometerStore.waitingBroadcastHelp)
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.primary.opacity(isHovered ? 0.075 : 0.04))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(
                        isPrimary
                            ? Color.blue.opacity(isHovered ? 0.45 : 0.28)
                            : Color.primary.opacity(isHovered ? 0.16 : 0.08),
                        lineWidth: 0.8
                    )
            }
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                hoveredRowID = hovering ? rowID : (hoveredRowID == rowID ? nil : hoveredRowID)
            }
        }
    }

    // MARK: - Nearby BLE Quick Shelf

    @ViewBuilder
    private var nearbyBLEQuickShelf: some View {
        let unaddedBLE = thermometerStore.discoveredBLEDevices.filter { ble in
            !thermometerStore.devices.contains(where: { $0.normalizedMAC == ble.mac })
        }

        if !unaddedBLE.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: "dot.radiowaves.left.and.right")
                        .font(.system(size: 10))
                        .foregroundStyle(.cyan)
                    Text(String(localized: "附近发现的新设备 (\(unaddedBLE.count))"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 4)

                ForEach(unaddedBLE) { bleDev in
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
                        .font(.system(size: 10.5, weight: .medium))
                        .buttonStyle(MiBarSecondaryButtonStyle())
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.cyan.opacity(0.04))
                    }
                }
            }
        }
    }

    // MARK: - Menu Bar Display & Appearance Row

    private var menuBarRow: some View {
        let isHovered = hoveredRowID == "menuBar"
        return Button {
            withAnimation {
                onNavigate(.menuBarPreferences)
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "menubar.rectangle")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 16)

                VStack(alignment: .leading, spacing: 1) {
                    Text(String(localized: "菜单栏显示与外观"))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.primary)
                    Text(menuBarSummaryText)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                Spacer(minLength: 6)

                Image(systemName: "chevron.right")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(isHovered ? .secondary : .tertiary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(isHovered ? 0.075 : 0.04))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(isHovered ? 0.16 : 0.08), lineWidth: 0.8)
            }
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                hoveredRowID = hovering ? "menuBar" : (hoveredRowID == "menuBar" ? nil : hoveredRowID)
            }
        }
    }

    private var menuBarSummaryText: String {
        let preferences = menuBarPreferences.preferences
        var parts = [String(localized: "\(preferences.iconStyle.title)图标"), preferences.activeColor.title]
        if thermometerStore.configuration.showInMenuBar {
            parts.append(String(localized: "\(preferences.thermometerFormat.title)摘要"))
        } else {
            parts.append(String(localized: "不显示温湿度"))
        }
        if preferences.showDelayCountdown {
            parts.append(String(localized: "延时倒计时"))
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - Tools Row (Usage Statistics / Diagnostics)

    private var toolsRow: some View {
        HStack(spacing: 8) {
            toolButton(title: String(localized: "使用统计"), icon: "chart.bar.xaxis") {
                onNavigate(.usageStatistics)
            }
            toolButton(title: String(localized: "诊断信息"), icon: "stethoscope") {
                onNavigate(.diagnostics)
            }
        }
    }

    private func toolButton(title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .medium))
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .frame(height: 30)
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.04))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8)
            }
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Global Hot Key Row

    private var hotKeyRow: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(String(localized: "全局快捷键"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.primary)
                Text(String(localized: "在任意应用中切换台灯开关"))
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 6)

            HotKeyRecorderButton(center: .shared)
        }
        .padding(.horizontal, 2)
    }
}
