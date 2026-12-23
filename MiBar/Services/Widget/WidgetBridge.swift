import Foundation
import Observation
import WidgetKit
import os.log

/// 主应用侧的小组件桥接：把台灯与主温湿度计状态写入 App Group 快照，
/// 并轮询消费小组件写入的开关命令。
@MainActor
final class WidgetBridge {
    static let shared = WidgetBridge()

    private static let logger = Logger(subsystem: "com.lujinping.MiBar", category: "WidgetBridge")

    private let sharedStore = WidgetSharedStore.shared
    private weak var lampManager: LampManager?
    private weak var thermometerStore: ThermometerStore?
    private var lastSnapshot: WidgetSnapshot?
    private var commandTimer: Timer?
    private var reloadTask: Task<Void, Never>?
    private var snapshotSaveTask: Task<Void, Never>?
    private var pendingSnapshot: WidgetSnapshot?
    private var isProcessingCommand = false

    private init() {}

    /// 启动桥接：写入首份快照并开始轮询小组件命令。
    func start(lampManager: LampManager, thermometerStore: ThermometerStore) {
        self.lampManager = lampManager
        self.thermometerStore = thermometerStore
        updateSnapshot()
        startCommandPolling()
    }

    /// 停止轮询（应用退出时调用）。
    func stop() {
        commandTimer?.invalidate()
        commandTimer = nil
        snapshotSaveTask?.cancel()
        snapshotSaveTask = nil
        if let pendingSnapshot {
            sharedStore.saveSnapshot(pendingSnapshot)
            self.pendingSnapshot = nil
        }
        reloadTask?.cancel()
        reloadTask = nil
    }

    /// 将当前台灯与主温湿度计状态写入 App Group；内容变化时刷新小组件时间线。
    func updateSnapshot() {
        guard let lampManager, let thermometerStore else { return }
        let lightStore = lampManager.selectedLamp
        let primary = thermometerStore.primaryDevice
        let reading = primary.flatMap { thermometerStore.readings[$0.normalizedMAC] }
        let otherOn = lampManager.lamps.filter { lamp in
            lamp.lampID != lightStore?.lampID && lamp.isConfigured && lamp.state.isOn
        }.count
        let snapshot = WidgetSnapshot(
            lampConfigured: lightStore?.isConfigured ?? false,
            lampName: lightStore?.displayName ?? "",
            lampIsOn: lightStore?.state.isOn ?? false,
            brightness: lightStore?.state.brightness ?? 50,
            colorTemperature: lightStore?.state.colorTemperature ?? 4_000,
            thermometerConfigured: primary != nil,
            thermometerName: primary?.name,
            temperature: reading?.temperature,
            humidity: reading?.humidity,
            battery: reading?.battery,
            otherOnCount: otherOn > 0 ? otherOn : nil,
            updatedAt: Date()
        )
        if let lastSnapshot, lastSnapshot.hasSameContent(as: snapshot) {
            return
        }
        lastSnapshot = snapshot
        pendingSnapshot = snapshot
        // 合并高频状态变化（例如拖动亮度滑块），降低主线程写偏好与刷新的次数。
        snapshotSaveTask?.cancel()
        snapshotSaveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled, let self, let pending = self.pendingSnapshot else { return }
            self.pendingSnapshot = nil
            self.snapshotSaveTask = nil
            self.sharedStore.saveSnapshot(pending)
            self.scheduleTimelineReload()
        }
    }

    /// 防抖刷新小组件时间线，避免拖动亮度滑块时高频刷新。
    private func scheduleTimelineReload() {
        reloadTask?.cancel()
        reloadTask = Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    private func startCommandPolling() {
        commandTimer?.invalidate()
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                self.processPendingCommandIfNeeded()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        commandTimer = timer
    }

    /// 读取并执行小组件写入的待办命令；过期或来源不明的命令直接丢弃。
    private func processPendingCommandIfNeeded() {
        guard !isProcessingCommand,
              let command = sharedStore.takePendingCommand() else { return }
        switch WidgetCommandPolicy.decision(for: command) {
        case .execute:
            break
        case .dropExpired:
            Self.logger.info("⌛️ [WidgetBridge] 丢弃过期小组件命令: \(command.action.rawValue, privacy: .public)")
            return
        case .dropUntrustedSource:
            // 校验来源：仅接受小组件自身写入的命令（临时共享域无跨 App 访问控制）。
            Self.logger.info("⛔ [WidgetBridge] 丢弃来源不明的小组件命令: \(command.sourceBundleID, privacy: .public)")
            return
        }
        guard command.action == .togglePower,
              let lightStore = lampManager?.selectedLamp,
              lightStore.isConfigured else { return }
        isProcessingCommand = true
        Task { @MainActor in
            await lightStore.setPower(!lightStore.state.isOn)
            self.isProcessingCommand = false
            self.updateSnapshot()
        }
    }
}
