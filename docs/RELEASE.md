# MiBar 发布与分发指南

本文档说明 MiBar 的版本号管理、签名/公证打包、GitHub Release、Sparkle appcast 与 Homebrew Cask 发布流程。

## 1. 版本号与前置条件

版本号位于 `MiBar.xcodeproj/project.pbxproj`，主应用与小组件扩展各自有两份配置（Debug / Release）：

- `MARKETING_VERSION`：对外版本号（如 `2.0.0`），决定发布标签 `v2.0.0` 与安装包名 `MiBar-2.0.0.dmg`。
- `CURRENT_PROJECT_VERSION`：构建号（如 `3`），对应 Sparkle 的 `sparkle:version`。
- `MACOSX_DEPLOYMENT_TARGET`：最低系统版本，项目与目标统一为 `26.0`（macOS Tahoe）。

发布前置条件：

- Xcode 26+（Swift 6 toolchain，项目使用 Swift 5 language mode / MainActor 默认隔离）。
- 本地开发证书：`MiBar Local Dev`（`scripts/setup-dev-signing.sh`）。
- 正式发布需 Developer ID Application 证书 + Apple 公证凭据（`xcrun notarytool store-credentials ...`）。
- 已安装并登录 GitHub CLI（`gh auth login`），且工作区已推送到远程。
- `CHANGELOG.md` 中存在本次发布版本的章节（例如 `## [2.0.0] - 2026-12-21`），`scripts/release.sh` 会强制检查。

发布前同时修改主应用与 `MiBarWidget` 的四处版本/构建号值，并更新 `CHANGELOG.md`。

## 2. 本地打包与公证

`scripts/package.sh` 负责编译 Archive、Hardened Runtime 签名、DMG/ZIP 制作、公证与装订：

```bash
# 仅本地打包（跳过公证，使用自动匹配的签名证书）
./scripts/package.sh --skip-notarize

# 完整签名 + 公证（需先保存 notarytool 凭据）
xcrun notarytool store-credentials "mibar-notary" \
  --apple-id "<AppleID>" --team-id "<TeamID>" --password "<App 专用密码>"
./scripts/package.sh --profile "mibar-notary"
```

产物位于 `dist/`：

- `MiBar-<version>.dmg`、`MiBar-<version>.dmg.sha256`
- `MiBar-<version>.zip`、`MiBar-<version>.zip.sha256`

脚本行为说明：

- 自动优先选择 `Developer ID Application` 证书；没有时回退 `Apple Development` 并跳过公证。
- 默认构建命令不附带 `-disable-sandbox`；仅当显式传入 `--allow-swift-macro-sandbox-bypass`（或设置 `ALLOW_SWIFT_MACRO_SANDBOX_BYPASS=1`）时才追加 `OTHER_SWIFT_FLAGS='$(inherited) -disable-sandbox'`，用于绕过命令行环境下 Swift 宏插件受 `sandbox-exec` 限制的问题（Xcode GUI 构建不受影响）。
- 完整构建日志写入 `build/archive.log`。
- `xcode-select` 指向 CommandLineTools 时会提示切换为完整 Xcode。

## 3. 一键发布

`scripts/release.sh` 在本地串起完整发布流程：

```bash
# 发布前先提交并推送到 main
git push origin main

# 试运行：只打印将执行的步骤
./scripts/release.sh --dry-run

# 正式发布（公证 + 创建 GitHub Release）
./scripts/release.sh --profile "mibar-notary"

# 跳过公证（仅自用/测试分发）
./scripts/release.sh --skip-notarize

# 需要 Swift 宏沙盒绕过时显式开启（默认关闭）
ALLOW_SWIFT_MACRO_SANDBOX_BYPASS=1 ./scripts/release.sh --skip-notarize
```

执行内容：

1. 校验工作区干净、当前提交已推送到上游分支、标签 `v<version>` 在本地与远程均不存在，并校验 `CHANGELOG.md` 包含 `## [<version>]` 章节。
2. 运行 `scripts/run-tests.sh`（可用 `--skip-tests` 跳过）。
3. 调用 `scripts/package.sh` 生成 DMG/ZIP 与校验文件（默认不注入 Swift 宏 sandbox 绕过；仅当 `ALLOW_SWIFT_MACRO_SANDBOX_BYPASS=1` 时启用）。
4. 若检测到 Sparkle 的 `sign_update`（`PATH` 或 `SPARKLE_SIGN_UPDATE`），调用 `scripts/generate-appcast.sh` 生成/更新 `dist/appcast.xml`（保留已有版本条目并更新当前版本）；否则给出警告并跳过（`--no-appcast` 可显式关闭）。
5. 通过 GitHub CLI `gh release create` 创建 Release，优先使用 `CHANGELOG.md` 对应版本章节作为 `--notes-file`（可用 `--notes-file` 覆盖），并上传 DMG、ZIP、`.sha256` 与 appcast（需先 `gh auth login`）。

## 3.1 无公证发布（无 Apple Developer 账号）

未购买 Apple Developer Program 时无法使用 Developer ID 证书与公证，可使用独立的 `scripts/release-local.sh`（不修改 `scripts/release.sh`）：

```bash
# 试运行
./scripts/release-local.sh --dry-run

# 正式发布：默认 ad-hoc 签名（--identity "-"），跳过公证
./scripts/release-local.sh

# 使用本地证书签名（可选）
./scripts/release-local.sh --identity "MiBar Local Dev"
```

与 `scripts/release.sh` 的差异：

- 固定向 `package.sh` 传入 `--skip-notarize --allow-swift-macro-sandbox-bypass`，默认 `--identity "-"`。
- 生成 Release notes 时自动附加「未公证版本首次打开说明」（右键打开或 `xattr -dr com.apple.quarantine /Applications/MiBar.app`）。
- 其余校验（工作区干净、已推送、标签不存在、CHANGELOG 章节、核心测试）、appcast 生成与 `gh release create` 流程与 `release.sh` 一致。

> 未公证版本在其他 Mac 上首次打开会被 Gatekeeper 拦截，需要用户手动右键打开或移除 quarantine 属性；Homebrew Cask 与 Sparkle 静默自动更新仍建议在具备 Developer ID 后启用。

## 4. CI

- `.github/workflows/ci.yml`：`main` 推送与 PR 时运行脚本语法检查、核心逻辑测试、`xcodebuild analyze` 与无签名 Debug 构建（设置了 `permissions: contents: read` 与并发取消）。
- `.github/workflows/release.yml`：推送 `v*` 标签时运行脚本语法检查、核心逻辑测试与无签名 Release 构建校验（不执行签名/公证）。

CI 不持有签名证书，正式签名/公证产物由本机 `scripts/release.sh` 生成并上传。当前 workflow 固定为 `macos-26` 以匹配项目 `MACOSX_DEPLOYMENT_TARGET=26.0`；若 runner 不可用需同步调整工程目标与 workflow。

## 5. Sparkle 自动更新

**当前状态**：应用内已提供轻量「检查更新」（关于弹窗 → 检查更新），手动请求 GitHub Releases 最新发布并比较语义化版本，不自动下载、不上传设备信息，也不依赖 Developer ID。

完整 Sparkle 2 静默自动更新需要正式 Developer ID 签名与公证，且需要把 `Sparkle.framework` 嵌入应用并配置 EdDSA 公钥。由于本地开发使用自签名证书 `MiBar Local Dev`，无法通过 Sparkle 的代码签名校验，暂未嵌入框架。启用步骤：

1. 使用 Sparkle 2 的 `generate_keys` 生成 EdDSA 密钥对（私钥存入登录钥匙串）。
2. 在应用 Info.plist 增加：
   - `SUFeedURL`：`https://github.com/extrastu/MiBar/releases/latest/download/appcast.xml`
   - `SUPublicEDKey`：生成的公钥
   - `SUEnableAutomaticChecks`：`YES`（可选）
3. 通过 Swift Package Manager 添加 `https://github.com/sparkle-project/Sparkle`（2.x），链接 `Sparkle` 产品并在启动时创建 `SPUStandardUpdaterController(startingUpdater: true)`。
4. 发布时由 `scripts/release.sh` 调用 `sign_update` 生成 `dist/appcast.xml` 并随 Release 上传（需将其放到 `latest/download/appcast.xml` 可访问的位置）。
5. 使用 Developer ID 签名并公证的构建验证更新流程。

> 注意：未签名的本地构建无法完成 Sparkle 更新安装，请勿在自签名构建上启用 Sparkle。

## 6. Homebrew Cask

模板位于 `packaging/homebrew/mibar.rb`。首次发布：

1. 在 GitHub 创建 tap 仓库（如 `extrastu/homebrew-tap`），目录结构 `Casks/mibar.rb`。
2. 将模板复制过去，填写 `version` 与 `sha256`（来自 `dist/MiBar-<version>.dmg.sha256` 或 `scripts/release.sh` 输出）。
3. 用户安装：`brew install --cask extrastu/tap/mibar`。

每次新版本只需更新 `version` 与 `sha256`，`livecheck` 会跟踪 GitHub Releases 最新版本。

## 7. 签名与沙盒说明

- **本地开发**：使用自签名证书 `MiBar Local Dev`，Keychain ACL 锚定证书指纹，重建后读取设备 Token 不会反复弹密码。
- **正式分发**：使用 Developer ID Application 证书 + Hardened Runtime + Apple 公证。
- **主应用与小组件共享数据**：本地自签名构建无法使用需要 provisioning profile 的 App Groups 能力，因此两端通过 `com.apple.security.temporary-exception.shared-preference.read-write` 临时例外共享偏好域 `com.lujinping.MiBar.shared`（只包含台灯开关/亮度/温湿度等展示快照与开关命令，不含 Token/BindKey/IP）。如后续改用具备 App Groups 能力的正式签名，可将 `Shared/WidgetShared.swift` 的 `sharedSuiteName` 改为 App Group 标识，并把两端 entitlements 中的临时例外替换为 `com.apple.security.application-groups`。
- **iCloud 偏好同步**：需要 `com.apple.developer.ubiquity-kvstore-identifier` 能力与 iCloud 签名构建；自签名构建下自动显示为不可用，不影响其他功能。
