import AppKit
import CoreBluetooth
import SwiftUI

/// 按固定周期刷新相对更新时间，避免面板长时间停留时仍显示“刚刚更新”。
struct ThermometerRelativeTimeText: View {
    let timestamp: Date

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { context in
            Text(ThermometerReading.relativeTimeString(from: timestamp, to: context.date))
        }
    }
}

/// 温湿度计尚未收到广播读数时的蓝牙状态说明与可操作指引。
struct ThermometerWaitingHintView: View {
    @Bindable var store: ThermometerStore

    private var accentColor: Color {
        store.bluetoothState == .poweredOn && store.isScanning ? Color.cyan : Color.orange
    }

    private var iconName: String {
        switch store.bluetoothState {
        case .poweredOn:
            return store.isScanning ? "antenna.radiowaves.left.and.right" : "hourglass"
        case .poweredOff:
            return "bluetooth"
        case .unauthorized:
            return "lock.trianglebadge.exclamationmark"
        case .unsupported:
            return "bolt.horizontal.circle"
        case .resetting, .unknown:
            return "hourglass"
        @unknown default:
            return "questionmark.circle"
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: iconName)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(accentColor)
                .frame(width: 14, height: 14)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 2) {
                Text(store.waitingBroadcastText)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.primary)
                Text(store.waitingBroadcastHelp)
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 4)

            if store.bluetoothState == .poweredOn, store.isScanning {
                compactButton(title: String(localized: "重新扫描")) {
                    store.restartScanning()
                }
            } else if store.bluetoothState == .unauthorized {
                compactButton(title: String(localized: "打开设置")) {
                    openBluetoothPrivacySettings()
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(accentColor.opacity(0.07))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(accentColor.opacity(0.16), lineWidth: 0.8)
        }
    }

    private func compactButton(title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.primary)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(Capsule().fill(Color.primary.opacity(0.07)))
        }
        .buttonStyle(.plain)
    }

    private func openBluetoothPrivacySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth") else {
            return
        }
        NSWorkspace.shared.open(url)
    }
}
