# 更新日志 (Changelog)

> *“Simplicity is about subtracting the obvious and adding the meaningful.”*
> —— John Maeda, *The Laws of Simplicity*

所有关于 **MiBar** 项目的关键版本迭代、架构演进与功能更新均记录于此。

---

## [Unreleased]

### 🧭 设计护栏与反馈细化
- 新增 `docs/DESIGN.md`：把「无卡片套卡片、中性材质 + 单一焦点色、编辑化字体层级、紧凑浮动控件、动效与危险操作」写为硬约束，README 与需求文档加入入口。
- `SettingsCardBackground` 按深浅模式分别计算洗白、主题色浸润与顶部/底部高光，深色模式不再沿用浅色强度。
- 设置窗口新增底部临时任务胶囊：聚合分组命令、云扫码登录与 IP 自动发现进度，与顶部常驻状态胶囊分工。
- 删除台灯/分组的就地二次确认补充后果说明：明确 Token 删除与分组成员影响，以及「只删分组不删台灯」。

### ⚡️ 交互反馈增强
- 主面板新增统一状态胶囊：聚合分组命令执行进度、台灯同步/查找状态与延时关灯倒计时，一眼可见当前正在发生什么。
- 删除台灯与分组改为就地二次确认，并在 3 秒后自动撤销确认态，降低误删风险。
- 诊断报告、台灯 IP 与脱敏 Token 复制后显示短暂「已复制」胶囊反馈；Token 仅复制脱敏形式，不泄露完整密钥。

### 🔧 警告清理
- 修复 UDP 广播发现中 `String(cString:)` 的弃用警告：改为按 UTF-8 解码 `inet_ntop` 写入的 CChar 缓冲区，测试构建恢复 0 警告。

### 🎨 界面设计语言
- 新增 `MiBarDesign` 设计令牌（语义强调色与圆角层级）与 `SettingsCardBackground` 卡片材质（渐变底 + 主题色浸润 + 顶部高光），设置页与主面板卡片语言统一。
- 设置卡片升级为彩色图标徽章 + 主标题层级，并按功能分配语义色：台灯/分组暖橙、温湿度计青色、隐私成功绿、语言/关于信息蓝、外观/快捷键紫色；侧边栏选中项增加强调色指示条与分组分隔线。
- 菜单栏外观、诊断、使用统计、型号专属设置等复用子页同步采用图标徽章与主题化卡片；空状态增加图标引导。
- 主面板光照控制卡片按当前色温呈现暖/冷光晕，未配置台灯的空状态改为带橙色光晕的引导卡。

### 🎨 排版与间距优化
- 设置窗口统一规范：页边距 24pt、内容最大宽度 680pt、卡片内边距 16pt、圆角 12pt；页头标题 17pt、副标题 11.5pt、行标题 13pt，侧边栏加宽至 200pt 并加入悬停反馈。
- 按钮样式支持 `controlSize`：小尺寸按钮 28pt 高、横向内边距 10pt；主按钮不再强制撑满宽度，修复设置页头部按钮与列表内「添加」按钮被拉伸/挤压的问题。
- 「台灯与分组」页重排行距与字号：列表行、分组卡片、分组操作菜单、台灯编辑表单与分组编辑弹层统一间距；分组亮度/色温/延时菜单改为与按钮一致的胶囊外观。
- 「通用」「快捷键」「诊断与统计」「关于」「扫码导入」「温湿度计」页统一使用滚动容器与间距规范；菜单栏外观、诊断、使用统计、型号专属设置与温湿度计详情等子页同步放大字号与卡片间距。
- 主面板区块间距、台灯切换条与分组快捷条内边距微调；关于弹窗「完成」按钮保持整行宽度。

### 💡 多台灯与分组控制（M6，v2.0.0）
- 新增多台灯数据层：`LampConfiguration` / `LampGroup` / `LampCollection`，每盏台灯独立名称、IP、型号与 Token（Token 按灯 ID 独立存入 macOS 钥匙串），控制仍只走局域网 miIO。
- 首次启动自动把旧版单灯配置迁移为默认台灯并加入「全部台灯」分组，迁移完成后清理旧配置键，不丢失 Token。
- 新增 `LampManager` 统一管理多灯生命周期、当前台灯选择与分组；主面板顶部新增台灯切换条与分组快捷条。
- 支持分组增删改与台灯分配，按组执行开关 / 亮度 / 色温 / 模式 / 延时命令；组命令按每盏灯 `LightProfile` 自动裁剪（色温钳制、模式/延时能力过滤），并发下发并汇总成功 / 失败 / 跳过数量。
- 右键菜单新增「当前台灯」与「分组控制」子菜单；小组件显示「另有 N 盏台灯开启」提示。

### 🪟 独立设置窗口与信息架构（M6）
- 新增独立设置窗口（`SettingsWindowController` + `SettingsRootView`），侧边栏包含通用、菜单栏与外观、台灯与分组、温湿度计、快捷键、诊断与统计、关于；`⌘,` 与面板底部「设置」按钮均可打开，窗口位置与尺寸自动保存。
- 主面板保持轻量快捷控制，复杂设置与设备管理迁移到设置窗口；删除旧的单页配置视图（`ConfigurationPage`、`LightConfigurationView`、`UnifiedDeviceListView`、`UnifiedScanImportView`、`LightDetailView`）。
- 修复菜单栏图标宽度变化（如切换温湿度摘要）时弹窗位置不跟随的问题，现在会自动重新定位。

### 🌐 语言与外观设置（M6）
- 「通用」页新增界面语言切换：跟随系统 / 简体中文 / English；手动切换后提示并支持「立即重启」生效。
- 新增应用外观切换：跟随系统 / 浅色 / 深色，通过 `NSAppearance` 立即作用于菜单栏面板与设置窗口。
- 重新生成字符串目录：应用 558 键、小组件 17 键，补齐 M6 新增文案的 English 翻译。

### 🧪 测试与文档（M6）
- 核心逻辑测试扩充至 314 项，新增多灯集合校验与迁移、分组命令裁剪（亮度/色温/模式/延时能力过滤）与执行结果汇总、集合编解码等测试。
- 版本号升级至 `2.0.0`（build 3），更新 Homebrew Cask 模板版本；同步更新 README 与 `docs/REQUIREMENTS.md`（v1.7，M6 完成）。
- 清理全部 76 条 Swift 并发隔离警告：`Data` 十六进制/字节读写扩展、全局日志器与 `ThermometerHistoryStore` 日志标记 `nonisolated`，`PreferencesSyncService` / `WidgetBridge` / `MiBarApp` 回调改为先绑定 `self` 再进入 `Task`，`BluetoothThermometerService` 与小组件条目/预览数据标记 `nonisolated`；完整构建 0 警告。

### 📝 需求方向调整
- 开放多台灯与分组控制；解除主面板 360pt、禁止独立设置窗口、所有设置集中在设备页与不做弹窗定位修正等限制。
- 新增 M6 规划：多灯数据层与单灯配置迁移、独立设置窗口、分组控制、菜单栏/小组件多灯体验（详见 `docs/REQUIREMENTS.md` v1.6）。

### 🧷 桌面小组件
- 新增 WidgetKit 扩展 `MiBarWidget`，提供小号与中号小组件，展示台灯开关、亮度、色温与主温湿度计读数。
- 小组件内可直接切换台灯；主应用运行时通过共享偏好域轮询执行命令（`WidgetBridge`），主应用未运行时命令保留待下次启动执行。
- 本地自签名构建无法申请 App Group 描述文件，改用 `temporary-exception.shared-preference` 共享偏好域；快照仅含展示字段，不含 Token / IP / BindKey。

### 🌐 英文本地化
- 源语言改为简体中文（`zh-Hans`），新增 `MiBar/Localizable.xcstrings`（471 键）与 `MiBarWidget/Localizable.xcstrings`（16 键），补全 English 文案。
- 界面文案、菜单栏菜单、错误提示与小组件均支持中英文自动切换；工程 `knownRegions` 增加 `zh-Hans`。

### ☁️ iCloud 偏好同步
- 新增可选的 iCloud 偏好同步（「菜单栏显示与外观」页开关与状态），使用 `NSUbiquitousKeyValueStore` 仅同步白名单键：菜单栏显示偏好与全局快捷键。
- 采用最后修改时间合并（last-writer-wins）；未登录 iCloud 时显示不可用；Token、IP、BindKey、历史与统计数据永不参与同步。

### 🔔 检查更新
- 关于弹窗新增「检查更新」，请求 GitHub Releases 最新发布并按语义化版本比较，显示已是最新 / 发现新版本并可跳转下载。
- 纯手动检查，不自动下载或静默安装；仅访问公开 GitHub API。

### 🚀 发布自动化
- `scripts/package.sh` 生成 `.sha256` 校验文件并增强命令行构建稳定性；新增 `scripts/generate-appcast.sh`（Sparkle 2 appcast）、`scripts/release.sh`（检查、测试、打包、appcast 与 GitHub Release 一键发布）。
- 新增 `packaging/homebrew/mibar.rb` Cask 模板、`.github/workflows/release.yml` 与 `docs/RELEASE.md`（版本、打包、Sparkle 与 Homebrew 说明）。

### 🔔 延时关灯增强
- 延时关灯剩余超过 1 分钟时，通过本地通知在结束前 1 分钟提醒（按需请求通知权限，前台也展示横幅）。
- 取消延时、提前关灯、清除配置或倒计时结束时自动撤销提醒。
- 可在「菜单栏显示与外观」中选择在菜单栏显示延时剩余分钟。

### 🖱️ 右键菜单快捷操作
- 右键点击菜单栏图标可快速开关灯、切换灯光模式、设置 25/50/75/100% 亮度快捷档、开启 15/30/60 分钟延时或取消、刷新状态。
- 当前模式、亮度档位与延时设定自动打勾；未连接或正在执行命令时禁用对应项。

### 🩺 诊断面板
- 内存环形缓冲记录最近 80 条 miIO 请求（方法、siid/piid 摘要、耗时、结果/错误码），不包含 Token 或密文。
- 诊断面板展示当前设备摘要与请求列表，一键复制脱敏后的诊断信息（自动替换显式 Token 与 32 位十六进制串）。

### 🎨 菜单栏图标与摘要定制
- 新增图标样式（灯泡 / 灯条 / 圆点）、开灯配色（暖黄 / 琥珀 / 天蓝 / 薄荷）、温湿度摘要格式（温湿度 / 温度 / 湿度）与延时倒计时开关。
- 偏好本地持久化；「设备」页新增「菜单栏显示与外观」设置页。

### 📊 使用统计与温湿度历史导出
- 基于后台约 5 秒一次的状态采样估算每日开灯时长与模式时长（保留 90 天），「使用统计」页展示今日、近 7 天与常用模式，并注明为近似统计。
- 温湿度历史趋势图支持将当前时间范围导出为 CSV（UTF-8 BOM）或 JSON（系统保存面板）；沙盒开启用户选择文件读写权限。

### 🧪 测试与文档
- 核心逻辑测试扩充至 266 项（菜单栏偏好、提醒策略、诊断摘要与脱敏、使用统计累计、历史导出、小组件共享存储、偏好同步白名单与合并策略、版本比较与更新检查）。
- 修复 `AppVersion` 零填充比较时相等性不一致的问题（如 `1.5` 与 `1.5.0`）。
- 更新 README 与 `docs/REQUIREMENTS.md`（v1.5，M5 完成），新增 `docs/RELEASE.md`。

---

## [v1.5.0] - 2026-09-03

> *“To design is much more than simply to assemble, to order, or even to edit: it is to add value and meaning, to illuminate, to simplify, to clarify, to modify, to dignify, to dramatize, to persuade, and perhaps even to amuse.”*
> —— Paul Rand

### 🔄 统一设备管理中心重构 (Unified Device Hub)
- **彻底废除 Tab 分栏，重构为全流程单流式统一设备中心**：
  - **无设备态**：若未配置任何设备，打开设置直出「米家扫码导入」，一键获取账号下所有设备。
  - **扫码自主勾选添加**：扫码后清晰列出名下所有挂灯与温湿度计待选卡片，用户自主点击「添加」才正式导入。
  - **有设备态**：默认呈现统一「已连接设备列表」，一站式查看挂灯在线状态与温湿度计实时指标。
  - **二级详情路由**：点击任意设备卡片进入专属详情页，可修改 IP / Token / 名称 / 切换主设备 / 移除设备；导航与返回文案统一规范为「列表」。

### 🎨 设备卡片 UI/UX 深度打磨 (Anti-Wrapping Layout)
- **自适应两行式硬件卡片**：
  - 彻底解决 280pt 紧凑菜单栏窗口下设备长名称折行拥挤（如 5 行换行）的问题。
  - **第一行**：`[图标]` + `[设备全名]` + `[型号徽标]` + `[主显示徽标]` 贯通整行（180pt+ 空间，单行锁定，绝不换行）─── 右侧仅保留在线绿色状态点与导航箭头 `● >`。
  - **第二行**：左侧等宽单行展示 `MAC` 地址；右侧大字呈现实时 **`温度`** 与 **`湿度`** 及电量。

### 📦 代码架构组件化与单文件 500 行上限规范
- **按业务功能域归类视图目录**：
  - 彻底移除臃肿的 `Views/Components/` 目录，按业务垂直切分为 `Views/LightControl/`、`Views/Thermometer/`、`Views/Configuration/`、`Views/Common/` 与 `Views/MenuBar/`。
- **严格的代码健康标准**：
  - 全项目 36 个 Swift 源码文件全部控制在 450 行以内，平均仅 170 行，结构清晰且高内聚低耦合。

### 🌡️ MiBeacon v5 增量分包解析与 3 mini 深度适配
- **对象 ID 完整支持**：补全 `0x4801`（4 字节 IEEE 浮点温度）、`0x4802`（1 字节湿度）、`0x4803`（电量）等 MiBeacon v5 原生对象。
- **单属性增量合并引擎 (`merged(with:)`)**：攻克米家智能温湿度计 3 mini (MJWSD06MMC) 原厂固件为省电交替单发湿度与温度的物理机制，任意属性包到达瞬间更新并平滑融合呈现。

### 📈 温湿度历史采样数据持久化与缓存系统 (History Cache)
- **多设备独立本地存储**：在 `~/Library/Application Support/MiBar/History/` 下按 MAC 地址独立持久化 JSON，避免多设备冲突。
- **60 秒智能节流与增量拼合**：高频蓝牙广播下自动节流，同时在节流窗口内无损拼合温湿度分包，控制数据点合理密度的同时不漏指标。
- **统计摘要支持**：内置 `min`、`max`、`avg` 极值与均值实时统计，为后续历史趋势图表呈现提供完整底层支撑。

---

## [v1.4.0] - 2026-09-03

> *“The invisible things of the world are discovered through the things that are made.”*
> —— Saint Paul

### 📡 全面转向扫描发现：BLE 广播雷达与米家云端凭证池对齐 (Scan-to-Add)
- **全面摒弃手动复制粘贴流程**：
  - 遵循“添加设备都应从扫描获取信息”的交互准则，彻底告别繁琐的 12 位 MAC 与 32 位 Hex BindKey 手工查找输入。
- **本地 BLE 被动广播雷达扫描 (Nearby Radar)**：
  - 实时捕获 Mac 蓝牙有效覆盖范围内的所有米家温湿度计广播（`MJWSD06MMC`、`MJWSD05MMC`、`LYWSD03MMC`）。
  - 按信号强度（RSSI）动态排序，优先置顶近场强信号设备，展示信号等级、型号徽标与 MAC 地址。
- **米家扫码云端凭证池缓存与秒级自动匹配**：
  - 扫码登录米家账号时，自动拉取并本地安全持久化账号下所有温湿度计的 16 字节 BindKey。
  - 附近雷达扫描到设备时，自动与云端凭据进行 MAC 对齐：命中即点亮 **「一键添加」** 按钮，点击瞬间完成配对并开启解密。
  - 同步列出米家账号已同步但尚未激活的温湿度计，支持直接一键添加。
- **配置面板雷达交互与折叠备用输入**：
  - 配置页升级为动态扫描列表，保留折叠式高级手动输入供极客与离线测试场景备用。

---

## [v1.3.0] - 2026-09-03

> *“Architecture is the learned game, correct and magnificent, of forms assembled in the light.”*
> —— Le Corbusier, *Towards an Architecture*

### 🌡️ 多产品架构演进：米家智能温湿度计 3 mini (MJWSD06MMC) 与双列环境看板
- **原生支持米家智能温湿度计 3 mini (MJWSD06MMC)**：
  - 精准识别 PID `0x55B5`，自动匹配其 MiBeacon v5 协议帧。
  - 支持多设备广播解密路由与 Nonce 动态匹配，兼顾携带 MAC 与省略 MAC 的省电广播帧。
- **主面板双列紧凑毛玻璃环境看板 (Dual Compact Glass Cards)**：
  - 针对多设备场景，主控制面板自适应演进：单设备展示大胶囊，2 台设备自适应呈现左右等宽 1:1 双列并排玻璃卡片。
  - 完美复用 280pt 窗口宽度，不额外增加纵向高度，视觉极简且空间利用率极高。
- **多设备管理中心与自动发现 (Device Management Hub)**：
  - 设置页面支持多设备卡片堆叠列表、设置菜单栏主设备、自定义名称与独立密钥管理。
  - 引入“附近新设备智能捕获”横幅，捕获到附近活跃温湿度计即可一键快捷添加。
  - 数据模型无缝平滑迁移，全向后兼容旧版单设备配置。

---

## [v1.2.0] - 2026-09-03

> *“Temperature is merely the average kinetic energy of molecules, but comfort is the subtle harmony of mind and matter.”*
> —— Carlo Rovelli, *The Order of Time*

### 🌡️ 米家智能温湿度计 3 (MJWSD05MMC) 接入与状态栏显示
- **macOS 本地 BLE 广播被动监听**：
  - 基于 `CoreBluetooth`（`CBCentralManager`）实现纯本地低功耗扫描，无需建立持久 GATT 蓝牙连接，不损耗温湿度计纽扣电池寿命。
  - 自动捕获 `0xFE95`（MiBeacon）广播帧，秒级解析温度、湿度与剩余电量。
- **纯 Swift 原生 AES-CCM 认证解密引擎**：
  - 严格遵循 NIST SP 800-38C 与 RFC 3610 标准，基于 CommonCrypto `CCCrypt`（AES-128-ECB）实现轻量级 AES-CCM 认证解密与 4 字节 MIC 完整性校验。
- **米家扫码自动同步与手动配置双轨支持**：
  - 扫码登录米家账号时，自动检索名下绑定的温湿度计并静默提取 16 字节 BindKey（BeaconKey）。
  - 设置面板提供 MAC 与 32 位 Hex BindKey 手动填写与显示/隐藏切换。
- **macOS 菜单栏常驻与控制面板融合呈现**：
  - 顶部状态栏支持紧凑温湿度呈现（例如：`💡 24.2°C 56%`）。
  - 挂灯控制面板顶部新增温湿度毛玻璃交互卡片，支持悬停高光、一键直达温湿度计配置。
- **配置面板分段选项卡与仪表盘交互重构 (UI / UX Overhaul)**：
  - 设置页面新增「挂灯 1S」与「温湿度计 3」圆角分段选择器（Segmented Tab Bar），告别长页面拥挤布局。
  - 温湿度计专属仪表盘卡片：大字号温湿度指标卡、蓝牙状态呼吸灯、电量与更新时间相对显示、手动重新扫描。
  - 输入体验优化：支持剪贴板一键粘贴 MAC / BindKey、实时密钥字符计数校验（32/32）与智能同步指引。

---

## [v1.1.0] - 2026-09-02

### ✨ 视觉与交互体验升级 (Visual & Interaction Enhancements)
- **快捷场景 Glass 拟态玻璃质感**：
  - 快捷场景预设按钮全面采用 `.ultraThinMaterial` 毛玻璃材质，通透轻盈。
  - 顶部增加高光反射反光层（Specular Highlight）与精致多色渐变描边。
  - 优化微交互体验，未选中时支持平滑 Hover 提亮与悬浮弹性微缩放，选中时呈现场景专属主题色浸润。
  - 移除多余阴影，保持极简纯净的 macOS 原生质感。

### 🔒 存储与权限体验优化 (Storage & User Experience)
- **Token 存储无感化（UserDefaults 隔离存储）**：
  - 针对非签名/本地构建环境下 Keychain 频繁弹出系统授权密码对话框的问题，将设备通信 Token 全面迁移至应用沙盒本地隔离存储（`UserDefaults`）。
  - 实现零密码干扰、静默读取与秒级保存，极大降低了用户的使用门槛。

### 🏗️ 架构与组件化解耦 (Modular Architecture Refactoring)
- **全面重构 `LightMenuView` 核心视图**：
  - 由原本近 900 行的单一庞大文件解耦为模块化微组件。
  - 提取独立组件：
    - `LightMenuHeaderView`：顶部品牌、呼吸连接灯与电源主开关总控。
    - `SceneGlassButton` & `LightMenuPresetsSection`：场景毛玻璃交互按钮与预设区块。
    - `LightMenuFooterView`：底部设置入口、状态刷新、关于及退出功能区。
    - `LightConfigurationView` & `CloudImportSectionView`：局域网参数配置与米家扫码导入模块。
    - `MiBarButtonStyles`：通用按钮风格（Primary / Secondary / Destructive）与 `MenuItemRow`。
  - `LightMenuView` 代码量锐减至约 140 行，架构更清晰，易于维护与扩展。

---

## [v1.0.0] - 2026-08-30

### 🚀 初始版本发布 (Initial Release)
- **macOS 原生菜单栏常驻**：适配 macOS 14+ / 26+ 原生毛玻璃弹出窗口。
- **局域网 miIO 直连**：基于 UDP 报文与 AES-128-CBC 加密，实现毫秒级超低延迟调光。
- **双维度平滑滑块**：高精度支持 1%~100% 亮度与 2700K~6500K 全光谱色温调节，支持触控板与滚轮微调。
- **四大经典情景预设**：一键切换夜间、休闲、阅读与专注模式。
- **米家扫码快速导入**：一键生成米家 OAuth 扫码登录，免抓包自动拉取挂灯 IP 与 Token。
- **关于与全局状态管理**：内置优雅的关于弹窗与全生命周期状态监听。
