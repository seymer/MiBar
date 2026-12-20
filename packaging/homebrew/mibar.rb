# Homebrew Cask 模板：发布新版本后复制到自己的 tap 仓库（如 homebrew-tap/Casks/mibar.rb），
# 将 version 与 sha256 替换为 scripts/release.sh 输出的值。
cask "mibar" do
  version "1.5.0"
  sha256 "REPLACE_WITH_DMG_SHA256"

  url "https://github.com/extrastu/MiBar/releases/download/v#{version}/MiBar-#{version}.dmg"
  name "MiBar"
  desc "Menu bar controller for Xiaomi desk lamps with BLE thermometer dashboard"
  homepage "https://mibar.pages.dev/"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on macos: ">= :tahoe"

  app "MiBar.app"

  zap trash: [
    "~/Library/Application Support/MiBar",
    "~/Library/Containers/com.lujinping.MiBar",
    "~/Library/Preferences/com.lujinping.MiBar.shared.plist",
  ]
end
