import Foundation
import Observation
import os.log

private nonisolated let cloudLogger = Logger(subsystem: "MiBar", category: "CloudImportStore")

/// 米家扫码登录与候选设备发现状态（与单台台灯控制器解耦，供多台灯/温湿度计导入复用）。
@MainActor
@Observable
final class CloudImportStore {
    var qrImageData: Data?
    var qrLoginURL: URL?
    var cloudDevices: [XiaomiCloudDevice] = []
    var scannedCloudThermometers: [CloudThermometerRecord] = []
    var cloudLoginStatus = ""
    var isCloudLoginActive = false
    var isWaitingExternalBrowserLogin = false
    var onThermometerDiscovered: (@MainActor (XiaomiCloudDevice, String) -> Void)?
    var onCloudThermometersDiscovered: (@MainActor ([CloudThermometerRecord]) -> Void)?

    private var cloudLoginTask: Task<Void, Never>?
    private var activeCloudClient: XiaomiCloudClient?
    private var cloudLoginGeneration = 0

    /// 启动原生小米二维码登录并等待设备导入。
    func startCloudQRLogin() {
        cloudLogger.info("📲 [CloudImportStore] 启动米家二维码扫码登录流程...")
        cloudLoginTask?.cancel()
        if let existingClient = activeCloudClient {
            activeCloudClient = nil
            Task { await existingClient.invalidate() }
        }
        cloudLoginGeneration += 1
        let generation = cloudLoginGeneration
        qrImageData = nil
        qrLoginURL = nil
        cloudDevices = []
        scannedCloudThermometers = []
        cloudLoginStatus = String(localized: "正在向小米获取二维码…")
        isCloudLoginActive = true
        isWaitingExternalBrowserLogin = false
        cloudLoginTask = Task { [weak self] in
            await self?.performCloudQRLogin(generation: generation)
        }
    }

    /// 标记用户已跳转至外部浏览器完成登录，避免窗口失焦关闭时误停轮询。
    func markExternalBrowserLoginOpened() {
        isWaitingExternalBrowserLogin = true
    }

    /// 取消当前二维码登录并清除短期会话界面。没有活动会话时静默返回，避免关闭窗口刷日志。
    func cancelCloudQRLogin(silent: Bool = false) {
        guard isCloudLoginActive || cloudLoginTask != nil || activeCloudClient != nil else { return }
        cloudLogger.info("🚫 [CloudImportStore] 取消米家二维码登录 (silent=\(silent))")
        cloudLoginGeneration += 1
        cloudLoginTask?.cancel()
        cloudLoginTask = nil
        if let existingClient = activeCloudClient {
            activeCloudClient = nil
            Task { await existingClient.invalidate() }
        }
        qrImageData = nil
        qrLoginURL = nil
        cloudDevices = []
        scannedCloudThermometers = []
        cloudLoginStatus = silent ? "" : String(localized: "扫码登录已取消")
        isCloudLoginActive = false
        isWaitingExternalBrowserLogin = false
    }

    /// 清除登录状态提示，保留已发现的候选设备。
    func clearStatus() {
        cloudLoginStatus = ""
    }

    /// 完成二维码展示、授权轮询与挂灯及温湿度计设备筛选。
    private func performCloudQRLogin(generation: Int) async {
        let cloudClient = XiaomiCloudClient()
        activeCloudClient = cloudClient
        defer {
            Task { await cloudClient.invalidate() }
            if generation == cloudLoginGeneration {
                activeCloudClient = nil
                isCloudLoginActive = false
                isWaitingExternalBrowserLogin = false
                cloudLoginTask = nil
            }
        }
        do {
            let challenge = try await cloudClient.requestChallenge()
            guard generation == cloudLoginGeneration else { return }
            qrImageData = challenge.imageData
            qrLoginURL = challenge.loginURL
            cloudLoginStatus = String(localized: "等待扫码确认…")

            let cloudSession = try await cloudClient.waitForAuthorization(challenge)
            guard generation == cloudLoginGeneration else { return }
            qrImageData = nil
            cloudLoginStatus = String(localized: "授权成功，正在读取设备…")

            let devices = try await cloudClient.fetchDevices(using: cloudSession)
            guard generation == cloudLoginGeneration else { return }

            let lightBars = devices.filter {
                $0.isLight && Data(hexString: $0.token)?.count == 16
            }
            let reachableLights = lightBars.filter { !$0.localIP.isEmpty }
            let discoveredLights = reachableLights.isEmpty ? lightBars : reachableLights

            let thermometers = devices.filter { $0.isThermometer }
            var records: [CloudThermometerRecord] = []
            if !thermometers.isEmpty {
                cloudLogger.info("☁️ 云端共发现 \(thermometers.count) 个温湿度计相关设备，开始逐一查询 BeaconKey...")
                for thermometer in thermometers {
                    try Task.checkCancellation()
                    cloudLogger.info("  -> 扫描到温湿度计: [\(thermometer.name, privacy: .public)] (did: \(thermometer.did), model: \(thermometer.model, privacy: .public), MAC: \(thermometer.mac ?? "未提供", privacy: .public))")
                    do {
                        if let beaconKey = try await cloudClient.fetchBeaconKey(did: thermometer.did, using: cloudSession),
                           !beaconKey.isEmpty {
                            cloudLogger.info("  ✅ 成功获取 [\(thermometer.name, privacy: .public)] 的 BeaconKey")
                            records.append(CloudThermometerRecord(
                                did: thermometer.did,
                                name: thermometer.name,
                                model: thermometer.model,
                                mac: thermometer.mac,
                                bindKey: beaconKey
                            ))
                        }
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        cloudLogger.warning("  ⚠️ 获取温湿度计 [\(thermometer.name, privacy: .public)] BeaconKey 失败：\(error.localizedDescription, privacy: .public)")
                    }
                }
            }

            guard generation == cloudLoginGeneration else { return }
            guard !discoveredLights.isEmpty || !records.isEmpty else {
                throw XiaomiCloudError.deviceNotFound
            }

            qrImageData = nil
            qrLoginURL = nil
            cloudDevices = discoveredLights
            if !records.isEmpty {
                scannedCloudThermometers = records
                LocalConfigStore.saveCachedCloudThermometers(records)
                onCloudThermometersDiscovered?(records)
            }
            cloudLoginStatus = String(localized: "已获取到设备列表，请选择要添加的设备")
        } catch {
            guard generation == cloudLoginGeneration else { return }
            qrImageData = nil
            qrLoginURL = nil
            cloudLoginStatus = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}
