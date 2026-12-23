# Homebrew Cask 模板：发布新版本后复制到自己的 tap 仓库（如 homebrew-tap/Casks/mibar.rb），
# 将 version 与 sha256 替换为 scripts/release.sh 输出的值。
cask "mibar" do
  version "2.2.1"
  sha256 "49969416e2eb14c27e8a80a5e65caa29d2e168f2c8b255a18107769572aa99ac"

  url "https://github.com/seymer/MiBar/releases/download/v#{version}/MiBar-#{version}.dmg"
  name "MiBar"
  desc "Menu bar controller for Xiaomi desk lamps"
  homepage "https://seymer.github.io/MiBar/"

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
