# MiBar 💡

<p align="center">
  <strong>专为 macOS 设计的桌面照明菜单栏控制工具（台灯 / 显示器挂灯）</strong>
</p>

<p align="center">
  <a href="https://seymer.github.io/MiBar/"><img src="https://img.shields.io/badge/Website-seymer.github.io%2FMiBar-007AFF?style=flat-square&logo=safari&logoColor=white" alt="Website" /></a>
  <img src="https://img.shields.io/badge/Platform-macOS%2026%2B-blue?style=flat-square&logo=apple" alt="Platform macOS 26+" />
  <img src="https://img.shields.io/badge/Version-2.3.1-0A84FF?style=flat-square" alt="Version 2.3.1" />
  <img src="https://img.shields.io/badge/Swift-5%20language%20mode-orange?style=flat-square&logo=swift" alt="Swift 5 language mode" />
  <img src="https://img.shields.io/badge/Protocol-miIO%20%2F%20MIoT-green?style=flat-square" alt="Protocol miIO / MIoT" />
  <img src="https://img.shields.io/badge/License-MIT-purple?style=flat-square" alt="License MIT" />
</p>

<p align="center">
  <img src="assets/preview.png" alt="MiBar 效果图" width="520" />
</p>

---

**MiBar** 是一款轻量、优雅的 macOS 菜单栏应用，专注**桌面照明**：让你直接在 Mac 菜单栏中调节米家台灯与显示器挂灯（内置 `xiaomi.light.lamp38`、`yeelink.light.lamp22`、`yeelink.light.lamp1`）的开关、亮度、色温、模式与延时关灯，以**单灯**为主线；多灯与分组作为兼容能力（保存多盏台灯时显示切换条，多于 1 盏已配置台灯时显示分组入口），另有 BLE 米家温湿度计、桌面小组件与全局快捷键（默认 `⌥⌘L`）。其他 Wi‑Fi MIoT 灯具只提供通用适配（按 miot-spec.org 规格尝试开关/亮度/色温），不作为核心支持范围。

> **产品方向（2026-12-23）**：灯具 App 收敛为单灯主线，多灯/分组保留兼容、不再新增功能；温湿度计模块进入维护模式——现有功能保持可用，菜单栏摘要默认关闭（可在「设置 → 菜单栏与外观」开启后正常显示），暂不新增功能，后续评估拆分为独立产品（监测 + 阈值联动等）。详见 [docs/REQUIREMENTS.md](docs/REQUIREMENTS.md)。

- 🌐 **官方主页**：[https://seymer.github.io/MiBar/](https://seymer.github.io/MiBar/)
- 📦 **最新发布**：[GitHub Releases](https://github.com/seymer/MiBar/releases)
- 📋 **需求与路线图**：[docs/REQUIREMENTS.md](docs/REQUIREMENTS.md)
- 🎨 **设计护栏**：[docs/DESIGN.md](docs/DESIGN.md)
- 🔍 **综合审计**：[docs/AUDIT-2026-12-23.md](docs/AUDIT-2026-12-23.md)（最新一轮综合审计；历史见 [AUDIT-2026-12-21.md](docs/AUDIT-2026-12-21.md) 与 [AUDIT-2026-12-20.md](docs/AUDIT-2026-12-20.md)）

无需每次打开手机 App 或使用物理旋钮，随时在桌面即可完成灯光调控。

---

## ✨ 核心特性

- 🖥️ **纯正原生体验**：常驻 macOS 菜单栏，采用原生毛玻璃材质与丝滑弹簧动效，轻巧无感。
- 🚀 **登录时自动启动**：在「设置 → 通用」可开启原生登录项开关（`SMAppService`），登录 macOS 后自动启动 MiBar；需要系统批准时会提示并可直接打开「登录项与扩展」设置。
- ⚡ **局域网直连控制（miIO）**：基于 local UDP 加密通信，低延迟秒级响应，无需依赖外网中转。
- 💡 **多台灯与分组控制**：支持添加多台米家台灯（每盏灯独立配置与独立 Token），主面板顶部可快速切换当前台灯；可创建分组，按组一键执行开关、亮度、色温、延时命令，组命令会按每盏灯的能力自动裁剪并汇总成功/失败/跳过数量。
- 🪟 **独立设置窗口**：主面板保持轻量快捷控制，复杂配置集中在独立设置窗口（侧边栏：通用 / 菜单栏与外观 / 台灯与分组 / 温湿度计 / 快捷键 / 诊断与统计 / 关于），支持 `⌘,` 快速打开，菜单栏宽度变化时弹窗位置自动跟随。
- 🎛️ **细腻调节体验**：
  - **开关控制**：一键点亮或熄灭台灯，支持菜单栏图标点击与全局快捷键。
  - **无级亮度调节**：1% ~ 100% 胶囊滑块平滑调节，支持滚轮/拖拽与快捷调节。
  - **色温微调**：按型号自动匹配色温范围（台灯2 清视版 2700K–5100K，挂灯 1S 与米家台灯 2700K–6500K），暖 / 中性 / 冷三档标签随范围自适应并持续高亮当前档。
  - **官方灯光模式**：与米家 App 一致的模式切换（台灯2 清视版：自由调节、阅读、电脑、温馨、休闲、办公、娱乐；挂灯 1S：阅读、办公、休闲、温馨、电脑），切换后自动回读设备实际亮度与色温；手动拖动滑块时自动切回自由调节，保证写入值生效。第一代米家台灯（`lamp1`）的官方模式由米家云端下发，本地 miIO 不提供，界面不展示模式按钮。
  - **延时关灯**：支持 15 / 30 / 60 分钟快捷延时，面板内实时显示剩余时间并可随时取消，倒计时结束后自动同步关灯状态；剩余超过 1 分钟时会在结束前 1 分钟发送本地通知提醒，取消或提前关灯自动撤销。
  - **右键直接打开面板**：左键单击菜单栏图标直接开关当前台灯；右键点击直接打开 MiBar 主面板，可在面板内调光、切换场景、切换台灯或执行分组操作；⌥+左键同样打开面板。
  - **型号专属设置**：在「设置 → 台灯与分组 → 编辑台灯 → 型号专属设置」中，按型号动态展示扩展能力——台灯2 清视版支持开关灯渐变时间（0–5 秒，0.5 秒步进）、上电默认状态、专注模式（专注/休息时长与循环次数）及设备端 toggle 动作；挂灯 1S 支持断电记忆、双击行为（番茄钟/延时关灯）、设备端番茄钟与 4 组自定义模式（My Mode）亮度/色温预设。读取失败的项会单独提示，不影响主面板控制。
- ⌨️ **键盘快捷键**：
  - **全局快捷键**：默认 `⌥⌘L` 一键开关当前台灯，可在「设置 → 快捷键」中录制自定义组合键（支持 F1–F20，Esc 取消，冲突时保留原快捷键并提示）。
  - **面板内快捷键**：`空格` 开关、`↑/↓` 调亮度（每次 5%）、`←/→` 调色温（每次 250K）、`1–7` 切换官方灯光模式、`⌘,` 打开设置窗口、`⌘R` 刷新、`⌘Q` 退出。
- 🎨 **菜单栏状态**：
  - 开灯时按所选样式与配色显示图标（灯泡 / 圆环灯泡 / LED 灯泡 / 台灯 / 圆罩台灯，均为 SF Symbols，开灯使用 fill 变体；暖黄 / 琥珀 / 天蓝 / 薄荷 / 珊瑚 / 紫罗兰 / 樱花）：灯泡 / LED 灯泡的底座随系统深浅色菜单栏自动适配，圆环灯泡外圈以同色半透明光晕呈现，台灯整体按配色着色；关灯时为同一符号的空心模板图标。
  - Dock 图标、关于弹窗与设置页图标直接复用当前选中的菜单栏图标样式，亮灭跟随当前台灯开关状态：开灯时在 0.65 秒内渐亮为橙色，关灯时渐灭为白色（遵循系统「减弱动态效果」）；Dock 图标保持固定深色圆角底。
  - 可选在菜单栏图标右侧显示主温湿度计的实时摘要（默认关闭，在「设置 → 菜单栏与外观」开启），支持「温湿度 / 温度 / 湿度」三种格式，状态变化实时刷新；也可选择在延时关灯开启时显示剩余分钟。
  - 应用深浅色、图标样式、开灯配色、摘要格式、延时倒计时与自动同步间隔均在「设置 → 菜单栏与外观」中设置。
  - 后台静默同步：默认每 5 秒轻量读取一次设备状态（可选 2/5/15 秒），通过物理按键或米家 App 开关灯后菜单栏图标与面板会自动更新；设备不可达时自动退避到 15/30 秒，不打断本地操作。打开面板时的刷新为静默模式，不会闪现忙碌态。
- 🩺 **诊断、统计与导出**：
  - **诊断面板**：内存环形缓冲记录最近 80 条 miIO 请求（方法、siid/piid、耗时、错误码），一键复制脱敏后的诊断信息（自动移除 Token 与 32 位十六进制串），便于反馈问题。
  - **使用统计**：基于后台约 5 秒一次的状态采样估算近 7 天每日开灯时长与常用模式（注明为近似统计，仅记录 MiBar 运行期间）。
  - **温湿度历史导出**：在温湿度计详情页的历史趋势图右上角，可将当前时间范围的数据导出为 CSV（带 UTF-8 BOM）或 JSON。
- 🌡️ **米家温湿度计支持**：
  - 通过 BLE 米家广播（0xFE95）读取温湿度计数据，支持温度/湿度/电量、历史曲线与多设备房间切换。
  - 支持米家扫码登录时一并获取温湿度计 BeaconKey，无需手动抓包。
- 📲 **双路径添加设备**：
  - 支持先选择「米家扫码登录」或「手动填写 IP + Token」两种添加方式，也可在配置页随时补充或修改。
  - 米家账号二维码扫码登录，一键获取局域网内挂灯 IP 与 Token，免去繁琐抓包步骤；临时会话，不保留账号密码，仅在内存中解析设备列表。
- 📡 **IP 自动发现与离线引导**：
  - 通过局域网 miIO Hello 广播发现候选设备，再用已保存 Token 探测确认台灯；IP 变化后自动更新配置并恢复连接。
  - 后台连续同步失败时在面板提示台灯离线，提供「查找设备」入口；找不到时引导检查同一 Wi-Fi / AP 隔离，或重新扫码、手动修改 IP。
- 🧩 **其他 Wi‑Fi MIoT 灯具（通用适配，非核心范围）**：
  - 手动填写 IP + Token 或米家扫码添加非内置灯具型号时，会尝试从公开的 miot-spec.org 拉取 MIoT 规格（仅公开元数据，控制仍纯局域网），解析基础开关/亮度/色温属性位置、色温范围、官方模式与延时关灯能力；扫码列表中会标注「通用适配」，不保证全部功能可用。
  - 规格按型号缓存到本地（设备索引 7 天、型号配置 30 天），离线时使用缓存或内置能力；解析失败回退基础 light 服务（siid 2 / piid 1-3）并提示「部分功能不可用」，可在「设置 → 台灯与分组 → 编辑台灯」中手动重试。
  - 不支持 BLE Mesh / 需要网关的灯具（现有通道是局域网 miIO UDP 54321，仅适用于 Wi‑Fi 设备）。
- 🧷 **桌面小组件**：内置 WidgetKit 扩展（小号 / 中号），展示当前台灯开关、亮度与主温湿度计读数，并可直接在小组件中切换台灯（主应用运行期间执行命令）；另有其他台灯开启时显示提示。
- 🌐 **语言与外观**：基于 String Catalog 的本地化，支持「跟随系统 / 简体中文 / English」界面语言（手动切换后重启应用生效）与「跟随系统 / 浅色 / 深色」外观设置（立即生效）；应用与小组件均已覆盖中英文案。
- ☁️ **iCloud 偏好同步（可选）**：登录 iCloud 后可跨设备同步菜单栏显示偏好与全局快捷键；仅同步白名单内的界面偏好，绝不同步 Token、IP、BindKey、历史或统计数据。
- 🔔 **手动检查更新**：设置窗口「关于」页可一键检查 GitHub Releases 最新版本，发现新版本时跳转下载页。
- 🔒 **安全隐私与本地优先**：
  - 每盏台灯的 Token 与温湿度计 BindKey 保存在本机应用沙盒的偏好存储（UserDefaults）中，不参与 iCloud 同步、不写入日志与诊断报告；不使用系统钥匙串，避免无公证 ad-hoc 签名每次更新都反复弹出钥匙串密码。旧版单灯配置首次启动自动迁移为默认台灯并加入「全部台灯」分组。
  - 台灯控制仅通过局域网 miIO 直连，不提供云端控制回退，避免账号风控与数据上报；云端仅用于扫码登录时获取设备列表与温湿度计密钥。
- 🛠️ **现代 Swift 架构**：
  - 纯 SwiftUI + Observation (`@Observable`) 数据流。
  - Swift Concurrency 严格并发安全（`Sendable`、`Actor`、`nonisolated`）。
  - 本地调试使用自签名证书 `MiBar Local Dev` 签名；Token 不再依赖钥匙串 ACL，重建或升级发布包都不会触发钥匙串密码弹窗。

---

## 🛠️ 支持设备

| 设备型号 | 型号标识 (Model Identifier) | 色温范围 | 官方模式 | 延时关灯 | 连接方式 |
| :-- | :-- | :-- | :-- | :-- | :-- |
| **米家台灯2 清视版** | `xiaomi.light.lamp38` | 2700K–5100K | 7 个（自由调节 / 阅读 / 电脑 / 温馨 / 休闲 / 办公 / 娱乐） | 支持（1–60 分钟，可读剩余时间） | 局域网 miIO (UDP 54321) |
| **米家智能显示器挂灯 1S** | `yeelink.light.lamp22` | 2700K–6500K | 5 个（阅读 / 办公 / 休闲 / 温馨 / 电脑） | 支持（1–60 分钟，不读剩余时间） | 局域网 miIO (UDP 54321) |
| 米家台灯（第一代） | `yeelink.light.lamp1` | 2700K–6500K | 不支持本地切换（官方模式需米家云端） | 支持（1–60 分钟，读剩余时间） | 局域网 miIO (UDP 54321，旧版 Yeelight 协议) |
| 米家 BLE 温湿度计 | 米家 `0xFE95` 广播设备 | — | — | — | BLE 广播 |

> 核心支持范围为**桌面照明**（台灯 / 显示器挂灯）：上表三个内置型号具备完整能力与型号专属设置。其他 Wi‑Fi MIoT 灯具无需改代码即可尝试通用适配：添加时会解析 miot-spec.org 的公开 MIoT 规格，获得开关、亮度、色温范围、模式列表与延时关灯等基础能力（型号专属能力仍以内置 profile 为准），扫码列表中会标注「通用适配」，不保证全部功能可用；BLE Mesh / 需要网关的灯具不支持。如需为某型号补充专属能力，可在 `MiBar/Models/LightModels.swift` 的 `LightHardwareModel.profile(for:)` 中添加内置 profile。
>
> **第一代米家台灯（`lamp1`）说明**：该型号固件不响应本地 MIoT `get_properties`，MiBar 改用旧版 Yeelight miIO 命令（`get_prop` / `set_power` / `set_bright` / `set_ct_abx`）控制开关、亮度与色温，并通过 `cron_add` / `cron_get` / `cron_del` 实现延时关灯。米家 App 中的定时开关、儿童模式、收藏模式与专注模式依赖米家云端/插件，lamp1 的本地协议没有对应命令；MiBar 坚持纯局域网直连、不经过云端，因此不提供这些功能，也不展示无法工作的按钮。
>
> **型号专属设置**（设置 → 台灯与分组 → 编辑台灯 →「型号专属设置」）：`lamp38` 支持开关灯渐变、上电默认状态、专注模式、设备端 `toggle` 动作；`lamp22` 支持断电记忆、双击行为、设备端番茄钟、自定义模式 My Mode 1–4。部分 vendor 属性与设备端动作尚未真机验证，写入失败会自动回滚并提示；`lamp22` 长按配置语义不明确，暂未开放。

---

## 🚀 快速上手

### 1. 添加台灯（扫码或手动）

1. 启动 **MiBar**，点击菜单栏图标打开主面板；若尚未添加台灯，点击面板中的 **「打开设置」**（或随时按 `⌘,` 打开设置窗口）。
2. 在「台灯与分组」页点击 **「扫码添加」**，使用手机「米家 App」或「微信」扫描生成的登录二维码；授权确认后，MiBar 会列出账号下的台灯与温湿度计，点击「添加」即可自动填入局域网 IP 与 32 位 Token（仍可手动补全 IP）。
3. 也可点击 **「手动添加」**，填入台灯 IPv4 地址与 32 位十六进制 Token，点击 **「添加并连接」**。
4. 添加多台台灯后，可在主面板顶部切换当前台灯，或在设置窗口新建分组并分配台灯。

### 2. 配置外观与语言

- 在「设置 → 通用」中切换界面语言（跟随系统 / 简体中文 / English，手动切换后需重启应用）。
- 在「设置 → 菜单栏与外观」中切换应用外观（跟随系统 / 浅色 / 深色，立即生效）、菜单栏图标与摘要格式，以及后台自动同步间隔。

### 3. 自定义全局快捷键

1. 打开设置窗口（菜单栏面板底部「设置」按钮或 `⌘,`）。
2. 进入「快捷键」页，点击快捷键按钮进入录制状态。
3. 按下新的组合键（至少一个 `⌘ ⌥ ⌃ ⇧` 修饰键，或 `F1–F20` 功能键）；按 `Esc` 取消录制，点击「恢复默认」回到 `⌥⌘L`。
4. 若组合键已被系统或其他应用占用，MiBar 会提示并自动保留原快捷键。

---

## ⌨️ 快捷键一览

| 范围 | 快捷键 | 功能 |
| :-- | :-- | :-- |
| 全局 | `⌥⌘L`（可自定义） | 切换台灯开关 |
| 面板内 | `空格` | 切换台灯开关 |
| 面板内 | `↑` / `↓` | 亮度 +5% / -5% |
| 面板内 | `←` / `→` | 色温 -250K / +250K（按型号范围钳制） |
| 面板内 | `1`–`7` | 切换当前型号对应的官方灯光模式 |
| 面板内 | `⌘,` | 打开设置窗口 |
| 面板内 | `⌘R` | 刷新台灯状态 |
| 面板内 | `⌘Q` | 退出 MiBar |

---

## 🏗️ 架构设计与代码组织

```
MiBar/
├── App/
│   ├── MiBarApp.swift                  # 应用入口、NSStatusItem 菜单栏图标与 NSPopover 主面板
│   └── SettingsWindowController.swift  # 独立设置窗口、侧边栏标签与路由（SettingsRouter）
├── Models/
│   ├── LightModels.swift               # 台灯状态、型号能力描述（色温范围/模式/延时）与 MIoT 数据模型
│   ├── LampCollectionModels.swift      # 多台灯配置（LampConfiguration）、分组（LampGroup）与集合校验/迁移
│   ├── LampGroupCommands.swift         # 分组命令裁剪（能力适配）、计划与执行结果汇总
│   ├── HotKeyShortcut.swift            # 全局快捷键键码与修饰键模型
│   ├── ThermometerModels.swift         # 温湿度计配置与读数模型
│   ├── ThermometerHistoryModels.swift  # 温湿度历史记录模型
│   ├── MenuBarPreferences.swift        # 菜单栏图标样式、配色、摘要格式偏好
│   ├── DelayOffReminderPolicy.swift    # 延时关灯提醒时间与文案策略
│   ├── LightUsageModels.swift          # 每日使用统计累计器与格式化
│   ├── PreferencesSyncModels.swift     # 偏好同步白名单与时间戳合并策略
│   ├── UpdateModels.swift              # 语义化版本比较与 GitHub Release 解析
│   └── XiaomiCloudModels.swift         # 小米云扫码与设备列表模型
├── Services/
│   ├── Bluetooth/
│   │   ├── BluetoothThermometerService.swift # BLE 扫描与米家广播读取
│   │   ├── MiBeaconParser.swift              # 米家 0xFE95 广播解析
│   │   └── AESCCM.swift                      # 广播数据 AES-CCM 解密
│   ├── Cloud/
│   │   ├── XiaomiCloudClient.swift     # 小米云扫码、轮询认证与设备拉取
│   │   └── XiaomiCloudCrypto.swift     # 小米云协议加密与签名
│   ├── HotKey/
│   │   ├── GlobalHotKey.swift          # Carbon 全局热键注册
│   │   └── HotKeyCenter.swift          # 快捷键状态与持久化
│   ├── MiIO/
│   │   ├── MiIOClient.swift            # miIO 客户端：状态读取、亮度/色温/模式/延时/型号专属能力与 action 控制
│   │   ├── MiIODeviceDiscovery.swift   # 局域网广播发现与 Token 探测
│   │   ├── MiIOSpecService.swift       # miot-spec.org 规格解析、通用 profile 生成与本地缓存
│   │   ├── MiIODiagnostics.swift       # miIO 请求环形缓冲、参数摘要与脱敏诊断报告
│   │   ├── MiIOCrypto.swift            # AES-128-CBC 与 MD5 报文加解密
│   │   ├── MiIOPacket.swift            # miIO 报文帧编解码
│   │   └── DatagramTransport.swift     # 基于 Network.framework 的 UDP 通信层（含广播发现）
│   ├── Notifications/
│   │   └── LightNotificationCenter.swift # 延时关灯本地通知调度（结束前 1 分钟提醒）
│   ├── Sync/
│   │   └── PreferencesSyncService.swift  # NSUbiquitousKeyValueStore 封装与外部变更监听
│   ├── Widget/
│   │   └── WidgetBridge.swift          # 主应用写入小组件快照并轮询执行小组件命令
│   └── Storage/
│       ├── LocalConfigStore.swift      # 多灯集合与密钥持久化（应用沙盒 UserDefaults，不再使用系统钥匙串）
│       ├── ThermometerHistoryStore.swift # 温湿度历史数据持久化
│       └── ThermometerHistoryExporter.swift # 温湿度历史 CSV / JSON 导出
├── Store/
│   ├── LampManager.swift               # 多台灯生命周期、当前台灯选择、分组管理与分组命令并发执行
│   ├── LightStore.swift                # 单盏台灯状态，串联 UI、本地 miIO 与持久化回调
│   ├── CloudImportStore.swift          # 米家扫码登录会话与云端设备列表导入状态
│   ├── AppPreferencesStore.swift       # 界面语言（AppleLanguages）、外观（NSAppearance）与后台同步间隔偏好
│   ├── ThermometerStore.swift          # 温湿度计状态与历史数据管理
│   ├── MenuBarPreferencesStore.swift   # 菜单栏显示偏好存储
│   ├── PreferencesSyncStore.swift      # iCloud 偏好同步状态与合并
│   ├── UpdateStore.swift               # 手动检查更新状态
│   └── LightUsageStore.swift           # 台灯使用统计采样与持久化
├── Views/
│   ├── LightMenuView.swift             # 菜单栏主弹窗：当前台灯控制、台灯切换条与分组快捷条
│   ├── Settings/
│   │   ├── SettingsRootView.swift      # 设置窗口侧边栏与页面容器、通用卡片/页头组件
│   │   ├── GeneralSettingsView.swift   # 通用（语言/隐私）、快捷键、诊断与统计、关于
│   │   ├── LampsSettingsView.swift     # 台灯与分组管理、台灯编辑与分组编辑
│   │   ├── CloudImportView.swift       # 设置窗口内的米家扫码/手动添加台灯页
│   │   └── ThermometersSettingsView.swift # 温湿度计列表、详情与扫码/附近 BLE 导入
│   ├── Common/
│   │   ├── HotKeyRecorderButton.swift  # 快捷键录制按钮
│   │   └── MiBarButtonStyles.swift     # 通用按钮样式
│   ├── Configuration/
│   │   ├── LightCapabilitiesView.swift # 型号专属设置页（按 profile 动态展示）
│   │   ├── MenuBarPreferencesView.swift # 菜单栏图标样式、配色、摘要格式与倒计时设置页
│   │   ├── UsageStatisticsView.swift   # 台灯使用统计页（近 7 天开灯时长与常用模式）
│   │   ├── DiagnosticsView.swift       # 诊断面板（请求记录与一键复制诊断信息）
│   │   └── ThermometerDetailView.swift # 温湿度计详情配置
│   ├── LightControl/
│   │   ├── LightControlCapsuleSlider.swift # 自定义胶囊滑块（亮度/色温）
│   │   └── LightDelayOffRow.swift      # 延时关灯控制行
│   ├── Thermometer/
│   │   ├── ThermometerHistoryChartView.swift # 历史曲线
│   │   └── ThermometerStatusViews.swift # 状态与等待广播提示
│   └── MenuBar/
│       ├── AboutModal.swift            # 关于 MiBar 弹窗
│       └── MenuBarWindowSizing.swift   # 自适应窗口尺寸与毛玻璃适配
└── Utilities/
    └── DataExtensions.swift            # Hex、Data 与 IPv4 校验扩展
MiBarWidget/                            # WidgetKit 扩展（小组件视图、时间线与切换台灯 Intent）
Shared/
└── WidgetShared.swift                  # 主应用与小组件共享的快照 / 命令模型与偏好域读写
MiBar/Localizable.xcstrings             # 简体中文（源语言）与 English 字符串目录
```

---

## 💻 编译与开发

### 环境要求

- **macOS**：macOS 26.0 (Tahoe) 及以上
- **Xcode**：Xcode 26.0+（Swift 6 工具链，项目使用 Swift 5 language mode / MainActor 默认隔离）
- **Swift**：Swift 5 language mode（Xcode 26+ Swift 6 toolchain）

### 构建步骤

```bash
# 克隆仓库
git clone https://github.com/seymer/MiBar.git
cd MiBar

# 使用 Xcode 打开工程
open MiBar.xcodeproj
```

在 Xcode 中选择 `My Mac` 作为目标平台，按下 `Cmd + R` 即可构建并运行。也可运行 `./scripts/setup-dev-signing.sh` 一键创建并信任下方的本地调试证书，运行 `./scripts/run-tests.sh` 执行核心逻辑测试（当前 463 项）。

命令行完整构建（含小组件扩展）可执行：

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild \
  -project MiBar.xcodeproj -scheme MiBar -configuration Debug \
  -destination 'platform=macOS' -derivedDataPath /tmp/mibar_dd \
  OTHER_SWIFT_FLAGS='$(inherited) -disable-sandbox' build
```

> 若命令行构建出现 `ObservationMacros ... malformed response` / `sandbox-exec: Operation not permitted`，是 Swift 宏插件在沙盒外无法启动所致，`-disable-sandbox` 用于绕过该环境限制。

> 本地调试构建使用自签名证书 `MiBar Local Dev` 签名（`CODE_SIGN_IDENTITY = "MiBar Local Dev"`，Manual，无 Team）。Token 与 BindKey 已改存应用沙盒本地偏好、不再访问系统钥匙串，因此无论是本地调试还是无公证 ad-hoc 发布包，升级或重装都不会再触发钥匙串密码弹窗；该证书仅用于保持本地调试签名稳定。
>
> 首次在另一台机器上构建前，需先在「钥匙串访问 → 证书助理 → 创建证书」创建一张名称为 `MiBar Local Dev` 的代码签名证书（自签名根证书、代码签名类型、有效期建议 3650 天），并在证书的「信任」设置中把「代码签名」设为「始终信任」；也可以用命令行创建：
>
> ```bash
> openssl req -x509 -newkey rsa:2048 -nodes -keyout key.pem -out cert.pem -days 3650 \
>   -subj "/CN=MiBar Local Dev/O=MiBar Local Development" \
>   -addext "keyUsage=critical,digitalSignature" \
>   -addext "extendedKeyUsage=critical,codeSigning" \
>   -addext "basicConstraints=critical,CA:FALSE"
> openssl pkcs12 -export -inkey key.pem -in cert.pem -out cert.p12 -passout pass:mibar-local -name "MiBar Local Dev"
> security import cert.p12 -k ~/Library/Keychains/login.keychain-db -P mibar-local -T /usr/bin/codesign
> security add-trusted-cert -r trustRoot -p codeSign -k ~/Library/Keychains/login.keychain-db cert.pem
> ```
>
> 首次运行 macOS 会请求蓝牙权限，请点击「允许」；若系统仍询问是否允许访问钥匙串（仅旧版本会触发），可拒绝或输入一次登录密码；新版本已不再读写系统钥匙串。

### 温湿度计等待广播说明

米家温湿度计通过低功耗蓝牙（BLE）广播上报数据，通常每 2–5 分钟一次，且温度、湿度、电量可能拆分在相邻广播包中。MiBar 会启动全局 BLE 扫描并在回调中筛选 `0xFE95` 米家广播、合并分包读数，并在启动时恢复历史缓存。若仍显示等待状态，请查看界面中的蓝牙状态提示（如未授权蓝牙、蓝牙已关闭）或点击「重新扫描」排查。

### 打包与公证

项目提供了全自动的编译、Hardened Runtime 签名、DMG/ZIP 制作与 Apple 公证脚本：

```bash
# 1. 仅本地打包（跳过公证）
./scripts/package.sh --skip-notarize

# 2. 完整签名、打包并提交 Apple 官方公证（使用保存在 Keychain 的凭据 Profile）
./scripts/package.sh --profile "your-notary-profile"

# 3. 指定输出格式（dmg / zip / all）
./scripts/package.sh --format dmg --skip-notarize
```

打包产物将自动输出至 `./dist` 目录，命名遵循 `<AppName>-<Version>.<ext>`（如 `MiBar-1.0.dmg`、`MiBar-1.0.zip`），并生成对应的 `.sha256` 校验文件。

### 发布流程

- 版本号来自 `MiBar.xcodeproj` 的 `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION`。
- 一键发布（检查工作区与标签、跑测试、打包、生成 appcast、创建 GitHub Release）：`./scripts/release.sh`（支持 `--dry-run`、`--skip-notarize` 等）。
- **无 Apple Developer 账号/无公证发布**：`./scripts/release-local.sh`（默认 ad-hoc 签名、跳过公证，自动在 Release notes 附加未公证首次打开说明；支持 `--identity`、`--dry-run`、`--skip-tests`、`--no-appcast`、`--notes-file`）。
- 发布说明、CI 工作流、Sparkle 更新源（需正式 Developer ID）与 Homebrew Cask 模板见 [docs/RELEASE.md](docs/RELEASE.md)。

---

## ❓ 常见问题与支持

- **为什么只支持局域网控制，不做云端回退？** 云端控制存在账号风控和额外隐私暴露风险；MiBar 仅在扫码登录阶段访问小米云获取设备列表与 Token，日常控制全部走局域网 miIO。
- **台灯显示连接失败？** 请确认 Mac 与台灯处于同一局域网、路由器未开启 AP 隔离，且允许 UDP 54321 通信；设备 IP 变化后可在「设置 → 台灯与分组 → 编辑台灯」中点击「IP 自动发现」、重新扫码或手动更新 IP。
- **如何切换界面语言或深浅色外观？** 打开设置窗口（`⌘,`）：语言在「通用」页（跟随系统 / 简体中文 / English，手动切换后重启 MiBar 生效）；外观在「菜单栏与外观」页（跟随系统 / 浅色 / 深色，立即生效）。
- **旧版本的单灯配置会丢失吗？** 不会。首次启动新版本时会自动把原有单灯配置迁移为默认台灯并加入「全部台灯」分组；Token 保存在本机应用沙盒存储中，迁移完成后旧配置键会清理。
- **扫码后找不到设备？** 请确认设备已在米家 App 中绑定且支持上表中的型号；温湿度计需要至少完成一次米家绑定并开启蓝牙广播。
- **温湿度计一直显示等待？** 米家温湿度计通过 BLE 广播上报，通常每 2–5 分钟一次，温度/湿度/电量可能拆分在相邻广播包中；请确认蓝牙已授权并保持开启。
- **打开应用反复要求输入钥匙串密码？** 新版本已把 Token / BindKey 改存本机应用沙盒偏好，不再访问系统钥匙串；若仍弹窗，通常是旧版本进程尚未退出，请先退出所有 MiBar 实例（包括 Xcode 调试实例）再只启动一个最新版本。旧版遗留的钥匙串条目不会再被访问，可忽略或手动在「钥匙串访问」中删除。
- **型号专属设置显示「未读取到…」或写入失败？** 该属性可能不被当前固件支持或读取超时，可点击提示右侧「重试」或页头刷新按钮；`lamp22` vendor 属性与 `lamp38` 设备端动作的语义因固件版本而异，写入被拒绝时会自动回滚并显示错误码。
- **添加了非内置灯具型号，提示「部分功能不可用」？** 说明未能从 miot-spec.org 获取该型号规格（无网络、型号未收录或非标准灯具），此时回退为基础 light 服务（siid 2 / piid 1-3），仍可开关、调亮度与色温；联网后可在「设置 → 台灯与分组 → 编辑台灯」点击「重试」重新解析。
- **延时关灯快结束时没有收到通知？** 首次预约延时提醒时系统会请求通知权限，请在「系统设置 → 通知 → MiBar」中允许通知；剩余不足 1 分钟或已取消/提前关灯时不会发送提醒。
- **使用统计和实际用电时长有偏差？** 统计基于后台约 5 秒一次的状态采样估算，仅记录 MiBar 运行期间且连续采样间隔不超过 15 秒的开灯时段，属于近似值，仅供参考。
- **温湿度历史导出失败？** 导出使用系统保存面板，需要选择有写入权限的目录（如「下载」或「桌面」）；CSV 带 UTF-8 BOM，可直接用 Excel 打开。
- **下载后提示「无法验证开发者」？** 无 Apple Developer 账号的版本未经过公证：请在「应用程序」中右键 MiBar → 打开，或执行 `xattr -dr com.apple.quarantine /Applications/MiBar.app`。
- **问题反馈与支持**：欢迎在 [GitHub Issues](https://github.com/seymer/MiBar/issues) 提交问题、型号适配请求或功能建议；更多配对与协议说明见 [官方主页](https://seymer.github.io/MiBar/)。

---

## 🌐 官方网站

欢迎访问 MiBar 官方主页：**[https://seymer.github.io/MiBar/](https://seymer.github.io/MiBar/)**

- 💡 **在线功能特性演示**：直观了解 UI 设计、滑动微调动效、官方灯光模式与延时关灯。
- 📖 **配对与常见问题（FAQ）**：详细的扫码配对排查指引与 miIO 协议说明。
- 📦 **快速下载**：一键获取适用于 macOS 的最新 DMG 安装镜像。

---

## ❤️ 支持项目

如果 **MiBar** 改善了你的桌面灯光体验，欢迎给项目点个 ⭐️ Star，也可以通过下方赞赏码请我喝罐可乐，你的支持是我持续维护和迭代的动力！

<p align="center">
  <img src="assets/sponsor.jpg" alt="赞赏码" width="240" />
</p>

---

## 📜 许可证

本项目采用 [MIT License](LICENSE) 开源许可证，仅用于学习和技术交流。
