import AppKit
import SwiftUI

/// 台灯详情参数配置与移除组件
struct LightDetailView: View {
    @Bindable var store: LightStore
    let onBack: () -> Void
    let onDeviceRemoved: () -> Void

    @State private var isTokenVisible = false
    @State private var isBackHovered = false
    @State private var isConfirmingRemove = false

    private var showsHostError: Bool {
        !store.host.isEmpty && !store.isHostInputValid
    }

    private var showsTokenError: Bool {
        !store.tokenHex.isEmpty && !store.isTokenInputValid
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // MARK: - Header Bar
            headerBar

            // MARK: - LAN Parameters Input
            lanParametersSection

            // MARK: - Action Buttons
            actionButtons
        }
    }

    // MARK: - Header Bar

    private var headerBar: some View {
        HStack(spacing: 8) {
            Button {
                withAnimation { onBack() }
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

            Spacer()

            Text(String(localized: "台灯详情配置"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)

            Spacer()

            Color.clear.frame(width: 70, height: 32)
        }
    }

    // MARK: - Parameters Input

    private var lanParametersSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(String(localized: "局域网直连参数"))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)

            // IP 地址输入
            HStack(spacing: 8) {
                Image(systemName: "network")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(width: 16)

                TextField(String(localized: "台灯 IPv4 地址 (例: 192.168.31.200)"), text: $store.host)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))

                if !store.host.isEmpty {
                    Button {
                        store.host = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 36)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.045)))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(
                        showsHostError ? Color.orange.opacity(0.55) : Color.primary.opacity(0.08),
                        lineWidth: 1
                    )
            )

            if showsHostError {
                validationHint(String(localized: "请输入有效的 IPv4 地址，例如 192.168.1.100"))
            }

            // Token 输入
            HStack(spacing: 8) {
                Image(systemName: "key.horizontal.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(width: 16)

                if isTokenVisible {
                    TextField(String(localized: "32 位 Token (Hex)"), text: $store.tokenHex)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12, design: .monospaced))
                } else {
                    SecureField(String(localized: "32 位 Token (Hex)"), text: $store.tokenHex)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                }

                if !store.tokenHex.isEmpty {
                    Button {
                        isTokenVisible.toggle()
                    } label: {
                        Image(systemName: isTokenVisible ? "eye.slash.fill" : "eye.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)

                    Button {
                        store.tokenHex = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 36)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.045)))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(
                        showsTokenError ? Color.orange.opacity(0.55) : Color.primary.opacity(0.08),
                        lineWidth: 1
                    )
            )

            if showsTokenError {
                validationHint(String(localized: "Token 应为 32 位十六进制字符"))
            }
        }
    }

    private func validationHint(_ message: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 9))
            Text(message)
                .font(.system(size: 10))
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(.orange)
        .padding(.leading, 2)
    }

    // MARK: - Action Buttons

    private var actionButtons: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !store.isConnected && !store.statusText.isEmpty && store.statusText != String(localized: "尚未连接") && store.statusText != String(localized: "未配置") {
                Text(store.statusText)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                Button {
                    Task {
                        if await store.saveConfiguration() {
                            withAnimation { onBack() }
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        if store.isWorking {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "checkmark.circle.fill")
                        }
                        Text(String(localized: "保存并连接"))
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(MiBarPrimaryButtonStyle())
                .disabled(!store.isConfigured || store.isWorking)

                Button(role: .destructive) {
                    if isConfirmingRemove {
                        store.removeLightDevice()
                        withAnimation { onDeviceRemoved() }
                    } else {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            isConfirmingRemove = true
                        }
                    }
                } label: {
                    Text(isConfirmingRemove ? String(localized: "确认移除?") : String(localized: "移除台灯"))
                        .foregroundStyle(.red)
                        .padding(.horizontal, 6)
                }
                .buttonStyle(MiBarDestructiveButtonStyle())
            }
        }
    }
}
