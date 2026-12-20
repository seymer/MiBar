import CoreBluetooth
import SwiftUI

/// 参考 Apple HomeView 设计的 Bento 毛玻璃主看板：
/// - 有温湿度计时：左侧大数字环境主卡（温度焦点 + 湿度/电量/房间名）+ 右侧台灯电源方格磁贴；多台温湿度计时底部附带次要房间快捷条。
/// - 无温湿度计时：全宽台灯状态与电源主磁贴。
struct ThermometerDashboardView: View {
    @Bindable var store: LightStore
    @Bindable var thermometerStore: ThermometerStore

    @State private var hoveredTileID: String? = nil

    private var validDevices: [ThermometerDevice] {
        thermometerStore.devices.filter { $0.isValid }
    }

    private var primaryThermometer: ThermometerDevice? {
        validDevices.first(where: { $0.isPrimary }) ?? validDevices.first
    }

    private var secondaryThermometers: [ThermometerDevice] {
        guard let primary = primaryThermometer else { return [] }
        return validDevices.filter { $0.normalizedMAC != primary.normalizedMAC }
    }

    /// 根据当前色温计算主磁贴的柔和光色（暖琥珀 -> 中性暖白 -> 清冷日光）
    private var lightTintColor: Color {
        let range = store.colorTemperatureRange
        let span = Double(max(range.upperBound - range.lowerBound, 1))
        let ratio = Double(store.state.colorTemperature - range.lowerBound) / span
        if ratio < 0.35 {
            return Color(red: 1.0, green: 0.62, blue: 0.22)
        } else if ratio < 0.7 {
            return Color(red: 1.0, green: 0.78, blue: 0.38)
        } else {
            return Color(red: 0.45, green: 0.76, blue: 1.0)
        }
    }

    var body: some View {
        VStack(spacing: 8) {
            if let primary = primaryThermometer {
                // HomeView 非对称双列 Bento 主行
                HStack(spacing: 8) {
                    heroThermometerTile(device: primary)
                        .frame(maxWidth: .infinity)

                    heroLightSquareTile
                        .frame(width: 118)
                }
                .frame(height: 116)

                // 多台温湿度计时在下方展示紧凑房间条
                if !secondaryThermometers.isEmpty {
                    secondaryThermometersRow
                }
            } else {
                // 未配置温湿度计时展示全宽挂灯主磁贴
                fullWidthLightTile
            }
        }
    }

    // MARK: - Hero Thermometer Tile (HomeView Thermostat Aesthetic)

    private func heroThermometerTile(device: ThermometerDevice) -> some View {
        let reading = thermometerStore.reading(for: device)
        let tileID = "hero-therm-\(device.normalizedMAC)"
        let isHovered = hoveredTileID == tileID
        let accent = temperatureAccent(for: reading?.temperature)

        return Button {
            thermometerStore.beginEditing(device: device)
            SettingsWindowController.shared.show(tab: .thermometers, thermometerMAC: device.normalizedMAC)
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                // 顶行：湿度胶囊 + 电量 / 状态点
                HStack(spacing: 5) {
                    HStack(spacing: 3) {
                        Image(systemName: "humidity.fill")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.cyan)
                        Text(reading?.humidityString ?? "--%")
                            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .foregroundStyle(.primary.opacity(0.9))
                    }
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 2.5)
                    .background(Capsule().fill(Color.cyan.opacity(0.14)))

                    Spacer(minLength: 4)

                    if let battery = reading?.battery {
                        HStack(spacing: 2.5) {
                            Image(systemName: battery > 20 ? "battery.100" : "battery.25")
                                .font(.system(size: 9))
                                .foregroundStyle(battery > 20 ? Color.secondary : Color.red)
                            Text("\(battery)%")
                                .font(.system(size: 9.5, weight: .medium, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Circle()
                            .fill(reading != nil ? Color.green : Color.orange)
                            .frame(width: 6, height: 6)
                    }
                }

                Spacer(minLength: 2)

                // 核心大数字温度展示
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text(formattedHeroTemperature(reading?.temperature))
                        .font(.system(size: 36, weight: .light, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)

                    Text("°C")
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 1)
                }

                Spacer(minLength: 2)

                // 底行：设备名称 + 详情箭头
                HStack(spacing: 4) {
                    Circle()
                        .fill(reading != nil ? Color.green : Color.orange)
                        .frame(width: 5, height: 5)

                    Text(device.name)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    if let reading {
                        ThermometerRelativeTimeText(timestamp: reading.timestamp)
                            .font(.system(size: 9))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .help(String(localized: "最近一次收到温湿度计蓝牙广播的时间"))
                    } else {
                        Text(thermometerStore.waitingBroadcastText)
                            .font(.system(size: 9))
                            .foregroundStyle(thermometerStore.bluetoothState == .poweredOn ? Color.secondary : Color.orange)
                            .lineLimit(1)
                            .help(thermometerStore.waitingBroadcastHelp)
                    }

                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(isHovered ? .secondary : .tertiary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background {
                homeViewTileBackground(
                    tint: accent,
                    tintOpacity: reading != nil ? (isHovered ? 0.16 : 0.11) : 0.04,
                    isHovered: isHovered,
                    cornerRadius: 16
                )
            }
            .overlay {
                homeViewTileBorder(
                    tint: reading != nil ? accent : nil,
                    isHovered: isHovered,
                    cornerRadius: 16
                )
            }
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .scaleEffect(isHovered ? 1.008 : 1.0)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.spring(response: 0.22, dampingFraction: 0.82)) {
                hoveredTileID = hovering ? tileID : (hoveredTileID == tileID ? nil : hoveredTileID)
            }
        }
        .help(String(localized: "\(device.name) · 点击查看历史趋势与详情"))
    }

    // MARK: - Hero Light Square Tile (HomeView Accessory Tile)

    private var heroLightSquareTile: some View {
        let tileID = "hero-light"
        let isHovered = hoveredTileID == tileID
        let isOn = store.state.isOn

        return Button {
            guard store.isConfigured else {
                SettingsWindowController.shared.show(tab: .lamps)
                return
            }
            Task {
                await store.setPower(!isOn)
            }
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                // 顶部发光图标圆环
                HStack {
                    ZStack {
                        Circle()
                            .fill(
                                isOn
                                    ? lightTintColor.opacity(0.28)
                                    : Color.primary.opacity(0.08)
                            )
                            .frame(width: 34, height: 34)
                            .shadow(
                                color: isOn ? lightTintColor.opacity(0.45) : .clear,
                                radius: 8,
                                y: 2
                            )

                        Image(systemName: isOn ? "lightbulb.fill" : "lightbulb")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(isOn ? lightTintColor : .secondary)
                    }

                    Spacer()

                    // 电源状态指示灯
                    Text(isOn ? String(localized: "开") : String(localized: "关"))
                        .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                        // 状态文字保持高对比；光色只留在图标、圆环与卡片 tint，避免同色前景/背景互相抵消。
                        .foregroundStyle(isOn ? Color.primary : .secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            Capsule().fill(
                                isOn ? Color.primary.opacity(0.08) : Color.primary.opacity(0.06)
                            )
                        )
                        .overlay {
                            // 文字保持中性高对比，但用光色描边保留“灯亮着”的识别信号。
                            Capsule()
                                .strokeBorder(isOn ? lightTintColor.opacity(0.55) : Color.clear, lineWidth: 0.8)
                        }
                }

                Spacer()

                VStack(alignment: .leading, spacing: 2) {
                    Text(store.displayName)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)

                    Text(
                        isOn
                            ? "\(store.state.brightness)% · \(store.state.colorTemperature)K"
                            : String(localized: "点击开启")
                    )
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(isOn ? .secondary : .tertiary)
                    .lineLimit(1)
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background {
                homeViewTileBackground(
                    tint: isOn ? lightTintColor : nil,
                    tintOpacity: isOn ? (isHovered ? 0.22 : 0.16) : 0.04,
                    isHovered: isHovered,
                    cornerRadius: 16
                )
            }
            .overlay {
                homeViewTileBorder(
                    tint: isOn ? lightTintColor : nil,
                    isHovered: isHovered,
                    cornerRadius: 16
                )
            }
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .scaleEffect(isHovered ? 1.015 : 1.0)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.spring(response: 0.22, dampingFraction: 0.82)) {
                hoveredTileID = hovering ? tileID : (hoveredTileID == tileID ? nil : hoveredTileID)
            }
        }
        .help(isOn ? String(localized: "点击关闭\(store.displayName) (空格\(hotKeyHint))") : String(localized: "点击开启\(store.displayName) (空格\(hotKeyHint))"))
    }

    // MARK: - Full-Width Light Tile (When No Thermometer Configured)

    private var fullWidthLightTile: some View {
        let tileID = "full-light"
        let isHovered = hoveredTileID == tileID
        let isOn = store.state.isOn

        return Button {
            guard store.isConfigured else {
                SettingsWindowController.shared.show(tab: .lamps)
                return
            }
            Task {
                await store.setPower(!isOn)
            }
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(isOn ? lightTintColor.opacity(0.26) : Color.primary.opacity(0.08))
                        .frame(width: 38, height: 38)
                        .shadow(color: isOn ? lightTintColor.opacity(0.4) : .clear, radius: 8, y: 2)

                    Image(systemName: isOn ? "lightbulb.fill" : "lightbulb")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(isOn ? lightTintColor : .secondary)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(store.displayName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)

                    Text(
                        isOn
                            ? String(localized: "亮度 \(store.state.brightness)% · 色温 \(store.state.colorTemperature)K")
                            : String(localized: "已关闭 · 点击磁贴开启")
                    )
                    .font(.system(size: 10.5, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(.secondary)
                }

                Spacer()

                Text(isOn ? String(localized: "已开启") : String(localized: "已关闭"))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(isOn ? Color.primary : .secondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(
                        Capsule().fill(
                            isOn ? Color.primary.opacity(0.08) : Color.primary.opacity(0.07)
                        )
                    )
                    .overlay {
                        Capsule()
                            .strokeBorder(isOn ? lightTintColor.opacity(0.55) : Color.clear, lineWidth: 0.8)
                    }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity)
            .background {
                homeViewTileBackground(
                    tint: isOn ? lightTintColor : nil,
                    tintOpacity: isOn ? (isHovered ? 0.20 : 0.14) : 0.04,
                    isHovered: isHovered,
                    cornerRadius: 16
                )
            }
            .overlay {
                homeViewTileBorder(
                    tint: isOn ? lightTintColor : nil,
                    isHovered: isHovered,
                    cornerRadius: 16
                )
            }
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.spring(response: 0.22, dampingFraction: 0.82)) {
                hoveredTileID = hovering ? tileID : (hoveredTileID == tileID ? nil : hoveredTileID)
            }
        }
        .help(isOn ? String(localized: "点击关闭\(store.displayName) (空格\(hotKeyHint))") : String(localized: "点击开启\(store.displayName) (空格\(hotKeyHint))"))
    }

    // MARK: - Secondary Thermometers Row (2+ Devices)

    private var secondaryThermometersRow: some View {
        let columns = Array(
            repeating: GridItem(.flexible(), spacing: 8),
            count: min(secondaryThermometers.count, 2)
        )
        return LazyVGrid(columns: columns, spacing: 8) {
            ForEach(secondaryThermometers) { device in
                compactRoomPill(device: device)
            }
        }
    }

    private func compactRoomPill(device: ThermometerDevice) -> some View {
        let reading = thermometerStore.reading(for: device)
        let tileID = "sub-therm-\(device.normalizedMAC)"
        let isHovered = hoveredTileID == tileID

        return Button {
            thermometerStore.beginEditing(device: device)
            SettingsWindowController.shared.show(tab: .thermometers, thermometerMAC: device.normalizedMAC)
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(reading != nil ? Color.green : Color.orange)
                    .frame(width: 5, height: 5)

                Text(device.name)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                Text(reading?.temperatureString ?? "--.-°")
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.primary)

                Text(reading?.humidityString ?? "--%")
                    .font(.system(size: 10.5, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background {
                homeViewTileBackground(
                    tint: nil,
                    tintOpacity: 0.04,
                    isHovered: isHovered,
                    cornerRadius: 11
                )
            }
            .overlay {
                homeViewTileBorder(
                    tint: nil,
                    isHovered: isHovered,
                    cornerRadius: 11
                )
            }
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                hoveredTileID = hovering ? tileID : (hoveredTileID == tileID ? nil : hoveredTileID)
            }
        }
        .help(String(localized: "\(device.name) · 点击查看详情与历史"))
    }

    /// 全局快捷键提示；未注册成功时只显示面板内空格快捷键。
    private var hotKeyHint: String {
        let center = HotKeyCenter.shared
        return center.isRegistered ? " / \(center.shortcut.displayString)" : ""
    }

    // MARK: - Helpers & HomeView Glass Material

    private func formattedHeroTemperature(_ value: Double?) -> String {
        guard let value else { return "--.-" }
        return String(format: "%.1f", value)
    }

    private func temperatureAccent(for temp: Double?) -> Color {
        guard let temp else { return .teal }
        if temp < 18 {
            return .cyan
        } else if temp <= 26 {
            return .teal
        } else {
            return .orange
        }
    }

    private func homeViewTileBackground(
        tint: Color?,
        tintOpacity: Double,
        isHovered: Bool,
        cornerRadius: CGFloat
    ) -> some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(.ultraThinMaterial)
            .overlay {
                if let tint {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    tint.opacity(tintOpacity),
                                    tint.opacity(tintOpacity * 0.35)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                } else {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(Color.primary.opacity(isHovered ? 0.07 : 0.035))
                }
            }
            .overlay {
                // HomeView 顶部液态玻璃高光反光
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(isHovered ? 0.24 : 0.16),
                                Color.clear
                            ],
                            startPoint: .top,
                            endPoint: .center
                        )
                    )
            }
    }

    private func homeViewTileBorder(
        tint: Color?,
        isHovered: Bool,
        cornerRadius: CGFloat
    ) -> some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .strokeBorder(
                LinearGradient(
                    colors: tint != nil
                        ? [
                            tint!.opacity(isHovered ? 0.55 : 0.38),
                            tint!.opacity(isHovered ? 0.22 : 0.12)
                        ]
                        : [
                            Color.primary.opacity(isHovered ? 0.22 : 0.13),
                            Color.primary.opacity(isHovered ? 0.08 : 0.04)
                        ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 0.9
            )
    }
}
