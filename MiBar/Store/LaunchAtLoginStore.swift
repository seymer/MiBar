import Foundation
import Observation
import ServiceManagement

/// 原生「登录时自动启动」状态管理：直接使用系统 `SMAppService.mainApp` 登录项。
@MainActor
@Observable
final class LaunchAtLoginStore {
    static let shared = LaunchAtLoginStore()

    private let service: SMAppService
    private(set) var status: SMAppService.Status
    private(set) var errorMessage: String?
    private(set) var isUpdating = false

    /// 开关状态：已启用或等待用户在系统设置中批准都视作用户已开启。
    var isEnabled: Bool {
        status == .enabled || status == .requiresApproval
    }

    var requiresApproval: Bool {
        status == .requiresApproval
    }

    init(service: SMAppService = .mainApp) {
        self.service = service
        self.status = service.status
    }

    /// 重新读取系统登录项状态（打开设置页或从系统设置返回时调用）。
    func refresh() {
        status = service.status
    }

    /// 设置登录时自动启动；失败时回读系统状态并保留错误提示。
    func setEnabled(_ enabled: Bool) {
        guard !isUpdating else { return }
        isUpdating = true
        errorMessage = nil
        defer {
            status = service.status
            isUpdating = false
        }

        do {
            if enabled {
                switch service.status {
                case .enabled:
                    break
                case .requiresApproval:
                    SMAppService.openSystemSettingsLoginItems()
                case .notRegistered, .notFound:
                    try service.register()
                    if service.status == .requiresApproval {
                        SMAppService.openSystemSettingsLoginItems()
                    }
                @unknown default:
                    try service.register()
                }
            } else if service.status != .notRegistered {
                try service.unregister()
            }
        } catch {
            errorMessage = String(localized: "无法更新登录项：") + error.localizedDescription
        }
    }

    /// 打开「系统设置 → 通用 → 登录项与扩展」让用户批准或管理登录项。
    func openSystemSettingsLoginItems() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
