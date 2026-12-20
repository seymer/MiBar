import AppKit
import SwiftUI

/// 添加设备入口：先让用户选择添加方式（手动输入 IP / Token 或米家扫码），
/// 扫码后才申请二维码并呈现账号下可添加的设备列表。
struct UnifiedScanImportView: View {
    @Bindable var store: LightStore
    @Bindable var thermometerStore: ThermometerStore
    let canGoBack: Bool
    let onBack: () -> Void
    let onDeviceAdded: () -> Void
    let onManualEntry: () -> Void

    /// 选择页上的两种添加方式。
    private enum MethodOption {
        case manual
        case qr
    }

    @State private var isBackHovered = false
    @State private var hoveredMethod: MethodOption? = nil

    private var hasDiscoveredItems: Bool {
        !store.cloudDevices.isEmpty || !store.scannedCloudThermometers.isEmpty
    }

    /// 尚未选择添加方式、也未开始扫码时展示方式选择页，避免一进入就发起云端请求。
    private var isChoosingMethod: Bool {
        !store.isCloudLoginActive
            && !hasDiscoveredItems
            && store.qrImageData == nil
            && store.cloudLoginStatus.isEmpty
    }

    private var headerTitle: String {
        if hasDiscoveredItems { return String(localized: "选择要添加的设备") }
        if isChoosingMethod { return String(localized: "添加设备") }
        return String(localized: "米家扫码获取")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            // MARK: - Header Bar
            headerBar

            if isChoosingMethod {
                // MARK: - Method Selection
                methodSelectionSection
            } else {
                // MARK: - QR Code View
                if !hasDiscoveredItems {
                    qrCodeSection
                }

                // MARK: - Login Status
                loginStatusSection

                // MARK: - Candidates Selection List
                if hasDiscoveredItems {
                    candidatesSelectionList
                }

                // MARK: - Bottom Actions
                bottomActionSection
            }
        }
        .onDisappear {
            if store.isCloudLoginActive && !store.isWaitingExternalBrowserLogin {
                store.cancelCloudQRLogin(silent: true)
            }
        }
    }

    // MARK: - Header Bar

    private var headerBar: some View {
        HStack(spacing: 8) {
            if canGoBack {
                Button {
                    store.cancelCloudQRLogin(silent: true)
                    withAnimation {
                        onBack()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 11, weight: .semibold))
                        Text(String(localized: "列表"))
                            .font(.system(size: 12, weight: .medium))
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
            }

            Spacer()

            Text(headerTitle)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)

            Spacer()

            if canGoBack {
                Color.clear.frame(width: 70, height: 32)
            }
        }
    }

    // MARK: - Method Selection Section

    private var methodSelectionSection: some View {
        VStack(spacing: 8) {
            methodOptionButton(
                option: .manual,
                icon: "keyboard",
                title: String(localized: "手动输入 IP / Token"),
                subtitle: String(localized: "本地直连，不联网；需要台灯的 IPv4 地址和 32 位 Token")
            ) {
                store.cancelCloudQRLogin(silent: true)
                withAnimation { onManualEntry() }
            }

            methodOptionButton(
                option: .qr,
                icon: "qrcode.viewfinder",
                title: String(localized: "米家扫码获取"),
                subtitle: String(localized: "用米家 App 扫码临时登录，自动读取账号下的台灯 Token 与温湿度计 BindKey")
            ) {
                store.startCloudQRLogin()
            }
        }
        .padding(.top, 2)
    }

    private func methodOptionButton(
        option: MethodOption,
        icon: String,
        title: String,
        subtitle: String,
        action: @escaping () -> Void
    ) -> some View {
        let isHovered = hoveredMethod == option
        return Button(action: action) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.accentColor.opacity(isHovered ? 0.16 : 0.10))
                        .frame(width: 34, height: 34)
                    Image(systemName: icon)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 4)

                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isHovered ? Color.primary.opacity(0.07) : Color.primary.opacity(0.04))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        isHovered ? Color.accentColor.opacity(0.35) : Color.primary.opacity(0.08),
                        lineWidth: 0.8
                    )
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                hoveredMethod = hovering ? option : (hoveredMethod == option ? nil : hoveredMethod)
            }
        }
    }

    // MARK: - QR Code Section

    @ViewBuilder
    private var qrCodeSection: some View {
        if let imageData = store.qrImageData,
           let image = NSImage(data: imageData) {
            VStack(spacing: 6) {
                HStack {
                    Spacer()
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.none)
                        .frame(width: 140, height: 140)
                        .padding(8)
                        .background(.white, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
                    Spacer()
                }

                Text(String(localized: "请使用米家 App 扫码并确认登录"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.primary)

                Text(String(localized: "系统将自动读取你名下的台灯与温湿度计密钥"))
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        } else if store.isCloudLoginActive {
            // 尚未拿到二维码（申请中）或授权成功后正在读取设备。
            VStack(alignment: .leading, spacing: 6) {
                Text(String(localized: "米家扫码获取"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.primary)
                Text(store.qrLoginURL == nil ? String(localized: "正在向小米申请二维码…") : String(localized: "授权成功，正在读取账号下的设备…"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 2)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text(String(localized: "米家扫码获取"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.primary)
                Text(String(localized: "请使用米家 App 扫描二维码并确认登录，系统会临时读取账号下的台灯与温湿度计信息。"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 2)
        }
    }

    // MARK: - Login Status Section

    @ViewBuilder
    private var loginStatusSection: some View {
        if !store.cloudLoginStatus.isEmpty {
            HStack(alignment: .top, spacing: 6) {
                if store.isCloudLoginActive {
                    if store.qrImageData == nil {
                        // 仅在真正请求二维码或读取设备时显示加载指示。
                        ProgressView().controlSize(.small).padding(.top, 1)
                    } else {
                        // 二维码已展示，等待用户扫码确认，不是加载中。
                        Image(systemName: "qrcode.viewfinder")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .padding(.top, 1)
                    }
                } else {
                    Image(systemName: "info.circle")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .padding(.top, 1)
                }

                Text(store.cloudLoginStatus)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Candidates Selection List

    private var candidatesSelectionList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(String(localized: "请选择需要添加的设备："))
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.primary)
                .padding(.top, 4)

            // 1. 挂灯候选
            ForEach(store.cloudDevices) { light in
                let isAdded = store.isLightConfigured && store.host == light.localIP
                HStack(spacing: 8) {
                    Image(systemName: "lightbulb.2.fill")
                        .foregroundStyle(.yellow)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(light.name)
                            .font(.system(size: 11.5, weight: .medium))
                            .lineLimit(1)
                        Text(light.localIP.isEmpty ? String(localized: "由米家云端提供") : light.localIP)
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer()

                    if isAdded {
                        Text(String(localized: "已添加"))
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    } else {
                        Button(String(localized: "添加")) {
                            Task {
                                await store.importCloudDevice(light)
                                withAnimation { onDeviceAdded() }
                            }
                        }
                        .buttonStyle(MiBarPrimaryButtonStyle())
                        .controlSize(.small)
                    }
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
            }

            // 2. 温湿度计候选
            ForEach(store.scannedCloudThermometers) { record in
                let isAdded = thermometerStore.devices.contains(where: { $0.normalizedMAC == record.normalizedMAC })
                HStack(spacing: 8) {
                    Image(systemName: "thermometer.medium")
                        .foregroundStyle(.cyan)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 4) {
                            Text(record.name)
                                .font(.system(size: 11.5, weight: .medium))
                                .lineLimit(1)
                            Text(record.modelType.shortName)
                                .font(.system(size: 9))
                                .foregroundStyle(.secondary)
                        }
                        Text("MAC: \(record.formattedMAC)")
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer()

                    if isAdded {
                        Text(String(localized: "已添加"))
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    } else {
                        Button(String(localized: "添加")) {
                            thermometerStore.addFromCloudRecord(record)
                            withAnimation { onDeviceAdded() }
                        }
                        .buttonStyle(MiBarPrimaryButtonStyle())
                        .controlSize(.small)
                    }
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
            }

            if canGoBack {
                Button {
                    withAnimation { onBack() }
                } label: {
                    Text(String(localized: "进入列表"))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(MiBarSecondaryButtonStyle())
                .padding(.top, 4)
            }
        }
    }

    // MARK: - Bottom Action Section

    private var bottomActionSection: some View {
        VStack(spacing: 8) {
            if store.isCloudLoginActive {
                HStack(spacing: 8) {
                    if let loginURL = store.qrLoginURL, store.qrImageData != nil {
                        Button {
                            store.markExternalBrowserLoginOpened()
                            NSWorkspace.shared.open(loginURL)
                        } label: {
                            Label(String(localized: "浏览器打开"), systemImage: "safari")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(MiBarSecondaryButtonStyle())
                    }

                    Button {
                        store.cancelCloudQRLogin(silent: true)
                    } label: {
                        Text(String(localized: "取消"))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(MiBarSecondaryButtonStyle())
                }
            } else if !hasDiscoveredItems {
                Button {
                    store.startCloudQRLogin()
                } label: {
                    Label(String(localized: "重新扫码"), systemImage: "qrcode.viewfinder")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(MiBarPrimaryButtonStyle())

                Button {
                    store.cancelCloudQRLogin(silent: true)
                    withAnimation { onManualEntry() }
                } label: {
                    Label(String(localized: "手动输入 IP / Token（本地直连）"), systemImage: "keyboard")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(MiBarSecondaryButtonStyle())
            }
        }
    }
}
