import AppKit
import Carbon.HIToolbox
import SwiftUI

/// 全局快捷键录制按钮：点击后按下新的组合键即可修改，Esc 取消。
struct HotKeyRecorderButton: View {
    @Bindable var center: HotKeyCenter

    @State private var isRecording = false
    @State private var isHovered = false
    @State private var keyMonitor: Any?
    @State private var hintMessage: String?

    private var warningMessage: String? {
        if let hintMessage { return hintMessage }
        if center.registrationFailed { return String(localized: "该组合可能已被系统或其他应用占用") }
        return nil
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            HStack(spacing: 6) {
                if !isRecording, center.shortcut != .default {
                    Button(String(localized: "恢复默认")) {
                        hintMessage = nil
                        center.updateShortcut(.default)
                    }
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .buttonStyle(.plain)
                    .help(String(localized: "恢复默认快捷键 \(HotKeyShortcut.default.displayString)"))
                }

                Button {
                    toggleRecording()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isRecording ? "record.circle" : "keyboard")
                            .font(.system(size: 10, weight: .semibold))
                        Text(isRecording ? String(localized: "请按新组合…") : center.shortcut.displayString)
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .monospacedDigit()
                            .lineLimit(1)
                    }
                    .foregroundStyle(
                        isRecording
                            ? Color.accentColor
                            : (isHovered ? Color.primary : Color.secondary)
                    )
                    .padding(.horizontal, 8)
                    .frame(height: 26)
                    .background {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(
                                isRecording
                                    ? Color.accentColor.opacity(0.12)
                                    : Color.primary.opacity(isHovered ? 0.08 : 0.045)
                            )
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(
                                isRecording
                                    ? Color.accentColor.opacity(0.5)
                                    : Color.primary.opacity(0.08),
                                lineWidth: 0.8
                            )
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
                .onHover { isHovered = $0 }
                .help(String(localized: "点击后按下新的组合键，Esc 取消"))
            }

            if let warningMessage {
                Text(warningMessage)
                    .font(.system(size: 9))
                    .foregroundStyle(.orange)
                    .lineLimit(2)
                    .multilineTextAlignment(.trailing)
            }
        }
        .onDisappear {
            stopRecording()
        }
    }

    private func toggleRecording() {
        if isRecording {
            stopRecording()
        } else {
            startRecording()
        }
    }

    private func startRecording() {
        stopRecording()
        hintMessage = nil
        isRecording = true
        center.isRecording = true
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            handleKeyDown(event)
        }
    }

    private func stopRecording() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        if isRecording {
            isRecording = false
        }
        center.isRecording = false
    }

    private func handleKeyDown(_ event: NSEvent) -> NSEvent? {
        if event.keyCode == UInt16(kVK_Escape) {
            stopRecording()
            return nil
        }
        guard let shortcut = HotKeyShortcut(event: event) else {
            hintMessage = String(localized: "请至少按住一个修饰键（⌘ ⌥ ⌃ ⇧），或使用 F1–F20")
            return nil
        }
        let succeeded = center.updateShortcut(shortcut)
        stopRecording()
        if !succeeded {
            hintMessage = String(localized: "该组合可能已被占用，已保留原快捷键")
        }
        return nil
    }
}
