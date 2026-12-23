import AppKit
import SwiftUI

/// 捕获 macOS 鼠标滚轮和触控板滑动手势的 NSViewRepresentable
struct ScrollWheelListener: NSViewRepresentable {
    var isEnabled: Bool = true
    var onScroll: (CGFloat) -> Void

    func makeNSView(context: Context) -> ScrollWheelCatcherView {
        let view = ScrollWheelCatcherView()
        view.isEnabled = isEnabled
        view.onScroll = onScroll
        return view
    }

    func updateNSView(_ nsView: ScrollWheelCatcherView, context: Context) {
        nsView.isEnabled = isEnabled
        nsView.onScroll = onScroll
    }
}

final class ScrollWheelCatcherView: NSView {
    var isEnabled: Bool = true
    var onScroll: ((CGFloat) -> Void)?
    private var trackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let options: NSTrackingArea.Options = [
            .mouseEnteredAndExited,
            .mouseMoved,
            .activeInActiveApp,
            .inVisibleRect
        ]
        let newArea = NSTrackingArea(rect: bounds, options: options, owner: self, userInfo: nil)
        addTrackingArea(newArea)
        self.trackingArea = newArea
    }

    override func scrollWheel(with event: NSEvent) {
        guard isEnabled else {
            super.scrollWheel(with: event)
            return
        }

        let deltaY = event.scrollingDeltaY
        let deltaX = event.scrollingDeltaX
        let isPrecise = event.hasPreciseScrollingDeltas

        let delta: CGFloat
        if abs(deltaX) > abs(deltaY) {
            delta = isPrecise ? deltaX : (event.deltaX * 3.0)
        } else {
            delta = isPrecise ? deltaY : (event.deltaY * 3.0)
        }

        if abs(delta) > 0.001 {
            onScroll?(delta)
        } else {
            super.scrollWheel(with: event)
        }
    }
}

/// 记录当前聚焦的面板滑块，供全局方向键监听礼让，让滑块自身处理键盘微调。
@MainActor
final class LightSliderKeyboardFocus {
    static let shared = LightSliderKeyboardFocus()

    private var focusedSliderIDs: Set<UUID> = []

    var hasFocusedSlider: Bool { !focusedSliderIDs.isEmpty }

    func update(id: UUID, focused: Bool) {
        if focused {
            focusedSliderIDs.insert(id)
        } else {
            focusedSliderIDs.remove(id)
        }
    }
}

/// macOS 27 Control Center 风格的高对比度流体交互滑块，支持拖拽、点击、滚轮/触控板、键盘与 VoiceOver 调节。
struct LightControlCapsuleSlider: View {
    let title: String
    let systemImage: String
    let valueText: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let accessibilityStep: Double
    let trackBackground: AnyShapeStyle
    let fillGradient: LinearGradient
    var isEnabled: Bool = true
    let onChanged: (Double) -> Void

    @State private var isDragging: Bool = false
    @State private var isHovered: Bool = false
    @State private var dragOffsetRatio: Double? = nil
    @State private var scrollAccumulator: Double = 0
    @State private var sliderID = UUID()
    @FocusState private var isFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var normalizedRatio: Double {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return 0 }
        let currentVal = dragOffsetRatio ?? ((value - range.lowerBound) / span)
        return min(max(currentVal, 0.0), 1.0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            // 头部标题与数值
            HStack(alignment: .firstTextBaseline) {
                Label {
                    Text(title)
                        .font(.system(size: 12, weight: .medium))
                } icon: {
                    Image(systemName: systemImage)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(isHovered ? .primary : .secondary)
                }
                .foregroundStyle(.primary)

                Spacer()

                Text(valueText)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
            }

            // 胶囊滑块主体
            GeometryReader { geometry in
                let width = max(geometry.size.width, 1)
                let height: CGFloat = 28
                let ratio = normalizedRatio
                let fillWidth = max(0, width * ratio)

                ZStack(alignment: .leading) {
                    // 底层轨道背景
                    RoundedRectangle(cornerRadius: height / 2, style: .continuous)
                        .fill(trackBackground)
                        .overlay {
                            RoundedRectangle(cornerRadius: height / 2, style: .continuous)
                                .strokeBorder(
                                    isHovered ? Color.primary.opacity(0.18) : Color.primary.opacity(0.08),
                                    lineWidth: 0.8
                                )
                        }

                    // 进度填充层（由外层胶囊统一裁剪，确保 1%~100% 边缘平滑）
                    Rectangle()
                        .fill(fillGradient)
                        .frame(width: fillWidth)

                    // 游标 Thumb 与发光指示
                    Capsule(style: .continuous)
                        .fill(.white)
                        .shadow(color: .black.opacity(0.28), radius: 2, x: 0, y: 1)
                        .frame(width: isDragging ? 5 : 3.5, height: height - 10)
                        .position(
                            x: min(max(fillWidth, height / 2), width - height / 2),
                            y: height / 2
                        )
                        .animation(reduceMotion ? nil : .spring(response: 0.18, dampingFraction: 0.8), value: isDragging)
                }
                .clipShape(Capsule(style: .continuous))
                .frame(height: height)
                .contentShape(Rectangle())
                .onHover { hovering in
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.14)) {
                        isHovered = hovering
                    }
                }
                .background {
                    ScrollWheelListener(isEnabled: isEnabled) { delta in
                        handleScroll(delta: delta)
                    }
                }
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { gesture in
                            guard isEnabled else { return }
                            isDragging = true
                            let progress = min(max(gesture.location.x / width, 0.0), 1.0)
                            dragOffsetRatio = progress
                            let span = range.upperBound - range.lowerBound
                            var rawValue = range.lowerBound + progress * span
                            if step > 0 {
                                rawValue = (rawValue / step).rounded() * step
                            }
                            let clampedValue = min(max(rawValue, range.lowerBound), range.upperBound)
                            if value != clampedValue {
                                value = clampedValue
                                onChanged(clampedValue)
                            }
                        }
                        .onEnded { _ in
                            isDragging = false
                            dragOffsetRatio = nil
                        }
                )
            }
            .frame(height: 28)
            .opacity(isEnabled ? 1.0 : 0.38)
            .saturation(isEnabled ? 1.0 : 0.2)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: isEnabled)
        }
        .focusable(isEnabled)
        .focused($isFocused)
        // 关闭系统默认的蓝色聚焦描边：滑块用于方向键微调时不再出现与面板风格冲突的蓝色外框。
        .focusEffectDisabled()
        .onChange(of: isFocused) { _, focused in
            LightSliderKeyboardFocus.shared.update(id: sliderID, focused: focused && isEnabled)
        }
        .onChange(of: isEnabled) { _, enabled in
            if !enabled && isFocused {
                isFocused = false
            }
            LightSliderKeyboardFocus.shared.update(id: sliderID, focused: isFocused && enabled)
        }
        .onDisappear {
            LightSliderKeyboardFocus.shared.update(id: sliderID, focused: false)
        }
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { keyPress in
            guard isEnabled else { return .ignored }
            switch keyPress.key {
            case .upArrow, .rightArrow:
                adjust(by: accessibilityStep)
                return .handled
            case .downArrow, .leftArrow:
                adjust(by: -accessibilityStep)
                return .handled
            default:
                return .ignored
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(valueText)
        .accessibilityAdjustableAction { direction in
            adjust(by: direction == .increment ? accessibilityStep : -accessibilityStep)
        }
    }

    /// 处理鼠标滚轮与触控板双指滚动手势
    private func handleScroll(delta: CGFloat) {
        guard isEnabled else { return }
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return }

        // 依据范围跨度自适应滚轮灵敏度（例如亮度跨度 99，色温跨度 3800）
        let sensitivity = max(span / 120.0, step)
        let rawChange = Double(delta) * sensitivity
        scrollAccumulator += rawChange

        let effectiveStep = max(step, 1.0)
        if abs(scrollAccumulator) >= effectiveStep {
            let stepsToTake = (scrollAccumulator / effectiveStep).rounded(.towardZero)
            let actualDelta = stepsToTake * effectiveStep
            scrollAccumulator -= actualDelta

            var targetValue = value + actualDelta
            if step > 0 {
                targetValue = (targetValue / step).rounded() * step
            }
            let clamped = min(max(targetValue, range.lowerBound), range.upperBound)
            if clamped != value {
                value = clamped
                onChanged(clamped)
            }
        }
    }

    /// 按显式步进调整滑块（用于键盘方向键与 VoiceOver）。
    private func adjust(by delta: Double) {
        guard isEnabled else { return }
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return }
        var targetValue = value + delta
        if step > 0 {
            targetValue = (targetValue / step).rounded() * step
        }
        let clamped = min(max(targetValue, range.lowerBound), range.upperBound)
        guard clamped != value else { return }
        value = clamped
        onChanged(clamped)
    }
}

extension LightControlCapsuleSlider {
    /// 亮度滑块样式
    static func brightness(
        value: Binding<Double>,
        systemImage: String = "sun.max.fill",
        isEnabled: Bool,
        onChanged: @escaping (Double) -> Void
    ) -> LightControlCapsuleSlider {
        LightControlCapsuleSlider(
            title: String(localized: "亮度"),
            systemImage: systemImage,
            valueText: "\(Int(value.wrappedValue.rounded()))%",
            value: value,
            range: 1...100,
            step: 1,
            accessibilityStep: 5,
            trackBackground: AnyShapeStyle(Color.primary.opacity(0.08)),
            fillGradient: LinearGradient(
                colors: [
                    Color(red: 1.0, green: 0.82, blue: 0.28),
                    Color(red: 1.0, green: 0.58, blue: 0.0)
                ],
                startPoint: .leading,
                endPoint: .trailing
            ),
            isEnabled: isEnabled,
            onChanged: onChanged
        )
    }

    /// 色温滑块样式（范围随型号色温区间变化）
    static func colorTemperature(
        value: Binding<Double>,
        range: ClosedRange<Double>,
        isEnabled: Bool,
        onChanged: @escaping (Double) -> Void
    ) -> LightControlCapsuleSlider {
        LightControlCapsuleSlider(
            title: String(localized: "色温"),
            systemImage: "thermometer.sun.fill",
            valueText: "\(Int(value.wrappedValue.rounded())) K",
            value: value,
            range: range,
            step: 50,
            accessibilityStep: 250,
            trackBackground: AnyShapeStyle(
                LinearGradient(
                    colors: [
                        Color(red: 1.0, green: 0.58, blue: 0.20),
                        Color(red: 1.0, green: 0.78, blue: 0.45),
                        Color(red: 0.98, green: 0.96, blue: 0.92),
                        Color(red: 0.78, green: 0.88, blue: 1.0),
                        Color(red: 0.55, green: 0.75, blue: 1.0)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            ),
            fillGradient: LinearGradient(
                colors: [
                    Color(red: 1.0, green: 0.58, blue: 0.20),
                    Color(red: 1.0, green: 0.78, blue: 0.45),
                    Color(red: 0.92, green: 0.95, blue: 1.0)
                ],
                startPoint: .leading,
                endPoint: .trailing
            ),
            isEnabled: isEnabled,
            onChanged: onChanged
        )
    }
}
