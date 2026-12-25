# MiBar 需求文档与开发路线图

> 文档版本：v1.34（2026-12-25，文档修订版本；产品版本 2.3.1）
> 适用范围：MiBar macOS 菜单栏应用（桌面照明单灯主线；多灯/分组为兼容能力；温湿度计模块维护模式，功能保留但默认关闭）
> 文档目的：盘点已实现与未实现需求，明确后续开发优先级、技术方案、风险与验收标准。
> 设计约束：所有 UI 改动须遵守 [docs/DESIGN.md](DESIGN.md) 中的设计护栏。
> 审计基线：[docs/AUDIT-2026-12-20.md](AUDIT-2026-12-20.md) 记录设计 / 交互 / 逻辑 / 性能静态线索及本轮修复。

---

## 1. 产品定位与约束

- **定位**：轻量、常驻 macOS 菜单栏的桌面照明控制工具（米家台灯 / 显示器挂灯）。当前产品主线（2026-12-23）：**灯具 App 收敛为单灯主线**——多灯与分组保留为兼容能力，保存多盏台灯（含未配置）时提供切换入口、多于 1 盏已配置台灯时显示分组入口，不再新增多灯功能；**温湿度计模块进入维护模式**——现有面板卡片、菜单栏摘要、历史与设置保持可用，菜单栏显示默认关闭（可在「菜单栏与外观」开启后正常显示），暂不新增功能，后续评估拆分为独立产品（监测 + 阈值联动等）。其他 Wi‑Fi MIoT 灯具仅提供通用适配（按公开规格尝试开关/亮度/色温，不保证全部功能），不作为核心支持范围；BLE Mesh / 需要网关的灯具与非照明设备不做。
- **核心约束（长期遵守）**：
  1. **本地优先**：台灯控制只走局域网 miIO（UDP 54321），不提供云端控制回退，避免账号风控与隐私暴露；云端仅用于扫码登录阶段获取设备列表与温湿度计 BeaconKey。
  2. **多台灯与分组（M6 起支持，2026-12-23 起降为兼容能力）**：保留多台台灯与分组的数据兼容与控制能力，但产品主线和主面板按单灯体验优先；保存多于 1 盏台灯时呈现切换条，多于 1 盏已配置台灯时呈现分组入口，不再新增多灯功能。
  3. **Token 安全**：设备 Token / BindKey 只存应用沙盒本地 UserDefaults（不参与偏好同步、不写日志）；不访问系统钥匙串，避免无公证 ad-hoc 签名反复弹密码。
  4. **UI 信息架构（2026-12-20 调整）**：主面板保持轻量、聚焦高频快捷控制，不再锁死 360pt；复杂设置、多灯/分组管理、诊断与统计等迁移到独立设置窗口；允许自适应弹窗定位与必要的结构重构，不再为了「克制」把所有功能塞进同一个弹窗。
  5. **型号能力数据化**：新型号/新属性通过 `LightProfile` 能力描述扩展，可选属性读取失败不能影响基础控制。

---

## 2. 已实现功能清单（截至 M6）

### 2.1 设备接入与配置

| 功能 | 状态 | 说明 / 代码位置 |
| :-- | :--: | :-- |
| 局域网 miIO 通信（UDP 54321，AES-128-CBC） | ✅ | `Services/MiIO/*`，握手、超时、失败重连重试一次 |
| 米家扫码登录获取设备 IP/Token | ✅ | `Services/Cloud/*`、`CloudImportStore`、`LampsSettingsView`/`CloudImportView` |
| 扫码同时获取温湿度计 BeaconKey | ✅ | `CloudImportStore`（回调写入 `ThermometerStore`） |
| 先选择「扫码登录 / 手动 IP+Token」再进入对应页面 | ✅ | `LampsSettingsView`、`CloudImportView` |
| 手动添加 IP + Token | ✅ | `LampsSettingsView`（`LampEditorView`）、`LampManager.addLamp`、`LightStore.saveConfiguration` |
| 多台灯管理（添加 / 切换当前台灯 / 重命名 / 删除） | ✅ | `LampManager`、`LampCollection`（`LampCollectionModels.swift`）、每灯 Token 独立存应用沙盒（`localSecret.device-token.<uuid>`）；旧版单灯配置首次启动自动迁移为默认台灯并加入「全部台灯」分组 |
| 分组控制（增删改 / 台灯分配 / 按组执行命令） | ✅ | `LampGroup`、`LampGroupCommandPlanner`、`LampGroupExecutionSummary`、`LampManager.applyGroupCommand`：按各灯 `LightProfile` 裁剪色温范围/模式/延时能力，并发下发并汇总成功/失败/跳过；主面板分组快捷条与设置窗口均可触发 |
| 通过 `miIO.info` 自动识别型号 | ✅ | `LightStore.detectModelIfNeeded` |
| 内置完整能力：`xiaomi.light.lamp38`、`yeelink.light.lamp22`、`yeelink.light.lamp1` | ✅ | `LightHardwareModel.supportedIdentifiers`；其余灯具走动态规格适配；`lamp1` 走旧版 Yeelight 本地协议 |
| IP 自动发现 / IP 变化自动更新 / 离线引导 | ✅ | `DatagramTransport.broadcast`、`MiIODeviceDiscovery`、`LightStore.discoverAndUpdateHost`；面板离线横幅 + 设置窗口「IP 自动发现」；后台失败 3 次自动限频查找 |
| 其他 Wi‑Fi MIoT 灯具（通用适配，非核心范围） | ✅ | `MiIOSpecService` / `MiIOSpecParser`：在线解析 miot-spec.org 规格生成通用 `LightProfile`（基础属性位置、色温范围、模式、延时、toggle 动作），本地缓存 + 离线回退；失败回退基础 light 服务并提示；扫码候选列表对非内置型号标注「通用适配」 |

### 2.2 台灯控制

| 功能 | 状态 | 说明 / 代码位置 |
| :-- | :--: | :-- |
| 开关灯 | ✅ | `LightStore.setPower`、面板磁贴、空格键、全局快捷键 |
| 亮度调节 1–100%（滑块/滚轮/↑↓） | ✅ | `LightControlCapsuleSlider`、`LightStore.scheduleBrightness`（180ms 防抖） |
| 色温调节（按型号范围） | ✅ | lamp38 2700–5100K，lamp22 2700–6500K，lamp1 2700–6500K；滑块、三档标签、←→ 键 |
| 官方灯光模式切换 | ✅ | lamp38 7 个（自由调节/阅读/电脑/温馨/休闲/办公/娱乐），lamp22 5 个（阅读/办公/休闲/温馨/电脑）；磁贴 + 数字键 1–7；lamp1 官方模式需米家云端，本地不展示模式按钮 |
| 模式切换后回读真实亮度/色温 | ✅ | `LightStore.selectMode`：最多 3 次轮询，失败回滚 |
| 手动调光自动切回自由调节（lamp38） | ✅ | 同一次 `set_properties` 先写 `mode=0` 再写亮度/色温 |
| 延时关灯（15/30/60 分钟、取消、剩余时间） | ✅ | `LightStore.setDelayOff/cancelDelayOff`、`LightDelayOffRow`；主面板保留快捷预设，自定义输入已移除以避免挤压布局；lamp38/lamp1 可读剩余时间，lamp22 仅显示设定分钟；lamp1 使用 Yeelight `cron_add` / `cron_get` / `cron_del` 与 `get_prop ["delayoff"]`；剩余 > 1 分钟时预约本地通知（结束前 1 分钟提醒），取消/提前关灯/配置清除自动撤销（`DelayOffReminderPolicy`、`LightNotificationCenter`） |
| 米家台灯（lamp1）旧版 Yeelight 协议 | ✅ | `LightProfile.legacy` / `usesLegacyProtocol`：`get_prop ["power","bright","ct","delayoff"]` 读取，`set_power` / `set_bright` / `set_ct_abx` 写入并校验 `["ok"]`；不发送本地 MIoT `get_properties`（该固件会超时）；关灯时顺带 `cron_del` 撤销未到期延时 |
| 后台静默同步（外部开关灯自动反映） | ✅ | `LightStore.startBackgroundSync`：默认 5 秒（可选 2/5/15 秒，见 `BackgroundSyncInterval`），连续失败退避 15/30 秒，避让本地操作，版本号校验；只有手动刷新进入 `isWorking` 显示忙碌态，其余自动刷新与设备操作全部静默（内部去重避免重复请求），分组命令保留独立进度胶囊 |
| 设备端动作（toggle / 亮度± / 色温±） | ✅ | 仅开放无参 `toggle`（`LightStore.performDeviceAction`，待真机验证 `action` 报文）；亮度/色温步进动作需实测 `in` 参数后再开放 |
| lamp38 专注模式（siid 5） | ✅ | 开关 + 专注/休息时长 + 循环次数（`LightStore.setFocusMode`、`LightCapabilitiesView`），仅同步配置，不做倒计时；待真机验证语义 |
| lamp38 开关灯渐变时间（siid 2 piid 13/14） | ✅ | 0–5 秒、0.5 秒步进（`LightStore.setGradientTime`） |
| lamp38 默认上电状态（siid 2 piid 12） | ✅ | 分段选择器（断电记忆 / 上电打开 / 上电关闭） |
| lamp22 自定义模式 My Mode 1–4 | ✅ | vendor siid 3 piid 19–26 亮度/色温预设读写；激活方式（`scene-mode` / `apply-scene`）待真机确认，暂未提供激活按钮 |
| lamp22 双击/长按配置 | ✅ | 双击使能 + 模式（番茄钟/延时关灯）已接入；长按语义不明确，暂缓 |
| lamp22 设备端番茄钟 | ✅ | 开关 + 工作/休息时长（`LightStore.setPomodoro`） |
| lamp22 `save-state` | ✅ | 断电记忆开关（`LightStore.setSaveState`） |
| 台灯预设场景 | ✅ | 无官方模式列表的台灯（如 lamp1）提供 6 个内置预设场景（阅读/电脑/温馨/休闲/办公/娱乐），按「开灯 + 亮度 + 色温」下发；手动调光取消高亮，刷新时按当前亮度/色温反查匹配（`LightProfile.presetScenes`、`LightStore.selectMode`） |
| 多灯交互（兼容能力） | ✅ | 保存多于 1 盏台灯时显示主面板顶部横向灯名分段条（状态点 + 选中高亮，含未配置台灯也可切换）；多于 1 盏已配置台灯时显示分组行；整张设备卡可点击切换开关；其他台灯状态由分段条状态点与菜单栏标题「另 N 盏亮」呈现，不再显示独立整行提示（`LightMenuView`、`LampManager`） |
| 本地专注模式 | ✅ | 面板内置 15/25/45/60/90 分钟专注 + 3/5/10/15/20 分钟休息方案；开始时切到专注灯光（90% / 5000K）并倒计时，休息切柔光（35% / 3000K），支持暂停/继续/停止、阶段切换本地通知、菜单栏显示阶段与剩余分钟、结束或手动停止时恢复开始前灯光（`FocusModeModels`、`FocusModeStore`） |
| 菜单栏左键直接开关 | ✅ | 左键单击菜单栏图标直接开关当前选中台灯（未配置/离线/失败时打开面板提示），右键或 ⌥+左键打开主面板（可在面板内调光与切换场景）；「设置 → 菜单栏与外观」可切回旧行为（`AppDelegate.handleStatusItemClick`、`MenuBarPreferences.clickToTogglePower`） |
| 自定义场景（用户自建亮度/色温/延时组合） | ❌ | 原硬编码四预设已删除，暂未提供自建能力 |

### 2.3 温湿度计与菜单栏（维护模式，不新增功能）

| 功能 | 状态 | 说明 / 代码位置 |
| :-- | :--: | :-- |
| BLE 米家广播（0xFE95）读取温湿度计 | ✅ | `Services/Bluetooth/*`，AES-CCM 解密、分包合并 |
| 多温湿度计、主设备选择、历史曲线 | ✅ | `ThermometerStore`、`ThermometerHistoryChartView` |
| 菜单栏显示主温湿度摘要（可开关，默认关闭） | ✅ | `ThermometerStore.configuration.showInMenuBar`（默认 `false`，开启后立即生效并重启 BLE 扫描）、`AppDelegate.updateStatusButton` |
| 菜单栏双色灯泡图标（开灯自适应深浅色） | ✅ | `AppDelegate.activeBulbImage`；关灯为 template 空心灯泡 |
| 菜单栏多灯体验 | ✅ | 右键打开主面板后通过顶部灯名分段条切换当前台灯、通过设备卡与分组快捷条控制；菜单栏图标反映当前台灯；小组件快照含 `otherOnCount`（另有 N 盏台灯开启提示） |
| 菜单栏图标样式/颜色/摘要格式定制 | ✅ | `MenuBarPreferences` / `MenuBarPreferencesStore`：图标样式（灯泡 `lightbulb` / 圆环灯泡 `lightbulb.circle` / LED 灯泡 `lightbulb.led` / 台灯 `lamp.desk` / 圆罩台灯 `lamp.table`，SF Symbols，开灯用 `.fill` 变体；圆环外圈为约 45% 透明度的同色光晕、放大到 19pt；设置页以图形选择器呈现）、开灯配色（暖黄/琥珀/天蓝/薄荷/珊瑚/紫罗兰/樱花）、温湿度摘要格式（温湿度/温度/湿度）、延时倒计时开关；设置窗口「菜单栏与外观」页配置；旧样式 `bar`/`dot` 解码回退为灯泡 |
| 延时结束前通知 / 菜单栏倒计时 | ✅ | `LightNotificationCenter` 预约结束前 1 分钟本地通知（按需请求通知权限，前台也展示横幅）；菜单栏可选显示延时剩余分钟（`showDelayCountdown`） |
| 用灯统计与数据导出 | ✅ | `LightUsageTracker`/`LightUsageStore` 基于约 5 秒后台同步采样估算每日开灯时长与模式时长（保留 90 天，注明近似统计）；`UsageStatisticsView` 展示近 7 天；`ThermometerHistoryExporter` 支持温湿度历史导出 CSV（UTF-8 BOM）/ JSON（系统保存面板，沙盒用户选择文件读写权限） |

### 2.4 快捷键与交互

| 功能 | 状态 | 说明 / 代码位置 |
| :-- | :--: | :-- |
| 自定义全局快捷键（默认 ⌥⌘L） | ✅ | `HotKeyShortcut`、`HotKeyCenter`、`HotKeyRecorderButton`；支持 F1–F20、Esc 取消、恢复默认、冲突回滚 |
| 面板内快捷键（空格/方向键/1–7/⌘,/⌘R/⌘Q） | ✅ | `AppDelegate.handleKeyDown`（⌘, 打开独立设置窗口） |
| 右键直接打开主面板 | ✅ | 右键点击菜单栏图标直接打开 MiBar 主面板，可在面板内调光、切换场景、切换台灯或执行分组操作；左键单击仍直接开关当前台灯，⌥+左键保留打开面板入口（`AppDelegate.handleStatusItemClick`） |
| 主面板统一状态胶囊 | ✅ | `LightMenuView` 聚合分组执行进度、台灯同步/查找状态与延时关灯倒计时；`LampManager.groupCommandActivity` 提供实时进度 |
| 危险操作就地二次确认 | ✅ | 删除台灯/分组改为两步确认，3 秒自动撤销确认态（`LampsSettingsView`） |
| 复制反馈胶囊 | ✅ | `CopyStatusPill`：诊断报告、IP、脱敏 Token 复制后短暂显示「已复制」；Token 仅复制掩码形式 |
| 快捷指令 / App Intents / URL Scheme / CLI | ❌ | 未实现 |
| 定时 / 日落 / 专注模式联动 / 空闲自动调节 | ❌ | 未实现 |

### 2.5 工程与体验

| 功能 | 状态 | 说明 |
| :-- | :--: | :-- |
| 自签名证书 `MiBar Local Dev` 本地签名 | ✅ | 为本地 Debug 构建提供稳定签名身份（与密钥存储解耦）；README 有完整命令；`scripts/setup-dev-signing.sh` 一键初始化 |
| 打包/签名/公证脚本 | ✅ | `scripts/package.sh`（公证需 Developer ID 凭据） |
| 菜单栏面板 Bento 毛玻璃 UI | ✅ | `LightMenuView`（当前台灯控制、台灯切换条、分组快捷条、离线横幅、空状态引导） |
| 独立设置窗口 | ✅ | `SettingsWindowController` + `SettingsRootView`：侧边栏（通用 / 菜单栏与外观 / 台灯与分组 / 温湿度计 / 快捷键 / 诊断与统计 / 关于），`⌘,` 打开，窗口尺寸与位置自动保存；参考 `MiBar 设置 · macOS 原生风格重设计.html`，采用 macOS 系统语义配色（系统窗口底色、半透明侧边栏、中性卡片与行分割线）、210pt 侧边栏、系统 SF Symbol 图标、蓝色圆角方块选中态与分组标题外置的分组列表；标题栏透明，默认 980×720 |
| 登录时自动启动 | ✅ | 设置 → 通用开关；`LaunchAtLoginStore` 使用 `SMAppService.mainApp` 注册/注销系统登录项，进入设置页或应用回到前台时刷新状态，需要系统批准时展示提示并可打开「登录项与扩展」设置；补齐中英文文案 |
| 界面语言与外观设置 | ✅ | `AppPreferencesStore`：「通用」页负责语言（跟随系统 / 简体中文 / English，写入 `AppleLanguages`，手动切换后重启生效并提示「立即重启」）；「菜单栏与外观」页按「应用外观 / 菜单栏显示 / 同步与偏好」三卡组织，应用外观（跟随系统 / 浅色 / 深色，`NSApp.appearance` 立即生效）与自动同步间隔分别归入对应卡片 |
| 设备管理、移除确认与关于 | ✅ | `LampsSettingsView`、`ThermometersSettingsView`、`AboutSettingsView`、`AboutModal` |
| 应用图标复用菜单栏样式与开关灯动画 | ✅ | 不再单独设计 Logo：Dock 图标、关于弹窗与设置页图标直接使用当前菜单栏图标样式（`BrandIconDesign`、`AppIconRenderer`、`BrandAppIconView`、`PoweredBrandAppIconView`），切换样式即时生效；亮灭跟随当前选中台灯开关状态（未配置视为熄灭），开灯橙色亮起、关灯白色熄灭，开关灯时 0.65s 平滑渐亮/渐灭（Dock 逐帧渲染并尊重 Reduce Motion）；Dock 图标固定深色圆角底；静态 `AppIcon.appiconset` 与官网 `website/assets` 重新生成为默认灯泡亮起样式 |
| 扫码登录页误导性转圈修复 | ✅ | commit `5f4e89f` |
| 后台请求单飞/去重 | ✅ | `MiIOClient.getState/getDelayState` 同型号并发读取合并为一次请求 |
| `LightProfile` 能力扩展接口 | ✅ | 已预留 `gradientTime`、`powerOnState`、`focusMode`、`actions`、`vendor`（lamp22）、`legacy`（lamp1 旧版 Yeelight 协议），均已接入读写与 UI |
| 型号专属设置页 | ✅ | `LightCapabilitiesView`：按 profile 动态显示，读取失败单独提示并可重试，写入乐观更新 + 版本号 + 失败回滚；入口在设备列表页「型号专属设置」 |
| MIoT 规格解析与缓存 | ✅ | `MiIOSpecService`（instances 索引 7 天 / 型号 profile 30 天缓存于 Application Support）、`MiIOSpecCache`（线程安全、过期缓存离线回退）、`MiIOSpecParser`（纯逻辑解析，容错跳过坏条目） |
| 审计修复：分组动作可见性 | ✅ | `LampsSettingsView.GroupMenuButton` 统一图标底 + 文本 + chevron，补 hover 反馈与帮助文案 |
| 审计修复：7 模式网格尾行 | ✅ | `LightMenuView` 场景区四列等宽 LazyVGrid（`FlatModeTile`），不新增无意义模式 |
| 审计修复：历史图表派生状态缓存 | ✅（静态优化） | `ThermometerHistoryChartView` 缓存记录/有效记录/统计，并按 revision 预缓存全部 range × metric 组合、保留全量采样点（不降采样）；`ThermometerStore.historyRevision` 作为失效键；未做 Instruments 实测 |
| 审计修复：设置窗口动态字体 | ✅ | `scaledFont(size:weight:design:)` 基于 `@ScaledMetric`，设置页适配系统文字大小；主面板与 widget 维持固定紧凑排版 |
| 核心逻辑自动化测试 + CI | ✅ | `Tests/CoreTests.swift`（463 项，含多灯集合/迁移、分组命令裁剪与结果汇总、预设场景、专注策略、legacy 幂等与历史写盘代数、扫码轮询状态机与长轮询超时循环、MiIO 重试控制流、小组件命令校验与延时轮询决策）、`scripts/run-tests.sh`、`.github/workflows/ci.yml`（单 job 内含打包演练步骤，路径忽略文档/官网/Cask 改动） |
| 诊断面板 / 日志查看 / 一键复制诊断信息 | ✅ | `MiIODiagnostics` 内存环形缓冲（80 条）记录方法、siid/piid 摘要、耗时与结果；`MiIOClient.send` 自动记录；`MiIODiagnosticReport` 生成报告并脱敏 32 位十六进制串与显式 Token；`DiagnosticsView` 展示设备摘要、请求列表与一键复制 |
| 桌面小组件 / 控制中心 | ✅（本地签名受限） | WidgetKit 扩展 `MiBarWidget`（小号/中号，展示台灯与温湿度并支持切换台灯）；本地自签名构建无法申请 App Group 描述文件，改用 `temporary-exception.shared-preference` 共享偏好域 `com.lujinping.MiBar.shared`，`WidgetBridge` 轮询执行小组件命令。未做控制中心控件 |
| 英文本地化 | ✅ | 源语言改为 `zh-Hans`，`MiBar/Localizable.xcstrings`（668 键）与 `MiBarWidget/Localizable.xcstrings`（17 键）均含 English；工程 `knownRegions` 增加 `zh-Hans`，应用与小组件均编译出 `en.lproj` / `zh-Hans.lproj` |
| 偏好设置跨设备同步（不含 Token） | ✅（需 iCloud 登录） | `PreferencesSyncService` / `PreferencesSyncStore`：`NSUbiquitousKeyValueStore` 仅同步白名单键 `sync.menuBarPreferences.v1` 与 `sync.hotKeyShortcut.v1`，last-writer-wins；未登录 iCloud 时自动显示不可用；「菜单栏与外观」页开关与状态。Token / IP / BindKey 永不参与同步 |
| 自动更新 / Homebrew Cask | ✅ 轻量检查 / 模板就绪 | 关于弹窗手动检查 GitHub Releases（`UpdateChecker` + `UpdateStore`，无自动下载）；`scripts/release.sh`、`scripts/generate-appcast.sh`、`packaging/homebrew/mibar.rb`、`.github/workflows/release.yml`、`docs/RELEASE.md`；Sparkle 自动更新与公证仍需正式 Developer ID |

### 2.6 已知问题 / 遗留

- ~~菜单栏宽度变化（切换显示温湿度摘要）时弹窗位置不跟随~~ 已在 M6-2 修复（`repositionPopoverIfNeeded` 监听图标宽度变化后重设 `positioningRect`）。
- 手动切换界面语言需重启应用后生效（`String(localized:)` 在启动时解析）；外观切换立即生效。
- 分组命令为并发下发，部分台灯离线/不支持时按成功/失败/跳过汇总提示；跳过项不视为失败。
- 多台灯后台同步与温湿度计 BLE 共存，后台刷新按当前台灯优先，其他台灯在切换或分组操作时刷新。
- lamp22 延时关灯使用 vendor `delay-off-enable`，规格里另有 `delay-off` action，实际固件行为待真机确认。
- lamp1（第一代米家台灯）本地只响应旧版 Yeelight miIO：开关/亮度/色温与延时关灯（`cron_add` / `delayoff`）已按公开协议实现，待真机逐项确认；`cron_add` 仅在开灯状态被接受，若固件不支持会在界面提示设备拒绝命令。
- lamp1 的官方模式（阅读/电脑/夜间阅读/防蓝光/高效工作/烛光/闪烁提醒）、定时开关、儿童模式、专注模式、双击旋钮等由米家云端/插件下发，本地 miIO 无公开对应命令；MiBar 坚持纯局域网直连，因此不实现也不展示这些按钮，后续若确认本地命令再补。
- lamp1 色温范围按 MIoT 规格与官方参数取 2700–6500K（python-miio 旧配置写 2700–5000K，openHAB 写 2500–6500K，存在资料差异），待真机确认边界。
- lamp22 light 服务 mode 枚举无 0（自由模式在 vendor `scene-mode`），手动调光不会自动切回自由模式，待真机确认。
- 模式切换后依赖 3 次短轮询回读，固件若异步更新很慢可能短暂显示旧亮度/色温。
- lamp38 延时服务（siid 4）、专注模式（siid 5）、渐变时间与上电状态尚未在真机验证语义。
- lamp38 设备端 `toggle` 动作（`action` 报文）已实现并可在专属设置页手动触发验证；亮度/色温步进动作的 `in` 参数格式未验证，暂未开放。
- lamp22 vendor 属性（`save-state`、双击、番茄钟、自定义模式）规格注释与实际固件语义可能不一致，读取容错、写入失败自动回滚；需真机逐项确认。
- lamp22 自定义模式仅支持读写预设值，激活方式（写 `scene-mode` 还是 `apply-scene` action）待真机确认；长按配置语义不明确，暂缓。
- lamp22 自由模式仍为 `nil`，手动调光不会自动切回自由模式（vendor `scene-mode` 待真机确认）。
- 动态规格适配依赖公开的 miot-spec.org 服务：服务不可用、型号未收录或非标准灯具时回退基础 light 服务（siid 2 / piid 1-3），仅保证开关/亮度/色温；通用解析暂不识别 vendor 专属能力与渐变时间等扩展属性。
- 云扫码列表按米家灯具命名约定（型号包含 `.light.`）筛选候选，极端命名的新品类可能需要手动添加；动态型号尚未真机验证全部模式/延时写入行为。
- 小组件与主应用通过 `temporary-exception.shared-preference` 共享偏好域通信（本地自签名无法使用 App Group）；小组件命令由主应用每 1 秒轮询执行，主应用未运行时点击仅写入待办命令；小组件时间线刷新间隔 300 秒，状态以主应用写入快照为准。待真机验证添加到桌面、切换台灯与刷新表现。
- iCloud 偏好同步依赖用户登录 iCloud 与正式签名/容器配置；本地自签名构建下 `ubiquityIdentityToken` 可能为 nil，设置页会显示不可用。待正式签名后真机验证跨设备合并。
- 英文本地化已生成 `en.lproj` / `zh-Hans.lproj`，但未在真实英文系统下逐页走查；动态模式名称等来自设备/规格的文本不翻译。
- Sparkle 自动更新、公证与 Homebrew Cask 正式发布需正式 Developer ID 与 Apple 公证凭据；当前仅提供手动检查更新与脚本/模板，详见 `docs/RELEASE.md`。
- M4 延时提醒依赖系统通知权限：首次设置延时（剩余 > 1 分钟）时按需请求，用户拒绝后不再弹窗且不发送通知；自签名构建首次通知需在系统设置中确认允许。
- 延时提醒按设备上报的剩余分钟（lamp22 无剩余时间属性时按设定分钟）预约，实际触发时间与设备真实关灯时刻可能有数秒到十余秒偏差。
- 使用统计为近似值：仅统计 MiBar 运行期间且相邻采样间隔 ≤ 15 秒的开灯时段，休眠/退出/离线期间不计入；诊断缓冲仅存于内存，退出后清空。
- 温湿度历史导出使用系统保存面板，沙盒已开启「用户选择文件读写」；CSV 中缺失指标留空，时间使用 ISO8601（UTC）。

---

## 3. 未实现需求与详细设计

### P0 工程底座（✅ 已完成，M1）

**目标**：为 P1–P3 打基础，降低回归风险。

> 状态：已完成。`MiIOClient` 读请求单飞与可配置超时、`LightProfile` 能力字段（gradientTime/powerOnState/focusMode/actions/vendor）、核心逻辑测试（59 项通过）、`scripts/run-tests.sh`、`scripts/setup-dev-signing.sh`、GitHub Actions CI 均已落地。

1. **`MiIOClient` 请求单飞**
   - 对并发 `getState`/`getDelayState` 做 in-flight 合并：actor 内保存 `Task<LightState, Error>`，相同请求共享结果；发起方取消不应取消共享任务。
   - 写操作（`setPower`/`setBrightness`/`setMode`/延时等）保持顺序执行，不与读合并。
   - 验收：后台同步 + 延时轮询 + 面板刷新同时触发时，设备只收到一次 `get_properties`。
2. **`LightProfile` 能力扩展**
   - 在现有 `colorTemperatureRange`、`mode`、`delay` 基础上增加可选能力：
     - `gradientTime`（开/关渐变时间属性位置与范围）
     - `defaultPowerOnState`（属性位置与选项列表）
     - `focusMode`（siid 5 属性位置与范围）
     - `vendor`（lamp22 的 siid 3 扩展属性）
     - `actions`（设备端动作定义）
   - 所有能力保持 `nil` 默认值，不影响现有两型号。
3. **测试与 CI**
   - 新增测试：MIoT 报文加解密与编解码、`LightProfile` 映射、`HotKeyShortcut` 解析、状态合并/版本号逻辑、MIoT 规格解析（P3）。
   - GitHub Actions macOS 构建（`CODE_SIGNING_ALLOWED=NO`）+ 测试；本地自签名初始化脚本 `scripts/setup-dev-signing.sh`。
   - 注意：本机命令行 `xcodebuild` 存在 Swift 宏插件环境异常，最终编译仍需 Xcode GUI 验证。

### P1 IP 自动发现与更新引导（用户明确需要，✅ 已完成，M1）

**目标**：台灯 IP 变化后无需手动抓包/改配置即可自动找回，找不到时给出清晰引导。

> 状态：已完成。已实现 `DatagramTransport.broadcast`（多网卡广播地址 + SO_BROADCAST + poll 收集响应）、`MiIODeviceDiscovery.findLamp`（Token 并发探测 + 型号校验）、`LightStore.discoverAndUpdateHost`（自动更新 IP/刷新/回滚保护）、后台连续失败 3 次限频自动发现、面板离线横幅与设备页「IP 自动发现」入口。待真机验证路由器广播/AP 隔离场景。

**技术方案**：
1. `DatagramTransport` 增加局域网广播能力：
   - 用 `getifaddrs` 枚举所有非回环 IPv4 接口，收集广播地址（`ifa_broadaddr`，无则按 IP+netmask 计算），并附加 `255.255.255.255`。
   - 设置 `SO_BROADCAST`，向各广播地址的 UDP 54321 发送现有 32 字节 `MiIOPacket.hello`。
   - 在约 1.5 秒窗口内用 `poll` + `recvfrom` 收集多个响应，记录来源 IP 与 deviceID（`MiIOPacket.parseHandshake`），按 IP 去重。
2. 候选探测：
   - 对每个候选 IP 用已保存 Token 创建临时 `MiIOClient`，调用 `miIO.info`（缩短超时，如 1–1.5 秒）或 `get_properties` 读 siid 2 piid 1；能成功返回即确认是当前台灯。
   - 校验返回型号与已保存型号一致（若已知），避免误连同网段其他设备。
3. 更新配置：
   - 成功后更新 `deviceHost`、重建 `client`、立即 `refresh()`，在面板/状态栏给出“已找到台灯，IP 已更新为 x.x.x.x”。
4. 触发入口：
   - 设备详情/设备管理页增加「自动发现设备」按钮。
   - 后台同步连续失败达到阈值（如 3 次）时，面板顶部显示“设备离线”提示与「查找设备」入口；自动发现限频（如 60 秒一次），不阻塞用户操作。
5. 失败引导：
   - 弹出说明：确认 Mac 与台灯在同一 Wi-Fi、路由器未开启 AP 隔离、台灯已通电；提供「重新扫码更新 IP」「手动修改 IP」按钮。
   - 说明 IP 变化不需要更换 Token；只有设备重置/重新配网才需要重新获取 Token。

**风险与边界**：路由器拦截广播或开启 AP 隔离时发现会失败，此时回退现有扫码/手动路径；多网卡/ VPN 需跳过 `utun` 等虚拟接口；不在局域网时不做无效广播。

**验收**：修改路由器 DHCP 分配使台灯 IP 变化后，点击自动发现 2 秒内找回并恢复控制；拔掉台灯电源时给出离线提示与引导，不反复刷屏。

### P2 型号专属能力（✅ 已完成，M2）

> 状态：已完成。新增 `LightCapabilitiesView`（设备列表页「型号专属设置」入口），按 `profile` 动态展示；`LightState` 增加可选能力字段，`MiIOClient` 增加容错读取、各能力写入方法与 `action` 报文（`MiIOActionParameter`），`LightStore` 增加乐观更新 + 版本号 + 失败回滚，后台同步/刷新保留瞬时读取失败的字段。`lamp38` 长按/亮度色温步进动作与 `lamp22` 长按配置按计划暂缓或未开放；真机语义验证项见 2.6。

UI 统一放在「设备」管理页的型号专属区块，按 `profile` 能力动态显示；读取失败隐藏/提示，不影响主面板。

#### P2.1 lamp38

| 能力 | MIoT 位置 | 需求说明 |
| :-- | :-- | :-- |
| 开关灯渐变时间 | siid 2 / piid 13（开）、14（关），float 0–5s，步进 0.5 | 设备设置页两个滑块/步进器；`LightState` 增加 `onGradientTime`/`offGradientTime` |
| 默认上电状态 | siid 2 / piid 12，uint8：0 断电记忆 / 1 上电打开 / 2 上电关闭 | 分段选择器 |
| 专注模式 | siid 5：piid 1 开关、2 专注时长 1–90 分、3 休息时长 1–90 分、4 循环次数 1–60 | 开关 + 三个步进器；仅展示配置，规格无剩余时间属性，不做虚假倒计时 |
| 设备端动作 | siid 2：aiid 1 toggle、2/3 亮度±、4/5 色温± | 先实现无参 `toggle` 并真机验证 `action` 报文；亮度/色温步进动作的 `in` 参数格式需实测后再开放 |

#### P2.2 lamp22（vendor siid 3）

| 能力 | 属性 | 需求说明 |
| :-- | :-- | :-- |
| 自定义模式 My Mode 1–4 | piid 19–26（bright 1–100 / ct 2700–6500） | 4 组亮度/色温编辑；激活方式（写 `scene-mode` 还是 `apply-scene` action）需真机确认 |
| 双击行为 | piid 6 使能、piid 7 值 1 番茄钟 / 2 延时关灯 | 开关 + 二选一 |
| 长按配置 | piid 8 使能、piid 13–15 数值 0–10、action 13/14 | 语义不明确，先只读展示或暂缓 |
| 设备端番茄钟 | piid 16 工作 1–60 分、17 休息 1–60 分、18 使能 | 开关 + 两个步进器 |
| 保存状态 | piid 1 `save-state` | 开关 |
| 自由模式 | vendor `scene-mode` piid 9 = 0 | 真机确认后用于手动调光时切回自由模式（当前 `freeModeValue` 为 nil） |

**风险**：lamp22 vendor 属性规格注释与实际固件语义可能不一致，所有写入需先读取确认、失败回滚并记录日志；未真机验证的能力不放进主流程。

### P3 更多型号自动适配（✅ 已完成，M3）

> 状态：已完成。新增 `MiIOSpecService.swift`（`MiIOSpecParser` + `MiIOSpecCache` + `MiIOSpecService`）：解析 `{"instances":[...]}` 索引与实例规格，按 URN 名称匹配 `service:light` / `service:delay` 属性，生成通用 `LightProfile`（含基础属性 siid/piid、色温范围、模式与自由模式、延时与 toggle 动作）；`MiIOClient` 基础属性改为读取 profile 位置；`LightStore` 在型号识别后解析规格并重读状态，失败回退基础 profile 并在设备页提示「部分功能不可用」+ 重试；云扫码按灯具命名约定放宽候选；`LightProfile` 全量 Codable 并缓存到 Application Support（索引 7 天、profile 30 天，过期缓存离线回退）。已用真实 miot-spec 数据核对解析结果。待真机验证未知型号控制。

**目标**：新增台灯型号不再改代码，至少能自动获得基础控制（开关/亮度/色温/模式/延时）。

**方案**：
1. 新增 `MiIOSpecService`：
   - 通过 `https://miot-spec.org/miot-spec-v2/instances?status=released` 获取 model → type 映射（约 2MB，本地缓存，TTL 7–30 天）。
   - 通过 `https://miot-spec.org/miot-spec-v2/instance?type=<type>` 获取实例规格（几 KB）。
   - 解析 `service:light`（`on`/`brightness`/`color-temperature`/`mode`）、`service:delay`（`delay`/`delay-time`/`delay-remain-time`）：
     - 属性按 type URN 中的属性名匹配，读取 `value-range`、`value-list`（`value` + `comment`/`description`）。
     - 模式列表取 `value-list`，`comment` 优先作为中文名；`Auto`/`自由调节` 识别为 `freeModeValue`。
     - 色温范围取 `color-temperature` 的 `value-range`，默认 2700–6500。
   - 生成通用 `LightProfile`，缓存到 Application Support（按 model + 规格版本）。
2. 内置覆盖层：
   - lamp38/lamp22 继续使用内置 profile 的专属能力（专注模式、vendor 属性等），通用解析只补全基础能力。
3. 添加流程放宽：
   - 手动添加任意 IP+Token：`miIO.info` 识别型号 → 在线解析规格 → 成功则保存；失败回退基础 light 服务（siid 2 piid 1/2/3）并提示“部分功能不可用”。
   - 云扫码列表：不再只按两个型号过滤，改为对候选灯具尝试解析规格或按 light 类型筛选；非灯具（温湿度计）仍走原逻辑。
4. 隐私：只请求公开规格元数据，控制仍纯局域网；离线时用缓存/内置 profile。

**验收**：给一个未内置的米家灯具型号手动添加，能正确显示名称、色温范围、模式列表并完成开关/亮度/色温控制。

### P4 体验与状态反馈（✅ 已完成，M4）

> 状态：已完成。延时关灯结束前 1 分钟本地通知 + 菜单栏倒计时可选；右键菜单（开关/模式/亮度快捷档/延时/刷新，当前状态打勾）；诊断面板（80 条 miIO 请求环形缓冲、参数摘要、脱敏报告一键复制）；菜单栏图标样式/开灯配色/温湿度摘要格式/延时倒计时偏好与设置页；使用统计（近 7 天开灯时长与常用模式，近似采样）与温湿度历史 CSV/JSON 导出。测试扩至 213 项。

按优先级实施：
1. **延时关灯增强**：设置延时 > 1 分钟时预约本地通知（结束前 1 分钟提醒），取消/提前关灯时撤销；可选在菜单栏显示剩余分钟。
2. **右键菜单**：开关、模式子菜单、亮度快捷档（25/50/75/100%）、延时 15/30/60 分钟与取消、刷新；当前状态打勾。
3. **诊断面板**：内存环形缓冲记录最近 N 条 miIO 请求（方法、siid/piid、耗时、错误码，自动脱敏 Token）；一键复制诊断信息。
4. **菜单栏图标定制**：图标样式（灯泡/圆环灯泡/LED 灯泡/台灯/圆罩台灯，SF Symbols，开灯 fill）、开灯配色、温湿度摘要格式（温度/湿度/温湿度）。
5. **统计与导出**：本地记录每日开灯时长/常用模式（基于 5 秒同步采样，注明为近似统计）；温湿度历史导出 CSV/JSON。

### P5 工程与长期（✅ 已完成，M5）

> 状态：已完成。桌面小组件（`MiBarWidget` WidgetKit 扩展 + `Shared/WidgetShared.swift` 共享快照/命令模型 + `WidgetBridge`，使用临时共享偏好例外以兼容本地自签名构建）；String Catalog 英文本地化（源语言 zh-Hans，应用 471 键 + 小组件 16 键，`en.lproj` / `zh-Hans.lproj` 均已编译）；iCloud 偏好同步（白名单仅菜单栏偏好与快捷键，时间戳合并，未登录时显示不可用）；手动检查更新；发布自动化（`package.sh` 校验和、`generate-appcast.sh`、`release.sh`、Homebrew Cask 模板、Release 工作流与 `docs/RELEASE.md`）。测试扩至 266 项。控制中心控件、Sparkle 自动更新与公证待正式 Developer ID。

- **桌面小组件 / 控制中心**：WidgetKit 展示温湿度与台灯开关；需评估 App Group 与自签名签名/沙盒的兼容性（可能需调整签名或沙盒配置）。
- **English 本地化**：迁移到 String Catalog，补英文文案。
- **偏好跨设备同步**：`NSUbiquitousKeyValueStore` 仅同步界面偏好与快捷键，不同步 Token/IP。
- **发布自动化**：完善打包/公证流程、Sparkle 自动更新（需正式 Developer ID 与公证）、Homebrew Cask。

### P6 多台灯、分组与信息架构重构（✅ 已完成，M6）

> 状态：已完成。多灯数据层（`LampConfiguration`/`LampGroup`/`LampCollection` + 单灯配置自动迁移 + 每灯 Token 独立存 Keychain）；独立设置窗口（`SettingsWindowController`/`SettingsRootView` + 7 个侧边栏页签）；分组控制（`LampGroupCommandPlanner` 能力裁剪 + `LampManager.applyGroupCommand` 并发执行与结果汇总，主面板/右键菜单/设置窗口入口）；菜单栏与小组件多灯提示（右键当前台灯/分组子菜单、`otherOnCount`）；弹窗自适应重定位；语言与外观设置（`AppPreferencesStore`）；测试扩至 401 项；版本升至 v2.0.0。

> 背景：功能已从单灯控制扩展为「台灯 + 温湿度计 + 诊断/统计/同步/小组件」，用户明确多台灯/分组控制可以做，且不再坚持 360pt 单面板、所有设置塞进设备页、禁止独立窗口等约束。原则：主面板只做高频快捷操作，复杂配置迁移到独立设置窗口，信息架构按复杂度拆分。

拆解与验收：

1. **多台灯数据层与迁移（M6-1）**
   - 新增 `LampConfiguration`（id、name、host、did、model、groupIDs 等）与 `LampGroup`（id、name、lampIDs）模型；每盏灯 Token 独立存 Keychain（key 带灯 id），非敏感配置存 Application Support JSON。
   - 首次启动自动把现有单灯配置迁移为默认台灯并加入「全部台灯」分组；迁移前保留原配置，失败可回退，不丢 Token。
   - 把 `LightStore` 的单灯状态/客户端/后台同步/延时通知拆为每灯独立控制器，由 `LampManager` 统一管理多灯生命周期、当前选中灯与聚合命令；小组件快照扩展为主灯 + 可选汇总。
2. **独立设置窗口与信息架构（M6-2）**
   - 新增独立设置窗口（侧边栏：通用 / 外观与菜单栏 / 台灯与分组 / 温湿度计 / 快捷键 / 诊断与统计 / 关于），承接原弹窗内的深层设置页；主面板只保留当前台灯开关、亮度、色温、模式、延时与温湿度摘要。
   - 弹窗定位允许自适应：监听状态栏图标宽度变化并重新定位弹窗，解决此前的错位遗留。
3. **分组控制（M6-3）**
   - 支持分组增删改与台灯分配；主面板、右键菜单与设置窗口支持按组开关/亮度/色温/模式/延时。
   - 组命令按各灯 `LightProfile` 能力裁剪（色温范围 clamp、模式/延时能力过滤、亮度统一百分比），并发下发；单灯失败不影响其他灯并汇总提示；沿用乐观更新 + 版本号 + 失败回滚。
4. **菜单栏与小组件多灯体验（M6-4）**
   - 菜单栏图标可配置反映「当前台灯」或「任一台灯开启」；右键菜单按台灯/分组快速切换；小组件支持主灯或分组汇总（仍不含任何敏感字段）。
5. **测试、文档与兼容（M6-5）**
   - 补充单灯配置迁移、分组命令裁剪与部分失败汇总、多灯存储编解码等纯逻辑测试；更新 README / REQUIREMENTS / CHANGELOG；数据模型变更对应版本升级至 v2.0 系列。

验收标准：升级后原单灯配置自动迁移且控制不受影响；可添加/切换/删除多台台灯；分组命令并发执行并正确汇总失败；独立设置窗口可完成全部配置；主面板保持轻量流畅。

---

## 4. 明确暂不做

- 云端控制回退（风控与隐私风险）。
- 账号密码持久化（扫码登录仍为临时会话）。
- 高风险未验证的 lamp22 长按/设备端动作直接暴露到主面板（保留在型号专属设置中按需验证）。

---

## 5. 温湿度计拆分评估（冻结期）

> 状态：维护期仅做边界与决策记录，不拆代码、不新增功能；现有温湿度功能保持可用，菜单栏显示默认关闭。

- **可复用的底层**：BLE 广播扫描、MiBeacon v5 增量解析、BindKey 本机密钥存储、云端 BeaconKey 获取与登录会话。
- **应独立的模块**：温湿度状态存储与历史（JSON/MAC）、趋势图与历史导出、温湿度小组件视图、菜单栏温湿度摘要、温湿度设置页。
- **数据迁移**：按 MAC 隔离的历史 JSON 与本机密钥存储中的 BindKey 需通过导出/导入或一次性迁移读取；拆分前先确定历史是否保留以及 Body ID/签名归属。
- **自动化产品最小验证**：先验证「阈值 + 回差 + 本地通知」最小闭环；动作侧优先评估 Home Assistant Webhook / 快捷指令 / 本地 miIO 插座与加湿器，空调（红外、厂商云、HomeKit/Matter）作为高成本项后置。
- **拆分门槛（Go/No-Go）**：确认是否持续需要阈值联动而不仅是查看读数；确认可接受 App 常驻监听 BLE 的功耗与后台限制；确认至少一种动作设备的可控路径。三项未满足则继续保持冻结。

---

## 6. 里程碑与建议顺序

| 里程碑 | 内容 | 交付标准 |
| :-- | :-- | :-- |
| ✅ M1 | P0 工程底座 + P1 IP 自动发现/引导 | 单飞与测试通过；IP 变化后 2 秒内自动找回；离线有引导（commit `8b878c6`） |
| ✅ M2 | P2 lamp38 + lamp22 专属能力 | 设备页按型号显示并可读写，读取失败提示与写入回滚；真机语义验证待逐项确认 |
| ✅ M3 | P3 更多型号自动适配 | 未知型号可解析规格并完成基础控制；解析失败回退基础服务并提示（139 项测试通过） |
| ✅ M4 | P4 体验与状态反馈 | 延时通知、右键菜单、诊断、菜单栏定制、统计导出（213 项测试通过） |
| ✅ M5 | P5 工程与长期 | 桌面小组件、英文本地化、iCloud 偏好同步、检查更新、发布自动化与 Homebrew Cask 模板（266 项测试通过） |
| ✅ M6 | P6 多台灯、分组与信息架构重构 | 单灯配置自动迁移，多灯/分组可控，独立设置窗口上线，弹窗定位自适应，语言/外观可切换（401 项测试通过，v2.0.0） |

**决定**：M1–M6 已全部完成。后续按需迭代，M1–M6 的真机验证项与正式 Developer ID 后的公证/Sparkle 仍并行保留。

---

## 7. 开发约定与建议

1. 新能力一律通过 `LightProfile` 能力字段 + `LightState` 可选字段 + 可选属性容错读取接入；不支持时 UI 隐藏，不能抛错影响基础状态。
2. 所有写操作使用版本号/回滚保护；后台任务避让本地操作。
3. Token 永远不进日志、诊断报告、偏好同步；诊断信息只保留 siid/piid/错误码。
4. 设备语义不确定的能力先在真机验证再开放写入；默认保守实现。
5. 每完成一个里程碑更新本文件状态表、README 与 CHANGELOG；提交按功能拆分。
6. 命令行完整构建（含宏插件与小组件）需加 `OTHER_SWIFT_FLAGS='$(inherited) -disable-sandbox'`，并设置 `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`；见 README「构建步骤」。
7. UI 信息架构：主面板只放高频快捷操作；设置、多灯/分组管理、诊断统计进独立设置窗口；允许自适应弹窗定位；新功能按复杂度选择合适容器，不再受 360pt 单面板约束。

---

## 8. 变更记录

| 日期 | 版本 | 变更 |
| :-- | :-- | :-- |
| 2026-12-20 | v1.0 | 初版：盘点已实现/未实现功能，确定 P0–P5 路线与 M1 起步 |
| 2026-12-20 | v1.1 | M1 完成：P0 工程底座（单飞、能力扩展、测试、CI、签名脚本）与 P1 IP 自动发现/离线引导已实现 |
| 2026-12-20 | v1.2 | M2 完成：P2 型号专属能力（lamp38 渐变/上电/专注/toggle 动作，lamp22 断电记忆/双击/番茄钟/自定义模式）读写与设置页落地，测试扩至 95 项 |
| 2026-12-20 | v1.3 | M3 完成：P3 更多型号自动适配（MiIOSpecService 解析 miot-spec、动态 profile、基础属性泛化、缓存与离线回退、云扫码放宽），测试扩至 139 项 |
| 2026-12-20 | v1.4 | M4 完成：P4 体验与状态反馈（延时关灯本地通知与菜单栏倒计时、右键菜单、诊断面板、菜单栏图标/配色/摘要格式定制、使用统计、温湿度历史 CSV/JSON 导出），测试扩至 213 项 |
| 2026-12-20 | v1.5 | M5 完成：P5 工程与长期（桌面小组件、英文本地化、iCloud 偏好同步、手动检查更新、发布自动化与 Homebrew Cask 模板），测试扩至 266 项 |
| 2026-12-20 | v1.6 | 需求方向调整：开放多台灯/分组控制，解除 360pt 单面板、禁止独立设置窗口与弹窗定位修正等约束；新增 P6 与 M6 规划（多灯数据迁移、独立设置窗口、分组控制、多灯菜单栏/小组件） |
| 2026-12-20 | v1.7 | M6 完成：P6 多台灯/分组与信息架构重构（多灯数据层与自动迁移、独立设置窗口、分组命令裁剪与并发汇总、菜单栏/小组件多灯体验、弹窗自适应定位、语言与外观切换），测试扩至 314 项，版本 v2.0.0 |
| 2026-12-20 | v1.8 | 综合审计修复：静默刷新、开关卡片对比、色温标签语义、同步间隔设置、外观 IA 合并、分组动作样式、模式尾行居中、图表缓存与降采样、设置窗口动态字体；完整构建 0 警告，314 项测试通过 |
| 2026-12-20 | v1.9 | 撤销主面板自定义延时输入，保留 15/30/60 快捷按钮，避免挤压主面板布局；同步清理本地化文案与文档 |
| 2026-12-20 | v1.10 | 菜单栏与外观 IA 重组：6 卡合并为应用外观 / 菜单栏显示 / 同步与偏好 3 卡，统一 210pt 标签列 + 170pt 控件列；面板闪烁与忙碌反馈策略收敛 |
| 2026-12-20 | v1.11 | 剩余审计项收尾：电源卡色点化、色温最近档高亮、7 模式末行居中、历史图表全组合预缓存 |
| 2026-12-20 | v1.12 | 设置窗口参考 HTML 重设计：210pt 半透明侧边栏、系统 SF Symbol 图标、实心蓝色选中态、中性分组列表、白色滑块分段控件；菜单栏与外观拆为四组 |
| 2026-12-20 | v1.13 | 设置窗口配色对齐 macOS 27 系统设置：系统语义窗口底色、半透明侧边栏、中性卡片、蓝色圆角方块选中态，右侧卡片行间增加系统分割线 |
| 2026-12-21 | v1.14 | 发布/文档审计修复：项目最低系统统一为 macOS 26.0、Swift 5 language mode（Xcode 26+ Swift 6 toolchain）口径统一；修正历史图表“降采样”描述为实际“全量预缓存”；冻结 2.0.0 变更日志；发布脚本增加 changelog 预检与 appcast 增量更新；官网重写为 2.0.0 多灯/分组定位 |
| 2026-12-21 | v1.15 | 产品定位收紧为「桌面照明控制工具（台灯 / 显示器挂灯）+ 温湿度计」：其他 Wi‑Fi MIoT 灯具仅保留通用适配兜底，不做 BLE Mesh/网关灯；扫码候选列表对非内置型号标注「通用适配」；官网与 README 同步措辞 |
| 2026-12-22 | v1.16 | 新增预设场景、多灯交互、本地专注模式、菜单栏左键开关与 SF Symbols 菜单栏图标定制；12-22 综合审计修复：发布签名携带 entitlements、LightStore 状态抓取并发守卫与配置代数、历史写盘代数、Reduce Motion 全覆盖、设置域动态字体、滑块键盘聚焦、死代码清理；测试扩至 401 项，本地化 656 键 |
| 2026-12-23 | v1.17 | 菜单栏右键由上下文菜单改为直接打开主面板，便于在面板内调光、切换场景与多灯/分组操作；左键单击仍直接开关当前台灯，⌥+左键保留打开面板入口；主面板空状态按钮按是否已有台灯记录分流；移除与灯名分段条重复的「还有 N 盏灯开着」整行提示 |
| 2026-12-23 | v1.18 | 产品主线收敛：灯具 App 以单灯为主线，多灯/分组降为兼容能力（仅在多于 1 盏已配置台灯时显示切换条与分组行，不再新增多灯功能）；温湿度计模块冻结维护、不再扩展，待评估拆分为独立产品 |
| 2026-12-23 | v1.19 | 2.1.0 版本收口：版本号升至 2.1.0(4)，CHANGELOG 冻结 2.1.0，README/官网版本与更新日志同步 |
| 2026-12-23 | v1.20 | 补充「温湿度计拆分评估（冻结期）」：边界、数据迁移、自动化最小验证与 Go/No-Go 门槛；`generate-appcast.sh` 仓库改为环境变量/remote 推断；忽略本地辅助目录 |
| 2026-12-23 | v1.21 | 补齐关键纯逻辑测试：扫码轮询状态机策略、MiIO 超时/重试控制流、小组件命令幂等/过期/来源校验、延时关灯轮询决策；CI 新增 ad-hoc 打包演练 job；核心测试扩至 435 项 |
| 2026-12-23 | v1.22 | 新增独立无公证发布脚本 `scripts/release-local.sh`（默认 ad-hoc 签名、跳过公证、自动附加首次打开说明），不修改原有 `scripts/release.sh`；同步 RELEASE/README 说明 |
| 2026-12-23 | v1.23 | 全面审计修复：工程 objectVersion 110→77 恢复 CI；扫码长轮询超时立即结束并补循环测试；钥匙串迁移/写入失败清理旧明文并显示警告；仓库链接统一为 seymer/MiBar；更新 Homebrew Cask；多灯切换边界与废弃右键菜单清理；本地化补齐英文（658 键，0 缺失）；云端 body 日志降为 debug；核心测试 437 项 |
| 2026-12-23 | v1.24 | 官网迁移至 GitHub Pages：新增 `pages.yml` 自动部署 `website/`，官网地址改为 `https://seymer.github.io/MiBar/` 并同步 README、应用内链接、Cask 主页与站点元数据 |
| 2026-12-23 | v1.25 | 应用图标复用菜单栏图标样式（切哪个用哪个），Dock / 关于弹窗 / 设置页图标随深浅色在橙色亮起与白色熄灭间 0.65s 平滑过渡；新增第 5 种菜单栏图标样式「圆罩台灯」（`lamp.table`）；重新生成 AppIcon 与官网静态图标，替换旧产品图与小米「mi」标志 |
| 2026-12-23 | v1.26 | 应用图标亮灭改为跟随当前选中台灯的开关状态（开灯渐亮为橙、关灯渐灭为白，含关于弹窗与设置页图标）；Dock 图标保持固定深色圆角底，不随系统深浅色切换 |
| 2026-12-23 | v1.27 | 2.2.0 版本收口：版本号升至 2.2.0(5)，冻结 CHANGELOG，同步 README / 官网版本、图标样式说明与更新日志，补齐 2 条钥匙串失败提示英文并清理空本地化键（661 键 0 缺失） |
| 2026-12-23 | v1.28 | 温湿度计改为维护模式而非关闭：菜单栏显示默认关闭（`showInMenuBar` 默认 `false`），开关开启立即生效并重启 BLE 扫描；MAC 有效时即使 BindKey 缺失也恢复历史缓存读数用于面板与菜单栏展示；同步 README / REQUIREMENTS / CHANGELOG，核心测试 439 项 |
| 2026-12-23 | v1.30 | 修复审计遗留项：延时指令串行化与按灯独立通知；单实例保护；CI 单 job 与路径过滤；`package.sh` 支持 `DEVELOPER_DIR` 且修正公证 DMG 顺序；`⌘R` 刷新；空标题 Toggle 与无障碍标签；小组件快照防抖、主设备读数与云端草稿导入边界；未配置引导页设置/退出操作条；新增珊瑚/紫罗兰/樱花开灯配色；本地化 668+17 键 0 缺失 |
| 2026-12-24 | v1.31 | 统一官网与文档的本机存储口径；`KeychainStore.swift` 更名 `LocalConfigStore.swift`，清理 `StorageWarning` 旧 keychain 命名并忽略/清理旧版告警；增加可注入 UserDefaults 的本地密钥存储测试，核心测试扩至 463 项 |
| 2026-12-24 | v1.32 | 2.3.0 版本收口：版本号升至 2.3.0(7)，冻结 CHANGELOG，同步 README / 官网版本与更新日志、Homebrew Cask |
| 2026-12-24 | v1.33 | 2.3.1 修复：补充从旧版系统钥匙串一次性迁移 BindKey / 台灯 Token 到本机存储，修复 2.3.0 升级后温湿度计未连接；同一会话同一旧条目仅尝试一次，迁移成功即删除旧钥匙串条目 |
| 2026-12-25 | v1.34 | 新增设置 → 通用「登录时自动启动」原生开关（`SMAppService.mainApp`），支持系统状态同步、待批准提示与打开系统设置；记录性能优化与基准脚本；本地化 676 键 |
| 2026-12-23 | v1.29 | 2.2.1 版本收口：版本号升至 2.2.1(6)，冻结 CHANGELOG，同步 README / 官网版本与更新日志、Homebrew Cask |
