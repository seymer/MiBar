import AppKit
import SwiftUI

/// 挂灯菜单栏主视图：协调主控制、配置页以及弹窗浮层。
struct LightMenuView: View {
    @Bindable var store: LightStore
    @Bindable var thermometerStore: ThermometerStore
    @State private var isConfirmingClearConfiguration = false
    @State private var isShowingAbout = false

    /// 构建菜单栏弹窗：macOS 26+ 用系统原生毛玻璃窗口承载内容。
    var body: some View {
        Group {
            if #available(macOS 26.0, *) {
                menuBase
                    .containerBackground(.clear, for: .window)
            } else {
                menuBase
            }
        }
        .task {
            await store.start()
            thermometerStore.start()
        }
    }

    /// 紧凑原生菜单基底，支持自动根据内容收缩高度。
    private var menuBase: some View {
        VStack(spacing: 0) {
            if store.isEditingConfiguration {
                LightConfigurationView(
                    store: store,
                    thermometerStore: thermometerStore,
                    isConfirmingClearConfiguration: $isConfirmingClearConfiguration
                )
            } else {
                mainControlView
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 15)
        .padding(.bottom, 10)
        .frame(width: MenuBarWindowSizing.menuWidth)
        .fixedSize(horizontal: false, vertical: true)
        .overlay {
            if isConfirmingClearConfiguration {
                MenuBarModal(
                    title: String(localized: "删除本机配置"),
                    message: String(localized: "只清除这台 Mac 上的配置，不影响米家账号和台灯本身。"),
                    confirmTitle: String(localized: "删除配置"),
                    isDestructive: true,
                    onCancel: { isConfirmingClearConfiguration = false },
                    onConfirm: {
                        isConfirmingClearConfiguration = false
                        store.clearConfiguration()
                    }
                )
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
            } else if isShowingAbout {
                AboutModal(onDismiss: { isShowingAbout = false })
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.84), value: isConfirmingClearConfiguration)
        .animation(.spring(response: 0.28, dampingFraction: 0.84), value: isShowingAbout)
        .animation(.spring(response: 0.28, dampingFraction: 0.84), value: store.isEditingConfiguration)
        .animation(.spring(response: 0.28, dampingFraction: 0.84), value: store.state.isOn)
        .background {
            GeometryReader { proxy in
                Color.clear
                    .overlay {
                        MenuBarWindowSizeSync(size: proxy.size)
                            .frame(width: 0, height: 0)
                    }
            }
        }
    }

    // MARK: - Main Control View

    /// HomeView 风格 Bento 主控制视图
    private var mainControlView: some View {
        VStack(spacing: 10) {
            // MARK: - Minimal Status Header
            LightMenuHeaderView(store: store)

            if store.isDeviceOffline && !store.isWorking {
                offlineBanner
            }

            // MARK: - HomeView Bento Hero Grid (Thermometer + Light Power)
            ThermometerDashboardView(store: store, thermometerStore: thermometerStore)

            // MARK: - Lighting Sliders Glass Card
            lightingControlCard

            // MARK: - HomeView Squircle Mode Tiles
            LightMenuModesSection(store: store)

            // MARK: - Compact Utility Bar Footer
            LightMenuFooterView(
                store: store,
                isShowingAbout: $isShowingAbout
            )
            .padding(.top, 2)
        }
    }

    // MARK: - Offline Banner

    private var offlineBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "wifi.slash")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.orange)

            VStack(alignment: .leading, spacing: 1) {
                Text(String(localized: "台灯离线，可能 IP 已变化"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(String(localized: "可在局域网内自动查找并更新 IP"))
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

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
                .foregroundStyle(.orange)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background {
                    Capsule(style: .continuous)
                        .fill(Color.orange.opacity(0.14))
                }
                .contentShape(Capsule(style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(store.isDiscovering || store.isWorking)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.orange.opacity(0.08))
                }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.22), lineWidth: 0.8)
        }
    }

    // MARK: - Lighting Control Bento Card

    private var lightingControlCard: some View {
        VStack(spacing: 14) {
            brightnessSection
            temperatureSection
            if store.supportsDelayOff {
                Divider()
                    .overlay(Color.primary.opacity(0.08))
                LightDelayOffRow(store: store)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color.primary.opacity(0.03))
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color.white.opacity(0.14), Color.clear],
                                startPoint: .top,
                                endPoint: .center
                            )
                        )
                }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.primary.opacity(0.13), Color.primary.opacity(0.04)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.85
                )
        }
    }

    // MARK: - Brightness Section

    private var brightnessSection: some View {
        LightControlCapsuleSlider.brightness(
            value: Binding(
                get: {
                    Double(store.state.brightness)
                },
                set: {
                    store.state.brightness = min(max(Int($0.rounded()), 1), 100)
                }
            ),
            systemImage: brightnessIcon,
            isEnabled: store.state.isOn,
            onChanged: { newValue in
                store.scheduleBrightness(Int(newValue.rounded()))
            }
        )
        .help(String(localized: "调节亮度（↑ / ↓，每次 5%）"))
    }

    // MARK: - Temperature Section

    private var temperatureSection: some View {
        let range = store.colorTemperatureRange
        let middle = range.lowerBound + (range.upperBound - range.lowerBound) / 2
        return VStack(spacing: 6) {
            LightControlCapsuleSlider.colorTemperature(
                value: Binding(
                    get: {
                        Double(store.state.colorTemperature)
                    },
                    set: {
                        store.state.colorTemperature = min(
                            max(Int($0.rounded()), range.lowerBound),
                            range.upperBound
                        )
                    }
                ),
                range: Double(range.lowerBound)...Double(range.upperBound),
                isEnabled: store.state.isOn,
                onChanged: { newValue in
                    store.scheduleColorTemperature(
                        Int(newValue.rounded())
                    )
                }
            )
            .help(String(localized: "调节色温（← / →，每次 250K）"))

            HStack {
                colorTempPresetLabel(String(localized: "暖 \(range.lowerBound)K"), kelvin: range.lowerBound)
                Spacer()
                colorTempPresetLabel(String(localized: "中性 \(middle)K"), kelvin: middle)
                Spacer()
                colorTempPresetLabel(String(localized: "冷 \(range.upperBound)K"), kelvin: range.upperBound)
            }
            .font(.system(size: 9.5))
        }
    }

    private func colorTempPresetLabel(_ title: String, kelvin: Int) -> some View {
        let isNear = store.state.isOn && abs(store.state.colorTemperature - kelvin) <= 100
        return Button {
            guard store.state.isOn else { return }
            store.scheduleColorTemperature(kelvin)
        } label: {
            Text(title)
                .foregroundStyle(isNear ? .primary : .tertiary)
                .fontWeight(isNear ? .medium : .regular)
        }
        .buttonStyle(.plain)
        .disabled(!store.state.isOn)
    }

    // MARK: - Helpers

    private var brightnessIcon: String {
        switch store.state.brightness {
        case 0..<25:
            return "sun.min"
        case 25..<70:
            return "sun.max"
        default:
            return "sun.max.fill"
        }
    }
}
