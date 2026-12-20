import AppKit
import SwiftUI

private enum LampsRoute: Equatable {
    case list
    case editor(UUID?)
    case scanImport
    case capabilities(UUID)
}

/// 台灯与分组设置页：多台灯管理、添加/编辑、分组管理与分组命令。
struct LampsSettingsView: View {
    let manager: LampManager
    let thermometerStore: ThermometerStore

    @State private var router = SettingsRouter.shared
    @State private var route: LampsRoute = .list
    @State private var editingGroup: LampGroup?
    @State private var isCreatingGroup = false
    @State private var groupNotice: String?
    @State private var noticeIsError = false
    @State private var confirmingDeleteGroupID: UUID?

    var body: some View {
        Group {
            switch route {
            case .list:
                listView
            case .editor(let id):
                LampEditorView(
                    manager: manager,
                    lampID: id,
                    onDone: { route = .list },
                    onOpenCapabilities: { id in route = .capabilities(id) }
                )
            case .scanImport:
                CloudImportView(
                    manager: manager,
                    thermometerStore: thermometerStore,
                    onBack: { route = .list },
                    onManualEntry: { route = .editor(nil) },
                    onEditLamp: { id in route = .editor(id) }
                )
            case .capabilities(let id):
                if let store = manager.lamps.first(where: { $0.lampID == id }) {
                    LightCapabilitiesView(store: store, onBack: { route = .list })
                        .padding(SettingsMetrics.pagePadding)
                } else {
                    ContentUnavailableView(String(localized: "台灯不存在"), systemImage: "lightbulb.slash")
                }
            }
        }
        .onAppear { consumeRouterIntent() }
        .onChange(of: router.shouldOpenCloudImport) { _, _ in consumeRouterIntent() }
        .onChange(of: router.focusLampID) { _, _ in consumeRouterIntent() }
        .onChange(of: router.selectedTab) { _, newValue in
            if newValue == .lamps {
                consumeRouterIntent()
            }
        }
        .sheet(isPresented: $isCreatingGroup) {
            GroupEditorSheet(manager: manager, group: nil)
        }
        .sheet(item: $editingGroup) { group in
            GroupEditorSheet(manager: manager, group: group)
        }
    }

    private func consumeRouterIntent() {
        if router.shouldOpenCloudImport {
            router.shouldOpenCloudImport = false
            route = .scanImport
        } else if let id = router.focusLampID {
            router.focusLampID = nil
            route = .editor(id)
        }
    }

    // MARK: - List

    private var listView: some View {
        SettingsPageContainer {
            SettingsPageHeader(
                title: String(localized: "台灯与分组"),
                subtitle: String(localized: "管理多台米家台灯与分组快捷控制")
            ) {
                HStack(spacing: 8) {
                    Button {
                        manager.cloudImport.cancelCloudQRLogin(silent: true)
                        manager.cloudImport.startCloudQRLogin()
                        route = .scanImport
                    } label: {
                        Label(String(localized: "扫码添加"), systemImage: "qrcode.viewfinder")
                    }
                    .buttonStyle(MiBarSecondaryButtonStyle())
                    .controlSize(.small)

                    Button {
                        route = .editor(nil)
                    } label: {
                        Label(String(localized: "手动添加"), systemImage: "plus")
                    }
                    .buttonStyle(MiBarPrimaryButtonStyle())
                    .controlSize(.small)
                }
            }

            if let groupNotice {
                HStack(spacing: 8) {
                    Image(systemName: noticeIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(noticeIsError ? .orange : .green)
                    Text(groupNotice)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill((noticeIsError ? Color.orange : Color.green).opacity(0.08))
                }
            }

            SettingsCard(title: String(localized: "台灯 (\(manager.lamps.count))"), icon: "lightbulb.2", accent: MiBarDesign.Palette.lamp) {
                if manager.lamps.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Image(systemName: "lightbulb.slash")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(MiBarDesign.Palette.lamp.opacity(0.75))
                            Text(String(localized: "尚未添加台灯"))
                                .font(.system(size: 13, weight: .medium))
                        }
                        Text(String(localized: "通过米家扫码或手动填写 IP + Token 添加台灯；每盏台的 Token 独立保存在钥匙串。"))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 6)
                } else {
                    VStack(spacing: 8) {
                        ForEach(manager.lamps, id: \.lampID) { lamp in
                            lampRow(lamp)
                        }
                    }
                }
            }

            SettingsCard(title: String(localized: "分组 (\(manager.groups.count))"), icon: "square.stack.3d.up", accent: MiBarDesign.Palette.warning) {
                VStack(alignment: .leading, spacing: 10) {
                    if manager.groups.isEmpty {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "square.stack.3d.up")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(MiBarDesign.Palette.warning.opacity(0.75))
                            Text(String(localized: "还没有分组。新建分组后，可一键对组内台灯执行开关、亮度、色温与延时命令。"))
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else {
                        ForEach(manager.groups) { group in
                            groupRow(group)
                        }
                    }
                    Button {
                        isCreatingGroup = true
                    } label: {
                        Label(String(localized: "新建分组"), systemImage: "plus")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .buttonStyle(MiBarSecondaryButtonStyle())
                    .controlSize(.small)
                    .padding(.top, 2)
                }
            }
        }
    }

    private func lampRow(_ lamp: LightStore) -> some View {
        let isSelected = lamp.lampID == manager.selectedLampID
        return HStack(spacing: 12) {
            Image(systemName: lamp.isConfigured ? "lightbulb.2.fill" : "lightbulb")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(lamp.isConfigured ? (lamp.state.isOn ? Color.orange : Color.secondary) : Color.orange.opacity(0.5))
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(lamp.displayName)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                    if isSelected {
                        badge(String(localized: "当前"), color: .accentColor)
                    }
                    if !lamp.isConfigured {
                        badge(String(localized: "未配置"), color: .orange)
                    }
                    if lamp.isConnected && lamp.state.isOn {
                        badge(String(localized: "已开灯"), color: .orange)
                    }
                }
                Text(lampSummary(lamp))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if !isSelected {
                Button(String(localized: "设为当前")) {
                    manager.selectLamp(lamp.lampID)
                }
                .buttonStyle(MiBarSecondaryButtonStyle())
                .controlSize(.small)
            }

            Button {
                route = .editor(lamp.lampID)
            } label: {
                HStack(spacing: 3) {
                    Text(String(localized: "编辑"))
                        .font(.system(size: 11.5, weight: .medium))
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 9)
                .frame(height: 28)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.05)))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(isSelected ? 0.055 : 0.025))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(isSelected ? Color.accentColor.opacity(0.25) : Color.primary.opacity(0.06), lineWidth: 0.8)
        }
    }

    private func lampSummary(_ lamp: LightStore) -> String {
        let ip = lamp.host.isEmpty ? String(localized: "未填写 IP") : "IP: \(lamp.host)"
        let model = lamp.model.isEmpty ? String(localized: "型号未知") : lamp.model
        let status: String
        if lamp.isConnected {
            status = lamp.state.isOn
                ? String(localized: "已开灯 · 亮度 \(lamp.state.brightness)% · \(lamp.state.colorTemperature)K")
                : String(localized: "已关灯（待机）")
        } else if lamp.isConfigured {
            status = String(localized: "未连接")
        } else {
            status = String(localized: "待补全配置")
        }
        return "\(ip) · \(model) · \(status)"
    }

    private func badge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(Capsule().fill(color.opacity(0.12)))
    }

    private func beginGroupDeleteConfirmation(_ id: UUID) {
        confirmingDeleteGroupID = id
        Task {
            try? await Task.sleep(for: .seconds(3))
            if confirmingDeleteGroupID == id {
                confirmingDeleteGroupID = nil
            }
        }
    }

    private func groupRow(_ group: LampGroup) -> some View {
        let members = manager.lamps(in: group)
        let configuredCount = members.filter(\.isConfigured).count
        let isEnabled = configuredCount > 0
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "square.stack.3d.up.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(group.name)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                Text(String(localized: "\(configuredCount)/\(members.count) 盏可用"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 6)

                if confirmingDeleteGroupID == group.id {
                    Button(String(localized: "取消")) {
                        confirmingDeleteGroupID = nil
                    }
                    .buttonStyle(MiBarSecondaryButtonStyle())
                    .controlSize(.small)

                    Button(role: .destructive) {
                        manager.removeGroup(id: group.id)
                        confirmingDeleteGroupID = nil
                        groupNotice = String(localized: "已移除分组「\(group.name)」")
                        noticeIsError = false
                    } label: {
                        Text(String(localized: "确认移除?"))
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .buttonStyle(MiBarDestructiveButtonStyle())
                    .controlSize(.small)
                } else {
                    Button {
                        editingGroup = group
                    } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 26, height: 26)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.045)))
                    }
                    .buttonStyle(.plain)
                    .help(String(localized: "编辑分组"))

                    Button {
                        beginGroupDeleteConfirmation(group.id)
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 26, height: 26)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.045)))
                    }
                    .buttonStyle(.plain)
                    .help(String(localized: "删除分组"))
                }
            }

            if confirmingDeleteGroupID == group.id {
                Text(String(localized: "只删除分组，不会删除组内台灯。"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }

            HStack(spacing: 8) {
                groupActionButton(String(localized: "开启全部"), icon: "power") {
                    run(.power(true), group: group)
                }
                groupActionButton(String(localized: "关闭全部"), icon: "power.circle") {
                    run(.power(false), group: group)
                }

                groupMenuButton(String(localized: "亮度"), icon: "sun.max") {
                    ForEach([25, 50, 75, 100], id: \.self) { preset in
                        Button("\(preset)%") {
                            run(.brightness(preset), group: group)
                        }
                    }
                }
                .disabled(!isEnabled)
                .opacity(isEnabled ? 1 : 0.45)

                groupMenuButton(String(localized: "色温"), icon: "thermometer.sun") {
                    ForEach([3000, 4000, 5000, 6500], id: \.self) { kelvin in
                        Button("\(kelvin)K") {
                            run(.colorTemperature(kelvin), group: group)
                        }
                    }
                }
                .disabled(!isEnabled)
                .opacity(isEnabled ? 1 : 0.45)

                groupMenuButton(String(localized: "延时"), icon: "timer") {
                    ForEach([15, 30, 60], id: \.self) { minutes in
                        Button(String(localized: "\(minutes) 分钟后关灯")) {
                            run(.delayOff(minutes: minutes), group: group)
                        }
                    }
                    Divider()
                    Button(String(localized: "取消延时关灯")) {
                        run(.cancelDelayOff, group: group)
                    }
                }
                .disabled(!isEnabled)
                .opacity(isEnabled ? 1 : 0.45)

                Spacer(minLength: 0)
            }
        }
        .padding(12)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.025))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.8)
        }
    }

    private func groupActionButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                Text(title)
            }
        }
        .buttonStyle(MiBarSecondaryButtonStyle())
        .controlSize(.small)
    }

    private func groupMenuButton<Content: View>(
        _ title: String,
        icon: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        Menu {
            content()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.045)))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private func run(_ command: LampGroupCommand, group: LampGroup) {
        groupNotice = String(localized: "正在向「\(group.name)」下发命令…")
        noticeIsError = false
        Task {
            let summary = await manager.applyGroupCommand(command, to: group.id)
            var parts: [String] = []
            if !summary.succeeded.isEmpty {
                parts.append(String(localized: "成功 \(summary.succeeded.count) 盏"))
            }
            if !summary.failed.isEmpty {
                parts.append(String(localized: "失败 \(summary.failed.count) 盏"))
            }
            if !summary.skipped.isEmpty {
                parts.append(String(localized: "跳过 \(summary.skipped.count) 盏（不支持）"))
            }
            if parts.isEmpty {
                parts.append(String(localized: "分组内没有可用台灯"))
            }
            groupNotice = String(localized: "「\(group.name)」：\(parts.joined(separator: "，"))")
            noticeIsError = !summary.failed.isEmpty
        }
    }
}

// MARK: - Lamp Editor

struct LampEditorView: View {
    let manager: LampManager
    let lampID: UUID?
    let onDone: () -> Void
    let onOpenCapabilities: (UUID) -> Void

    @State private var name = ""
    @State private var host = ""
    @State private var token = ""
    @State private var isTokenVisible = false
    @State private var isSaving = false
    @State private var isDiscovering = false
    @State private var errorMessage: String?
    @State private var isConfirmingRemove = false
    @State private var copyFeedback: String?
    @State private var didLoad = false

    private var store: LightStore? {
        guard let lampID else { return nil }
        return manager.lamps.first(where: { $0.lampID == lampID })
    }

    private var isEditing: Bool { store != nil }
    private var isHostValid: Bool { LampValidation.isValidHost(host) }
    private var isTokenValid: Bool { LampValidation.isValidToken(token) }
    private var canSave: Bool { isHostValid && isTokenValid && !isSaving }

    var body: some View {
        SettingsPageContainer {
                SettingsPageHeader(
                    title: isEditing ? String(localized: "编辑台灯") : String(localized: "添加台灯"),
                    subtitle: isEditing
                        ? String(localized: "修改名称、IP 与 Token；Token 仅保存在本机钥匙串")
                        : String(localized: "填写台灯局域网 IPv4 地址与 32 位 Token"),
                    onBack: onDone
                )

                if let store {
                    statusCard(store)
                }

                SettingsCard(title: String(localized: "局域网直连参数"), icon: "network", accent: MiBarDesign.Palette.info) {
                    VStack(alignment: .leading, spacing: 12) {
                        fieldLabel(String(localized: "名称（可选）"))
                        TextField(String(localized: "例如：书桌台灯"), text: $name)
                            .textFieldStyle(.plain)
                            .font(.system(size: 13))
                            .padding(.horizontal, 12)
                            .frame(height: 36)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.045)))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))

                        copyableFieldLabel(
                            String(localized: "IP 地址"),
                            value: host,
                            help: String(localized: "复制 IP"),
                            isEnabled: !host.isEmpty
                        )
                        TextField(String(localized: "台灯 IPv4 地址 (例: 192.168.31.200)"), text: $host)
                            .textFieldStyle(.plain)
                            .font(.system(size: 13, design: .monospaced))
                            .padding(.horizontal, 12)
                            .frame(height: 36)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.045)))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .strokeBorder(
                                        !host.isEmpty && !isHostValid ? Color.orange.opacity(0.55) : Color.primary.opacity(0.08),
                                        lineWidth: 1
                                    )
                            )
                        if !host.isEmpty && !isHostValid {
                            hint(String(localized: "请输入有效的 IPv4 地址，例如 192.168.1.100"), color: .orange)
                        }

                        copyableFieldLabel(
                            String(localized: "Token"),
                            value: maskedToken(token),
                            help: String(localized: "复制脱敏 Token"),
                            isEnabled: !token.isEmpty
                        )
                        HStack(spacing: 8) {
                            Group {
                                if isTokenVisible {
                                    TextField(String(localized: "32 位 Token (Hex)"), text: $token)
                                        .font(.system(size: 13, design: .monospaced))
                                } else {
                                    SecureField(String(localized: "32 位 Token (Hex)"), text: $token)
                                        .font(.system(size: 13))
                                }
                            }
                            .textFieldStyle(.plain)

                            if !token.isEmpty {
                                Button {
                                    isTokenVisible.toggle()
                                } label: {
                                    Image(systemName: isTokenVisible ? "eye.slash.fill" : "eye.fill")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 12)
                        .frame(height: 36)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.045)))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .strokeBorder(
                                    !token.isEmpty && !isTokenValid ? Color.orange.opacity(0.55) : Color.primary.opacity(0.08),
                                    lineWidth: 1
                                )
                        )
                        if !token.isEmpty && !isTokenValid {
                            hint(String(localized: "Token 应为 32 位十六进制字符"), color: .orange)
                        }
                    }
                }

                if let errorMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11))
                        Text(errorMessage)
                            .font(.system(size: 11.5))
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.orange.opacity(0.08)))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.orange.opacity(0.18), lineWidth: 0.8))
                }

                HStack(spacing: 10) {
                    Button {
                        save()
                    } label: {
                        HStack(spacing: 6) {
                            if isSaving {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "checkmark.circle.fill")
                            }
                            Text(isEditing ? String(localized: "保存并连接") : String(localized: "添加并连接"))
                        }
                        .frame(minWidth: 140)
                    }
                    .buttonStyle(MiBarPrimaryButtonStyle())
                    .disabled(!canSave)

                    if let store, isEditing {
                        Button(role: .destructive) {
                            if isConfirmingRemove {
                                manager.removeLamp(id: store.lampID)
                                onDone()
                            } else {
                                beginLampRemoveConfirmation()
                            }
                        } label: {
                            Text(isConfirmingRemove ? String(localized: "确认移除?") : String(localized: "移除台灯"))
                                .foregroundStyle(.red)
                        }
                        .buttonStyle(MiBarDestructiveButtonStyle())
                    }

                    Spacer()
                }
                .padding(.top, 2)

                if isConfirmingRemove {
                    Text(String(localized: "该台灯 Token 会从钥匙串删除，分组内成员会同步更新。"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
        }
        .onAppear {
            guard !didLoad else { return }
            didLoad = true
            if let store {
                name = store.name
                host = store.host
                token = store.tokenHex
            }
        }
        .overlay(alignment: .topTrailing) {
            CopyStatusPill(text: copyFeedback)
                .padding(.trailing, 12)
        }
    }

    private func statusCard(_ store: LightStore) -> some View {
        SettingsCard(title: String(localized: "连接状态"), icon: "wifi", accent: MiBarDesign.Palette.success) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 7) {
                    Circle()
                        .fill(store.isConnected ? Color.green : Color.orange)
                        .frame(width: 8, height: 8)
                    Text(store.isConnected ? String(localized: "已连接") : (store.isConfigured ? String(localized: "未连接") : String(localized: "待补全配置")))
                        .font(.system(size: 12.5, weight: .medium))
                    Text(store.displayName)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    if !store.model.isEmpty {
                        Text("(\(store.model))")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }

                if let notice = store.profileResolutionNotice {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.orange)
                        Text(notice)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button(String(localized: "重试")) {
                            Task { await store.retryProfileResolution() }
                        }
                        .buttonStyle(MiBarSecondaryButtonStyle())
                        .controlSize(.small)
                    }
                }

                HStack(spacing: 8) {
                    Button {
                        isDiscovering = true
                        Task {
                            _ = await store.discoverAndUpdateHost()
                            host = store.host
                            isDiscovering = false
                        }
                    } label: {
                        HStack(spacing: 4) {
                            if isDiscovering {
                                ProgressView().controlSize(.mini)
                            }
                            Text(isDiscovering ? String(localized: "查找中…") : String(localized: "IP 自动发现"))
                        }
                    }
                    .buttonStyle(MiBarSecondaryButtonStyle())
                    .controlSize(.small)
                    .disabled(isDiscovering || store.isWorking)

                    if store.supportsModelSpecificSettings {
                        Button {
                            onOpenCapabilities(store.lampID)
                        } label: {
                            Label(String(localized: "型号专属设置"), systemImage: "slider.horizontal.3")
                        }
                        .buttonStyle(MiBarSecondaryButtonStyle())
                        .controlSize(.small)
                    }

                    Spacer()
                }
            }
        }
    }

    private func fieldLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(.secondary)
    }

    private func copyableFieldLabel(
        _ text: String,
        value: String,
        help: String,
        isEnabled: Bool
    ) -> some View {
        HStack(spacing: 8) {
            fieldLabel(text)
            Spacer(minLength: 4)
            Button {
                copyToPasteboard(value, feedback: String(localized: "已复制"))
            } label: {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help(help)
            .disabled(!isEnabled)
            .opacity(isEnabled ? 1 : 0.35)
        }
    }

    private func maskedToken(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 8 else {
            return String(repeating: "•", count: max(trimmed.count, 4))
        }
        let hidden = max(trimmed.count - 8, 4)
        return String(trimmed.prefix(4))
            + String(repeating: "•", count: hidden)
            + String(trimmed.suffix(4))
    }

    private func copyToPasteboard(_ value: String, feedback: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(value, forType: .string)
        withAnimation {
            copyFeedback = feedback
        }
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            if copyFeedback == feedback {
                withAnimation {
                    copyFeedback = nil
                }
            }
        }
    }

    private func hint(_ text: String, color: Color) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 10))
            Text(text)
                .font(.system(size: 11))
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(color)
    }

    private func save() {
        guard canSave else { return }
        errorMessage = nil
        isSaving = true
        Task {
            if let store {
                store.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
                store.host = host.trimmingCharacters(in: .whitespacesAndNewlines)
                store.tokenHex = token.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let connected = await store.saveConfiguration()
                if connected {
                    store.updateName(store.name)
                    isSaving = false
                    onDone()
                } else {
                    errorMessage = store.statusText
                    isSaving = false
                }
            } else {
                let created = await manager.addLamp(name: name, host: host, token: token)
                isSaving = false
                if created != nil {
                    onDone()
                } else {
                    errorMessage = String(localized: "添加失败，请检查 IP 地址与 32 位 Token")
                }
            }
        }
    }

    private func beginLampRemoveConfirmation() {
        withAnimation(.easeInOut(duration: 0.16)) {
            isConfirmingRemove = true
        }
        Task {
            try? await Task.sleep(for: .seconds(3))
            if isConfirmingRemove {
                isConfirmingRemove = false
            }
        }
    }
}

// MARK: - Group Editor

struct GroupEditorSheet: View {
    let manager: LampManager
    let group: LampGroup?

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var selectedIDs: Set<UUID>

    init(manager: LampManager, group: LampGroup?) {
        self.manager = manager
        self.group = group
        _name = State(initialValue: group?.name ?? "")
        _selectedIDs = State(initialValue: Set(group?.lampIDs ?? []))
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(group == nil ? String(localized: "新建分组") : String(localized: "编辑分组"))
                .font(.system(size: 16, weight: .semibold))

            VStack(alignment: .leading, spacing: 7) {
                Text(String(localized: "分组名称"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField(String(localized: "例如：书房 / 客厅"), text: $name)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .padding(.horizontal, 12)
                    .frame(height: 36)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.09), lineWidth: 1))
            }

            VStack(alignment: .leading, spacing: 7) {
                Text(String(localized: "包含台灯"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                if manager.lamps.isEmpty {
                    Text(String(localized: "还没有台灯，请先添加台灯。"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                } else {
                    ScrollView(.vertical) {
                        VStack(alignment: .leading, spacing: 9) {
                            ForEach(manager.lamps, id: \.lampID) { lamp in
                                Toggle(isOn: Binding(
                                    get: { selectedIDs.contains(lamp.lampID) },
                                    set: { isOn in
                                        if isOn {
                                            selectedIDs.insert(lamp.lampID)
                                        } else {
                                            selectedIDs.remove(lamp.lampID)
                                        }
                                    }
                                )) {
                                    Text(lamp.displayName)
                                        .font(.system(size: 12.5))
                                }
                                .toggleStyle(.checkbox)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                    }
                    .frame(maxHeight: 200)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.03)))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.8))
                }
            }

            HStack(spacing: 10) {
                Spacer()
                Button(String(localized: "取消")) {
                    dismiss()
                }
                .buttonStyle(MiBarSecondaryButtonStyle())
                .controlSize(.small)

                Button(String(localized: "保存")) {
                    save()
                }
                .buttonStyle(MiBarPrimaryButtonStyle())
                .controlSize(.small)
                .disabled(trimmedName.isEmpty)
            }
        }
        .padding(24)
        .frame(width: 380)
    }

    private func save() {
        let orderedIDs = manager.lamps.map(\.lampID).filter { selectedIDs.contains($0) }
        if var existing = group {
            existing.name = trimmedName
            existing.lampIDs = orderedIDs
            manager.updateGroup(existing)
        } else {
            manager.addGroup(name: trimmedName, lampIDs: orderedIDs)
        }
        dismiss()
    }
}
