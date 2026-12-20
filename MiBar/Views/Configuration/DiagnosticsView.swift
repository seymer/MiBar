import AppKit
import SwiftUI

/// 诊断面板：展示当前设备摘要与最近 miIO 请求记录，一键复制脱敏后的诊断信息。
struct DiagnosticsView: View {
    @Bindable var store: LightStore
    let onBack: () -> Void
    var showsBackButton: Bool = true

    @State private var isBackHovered = false
    @State private var entries: [MiIODiagnosticEntry] = []
    @State private var copyFeedback: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if showsBackButton {
                headerBar
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 12) {
                    deviceCard
                    actionsRow
                    requestsCard
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: showsBackButton ? 420 : .infinity)
        }
        .task {
            reloadEntries()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                reloadEntries()
            }
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 8) {
            Button {
                withAnimation { onBack() }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 12, weight: .semibold))
                    Text(String(localized: "列表"))
                        .font(.system(size: 13, weight: .medium))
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

            Spacer(minLength: 4)

            Text(String(localized: "诊断信息"))
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)

            Spacer(minLength: 4)

            Button {
                reloadEntries()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .background {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.primary.opacity(0.05))
                    }
            }
            .buttonStyle(.plain)
            .help(String(localized: "刷新请求记录"))
        }
    }

    // MARK: - Device Summary

    private var deviceCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(MiBarDesign.Palette.info.opacity(0.13))
                    Image(systemName: "lightbulb")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(MiBarDesign.Palette.info)
                }
                .frame(width: 24, height: 24)
                Text(String(localized: "当前设备"))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.primary)
            }

            infoRow(title: String(localized: "型号"), value: store.model.isEmpty ? String(localized: "未知") : "\(store.displayName)（\(store.model)）")
            infoRow(title: String(localized: "连接"), value: connectionText)
            infoRow(title: String(localized: "状态"), value: stateText)
            if let notice = store.profileResolutionNotice {
                infoRow(title: String(localized: "规格解析"), value: notice, isWarning: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            SettingsCardBackground(tint: MiBarDesign.Palette.info)
        }
        .overlay {
            RoundedRectangle(cornerRadius: MiBarDesign.Radius.large, style: .continuous)
                .strokeBorder(MiBarDesign.Palette.info.opacity(0.15), lineWidth: 0.8)
        }
    }

    private func infoRow(title: String, value: String, isWarning: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: 60, alignment: .leading)
            Text(value)
                .font(.system(size: 11.5))
                .foregroundStyle(isWarning ? Color.orange : Color.primary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    private var connectionText: String {
        let base = store.isConnected ? String(localized: "已连接") : String(localized: "未连接")
        let offlineSuffix = store.isDeviceOffline ? String(localized: "（后台同步连续失败）") : ""
        return base + offlineSuffix
    }

    private var stateText: String {
        let power = store.state.isOn ? String(localized: "开灯") : String(localized: "关灯")
        let modeText: String
        if let mode = store.state.mode {
            modeText = store.profile.modes.first(where: { $0.id == mode })?.title ?? String(localized: "模式 \(mode)")
        } else {
            modeText = String(localized: "未知")
        }
        let delayText = store.state.delayEnabled ? String(localized: " · 延时剩余 \(store.state.delayRemainMinutes) 分钟") : ""
        return String(localized: "\(power) · 亮度 \(store.state.brightness)% · 色温 \(store.state.colorTemperature)K · 模式 \(modeText)\(delayText)")
    }

    // MARK: - Actions

    private var actionsRow: some View {
        HStack(spacing: 10) {
            Button {
                copyDiagnostics()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 11.5, weight: .semibold))
                    Text(String(localized: "复制诊断信息"))
                        .font(.system(size: 12, weight: .medium))
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(MiBarPrimaryButtonStyle())
            .overlay(alignment: .topTrailing) {
                CopyStatusPill(text: copyFeedback)
                    .offset(x: 6, y: -30)
            }

            Button {
                MiIODiagnostics.shared.clear()
                reloadEntries()
            } label: {
                Text(String(localized: "清空记录"))
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 8)
            }
            .buttonStyle(MiBarSecondaryButtonStyle())
            .disabled(entries.isEmpty)
        }
    }

    // MARK: - Requests

    private var requestsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(MiBarDesign.Palette.info.opacity(0.13))
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(MiBarDesign.Palette.info)
                }
                .frame(width: 24, height: 24)
                Text(String(localized: "最近 miIO 请求"))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.primary)
                Spacer()
                Text(String(localized: "\(entries.count) 条"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            }

            if entries.isEmpty {
                Text(String(localized: "暂无请求记录"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
                    .padding(.vertical, 6)
            } else {
                ForEach(entries) { entry in
                    entryRow(entry)
                }
                Text(String(localized: "仅记录方法、siid/piid、耗时与错误码，不包含 Token。"))
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .padding(.top, 2)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            SettingsCardBackground(tint: MiBarDesign.Palette.info)
        }
        .overlay {
            RoundedRectangle(cornerRadius: MiBarDesign.Radius.large, style: .continuous)
                .strokeBorder(MiBarDesign.Palette.info.opacity(0.15), lineWidth: 0.8)
        }
    }

    private func entryRow(_ entry: MiIODiagnosticEntry) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(entry.timestamp, format: .dateTime.hour().minute().second())
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.tertiary)
                .frame(width: 60, alignment: .leading)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(entry.method)
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.primary)
                    Text(entry.detail)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Text("\(entry.durationMilliseconds)ms · \(entry.outcomeText)")
                    .font(.system(size: 10, design: .rounded))
                    .foregroundStyle(entry.isFailure ? Color.orange : Color.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
        .help("\(entry.method) \(entry.detail) · \(entry.durationMilliseconds)ms · \(entry.outcomeText)")
    }

    // MARK: - Report & Copy

    private func reloadEntries() {
        entries = Array(MiIODiagnostics.shared.recentEntries().reversed())
    }

    private func copyDiagnostics() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(makeReport(), forType: .string)
        copyFeedback = String(localized: "已复制")
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            if copyFeedback == String(localized: "已复制") {
                copyFeedback = nil
            }
        }
    }

    private var appVersionText: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "-"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "-"
        return "\(version) (\(build))"
    }

    private var deviceLines: [String] {
        var lines: [String] = [
            String(localized: "型号: \(store.model.isEmpty ? String(localized: "未知") : store.model)"),
            String(localized: "名称: \(store.displayName)"),
            "IP: \(store.host.isEmpty ? String(localized: "未配置") : store.host)",
            String(localized: "连接: \(connectionText)"),
            String(localized: "状态: \(stateText)"),
            String(localized: "延时关灯: \(store.state.delayEnabled ? String(localized: "剩余 \(store.state.delayRemainMinutes) 分钟（设定 \(store.state.delayMinutes) 分钟）") : String(localized: "未开启"))"),
        ]
        if let notice = store.profileResolutionNotice {
            lines.append(String(localized: "规格解析提示: \(notice)"))
        }
        return lines
    }

    private var profileLines: [String] {
        let profile = store.profile
        var lines: [String] = [
            String(localized: "色温范围: \(profile.colorTemperatureRange.lowerBound)–\(profile.colorTemperatureRange.upperBound)K"),
            String(localized: "模式: \(profile.modes.isEmpty ? String(localized: "无") : profile.modes.map { "\($0.id):\($0.title)" }.joined(separator: ", "))"),
            String(localized: "延时关灯: \(profile.supportsDelayOff ? String(localized: "支持") : String(localized: "不支持"))"),
        ]
        var extras: [String] = []
        if profile.gradientTime != nil { extras.append(String(localized: "渐变时间")) }
        if profile.powerOnState != nil { extras.append(String(localized: "上电状态")) }
        if profile.focusMode != nil { extras.append(String(localized: "专注模式")) }
        if profile.vendor != nil { extras.append(String(localized: "vendor 扩展")) }
        if !profile.actions.isEmpty {
            extras.append(String(localized: "设备端动作(\(profile.actions.map(\.id).joined(separator: "/")))"))
        }
        lines.append(String(localized: "专属能力: \(extras.isEmpty ? String(localized: "无") : extras.joined(separator: "、"))"))
        return lines
    }

    private func makeReport() -> String {
        MiIODiagnosticReport.makeReport(
            generatedAt: Date(),
            appVersion: appVersionText,
            systemVersion: ProcessInfo.processInfo.operatingSystemVersionString,
            deviceLines: deviceLines,
            profileLines: profileLines,
            entries: MiIODiagnostics.shared.recentEntries(),
            secrets: [store.tokenHex]
        )
    }
}
