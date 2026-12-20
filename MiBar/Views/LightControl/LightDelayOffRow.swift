import SwiftUI

/// 延时关灯控制行：未开启时展示 15/30/60 分钟快捷按钮，开启后展示剩余时间与取消按钮。
struct LightDelayOffRow: View {
    @Bindable var store: LightStore

    private let presetMinutes = [15, 30, 60]

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "timer")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(store.state.delayEnabled ? Color.orange : Color.secondary)

            if store.state.delayEnabled {
                Text(remainingText)
                    .font(.system(size: 11, weight: .medium))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(.primary)

                Spacer(minLength: 4)

                Button {
                    Task { await store.cancelDelayOff() }
                } label: {
                    Text(String(localized: "取消"))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background {
                            Capsule(style: .continuous)
                                .fill(Color.orange.opacity(0.14))
                        }
                        .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(!store.isConnected || store.isWorking)
            } else {
                Text(String(localized: "延时关灯"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)

                Spacer(minLength: 4)

                ForEach(presetMinutes, id: \.self) { minutes in
                    Button {
                        Task { await store.setDelayOff(minutes: minutes) }
                    } label: {
                        Text(String(localized: "\(minutes) 分钟"))
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(Color.primary.opacity(0.06))
                            }
                            .overlay {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.7)
                            }
                            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(!store.state.isOn || !store.isConnected || store.isWorking)
                }
            }
        }
        .opacity(store.state.delayEnabled || store.state.isOn ? 1 : 0.5)
        .help(String(localized: "延时关灯：到达设定时间后自动关闭台灯"))
    }

    private var remainingText: String {
        let minutes = store.state.delayRemainMinutes > 0
            ? store.state.delayRemainMinutes
            : store.state.delayMinutes
        return String(localized: "\(minutes) 分钟后关灯")
    }
}
