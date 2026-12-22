import AppKit
import SwiftUI

/// 设置窗口内的米家扫码/手动添加设备页：复用同一套扫码会话导入多台台灯与温湿度计。
struct CloudImportView: View {
    let manager: LampManager
    let thermometerStore: ThermometerStore
    let onBack: () -> Void
    let onManualEntry: () -> Void
    let onEditLamp: (UUID) -> Void

    private var cloud: CloudImportStore { manager.cloudImport }

    private var hasDiscoveredItems: Bool {
        !cloud.cloudDevices.isEmpty || !cloud.scannedCloudThermometers.isEmpty
    }

    private var isChoosingMethod: Bool {
        !cloud.isCloudLoginActive
            && !hasDiscoveredItems
            && cloud.qrImageData == nil
            && cloud.cloudLoginStatus.isEmpty
    }

    private var headerTitle: String {
        if hasDiscoveredItems { return String(localized: "选择要添加的设备") }
        if isChoosingMethod { return String(localized: "添加设备") }
        return String(localized: "米家扫码获取")
    }

    var body: some View {
        SettingsPageContainer {
            SettingsPageHeader(title: headerTitle, subtitle: String(localized: "米家扫码为临时会话，不保留账号密码"), onBack: onBack)

            if isChoosingMethod {
                methodSelectionSection
            } else {
                if !hasDiscoveredItems {
                    qrCodeSection
                }
                loginStatusSection
                if hasDiscoveredItems {
                    candidatesSelectionList
                }
                bottomActionSection
            }
        }
        .onDisappear {
            if cloud.isCloudLoginActive && !cloud.isWaitingExternalBrowserLogin {
                cloud.cancelCloudQRLogin(silent: true)
            }
        }
    }

    // MARK: - Method Selection

    private var methodSelectionSection: some View {
        VStack(spacing: 12) {
            methodOptionButton(
                icon: "keyboard",
                title: String(localized: "手动输入 IP / Token"),
                subtitle: String(localized: "本地直连，不联网；需要台灯的 IPv4 地址和 32 位 Token")
            ) {
                cloud.cancelCloudQRLogin(silent: true)
                onManualEntry()
            }

            methodOptionButton(
                icon: "qrcode.viewfinder",
                title: String(localized: "米家扫码获取"),
                subtitle: String(localized: "用米家 App 扫码临时登录，自动读取账号下的台灯 Token 与温湿度计 BindKey")
            ) {
                cloud.startCloudQRLogin()
            }
        }
    }

    private func methodOptionButton(
        icon: String,
        title: String,
        subtitle: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.accentColor.opacity(0.10))
                        .frame(width: 38, height: 38)
                    Image(systemName: icon)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 6)

                Image(systemName: "chevron.right")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(0.04))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8)
            }
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - QR Code

    @ViewBuilder
    private var qrCodeSection: some View {
        if let imageData = cloud.qrImageData,
           let image = NSImage(data: imageData) {
            VStack(spacing: 8) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.none)
                    .frame(width: 160, height: 160)
                    .padding(10)
                    .background(.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .shadow(color: .black.opacity(0.12), radius: 8, y: 2)

                Text(String(localized: "请使用米家 App 扫码并确认登录"))
                    .font(.system(size: 12.5, weight: .medium))
                Text(String(localized: "系统将自动读取你名下的台灯与温湿度计密钥"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
        } else if cloud.isCloudLoginActive {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(cloud.qrLoginURL == nil ? String(localized: "正在向小米申请二维码…") : String(localized: "授权成功，正在读取账号下的设备…"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Status

    @ViewBuilder
    private var loginStatusSection: some View {
        if !cloud.cloudLoginStatus.isEmpty {
            HStack(alignment: .top, spacing: 8) {
                if cloud.isCloudLoginActive && cloud.qrImageData == nil {
                    ProgressView().controlSize(.small).padding(.top, 1)
                } else if cloud.isCloudLoginActive {
                    Image(systemName: "qrcode.viewfinder")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .padding(.top, 1)
                } else {
                    Image(systemName: "info.circle")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .padding(.top, 1)
                }
                Text(cloud.cloudLoginStatus)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Candidates

    private var candidatesSelectionList: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(String(localized: "请选择需要添加的设备："))
                .font(.system(size: 13, weight: .semibold))

            if !cloud.cloudDevices.isEmpty {
                Text(String(localized: "台灯"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                ForEach(cloud.cloudDevices) { light in
                    let existing = manager.lamps.first(where: { $0.host == light.localIP && $0.isConfigured })
                    let isBuiltIn = LightHardwareModel.isBuiltInModel(light.model)
                    HStack(spacing: 10) {
                        Image(systemName: "lightbulb.2.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(.yellow)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 5) {
                                Text(light.name)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .lineLimit(1)
                                if !isBuiltIn {
                                    Text(String(localized: "通用适配"))
                                        .font(.system(size: 9, weight: .medium))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(
                                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                                .fill(Color.primary.opacity(0.07))
                                        )
                                        .help(String(localized: "非内置型号：按 MIoT 规格尝试开关、亮度与色温，部分功能可能不可用"))
                                }
                            }
                            Text(light.localIP.isEmpty ? String(localized: "由米家云端提供") : light.localIP)
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        if existing != nil {
                            Text(String(localized: "已添加"))
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        } else {
                            Button(String(localized: "添加")) {
                                Task {
                                    if let store = await manager.addLampFromCloud(light), !store.isConfigured {
                                        onEditLamp(store.lampID)
                                    }
                                }
                            }
                            .buttonStyle(MiBarPrimaryButtonStyle())
                            .controlSize(.small)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.04)))
                }
            }

            if !cloud.scannedCloudThermometers.isEmpty {
                Text(String(localized: "温湿度计"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                ForEach(cloud.scannedCloudThermometers) { record in
                    let isAdded = thermometerStore.devices.contains(where: { $0.normalizedMAC == record.normalizedMAC })
                    HStack(spacing: 10) {
                        Image(systemName: "thermometer.medium")
                            .font(.system(size: 13))
                            .foregroundStyle(.cyan)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 5) {
                                Text(record.name)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .lineLimit(1)
                                Text(record.modelType.shortName)
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                            }
                            Text("MAC: \(record.formattedMAC)")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        if isAdded {
                            Text(String(localized: "已添加"))
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        } else {
                            Button(String(localized: "添加")) {
                                thermometerStore.addFromCloudRecord(record)
                            }
                            .buttonStyle(MiBarPrimaryButtonStyle())
                            .controlSize(.small)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.04)))
                }
            }
        }
    }

    // MARK: - Bottom Actions

    private var bottomActionSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            if cloud.isCloudLoginActive {
                HStack(spacing: 10) {
                    if let loginURL = cloud.qrLoginURL, cloud.qrImageData != nil {
                        Button {
                            guard XiaomiCloudClient.isTrustedXiaomiURL(loginURL) else {
                                cloud.cloudLoginStatus = String(localized: "服务器返回了不受信任的登录地址，已拒绝打开")
                                return
                            }
                            cloud.markExternalBrowserLoginOpened()
                            NSWorkspace.shared.open(loginURL)
                        } label: {
                            Label(String(localized: "浏览器打开"), systemImage: "safari")
                        }
                        .buttonStyle(MiBarSecondaryButtonStyle())
                        .controlSize(.small)
                    }

                    Button(String(localized: "取消")) {
                        cloud.cancelCloudQRLogin(silent: true)
                    }
                    .buttonStyle(MiBarSecondaryButtonStyle())
                    .controlSize(.small)
                }
            } else if !hasDiscoveredItems {
                Button {
                    cloud.startCloudQRLogin()
                } label: {
                    Label(String(localized: "重新扫码"), systemImage: "qrcode.viewfinder")
                }
                .buttonStyle(MiBarPrimaryButtonStyle())
                .controlSize(.small)

                Button {
                    cloud.cancelCloudQRLogin(silent: true)
                    onManualEntry()
                } label: {
                    Label(String(localized: "手动输入 IP / Token（本地直连）"), systemImage: "keyboard")
                }
                .buttonStyle(MiBarSecondaryButtonStyle())
                .controlSize(.small)
            }
        }
    }
}
