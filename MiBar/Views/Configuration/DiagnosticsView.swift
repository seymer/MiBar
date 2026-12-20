import AppKit
import SwiftUI

/// 诊断面板：展示当前设备摘要与最近 miIO 请求记录，一键复制脱敏后的诊断信息。
struct DiagnosticsView: View {
    @Bindable var store: LightStore
    let onBack: () -> Void

    @State private var isBackHovered = false
    @State private var entries: [MiIODiagnosticEntry] = []
    @State private var copyFeedback: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerBar

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 10) {
                    deviceCard
                    actionsRow
                    requestsCard
                }
            }
            .frame(maxHeight: 420)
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
                        .font(.system(size: 11, weight: .semibold))
                    Text("列表")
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

            Spacer(minLength: 4)

            Text("诊断信息")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)

            Spacer(minLength: 4)

            Button {
                reloadEntries()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .background {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.primary.opacity(0.05))
                    }
            }
            .buttonStyle(.plain)
            .help("刷新请求记录")
        }
    }

    // MARK: - Device Summary

    private var deviceCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: "lightbulb")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text("当前设备")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
            }

            infoRow(title: "型号", value: store.model.isEmpty ? "未知" : "\(store.displayName)（\(store.model)）")
            infoRow(title: "连接", value: connectionText)
            infoRow(title: "状态", value: stateText)
            if let notice = store.profileResolutionNotice {
                infoRow(title: "规格解析", value: notice, isWarning: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.8)
        }
    }

    private func infoRow(title: String, value: String, isWarning: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .frame(width: 52, alignment: .leading)
            Text(value)
                .font(.system(size: 10.5))
                .foregroundStyle(isWarning ? Color.orange : Color.primary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    private var connectionText: String {
        let base = store.isConnected ? "已连接" : "未连接"
        let offlineSuffix = store.isDeviceOffline ? "（后台同步连续失败）" : ""
        return base + offlineSuffix
    }

    private var stateText: String {
        let power = store.state.isOn ? "开灯" : "关灯"
        let modeText: String
        if let mode = store.state.mode {
            modeText = store.profile.modes.first(where: { $0.id == mode })?.title ?? "模式 \(mode)"
        } else {
            modeText = "未知"
        }
        let delayText = store.state.delayEnabled ? " · 延时剩余 \(store.state.delayRemainMinutes) 分钟" : ""
        return "\(power) · 亮度 \(store.state.brightness)% · 色温 \(store.state.colorTemperature)K · 模式 \(modeText)\(delayText)"
    }

    // MARK: - Actions

    private var actionsRow: some View {
        HStack(spacing: 8) {
            Button {
                copyDiagnostics()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text(copyFeedback ?? "复制诊断信息")
                        .font(.system(size: 11, weight: .medium))
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(MiBarPrimaryButtonStyle())

            Button {
                MiIODiagnostics.shared.clear()
                reloadEntries()
            } label: {
                Text("清空记录")
                    .font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 8)
            }
            .buttonStyle(MiBarSecondaryButtonStyle())
            .disabled(entries.isEmpty)
        }
    }

    // MARK: - Requests

    private var requestsCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "waveform.path.ecg")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text("最近 miIO 请求")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(entries.count) 条")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
            }

            if entries.isEmpty {
                Text("暂无请求记录")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                    .padding(.vertical, 6)
            } else {
                ForEach(entries) { entry in
                    entryRow(entry)
                }
                Text("仅记录方法、siid/piid、耗时与错误码，不包含 Token。")
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
                    .padding(.top, 2)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.8)
        }
    }

    private func entryRow(_ entry: MiIODiagnosticEntry) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(entry.timestamp, format: .dateTime.hour().minute().second())
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(.tertiary)
                .frame(width: 52, alignment: .leading)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(entry.method)
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.primary)
                    Text(entry.detail)
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Text("\(entry.durationMilliseconds)ms · \(entry.outcomeText)")
                    .font(.system(size: 9, design: .rounded))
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
        copyFeedback = "已复制"
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            if copyFeedback == "已复制" {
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
            "型号: \(store.model.isEmpty ? "未知" : store.model)",
            "名称: \(store.displayName)",
            "IP: \(store.host.isEmpty ? "未配置" : store.host)",
            "连接: \(connectionText)",
            "状态: \(stateText)",
            "延时关灯: \(store.state.delayEnabled ? "剩余 \(store.state.delayRemainMinutes) 分钟（设定 \(store.state.delayMinutes) 分钟）" : "未开启")",
        ]
        if let notice = store.profileResolutionNotice {
            lines.append("规格解析提示: \(notice)")
        }
        return lines
    }

    private var profileLines: [String] {
        let profile = store.profile
        var lines: [String] = [
            "色温范围: \(profile.colorTemperatureRange.lowerBound)–\(profile.colorTemperatureRange.upperBound)K",
            "模式: \(profile.modes.isEmpty ? "无" : profile.modes.map { "\($0.id):\($0.title)" }.joined(separator: ", "))",
            "延时关灯: \(profile.supportsDelayOff ? "支持" : "不支持")",
        ]
        var extras: [String] = []
        if profile.gradientTime != nil { extras.append("渐变时间") }
        if profile.powerOnState != nil { extras.append("上电状态") }
        if profile.focusMode != nil { extras.append("专注模式") }
        if profile.vendor != nil { extras.append("vendor 扩展") }
        if !profile.actions.isEmpty {
            extras.append("设备端动作(\(profile.actions.map(\.id).joined(separator: "/")))")
        }
        lines.append("专属能力: \(extras.isEmpty ? "无" : extras.joined(separator: "、"))")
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
