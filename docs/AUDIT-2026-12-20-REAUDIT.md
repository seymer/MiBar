# MiBar 二次全面审计（2026-12-20，修复后回归审查）

> 背景：用户对上一轮修复「完全不满意，感觉改的更糟了」，要求重新全面审计。
> 结论：**本轮修复确实引入了可见回归；构建/测试通过不等于体验变好。部分改动应回滚，部分应重做。**
> 本次只审计，不实现。

---

## 1. 客观验证结果

| 项目 | 结果 |
|---|---|
| 完整构建 | BUILD SUCCEEDED，0 warning |
| 核心测试 | 314 passed, 0 failed |
| 静态分析 | ANALYZE SUCCEEDED |
| 设计扫描 | 73 files，73 findings（fixed-text-size 55，其余与上次相同） |
| String Catalog | 内容新增 16 键、2 键标记 stale；但构建导致约 11742 行格式 churn |
| 运行截图 / 真机 / Instruments | 未做 |

**判断**：工程健康度没有崩，但设计/交互回归是真实存在的；用户的不满有代码依据。

---

## 2. Dr. Unslopovich 二次诊断

```text
Dr. Unslopovich's diagnosis
Verdict: 编译和测试都绿了，但模式磁贴一行宽一行窄、色温标签把端点当当前值、图表悄悄丢掉峰值，面板还失去了“正在更新”的反馈——这不是修好，是把问题换了位置。
Stack: SwiftUI / AppKit / Swift 5.0 MainActor default isolation / macOS menu bar app + WidgetKit
Reviewed: 修复后的主面板、设置窗口、温湿度图表、延时行、分组控件；code-only，未运行截图，未做真机/Instruments
Score: 14/24 Admitted  Task path 3 · Truth 2 · Native fit ~3 · States ~2 · Access ~2 · Specificity 2
Performance: Not profiled. 静态线索：图表 downsample 仍在 body 中执行；设置页 6 张卡片在 420pt 旧弹窗内需要更多滚动；未测帧率。

Critical
- 无阻断性崩溃/数据损坏。

Noticeable
- MiBar/Views/LightControl/SceneGlassButton.swift:97 + :188-208：SceneGlassButton 内部 `.frame(maxWidth: .infinity)`，新实现用 HStack 分行；4 个一行时每个磁贴较窄，3 个一行时每个磁贴被拉宽，尾行居中不能修复宽度不一致。-> 回滚到 LazyVGrid，或先按容器宽度/4 计算固定磁贴宽度再居中尾行。
- MiBar/Views/LightMenuView.swift:415-464：色温标签仍显示「暖 2700K / 中性 3900K / 冷 5100K」，但高亮逻辑改为相对区间档位；当前 3000K 时会高亮「暖 2700K」，用户会误以为当前就是 2700K。-> 要么恢复 ±100K 预设高亮，要么把标签改成「暖 / 中性 / 冷」并单独显示当前 K，不要把端点数值和当前档混在一起。
- MiBar/Views/Thermometer/ThermometerHistoryChartView.swift:130-141：downsample 只取每 step 个点，可能丢掉峰值/谷值；统计摘要仍用全量数据，图表和摘要可能不一致。-> 改用 min/max 分桶或 LTTB，保留极值；把 downsample 结果也缓存。
- MiBar/Store/LightStore.swift:187-190,299-316 + MiBar/Views/LightMenuView.swift:538-551：打开面板改为完全静默，`isWorking` 不再变化，状态胶囊不再出现；用户失去“正在更新”的反馈，可能以为没刷新。-> 保留静默数据更新，但加 150-250ms 延迟忙碌阈值，或显示轻量「上次更新 xx:xx」。
- MiBar/Views/Thermometer/ThermometerDashboardView.swift:235-245：状态文字改中性色后，开/关胶囊几乎只差 0.08 vs 0.06 透明度，开灯状态的色彩识别被削弱。-> 保留高对比文字，但给开灯胶囊加光色描边/小圆点，或恢复低饱和光色背景 + 深色文字。
- MiBar/Views/Configuration/MenuBarPreferencesView.swift:43-51 + :29-32：该页现在 6 张卡片；旧弹窗模式 maxHeight 420，需要更多滚动，信息密度变差。-> 合并为 3 组：外观 / 菜单栏显示 / 同步与延时，或改成分段控件。
- MiBar/Views/Settings/LampsSettingsView.swift:454-505：GroupMenuButton 仍是 Menu + borderlessButton，只是加了图标底和 hover；指针形态未验证，可能仍不像标准可点按钮。-> 用标准 bordered Button/Menu 样式，或明确 pointer cursor 与按下态。
- MiBar/Views/LightControl/LightDelayOffRow.swift:50-69：自定义态把 TextField + 两个按钮塞进同一行，360pt 主面板可能拥挤/截断。-> 改为 Menu/Popover 输入，或两行布局；需截图验证。

Minor
- MiBar/Localizable.xcstrings：构建产生约 11742 行格式 churn；内容只新增 16 键、2 键 stale。-> 用稳定 JSON 格式写回，避免每次构建大 diff。
- MiBar/Views/Settings/GeneralSettingsView.swift:3 与 MiBar/Views/Configuration/MenuBarPreferencesView.swift:3：文件头注释仍写旧职责（通用含外观 / 菜单栏页不含外观）。-> 更新注释。
- MiBar/Utilities/MiBarDesign.swift:25-38：scaledFont 用 @ScaledMetric，但控件高度仍固定 28pt；大字体下 segmented/Picker 可能裁切。-> 需最大字体验证，必要时让控件高度随字体缩放。

Ask first
- 是否回滚模式磁贴、色温标签、电源卡片这三处视觉改动？它们直接影响主面板识别性。
- 是否把「菜单栏与外观」6 卡合并为 3 组？会改变设置页结构。
- 是否保留完全静默刷新，还是改为延迟忙碌阈值？会改变状态反馈策略。

Waived
- 固定字号剩余 55 处集中在菜单栏/widget/主面板，属紧凑工具定位，暂不判为问题。
- status-dot / glass-everywhere / glow-shadow / gradient-text / emoji-icon / sparkle-icon 与上次分流一致，不重复展开。

Worth keeping
- 延时自定义、同步间隔设置、外观 IA 合并的方向是对的，但实现需要重做布局。
- 设置窗口动态字体方向是对的，但需要大字体回归验证。
- 分组命令规划、后台同步 revision 防竞态、Token 隐私约束仍然健康。

Not checked
- 未启动运行中的 App，未截图浅色/深色/最大字体；Native fit、States、Access 为估算（~）。
- 未做 Instruments；图表切换帧率、downsample 视觉失真、自定义延时行溢出均未实测。
- 未做 VoiceOver、键盘焦点、指针形态验证。
- 未在真灯上验证静默刷新后的状态一致性、分组并发、lamp38/lamp22 专属能力。
```

---

## 3. 回归清单（按严重度）

### R1 — 模式磁贴宽度不一致（应回滚或重做）

**证据**

```swift
// MiBar/Views/LightControl/SceneGlassButton.swift:97
.frame(maxWidth: .infinity)
```

```swift
// MiBar/Views/LightControl/SceneGlassButton.swift:188-208
VStack(spacing: 8) {
    ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, row in
        HStack(spacing: 8) {
            ForEach(row) { mode in
                SceneGlassButton(...)
            }
        }
        .frame(maxWidth: .infinity, alignment: row.count == columnsPerRow ? .leading : .center)
    }
}
```

**为什么更糟**：原 `LazyVGrid` 四列等宽；新 HStack 中每个 `SceneGlassButton` 都是 `maxWidth: .infinity`，3 个磁贴会平分整行宽度，导致第二行磁贴比第一行宽。居中只解决位置，不解决尺寸。

**建议**：回滚到 `LazyVGrid`；若必须尾行居中，先计算固定 tile 宽度 = (容器宽 - 3*spacing)/4，再让尾行按该宽度居中。

---

### R2 — 色温标签语义误导（应回滚或重做）

**证据**

```swift
// MiBar/Views/LightMenuView.swift:415-420
let span = Double(max(range.upperBound - range.lowerBound, 1))
let ratio = Double(store.state.colorTemperature - range.lowerBound) / span
let activePresetIndex: Int? = store.state.isOn
    ? (ratio < 0.35 ? 0 : (ratio < 0.7 ? 1 : 2))
    : nil
```

```swift
// MiBar/Views/LightMenuView.swift:445-463
colorTempPresetLabel(store: store, String(localized: "暖 \(range.lowerBound)K"), kelvin: range.lowerBound, isActive: activePresetIndex == 0)
...
colorTempPresetLabel(store: store, String(localized: "冷 \(range.upperBound)K"), kelvin: range.upperBound, isActive: activePresetIndex == 2)
```

**为什么更糟**：标签文本是端点 K 值，高亮却表示区间档位。当前 3000K 会高亮「暖 2700K」，用户会以为当前色温就是 2700K。原逻辑虽然灰色多，但至少不会把端点误当当前值。

**建议**：二选一：
1. 回滚到 ±100K 预设高亮，并把非当前档从 tertiary 提到 secondary；
2. 标签只写「暖 / 中性 / 冷」，当前 K 单独显示在滑块数值处，高亮表示档位。

---

### R3 — 图表降采样丢失极值（应重做）

**证据**

```swift
// MiBar/Views/Thermometer/ThermometerHistoryChartView.swift:130-141
private func downsampled(_ records: [ThermometerHistoryRecord], limit: Int = 320) -> [ThermometerHistoryRecord] {
    guard records.count > limit, limit > 0 else { return records }
    let step = Int(ceil(Double(records.count) / Double(limit)))
    var result = records.enumerated().compactMap { index, record in
        index % step == 0 ? record : nil
    }
    if let last = records.last, result.last?.id != last.id {
        result.append(last)
    }
    return result
}
```

**为什么更糟**：等间隔抽点可能跳过最高温/最低温；统计摘要仍用全量记录，图表和摘要可能不一致。用户看趋势图是为了看峰值，丢峰值是truthfulness问题。

**建议**：改用 min/max 分桶（每桶保留最小/最大点）或 LTTB；把 downsample 结果纳入 `ChartData` 缓存，避免 body 每次重算。

---

### R4 — 静默刷新移除反馈（策略需调整）

**证据**

```swift
// MiBar/Store/LightStore.swift:187-190
func refreshIfNeeded(minInterval: TimeInterval = 3, silent: Bool = true) async {
    guard isConfigured, client != nil, !isWorking else { return }
    guard Date().timeIntervalSince(lastRefreshAt) >= minInterval else { return }
    await refresh(silent: silent)
}
```

```swift
// MiBar/Store/LightStore.swift:308-316
let showsActivity = !silent
if showsActivity {
    beginOperation(message: String(localized: "正在连接…"))
}
defer {
    if showsActivity {
        endOperation()
    }
}
```

```swift
// MiBar/Views/LightMenuView.swift:545-547
if store.isWorking {
    return .busy(String(localized: "同步中"))
}
```

**为什么可能更糟**：一闪确实没了，但用户也看不到任何刷新反馈；如果设备状态变化慢，会以为面板没更新。完全静默不是唯一解。

**建议**：保留静默数据更新，但加 150–250ms 延迟忙碌阈值：只有刷新超过阈值才显示 spinner；或显示轻量「上次更新 xx:xx」。

**次要风险**：silent refresh 不更新 `lastLocalControlAt`，后台同步可能与其重叠；`MiIOClient.getState` 有单飞合并，网络请求不会重复，但两处都会写 `state` / `recordUsageSample()`，需确认统计不会重复计数。

---

### R5 — 电源卡片状态识别变弱（需重做）

**证据**

```swift
// MiBar/Views/Thermometer/ThermometerDashboardView.swift:235-245
Text(isOn ? String(localized: "开") : String(localized: "关"))
    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
    .foregroundStyle(isOn ? Color.primary : .secondary)
    .padding(.horizontal, 6)
    .padding(.vertical, 2)
    .background(
        Capsule().fill(
            isOn ? Color.primary.opacity(0.08) : Color.primary.opacity(0.06)
        )
    )
```

**为什么可能更糟**：同色冲突解决了，但开/关胶囊只差 0.02 透明度，状态色彩识别被削弱；主面板失去一点“灯亮着”的视觉信号。

**建议**：文字保持高对比，但开灯胶囊加光色描边或小圆点；或恢复低饱和光色背景 + 深色文字，而不是完全中性。

---

### R6 — 设置页卡片过多（需重组）

**证据**

```swift
// MiBar/Views/Configuration/MenuBarPreferencesView.swift:43-51
private var sections: some View {
    VStack(alignment: .leading, spacing: 12) {
        appearanceSection
        thermometerSection
        iconSection
        delaySection
        syncIntervalSection
        syncSection
    }
}
```

```swift
// MiBar/Views/Configuration/MenuBarPreferencesView.swift:29-32
ScrollView(.vertical, showsIndicators: false) {
    sections
}
.frame(maxHeight: 420)
```

**为什么更糟**：外观迁移方向对，但该页从 4 卡变 6 卡；旧弹窗 420pt 高度内滚动更多，设置密度变差。

**建议**：合并为 3 组：外观 / 菜单栏显示 / 同步与延时；或把同步间隔并入 iCloud 同步卡。

---

### R7 — 分组控件仍可能不像可点（需验证/重做）

**证据**

```swift
// MiBar/Views/Settings/LampsSettingsView.swift:468-505（节选）
Menu {
    content()
} label: {
    HStack(spacing: 6) { ... }
    .background { RoundedRectangle(...).fill(Color.primary.opacity(isHovered ? 0.075 : 0.045)) }
    .overlay { RoundedRectangle(...).strokeBorder(...) }
}
.menuStyle(.borderlessButton)
.menuIndicator(.hidden)
```

**为什么可能没解决**：加了图标底和 hover，但仍是 borderless Menu；指针形态未验证，用户可能仍觉得不像标准按钮。

**建议**：改用标准 bordered Button/Menu 样式，或明确 pointer cursor 与按下态；需要运行截图确认。

---

### R8 — 自定义延时行可能溢出（需验证）

**证据**

```swift
// MiBar/Views/LightControl/LightDelayOffRow.swift:50-69
TextField(String(localized: "分钟"), value: $customMinutes, format: .number)
    .textFieldStyle(.roundedBorder)
    .frame(width: 44)
...
Button(String(localized: "设定")) { ... }
Button(String(localized: "取消")) { ... }
```

**为什么可能更糟**：主面板 360pt，延时行还要放图标和「延时关灯」标签；自定义态塞入 TextField + 两个按钮，可能拥挤或截断。

**建议**：改为 Menu/Popover 输入，或两行布局；需截图验证。

---

## 4. 逻辑与代码审查

### 已验证不是问题

- `BackgroundSyncInterval` 持久化：`UserDefaults.set(Int)` 后 `string(forKey:)` 实测返回 `"5"`，读取不会丢失；不是 bug。
- 分组命令规划/执行：`plans` 与 `skippedIDs` 互斥，`total` 不重复计数；activity 只在 MainActor 更新。
- 后台同步 revision 防竞态仍在。
- Token 隐私约束与测试仍在。

### 需要关注

- silent refresh 与 background sync 可能重叠写 state / usage sample；单飞合并网络请求，但统计重复计数需确认。
- 图表 downsample 在 body 中每次执行，缓存只覆盖 records/stats，未覆盖 downsample 结果。
- `scaledFont` 控件高度固定 28pt，大字体下可能裁切；未验证。
- String Catalog 格式 churn 是工程卫生问题，不是功能 bug。

---

## 5. 建议处理顺序

### 立即回滚 / 重做（高优先）

1. **模式磁贴**：回滚 LazyVGrid 或固定 tile 宽度。
2. **色温标签**：回滚 ±100K 高亮，或改成纯档位标签 + 当前 K。
3. **图表降采样**：改 min/max 分桶或 LTTB，保留极值。

### 策略调整

4. **静默刷新**：加延迟忙碌阈值或上次更新时间，不要完全无反馈。
5. **电源卡片**：保留高对比文字，但恢复开灯状态的光色信号。

### 结构重组

6. **菜单栏与外观**：6 卡合并为 3 组。
7. **分组控件**：改标准按钮样式并验证指针。
8. **自定义延时**：改 Menu/Popover 或两行。

### 工程卫生

9. **String Catalog**：稳定 JSON 格式，消除构建 churn。
10. **注释/文档**：更新 General / MenuBarPreferences 文件头职责。

---

## 6. 未检查 / 真机待验证

- 未捕获运行截图；未验证浅色、深色、最大字体、200% 缩放。
- 未做 VoiceOver、键盘焦点、指针形态验证。
- 未用 Instruments 测性能；图表切换帧率、downsample 视觉失真、自定义延时行溢出均未实测。
- 未在真灯上验证静默刷新后的状态一致性、分组并发、lamp38/lamp22 专属能力、延时关灯、背景同步。
- 未验证语言切换重启、英文文案走查、widget 多灯提示、iCloud 偏好跨设备同步。

---

## 7. P0 回滚状态（同日更新）

- ✅ 模式磁贴使用 `CenteredLastRowLayout`：全部等宽，末行不足 4 个时整体居中，不新增第 8 个模式。
- ✅ 色温标签始终高亮最近档并加淡底色，不再全灰；预设 K 值语义保留。
- ✅ 图表按 revision 预缓存全部 range × metric，切换只查字典；保留全量采样点，不降采样。range/metric 按钮加 `contentShape`，整个按钮区域均可点击。
- ⏪ 静默刷新曾加 220ms 延迟忙碌阈值；实测仍闪，已改为完全不进入 `isWorking`，并加内部去重。
- ✅ 电源状态改为中性高对比文字 + 独立光色色点，去掉容易与背景同色抵消的描边。
- ✅ 分组控件已改用系统标准 `button` menu style，保留图标与文字。
- ⏪ 自定义延时输入曾改为第二行布局；实际使用仍挤压主面板，已完全移除，只保留 15/30/60 快捷预设。
- 构建 0 警告，核心测试 314 项通过。
- ✅ 菜单栏与外观 6 卡已合并为 3 卡（应用外观 / 菜单栏显示 / 同步与偏好），统一两栏布局；已复核截图后实施。未提交、未推送。

## 8. 变更记录

- 新增 `docs/AUDIT-2026-12-20-REAUDIT.md`。
- 新增 `.unslop-anything/visits/2026-12-20-0840-mibar-reaudit.md`。
- 已回滚 P0 三处视觉回归；未提交；未推送。
