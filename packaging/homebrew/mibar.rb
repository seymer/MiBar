# Homebrew Cask 模板：发布新版本后复制到自己的 tap 仓库（如 homebrew-tap/Casks/mibar.rb），
# 将 version 与 sha256 替换为 scripts/release.sh 输出的值。
cask "mibar" do
  version "2.3.1"
  sha256 "47ae628139abdf5cdb0b1b604c9dfa838a0f0b95cfb3d9931b9edab32cf5ec6f"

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
