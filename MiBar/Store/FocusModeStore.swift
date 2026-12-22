import Foundation
import Observation
import os.log

private nonisolated let focusLogger = Logger(subsystem: "com.lujinping.MiBar", category: "FocusModeStore")

/// 本地专注模式（专注 → 休息）：计时在 MiBar 运行期间有效，所有台灯通用。
/// 专注开始时切到专注灯光，结束时切到休息柔光并提醒；休息结束后恢复开始前的灯光状态。
@MainActor
@Observable
final class FocusModeStore {
    enum Phase: Equatable, Sendable {
        case focus
        case rest
    }

    private struct PreviousLighting {
        let isOn: Bool
        let brightness: Int
        let colorTemperature: Int
    }

    private(set) var phase: Phase = .focus
    private(set) var isActive = false
    private(set) var isPaused = false
    private(set) var remainingSeconds = 0
    private(set) var phaseTotalSeconds = 0
    private(set) var selectedPlanID = FocusModePolicy.defaultPlanID
    private(set) var targetLampID: UUID?
    private(set) var targetLampName = ""

    private weak var manager: LampManager?
    private var tickTask: Task<Void, Never>?
    private var phaseEndDate: Date?
    private var lightingTask: Task<Void, Never>?
    private var previousLighting: PreviousLighting?
    private var lastAppliedLighting: FocusModeLighting?

    func attach(manager: LampManager) {
        self.manager = manager
    }

    var selectedPlan: FocusModePlan {
        FocusModePolicy.plan(id: selectedPlanID)
    }

    var targetLamp: LightStore? {
        guard let targetLampID else { return nil }
        return manager?.lamps.first(where: { $0.lampID == targetLampID })
    }

    var displayTargetName: String {
        targetLamp?.displayName ?? targetLampName
    }

    var remainingMinutes: Int {
        FocusModePolicy.remainingMinutes(seconds: remainingSeconds)
    }

    var formattedRemaining: String {
        FocusModePolicy.formattedRemaining(seconds: remainingSeconds)
    }

    var progress: Double {
        guard phaseTotalSeconds > 0 else { return 0 }
        return min(max(1 - Double(remainingSeconds) / Double(phaseTotalSeconds), 0), 1)
    }

    /// 选择专注时长方案（仅在未开始时生效）。
    func selectPlan(_ plan: FocusModePlan) {
        guard !isActive else { return }
        selectedPlanID = plan.id
    }

    /// 对指定台灯开始专注模式。
    func start(lamp: LightStore, plan: FocusModePlan? = nil) {
        guard !isActive, lamp.isConfigured else { return }
        if let plan { selectPlan(plan) }
        let plan = selectedPlan
        targetLampID = lamp.lampID
        targetLampName = lamp.displayName
        previousLighting = PreviousLighting(
            isOn: lamp.state.isOn,
            brightness: lamp.state.brightness,
            colorTemperature: lamp.state.colorTemperature
        )
        isActive = true
        isPaused = false
        focusLogger.info("🎯 [FocusMode] 开始专注: 台灯=\(lamp.displayName, privacy: .public), 专注=\(plan.focusMinutes)分, 休息=\(plan.restMinutes)分")
        beginPhase(.focus)
    }

    /// 暂停或继续倒计时。
    func togglePause() {
        guard isActive else { return }
        if isPaused {
            isPaused = false
            phaseEndDate = Date().addingTimeInterval(TimeInterval(max(remainingSeconds, 1)))
            startTicking()
        } else {
            if let endDate = phaseEndDate {
                remainingSeconds = max(0, Int(ceil(endDate.timeIntervalSinceNow)))
            }
            isPaused = true
            phaseEndDate = nil
            tickTask?.cancel()
            tickTask = nil
        }
    }

    /// 手动停止专注模式，并在用户未手动改灯时恢复开始前的灯光。
    func stop() {
        guard isActive else { return }
        focusLogger.info("⏹️ [FocusMode] 手动停止专注模式")
        finishSession(restoreLighting: true)
    }

    /// 推进倒计时；由内部定时器与系统唤醒时调用。
    func tick(now: Date = Date()) {
        guard isActive, !isPaused, let endDate = phaseEndDate else { return }
        let remaining = max(0, Int(ceil(endDate.timeIntervalSince(now))))
        if remaining != remainingSeconds {
            remainingSeconds = remaining
        }
        guard remaining <= 0 else { return }
        completePhase()
    }

    /// 目标台灯被移除时静默结束会话。
    func handleLampRemoved(_ id: UUID) {
        guard targetLampID == id else { return }
        cancelTasks()
        isActive = false
        isPaused = false
        remainingSeconds = 0
        phaseTotalSeconds = 0
        targetLampID = nil
        targetLampName = ""
        previousLighting = nil
        lastAppliedLighting = nil
        focusLogger.info("ℹ️ [FocusMode] 目标台灯已移除，专注模式自动结束")
    }

    // MARK: - 阶段流转

    private func beginPhase(_ phase: Phase) {
        self.phase = phase
        let plan = selectedPlan
        let minutes = phase == .focus ? plan.focusMinutes : plan.restMinutes
        let seconds = max(1, minutes * 60)
        phaseTotalSeconds = seconds
        remainingSeconds = seconds
        isPaused = false
        phaseEndDate = Date().addingTimeInterval(TimeInterval(seconds))
        startTicking()
        applyLighting(for: phase)
    }

    private func completePhase() {
        switch phase {
        case .focus:
            LightNotificationCenter.shared.sendFocusNotification(
                title: String(localized: "专注结束"),
                body: String(localized: "休息一下，灯光已切换到柔光")
            )
            beginPhase(.rest)
        case .rest:
            LightNotificationCenter.shared.sendFocusNotification(
                title: String(localized: "休息结束"),
                body: String(localized: "专注模式已完成，灯光已恢复")
            )
            finishSession(restoreLighting: true)
        }
    }

    private func finishSession(restoreLighting: Bool) {
        cancelTasks()
        isActive = false
        isPaused = false
        remainingSeconds = 0
        phaseTotalSeconds = 0
        let lamp = targetLamp
        let previous = previousLighting
        let applied = lastAppliedLighting
        targetLampID = nil
        targetLampName = ""
        previousLighting = nil
        lastAppliedLighting = nil
        guard restoreLighting, let lamp, let previous else { return }
        restoreLightingIfUnchanged(lamp: lamp, previous: previous, applied: applied)
    }

    private func cancelTasks() {
        tickTask?.cancel()
        tickTask = nil
        phaseEndDate = nil
        lightingTask?.cancel()
        lightingTask = nil
    }

    private func startTicking() {
        tickTask?.cancel()
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled, let self else { return }
                self.tick()
            }
        }
    }

    // MARK: - 灯光联动

    private func applyLighting(for phase: Phase) {
        guard let lamp = targetLamp else { return }
        let requested = phase == .focus ? FocusModePolicy.focusLighting : FocusModePolicy.restLighting
        let target = requested.clamped(colorTemperatureRange: lamp.colorTemperatureRange)
        lastAppliedLighting = target
        lightingTask?.cancel()
        lightingTask = Task { @MainActor in
            guard !Task.isCancelled else { return }
            let success = await lamp.applyLighting(
                brightness: target.brightness,
                colorTemperature: target.colorTemperature
            )
            if !success {
                focusLogger.warning("⚠️ [FocusMode] 联动灯光失败，倒计时继续")
            }
        }
    }

    private func restoreLightingIfUnchanged(
        lamp: LightStore,
        previous: PreviousLighting,
        applied: FocusModeLighting?
    ) {
        if let applied {
            let stillSessionLighting = lamp.state.isOn
                && lamp.state.brightness == applied.brightness
                && lamp.state.colorTemperature == applied.colorTemperature
            guard stillSessionLighting else {
                focusLogger.info("ℹ️ [FocusMode] 用户已手动调整灯光，跳过恢复")
                return
            }
        }
        Task { @MainActor in
            if previous.isOn {
                await lamp.applyLighting(
                    brightness: previous.brightness,
                    colorTemperature: previous.colorTemperature
                )
            } else {
                await lamp.setPower(false)
            }
        }
    }
}
