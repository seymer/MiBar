# MiBar 全面复审报告（2026-12-23，第二轮）

覆盖：工程配置、测试与静态分析、发布与 CI 链路、安全与钥匙串、云端登录与 miIO/BLE、状态与并发、2.2.0/2.2.1 新增功能（应用品牌图标、圆罩台灯样式、`⌘,` 菜单替换、温湿度默认关闭与缓存兜底）、本地化、官网/文档一致性与本机运行环境。只读审计：未修改产品代码，未结束用户进程，未改动 GitHub 状态；仅新增本报告。

## 0. 审计基线与实测结果

- 代码基线：`main` = `origin/main` = `7871149`（`chore: 更新 Homebrew Cask 至 2.2.1`）；远端 tag `v2.2.1` 指向 `5e82de1`，`v2.2.0` 指向 `f849ed6`。
- 工具链：本机 Xcode 27.2（27B52）、macOS 27.3（26C62）；`objectVersion = 77`（保持与 Xcode 26.6 兼容）。
- 产品版本：`2.2.1 (6)`；Homebrew Cask 为 `2.2.1` 且 SHA256 与 DMG 实际一致。

| 验证项 | 实测结果 |
| :-- | :-- |
| 核心逻辑测试 | `./scripts/run-tests.sh`：**439 passed / 0 failed** |
| 干净 Debug 构建 | `xcodebuild clean build`（独立 derivedData，Xcode 27.2）：**BUILD SUCCEEDED**，0 warning / 0 error |
| 静态分析 | `xcodebuild analyze`（独立 derivedData）：**ANALYZE SUCCEEDED**，0 warning / 0 error |
| 脚本语法 | `bash -n scripts/*.sh` 全部通过 |
| 本地化（HEAD） | `MiBar/Localizable.xcstrings` **661 键 = 580 活跃 + 81 `stale`**，661 键均含 `en` 与 `zh-Hans`，占位符集合一致；Widget 17 键无缺失 |
| 本地化（构建后工作区） | Xcode 构建把 `""` 空键重新提取出来（无英文翻译）并去掉 `设置…` 的 `stale` 标记 → 662 键（80 stale），工作区出现未提交改动 `M MiBar/Localizable.xcstrings`（审计开始前即处于此脏状态，本次构建未扩大 diff） |
| GitHub CI（`CI` workflow） | **历史成功次数为 0**（`gh run list --workflow CI --status success` 为空）；最新 `7871149` 的 run `51353169113` 失败：2 个 job 均排队 15 分钟后取消、`0` 个 step 执行；注解为 `The job was not acquired by Runner of type hosted even after multiple attempts` / `Due to capacity constraints, jobs targeting macOS arm64 runners may experience longer queue times.` |
| Release Check | `v2.2.1` 的 run `51353127753` 失败（job 排队满 15 分钟、0 step，job conclusion=`cancelled`）；`v2.2.0` 的 run `51351041882` 在排队约 5 分钟后抢到 runner，9 个 step 全部成功 |
| GitHub Pages | 最近一次 `Deploy Website`（run `51352961302`）成功，线上站点为 2.2.1 |
| 签名与打包产物 | `build/export/MiBar.app` 为 ad-hoc + hardened runtime 签名，`codesign --verify --deep --strict` 通过；dist 下 sha256 校验文件可通过 `shasum -a 256 -c` 验证，远端 Release 资产与 SHA 一致 |
| 敏感信息与仓库密钥 | 无已提交的私钥/证书；Token/BindKey 不写入 plist、小组件快照或 iCloud 偏好同步键 |

总体判断：本机构建/静态分析/纯逻辑测试均干净通过，上一轮 H1（工程格式）、H2（QR 轮询 `break` 作用域）、H4（`extrastu` 仓库链接）与右键死代码清理确已修复；但存在 **3 个高优先级问题**：钥匙串读取失败会被当成“未配置”并在保存时永久删掉真 Token、Token 写入失败/旧版迁移仍会丢密钥、GitHub CI 门禁完全未生效且发布不等 CI/Release Check。此外有 **9 个中优先级**问题（延时关灯与通知竞态、温湿度 BindKey 保存与缓存兜底交互、小组件“主设备名+副机值”、主线程 `synchronize()`、公证 DMG staple 顺序错误、本地化空键阻断再次发布、`DEVELOPER_DIR` 被误拦、`⌘R` 文档/界面宣称支持但无效、多实例并存无防护）。本轮还实测发现本机同时运行了 3 个 MiBar 进程（含旧二进制内存镜像），极可能是近期“开关不管用/设置页不对”的直接诱因。

### 交互验证说明（诚实边界）

- 尝试用 AppleScript/System Events 做真实点击时，系统返回 `-25211`（`osascript is not allowed assistive access`）；`screencapture` 返回 `could not create image from display`（无屏幕录制权限）；Computer Use MCP 调用超时（90 秒无响应）。
- 隔离启动了 bundle id 为 `com.lujinping.MiBar.Audit` 的临时 ad-hoc 副本（非沙盒、独立偏好），进程在主事件循环存活，但在当前启动上下文下未在窗口列表中生成可见状态栏窗口；已通过 `sample` 确认非死锁，并在测试后清理进程与偏好。
- 因此本轮**没有宣称**完成鼠标点击级别的 UI 走查；交互结论来自代码路径核对与 `CGWindowListCopyWindowInfo` 窗口列表实证。`⌘,` 打开自定义设置窗口（替换 `.appSettings` 命令）在代码与菜单结构上成立，但建议人工实机再按一次确认。

## 1. 高优先级问题

### H1 钥匙串读取失败被当成“无 Token”：改名称/保存配置会永久删掉钥匙串里的真 Token 🔴

- 位置：`MiBar/Services/Storage/KeychainStore.swift:134,146`（`kSecAttrAccessibleWhenUnlocked`）、`:178`（`if let token = try? readKeychainToken(...)`）、`:290`（BindKey 同样 `try?`）；`MiBar/Store/LampManager.swift:91`（`token: LocalConfigStore.readToken(for:) ?? ""`）、`:105-115`（`handlePersist`）；`MiBar/Store/LightStore.swift:122-130`（`updateName` → `persistConfiguration`）、`:168-170`（`isConfigured` 要求 token 合法）、`:214-244`。
- 证据链：
  1. 钥匙串读取失败（如锁屏/未解锁时自启动返回 `errSecInteractionNotAllowed`、访问被拒或钥匙串暂时不可用）被 `try?` 吞成 `nil`；没有旧明文 fallback 时返回 `nil`。
  2. `LampManager.init` 用 `token=""` 构造 `LightStore`；因为 `isConfigured` 依赖 token 格式合法，台灯会表现为**未配置/无法连接**，UI 没有任何“钥匙串读取失败”提示。
  3. 用户此时只要改一下名称（`updateName`）或点保存，`persistConfiguration()` 就把内存里的 `tokenHex=""` 交给 `handlePersist`；由于 `isValidToken("") == false`，`handlePersist` 走 `else` 分支执行 `LocalConfigStore.deleteToken(for: config.id)`，把钥匙串里原本完好的真 Token **永久删除**。
  4. 温湿度 BindKey 同样用 `try?` 读取，但只在非空时回填内存（不会直接删钥匙串），风险主要落在台灯 Token。
- 影响：密钥永久性丢失，需要重新扫码/重新获取 Token；在切换签名证书（如本地开发证书与无公证 ad-hoc 包切换导致钥匙串 ACL 授权被拒）时特别容易触发，很可能与用户近期体验异常有关。
- 建议：区分 `errSecItemNotFound`（真不存在）与其他读取错误（读取失败时返回状态并记录 `StorageWarning`）；`LightStore` 标记 `tokenLoadFailed` 并在 UI 显示“钥匙串读取失败，解锁/授权后重试”；`handlePersist` 只有在用户显式清空 Token（`clearConfiguration` 或用户输入空 Token 确认）时才允许调用 `deleteToken`，禁止用“未加载出来的空内存值”删键。

### H2 Token 写入失败路径仍可能“假成功”或永久丢密钥（上轮 H3 未修全）🔴

- 位置：`MiBar/Store/LampManager.swift:73-78,105-116,203-208`；`MiBar/Store/LightStore.swift:200-210,265-280`；`MiBar/Services/Storage/KeychainStore.swift:240-248`；`MiBar/Views/Configuration/LampsSettingsView.swift` 保存入口。
- 证据：
  1. **编辑 Token 假成功**：`LightStore.saveConfiguration()` 先执行 `applyConfiguration`（立即把新 `host/tokenHex` 写进内存并调用 `persistConfiguration()`），随后 `await refresh(silent: true)` 并按局域网 `isConnected` 返回成功。`LampManager.handlePersist` 第 112 行忽略 `saveToken(...)` 的 `Bool` 返回值，依然 `persistCollection()` 保存骨架。钥匙串写入失败时：界面显示保存成功且当前局域网连接正常，重启后 Token 消失。
  2. **旧单灯迁移先删旧钥匙串**：旧版升级走到 `LampManager.init:74-77` 时，`LocalConfigStore.saveToken(legacyToken, for: lamp.id)` 返回值未检查就执行 `deleteLegacyDeviceConfig()`；后者（`KeychainStore.swift:245`）同时删除旧 `device-token` 钥匙串项与 UserDefaults。如果新 `device-token.<uuid>` 写入失败（`saveKeychainToken` 返回 false 且不写明文），旧明文和新钥匙串项都没保住，**Token 直接彻底丢失**。且迁移后 `init` 第 91 行只按新 ID 重读钥匙串，内存里刚读到的 `legacyToken` 也丢了。
  3. **云端同 IP 未配置草稿误报“已添加”**：`addLampFromCloud` 第 204 行按 `$0.host == host` 查找（不像 `addLamp:170` 那样要求 `isConfigured`）。若本地存在同 IP 但未配置成功的草稿，云端导入点“添加”会直接提示“已添加 xxx”并选中旧灯，不写入新 Token。
- 建议：`handlePersist` 改为返回 `Bool`（钥匙串写入成功后才提交 `collection` 与内存 token，或失败时回滚内存）；迁移必须先确认新 key 写入成功再清理旧键；`addLampFromCloud` 的重复判断补齐 `isConfigured`（未配置草稿应更新 Token 或走 `addLamp` 合并逻辑）。

### H3 GitHub CI 门禁完全失效（0 次成功），发布流程不依赖 CI 或 Release Check 结果 🔴

- 位置：`.github/workflows/ci.yml:11-13,16-18,53-54`；`.github/workflows/release.yml:16-49`；`scripts/release-local.sh:180-205`。
- 证据：
  - GitHub API 查询 `CI` workflow `status=success` 的 `total_count = 0`。main 最近的 CI run 结果依次为 failure（15m2s）、cancelled（1m/9m/1m24s，被后续 push 通过 concurrency 抢占）、failure（15m3s，`7871149` 仅改 Cask 的 push 在 60 秒取消前一个 CI 后又排不到 runner）。
  - `51353169113` 与 `51353127753`（`v2.2.1` Release Check）两个 job 都在排队恰好 15 分钟（约 14:13:55Z → 14:28:56Z / 14:29:07Z）后取消、0 个 step 执行，注解为 macOS arm64 runner 容量不足；job conclusion 为 `cancelled`，workflow run conclusion 显示为 `failure`。
  - `ci.yml` 每次 push 同时申请 **2 台**稀缺 `macos-26` 机器（`build-and-test` 与 `package-dry-run` 重复编译），`cancel-in-progress: true` 且不过滤 `docs/`、`website/`、`packaging/*.rb`，连续提交文档/Cask 会不断杀掉排队单。对比单 job 的 `v2.2.0` Release Check（51351041882）排队 5 分钟后拿到了机器并通过全部 9 个 step。
  - `release-local.sh` 直接用 `gh release create` 创建 tag 并立即公开 Release，**不等也不检查** `CI` 或 `Release Check`；`v2.2.1` 在其 `Release Check` 失败（0 个 step）的情况下已正式发布。而 `Release Check`（`release.yml:41-49`）本身也只跑核心测试和无签名 Release build，不校验已上传的 DMG/ZIP/SHA 或 Cask。
  - 官网 `website/changelog.html:224` 写有“恢复 CI 与 Release Check 构建”，与实际 `CI` 0 次成功不符。
- 建议：把 `package-dry-run` 改为 `needs: build-and-test` 顺序执行（同一次 push 只占 1 台 macOS 机器）；main 分支 `cancel-in-progress: false`（PR 可保留 true）；给 `ci.yml` 加 `paths-ignore: ['docs/**', 'website/**', 'packaging/**', '**.md']`；给 jobs 设合理 `timeout-minutes`；文档/官网措辞改为“Release Check 单任务曾验证通过，CI 受 runner 容量限制未稳定跑绿”。若要把 Release Check 当门禁，应改为本地发布前拉取 GitHub check 状态或 CI 构建产物发布，并为已发布 Release 增加资产下载校验任务。

## 2. 中优先级问题

### M1 延时关灯并发覆盖与通知预约/取消竞态 🟠

- 位置：`MiBar/Store/LightStore.swift:905-949`；`MiBar/Services/MiIO/MiIOClient.swift:386-387`；`MiBar/Services/Notifications/LightNotificationCenter.swift:13,26-62,90-106`；`MiBar/Views/Common/LightDelayOffRow.swift:25,49`（视图入口各自起 Task）。
- 证据：
  - **设备端竞态**：`setDelayOff` / `cancelDelayOff` 只在 `await` 返回后用 `revision == delayRevision` 拦截本地状态赋值，但设备端写入已经发出。开启（revision 1）后立即取消（revision 2），若取消先完成、旧的开启（多参数分步写入）后到达设备，灯端被重新设上定时，本地却因版本不符保持 `delayEnabled=false` → **界面显示无延时，灯到点却自动熄灭**。开启操作内部时长与开关分步写入，actor 可重入进一步放大交错窗口。
  - **取消后补发通知**：`scheduleDelayOffReminder` 先同步 `cancelDelayOffReminder()`，然后启动一个未保存句柄的 `Task` 等待 `ensureAuthorization()`。若用户首次预约时卡在系统权限弹窗，随后关闭灯/取消延时，`cancelDelayOffReminder` 只能删 pending 请求，撤不掉这个还在等授权的 Task；权限一旦通过，`center.add(request)` 会把提醒重新加回来。
  - **多灯共用同一通知 ID**：所有灯共用 `delayOffReminderIdentifier`。灯 B 预约/取消会直接删掉灯 A 的待发通知，而灯 A 的 `scheduledDelayReminderRemain` 未变，不会自动补约，剩余 ≤1 分钟时提醒永久丢失。
- 建议：每灯串行化延时指令链（取消后在途结果也要清理/复核设备状态，两步之间检查取消与版本）；通知 ID 带 `lampID`；为通知预约保存 Task 与代数（generation），`cancel` 时同步 cancel 并在每个 `await` 后与 `center.add` 后复核状态清理请求。

### M2 温湿度 BindKey 保存非原子、清空不生效，且 2.2.1 的缓存兜底链路放大了误保存触发面 🟠

- 位置：`MiBar/Store/ThermometerStore.swift:324-371,385-392`；`MiBar/Views/Configuration/ThermometerDetailView.swift:25-27,255-266`；`MiBar/Services/Storage/KeychainStore.swift:310-327,344-369,495-507`；`MiBar/Views/LightMenuView.swift:701-716`。
- 证据：
  1. **保存允许空 BindKey**：`isDraftValid`（`ThermometerDetailView:25-27`）和 `saveDraftConfiguration`（`ThermometerStore:324-329`）只校验 MAC 12 位，不校验 BindKey 非空或 32 位 hex。`saveThermometerBindKey`（`KeychainStore:313`）也只查非空，非空短 key 会覆盖掉钥匙串里原本正确的 BindKey。
  2. **清空不生效但当前会话内存被清空**：`persistThermometerBindKeys`（`KeychainStore:349`）跳过空 key（不删除旧钥匙串条目），`saveThermometerConfig` 仍写入无密钥骨架并返回 `true` → UI 提示保存成功；但当前内存里 `device.bindKey` 已被置为 `""`（BLE 配置过滤无效 key，重启前无法解密广播），下次启动 `hydrateThermometerBindKeys` 又把旧钥匙串 BindKey 填回来（“怎么清都清不掉”）。修改 MAC（`:337`）时也不删除旧 MAC 的钥匙串 BindKey（产生孤儿密钥）。
  3. **非原子写入**：`ThermometerStore:360-367` 先改 `configuration`、下发 BLE 并写 plist，再判断 `persisted`；部分 BindKey 写失败时 UI 显示失败但内存/BLE 已应用，重启后新加设备缺 BindKey。
  4. **2.2.1 缓存兜底与之衔接后的具体触发链**：2.2.1 起即使钥匙串 BindKey 读取失败（如换签名构建），只要 MAC 12 位就从历史恢复读数；`LightMenuView.thermometerDevice` 不再过滤 `isValid`，面板会显示这张温湿度卡。用户点卡片 → `beginEditing(device:)` 把空 `bindKey` 放进 `draftBindKey` → 详情页点「保存」（比如只想改名称）→ 保存返回成功，当前会话 BindKey 被清空且不会再解密实时数据（重启后虽恢复旧 key，但若钥匙串原本就读不到则依旧为空）。
- 建议：BindKey 非空时强制 32 位 hex 校验；编辑未提供新 key 且 `draftBindKey` 为空时保留原 BindKey（或用原 keychain 值填充，不要覆盖成空）；只有用户显式选择“删除密钥”才调 `deleteThermometerBindKey`；先在临时字典完成全部钥匙串写入，全部成功后再提交内存/plist/BLE；MAC 变更时清理旧 MAC 的 keychain account；对 BindKey 为空的设备卡片，详情页提示“密钥未加载/需重新填写”。

### M3 温湿度标量 `reading` 可能落入副机数据，小组件显示“主设备名 + 副机数值” 🟠

- 位置：`MiBar/Store/ThermometerStore.swift:81-83,101-103`；`MiBar/Services/Widget/WidgetBridge.swift:44-59`；`MiBar/App/MiBarApp.swift:285`。
- 证据：`restoreCachedReadingIfNeeded` 和实时回调都有 `... || self.reading == nil`：当主设备暂无读数/无缓存而副设备先广播或有缓存时，标量 `reading` 会被副设备数据占据并保持到主设备下次广播。`WidgetBridge.updateSnapshot` 第 45 行取 `reading` 作为温度湿度值，第 56 行名称却取 `primary?.name` → 小组件展示“A 温湿度计名字 + B 的温湿度值”。菜单栏摘要同样直接显示该 `reading`，用户会以为是主设备的值。
- 已排除的部分：手动 `setPrimaryDevice` 会重算 `reading = readings[clean]`（`:280`）；删除主设备且有其他设备时会调用 `setPrimaryDevice`（`:295`），因此删主路径本身会刷新标量。
- 建议：菜单栏、小组件与 `reading` 统一从 `primaryDevice.normalizedMAC` 派生（`primaryDevice.flatMap { readings[$0.normalizedMAC] }`），不要把非主设备写入主读数标量；若设计上允许“无读数时临时显示副机”，则小组件名称也必须同步用该读数所属设备名并标明来源。

### M4 小组件快照在主线程同步 `defaults.synchronize()`，且观察粒度过粗 🟠

- 位置：`Shared/WidgetShared.swift:171-175`（`:180,187` 同类）；`MiBar/App/MiBarApp.swift:133,138-141,155-156`；`MiBar/Services/Widget/WidgetBridge.swift:41-69`。
- 证据：`WidgetBridge.updateSnapshot` 在 `observeStatusItem` 的 tracking 闭包中直接调用（主线程）；虽然 `scheduleTimelineReload` 有 300ms 防抖，但 `saveSnapshot` 本身没防抖，`hasSameContent` 一旦变化就同步 `defaults.set` + `defaults.synchronize()`（强制刷盘）。`observeStatusItem` 读取 `store.state.brightness` 等 `state` 字段，而 `state` 是结构体（读其字段即观察整个 `state`），拖动亮度滑块或每次后台整灯刷新都会触发快照写入；`focus.remainingSeconds` 每秒变化也会触发一次全量 tracking 闭包与 `applyPopoverAppearance()`（每秒给 popover `view.appearance` 赋值）。小组件实际显示的灯开关/亮度在拖动期间反复写盘，纯属浪费。
- 补充：`updateStatusButton` 末尾（`:326-328`）每次执行都 `DispatchQueue.main.async { repositionPopoverIfNeeded() }`，倒计时每秒一次也会触发弹窗重定位计算。
- 建议：`saveSnapshot` 移除强制 `synchronize()`（或改为节流异步写盘，仅命令队列保留必要的落盘语义）；`WidgetBridge.updateSnapshot` 做 0.5–1s 节流；`observeStatusItem` 改订 `focus.remainingMinutes` 而不是 `remainingSeconds`（显示文案只用分钟），`applyPopoverAppearance` 仅在偏好/系统外观实际变化时重设；`repositionPopoverIfNeeded` 仅在按钮宽度/文字实际变化时调度。

### M5 `package.sh` 公证路径 DMG 未送审却 staple，公证发布必失败；回退逻辑会静默降级 🟠

- 位置：`scripts/package.sh:318-358`。
- 证据：公证只把 App 的 zip（`:333-339`）提交给 `notarytool`，并在 `:342` 对 App `stapler staple`；DMG 在 `:351` 才用已装订 App 新建，期间从未提交给 Apple 公证；但 `:352-357` 对 DMG 执行 `xcrun stapler staple`，DMG 本身没有公证 ticket，stapler 查不到记录报错并 `exit 1`，导致 `--format all` 下 DMG/ZIP 都产不出来。另 `:345` 用 `spctl -a ... || true` 吞掉 Gatekeeper 验证失败。
- 降级风险：缺少 Developer ID 证书或 `KEYCHAIN_PROFILE` 时（`:318-328`）只 `warn` 并静默改 `SKIP_NOTARIZE=true`；若 `release.sh` 用户没留意输出，会发出未公证包；`release-local.sh` 在自定义 `--notes-file` 分支（`:196` 附近）也不会附加未公证提示（与 `docs/RELEASE.md:96` 的承诺不符）。
- 影响：当前 v2.1–2.2.1 走的是 `--skip-notarize` 无公证链路，不受影响；但如果以后开通付费开发者账号走 `release.sh` 默认公证发布，会在 DMG 阶段直接失败或降级。
- 建议：改为生成并签名 DMG 后提交 **DMG**（或 App zip 与 DMG 各自提交）公证，等公证通过后 `stapler staple` DMG 与 App，最后生成 ZIP；去掉 `spctl` 的 `|| true`；默认公证模式下缺少凭据应在脚本开头预检失败而不是静默跳过；所有实际未公证的发布一律强制追加未公证说明（包括自定义 notes）。

### M6 `Toggle("", ...)` 让 Xcode 每次构建改写 String Catalog，污染工作区并阻断下一次发布 🟠

- 位置：`MiBar/Views/Configuration/MenuBarPreferencesView.swift:127,172,192,234`；`MiBar/Views/Configuration/LightCapabilitiesView.swift:228,320,345,388`；`MiBar/Views/LightMenuView.swift:831`；`scripts/release-local.sh:80`、`scripts/release.sh:80`。
- 证据：
  - 共 9 处 `Toggle("", isOn: ...).labelsHidden()`。Xcode 的本地化字符串提取器把字面量 `""` 当作 `LocalizedStringKey` 提取进 `MiBar/Localizable.xcstrings`。即便源码里删掉该键，**每次构建都会重新生成 `""`**。此外 `MiBarApp.swift:19` 新增了 `String(localized: "设置…")`，构建会把 `设置…` 的 `extractionState: stale` 标记抹掉。
  - 实测：HEAD 中 `Localizable.xcstrings` 为 661 键（81 个 `stale`、580 活跃）；构建后工作区变成 662 键（多出无英文的空键 `""`，`设置…` 的 stale 标记被移除使 stale 降到 80），`git status` 出现 `M MiBar/Localizable.xcstrings`。这个脏改动在审计开始时就已存在，是 2.2.1 发布构建留下的，不是审计新增。
  - 两个发布脚本在构建前都检查 `git status --porcelain --untracked-files=no` 非空即退出。因此构建一次后，下一次运行 `release-local.sh` / `release.sh` 必然预检失败。
  - 无障碍附带问题：上述 9 处 Toggle 里有 8 处（除 `LightMenuView:837` 外）只有 `.labelsHidden()` 而没有 `.accessibilityLabel`，VoiceOver 会读出无名开关。
- 建议：把这 9 处改为 `Toggle(isOn: ...) { EmptyView() }`（或传入对应功能的真实本地化标题再 `.labelsHidden()`），并为设置页 8 处开关补 `.accessibilityLabel`；删除 xcstrings 里的空键与无用 `stale` 键后重新构建验证 `git diff` 为零；发布脚本也可在临时 worktree 中打包以彻底隔离构建副作用。

### M7 `package.sh` 忽略 `DEVELOPER_DIR` 强查 `xcode-select -p`，本机默认路径跑不通无公证发布脚本 🟠

- 位置：`scripts/package.sh:97-103`。
- 证据：`if ! command -v xcodebuild || [[ "$(xcode-select -p)" == *CommandLineTools* ]]` 硬查全局 `xcode-select`，不检查 `DEVELOPER_DIR` 是否已经指向完整 Xcode。本机全局 `xcode-select` 指向 `/Library/Developer/CommandLineTools`，因此直接运行 `./scripts/release-local.sh` 在打包阶段立即退出，报“当前 xcode-select 指向 CommandLineTools”（2.2.0、2.2.1 本地发布时是在临时 PATH 中放置返回 Xcode 路径的 `xcode-select` shim 并设置 `DEVELOPER_DIR` 才完成的）。`run-tests.sh` 用 `xcrun` 尊重 `DEVELOPER_DIR`，与 `package.sh` 行为不一致。
- 影响：在同样环境（不 sudo 改全局 `xcode-select`）下重跑发布脚本或 README 中的 `package.sh` 命令会直接失败。
- 建议：优先检查 `${DEVELOPER_DIR:-$(xcode-select -p)}` 下是否存在完整 `Xcode.app` / `xcodebuild`（如 `"$(xcode-select -p)"` 非 CLT 或 `DEVELOPER_DIR` 指向 `.app/Contents/Developer` 即通过）；文档补充无 `sudo` 权限时用 `DEVELOPER_DIR` 的说明。

### M8 设置页、README 与需求文档宣称面板支持 `⌘R` 刷新，实际按键无任何处理 🟠

- 位置：`MiBar/Views/Settings/GeneralSettingsView.swift:139`（`shortcutLine("⌘R", "刷新当前台灯状态")`）；`README.md:52,140`；`docs/REQUIREMENTS.md:86`；`MiBar/App/MiBarApp.swift:425-426`；`MiBar/Views/LightMenuView.swift`。
- 证据：`AppDelegate.handleKeyDown` 第 426 行对包含 `.command` 修饰键的所有按键直接 `return event` 放行给菜单系统；工程内没有任何菜单项注册 `⌘R`（没有 `.keyboardShortcut("r")` 或菜单 keyEquivalent），`LightMenuView` 也没有 `onKeyPress` 处理 `r`。因此在面板按 `⌘R` 不会发生刷新。同页列出的 `⌘,` 已通过 `MiBarApp.swift:18-23` 的菜单替换实现（代码路径正确，本轮因辅助功能权限限制未做实机按键回放）。
- 建议：在主菜单（如 `.appSettings` 附近新增 `CommandGroup` 或 `.commands`）加一个绑定 `.keyboardShortcut("r", modifiers: .command)` 的“刷新当前台灯”按钮（调用 `SettingsWindowController`/`manager.selectedLamp?.refresh(silent: true)`），或若决定不支持则删掉设置页 `⌘R` 行与文档宣称。

### M9 多实例并存无防护；本机当前同时运行 3 个 MiBar 进程（含旧代码内存镜像）🟠

- 代码位置：`MiBar/App/MiBarApp.swift:54-101`（`applicationDidFinishLaunching` 无单实例互斥检查）。
- 本机实证（`ps` 与 `CGWindowListCopyWindowInfo`，审计未结束任何用户进程）：
  - PID `78999`：08:48:09 启动，路径为 Xcode DerivedData 的 `Debug/MiBar.app`；该二进制文件在 09:14:31 被重新编译覆盖，因此 **78999 仍在跑覆盖前的旧内存镜像**；窗口列表中有它持有的 `890×845` 离屏窗口、`900×450` 窗口等。
  - PID `84004`：09:14:32 启动，同一个 DerivedData `Debug/MiBar.app`（2.2.1 Debug 新镜像）；持有**当前在屏**的 `890×845` 窗口（位于 `(93,136)`）以及 layer 25 弹窗窗口。
  - PID `85782`：09:23:05 启动，`/Applications/MiBar.app`（2.2.1 正式包）。
- 影响：三个进程共享 bundle id `com.lujinping.MiBar`、同一份 `UserDefaults`、同一组钥匙串条目，同时连同一台灯、各有一个菜单栏图标与各自的全局快捷键/弹窗/设置窗口；全局快捷键 `⌥⌘L` 只有一个能注册成功。用户在多个菜单栏图标、设置窗口和弹窗之间操作时，很容易“在这个窗口改开关，另一个实例的界面没变”或“按了快捷键操作的是另一个实例的灯状态”。这与近期用户感知到的“开关不管用/打开的不是预期设置页/温湿度没变化”高度吻合。
- 建议：
  1. 立刻让用户在退出 Dock/菜单栏多余图标与 Xcode 里的旧 Run 实例后，只保留一个 MiBar（例如只保留 `/Applications/MiBar.app`）；建议后续把重新启动/安装脚本加上结束旧实例步骤。
  2. 代码上在启动时检测同 bundle id 的其他运行实例（`NSRunningApplication.runningApplications(withBundleIdentifier:)` 排除自身），存在时把已存在实例激活/提示并 `NSApp.terminate(nil)`，避免多实例互相覆盖。

## 3. 低优先级问题与观察项

| 编号 | 问题与位置 | 证据与影响 | 建议 |
| :-- | :-- | :-- | :-- |
| L1 | 云端扫码重试无上限与取消映射细节（`XiaomiCloudModels.swift:39-50`、`XiaomiCloudClient.swift:39,130-199`） | 超时/非超时错误统一固定间隔重试直到 deadline（最长 600s），无连续失败次数/退避上限；URLError `catch` 块内 `Task.sleep` 抛出的 `CancellationError` 不会进同层 `catch is CancellationError` 分支，抛原生取消错误（当前 UI 靠 generation 检查兜底） | 连续失败加指数退避与次数上限；把 sleep 放入 `do-catch` 统一转成 `loginCancelled` |
| L2 | 云端网络边界复查（`XiaomiCloudClient.swift:287,309,345-350`） | `guardedJSON` 跟随重定向后不重新校验最终 URL；`fetchServiceToken` 对 location 只查 `host` 未显式校验 `scheme=="https"`（ATS 兜底）；BeaconKey 前 6 后 4 以 `.info` 打印（默认隐私未标 `.public`，不进公开日志） | 终跳与 location 统一走 `validatedTrustedURL`；删除 BeaconKey 内容日志 |
| L3 | 小组件命令校验与共享域（`Shared/WidgetShared.swift:112-113,142,184-189`、`Config/MiBar.entitlements:15-18`） | `createdAt` 不拒绝未来时间戳；字段缺失默认补 `togglePower`/`Date()`；读删非跨进程原子，1 秒内连点会覆盖前一命令；`temporary-exception.shared-preference.read-write` 允许同机非沙盒进程伪造开关命令（此前已接受的本机风险） | 拒绝 `createdAt > now + tolerance`，关键字段缺失直接丢弃；正式签名条件允许时迁移到 App Group |
| L4 | `StorageWarning` 与明文迁移策略不一致（`KeychainStore.swift:30-43,59,186-189,295-301,456-485`） | 单值警告互相覆盖，保存成功从不自动清除，点 X 后未解决的失败也被抹掉；钥匙串读失败（`:178,290`）与云端 BindKey 缓存迁移失败不上报 warning；台灯迁移失败立即删明文（重启即丢），温湿度迁移失败保留旧明文待重试 | 改为按类型集合维护会话内告警，对应项保存成功自动清除；统一明文迁移失败策略（建议保留有限次重试并提示用户，不静默删） |
| L5 | Focus 跨睡眠与后台在线判定（`FocusModeStore.swift:154-173,246-255`、`LightStore.swift:858-864,1336-1343,401-404`） | 唤醒只 `tick()` 一次：睡眠跨过 25+5 分钟也只会推进一阶段并从当前时间重排完整下一阶段；`applyLighting` 的恢复 Task 未纳入 `lightingTask` 管理，catch 不验版本即回滚 `previousLighting`；后台失败不更新 `isConnected`（绿点不变）而单次 `refresh(silent:true)` 失败会直接置满 3 次失败触发 30s 退避 | 用墙钟对齐 phase 截止时间（明确睡眠时是否计入专注，二选一保持一致）；恢复灯光纳入会话版本检查；统一离线与退避阈值 |
| L6 | 文档与官网口径残留 | `README.md:259` 仍写测试 437 项（实际 439）；`docs/REQUIREMENTS.md:117` 写“661 键”易误解（实为 580 活跃 + 81 stale），`:101` 引用不存在的 html 文件，`docs/DESIGN.md:14` 仍写“右键菜单”；官网 `website/index.html:255` 把温湿度计并列核心卖点未注明维护模式/默认关闭，`:754` 写“点击菜单栏图标打开设置面板”（默认左键开灯关灯会开关台灯，只有未配置时左键才打开面板；应写“未配置时左键或右键/⌥左键打开面板”），下载按钮与 FAQ 缺未公证首次打开说明；官网 changelog 写“恢复 CI 构建”与 CI 0 成功不符 | 统一改为“维护模式、菜单栏摘要默认关闭（面板卡片仍显示）”，修正左键/右键引导，下载区与 FAQ 增加右键打开/xattr 说明，修正测试数与活跃键数口径 |
| L7 | 仓库与工程卫生 | 跟踪了 `MiBar.xcodeproj/xcuserdata/extrastu.xcuserdatad/...`（`.gitignore` 对存量文件无效）；README 的 `assets/preview.png` 仍是旧 UI 截图（蓝开关/旧底栏）；无 `PrivacyInfo.xcprivacy`（直接分发暂无强制，若未来上 App Store 需声明 UserDefaults 必需理由 API）；`docs/RELEASE.md:116-118` 仍描述 Sparkle `SUFeedURL`/`SUPublicEDKey`，但 App 未集成 Sparkle（`UpdateStore` 查 GitHub latest API，更新检查本身正常可用）；`release-local.sh` 每次仍尝试 Sparkle appcast（ad-hoc 签名 `cdhash` 每次构建都变，Sparkle 更新无法校验通过） | `git rm --cached` xcuserdata；重截压缩预览图；无公证 ad-hoc 发布默认关闭 appcast 分支并在 `docs/RELEASE.md` 明确当前未集成 Sparkle |

## 4. 已确认正常 / 已修复项（防止误报回归）

- 上一轮高优先级修复核验：
  - **工程格式**：`objectVersion = 77`，本机 Xcode 27.2 构建通过，`v2.2.0` 的 GitHub `macos-26`（Xcode 26.6）Release Check 无签名 Release build 也实际跑通，说明格式兼容问题已解决（剩余失败是 runner 抢不到机器）。
  - **QR 轮询作用域**：`XiaomiCloudClient.waitForAuthorization` 使用 `polling:` 标签并在超时分支 `break polling`（`XiaomiCloudClient.swift:130,168,183`），有 `Task.checkCancellation` 与 URLProtocol 回归测试。
  - **明文不新增写入**：`saveToken` / `saveThermometerBindKey` 失败返回 false 且不写明文 UserDefaults；`addLamp` 与 `addLampFromCloud` 的新增主路径在写 Token 失败时直接返回 nil，不再写入内存配置。
  - **链接仓库身份**：README、官网、Cask、应用内链接与 `UpdateModels` 更新检查 API 均已指向 `seymer/MiBar`，未残留 `extrastu` 链接；`Cask` 2.2.1 版本和 SHA256 与实际 DMG 匹配。
  - **死代码清理**：上一轮的约 230 行右键菜单 `showContextMenu` 等代码已全部移除。
- 安全与存储基线：`ThermometerDevice` / `CloudThermometerRecord` Codable 不编码 `bindKey`；钥匙串使用 `kSecAttrAccessibleWhenUnlocked` 且未开启 iCloud 同步；历史导出 CSV/JSON 不含 BindKey；`PreferencesSyncStore` 同步键与小组件快照均不含 Token、BindKey、IP、MAC；云端 URL 强制 HTTPS 与域名白名单校验（后缀有 `.` 边界，防 `evilmi.com`）；miIO 使用标准 AES-CBC + MD5 签名校验与超时 socket 设置（`defer { close(descriptor) }` 正确回收 fd）；原子日志中 Token 仅打印长度。
- 新功能代码核验：
  - 应用品牌图标 `BrandIconDesign` / `AppIconRenderer` / `BrandAppIconView` 在 5 种样式下渲染均正常；静态 `AppIcon.appiconset` 1024px 图已是深色圆角底橙色灯泡亮起、无旧产品图/小米「mi」标志（查看 PNG 实证）。`AppIconRenderer` 带 `symbolBoxRatio` 缩放（0.94–0.99），与 SwiftUI 端纯字号绘制有约 3–6% 尺寸差异，肉眼基本不可辨（记录为微调一致性提示，不计缺陷）。
  - `refreshAppIcon` 的动画 Task 取消/重启逻辑正确，没有旧任务完成后覆盖新任务状态的问题；样式切换立即生效；尊重 `accessibilityDisplayShouldReduceMotion`；退出时取消 Task。
  - `withObservationTracking` 采用“单次失效后在单个 MainActor Task 中重订阅”模式，分析确认不会累积旧订阅（问题只在 M4 提到的粒度过粗与副作用多）。
  - `MenuBarIconStyle` 新枚举 `tableLamp` 使用原始字符串 Codable 且自定义解码对未知值回退 `.bulb`，不会导致旧偏好解码失败。
  - `showInMenuBar` 默认值改 `false` 只控制菜单栏摘要与格式开关，不影响小组件、面板卡片、历史与 BLE 扫描；`restartScanning()` 走私有串行 GCD 队列，蓝牙未 `poweredOn` 时安全返回并等状态回调补扫，无泄漏。
  - 温湿度历史写盘有 60s 节流、串联队列与代数保护；主读数手动切换/删主路径会更新 `reading`。

## 5. 为什么上轮审计又漏掉了这些问题（方法复盘）

1. **没有测试真实失败分支**：439 项测试依然全部是纯逻辑测试；`try?` 吞钥匙串读错误、写失败返回值、`deleteToken` 误删、公证 DMG staple 顺序等问题都需要 mock/injection 或执行脚本分支才能暴露，纯编译与静态分析不会报错。
2. **功能变更之间的交叉影响**：2.2.1 为了解决“开关打开也没显示”增加了“无钥匙也从历史恢复读数”，单独看合理，但和原有的 `LightMenuView` 卡片入口、`saveDraftConfiguration` 允许空 BindKey 叠加后，产生了“点卡片→直接保存→当前会话丢 key”的新链路。单测只覆盖了 `ThermometerConfiguration` 默认值为 false，没有覆盖多设备/无钥匙状态链路。
3. **只看源码不看运行现场**：本机同时跑着 3 个 MiBar 进程，其中一个还在运行已被覆盖重编译前的旧代码。上一轮纯静态审计不可能发现这种“用户在两个不同版本窗口之间操作”的情况。这也提醒我们：后续发布/修复后验收前，必须先清理旧实例。
4. **平台服务排队被当成代码失败/未发生**：GitHub 的 `macos-26` runner 容量约束让 job 0 步执行即被取消，且 workflow run 显示 `failure`，容易误读；发布脚本本身又完全不等 CI，使“CI 没跑”不会影响发版。

## 6. 建议行动顺序

1. **先修会丢密钥的链路（H1、H2）**：区分钥匙串“不存在 vs 读取错误”；禁止空内存 token 触发 `deleteToken`；`handlePersist` 返回 Bool 并前置保存/失败回滚；迁移先写后删；补钥匙串失败注入测试。同时立刻清理本机多余的 MiBar 进程，只保留一个实例后再验证问题是否仍复现（M9）。
2. **恢复 CI 门禁可用性（H3）**：合并/串行化 `macos-26` job、main 分支不取消排队任务、忽略 docs/website/Cask 路径；手动触发一次 CI 确认在 runner 上真正跑绿（成功 build/test/analyze/package）。
3. **修发布脚本硬伤（M5、M6、M7）**：修 DMG 公证/staple 顺序、尊重 `DEVELOPER_DIR`、消除 `Toggle("")` 导致的 xcstrings 构建脏改动并清理工作区。
4. **修延时/通知与温湿度一致性（M1、M2、M3、M4）**：延时串行队列与通知按灯 ID + 可取消预约任务；温湿度 BindKey 32 位校验与非空保护、先写 keychain 后改内存、`reading` 按主设备派生；小组件快照写盘节流/去掉主线程 `synchronize()`。
5. **补 `⌘R` 实际功能或删文案（M8）**，随后做一轮**人工实机验收**（建议授权辅助功能/屏幕录制权限给开发工具后由 AI 自动点验，或人工按清单走一遍：左键/右键/⌥左键、全局热键、`⌘,` 与 `⌘W`、面板设置按钮、5 种图标样式切换与开关灯过渡、温湿度开关默认关闭与开启显示）。
6. 最后清理低优先级文档/官网口径、隐私清单与 xcuserdata。
