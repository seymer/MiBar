#!/usr/bin/env bash
# 运行纯逻辑核心测试（不依赖 SwiftUI / Observation 宏，可在命令行直接执行）。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

OUT_DIR="$(mktemp -d)"
# 清理测试用 UserDefaults suite 在 ~/Library/Preferences 下残留的空 plist。
cleanup_test_preferences() {
    local prefs="$HOME/Library/Preferences"
    # cfprefsd 可能在测试进程退出后异步补写空 plist，稍等再删避免被重建。
    sleep 1
    rm -f "$prefs"/MiBarTests.LocalConfigStore.*.plist \
          "$prefs"/com.lujinping.MiBar.tests.*.plist
}
trap 'cleanup_test_preferences; rm -rf "$OUT_DIR"' EXIT
BINARY="$OUT_DIR/mibar-core-tests"

# Use Swift 5 language mode to match the app target (Xcode 26+ Swift 6 toolchain, MainActor default isolation).
xcrun swiftc -swift-version 5 \
  Shared/WidgetShared.swift \
  MiBar/Utilities/DataExtensions.swift \
  MiBar/Models/LightModels.swift \
  MiBar/Models/LampCollectionModels.swift \
  MiBar/Models/LampGroupCommands.swift \
  MiBar/Models/HotKeyShortcut.swift \
  MiBar/Models/XiaomiCloudModels.swift \
  MiBar/Services/Cloud/XiaomiCloudCrypto.swift \
  MiBar/Services/Cloud/XiaomiCloudClient.swift \
  MiBar/Models/ThermometerModels.swift \
  MiBar/Models/ThermometerHistoryModels.swift \
  MiBar/Models/MenuBarPreferences.swift \
  MiBar/Models/DelayOffReminderPolicy.swift \
  MiBar/Models/FocusModeModels.swift \
  MiBar/Models/LightUsageModels.swift \
  MiBar/Models/PreferencesSyncModels.swift \
  MiBar/Models/UpdateModels.swift \
  MiBar/Services/MiIO/MiIOCrypto.swift \
  MiBar/Services/MiIO/MiIOPacket.swift \
  MiBar/Services/MiIO/DatagramTransport.swift \
  MiBar/Services/MiIO/MiIOClient.swift \
  MiBar/Services/MiIO/MiIODeviceDiscovery.swift \
  MiBar/Services/MiIO/MiIOSpecService.swift \
  MiBar/Services/MiIO/MiIODiagnostics.swift \
  MiBar/Services/Storage/LocalConfigStore.swift \
  MiBar/Services/Storage/ThermometerHistoryExporter.swift \
  Tests/CoreTests.swift \
  -o "$BINARY"

"$BINARY"
