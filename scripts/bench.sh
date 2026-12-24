#!/usr/bin/env bash
# 运行纯逻辑核心性能基准（优化前后使用同一脚本与同一迭代次数）。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

OUT_DIR="$(mktemp -d)"
trap 'rm -rf "$OUT_DIR"' EXIT
BINARY="$OUT_DIR/mibar-core-bench"

# 与 scripts/run-tests.sh 相同的 Swift 5 语言模式；-O 模拟 Release 优化级别。
xcrun swiftc -O -swift-version 5 \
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
  MiBar/Services/Bluetooth/AESCCM.swift \
  MiBar/Services/Bluetooth/MiBeaconParser.swift \
  MiBar/Services/MiIO/MiIOCrypto.swift \
  MiBar/Services/MiIO/MiIOPacket.swift \
  MiBar/Services/MiIO/DatagramTransport.swift \
  MiBar/Services/MiIO/MiIOClient.swift \
  MiBar/Services/MiIO/MiIODeviceDiscovery.swift \
  MiBar/Services/MiIO/MiIOSpecService.swift \
  MiBar/Services/MiIO/MiIODiagnostics.swift \
  MiBar/Services/Storage/LocalConfigStore.swift \
  MiBar/Services/Storage/ThermometerHistoryExporter.swift \
  MiBar/Services/Storage/ThermometerHistoryStore.swift \
  Tests/CoreBench.swift \
  -o "$BINARY"

"$BINARY"
